import { Fragment, useCallback, useEffect, useLayoutEffect, useRef, type ReactNode } from 'react'
import type { ImMessage } from '@guokit-dev/im'
import type { ChatController, ChatSnapshot } from '../../core/chatController'
import { formatMessageTime, isTipMessage, tipText } from '../../core/format'
import { useImUi } from '../context'
import { CenterTip } from './MessageRow'

export interface MessageListProps {
  ctl: ChatController
  snap: ChatSnapshot
  isGroup: boolean
  nameOf: (userId: string) => string
  renderRow: (m: ImMessage) => ReactNode
  /** 由聊天页调：滚到最新（发送后、本人在别处发的、停在底部附近时来新消息）。 */
  scrollRef: React.MutableRefObject<(() => void) | null>
}

const FIVE_MIN = 5 * 60_000

/**
 * 消息列表：`column-reverse` 的滚动容器，贴底与往前插入保持位置都由浏览器处理；
 * 滚到离顶部 200px 内翻页。每行带 `content-visibility: auto`，代替虚拟滚动。
 */
export function MessageList({ ctl, snap, isGroup, nameOf, renderRow, scrollRef }: MessageListProps) {
  const { im, strings: s } = useImUi()
  const ref = useRef<HTMLDivElement>(null)
  const me = im.currentUserId

  // column-reverse 下 scrollTop 在底部为 0、往上为负。
  const nearTop = (el: HTMLElement) => el.scrollHeight - el.clientHeight + el.scrollTop < 200
  const check = useCallback(() => {
    const el = ref.current
    if (el && snap.hasMore && !snap.loadingMore && nearTop(el)) ctl.loadMore()
  }, [ctl, snap.hasMore, snap.loadingMore])

  // 一页不满一屏时接着翻，直到能滚或没有更早的。
  useLayoutEffect(() => { check() }, [check, snap.messages])

  useEffect(() => {
    scrollRef.current = () => { if (ref.current) ref.current.scrollTop = 0 }
    return () => { scrollRef.current = null }
  }, [scrollRef])

  useEffect(() => ctl.onNewMessage((m) => {
    const el = ref.current
    if (el && (m.isSelf || el.scrollTop > -120)) el.scrollTop = 0
  }), [ctl])

  const now = Date.now()
  const items: ReactNode[] = []
  let prev: number | null = null
  for (const m of snap.messages) {
    if (prev === null || m.createdAt - prev >= FIVE_MIN) {
      items.push(<CenterTip key={`t-${m.clientMsgId}`} text={formatMessageTime(m.createdAt, s, now)} />)
    }
    prev = m.createdAt
    if (isTipMessage(m)) {
      items.push(<CenterTip key={m.clientMsgId} text={tipText(m, s, { nameOf, me, isGroup })} />)
      continue
    }
    items.push(<Fragment key={m.clientMsgId}>{renderRow(m)}</Fragment>)
  }

  return (
    <div className="gkim-msglist" ref={ref} onScroll={check} role="log" aria-live="polite" aria-relevant="additions">
      <div className="gkim-msglist__inner">
        {snap.loadingMore && <span className="gkim-msglist__spinner" role="img" aria-label="…" />}
        {items}
      </div>
    </div>
  )
}
