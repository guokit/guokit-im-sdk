import { useSyncExternalStore } from 'react'
import type { ImConnectionState, ImConversation, ImFriend } from '@guokit-dev/im'
import { connectionStore, conversationsStore, friendsStore, totalUnreadStore } from '../core/imStore'
import type { ExternalStore } from '../core/externalStore'
import { useIm } from './context'

function useStore<T>(s: ExternalStore<T>): T {
  return useSyncExternalStore(s.subscribe, s.getSnapshot, s.getSnapshot)
}

/** 会话列表快照，置顶在前；未登录时是空数组。 */
export function useConversations(): readonly ImConversation[] {
  return useStore(conversationsStore(useIm()))
}

/** 总未读（免打扰不计）。 */
export function useTotalUnread(): number {
  return useStore(totalUnreadStore(useIm()))
}

/** 实时连接状态。 */
export function useConnection(): ImConnectionState {
  return useStore(connectionStore(useIm()))
}

/** 好友快照（按 userId 升序）；第一次订阅时触发对账，冷启动先是空的。 */
export function useFriends(): readonly ImFriend[] {
  return useStore(friendsStore(useIm()))
}
