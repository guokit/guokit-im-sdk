import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { Page } from '../widgets/Page'

/** 好友线路由（B3）。认领的路由返回页面，其他返回 undefined。 */
export function renderContactsRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'contacts':
    case 'contactProfile':
    case 'newFriends':
    case 'userCard':
    case 'friendSettings':
    case 'friendGroups':
    case 'addFriend':
      return <Page title={route.name} />
    default:
      return undefined
  }
}
