import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { GroupChatsPage } from './GroupChats'
import { ImGroupInfo } from './GroupInfo'
import { GroupMembersPage } from './GroupMembers'
import { GroupNoticePage } from './GroupNotice'
import { SelectFriendsDialog } from './SelectFriends'

/** 群线路由（B4）。认领的路由返回页面，其他返回 undefined。 */
export function renderGroupRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'groupChats':
      return <GroupChatsPage />
    case 'groupInfo':
      return <ImGroupInfo key={route.groupId} groupId={route.groupId} />
    case 'groupMembers':
      return <GroupMembersPage key={route.groupId} groupId={route.groupId} />
    case 'groupNotice':
      return <GroupNoticePage key={route.groupId} groupId={route.groupId} />
    case 'selectFriends':
      return <SelectFriendsDialog groupId={route.groupId} onPick={route.onPick} />
    default:
      return undefined
  }
}
