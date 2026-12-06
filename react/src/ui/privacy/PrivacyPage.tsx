import { useCallback, useEffect, useRef, useState } from 'react'
import { ImApiError, type ImBlockItem, type ImFriendAddPolicy } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Switch } from '../group/shared'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Page } from '../widgets/Page'

const PAGE = 50

function errorText(e: unknown, fallback: string) {
  return e instanceof ImApiError && e.message ? e.message : fallback
}

/** 拉黑日期：本地时区 yyyy/MM/dd，同 Flutter `imDate`。 */
function ymd(ms: number): string {
  const d = new Date(ms)
  return `${d.getFullYear()}/${String(d.getMonth() + 1).padStart(2, '0')}/${String(d.getDate()).padStart(2, '0')}`
}

/** 黑名单列表：滚到底翻页，「移出」即 unblock。`onCount` 回报已加载人数（还有更多时带 +）。 */
function Blocklist({ onCount }: { onCount?: (text: string) => void }) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const [items, setItems] = useState<ImBlockItem[] | null>(null)
  const [hasMore, setHasMore] = useState(false)
  const [busy, setBusy] = useState<Set<string>>(new Set())
  const loading = useRef(false)
  const fetchMore = useCallback(async (reset = false) => {
    if (loading.current) return
    loading.current = true
    try {
      const r = await im.blocks({ offset: reset ? 0 : items?.length ?? 0, limit: PAGE })
      setItems((old) => (reset || !old ? r.items : [...old, ...r.items]))
      setHasMore(r.hasMore)
    } catch (e) {
      setItems((old) => old ?? [])
      toast(errorText(e, s.operationFailed))
    } finally {
      loading.current = false
    }
  }, [im, items, toast, s])
  useEffect(() => { fetchMore(true) }, [im]) // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => {
    if (items) onCount?.(hasMore ? `${items.length}+` : String(items.length))
  }, [items, hasMore, onCount])
  const unblock = async (b: ImBlockItem) => {
    setBusy((x) => new Set(x).add(b.userId))
    try {
      await im.unblock(b.userId)
      setItems((old) => old?.filter((x) => x.userId !== b.userId) ?? null)
    } catch (e) {
      toast(errorText(e, s.operationFailed))
    } finally {
      setBusy((x) => { const n = new Set(x); n.delete(b.userId); return n })
    }
  }
  if (!items) return <div className="gkim-loading"><span className="gkim-msglist__spinner" role="img" aria-label="…" /></div>
  if (!items.length) return <div className="gkim-empty gkim-privacy__empty">{s.emptyBlocklist}</div>
  return (
    <ul className="gkim-blocklist" aria-label={s.blocklist}
      onScroll={(e) => {
        const el = e.currentTarget
        if (hasMore && el.scrollHeight - el.scrollTop - el.clientHeight < 200) fetchMore()
      }}>
      {items.map((b) => {
        const name = b.nickname || fill(s.unknownUser, { id: b.userId })
        return (
          <li key={b.userId} className="gkim-blocklist__row">
            <Avatar id={b.userId} name={name} url={b.avatarUrl || undefined} />
            <span className="gkim-blocklist__body">
              <span className="gkim-blocklist__name">{name}</span>
              <span className="gkim-blocklist__date">{fill(s.blockedAt, { date: ymd(b.createdAt) })}</span>
            </span>
            <button type="button" className="gkim-btn gkim-btn--sm" disabled={busy.has(b.userId)}
              aria-label={`${s.unblock} ${name}`} onClick={() => unblock(b)}>{s.unblock}</button>
          </li>
        )
      })}
      {hasMore && <li className="gkim-blocklist__more"><button type="button" className="gkim-linkbtn" onClick={() => fetchMore()}>…</button></li>}
    </ul>
  )
}

/**
 * 隐私：加好友方式三选一（进来读 `features().addPolicy`，点了即 `setFriendAddPolicy`，失败回滚）；
 * 下面「允许通过名片添加我」开关（`features().addByCard` / `setFriendAddByCard`，同样失败回滚）。
 * 宽屏主区里黑名单作为第二段直接列出（设计稿 12）；窄屏、抽屉里是一行入口，点进黑名单页。同 Flutter `ImPrivacyPage`。
 */
