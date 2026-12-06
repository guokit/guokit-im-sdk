import { useCallback, useEffect, useMemo, useState, useSyncExternalStore, type ReactNode } from 'react'
import { ImApiError, type ImConversation, type ImGroup, type ImGroupMember } from '@guokit-dev/im'
import { MemberCache } from '../../core/memberCache'
import { fill, type ImUiStrings } from '../../core/strings'
import { useIm } from '../context'
import { useConversations } from '../hooks'

const noSub = () => () => {}
const EMPTY_MEMBERS: ReadonlyMap<string, ImGroupMember> = new Map()

export function sameId(a: string, b: string): boolean {
  return a.toLowerCase() === b.toLowerCase()
}

export function errorText(e: unknown, s: ImUiStrings): string {
  return e instanceof ImApiError && e.message ? e.message : s.operationFailed
}

/** 成员显示名：昵称为空时用 userId。 */
export function memberName(m: ImGroupMember): string {
  return m.nickname !== '' ? m.nickname : m.userId
}

/** 角色标签：2 群主、1 管理员、0 成员。 */
export function roleName(role: number, s: ImUiStrings): string {
  return role === 2 ? s.roleOwner : role === 1 ? s.roleAdmin : s.roleMember
}

/** 剩余时长：不足 1 小时按分钟、不足 1 天按小时、再长按天，都向上取整（同 Flutter `remainingText`）。 */
export function remainingText(ms: number, s: ImUiStrings): string {
  const m = Math.max(1, Math.ceil(ms / 60_000))
  if (m < 60) return fill(s.durationMinutes, { n: m })
  const h = Math.ceil(m / 60)
  if (h < 24) return fill(s.durationHours, { n: h })
  return fill(s.durationDays, { n: Math.ceil(h / 24) })
}

const two = (n: number) => String(n).padStart(2, '0')

/** 本地日期「年/月/日」，可选带「时:分」。 */
export function ymd(ms: number, withTime = false): string {
  const d = new Date(ms)
  const day = `${d.getFullYear()}/${two(d.getMonth() + 1)}/${two(d.getDate())}`
  return withTime ? `${day} ${two(d.getHours())}:${two(d.getMinutes())}` : day
}

/**
 * 群资料：进来拉一次，收到本群的 `groupChanged` 再拉（SDK 不缓存群资料）。
 * 拉失败且还没有数据时给 error。
 */
export function useGroup(groupId: string) {
  const im = useIm()
  const [group, setGroup] = useState<ImGroup | null>(null)
  const [error, setError] = useState<unknown>(null)
  const reload = useCallback(async () => {
    try {
      const g = await im.group(groupId)
      setGroup(g)
      setError(null)
    } catch (e) {
      setError(e)
    }
  }, [im, groupId])
  useEffect(() => {
    void reload()
    return im.on('groupChanged', (c) => { if (sameId(c.groupId, groupId)) void reload() })
  }, [im, groupId, reload])
  return { group, error, reload, setGroup }
}

/** 本页自己的群成员缓存（按进群先后，500 人封顶），群变动时自动重拉。groupId 为 null 时不拉。 */
export function useMembers(groupId: string | null) {
  const im = useIm()
  const [cache, setCache] = useState<MemberCache | null>(null)
  useEffect(() => {
    if (groupId === null) return
    const m = new MemberCache(im, groupId)
    setCache(m)
    m.start()
    return () => { m.dispose(); setCache(null) }
  }, [im, groupId])
  const map = useSyncExternalStore(cache?.subscribe ?? noSub, cache?.getSnapshot ?? (() => EMPTY_MEMBERS))
  const members = useMemo(() => [...map.values()], [map])
  return { cache, map, members }
}

/** 本地会话里的这个群（免打扰、置顶、清空记录用）；还没有会话时为 null。 */
export function useGroupConversation(groupId: string): ImConversation | null {
  const convs = useConversations()
  return convs.find((c) => c.group !== null && sameId(c.group.groupId, groupId)) ?? null
}

/** 开关（role=switch）。 */
export function Switch({ label, checked, onChange, disabled }: { label: string; checked: boolean; onChange: (v: boolean) => void; disabled?: boolean }) {
  return (
    <button type="button" role="switch" aria-checked={checked} aria-label={label} disabled={disabled}
      className={`gkim-gswitch${checked ? ' gkim-gswitch--on' : ''}`} onClick={() => onChange(!checked)}>
      <span className="gkim-gswitch__knob" />
    </button>
  )
}

/** 设置行：标题 + 右侧值或开关；传了 onClick 就是可点的行。 */
export function SettingRow({ title, value, sub, trailing, onClick }: { title: string; value?: ReactNode; sub?: ReactNode; trailing?: ReactNode; onClick?: () => void }) {
  const inner = (
    <>
      <span className="gkim-gset__text">
        <span className="gkim-gset__title">{title}</span>
        {sub && <span className="gkim-gset__sub">{sub}</span>}
      </span>
      {value !== undefined && <span className="gkim-gset__value">{value}</span>}
      {trailing}
      {onClick && <span className="gkim-gset__chev" aria-hidden="true">›</span>}
    </>
  )
  return onClick
    ? <button type="button" className="gkim-gset gkim-gset--btn" onClick={onClick}>{inner}</button>
    : <div className="gkim-gset">{inner}</div>
}
