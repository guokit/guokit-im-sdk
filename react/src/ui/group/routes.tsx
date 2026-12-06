import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { Page } from '../widgets/Page'

/** 群线路由（B4）。认领的路由返回页面，其他返回 undefined。 */
export function renderGroupRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'groupChats':
    case 'groupInfo':
    case 'groupMembers':
    case 'groupNotice':
    case 'selectFriends':
      return <Page title={route.name} />
    default:
      return undefined
  }
}
