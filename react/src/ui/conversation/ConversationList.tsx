import { useState } from 'react'
import { ImApiError, type ImConversation } from '@guokit-dev/im'
import { conversationSummary, conversationTitle, formatConversationTime } from '../../core/format'
import { useImUi } from '../context'
import { useConnection, useConversations } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Menu, useContextMenu, type MenuEntry } from '../widgets/Menu'
import { Page } from '../widgets/Page'
import { Badge } from '../widgets/UnreadBadge'

export interface ImConversationListProps {
  /** 点会话。不传时：在 ImWorkspace 里主区打开聊天，单页组件模式下走 `callbacks.onOpenConversation`。 */
  onOpen?: (conversation: ImConversation) => void
  /** 标题栏「+」菜单：发起群聊、添加朋友（B 期）。 */
  showAddMenu?: boolean
  /** 顶部搜索框（C 期接全局搜索）。 */
  showSearch?: boolean
  /** 当前选中的会话 id（宽屏高亮）；ImWorkspace 里自动取主区打开的会话。 */
  selectedId?: number | null
}

function errorText(e: unknown, fallback: string) {
  return e instanceof ImApiError && e.message ? e.message : fallback
}

function Row({ c, selected, onOpen }: { c: ImConversation; selected: boolean; onOpen: () => void }) {
  const { im, strings: s } = useImUi()
  const { toast, confirm } = useFeedback()
  const menu = useContextMenu()
  const title = conversationTitle(c, s)
  const sum = conversationSummary(c, s)
  const g = c.group
  const run = async (f: () => Promise<void>) => { try { await f() } catch (e) { toast(errorText(e, s.operationFailed)) } }
  const entries: MenuEntry[] = [
    { label: c.pinned ? s.unpin : s.pin, onSelect: () => run(() => im.setPinned(c.id, !c.pinned)) },
    { label: c.muted ? s.unmute : s.mute, onSelect: () => run(() => im.setMuted(c.id, !c.muted)) },
    {
      label: s.deleteConversation, danger: true,
      onSelect: async () => {
        if (await confirm({ title: s.deleteConversation, content: s.deleteConversationConfirm, danger: true })) run(() => im.deleteConversation(c.id))
      },
    },
  ]
  return (
    <li className={`gkim-conv${c.pinned ? ' gkim-conv--pinned' : ''}${selected ? ' gkim-conv--selected' : ''}`}>
      <button type="button" className="gkim-conv__btn" onClick={onOpen} aria-current={selected || undefined}
        aria-label={c.unread > 0 ? `${title}，${c.unread} 条未读` : title} {...menu.bind}>
        <span className="gkim-conv__avatar">
          {/* 九宫格群头像 B 期接入；先用单色块。 */}
          <Avatar id={g?.groupId ?? c.peer?.userId ?? ''} name={title} url={g?.avatarUrl ?? c.peer?.avatarUrl} group={!!g}
            size={undefined} />
          {c.unread > 0 && <span className="gkim-conv__badge"><Badge count={c.unread} dot={c.muted} /></span>}
        </span>
        <span className="gkim-conv__body">
          <span className="gkim-conv__line">
            <span className="gkim-conv__title">{title}</span>
            <span className="gkim-conv__time">{formatConversationTime(c.lastMsgAt, s)}</span>
          </span>
          <span className="gkim-conv__line">
            <span className="gkim-conv__preview">
              {sum.atMe && <span className="gkim-conv__at">{sum.atMe}</span>}{sum.text}
            </span>
            {c.muted && <span className="gkim-conv__muted" aria-label={s.mute}><Icon name="mute" size={14} /></span>}
          </span>
        </span>
      </button>
      {menu.at && <Menu entries={entries} x={menu.at.x} y={menu.at.y} onClose={menu.close} label={title} />}
    </li>
  )
}

/** 会话列表：置顶、未读、免打扰、断线横条、右键（触屏长按）置顶 / 免打扰 / 删除、全部已读。同 Flutter `ImConversationListPage`。 */
export function ImConversationList({ onOpen, showAddMenu = true, showSearch = true, selectedId }: ImConversationListProps) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const convs = useConversations()
  const conn = useConnection()
  const nav = useNavContext()
  const frame = useFrame()
  const [busy, setBusy] = useState(false)
  void showAddMenu // B 期接「发起群聊 / 添加朋友」。
  void showSearch // C 期接全局搜索。
  const mainChat = nav.state.main?.name === 'chat' ? nav.state.main.target : null
  const selected = selectedId !== undefined ? selectedId : mainChat?.conversation?.id ?? null
  const open = (c: ImConversation) => (onOpen ? onOpen(c) : nav.open({ name: 'chat', target: { conversation: c } }))
  const anyUnread = convs.some((c) => c.unread > 0)
  const markAll = async () => {
    setBusy(true)
    try { await im.markAllRead() } catch (e) { toast(errorText(e, s.operationFailed)) } finally { setBusy(false) }
  }
  const markAllBtn = (
    // 总未读不含免打扰会话，按各会话判断，免打扰的也能一键清掉。
    <button type="button" className="gkim-iconbtn" aria-label={s.markAllRead} title={s.markAllRead}
      disabled={!anyUnread || busy} onClick={markAll}><Icon name="checkAll" /></button>
  )
  const banner = conn === 'disconnected'
    ? <div className="gkim-banner gkim-banner--danger" role="status">{s.disconnected}</div>
    : null
  const list = convs.length === 0
    ? <div className="gkim-empty gkim-grow">{s.emptyConversations}</div>
    : (
      <ul className="gkim-conv-list" aria-label={s.conversationsTitle}>
        {convs.map((c) => <Row key={c.id} c={c} selected={c.id === selected} onOpen={() => open(c)} />)}
      </ul>
    )
  // 宽屏列表栏不画标题（导航条上已有「消息」），窄屏与单页组件画标题栏。
  if (frame.kind === 'list') {
    return (
      <div className="gkim-listpane">
        <div className="gkim-listpane__head">
          <h2 className="gkim-sr-only">{s.conversationsTitle}</h2>
          <div className="gkim-grow" />
          {markAllBtn}
        </div>
        {banner}
        {list}
      </div>
    )
  }
  return <Page title={s.conversationsTitle} actions={markAllBtn} banner={banner}>{list}</Page>
}

