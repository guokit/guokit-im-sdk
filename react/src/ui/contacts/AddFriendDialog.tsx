import { useState, type ReactNode } from 'react'
import { ImApiError, type ImUserSearchResult } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { Page } from '../widgets/Page'
import { errorText, openUserCard } from './shared'

/** 添加朋友：按完整账号或搜索号精确查人，命中显示一张卡，点「查看」进资料卡（设计稿 08 对话框，口径同 FB §4.3）。 */
export function ImAddFriend() {
  const { im, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const [q, setQ] = useState('')
  const [busy, setBusy] = useState(false)
  // undefined 还没搜；null 没找到。
  const [result, setResult] = useState<{ r: ImUserSearchResult | null; q: string } | undefined>(undefined)
  const [error, setError] = useState<string | null>(null)

  const search = async () => {
    const text = q.trim()
    if (!text || busy) return
    setBusy(true)
    setError(null)
    try {
      setResult({ r: await im.searchUser(text), q: text })
    } catch (e) {
      setError(e instanceof ImApiError && e.code === 'IM_RATE_LIMITED' ? s.rateLimited : errorText(e, s.operationFailed))
    } finally {
      setBusy(false)
    }
  }

  const view = (r: ImUserSearchResult) => {
    // 本页在视图栈里（对话框 / 窄屏整页）时先关掉自己：对话框盖在抽屉上面，不关资料卡会被挡住。
    if (frame.kind === 'dialog' || frame.kind === 'page') nav.back()
    openUserCard({ im, callbacks, nav }, r.userId, { nickname: r.nickname, avatarUrl: r.avatarUrl })
  }

  let body: ReactNode = null
  if (error) {
    body = <p className="gkim-addfriend__error" role="alert">{error}</p>
  } else if (result && result.r === null) {
    body = (
      <div className="gkim-addfriend__none">
        <p className="gkim-addfriend__none-title">{s.userNotFound}</p>
        <p className="gkim-addfriend__tip">{s.userNotFoundTip}</p>
      </div>
    )
  } else if (result?.r?.isSelf) {
    body = <div className="gkim-addfriend__none"><p className="gkim-addfriend__none-title">{s.searchSelf}</p></div>
  } else if (result?.r) {
    const r = result.r
    const name = r.nickname || r.userId
    body = (
      <div className="gkim-addfriend__card">
        <Avatar id={r.userId} name={name} url={r.avatarUrl} size={48} />
        <div className="gkim-addfriend__card-body">
          <div className="gkim-addfriend__card-name">{name}</div>
          <div className="gkim-addfriend__card-sub">{fill(r.matchedBy === 'search_key' ? s.matchedBySearchKey : s.matchedByUserId, { q: result.q })}</div>
        </div>
        <button type="button" className="gkim-btn gkim-btn--sm" onClick={() => view(r)}>{s.view}</button>
      </div>
    )
  }
  return (
    <Page title={s.addFriend} className="gkim-addfriend">
      <form className="gkim-addfriend__bar" onSubmit={(e) => { e.preventDefault(); void search() }}>
        <input className="gkim-input" type="search" value={q} data-autofocus placeholder={s.addFriendHint} aria-label={s.addFriendHint}
          onChange={(e) => setQ(e.target.value)} />
        <button type="submit" className="gkim-btn gkim-btn--primary" disabled={busy || !q.trim()}>{s.search}</button>
      </form>
      <p className="gkim-addfriend__tip">{s.addFriendTip}</p>
      {!busy && body}
    </Page>
  )
}
