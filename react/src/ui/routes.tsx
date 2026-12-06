import type { ReactNode } from 'react'
import type { ImRoute } from './navigator'
import { ImChat } from './chat/ChatPage'
import { ImConversationList } from './conversation/ConversationList'
import { ReportDialog } from './menu/Report'
import { ImageViewer } from './viewer/ImageViewer'
import { VideoPlayer } from './viewer/VideoPlayer'
import { renderContactsRoute } from './contacts/routes'
import { renderGroupRoute } from './group/routes'
import { renderPrivacyRoute } from './privacy/routes'
import { renderSearchRoute } from './search/routes'

/**
 * 路由 → 页面。静态 switch，不用模块副作用登记（包声明了 sideEffects 只含 CSS，登记式会被打包器摇掉）。
 * 页面不 import 本文件，避免循环。
 */
/** 每次打开锚点都是新的 target 对象：按对象编号做 key，退出锚点后再点同一条命中也会重新定位。 */
const anchorOpens = new WeakMap<object, number>()
let anchorSeq = 0
function anchorKey(t: object): number {
  let n = anchorOpens.get(t)
  if (n == null) anchorOpens.set(t, (n = ++anchorSeq))
  return n
}

export function renderRoute(route: ImRoute): ReactNode {
  switch (route.name) {
    case 'conversations':
      return <ImConversationList />
    case 'chat': {
      const t = route.target
      if (t.anchor) return <ImChat key={`a${anchorKey(t)}`} anchor={t.anchor} conversation={t.conversation} />
      if (t.conversation) return <ImChat key={`c${t.conversation.id}`} conversation={t.conversation} />
      if (t.service != null) return <ImChat key={`s${t.service}`} service={t.service} />
      if (t.group) return <ImChat key={`g${t.group}`} group={t.group} />
      return <ImChat key={`p${t.peer}`} peer={t.peer} />
    }
    case 'report':
      return <ReportDialog target={route.target} title={route.title} messageIds={route.messageIds} />
    case 'imageViewer':
      return <ImageViewer images={route.images} index={route.index} />
    case 'videoPlayer':
      return <VideoPlayer message={route.message} />
    default:
      // B 期各线自管自己的路由，彼此不改同一个文件。
      return renderContactsRoute(route) ?? renderGroupRoute(route) ?? renderPrivacyRoute(route) ?? renderSearchRoute(route) ?? null
  }
}
