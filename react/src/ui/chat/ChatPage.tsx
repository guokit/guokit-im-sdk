import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'
import { ImApiError, csServiceId, csUserId, type ImConversation, type ImGroupMember, type ImMessage } from '@guokit-dev/im'
import { ChatController, anchorTarget, type ChatSnapshot, type ChatTarget } from '../../core/chatController'
import { conversationTitle } from '../../core/format'
import { ObjectUrlRegistry, readVideoMeta } from '../../core/media'
import { MemberCache } from '../../core/memberCache'
import { useImUi } from '../context'
import { useNavContext } from '../navigator'
import { useFeedback } from '../widgets/feedback'
import { rememberUser } from '../contacts/shared'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'
import { Composer, type Attachment, type ComposerHandle } from './Composer'
import { Menu, type MenuEntry } from '../widgets/Menu'
import { fill } from '../../core/strings'
import { MessageList } from './MessageList'
import { MessageRow } from './MessageRow'
import { CsStatusBar } from './cs/CsStatusBar'

export interface ImChatProps {
  /** 从会话列表进来。 */
  conversation?: ImConversation
  /** 按对方 userId 打开，还没有会话时也能发。 */
  peer?: string
  /** 按群号打开。 */
  group?: string
  /** 打开客服会话：客服主体标识，空串是平台客服（FC §4）。等于 `peer={csUserId(service)}`，顶部带接待状态条。 */
  service?: string
  /** 定位到这条消息（锚点模式，FC §3.5）；可同时传 `conversation` 省一次查找。会话 id 取 `anchor.conversationId`。 */
  anchor?: ImMessage
}

const noSub = () => () => {}
const EMPTY_SNAP: ChatSnapshot = {
  messages: [], loading: true, loadingMore: false, hasMore: false, peerTyping: false, conversation: null,
  conversationId: null, quit: false, peerReadSeq: null, serviceId: null, features: null, progress: {}, localFiles: {},
  anchor: null, hasNewer: false, loadingNewer: false, newerSuppressed: false,
}
const EMPTY_MEMBERS: ReadonlyMap<string, ImGroupMember> = new Map()

/** 目标 props 只能传一个；表里的组合例外（anchor 可带 conversation 省一次查找）。service 单独使用。 */
const TARGET_KEYS = ['conversation', 'peer', 'group', 'service', 'anchor'] as const
const TARGET_PAIRS = [['anchor', 'conversation']]

function targetOf(p: ImChatProps): ChatTarget {
  const given = TARGET_KEYS.filter((k) => p[k] != null)
  const ok = given.length === 1 || (given.length === 2 && TARGET_PAIRS.some((pair) => pair.every((k) => (given as string[]).includes(k))))
  if (!ok) throw new TypeError('ImChat：conversation、peer、group、service、anchor 须且只能传一个（anchor 可与 conversation 同传）')
  if (p.anchor) {
    if (!anchorTarget(p.anchor, p.conversation)) throw new TypeError('ImChat：anchor 须有会话 id，且能推出对方或群（单聊里自己发的要同时传 conversation）')
    return { anchor: p.anchor, conversation: p.conversation ?? null }
  }
  if (p.conversation) return { conversation: p.conversation }
  if (p.service != null) {
    if (typeof p.service !== 'string') throw new TypeError('ImChat：service 须为字符串（空串是平台客服）')
    return { peer: csUserId(p.service) }
  }
  if (p.peer != null) {
    if (!p.peer) throw new TypeError('ImChat：peer 不能为空')
    return { peer: p.peer }
  }
  if (!p.group) throw new TypeError('ImChat：group 不能为空')
  return { group: p.group }
}

