import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { Page } from '../widgets/Page'

/** 隐私与黑名单路由（B5）。认领的路由返回页面，其他返回 undefined。 */
export function renderPrivacyRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'privacy':
    case 'blocklist':
      return <Page title={route.name} />
    default:
      return undefined
  }
}
