import { useCallback, useState } from 'react'
import type { ImGroupMember } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { rememberUser } from '../contacts/shared'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Menu, type MenuEntry, type MenuState } from '../widgets/Menu'
import { Page } from '../widgets/Page'
import { errorText, memberName, remainingText, roleName, useGroup, useMembers, ymd } from './shared'

export interface GroupMembersPageProps {
  groupId: string
  /** 测试用：固定「现在」（毫秒）。 */
  now?: () => number
}

/**
 * 群成员（设计稿 16，口径同 Flutter `ImGroupMembersPage`）：本地搜索已加载的成员（最多 500）、角色与禁言标签。
 * 悬停行出「…」，点开操作菜单：查看资料、设 / 取消管理员（群主）、禁言（二级时长）/ 解除禁言、转让群主（群主，二次确认）、
 * 移出群聊（群主对所有人、管理员对普通成员，二次确认）。窄屏点整行同样弹菜单。
 */
export function GroupMembersPage({ groupId, now = Date.now }: GroupMembersPageProps) {
  const { im, strings: s } = useImUi()
  const { toast, confirm } = useFeedback()
  const nav = useNavContext()
  const { group, reload } = useGroup(groupId)
  const { cache, members } = useMembers(groupId)
  const [query, setQuery] = useState('')
  const [menu, setMenu] = useState<{ m: ImGroupMember; at: MenuState } | null>(null)
  const closeMenu = useCallback(() => setMenu(null), [])

  const t = now()
  const muted = (m: ImGroupMember) => m.muteUntil !== null && m.muteUntil > t
  const q = query.trim().toLowerCase()
  const list = q ? members.filter((m) => m.nickname.toLowerCase().includes(q) || m.userId.toLowerCase().includes(q)) : members
  const count = group?.memberCount || members.length
  const me = im.currentUserId
  const myRole = group && !group.quit && !group.dismissed ? group.role : 0

  const run = async (f: () => Promise<unknown>) => {
    try { await f() } catch (e) { toast(errorText(e, s)) }
    // 群变动推送会触发重拉；禁言没有群提示消息，这里补一次。
    await cache?.reload()
    await reload()
  }

  const entriesOf = (m: ImGroupMember): MenuEntry[] => {
    const name = memberName(m)
    const isOwner = myRole === 2
    // 群主管所有人；管理员只管普通成员。
    const canManage = isOwner || (myRole === 1 && m.role === 0)
    const role = roleName(m.role, s)
    const out: MenuEntry[] = [
      { label: `${name} · ${m.joinedAt ? fill(s.joinedAt, { role, date: ymd(m.joinedAt) }) : role}`, disabled: true, onSelect: () => {} },
      { label: s.viewProfile, onSelect: () => { rememberUser(im, m.userId, m); nav.open({ name: 'userCard', userId: m.userId }) } },
    ]
    if (isOwner) {
      out.push({ label: m.role === 1 ? s.unsetAdmin : s.setAdmin, onSelect: () => run(() => im.setGroupMember(groupId, m.userId, { role: m.role === 1 ? 0 : 1 })) })
    }
    if (canManage) {
      if (muted(m)) {
        out.push({ label: s.unmuteMember, onSelect: () => run(() => im.setGroupMember(groupId, m.userId, { muteMinutes: 0 })) })
      } else {
        out.push({
          label: s.muteMember, onSelect: () => {},
          children: Object.entries(s.muteDurations).map(([sec, label]) => ({
            label, onSelect: () => run(() => im.setGroupMember(groupId, m.userId, { muteMinutes: Math.round(Number(sec) / 60) })),
          })),
        })
      }
    }
    if (isOwner) {
      out.push({
        label: s.transferTo, onSelect: async () => {
          if (await confirm({ title: s.transferOwner, content: fill(s.transferConfirm, { name }), danger: true })) await run(() => im.transferGroup(groupId, m.userId))
        },
      })
    }
    if (canManage) {
      out.push({
        label: s.kickMember, danger: true, onSelect: async () => {
          if (await confirm({ content: fill(s.kickConfirm, { name }), ok: s.kickMember, danger: true })) await run(() => im.removeGroupMember(groupId, m.userId))
        },
      })
    }
    return out
  }

  const openMenu = (m: ImGroupMember, el: HTMLElement) => {
    const r = el.getBoundingClientRect()
    setMenu({ m, at: { x: r.right, y: r.bottom + 4 } })
  }

  return (
    <Page title={count > 0 ? `${s.groupMembersTitle}（${count}）` : s.groupMembersTitle} className="gkim-gmembers">
      <div className="gkim-gsearch">
        <Icon name="search" size={16} />
        <input type="search" placeholder={s.searchMembers} aria-label={s.searchMembers} value={query} onChange={(e) => setQuery(e.target.value)} />
      </div>
      <ul className="gkim-gmembers__list" aria-label={s.groupMembersTitle}>
        {list.map((m) => {
          const name = memberName(m)
          const self = m.userId === me
          return (
            <li key={m.userId} className={`gkim-gmember${menu?.m.userId === m.userId ? ' gkim-gmember--active' : ''}`}
              onClick={self ? undefined : (e) => openMenu(m, e.currentTarget.querySelector('.gkim-gmember__more') ?? e.currentTarget)}>
              <Avatar id={m.userId} name={name} url={m.avatarUrl || undefined} size={40} />
              <span className="gkim-gmember__name">{name}</span>
              {m.role === 2 && <span className="gkim-gtag gkim-gtag--owner">{s.roleOwner}</span>}
              {m.role === 1 && <span className="gkim-gtag gkim-gtag--admin">{s.roleAdmin}</span>}
              {muted(m) && <span className="gkim-gtag gkim-gtag--muted">{fill(s.mutedRemaining, { time: remainingText(m.muteUntil! - t, s) })}</span>}
              <span className="gkim-grow" />
              {!self && (
                <button type="button" className="gkim-iconbtn gkim-gmember__more" aria-label={`${s.more} ${name}`} aria-haspopup="menu"
                  onClick={(e) => { e.stopPropagation(); openMenu(m, e.currentTarget) }}><Icon name="more" /></button>
              )}
            </li>
          )
        })}
      </ul>
      {menu && <Menu entries={entriesOf(menu.m)} x={menu.at.x} y={menu.at.y} onClose={closeMenu} label={memberName(menu.m)} />}
    </Page>
  )
}
