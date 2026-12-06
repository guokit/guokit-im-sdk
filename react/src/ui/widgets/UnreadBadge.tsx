import type { ReactNode } from 'react'
import { useTotalUnread } from '../hooks'

/** 未读角标：数字（超过 99 显示 99+）或小红点。count 为 0 且不是 dot 时不渲染。 */
export function Badge({ count = 0, dot = false, muted = false }: { count?: number; dot?: boolean; muted?: boolean }) {
  if (dot) return <span className="gkim-badge gkim-badge--dot" aria-hidden="true" />
  if (count <= 0) return null
  return <span className={`gkim-badge${muted ? ' gkim-badge--muted' : ''}`}>{count > 99 ? '99+' : count}</span>
}

/** 在宿主自己的图标（如底部「消息」tab）右上角叠总未读角标，同 Flutter `ImUnreadBadge`。 */
export function ImUnreadBadge({ children }: { children: ReactNode }) {
  const n = useTotalUnread()
  return (
    <span className="gkim-badge-anchor">
      {children}
      <Badge count={n} />
    </span>
  )
}
