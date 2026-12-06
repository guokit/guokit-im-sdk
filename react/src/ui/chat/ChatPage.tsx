import { useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react'
import type { ImConversation, ImGroupMember, ImMessage } from '@guokit-dev/im'
import { ChatController, type ChatSnapshot, type ChatTarget } from '../../core/chatController'
import { conversationTitle } from '../../core/format'
import { ObjectUrlRegistry } from '../../core/media'
import { MemberCache } from '../../core/memberCache'
import { useImUi } from '../context'
import { useNavContext } from '../navigator'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'
import { Composer } from './Composer'
import { MessageList } from './MessageList'
import { MessageRow } from './MessageRow'

export interface ImChatProps {
  /** 从会话列表进来。 */
  conversation?: ImConversation
  /** 按对方 userId 打开，还没有会话时也能发。 */
  peer?: string
  /** 按群号打开。 */
  group?: string
}

const noSub = () => () => {}
const EMPTY_SNAP: ChatSnapshot = {
  messages: [], loading: true, loadingMore: false, hasMore: false, peerTyping: false, conversation: null,
  conversationId: null, quit: false, peerReadSeq: null, features: null, progress: {}, localFiles: {},
}
const EMPTY_MEMBERS: ReadonlyMap<string, ImGroupMember> = new Map()

function targetOf(p: ImChatProps): ChatTarget {
  const n = Number(p.conversation != null) + Number(p.peer != null) + Number(p.group != null)
  if (n !== 1) throw new TypeError('ImChat：conversation、peer、group 须且只能传一个')
  if (p.conversation) return { conversation: p.conversation }
  if (p.peer != null) {
    if (!p.peer) throw new TypeError('ImChat：peer 不能为空')
    return { peer: p.peer }
  }
  if (!p.group) throw new TypeError('ImChat：group 不能为空')
  return { group: p.group }
}

/** 聊天页：单聊、群聊共用（C 期再加客服与定位到消息）。同 Flutter `ImChatPage`。 */
export function ImChat(props: ImChatProps) {
  const target = targetOf(props)
  const { im, me, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const { toast } = useFeedback()
  // 同一个对象换了会话对象引用（列表刷新）不重建控制器。
  const key = 'conversation' in target ? `c${target.conversation.id}` : 'group' in target ? `g${target.group}` : `p${target.peer}`
  const isGroup = 'group' in target || ('conversation' in target && target.conversation.group !== null)
  const groupId = 'group' in target ? target.group : 'conversation' in target ? target.conversation.group?.groupId ?? null : null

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

  // 本页发出的图的本地预览。
  const urls = useMemo(() => new ObjectUrlRegistry(), [])
  useEffect(() => () => urls.releaseAll(), [urls])
  urls.sync(snap.localFiles)

  const conv = snap.conversation
  const myId = im.currentUserId
  const nameOf = useCallback((id: string): string => {
    const mm = memberMap.get(id)
    if (mm && mm.nickname) return mm.nickname
    if (id === myId) return me.nickname || id
    if (conv?.peer && conv.peer.userId === id) return conversationTitle(conv, s)
    return id
  }, [memberMap, myId, me.nickname, conv, s])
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
  const onAvatar = callbacks.onAvatarTap

  const scrollToLatest = useRef<(() => void) | null>(null)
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

  const peerReadSeq = snap.peerReadSeq
  const renderRow = (m: ImMessage) => (
    <MessageRow message={m} senderName={nameOf(m.from)} senderAvatarUrl={avatarOf(m.from)} showName={isGroup}
      read={m.isSelf && peerReadSeq !== null && m.seq !== null ? m.seq <= peerReadSeq : null}
      localUrl={urls.get(m.clientMsgId)} progress={snap.progress[m.clientMsgId]} playing={playing === m.clientMsgId}
      onResend={onResend} onAvatarClick={onAvatar} onImageClick={onImage} onVideoClick={onVideo} onVoiceClick={onVoice} />
  )

  // 标题：会话快照里的人数要等下次列表同步才变，有成员缓存（没到上限）时用实数；已退群不显示人数。
  let title = conv ? conversationTitle(conv, s) : groupId ?? props.peer ?? ''
  let count: number | null = null
  if (conv?.group && !conv.group.quit) {
    const cached = memberMap.size
    count = cached > 0 && cached < MemberCache.max ? cached : conv.group.memberCount
    if (!count) count = null
  }
  if (!title) title = s.groupChat
  const groupInfo = callbacks.onGroupInfoTap
  const actions = isGroup && groupId && groupInfo
    ? <button type="button" className="gkim-iconbtn" aria-label={s.groupInfoTitle} onClick={() => groupInfo(groupId)}><Icon name="more" /></button>
    : null

  return (
    <Page className="gkim-chat" scroll={false} actions={actions}
      title={<>{title}{count !== null && <span className="gkim-chat__count">（{count}）</span>}
        {!isGroup && snap.peerTyping && <span className="gkim-chat__sub">{s.typing}</span>}</>}
      footer={<Composer onSend={send} onTyping={() => ctl?.typing()} disabledHint={snap.quit ? s.notInGroup : null} />}>
      {snap.loading || !ctl
        ? <div className="gkim-loading"><span className="gkim-msglist__spinner" role="img" aria-label="…" /></div>
        : <MessageList ctl={ctl} snap={snap} isGroup={isGroup} nameOf={nameOf} renderRow={renderRow} scrollRef={scrollToLatest} />}
    </Page>
  )
}

