import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { ConversationSearch } from './ConversationSearch'
import { ImSearch } from './ImSearch'
import { PickConversationDialog } from './PickConversation'

/** 搜索线路由（C 期）。认领的路由返回页面，其他返回 undefined。 */
export function renderSearchRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'search':
      return <ImSearch />
    case 'convSearch':
      // 换会话或换关键词时重新挂载，输入与结果不串。
      return <ConversationSearch key={`${route.conversationId}:${route.keyword ?? ''}`}
        conversationId={route.conversationId} title={route.title} keyword={route.keyword} />
    case 'pickConversation':
      return <PickConversationDialog key={route.userId} userId={route.userId} />
    default:
      return undefined
  }
}
