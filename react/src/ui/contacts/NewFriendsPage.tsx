import { useCallback, useEffect, useRef, useState } from 'react'
import type { ImFriendRequest } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Page } from '../widgets/Page'
import { errorText, notifyContacts, openUserCard } from './shared'

type Box = 'in' | 'out'

/** 一个 tab 的申请列表：滚到底翻页；收到的待处理给「拒绝 / 同意」。 */
function RequestList({ box, hidden }: { box: Box; hidden: boolean }) {
  const { im, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const { toast } = useFeedback()
  const [items, setItems] = useState<ImFriendRequest[] | null>(null)
  const [busy, setBusy] = useState<Set<number>>(new Set())
  const cursor = useRef<string | null>(null)
  const loading = useRef(false)

  const fetch = useCallback(async (reset: boolean) => {
    if (loading.current || (!reset && !cursor.current)) return
    loading.current = true
    try {
      const r = await im.friendRequests(box, { cursor: reset ? null : cursor.current })
      cursor.current = r.nextCursor
      setItems((old) => (reset || !old ? r.items : [...old, ...r.items]))
    } catch (e) {
      setItems((old) => old ?? [])
      toast(errorText(e, s.operationFailed))
    } finally {
      loading.current = false
    }
  }, [im, box, toast, s])

  useEffect(() => {
    if (im.currentUserId === null) { setItems([]); return }
    void fetch(true)
    // 来新申请时刷新收到的。
    return box === 'in' ? im.on('friendRequest', () => { void fetch(true) }) : undefined
  }, [im, box, fetch])

  const handle = async (r: ImFriendRequest, accept: boolean) => {
    setBusy((x) => new Set(x).add(r.requestId))
    try {
      if (accept) await im.acceptFriend(r.requestId)
      else await im.rejectFriend(r.requestId)
      const status = accept ? 'accepted' : 'rejected'
      setItems((old) => old?.map((x) => (x.requestId === r.requestId ? { ...x, status, updatedAt: Date.now() } : x)) ?? null)
      notifyContacts(im, 'pending')
    } catch (e) {
      toast(errorText(e, s.operationFailed))
    } finally {
      setBusy((x) => { const n = new Set(x); n.delete(r.requestId); return n })
    }
  }

  const statusText = (st: ImFriendRequest['status']) =>
    st === 'pending' ? s.requestPending : st === 'accepted' ? s.requestAccepted : st === 'rejected' ? s.requestRejected : s.requestExpired
  const tip = <p className="gkim-requests__tip">{s.requestsTip}</p>

  return (
    <div className="gkim-requests" role="tabpanel" hidden={hidden} aria-label={box === 'in' ? s.requestsIn : s.requestsOut}
      onScroll={(e) => {
        const el = e.currentTarget
        if (el.scrollHeight - el.scrollTop - el.clientHeight < 200) void fetch(false)
      }}>
      {items === null
        ? null
        : items.length === 0
          ? <div className="gkim-empty gkim-requests__empty">{s.emptyRequests}</div>
          : (
            <ul className="gkim-requests__list">
              {items.map((r) => {
                const name = r.nickname || r.userId
                const b = busy.has(r.requestId)
                const open = () => openUserCard({ im, callbacks, nav }, r.userId, { nickname: r.nickname, avatarUrl: r.avatarUrl })
                return (
                  <li key={r.requestId} className="gkim-request">
                    <button type="button" className="gkim-request__main" onClick={open}>
                      <Avatar id={r.userId} name={name} url={r.avatarUrl} size={44} />
                      <span className="gkim-request__body">
                        <span className="gkim-request__name">{name}</span>
                        {box === 'in' && r.referrer && (
                          <span className="gkim-request__via">{fill(s.viaCard, { name: r.referrer.nickname || r.referrer.userId })}</span>
                        )}
                        {r.message !== '' && <span className="gkim-request__msg">{r.message}</span>}
                      </span>
                    </button>
                    {r.status === 'pending' && box === 'in'
                      ? (
                        <span className="gkim-request__actions">
                          <button type="button" className="gkim-btn gkim-btn--sm" disabled={b} onClick={() => handle(r, false)}>{s.reject}</button>
                          <button type="button" className="gkim-btn gkim-btn--sm gkim-btn--primary" disabled={b} onClick={() => handle(r, true)}>{s.accept}</button>
                        </span>
                      )
                      : <span className="gkim-request__status">{statusText(r.status)}</span>}
                  </li>
                )
              })}
            </ul>
          )}
      {items !== null && tip}
    </div>
  )
}

/** 新的朋友：「收到的 / 发出的」两个 tab（设计稿 08，口径同 FB §4.3）。两个 tab 都保持挂载，切回来不重拉。 */
export function ImNewFriends() {
  const { strings: s } = useImUi()
  const nav = useNavContext()
  const [tab, setTab] = useState<Box>('in')
  const tabBtn = (b: Box, label: string) => (
    <button type="button" role="tab" aria-selected={tab === b} className="gkim-tabs__tab" onClick={() => setTab(b)}>{label}</button>
  )
  return (
    <Page title={s.newFriends} className="gkim-newfriends" scroll={false}
      actions={<button type="button" className="gkim-btn gkim-btn--sm" onClick={() => nav.open({ name: 'addFriend' })}>{s.addFriend}</button>}>
      <div className="gkim-tabs" role="tablist">
        {tabBtn('in', s.requestsIn)}
        {tabBtn('out', s.requestsOut)}
      </div>
      <RequestList box="in" hidden={tab !== 'in'} />
      <RequestList box="out" hidden={tab !== 'out'} />
    </Page>
  )
}
