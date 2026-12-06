import { useEffect, useRef, useState, useSyncExternalStore } from 'react'
import type { ImGroupMember } from '@guokit-dev/im'
import { GroupAvatarCache } from '../../core/groupAvatarCache'
import { useIm } from '../context'
import { Avatar, avatarColor, avatarInitial } from './Avatar'

export interface ImGroupAvatarProps {
  groupId: string
  /** 群名，单色块兜底时取首字。 */
  name?: string
  /** 群头像；非空时直接用，不拉成员。 */
  url?: string
  /** 边长 px；不传时用 `--gkim-avatar-size`（会话列表里是放大后的尺寸）。 */
  size?: number
}

/** 九宫格本体：最多前 9 人，1–4 人两列、5–9 人三列，内边距与格间距 2px。 */
export function GroupGrid({ members, label, size }: { members: ImGroupMember[]; label: string; size?: number }) {
  const list = members.slice(0, 9)
  const cols = list.length <= 4 ? 2 : 3
  const style: Record<string, string> = { ['--gkim-grid-cols']: String(cols) }
  if (size) style['--gkim-av'] = `${size}px`
  return (
    <span className="gkim-avatar gkim-avatar--group gkim-groupgrid" role="img" aria-label={label} style={style}
      data-cols={cols}>
      <span className="gkim-groupgrid__tiles">
        {list.map((m) => (
          <span key={m.userId} className="gkim-groupgrid__tile">
            {m.avatarUrl
              ? <img src={m.avatarUrl} alt="" onError={(e) => { e.currentTarget.style.display = 'none' }} />
              : null}
            <span style={{ background: avatarColor(m.userId) }}>{avatarInitial(m.nickname, m.userId)}</span>
          </span>
        ))}
      </span>
    </span>
  )
}

/**
 * 九宫格群头像：群设了头像直接用；没设时取前 9 名成员拼格子。滚进视口才拉（同一个 im 共用缓存，
 * 同时最多 3 个请求），进退群或改群头像时重拉；拉不到时退回单色块。同 Flutter `ImGroupAvatar`。
 */
export function ImGroupAvatar({ groupId, name = '', url = '', size }: ImGroupAvatarProps) {
  const im = useIm()
  const cache = GroupAvatarCache.of(im)
  const ref = useRef<HTMLSpanElement>(null)
  const [visible, setVisible] = useState(false)
  const want = !url && !!groupId
  useEffect(() => {
    if (!want || visible) return
    const el = ref.current
    if (!el || typeof IntersectionObserver === 'undefined') { setVisible(true); return }
    const io = new IntersectionObserver((es) => { if (es.some((e) => e.isIntersecting)) setVisible(true) })
    io.observe(el)
    return () => io.disconnect()
  }, [want, visible])
  useEffect(() => {
    if (!want || !visible) return
    cache.attach(groupId)
    return () => cache.detach(groupId)
  }, [cache, groupId, want, visible])
  const members = useSyncExternalStore(cache.subscribe, () => (want ? cache.membersOf(groupId) : undefined), () => undefined)
  const label = name || groupId
  if (want && members?.length) return <GroupGrid members={members} label={label} size={size} />
  return <span ref={ref} className="gkim-groupavatar-slot"><Avatar id={groupId} name={name} url={url || undefined} size={size} group /></span>
}
