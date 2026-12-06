import { useEffect, useRef, useState } from 'react'
import type { ImSearchHit } from '@guokit-dev/im'
import { conversationTitle, formatConversationTime } from '../../core/format'
import { searchSnippet, searchSource } from '../../core/searchSnippet'
import { useImUi } from '../context'
import { useConversations } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { useMembers } from '../group/shared'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Page } from '../widgets/Page'
import { DEBOUNCE_MS, errorText, Hl, isRateLimited, openSearchHit, SearchField, SearchFooter, SearchRow } from './shared'

const PAGE = 20

export interface ConversationSearchProps {
  conversationId: number
  /** 页头标题（会话名）。 */
  title: string
  /** 从全局搜索带过来的关键词，带了就立即搜；从资料页进来为空。 */
  keyword?: string
}

/**
 * 会话内搜索（设计稿 19 右侧抽屉，口径同 FC §3.4，不导出）。滚到底自动拉下一页；
 * 点结果主区进锚点模式，宽屏抽屉保留、当前结果高亮。
 */
export function ConversationSearch({ conversationId, title, keyword = '' }: ConversationSearchProps) {
  const { im, me, strings: s } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const { toast } = useFeedback()
  const convs = useConversations()
  const conv = convs.find((c) => c.id === conversationId) ?? null

  const [input, setInput] = useState(keyword)
  const [kw, setKw] = useState('')
  const [hits, setHits] = useState<readonly ImSearchHit[]>([])
  const [cursor, setCursor] = useState<string | null>(null)
  const [searching, setSearching] = useState(false)
  const [loadingMore, setLoadingMore] = useState(false)
  /** 翻页失败后停住，等点底部重试，不随滚动反复请求。 */
  const [moreFailed, setMoreFailed] = useState(false)
  const [error, setError] = useState<unknown>(null)
  const [current, setCurrent] = useState<number | null>(null)
  const round = useRef(0)
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  const listRef = useRef<HTMLDivElement>(null)

  // 群聊按成员表显示发送人；本地没有会话时用命中的消息判断是不是群。
  const gid = conv?.group?.groupId ?? hits.find((h) => h.message.groupId)?.message.groupId ?? null
  const { cache: members } = useMembers(gid)

  const search = async (k: string) => {
    const r = ++round.current
    setKw(k)
    setHits([])
    setCursor(null)
    setSearching(true)
    setLoadingMore(false)
    setMoreFailed(false)
    setError(null)
    try {
      const res = await im.searchMessages(k, { conversationId, limit: PAGE })
      if (r !== round.current) return
      setHits(res.items)
      setCursor(res.nextCursor)
    } catch (e) {
      if (r !== round.current) return
      setError(e)
    }
    setSearching(false)
  }

  useEffect(() => {
    const k = keyword.trim()
    if (k !== '') void search(k)
    return () => { clearTimeout(timer.current); round.current++ }
    // 只在挂载时按带来的关键词搜一次。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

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
      setMoreFailed(false)
      setError(null)
      return
    }
    timer.current = setTimeout(() => void search(k), DEBOUNCE_MS)
  }

  /** `retry`：点底部「点击重试」，越过翻页失败的停住。 */
  const loadMore = async (retry = false) => {
    if (loadingMore || (moreFailed && !retry) || searching || cursor === null) return
    const r = round.current
    setMoreFailed(false)
    setLoadingMore(true)
    try {
      const res = await im.searchMessages(kw, { conversationId, cursor, limit: PAGE })
      if (r !== round.current) return
      setHits((h) => [...h, ...res.items])
      setCursor(res.nextCursor)
    } catch (e) {
      if (r !== round.current) return
      setMoreFailed(true)
      toast(isRateLimited(e) ? s.rateLimited : errorText(e, s))
    }
    setLoadingMore(false)
  }

  const nearBottom = () => {
    const el = listRef.current
    return !!el && el.clientHeight > 0 && el.scrollHeight - el.scrollTop - el.clientHeight < 200
  }
  // 一页撑不满时滚不动，接着拉。
  useEffect(() => {
    if (cursor !== null && !searching && nearBottom()) void loadMore()
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [hits])

  const open = (h: ImSearchHit) => {
    const c = h.conversation ?? conv
    // 宽屏抽屉里：打开主区会清掉抽屉，同一批更新里把抽屉原样放回（下标不变，不重新挂载，结果与滚动位置都在）。
    // 窄屏抽屉是整页：聊天压到栈顶（同 Flutter），返回回到结果；单页组件模式下聊天交给宿主，抽屉本来就不动。
    const narrow = nav.workspace && frame.kind === 'page'
    const keep = nav.workspace && frame.kind === 'drawer' ? nav.state.drawer : []
    if (!openSearchHit(nav, toast, s, h.message, c, narrow ? nav.push : undefined)) return
    for (const r of keep) nav.open(r)
    setCurrent(h.message.id)
  }

  const row = (h: ImSearchHit) => {
    const m = h.message
    const c = h.conversation ?? conv
    let name: string
    let url = ''
    if (m.isSelf) {
      // 与聊天页一致：本人用宿主传的昵称与头像。
      name = me.nickname || (members ? members.nameOf(m.from) : s.you)
      url = me.avatarUrl ?? ''
    } else if (members) {
      name = members.nameOf(m.from)
      url = members.get(m.from)?.avatarUrl ?? ''
    } else {
      name = c ? conversationTitle(c, s) : m.from
      url = c?.peer?.avatarUrl ?? ''
    }
    return (
      <SearchRow key={m.id ?? m.clientMsgId} small selected={current !== null && m.id === current}
        avatar={<Avatar id={m.from} name={name} url={url || undefined} />}
        title={name} time={formatConversationTime(m.createdAt, s)}
        subtitle={<Hl text={searchSnippet(searchSource(m, s), kw, 20)} kw={kw} />}
        onClick={() => open(h)} />
    )
  }

  let body = null
  if (kw !== '') {
    if (searching) body = <SearchFooter text="" loading />
    else if (error !== null) body = <SearchFooter text={isRateLimited(error) ? s.rateLimited : s.searchFailed} onClick={() => void search(kw)} />
    else if (hits.length === 0) body = <div className="gkim-empty gkim-grow">{s.searchNoResult}</div>
    else {
      body = (
        <>
          <ul className="gkim-search__list">{hits.map(row)}</ul>
          {cursor === null
            ? <SearchFooter text={s.searchNoMore} />
            : moreFailed
              ? <SearchFooter text={s.searchFailed} accent onClick={() => void loadMore(true)} />
              : <SearchFooter text="" loading />}
        </>
      )
    }
  }
  return (
    <Page title={title} className="gkim-search gkim-convsearch" scroll={false}>
      <div className="gkim-convsearch__bar">
        <SearchField value={input} onChange={onChange} autoFocus={keyword.trim() === ''} label={s.search} />
      </div>
      <div className="gkim-search__body" ref={listRef} onScroll={() => { if (nearBottom()) void loadMore() }}>{body}</div>
    </Page>
  )
}
