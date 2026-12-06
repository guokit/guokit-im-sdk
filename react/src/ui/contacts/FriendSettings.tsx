import { useState } from 'react'
import type { ImFriend } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'
import { errorText, notifyContacts, safe, useFriendGroups } from './shared'

// TODO(strings)：设计稿 14「新建分组」原地输入后的确认按钮；strings.ts 还没有这个键（见交付报告）。
const REMARK_MAX = 32
const GROUP_NAME_MAX = 20

/** 备注与分组：备注 ≤32 字（清空显示昵称），分组多选，可原地新建、进分组管理；「完成」调 `setFriend`（设计稿 14，口径同 FB §4.3）。 */
export function FriendSettings({ userId }: { userId: string }) {
  const { im, strings: s } = useImUi()
  const friends = useFriends()
  const friend = friends.find((f) => f.userId === userId) ?? safe(() => im.friend(userId), null)
  // 已经不是好友（别的设备删了）：只留页头，返回即可。
  if (!friend) return <Page title={s.remarkAndGroups} />
  return <Form friend={friend} />
}

function Form({ friend: f }: { friend: ImFriend }) {
  const { im, strings: s } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const { toast } = useFeedback()
  const [groups] = useFriendGroups(im)
  const [remark, setRemark] = useState(f.remark)
  const [picked, setPicked] = useState<Set<number>>(() => new Set(f.groupIds))
  const [draft, setDraft] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  const toggle = (id: number) => setPicked((old) => {
    const n = new Set(old)
    if (n.has(id)) n.delete(id)
    else n.add(id)
    return n
  })

  const createGroup = async () => {
    const name = draft?.trim()
    if (!name) { setDraft(null); return }
    try {
      const g = await im.createFriendGroup(name)
      setPicked((old) => new Set(old).add(g.id))
      setDraft(null)
      notifyContacts(im, 'groups')
    } catch (e) {
      toast(errorText(e, s.operationFailed))
    }
  }

  const save = async () => {
    const r = remark.trim()
    // 好友项里可能残留已删分组的 id，按现有分组过滤，顺序跟分组排序走。
    const order = (groups ?? []).filter((g) => picked.has(g.id)).map((g) => g.id)
    const before = (groups ?? []).filter((g) => f.groupIds.includes(g.id)).map((g) => g.id)
    const groupsChanged = order.join(',') !== before.join(',')
    if (r === f.remark && !groupsChanged) { frame.back(); return }
    setBusy(true)
    try {
      await im.setFriend(f.userId, { remark: r === f.remark ? undefined : r, groupIds: groupsChanged ? order : undefined })
      frame.back()
    } catch (e) {
      setBusy(false)
      toast(errorText(e, s.operationFailed))
    }
  }

  return (
    <Page title={s.remarkAndGroups} className="gkim-friendsettings"
      actions={<button type="button" className="gkim-btn gkim-btn--sm gkim-btn--primary" disabled={busy || groups === null} onClick={save}>{s.done}</button>}>
      <label className="gkim-form__label" htmlFor={`gkim-remark-${f.userId}`}>{s.remark}</label>
      <div className="gkim-friendsettings__remark">
        <input id={`gkim-remark-${f.userId}`} className="gkim-input" value={remark} maxLength={REMARK_MAX}
          onChange={(e) => setRemark(e.target.value)} />
        {remark !== '' && (
          <button type="button" className="gkim-friendsettings__clear" aria-label={s.clearRemark} onClick={() => setRemark('')}>
            <Icon name="close" size={14} />
          </button>
        )}
      </div>
      <p className="gkim-form__tip">{fill(s.remarkTip, { name: f.nickname || f.userId })}</p>

      <div className="gkim-form__labelrow">
        <span className="gkim-form__label">{s.friendGroupsMulti}</span>
        <button type="button" className="gkim-linkbtn gkim-friendsettings__manage" onClick={() => nav.open({ name: 'friendGroups' })}>
          {s.manageFriendGroups}<Icon name="chevron" size={14} />
        </button>
      </div>
      <div className="gkim-friendsettings__chips" role="group" aria-label={s.friendGroupsMulti}>
        {(groups ?? []).map((g) => (
          <button key={g.id} type="button" className="gkim-chip gkim-chip--check" aria-pressed={picked.has(g.id)} onClick={() => toggle(g.id)}>
            {picked.has(g.id) && <Icon name="check" size={14} />}{g.name}
          </button>
        ))}
        {draft === null
          ? (
            <button type="button" className="gkim-chip gkim-chip--dashed" disabled={groups === null} onClick={() => setDraft('')}>
              <Icon name="add" size={14} />{s.newFriendGroup}
            </button>
          )
          : (
            <form className="gkim-chip gkim-chip--input" onSubmit={(e) => { e.preventDefault(); void createGroup() }}>
              <input autoFocus value={draft} maxLength={GROUP_NAME_MAX} placeholder={s.friendGroupName} aria-label={s.friendGroupName}
                onChange={(e) => setDraft(e.target.value)}
                onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); setDraft(null) } }} />
              <button type="submit" className="gkim-btn gkim-btn--sm gkim-btn--primary" disabled={!draft.trim()}>{s.add}</button>
            </form>
          )}
      </div>
    </Page>
  )
}
