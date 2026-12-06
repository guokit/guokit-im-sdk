import type { ReactNode } from 'react'
import type { ImRoute } from './navigator'
import { ImChat } from './chat/ChatPage'
import { ImConversationList } from './conversation/ConversationList'

/**
 * 路由 → 页面。静态 switch，不用模块副作用登记（包声明了 sideEffects 只含 CSS，登记式会被打包器摇掉）。
 * 页面不 import 本文件，避免循环。
 */
export function renderRoute(route: ImRoute): ReactNode {
  switch (route.name) {
    case 'conversations':
      return <ImConversationList />
    case 'chat': {
      const t = route.target
      if (t.conversation) return <ImChat key={`c${t.conversation.id}`} conversation={t.conversation} />
      if (t.group) return <ImChat key={`g${t.group}`} group={t.group} />
      return <ImChat key={`p${t.peer}`} peer={t.peer} />
    }
    default:
      return null
  }
}