export function ImPrivacy() {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const frame = useFrame()
  const nav = useNavContext()
  const [policy, setPolicy] = useState<number | null>(null)
  const [byCard, setByCard] = useState(true)
  const [count, setCount] = useState<string | null>(null)
  const inline = frame.kind === 'main'
  useEffect(() => {
    let live = true
    im.features().then((f) => { if (live) { setPolicy(f.addPolicy); setByCard(f.addByCard) } }, () => { if (live) setPolicy((p) => p ?? 0) })
    if (!inline) im.blocks({ limit: 100 }).then((r) => { if (live) setCount(r.hasMore ? `${r.items.length}+` : String(r.items.length)) }, () => {})
    return () => { live = false }
  }, [im, inline])
  const choose = async (p: number) => {
    const old = policy
    if (p === old) return
    setPolicy(p)
    try {
      await im.setFriendAddPolicy(p as ImFriendAddPolicy)
    } catch (e) {
      setPolicy(old)
      toast(errorText(e, s.operationFailed))
    }
  }
  const toggleByCard = async (v: boolean) => {
    setByCard(v)
    try {
      await im.setFriendAddByCard(v)
    } catch (e) {
      setByCard(!v)
      toast(errorText(e, s.operationFailed))
    }
  }
  const onCount = useCallback((t: string) => setCount(t), [])
  return (
    <Page title={s.privacyTitle} className="gkim-privacy">
      <section className="gkim-privacy__card" aria-labelledby="gkim-privacy-policy">
        <h3 id="gkim-privacy-policy" className="gkim-privacy__h">{s.addMeWhen}</h3>
        {policy === null
          ? <div className="gkim-loading"><span className="gkim-msglist__spinner" role="img" aria-label="…" /></div>
          : (
            <div role="radiogroup" aria-labelledby="gkim-privacy-policy" className="gkim-privacy__options">
              {s.addPolicyTitles.map((t, i) => (
                <label key={i} className={`gkim-privacy__opt${policy === i ? ' gkim-privacy__opt--on' : ''}`}>
                  <input type="radio" name="gkim-add-policy" checked={policy === i} onChange={() => choose(i)} />
                  <span className="gkim-privacy__opt-text">
                    <span className="gkim-privacy__opt-title">{t}</span>
                    {s.addPolicyTips[i] && <span className="gkim-privacy__opt-tip">{s.addPolicyTips[i]}</span>}
                  </span>
                </label>
              ))}
            </div>
          )}
        {policy !== null && (
          <div className="gkim-privacy__switch">
            <span className="gkim-grow">{s.addByCard}</span>
            <Switch label={s.addByCard} checked={byCard} onChange={(v) => void toggleByCard(v)} />
          </div>
        )}
      </section>
      {inline
        ? (
          <section className="gkim-privacy__card" aria-labelledby="gkim-privacy-block">
            <h3 id="gkim-privacy-block" className="gkim-privacy__h">{s.blocklist}{count !== null && <span className="gkim-privacy__count">{count}</span>}</h3>
            <p className="gkim-privacy__tip">{s.blocklistTip}</p>
            <Blocklist onCount={onCount} />
          </section>
        )
        : (
          <section className="gkim-privacy__card gkim-privacy__card--row">
            <button type="button" className="gkim-privacy__row" onClick={() => nav.open({ name: 'blocklist' })}>
              <span className="gkim-grow">{s.blocklist}</span>
              {count !== null && <span className="gkim-privacy__row-value">{fill(s.peopleCount, { n: count })}</span>}
              <Icon name="chevron" size={16} />
            </button>
          </section>
        )}
    </Page>
  )
}

/** 黑名单页（窄屏从隐私页进入）。 */
export function BlocklistPage() {
  const s = useImUi().strings
  return (
    <Page title={s.blocklist} className="gkim-privacy">
      <p className="gkim-privacy__tip gkim-privacy__tip--page">{s.blocklistTip}</p>
      <Blocklist />
    </Page>
  )
}
