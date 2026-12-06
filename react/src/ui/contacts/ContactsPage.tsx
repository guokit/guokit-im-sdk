import { useMemo, useState } from 'react'
import type { ImFriend } from '@guokit-dev/im'
import { indexSections } from '../../core/pinyinIndex'
import { useImUi } from '../context'
import { useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { Icon } from '../widgets/Icon'
import { IndexedList } from '../widgets/IndexedList'
import { Page } from '../widgets/Page'
import { Badge } from '../widgets/UnreadBadge'
import { friendDisplayName, openUserCard, useFriendGroups, usePendingCount } from './shared'

export interface ImContactsProps {
  /** 点好友。不传时：宿主传了 `onAvatarTap` 走宿主；否则 ImWorkspace 宽屏在主区打开资料卡，其他情况打开资料卡抽屉。 */
  onSelect?: (userId: string) => void
}

function Entry({ label, tone, badge = 0, onClick }: { label: string; tone: string; badge?: number; onClick: () => void }) {
  return (
    <button type="button" className="gkim-contacts__entry" onClick={onClick}>
      <span className={`gkim-contacts__entry-icon gkim-contacts__entry-icon--${tone}`} aria-hidden="true">{label.slice(0, 1)}</span>
      <span className="gkim-contacts__entry-label">{label}</span>
      {badge > 0 && <Badge count={badge} />}
    </button>
  )
}

/**
 * 通讯录：本地搜索（备注、昵称）、「新的朋友 / 群聊 / 黑名单」入口、分组筛选、好友按首字母分节 + 索引条
 * （设计稿 07，口径同 FB §4.3）。好友来自内存快照，冷启动先空，对账完刷新。
 */
export function ImContacts({ onSelect }: ImContactsProps) {
  const { im, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const friends = useFriends()
  const [groups] = useFriendGroups(im)
  const pending = usePendingCount(im)
  const [query, setQuery] = useState('')
  const [group, setGroup] = useState<number | null>(null)
  // 选中的分组被删了就回到「全部」。
  const curGroup = group !== null && groups?.some((g) => g.id === group) ? group : null

  const q = query.trim().toLowerCase()
  const visible = useMemo(() => friends.filter((f) =>
    (curGroup === null || f.groupIds.includes(curGroup)) &&
    (q === '' || f.remark.toLowerCase().includes(q) || f.nickname.toLowerCase().includes(q))), [friends, curGroup, q])
  const sections = useMemo(() => indexSections(visible, friendDisplayName, (f) => f.userId), [visible])
  const counts = useMemo(() => {
    const m = new Map<number, number>()
    for (const f of friends) for (const id of f.groupIds) m.set(id, (m.get(id) ?? 0) + 1)
    return m
  }, [friends])

  const selected = nav.state.main?.name === 'contactProfile' ? nav.state.main.userId : null
  // 宽屏工作区：主区资料卡；其他（窄屏、单页组件）：资料卡抽屉 / 整页。
  const inWide = frame.kind === 'list'
  const select = (f: ImFriend) => {
    if (onSelect) { onSelect(f.userId); return }
    openUserCard({ im, callbacks, nav }, f.userId, undefined, inWide ? 'contactProfile' : 'userCard')
  }
  const addBtn = (
    <button type="button" className="gkim-iconbtn" aria-label={s.addFriend} title={s.addFriend}
      onClick={() => nav.open({ name: 'addFriend' })}><Icon name="userPlus" /></button>
  )
  const search = (
    <label className="gkim-contacts__search">
      <Icon name="search" size={18} />
      <input type="search" value={query} placeholder={s.contactsSearchHint} aria-label={s.contactsSearchHint}
        onChange={(e) => setQuery(e.target.value)} />
    </label>
  )

  const header = (
    <>
      {!inWide && <div className="gkim-contacts__searchbar">{search}</div>}
      {q === '' && (
        <>
          <div className="gkim-contacts__entries">
            <Entry label={s.newFriends} tone="new" badge={pending} onClick={() => nav.open({ name: 'newFriends' })} />
            <Entry label={s.groupChats} tone="group" onClick={() => nav.open({ name: 'groupChats' })} />
            <Entry label={s.blocklist} tone="block" onClick={() => nav.open({ name: 'blocklist' })} />
          </div>
          {groups && groups.length > 0 && (
            <div className="gkim-contacts__chips" role="group" aria-label={s.friendGroupsTitle}>
              <button type="button" className="gkim-chip" aria-pressed={curGroup === null} onClick={() => setGroup(null)}>
                {s.allFriends} {friends.length}
              </button>
              {groups.map((g) => (
                <button key={g.id} type="button" className="gkim-chip" aria-pressed={curGroup === g.id} onClick={() => setGroup(g.id)}>
                  {g.name} {counts.get(g.id) ?? 0}
                </button>
              ))}
            </div>
          )}
        </>
      )}
    </>
  )

  const list = (
    <IndexedList<ImFriend>
      className="gkim-contacts"
      sections={sections}
      keyOf={(f) => f.userId}
      header={header}
      footer={visible.length === 0 ? <div className="gkim-empty gkim-contacts__empty">{s.emptyContacts}</div> : null}
      renderItem={(f) => {
        const name = friendDisplayName(f)
        const on = f.userId === selected
        return (
          <button type="button" className={`gkim-friend${on ? ' gkim-friend--selected' : ''}`} aria-current={on || undefined}
            onClick={() => select(f)}>
            <Avatar id={f.userId} name={name} url={f.avatarUrl} />
            <span className="gkim-friend__name">{name}</span>
            {f.remark !== '' && f.nickname !== '' && <span className="gkim-friend__sub">（{f.nickname}）</span>}
          </button>
        )
      }}
    />
  )

  // 宽屏列表栏不画标题（导航条上已有「通讯录」），顶上是搜索框 + 添加朋友（设计稿 07）。
  if (inWide) {
    return (
      <div className="gkim-listpane">
        <div className="gkim-listpane__head">
          <h2 className="gkim-sr-only">{s.contactsTitle}</h2>
          {search}
          {addBtn}
        </div>
        {list}
      </div>
    )
  }
  return <Page title={s.contactsTitle} actions={addBtn} scroll={false}>{list}</Page>
}
