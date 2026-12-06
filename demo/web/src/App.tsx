import { useEffect, useMemo, useState } from 'react'
import { GuokitIm } from '@guokit-dev/im'
import { GuokitImUi, ImChat, ImWorkspace, type ImUiTheme } from '@guokit-dev/im-react'
import { DEMO_SERVER, fetchAccounts, tokenProvider, type DemoAccount } from './demoApi'
import { rememberLogin, syncEpoch } from './epoch'
import { useLocationItem } from './location'
import { useProductItem } from './product'

const ACCENTS = [
  { name: '蓝', value: '#2563EB' },
  { name: '绿', value: '#07C160' },
  { name: '橙', value: '#EA580C' },
  { name: '紫', value: '#7C3AED' },
]

interface Session {
  im: GuokitIm
  account: DemoAccount
}

export function App() {
  const [accounts, setAccounts] = useState<DemoAccount[] | null>(null)
  const [baseUrl, setBaseUrl] = useState('')
  const [loadError, setLoadError] = useState<string | null>(null)
  const [session, setSession] = useState<Session | null>(null)
  const [busy, setBusy] = useState<string | null>(null)
  const [loginError, setLoginError] = useState<string | null>(null)

  useEffect(() => {
    fetchAccounts()
      // 演示数据清空重灌过就先清本机缓存，清完再给选账号
      .then(async (r) => { await syncEpoch(r.epoch ?? '', r.im_base_url); setAccounts(r.items); setBaseUrl(r.im_base_url) })
      .catch((e: Error) => setLoadError(e.message))
  }, [])

  const login = async (account: DemoAccount) => {
    setBusy(account.user_id)
    setLoginError(null)
    session?.im.logout()
    const im = new GuokitIm({ baseUrl, tokenProvider: tokenProvider(account.user_id) })
    try {
      await im.login(account.user_id)
      rememberLogin(account.user_id)
      setSession({ im, account })
    } catch (e) {
      im.logout()
      setLoginError((e as Error).message)
    } finally {
      setBusy(null)
    }
  }

  const logout = () => {
    session?.im.logout()
    setSession(null)
  }

  if (session) return <Main key={session.account.user_id} session={session} accounts={accounts ?? []} onSwitch={login} onLogout={logout} />

  return (
    <div className="flex h-full items-center justify-center p-4">
      <div className="w-full max-w-sm rounded-2xl bg-white p-6 shadow-sm">
        <h1 className="text-lg font-semibold">guokit IM · React 演示</h1>
        <p className="mt-1 text-sm text-gray-500">选一个演示账号登录。真实项目里这一步是自家账号体系。</p>
        {loadError && <p className="mt-4 text-sm text-red-600">连不上演示后端 {DEMO_SERVER}：{loadError}</p>}
        {!accounts && !loadError && <p className="mt-4 text-sm text-gray-500">加载中…</p>}
        <ul className="mt-4 space-y-2">
          {accounts?.map((a) => (
            <li key={a.user_id}>
              <button
                className="flex w-full items-center gap-3 rounded-lg border border-gray-200 px-3 py-2 text-left hover:border-blue-500 disabled:opacity-50"
                disabled={busy !== null}
                onClick={() => void login(a)}
              >
                {a.avatar_url
                  ? <img src={a.avatar_url} alt="" className="h-9 w-9 rounded-full" />
                  : <span className="flex h-9 w-9 items-center justify-center rounded-full bg-slate-500 text-sm text-white">{a.nickname.slice(0, 1)}</span>}
                <span className="flex-1">
                  <span className="block text-sm font-medium">{a.nickname}</span>
                  <span className="block text-xs text-gray-500">{a.user_id}</span>
                </span>
                {busy === a.user_id && <span className="text-xs text-gray-500">登录中…</span>}
              </button>
            </li>
          ))}
        </ul>
        {loginError && <p className="mt-3 text-sm text-red-600">{loginError}</p>}
      </div>
    </div>
  )
}

