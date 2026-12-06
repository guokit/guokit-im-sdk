import { useEffect, useRef, type KeyboardEvent, type ReactNode } from 'react'
import { ImApiError, type ImConversation, type ImMessage } from '@guokit-dev/im'
import { anchorTarget } from '../../core/chatController'
import { highlightParts } from '../../core/searchSnippet'
import type { ImUiStrings } from '../../core/strings'
import type { ChatRouteTarget, ImNavigator, ImRoute } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { ImGroupAvatar } from '../widgets/GroupAvatar'
import { Icon } from '../widgets/Icon'

/** 关键词客户端拦在 50 字（服务端超长是拒绝，不截断）。 */
export const KEYWORD_MAX = 50
/** 输入停这么久才搜。 */
export const DEBOUNCE_MS = 300

export const isRateLimited = (e: unknown) => e instanceof ImApiError && e.code === 'IM_RATE_LIMITED'

export function errorText(e: unknown, s: ImUiStrings): string {
  return e instanceof ImApiError && e.message ? e.message : s.operationFailed
}

/** 关键词高亮（不区分大小写，全部命中都标）。 */
export function Hl({ text, kw }: { text: string; kw: string }) {
  return (
    <>
      {highlightParts(text, kw).map((p, i) => (p.hit ? <mark key={i} className="gkim-search__hl">{p.text}</mark> : p.text))}
    </>
  )
}

/** 圆角搜索输入框：放大镜 + 输入 + 清除。 */
export function SearchField({ value, onChange, autoFocus, label, onKeyDown }: {
  value: string
  onChange: (v: string) => void
  autoFocus?: boolean
  label: string
  onKeyDown?: (e: KeyboardEvent<HTMLInputElement>) => void
}) {
  const ref = useRef<HTMLInputElement>(null)
  // 抽屉、窄屏页先挂载再显示，autoFocus 属性在 hidden 节点上无效，挂载后补一次。
  useEffect(() => { if (autoFocus) ref.current?.focus() }, [autoFocus])
  return (
    <label className="gkim-search__field">
      <Icon name="search" size={16} />
      <input ref={ref} type="search" enterKeyHint="search" aria-label={label} placeholder={label} maxLength={KEYWORD_MAX}
        value={value} onChange={(e) => onChange(e.target.value)} onKeyDown={onKeyDown} />
      {value !== '' && (
        <button type="button" className="gkim-search__clear" aria-label={label} tabIndex={-1}
          onClick={() => { onChange(''); ref.current?.focus() }}><Icon name="close" size={12} /></button>
      )}
    </label>
  )
}

/** 一行结果：左头像，右标题（可带时间）+ 副标题。 */
export function SearchRow({ avatar, title, time, subtitle, onClick, selected, small }: {
  avatar: ReactNode
  title: ReactNode
  time?: string
  subtitle?: ReactNode
  onClick: () => void
  selected?: boolean
  /** 会话内搜索：标题是发送人名，小一号灰色；副标题是正文，最多两行。 */
  small?: boolean
}) {
  return (
    <li className={`gkim-search__row${small ? ' gkim-search__row--small' : ''}${selected ? ' gkim-search__row--selected' : ''}`}>
      <button type="button" className="gkim-search__rowbtn" onClick={onClick} aria-current={selected || undefined}>
        {avatar}
        <span className="gkim-search__rowbody">
          <span className="gkim-search__rowline">
            <span className="gkim-search__rowtitle">{title}</span>
            {time && <span className="gkim-search__rowtime">{time}</span>}
          </span>
          {subtitle !== undefined && <span className="gkim-search__rowsub">{subtitle}</span>}
        </span>
      </button>
    </li>
  )
}

/** 结果块底部的一行：文字按钮（查看更多、继续加载、点击重试）或提示，loading 时带转圈。 */
export function SearchFooter({ text, onClick, loading, accent }: { text: string; onClick?: () => void; loading?: boolean; accent?: boolean }) {
  const cls = `gkim-search__foot${accent ? ' gkim-search__foot--accent' : ''}`
  const inner = <>{loading && <span className="gkim-search__spinner" aria-hidden="true" />}{text}</>
  if (onClick && !loading) return <button type="button" className={cls} onClick={onClick}>{inner}</button>
  return <div className={cls} role={loading ? 'status' : undefined} aria-busy={loading || undefined}>{inner}</div>
}

/** 会话头像：没退的群用九宫格，退了的群与单聊用单色块。本地没有会话时用 `fallbackId` 与首字。 */
export function ConversationAvatar({ c, title, fallbackId, group }: { c: ImConversation | null; title: string; fallbackId: string; group?: boolean }) {
  const g = c?.group
  if (g && !g.quit) return <ImGroupAvatar groupId={g.groupId} name={title} url={g.avatarUrl} />
  if (c) return <Avatar id={g?.groupId ?? c.peer?.userId ?? ''} name={title} url={g?.avatarUrl ?? c.peer?.avatarUrl} group={!!g} />
  return <Avatar id={fallbackId} name={title} group={group} />
}

/** 打开某个会话的聊天目标：有本地会话用会话，否则按命中的消息推群或对方；推不出返回 null。 */
export function chatTargetOfHit(m: ImMessage, c: ImConversation | null): ChatRouteTarget | null {
  if (c) return { conversation: c }
  const t = anchorTarget(m, null)
  if (!t) return null
  return t.groupId ? { group: t.groupId } : { peer: t.peerId! }
}

/** 点一条搜索结果：推得出会话对方就进聊天页锚点模式，推不出提示「会话已不存在」（FC §3.5）。返回是否打开了。 */
export function openSearchHit(nav: ImNavigator, toast: (t: string) => void, s: ImUiStrings, m: ImMessage, c: ImConversation | null,
  open: (r: ImRoute) => void = (r) => nav.open(r)): boolean {
  if (!anchorTarget(m, c)) {
    toast(s.conversationGone)
    return false
  }
  open({ name: 'chat', target: c ? { anchor: m, conversation: c } : { anchor: m } })
  return true
}
