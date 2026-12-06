import { useEffect, useMemo, useRef, useState, type KeyboardEvent } from 'react'
import type { ImConversation, ImFriend, ImMessage, ImSearchHit } from '@guokit-dev/im'
import { conversationTitle, formatConversationTime } from '../../core/format'
import { indexOfKeyword, searchSnippet, searchSource } from '../../core/searchSnippet'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useConversations, useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import {
  chatTargetOfHit, ConversationAvatar, DEBOUNCE_MS, errorText, Hl, isRateLimited, openSearchHit, SearchField, SearchFooter, SearchRow,
} from './shared'

/** 联系人、群聊各先显示几条，多了「查看更多」。 */
const FOLD = 3

/** 一个会话里命中的消息（新的在前）。 */
interface HitGroup { conversationId: number; conversation: ImConversation | null; first: ImMessage; count: number }

function groupHits(hits: readonly ImSearchHit[]): HitGroup[] {
  const map = new Map<number, HitGroup>()
  for (const h of hits) {
    const id = h.message.conversationId
    if (id === null) continue
    const g = map.get(id)
    if (g) g.count++
    else map.set(id, { conversationId: id, conversation: h.conversation, first: h.message, count: 1 })
  }
  return [...map.values()].sort((a, b) => b.first.createdAt - a.first.createdAt)
}

export interface ImSearchProps {
  /** 点「取消」或按 Esc。不传时在 `ImWorkspace` 里换回会话列表；单独放 `ImSearch`（不在 `ImWorkspace` 里）时必须传，否则取消没有反应。 */
  onCancel?: () => void
}

/**
 * 全局搜索（设计稿 18，口径同 FC §3.3）：联系人、群聊（本地）与聊天记录（服务端，按会话归组）。
 * 点联系人、群聊打开聊天；只有 1 条的聊天记录进锚点模式；多条的打开会话并在右侧抽屉列出会话内结果。
 */
