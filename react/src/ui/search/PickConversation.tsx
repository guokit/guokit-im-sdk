import { useMemo, useState } from 'react'
import type { ImConversation } from '@guokit-dev/im'
import { conversationTitle } from '../../core/format'
import { indexOfKeyword } from '../../core/searchSnippet'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useConversations, useFriends } from '../hooks'
import { useFrame } from '../layout/frame'
import { friendDisplayName, userHint } from '../contacts/shared'
import { useFeedback } from '../widgets/feedback'
import { Page } from '../widgets/Page'
import { ConversationAvatar, errorText, Hl, SearchField, SearchRow } from './shared'

/**
 * 选择会话（推荐给朋友）：最近的单聊、群聊（不含客服会话与已退出 / 被移出 / 已解散的群），搜索按好友备注、昵称与群名匹配。
 * 选中确认后把 `userId` 的个人名片发过去：被拒提示原因，否则提示「已发送」并关闭，不跳转。同 Flutter 选择会话页。
 */
export function PickConversationDialog({ userId }: { userId: string }) {
  const { im, strings: s } = useImUi()
  const frame = useFrame()
  const { toast, confirm } = useFeedback()
  const convs = useConversations()
  const friends = useFriends()
  const [input, setInput] = useState('')
  const [busy, setBusy] = useState(false)
  const kw = input.trim()

  const owner = friends.find((f) => f.userId === userId)
  const ownerName = owner ? friendDisplayName(owner) : userHint(im, userId).nickname || userId
  const candidates = useMemo(() => {
    const list = convs.filter((c) => c.type !== 'service' && (c.group ? !c.group.quit : c.peer !== null))
    if (kw === '') return list
    return list.filter((c) => {
      const f = c.peer ? friends.find((x) => x.userId === c.peer!.userId) : undefined
      const texts = [conversationTitle(c, s), f?.remark ?? '', f?.nickname ?? '']
      return texts.some((t) => indexOfKeyword(t, kw) >= 0)
    })
  }, [convs, friends, kw, s])

  const titleOf = (c: ImConversation) => {
    const f = c.peer ? friends.find((x) => x.userId === c.peer!.userId) : undefined
    return f ? friendDisplayName(f) : conversationTitle(c, s)
  }

  const pick = async (c: ImConversation) => {
    if (busy) return
    const to = titleOf(c)
    if (!(await confirm({ content: fill(s.confirmSendCard, { name: ownerName, to }) }))) return
    setBusy(true)
    try {
      const m = await im.sendUserCard(c.group ? { groupId: c.group.groupId } : c.peer!.userId, userId)
      if (m.status === 'rejected') {
        toast(m.errorMessage || s.sendRejected)
        setBusy(false)
        return
      }
      toast(s.sent)
      frame.close()
    } catch (e) {
      toast(errorText(e, s))
      setBusy(false)
    }
  }

  return (
    <Page title={s.pickConversation} className="gkim-pickconv" scroll={false}>
      <div className="gkim-pickconv__bar"><SearchField value={input} onChange={setInput} autoFocus label={s.search} /></div>
      <div className="gkim-search__body">
        {candidates.length === 0
          ? <div className="gkim-empty gkim-grow">{kw === '' ? s.emptyConversations : s.searchNoResult}</div>
          : (
            <ul className="gkim-search__list" aria-label={s.pickConversation}>
              {candidates.map((c) => {
                const title = titleOf(c)
                return (
                  <SearchRow key={c.id} avatar={<ConversationAvatar c={c} title={title} fallbackId={c.group?.groupId ?? c.peer?.userId ?? ''} />}
                    title={<Hl text={title} kw={kw} />} onClick={() => void pick(c)} />
                )
              })}
            </ul>
          )}
      </div>
    </Page>
  )
}
