import { Fragment, useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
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
const EDGE = 200
/** 锚点行的高亮停留时长，之后由 CSS 过渡淡出（FC §3.5）。 */
const HIGHLIGHT_MS = 1500

/**
 * 消息列表，两种形态（换锚点时聊天页按锚点重挂本组件）：
 * - 普通：`column-reverse` 的滚动容器，贴底与往前插入保持位置都由浏览器处理；滚到离顶部 200px 内翻页。
 * - 锚点模式：正向 `column`，首帧把锚点行放到视口中间；往前插入时按锚点行的位移手工补偿；
 *   顶部 200px 内 loadMore、底部 200px 内 loadNewer，拉到最新后用户滚到底边自然退出。退出时硬切回普通形态并贴底。
 * 每行带 `content-visibility: auto`，代替虚拟滚动（锚点模式关掉，免得占位高度变化打乱补偿）。
 */
export function MessageList({ ctl, snap, isGroup, nameOf, renderRow, scrollRef }: MessageListProps) {
  const { im, strings: s } = useImUi()
  const ref = useRef<HTMLDivElement>(null)
  const anchorRef = useRef<HTMLDivElement>(null)
  const me = im.currentUserId
  const anchored = snap.anchor !== null

  // 锚点行上次布局时的 offsetTop（null = 还没定位）；本组件自己设的 scrollTop，用来区分程序滚动与用户滚动。
  const anchorTop = useRef<number | null>(null)
  const autoTop = useRef<number | null>(null)
  const setTop = (el: HTMLElement, v: number) => {
    el.scrollTop = v
    autoTop.current = el.scrollTop
  }
  const [highlight, setHighlight] = useState(anchored)
  useEffect(() => {
    if (!highlight) return
    const t = setTimeout(() => setHighlight(false), HIGHLIGHT_MS)
    return () => clearTimeout(t)
  }, [highlight])

  // 普通：column-reverse 下 scrollTop 在底部为 0、往上为负。锚点：正向，顶部为 0。
  const check = useCallback((byUser: boolean) => {
    const el = ref.current
    if (!el) return
    if (!anchored) {
      if (snap.hasMore && !snap.loadingMore && el.scrollHeight - el.clientHeight + el.scrollTop < EDGE) ctl.loadMore()
      return
    }
    if (snap.hasMore && !snap.loadingMore && el.scrollTop < EDGE) ctl.loadMore()
    const toBottom = el.scrollHeight - el.clientHeight - el.scrollTop
    if (snap.hasNewer) {
      if (!snap.loadingNewer && toBottom < EDGE) ctl.loadNewer()
    } else if (byUser && toBottom < 2) {
      // 只认用户滚到底边；进场就在最新几条时不立即退出，免得定位丢失。
      void ctl.settleAtLatest()
    }
  }, [ctl, anchored, snap.hasMore, snap.loadingMore, snap.hasNewer, snap.loadingNewer])

  const onScroll = () => {
    const el = ref.current
    if (!el) return
    const byUser = autoTop.current === null || Math.abs(el.scrollTop - autoTop.current) >= 1
    autoTop.current = null
    check(byUser)
  }

  // 锚点模式：首帧定位、锚点之上插入内容后补偿。自然退出时硬切回 column-reverse 并贴底。
  const wasAnchored = useRef(anchored)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    if (!anchored) {
      if (wasAnchored.current) setTop(el, 0)
      wasAnchored.current = false
      anchorTop.current = null
      return
    }
    const a = anchorRef.current
    if (!a) return
    if (anchorTop.current === null) {
      // 等价于 scrollIntoView({ block: 'center' })，但只滚本列表、不带着宿主页面滚。
      setTop(el, a.offsetTop - (el.clientHeight - a.offsetHeight) / 2)
    } else if (a.offsetTop !== anchorTop.current) {
      // 锚点之上插入了内容（更早的一页、顶部转圈）：按位移补偿，视口里的内容不动。
      setTop(el, el.scrollTop + a.offsetTop - anchorTop.current)
    }
    anchorTop.current = a.offsetTop
  }, [anchored, snap.messages, snap.loadingMore, snap.loadingNewer])

  // 一页不满一屏时接着翻，直到能滚或没有更多。
  useLayoutEffect(() => { check(false) }, [check, snap.messages])

  useEffect(() => {
    scrollRef.current = () => { if (ref.current && !anchored) ref.current.scrollTop = 0 }
    return () => { scrollRef.current = null }
  }, [scrollRef, anchored])

  // 锚点模式下新消息不进列表（控制器仍会回调），不滚。
  useEffect(() => ctl.onNewMessage((m) => {
    if (ctl.getSnapshot().anchor !== null) return
    const el = ref.current
    if (el && (m.isSelf || el.scrollTop > -120)) el.scrollTop = 0
  }), [ctl])

  const now = Date.now()
  const items: ReactNode[] = []
  let prev: number | null = null
  const anchorId = snap.anchor?.clientMsgId
  for (const m of snap.messages) {
    if (prev === null || m.createdAt - prev >= FIVE_MIN) {
      items.push(<CenterTip key={`t-${m.clientMsgId}`} text={formatMessageTime(m.createdAt, s, now)} />)
    }
    prev = m.createdAt
    const row = isTipMessage(m) ? <CenterTip text={tipText(m, s, { nameOf, me, isGroup })} /> : renderRow(m)
    items.push(m.clientMsgId === anchorId
      ? <div key={m.clientMsgId} ref={anchorRef} className={`gkim-msglist__anchor${highlight ? ' gkim-msglist__anchor--hl' : ''}`}>{row}</div>
      : <Fragment key={m.clientMsgId}>{row}</Fragment>)
  }

  return (
    <div className={`gkim-msglist${anchored ? ' gkim-msglist--anchored' : ''}`} ref={ref} onScroll={onScroll}
      onWheel={anchored ? (e) => { if (e.deltaY > 0) check(true) } : undefined}
      role="log" aria-live="polite" aria-relevant="additions">
      <div className="gkim-msglist__inner">
        {snap.loadingMore && <span className="gkim-msglist__spinner" role="img" aria-label="…" />}
        {items}
        {anchored && snap.loadingNewer && <span className="gkim-msglist__spinner" role="img" aria-label="…" />}
      </div>
    </div>
  )
}
