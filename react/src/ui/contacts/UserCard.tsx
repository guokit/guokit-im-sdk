import { useState } from 'react'
import { ImApiError } from '@guokit-dev/im'
import { conversationTitle } from '../../core/format'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFriends, useConversations } from '../hooks'
import { useFrame } from '../layout/frame'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Menu, useContextMenu, type MenuEntry } from '../widgets/Menu'
import { Page } from '../widgets/Page'
import { errorText, friendDisplayName, safe, useFriendGroups, userHint, ymd } from './shared'

/** 申请附言上限，与服务端一致。 */
const MESSAGE_MAX = 50

export interface ImUserCardProps {
  userId: string
  /** 从聊天里的个人名片点开时传那条名片消息的 id：陌生人形态加好友时随申请带上，对方的申请里会显示推荐人。 */
  cardMessageId?: number
}

/**
 * 资料卡：好友与陌生人两种形态（设计稿 07 主区、09 抽屉，口径同 FB §4.3）。好友看内存好友表，推送来了就地切换。
 * 陌生人的资料 SDK 拿不到：用 `rememberUser` 记下的昵称头像，或单聊会话里的对方资料；都没有只显示 userId。
 */
export function ImUserCard({ userId, cardMessageId }: ImUserCardProps) {
  const { im, me, strings: s } = useImUi()
  const nav = useNavContext()
  const frame = useFrame()
  const { toast, confirm } = useFeedback()
  const friends = useFriends()
  useConversations() // 会话变了（对方改昵称）时重渲染，取到最新的会话资料。
  const [groups] = useFriendGroups(im)
  const menu = useContextMenu()
  const [message, setMessage] = useState(() => (me.nickname ? fill(s.friendRequestDefault, { name: me.nickname }) : ''))
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState<{ text: string; error: boolean } | null>(null)

  const friend = friends.find((f) => f.userId === userId) ?? safe(() => im.friend(userId), null)
  const isSelf = im.currentUserId === userId
  const hint = userHint(im, userId)
  const nickname = friend?.nickname || hint.nickname
  const title = friend ? friendDisplayName(friend) : hint.nickname || userId
  const avatarUrl = friend?.avatarUrl || hint.avatarUrl
  const main = frame.kind === 'main'
  // 「查找聊天记录」要单聊会话 id；本地没有会话就不显示那一行（FC §3.2）。
  const conv = friend ? safe(() => im.conversationWith(userId), null) : null

  const run = async (f: () => Promise<void>) => {
    try { await f(); return true } catch (e) { toast(errorText(e, s.operationFailed)); return false }
  }
  const entries: MenuEntry[] = [
    ...(friend ? [{ label: s.recommendToFriend, onSelect: () => nav.open({ name: 'pickConversation', userId }) }] : []),
    {
      label: s.blockUser,
      onSelect: async () => {
        if (await confirm({ title: s.blockUser, content: s.blockConfirm, danger: true })) void run(() => im.block(userId))
      },
    },
    { label: s.report, onSelect: () => nav.open({ name: 'report', target: userId, title: s.report }) },
    ...(friend
      ? [{
        label: s.deleteFriend, danger: true,
        onSelect: async () => {
          const ok = await confirm({ content: fill(s.deleteFriendConfirm, { name: friendDisplayName(friend) }), ok: s.deleteFriend, danger: true })
          if (ok && await run(() => im.deleteFriend(userId))) frame.back()
        },
      }]
      : []),
  ]
  const moreBtn = isSelf ? null : (
    <button type="button" className="gkim-iconbtn" aria-label={s.more} title={s.more} aria-haspopup="menu" aria-expanded={!!menu.at}
      onClick={(e) => {
        const r = e.currentTarget.getBoundingClientRect()
        menu.open({ x: r.left, y: r.bottom + 4 })
      }}><Icon name="more" /></button>
  )

  const add = async () => {
    setBusy(true)
    setResult(null)
    try {
      const r = await im.addFriend(userId, message.trim(), cardMessageId !== undefined ? { cardMessageId } : {})
      setResult({ text: r.status === 'friend' ? s.becameFriends : s.requestSent, error: false })
    } catch (e) {
      const code = e instanceof ImApiError ? e.code : ''
      const text = code === 'IM_FRIEND_ADD_DENIED' ? s.addDenied : code === 'IM_BLOCKED' ? s.addBlocked
        : code === 'IM_RATE_LIMITED' ? s.rateLimited : errorText(e, s.operationFailed)
      setResult({ text, error: true })
    } finally {
      setBusy(false)
    }
  }

  const stranger = !friend && !isSelf
  const head = (
    <div className={`gkim-usercard__head${stranger ? ' gkim-usercard__head--center' : ''}`}>
      <Avatar id={userId} name={title} url={avatarUrl} size={stranger ? 72 : 64} />
      <div className="gkim-usercard__who">
        <div className="gkim-usercard__name">{title}</div>
        {friend && friend.remark !== '' && nickname !== '' && <div className="gkim-usercard__sub">{fill(s.nicknameLabel, { name: nickname })}</div>}
        <div className="gkim-usercard__sub">{fill(s.accountLabel, { id: userId })}</div>
        {stranger && <span className="gkim-usercard__tag">{s.notFriendYet}</span>}
      </div>
      {main && moreBtn}
    </div>
  )

  let body = null
  if (friend) {
    const names = (groups ?? []).filter((g) => friend.groupIds.includes(g.id)).map((g) => g.name)
    body = (
      <>
        <div className="gkim-usercard__rows">
          <button type="button" className="gkim-usercard__row" onClick={() => nav.open({ name: 'friendSettings', userId })}>
            <span className="gkim-usercard__label">{s.remarkAndGroups}</span>
            <span className="gkim-usercard__value">{names.join('、')}</span>
            <Icon name="chevron" size={16} />
          </button>
          {friend.createdAt > 0 && (
            <div className="gkim-usercard__row">
              <span className="gkim-usercard__label">{s.friendSince}</span>
              <span className="gkim-usercard__value">{ymd(friend.createdAt)}</span>
            </div>
          )}
          {conv && (
            <button type="button" className="gkim-usercard__row"
              onClick={() => nav.open({ name: 'convSearch', conversationId: conv.id, title: conversationTitle(conv, s) })}>
              <span className="gkim-usercard__label">{s.findChatHistory}</span>
              <span className="gkim-usercard__value" />
              <Icon name="chevron" size={16} />
            </button>
          )}
        </div>
        <button type="button" className="gkim-btn gkim-btn--primary gkim-usercard__chat" onClick={() => {
          nav.open({ name: 'chat', target: { peer: userId } })
          // 单页组件模式下聊天交给宿主，资料卡抽屉顺手关掉。
          if (!nav.workspace) nav.close()
        }}>{s.sendMessage}</button>
      </>
    )
  } else if (stranger) {
    body = (
      <form className="gkim-usercard__request" onSubmit={(e) => { e.preventDefault(); void add() }}>
        <label className="gkim-usercard__request-title" htmlFor={`gkim-req-${userId}`}>{s.friendRequestTitle}</label>
        <textarea id={`gkim-req-${userId}`} className="gkim-input gkim-usercard__message" rows={3} maxLength={MESSAGE_MAX}
          value={message} onChange={(e) => setMessage(e.target.value)} />
        <div className="gkim-usercard__count">{message.length} / {MESSAGE_MAX}</div>
        <button type="submit" className="gkim-btn gkim-btn--primary gkim-usercard__send" disabled={busy}>{s.sendRequest}</button>
        {result && (
          <p className={`gkim-usercard__result${result.error ? ' gkim-usercard__result--error' : ''}`} role={result.error ? 'alert' : 'status'}>
            {result.text}
          </p>
        )}
      </form>
    )
  }

  const menuEl = menu.at && <Menu entries={entries} x={menu.at.x} y={menu.at.y} onClose={menu.close} label={title} />
  // 宽屏主区：居中一张卡，「…」在卡内右上（设计稿 07）；其他框：页头标题「资料卡」，「…」在页头。
  if (main) {
    return (
      <section className="gkim-usercard gkim-usercard--main" aria-label={s.userCardTitle}>
        <div className="gkim-usercard__card">{head}{body}</div>
        {menuEl}
      </section>
    )
  }
  return (
    <Page title={s.userCardTitle} className="gkim-usercard" actions={moreBtn}>
      {head}
      {body}
      {menuEl}
    </Page>
  )
}
