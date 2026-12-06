import { useMemo, useState } from 'react'
import type { ImFriend } from '@guokit-dev/im'
import { indexSections } from '../../core/pinyinIndex'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { IndexedList } from '../widgets/IndexedList'
import { Page } from '../widgets/Page'
import { errorText, useMembers } from './shared'

const MAX = 50
/** 临时文案（strings.ts 还没有这个键）：右栏「已选 N 人 · 最多 50 人」。 */

const friendName = (f: ImFriend) => f.remark || f.nickname || f.userId

/**
 * 选择好友（设计稿 11，口径同 Flutter `ImSelectFriendsPage`）：左边首字母分节勾选、右边已选。
 * 不传 groupId 是发起群聊（选 1–50 人，建好打开群聊）；传了是邀请进群（已在群里的置灰）。
 * 有人没能加入时提示「N 人未能加入」。
 */
export function SelectFriendsDialog({ groupId }: { groupId?: string }) {
  const { im, me, strings: s } = useImUi()
  const { toast } = useFeedback()
  const nav = useNavContext()
  const frame = useFrame()
  const friends = useFriends()
  const invite = groupId !== undefined
  // 邀请模式才拉成员，用来置灰已在群里的人。
  const { map } = useMembers(groupId ?? null)
  const existing = useMemo(() => new Set(invite ? [...map.keys()].map((k) => k.toLowerCase()) : []), [map, invite])
  const [picked, setPicked] = useState<ImFriend[]>([])
  const [query, setQuery] = useState('')
  const [busy, setBusy] = useState(false)

  const inGroup = (f: ImFriend) => existing.has(f.userId.toLowerCase())
  const isPicked = (f: ImFriend) => picked.some((p) => p.userId === f.userId)
  const toggle = (f: ImFriend) => {
    if (inGroup(f)) return
    setPicked((list) => list.some((p) => p.userId === f.userId)
      ? list.filter((p) => p.userId !== f.userId)
      : list.length < MAX ? [...list, f] : list)
  }
  const q = query.trim().toLowerCase()
  const sections = useMemo(() => {
    const visible = q ? friends.filter((f) => f.remark.toLowerCase().includes(q) || f.nickname.toLowerCase().includes(q)) : friends
    return indexSections(visible, friendName, (f) => f.userId)
  }, [friends, q])

  /** 默认群名：「我的昵称、前两位所选的昵称」，超 64 字截断（服务端不补群名）。 */
  const defaultName = () => {
    const parts = [...(me.nickname ? [me.nickname] : []), ...picked.slice(0, 2).map((f) => f.nickname || f.userId)]
    return Array.from(parts.join(s.groupNameSeparator)).slice(0, 64).join('')
  }

  const done = async () => {
    const ids = picked.map((f) => f.userId)
    setBusy(true)
    try {
      if (groupId !== undefined) {
        const r = await im.addGroupMembers(groupId, ids)
        if (r.skipped.length) toast(fill(s.skippedMembers, { n: r.skipped.length }))
        frame.close()
      } else {
        const r = await im.createGroup({ name: defaultName(), members: ids })
        if (r.skipped.length) toast(fill(s.skippedMembers, { n: r.skipped.length }))
        frame.close()
        nav.open({ name: 'chat', target: { group: r.group.groupId } })
      }
    } catch (e) {
      setBusy(false)
      toast(errorText(e, s))
    }
  }

  return (
    <Page title={invite ? s.inviteToGroup : s.startGroupChat} className="gkim-selfriends" scroll={false}
      footer={<>
        <button type="button" className="gkim-btn" onClick={frame.close}>{s.cancel}</button>
        <button type="button" className="gkim-btn gkim-btn--primary" disabled={!picked.length || busy} onClick={done}>
          {picked.length ? fill(s.doneWithCount, { n: picked.length }) : s.done}
        </button>
      </>}>
      <div className="gkim-selfriends__panes">
        <div className="gkim-selfriends__left">
          <div className="gkim-gsearch">
            <Icon name="search" size={16} />
            <input type="search" placeholder={s.searchFriends} aria-label={s.searchFriends} value={query} onChange={(e) => setQuery(e.target.value)} />
          </div>
          <IndexedList sections={sections} keyOf={(f) => f.userId}
            renderItem={(f) => {
              const disabled = inGroup(f)
              const name = friendName(f)
              return (
                <label className={`gkim-selfriends__row${disabled ? ' gkim-selfriends__row--off' : ''}`}>
                  <input type="checkbox" checked={disabled || isPicked(f)} disabled={disabled} onChange={() => toggle(f)} aria-label={name} />
                  <Avatar id={f.userId} name={name} url={f.avatarUrl || undefined} size={36} />
                  <span className="gkim-selfriends__name">{name}</span>
                  {disabled && <span className="gkim-selfriends__in">{s.alreadyInGroup}</span>}
                </label>
              )
            }} />
        </div>
        <div className="gkim-selfriends__right">
          <div className="gkim-selfriends__count">{fill(s.selectedCount, { n: picked.length, max: MAX })}</div>
          <ul className="gkim-selfriends__picked" aria-label={s.selectFriendsTitle}>
            {picked.map((f) => {
              const name = friendName(f)
              return (
                <li key={f.userId} className="gkim-selfriends__chip">
                  <Avatar id={f.userId} name={name} url={f.avatarUrl || undefined} size={32} />
                  <span className="gkim-selfriends__name">{name}</span>
                  <button type="button" className="gkim-iconbtn gkim-selfriends__x" aria-label={`${s.removeMember} ${name}`} onClick={() => toggle(f)}>
                    <Icon name="close" size={16} />
                  </button>
                </li>
              )
            })}
          </ul>
        </div>
      </div>
    </Page>
  )
}
