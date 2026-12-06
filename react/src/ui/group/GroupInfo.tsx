import { useRef, useState, type KeyboardEvent } from 'react'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { openUserCard } from '../contacts/shared'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { ImGroupAvatar } from '../widgets/GroupAvatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'
import { errorText, memberName, SettingRow, Switch, useGroup, useGroupConversation, useMembers } from './shared'

/** 成员格最多 9 格（FB §4.3），「邀请 / 移出」占在最后。 */
const CELLS = 9

export interface ImGroupInfoProps {
  groupId: string
}

/**
 * 群资料（设计稿 10，口径同 Flutter `ImGroupInfoPage`）：九宫格头像、群名、群号与人数、成员格、群名与公告、
 * 免打扰与置顶、群管理、清空记录、退群 / 解散。点成员打开资料卡；成员操作在群成员页。
 * 群资料与成员不缓存，进来拉一次，收到本群的 `groupChanged` 再拉。
 */
export function ImGroupInfo({ groupId }: ImGroupInfoProps) {
  const { im, strings: s, callbacks } = useImUi()
  const { toast, confirm } = useFeedback()
  const nav = useNavContext()
  const frame = useFrame()
  const { group: g, error } = useGroup(groupId)
  const { members } = useMembers(groupId)
  const conv = useGroupConversation(groupId)
  const [naming, setNaming] = useState<string | null>(null)
  // Esc 取消时输入框随即卸载，可能还会补发一次 blur，用它挡掉。
  const cancelName = useRef(false)

  const run = async (f: () => Promise<unknown>): Promise<boolean> => {
    try { await f(); return true } catch (e) { toast(errorText(e, s)); return false }
  }

  if (!g) {
    return (
      <Page title={s.groupInfoTitle} className="gkim-ginfo">
        <div className="gkim-empty gkim-grow">{error ? errorText(error, s) : ''}</div>
      </Page>
    )
  }

  const active = !g.quit && !g.dismissed
  const isAdmin = active && g.role >= 1
  const isOwner = active && g.role === 2
  const canInvite = active && (!g.inviteAdminOnly || isAdmin)
  const buttons = (canInvite ? 1 : 0) + (isAdmin ? 1 : 0)
  const shown = members.slice(0, CELLS - buttons)
  const title = g.name !== '' ? g.name : s.groupChat
  const adminCount = members.filter((m) => m.role === 1).length
  const openMembers = () => nav.open({ name: 'groupMembers', groupId })

  const saveName = async () => {
    const name = (naming ?? '').trim()
    setNaming(null)
    if (!name || name === g.name) return
    await run(() => im.updateGroup(g.groupId, { name }))
  }
  // Enter 交给 blur 保存，只存一次。
  const nameKey = (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Enter' && !e.nativeEvent.isComposing) { e.preventDefault(); e.currentTarget.blur() }
    else if (e.key === 'Escape') { e.stopPropagation(); cancelName.current = true; setNaming(null) }
  }
  const nameBlur = () => {
    if (cancelName.current) { cancelName.current = false; return }
    void saveName()
  }
  const clear = async () => {
    if (!conv) return
    if (await confirm({ content: s.clearHistoryConfirm, ok: s.clearHistory, danger: true })) await run(() => im.clearConversation(conv.id))
  }
  const quit = async () => {
    if (g.role === 2) { toast(s.ownerQuitTip); return }
    if (!await confirm({ title: s.quitGroup, content: s.quitGroupConfirm, ok: s.quitGroup, danger: true })) return
    if (await run(() => im.quitGroup(g.groupId))) frame.close()
  }
  const dismiss = async () => {
    if (!await confirm({ title: s.dismissGroup, content: s.dismissGroupConfirm, ok: s.dismissGroup, danger: true })) return
    if (await run(() => im.dismissGroup(g.groupId))) frame.close()
  }

  return (
    <Page title={s.groupInfoTitle} className="gkim-ginfo">
      <div className="gkim-ginfo__head">
        <ImGroupAvatar groupId={g.groupId} name={title} url={g.avatarUrl} size={56} />
        <div className="gkim-ginfo__headtext">
          <div className="gkim-ginfo__name">{title}</div>
          <div className="gkim-ginfo__meta">{fill(s.groupIdAndCount, { id: g.groupId, n: g.memberCount })}</div>
        </div>
      </div>

      {active && (
        <div className="gkim-gsection">
          <ul className="gkim-ginfo__grid" aria-label={s.groupMembersTitle}>
            {shown.map((m) => {
              const name = memberName(m)
              return (
                <li key={m.userId}>
                  <button type="button" className="gkim-ginfo__cell" onClick={() => openUserCard({ im, callbacks, nav }, m.userId, m)}>
                    <span className="gkim-ginfo__cellav">
                      <Avatar id={m.userId} name={name} url={m.avatarUrl || undefined} size={48} />
                      {m.role > 0 && <span className="gkim-ginfo__role">{m.role === 2 ? s.roleOwner : s.roleAdmin}</span>}
                    </span>
                    <span className="gkim-ginfo__celllabel">{name}</span>
                  </button>
                </li>
              )
            })}
            {canInvite && (
              <li>
                <button type="button" className="gkim-ginfo__cell" onClick={() => nav.open({ name: 'selectFriends', groupId })}>
                  <span className="gkim-ginfo__dashed"><Icon name="add" /></span>
                  <span className="gkim-ginfo__celllabel">{s.inviteMember}</span>
                </button>
              </li>
            )}
            {isAdmin && (
              <li>
                <button type="button" className="gkim-ginfo__cell" onClick={openMembers}>
                  <span className="gkim-ginfo__dashed"><Icon name="minusLine" /></span>
                  <span className="gkim-ginfo__celllabel">{s.removeMember}</span>
                </button>
              </li>
            )}
          </ul>
          <button type="button" className="gkim-ginfo__all" onClick={openMembers}>
            {fill(s.viewAllMembers, { n: g.memberCount })}<span aria-hidden="true"> ›</span>
          </button>
        </div>
      )}

      {active && (
        <div className="gkim-gsection">
          {naming !== null
            ? (
              <div className="gkim-gset">
                <span className="gkim-gset__title">{s.groupNameLabel}</span>
                <input className="gkim-ginfo__nameinput" aria-label={s.groupNameLabel} autoFocus maxLength={64} value={naming}
                  onChange={(e) => setNaming(e.target.value)} onKeyDown={nameKey} onBlur={nameBlur} />
              </div>
            )
            : <SettingRow title={s.groupNameLabel} value={title} onClick={isAdmin ? () => setNaming(g.name) : undefined} />}
          <SettingRow title={s.groupNotice} value={g.notice === '' ? s.notSet : g.notice}
            onClick={() => nav.open({ name: 'groupNotice', groupId })} />
          {conv && <SettingRow title={s.findChatHistory} onClick={() => nav.open({ name: 'convSearch', conversationId: conv.id, title })} />}
        </div>
      )}

      {active && conv && (
        <div className="gkim-gsection">
          <SettingRow title={s.mute} trailing={<Switch label={s.mute} checked={conv.muted} onChange={(v) => run(() => im.setMuted(conv.id, v))} />} />
          <SettingRow title={s.pinChat} trailing={<Switch label={s.pinChat} checked={conv.pinned} onChange={(v) => run(() => im.setPinned(conv.id, v))} />} />
        </div>
      )}

      {isAdmin && (
        <div className="gkim-gsection">
          <h3 className="gkim-gsection__head">{s.groupManage}</h3>
          <SettingRow title={s.muteAll} sub={s.muteAllTip}
            trailing={<Switch label={s.muteAll} checked={g.muteAll} onChange={(v) => run(() => im.updateGroup(g.groupId, { muteAll: v }))} />} />
          <SettingRow title={s.inviteAdminOnly}
            trailing={<Switch label={s.inviteAdminOnly} checked={g.inviteAdminOnly} onChange={(v) => run(() => im.updateGroup(g.groupId, { inviteAdminOnly: v }))} />} />
          {isOwner && <SettingRow title={s.groupAdmins} value={fill(s.peopleCount, { n: adminCount })} onClick={openMembers} />}
          {isOwner && <SettingRow title={s.transferOwner} onClick={openMembers} />}
        </div>
      )}

      <div className="gkim-gsection gkim-ginfo__danger">
        {conv && <button type="button" className="gkim-ginfo__dangerbtn" onClick={clear}>{s.clearHistory}</button>}
        {active && <button type="button" className="gkim-ginfo__dangerbtn" onClick={quit}>{s.quitGroup}</button>}
        {isOwner && <button type="button" className="gkim-ginfo__dangerbtn" onClick={dismiss}>{s.dismissGroup}</button>}
      </div>
      {isOwner && <p className="gkim-ginfo__tip">{s.ownerQuitTip}</p>}
    </Page>
  )
}