/** 聊天页：单聊、群聊、客服会话共用，可定位到某条消息（锚点模式）。同 Flutter `ImChatPage`。 */
export function ImChat(props: ImChatProps) {
  const target = targetOf(props)
  const { im, me, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const { toast } = useFeedback()
  // 同一个对象换了会话对象引用（列表刷新）不重建控制器；换了锚点（搜索里点了另一条）重建并重新定位。
  let key: string
  let groupId: string | null
  if ('anchor' in target) {
    key = `a${target.anchor.conversationId}:${target.anchor.clientMsgId}`
    groupId = target.anchor.groupId || null
  } else if ('conversation' in target) {
    key = `c${target.conversation.id}`
    groupId = target.conversation.group?.groupId ?? null
  } else if ('group' in target) {
    key = `g${target.group}`
    groupId = target.group
  } else {
    key = `p${target.peer}`
    groupId = null
  }
  const isGroup = groupId !== null

  const [ctl, setCtl] = useState<ChatController | null>(null)
  useEffect(() => {
    const c = new ChatController(im, target)
    setCtl(c)
    void c.start()
    const vis = () => c.setActive(document.visibilityState === 'visible')
    document.addEventListener('visibilitychange', vis)
    return () => { document.removeEventListener('visibilitychange', vis); c.dispose() }
    // target 由 key 决定
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [im, key])
  const snap = useSyncExternalStore(ctl?.subscribe ?? noSub, ctl?.getSnapshot ?? (() => EMPTY_SNAP))

  const [members, setMembers] = useState<MemberCache | null>(null)
  useEffect(() => {
    if (!groupId) return
    const m = new MemberCache(im, groupId)
    setMembers(m)
    m.start()
    return () => { m.dispose(); setMembers(null) }
  }, [im, groupId])
  const memberMap = useSyncExternalStore(members?.subscribe ?? noSub, members?.getSnapshot ?? (() => EMPTY_MEMBERS))
  const memberList = useMemo(() => [...memberMap.values()], [memberMap])

  // 本页发出的图的本地预览。
  const urls = useMemo(() => new ObjectUrlRegistry(), [])
  useEffect(() => () => urls.releaseAll(), [urls])
  urls.sync(snap.localFiles)

  const conv = snap.conversation
  const serviceId = snap.serviceId
  const myId = im.currentUserId
  const nameOf = useCallback((id: string): string => {
    const mm = memberMap.get(id)
    if (mm && mm.nickname) return mm.nickname
    if (id === myId) return me.nickname || id
    // 客服号没昵称时显示「客服」，头像占位字不至于是「@」。
    if (serviceId !== null && csServiceId(id) !== null) return (conv?.peer?.userId === id && conv.peer.nickname) || s.csTitle
    if (conv?.peer && conv.peer.userId === id) return conversationTitle(conv, s)
    return id
  }, [memberMap, myId, me.nickname, conv, s, serviceId])
  const avatarOf = useCallback((id: string): string => {
    const mm = memberMap.get(id)
    if (mm?.avatarUrl) return mm.avatarUrl
    if (id === myId) return me.avatarUrl ?? ''
    return conv?.peer && conv.peer.userId === id ? conv.peer.avatarUrl : ''
  }, [memberMap, myId, me.avatarUrl, conv])

  // 语音：同一时间只放一条，点正在放的停，点别的换。
  const audio = useRef<HTMLAudioElement | null>(null)
  const [playing, setPlaying] = useState<string | null>(null)
  useEffect(() => () => { audio.current?.pause() }, [])
  const onVoice = useCallback(async (m: ImMessage) => {
    const a = (audio.current ??= new Audio())
    a.onended = () => setPlaying(null)
    if (playing === m.clientMsgId) { a.pause(); setPlaying(null); return }
    a.pause()
    const url = await im.voiceUrl(m).catch(() => null)
    if (!url) return
    a.src = url
    setPlaying(m.clientMsgId)
    a.play().catch(() => setPlaying(null))
  }, [im, playing])

  const onImage = useCallback((m: ImMessage) => {
    const images = snap.messages.filter((x) => x.type === 'image' && x.status === 'sent')
    const index = images.findIndex((x) => x.clientMsgId === m.clientMsgId)
    if (index >= 0) nav.open({ name: 'imageViewer', images, index })
  }, [snap.messages, nav])
  const onVideo = useCallback((m: ImMessage) => {
    audio.current?.pause()
    setPlaying(null)
    nav.open({ name: 'videoPlayer', message: m })
  }, [nav])
  const onResend = useCallback((m: ImMessage) => { ctl?.resend(m).catch(() => toast(s.sendRejected)) }, [ctl, toast, s])
  // 宿主传了回调走宿主，没传打开内置资料卡（同 Flutter B 期默认路由）。
  const hostAvatar = callbacks.onAvatarTap
  const onAvatar = useCallback((userId: string) => {
    if (hostAvatar) hostAvatar(userId)
    else {
      rememberUser(im, userId, { nickname: nameOf(userId), avatarUrl: avatarOf(userId) })
      nav.open({ name: 'userCard', userId })
    }
  }, [hostAvatar, nav, im, nameOf, avatarOf])

  const scrollToLatest = useRef<(() => void) | null>(null)
  // 锚点模式下发送（文字、附件、宿主「+」菜单项）之前先回到最新；失败不发、输入保留。
  const ensureLatest = useCallback(async (): Promise<boolean> => {
    if (!ctl || ctl.getSnapshot().anchor === null) return true
    const ok = await ctl.backToLatest()
    if (!ok) toast(s.operationFailed)
    return ok
  }, [ctl, toast, s])
  const send = useCallback(async (text: string, at: string[]) => {
    if (!ctl) return
    try {
      const m = await ctl.sendText(text, at)
      scrollToLatest.current?.()
      if (m.status === 'rejected') toast(m.errorMessage || s.sendRejected)
    } catch {
      toast(s.operationFailed)
    }
  }, [ctl, toast, s])

  const sendFile = useCallback(async (a: Attachment) => {
    if (!ctl) return
    try {
      let m: ImMessage
      if (a.kind === 'image') m = await ctl.sendImage(a.file)
      else if (a.kind === 'video') {
        // 读不出宽高或时长的视频按文件发。
        const meta = await readVideoMeta(a.file)
        m = meta ? await ctl.sendVideo(a.file, meta) : await ctl.sendFile(a.file, a.file.name)
      } else m = await ctl.sendFile(a.file, a.file.name)
      scrollToLatest.current?.()
      if (m.status === 'rejected') toast(m.errorMessage || s.sendRejected)
    } catch (e) {
      toast(e instanceof RangeError ? e.message : s.operationFailed)
    }
  }, [ctl, toast, s])

  // 「+」→「个人名片」：单选好友（含自己），选中由控制器发出。
  const pickUserCard = useCallback(() => {
    nav.open({ name: 'selectFriends', onPick: async (userId) => {
      if (!ctl) return
      try {
        const m = await ctl.sendUserCard(userId)
        scrollToLatest.current?.()
        if (m.status === 'rejected') toast(m.errorMessage || s.sendRejected)
      } catch {
        toast(s.operationFailed)
      }
    } })
  }, [nav, ctl, toast, s])

  // 拖文件进聊天区：整块遮罩，松手进附件条。
  const composer = useRef<ComposerHandle>(null)
  const [dragging, setDragging] = useState(false)
  const depth = useRef(0)
  const hasFiles = (e: React.DragEvent) => Array.from(e.dataTransfer.types).includes('Files')
  const dropProps = snap.quit ? {} : {
    onDragEnter: (e: React.DragEvent) => { if (!hasFiles(e)) return; e.preventDefault(); depth.current++; setDragging(true) },
    onDragOver: (e: React.DragEvent) => { if (hasFiles(e)) e.preventDefault() },
    onDragLeave: () => { if (--depth.current <= 0) { depth.current = 0; setDragging(false) } },
    onDrop: (e: React.DragEvent) => {
      if (!hasFiles(e)) return
      e.preventDefault()
      depth.current = 0
      setDragging(false)
      composer.current?.addFiles(Array.from(e.dataTransfer.files))
    },
  }

  // 消息菜单：悬停条「更多」与右键共用，口径同 Flutter 长按菜单。
  const [menu, setMenu] = useState<{ m: ImMessage; x: number; y: number } | null>(null)
  const closeMenu = useCallback(() => setMenu(null), [])
  const { menuItems } = useImUi()
  const recallMinutes = snap.features?.recallMinutes ?? 0
  const entriesFor = useCallback((m: ImMessage): MenuEntry[] => {
    const out: MenuEntry[] = []
    if (m.type === 'text') {
      out.push({ label: s.copy, icon: <Icon name="copy" size={16} />, onSelect: () => {
        navigator.clipboard?.writeText(typeof m.content.text === 'string' ? m.content.text : '')
          .then(() => toast(s.copied), () => toast(s.operationFailed))
      } })
    }
    // 撤回入口：自己的已确认消息、站点开了撤回、没超时限（服务端仍会再判）。
    if (m.isSelf && m.id !== null && m.status === 'sent' && recallMinutes > 0 && Date.now() - m.createdAt < recallMinutes * 60_000) {
      out.push({ label: s.recall, icon: <Icon name="recall" size={16} />, onSelect: () => {
        ctl?.recall(m).catch((e) => toast(e instanceof ImApiError && e.message ? e.message : s.operationFailed))
      } })
    }
    if (!m.isSelf && m.id !== null) {
      out.push({ label: s.report, icon: <Icon name="report" size={16} />, onSelect: () => {
        nav.open({ name: 'report', target: m.from, title: s.report, messageIds: [m.id!] })
      } })
    }
    for (const it of menuItems?.(m) ?? []) out.push({ label: it.label, icon: it.icon, onSelect: () => it.onClick(m) })
    return out
  }, [s, toast, recallMinutes, ctl, nav, menuItems])
  const onMenu = useCallback((m: ImMessage, x: number, y: number) => {
    if (entriesFor(m).length) setMenu({ m, x, y })
  }, [entriesFor])
  const hoverBar = (m: ImMessage) => {
    const all = entriesFor(m)
    if (!all.length || m.status !== 'sent') return null
    return (
      <div className="gkim-hoverbar" role="toolbar" aria-label={s.more}>
        {all.slice(0, 2).map((e, i) => (
          <button key={i} type="button" className="gkim-hoverbar__btn" aria-label={e.label} title={e.label} onClick={e.onSelect}>{e.icon}</button>
        ))}
        {all.length > 2 && (
          <button type="button" className="gkim-hoverbar__btn" aria-label={s.more} title={s.more} aria-haspopup="menu"
            onClick={(ev) => { const r = ev.currentTarget.getBoundingClientRect(); setMenu({ m, x: r.left, y: r.bottom + 4 }) }}>
            <Icon name="more" size={16} />
          </button>
        )}
      </div>
    )
  }

  const peerReadSeq = snap.peerReadSeq
  const renderRow = (m: ImMessage) => (
    <MessageRow message={m} senderName={nameOf(m.from)} senderAvatarUrl={avatarOf(m.from)} showName={isGroup}
      read={m.isSelf && peerReadSeq !== null && m.seq !== null ? m.seq <= peerReadSeq : null}
      localUrl={urls.get(m.clientMsgId)} progress={snap.progress[m.clientMsgId]} playing={playing === m.clientMsgId}
      onResend={onResend} onAvatarClick={onAvatar} onImageClick={onImage} onVideoClick={onVideo} onVoiceClick={onVoice}
      onMenu={onMenu} hoverBar={hoverBar(m)} />
  )

  // 标题：客服先判（conversationTitle 没昵称会回退成 @cs），取对方昵称、没有用「客服」（FC §4.5）。
  // 会话快照里的人数要等下次列表同步才变，有成员缓存（没到上限）时用实数；已退群不显示人数。
  let title = serviceId !== null ? (conv?.peer?.nickname || s.csTitle)
    : conv ? conversationTitle(conv, s) : groupId ?? props.peer ?? ctl?.peerId ?? ''
  let count: number | null = null
  if (conv?.group && !conv.group.quit) {
    const cached = memberMap.size
    count = cached > 0 && cached < MemberCache.max ? cached : conv.group.memberCount
    if (!count) count = null
  }
  if (!title) title = s.groupChat
  // 群聊右上角始终显示群资料按钮：宿主传了回调走宿主，没传打开内置群资料。
  const groupInfo = callbacks.onGroupInfoTap
  const actions = isGroup && groupId
    ? <button type="button" className="gkim-iconbtn" aria-label={s.groupInfoTitle}
      onClick={() => (groupInfo ? groupInfo(groupId) : nav.open({ name: 'groupInfo', groupId }))}><Icon name="more" /></button>
    : null

  return (
    <Page className="gkim-chat" scroll={false} actions={actions}
      banner={serviceId !== null && ctl ? <CsStatusBar key={key} serviceId={serviceId} ctl={ctl} /> : null}
      title={<>{title}{count !== null && <span className="gkim-chat__count">（{count}）</span>}
        {!isGroup && snap.peerTyping && <span className="gkim-chat__sub">{s.typing}</span>}</>}
      footer={<Composer ref={composer} onSend={send} onSendFile={sendFile} onTyping={() => ctl?.typing()} beforeSend={ensureLatest}
        disabledHint={snap.quit ? s.notInGroup : null} features={snap.features}
        members={isGroup ? memberList : null} canAtAll={(conv?.group?.role ?? 0) >= 1} target={ctl?.target ?? null}
        service={serviceId !== null} onUserCard={pickUserCard} />}>
      <div className="gkim-chat__area" {...dropProps}>
        {snap.loading || !ctl
          ? <div className="gkim-loading"><span className="gkim-msglist__spinner" role="img" aria-label="…" /></div>
          : <MessageList key={key} ctl={ctl} snap={snap} isGroup={isGroup} nameOf={nameOf} renderRow={renderRow} scrollRef={scrollToLatest} />}
        {snap.anchor && !snap.loading && (
          <button type="button" className="gkim-latest" onClick={() => void ensureLatest()}>
            <Icon name="down" size={14} />{s.backToLatest}
            {snap.newerSuppressed && <span className="gkim-latest__dot" aria-hidden="true" />}
          </button>
        )}
        {dragging && <div className="gkim-dropmask">{fill(s.dropToSend, { name: title })}</div>}
      </div>
      {menu && <Menu entries={entriesFor(menu.m)} x={menu.x} y={menu.y} onClose={closeMenu} />}
    </Page>
  )
}

