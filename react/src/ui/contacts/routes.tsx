import type { ReactNode } from 'react'
import type { ImRoute } from '../navigator'
import { ImAddFriend } from './AddFriendDialog'
import { ImContacts } from './ContactsPage'
import { FriendGroups } from './FriendGroups'
import { FriendSettings } from './FriendSettings'
import { ImNewFriends } from './NewFriendsPage'
import { ImUserCard } from './UserCard'

/** 好友线路由（B3）。认领的路由返回页面，其他返回 undefined。 */
export function renderContactsRoute(route: ImRoute): ReactNode | undefined {
  switch (route.name) {
    case 'contacts':
      return <ImContacts />
    case 'contactProfile':
      // 按 userId 换 key：主区切到另一个好友时附言、结果等状态不串。
      return <ImUserCard key={route.userId} userId={route.userId} />
    case 'userCard':
      return <ImUserCard key={route.userId} userId={route.userId} cardMessageId={route.cardMessageId} />
    case 'newFriends':
      return <ImNewFriends />
    case 'friendSettings':
      return <FriendSettings key={route.userId} userId={route.userId} />
    case 'friendGroups':
      return <FriendGroups />
    case 'addFriend':
      return <ImAddFriend />
    default:
      return undefined
  }
}
