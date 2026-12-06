import { memo, useRef, type MouseEvent, type ReactNode, type TouchEvent } from 'react'
import type { ImMessage } from '@guokit-dev/im'
import { useImUi } from '../context'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { MessageContent, type BubbleProps } from './bubbles'

/** 居中灰色提示：撤回、群变动、时间分隔共用。 */
export function CenterTip({ text }: { text: string }) {
  return <div className="gkim-tip">{text}</div>
}

export interface MessageRowProps extends Omit<BubbleProps, 'message'> {
  message: ImMessage
  senderName: string
  senderAvatarUrl: string
  /** 群聊里对方的消息在气泡上方显示名字。 */
  showName: boolean
  /** 本人已确认消息的已读状态；null 不显示。 */
  read: boolean | null
  onResend?: (m: ImMessage) => void
  onAvatarClick?: (userId: string) => void
  /** 右键 / 触屏长按气泡。 */
  onMenu?: (m: ImMessage, x: number, y: number) => void
  /** 悬停操作条（A4），由聊天页按消息生成。 */
  hoverBar?: ReactNode
}

/** 聊天页的一条普通消息：头像、群里对方的名字、气泡、发送状态、已读 / 未读、「AI 生成」。同 Flutter `ImMessageRow`。 */
export const MessageRow = memo(function MessageRow(p: MessageRowProps) {
  const { strings: s } = useImUi()
  const { toast } = useFeedback()
  const m = p.message
  const self = m.isSelf
  // 自己、系统与客服坐席（`@` 开头）的头像不响应。
  const tappable = !self && !m.from.startsWith('@') && p.onAvatarClick
  let status: ReactNode = null
  if (m.status === 'sending') status = <span className="gkim-row__sending" role="img" aria-label="…" />
  else if (m.status === 'failed' || m.status === 'rejected') {
    const rejected = m.status === 'rejected'
    status = (
      <button type="button" className="gkim-row__status" aria-label={rejected ? s.sendRejected : s.operationFailed}
        title={rejected ? (m.errorMessage || s.sendRejected) : undefined}
        onClick={() => (rejected ? toast(m.errorMessage || s.sendRejected) : p.onResend?.(m))}>
        <Icon name={rejected ? 'alert' : 'retry'} size={18} />
      </button>
    )
  }
  // 触屏长按 500ms 出同一个菜单（窄屏没有悬停条）。
  const press = useRef<{ t: ReturnType<typeof setTimeout>; x: number; y: number } | null>(null)
  const touchStart = (e: TouchEvent) => {
    if (!p.onMenu) return
    const t = e.touches[0]
    const x = t.clientX, y = t.clientY
    press.current = { x, y, t: setTimeout(() => { press.current = null; p.onMenu!(m, x, y) }, 500) }
  }
  const touchMove = (e: TouchEvent) => {
    const c = press.current, t = e.touches[0]
    if (c && Math.hypot(t.clientX - c.x, t.clientY - c.y) > 10) { clearTimeout(c.t); press.current = null }
  }
  const touchEnd = () => { if (press.current) { clearTimeout(press.current.t); press.current = null } }
  const menu = (e: MouseEvent) => {
    if (!p.onMenu) return
    e.preventDefault()
    p.onMenu(m, e.clientX, e.clientY)
  }
  return (
    <div className={`gkim-row${self ? ' gkim-row--self' : ''}`} data-cid={m.clientMsgId}>
      <Avatar id={m.from} name={p.senderName} url={p.senderAvatarUrl}
        onClick={tappable ? () => p.onAvatarClick!(m.from) : undefined} />
      <div className="gkim-row__col">
        {p.showName && !self && <span className="gkim-row__name">{p.senderName}</span>}
        <div className="gkim-row__line">
          {self && status}
          <div className="gkim-row__bubble" onContextMenu={menu} onTouchStart={touchStart} onTouchMove={touchMove} onTouchEnd={touchEnd}>
            <MessageContent message={m} localUrl={p.localUrl} progress={p.progress} playing={p.playing}
              onImageClick={p.onImageClick} onVideoClick={p.onVideoClick} onVoiceClick={p.onVoiceClick} />
            {p.hoverBar}
          </div>
          {!self && status}
        </div>
        {p.read !== null && self && <span className={`gkim-row__meta${p.read ? '' : ' gkim-row__meta--unread'}`}>{p.read ? s.read : s.unreadMark}</span>}
        {m.isBot && <span className="gkim-row__meta">{s.aiGenerated}</span>}
      </div>
    </div>
  )
})
