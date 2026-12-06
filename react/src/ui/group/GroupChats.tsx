import { useMemo } from 'react'
import { conversationTitle } from '../../core/format'
import { useImUi } from '../context'
import { useConversations } from '../hooks'
import { useNavContext } from '../navigator'
import { ImGroupAvatar } from '../widgets/GroupAvatar'
import { Page } from '../widgets/Page'

/** 群聊列表（通讯录入口）：本地会话里未退群的群，按最近消息排序；不新增接口（FB §4.3）。 */
export function GroupChatsPage() {
  const { strings: s } = useImUi()
  const nav = useNavContext()
  const convs = useConversations()
  const groups = useMemo(() => convs.filter((c) => c.group !== null && !c.group.quit).sort((a, b) => b.lastMsgAt - a.lastMsgAt), [convs])
  return (
    <Page title={s.groupChats} className="gkim-gchats">
      {groups.length === 0
        ? <div className="gkim-empty gkim-grow">{s.emptyGroupChats}</div>
        : (
          <ul className="gkim-gchats__list" aria-label={s.groupChats}>
            {groups.map((c) => {
              const g = c.group!
              const title = conversationTitle(c, s)
              return (
                <li key={c.id}>
                  <button type="button" className="gkim-gchats__row" onClick={() => { nav.open({ name: 'chat', target: { conversation: c } }); if (!nav.workspace) nav.close() }}>
                    <ImGroupAvatar groupId={g.groupId} name={title} url={g.avatarUrl} size={40} />
                    <span className="gkim-gchats__title">{g.memberCount > 0 ? `${title}（${g.memberCount}）` : title}</span>
                  </button>
                </li>
              )
            })}
          </ul>
        )}
    </Page>
  )
}