export function ImSearch({ onCancel }: ImSearchProps) {
  const { im, strings: s } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const { toast } = useFeedback()
  const friends = useFriends()
  const convs = useConversations()

  const [input, setInput] = useState('')
  /** 当前结果对应的关键词（去过首尾空白）；空串是空白态。 */
  const [kw, setKw] = useState('')
  const [hits, setHits] = useState<readonly ImSearchHit[]>([])
  const [cursor, setCursor] = useState<string | null>(null)
  const [searching, setSearching] = useState(false)
  const [loadingMore, setLoadingMore] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [allContacts, setAllContacts] = useState(false)
  const [allGroups, setAllGroups] = useState(false)
  /** 轮次号：新一轮开始（含清空）时 +1，回来的结果轮次不对就丢掉。 */
  const round = useRef(0)
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  useEffect(() => () => { clearTimeout(timer.current); round.current++ }, [])

  const cancel = () => (onCancel ? onCancel() : nav.open({ name: 'conversations' }))

  const search = async (k: string) => {
    const r = ++round.current
    setKw(k)
    setHits([])
    setCursor(null)
    setSearching(true)
    setLoadingMore(false)
    setError(null)
    setAllContacts(false)
    setAllGroups(false)
    try {
      const res = await im.searchMessages(k, { limit: 50 })
      if (r !== round.current) return
      setHits(res.items)
      setCursor(res.nextCursor)
    } catch (e) {
      if (r !== round.current) return
      setError(e)
    }
    setSearching(false)
  }

  const onChange = (v: string) => {
    setInput(v)
    clearTimeout(timer.current)
    const k = v.trim()
    if (k === '') {
      round.current++
      setKw('')
      setHits([])
      setCursor(null)
      setSearching(false)
      setLoadingMore(false)
      setError(null)
      return
    }
    timer.current = setTimeout(() => void search(k), DEBOUNCE_MS)
  }

  const loadMore = async () => {
    if (loadingMore || cursor === null) return
    const r = round.current
    setLoadingMore(true)
    try {
      const res = await im.searchMessages(kw, { cursor, limit: 50 })
      if (r !== round.current) return
      setHits((h) => [...h, ...res.items])
      setCursor(res.nextCursor)
    } catch (e) {
      if (r !== round.current) return
      toast(isRateLimited(e) ? s.rateLimited : errorText(e, s))
    }
    setLoadingMore(false)
  }

  const has = (t: string) => indexOfKeyword(t, kw) >= 0
  const matchedFriends = useMemo(
    () => (kw === '' ? [] : friends.filter((f) => [f.remark, f.nickname, f.userId].some((t) => indexOfKeyword(t, kw) >= 0))),
    [friends, kw],
  )
  const matchedGroups = useMemo(
    () => (kw === '' ? [] : convs.filter((c) => c.group !== null && !c.group.quit && indexOfKeyword(c.group.name, kw) >= 0)),
    [convs, kw],
  )
  const msgGroups = useMemo(() => groupHits(hits), [hits])
  const more = cursor !== null
  const mainChat = nav.state.main?.name === 'chat' ? nav.state.main.target : null
  const openedId = mainChat?.conversation?.id ?? mainChat?.anchor?.conversationId ?? null

  const friendRow = (f: ImFriend) => {
    const name = f.remark !== ''
      ? (f.nickname !== '' ? `${f.remark}（${f.nickname}）` : f.remark)
      : (f.nickname !== '' ? f.nickname : f.userId)
    // 显示名里没命中、是账号命中的，第二行写出账号。
    const showAccount = !has(name) && has(f.userId)
    return (
      <SearchRow key={f.userId}
        avatar={<Avatar id={f.userId} name={f.remark || f.nickname || f.userId} url={f.avatarUrl || undefined} />}
        title={<Hl text={name} kw={kw} />}
        subtitle={showAccount ? <Hl text={fill(s.accountLabel, { id: f.userId })} kw={kw} /> : undefined}
        onClick={() => nav.open({ name: 'chat', target: { peer: f.userId } })} />
    )
  }

  const groupRow = (c: ImConversation) => {
    const g = c.group!
    const title = conversationTitle(c, s)
    return (
      <SearchRow key={c.id} avatar={<ConversationAvatar c={c} title={title} fallbackId={g.groupId} />}
        title={<><Hl text={title} kw={kw} />{g.memberCount > 0 && `（${g.memberCount}）`}</>}
        onClick={() => nav.open({ name: 'chat', target: { conversation: c } })} />
    )
  }

  const messageRow = (g: HitGroup) => {
    const c = g.conversation
    const m = g.first
    const gid = m.groupId
    const title = c ? conversationTitle(c, s) : (gid ? s.groupChat : m.from)
    const avatar = <ConversationAvatar c={c} title={title} fallbackId={gid || m.from} group={!!gid} />
    const selected = g.conversationId === openedId
    if (!more && g.count === 1) {
      return (
        <SearchRow key={g.conversationId} avatar={avatar} title={title} selected={selected}
          time={formatConversationTime(m.createdAt, s)}
          subtitle={<Hl text={searchSnippet(searchSource(m, s), kw)} kw={kw} />}
          onClick={() => openSearchHit(nav, toast, s, m, c)} />
      )
    }
    const openRelated = () => {
      // 打开主区会清掉抽屉，所以先开聊天、再开会话内搜索抽屉；推不出会话对方时只开抽屉。
      const target = chatTargetOfHit(m, c)
      if (target) nav.open({ name: 'chat', target })
      nav.open({ name: 'convSearch', conversationId: g.conversationId, title, keyword: kw })
    }
    return (
      <SearchRow key={g.conversationId} avatar={avatar} title={title} selected={selected}
        subtitle={fill(s.searchRelated, { n: more ? `${g.count}+` : g.count })} onClick={openRelated} />
    )
  }

  const results = () => {
    const noMessages = !searching && error === null && msgGroups.length === 0
    if (matchedFriends.length === 0 && matchedGroups.length === 0 && noMessages) {
      return <div className="gkim-empty gkim-grow">{s.searchNoResult}</div>
    }
    return (
      <div className="gkim-search__results">
        {matchedFriends.length > 0 && (
          <section className="gkim-search__block" aria-label={s.searchContacts}>
            <h3 className="gkim-search__blocktitle">{s.searchContacts}</h3>
            <ul className="gkim-search__list">{(allContacts ? matchedFriends : matchedFriends.slice(0, FOLD)).map(friendRow)}</ul>
            {!allContacts && matchedFriends.length > FOLD && <SearchFooter text={s.searchMore} accent onClick={() => setAllContacts(true)} />}
          </section>
        )}
        {matchedGroups.length > 0 && (
          <section className="gkim-search__block" aria-label={s.searchGroups}>
            <h3 className="gkim-search__blocktitle">{s.searchGroups}</h3>
            <ul className="gkim-search__list">{(allGroups ? matchedGroups : matchedGroups.slice(0, FOLD)).map(groupRow)}</ul>
            {!allGroups && matchedGroups.length > FOLD && <SearchFooter text={s.searchMore} accent onClick={() => setAllGroups(true)} />}
          </section>
        )}
        {!noMessages && (
          <section className="gkim-search__block" aria-label={s.searchMessagesTitle}>
            <h3 className="gkim-search__blocktitle">{s.searchMessagesTitle}</h3>
            {searching
              ? <SearchFooter text="" loading />
              : error !== null
                ? <SearchFooter text={isRateLimited(error) ? s.rateLimited : s.searchFailed} onClick={() => void search(kw)} />
                : (
                  <>
                    <ul className="gkim-search__list">{msgGroups.map(messageRow)}</ul>
                    {more && <SearchFooter text={s.searchLoadMore} accent loading={loadingMore} onClick={() => void loadMore()} />}
                  </>
                )}
          </section>
        )}
      </div>
    )
  }

  const onKeyDown = (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'Escape') { e.stopPropagation(); cancel() }
  }
  return (
    <section className={`gkim-search gkim-search--${frame.kind}`} aria-label={s.search}>
      <div className="gkim-search__head">
        <SearchField value={input} onChange={onChange} autoFocus label={s.search} onKeyDown={onKeyDown} />
        <button type="button" className="gkim-search__cancel" onClick={cancel}>{s.cancel}</button>
      </div>
      <div className="gkim-search__body">{kw === '' ? null : results()}</div>
    </section>
  )
}
