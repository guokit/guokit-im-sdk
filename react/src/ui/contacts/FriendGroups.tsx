import { useEffect, useMemo, useRef, useState } from 'react'
import type { ImFriendGroup } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'
import { errorText, notifyContacts, useFriendGroups } from './shared'

const GROUP_NAME_MAX = 20

type Prompt = { kind: 'new' } | { kind: 'rename'; group: ImFriendGroup }

/**
 * 分组管理：重命名、删除（确认，不删人）、新建、拖右侧把手排序（设计稿 15，口径同 FB §4.3）。
 * 服务端没有批量重排：松手后对位置变了的分组逐个 `updateFriendGroup(id, {sort})`，sort 取新下标。
 * 把手也能用上下方向键挪位置（键盘可达）。
 */
export function FriendGroups() {
  const { im, strings: s } = useImUi()
  const frame = useFrame()
  const { toast, confirm } = useFeedback()
  const friends = useFriends()
  const [groups] = useFriendGroups(im)
  // 拖动中的本地顺序；服务端分组一变就以服务端为准。
  const [local, setLocal] = useState<ImFriendGroup[] | null>(null)
  useEffect(() => setLocal(null), [groups])
  const list = local ?? groups ?? []
  const dragFrom = useRef<number | null>(null)
  const [dragging, setDragging] = useState<number | null>(null)
  const [prompt, setPrompt] = useState<Prompt | null>(null)
  const [name, setName] = useState('')

  const counts = useMemo(() => {
    const m = new Map<number, number>()
    for (const f of friends) for (const id of f.groupIds) m.set(id, (m.get(id) ?? 0) + 1)
    return m
  }, [friends])

  const guard = async (f: () => Promise<unknown>) => {
    try { await f() } catch (e) { toast(errorText(e, s.operationFailed)) }
    notifyContacts(im, 'groups')
  }

  const move = (from: number, to: number): ImFriendGroup[] => {
    const next = [...list]
    next.splice(to, 0, next.splice(from, 1)[0])
    return next
  }
  const commit = (next: ImFriendGroup[]) => {
    setLocal(next)
    return guard(async () => {
      for (let i = 0; i < next.length; i++) {
        if (next[i].sort !== i) await im.updateFriendGroup(next[i].id, { sort: i })
      }
    })
  }

  const remove = async (g: ImFriendGroup) => {
    if (!await confirm({ content: fill(s.deleteFriendGroupConfirm, { name: g.name }), ok: s.deleteFriendGroup, danger: true })) return
    await guard(() => im.deleteFriendGroup(g.id))
  }
  const openPrompt = (p: Prompt) => { setPrompt(p); setName(p.kind === 'rename' ? p.group.name : '') }
  const submitPrompt = async () => {
    const n = name.trim()
    const p = prompt
    if (!p || !n) return
    setPrompt(null)
    if (p.kind === 'new') await guard(() => im.createFriendGroup(n))
    else if (n !== p.group.name) await guard(() => im.updateFriendGroup(p.group.id, { name: n }))
  }

  return (
    <Page title={s.friendGroupsTitle} className="gkim-friendgroups"
      actions={<button type="button" className="gkim-btn gkim-btn--sm gkim-btn--primary" onClick={frame.back}>{s.done}</button>}>
      <p className="gkim-form__tip gkim-friendgroups__tip">{s.friendGroupsTip}</p>
      <ul className="gkim-friendgroups__list">
        {list.map((g, i) => (
          <li key={g.id} className={`gkim-friendgroup${dragging === i ? ' gkim-friendgroup--dragging' : ''}`} draggable
            onDragStart={(e) => {
              dragFrom.current = i
              setDragging(i)
              e.dataTransfer?.setData('text/plain', String(g.id))
              if (e.dataTransfer) e.dataTransfer.effectAllowed = 'move'
            }}
            onDragOver={(e) => {
              e.preventDefault()
              const from = dragFrom.current
              if (from === null || from === i) return
              setLocal(move(from, i))
              dragFrom.current = i
              setDragging(i)
            }}
            onDrop={(e) => e.preventDefault()}
            onDragEnd={() => {
              const was = dragFrom.current
              dragFrom.current = null
              setDragging(null)
              if (was !== null && local) void commit(local)
            }}>
            <button type="button" className="gkim-friendgroup__del" aria-label={`${s.deleteFriendGroup} ${g.name}`} onClick={() => remove(g)}>
              <Icon name="minus" size={22} />
            </button>
            <span className="gkim-friendgroup__name">{g.name}</span>
            <span className="gkim-friendgroup__count">{fill(s.peopleCount, { n: counts.get(g.id) ?? 0 })}</span>
            <button type="button" className="gkim-iconbtn" aria-label={`${s.rename} ${g.name}`} onClick={() => openPrompt({ kind: 'rename', group: g })}>
              <Icon name="edit" size={18} />
            </button>
            <button type="button" className="gkim-iconbtn gkim-friendgroup__grip" aria-label={`${s.dragToSort} ${g.name}`}
              onKeyDown={(e) => {
                const to = e.key === 'ArrowUp' ? i - 1 : e.key === 'ArrowDown' ? i + 1 : -1
                if (to < 0 || to >= list.length) return
                e.preventDefault()
                void commit(move(i, to))
              }}>
              <Icon name="grip" size={18} />
            </button>
          </li>
        ))}
        <li>
          <button type="button" className="gkim-friendgroups__new" onClick={() => openPrompt({ kind: 'new' })}>
            <Icon name="add" size={18} />{s.newFriendGroup}
          </button>
        </li>
      </ul>
      {prompt && (
        <form className="gkim-friendgroups__prompt" onSubmit={(e) => { e.preventDefault(); void submitPrompt() }}
          onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); setPrompt(null) } }}>
          <h3 className="gkim-friendgroups__prompt-title">{prompt.kind === 'new' ? s.newFriendGroup : `${s.rename}「${prompt.group.name}」`}</h3>
          <input className="gkim-input" autoFocus value={name} maxLength={GROUP_NAME_MAX} placeholder={s.friendGroupName}
            aria-label={s.friendGroupName} onChange={(e) => setName(e.target.value)} />
          <div className="gkim-friendgroups__prompt-actions">
            <button type="button" className="gkim-btn gkim-btn--sm" onClick={() => setPrompt(null)}>{s.cancel}</button>
            <button type="submit" className="gkim-btn gkim-btn--sm gkim-btn--primary" disabled={!name.trim()}>{s.confirm}</button>
          </div>
        </form>
      )}
    </Page>
  )
}