function Main({ session, accounts, onSwitch, onLogout }: {
  session: Session
  accounts: DemoAccount[]
  onSwitch: (a: DemoAccount) => void
  onLogout: () => void
}) {
  const { im, account } = session
  const [accent, setAccent] = useState(ACCENTS[0].value)
  const [narrow, setNarrow] = useState(false)
  const [cs, setCs] = useState(false)
  const [notice, setNotice] = useState<string | null>(null)
  const notify = (text: string) => { setNotice(text); setTimeout(() => setNotice(null), 2500) }
  const product = useProductItem(im, notify)
  const locationItem = useLocationItem(im, notify)
  const theme = useMemo<ImUiTheme>(() => ({ accent }), [accent])
  const me = useMemo(() => ({ nickname: account.nickname, avatarUrl: account.avatar_url || undefined }), [account])
  const callbacks = useMemo(() => ({ onKickedOut: () => { notify('账号已在别处登录或被封禁'); onLogout() } }), [onLogout])

  return (
    <div className="flex h-full flex-col">
      <header className="flex h-11 shrink-0 items-center gap-3 border-b border-gray-200 bg-white px-4 text-sm">
        <span className="font-semibold">React 演示</span>
        <span className="flex-1" />
        <label className="flex items-center gap-1">
          <span className="text-gray-500">账号</span>
          <select
            className="rounded border border-gray-300 px-1 py-0.5"
            value={account.user_id}
            onChange={(e) => { const a = accounts.find((x) => x.user_id === e.target.value); if (a) onSwitch(a) }}
          >
            {accounts.map((a) => <option key={a.user_id} value={a.user_id}>{a.nickname}</option>)}
          </select>
        </label>
        <div role="radiogroup" aria-label="主色" className="flex items-center gap-1">
          {ACCENTS.map((c) => (
            <button
              key={c.value}
              role="radio"
              aria-checked={accent === c.value}
              aria-label={`主色${c.name}`}
              className={`h-5 w-5 rounded-full ring-offset-1 ${accent === c.value ? 'ring-2 ring-gray-700' : ''}`}
              style={{ background: c.value }}
              onClick={() => setAccent(c.value)}
            />
          ))}
        </div>
        <button className="rounded border border-gray-300 px-2 py-0.5" aria-pressed={cs} onClick={() => setCs((v) => !v)}>联系客服</button>
        <button className="rounded border border-gray-300 px-2 py-0.5" aria-pressed={narrow} onClick={() => setNarrow((v) => !v)}>
          {narrow ? '宽屏' : '窄屏 390'}
        </button>
        <button className="rounded border border-gray-300 px-2 py-0.5" onClick={onLogout}>退出</button>
      </header>
      <div className="flex min-h-0 flex-1 justify-center">
        <div className={narrow ? 'h-full w-[390px] border-x border-gray-200' : 'h-full w-full'}>
          <GuokitImUi im={im} me={me} theme={theme} callbacks={callbacks} moreItems={[locationItem, product.item]} style={{ height: '100%' }}>
            <ImWorkspace />
            {/* 宿主自己放客服入口：单页组件 ImChat service（空串是平台客服），同 Flutter demo「我」页的联系客服 */}
            {cs && (
              <aside className="fixed bottom-0 right-0 top-11 z-40 flex w-[420px] flex-col border-l border-gray-200 bg-white shadow-xl">
                <button className="absolute right-3 top-3 z-10 rounded px-2 text-gray-500 hover:bg-gray-100" aria-label="关闭客服" onClick={() => setCs(false)}>✕</button>
                <ImChat service="" />
              </aside>
            )}
          </GuokitImUi>
        </div>
      </div>
      {product.picker}
      {notice && <div className="fixed bottom-6 left-1/2 -translate-x-1/2 rounded-lg bg-gray-900 px-4 py-2 text-sm text-white">{notice}</div>}
    </div>
  )
}
