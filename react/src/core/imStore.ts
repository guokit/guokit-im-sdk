import type { GuokitIm, ImConnectionState, ImConversation, ImEvents, ImFriend } from '@guokit-dev/im'
import { ListenerSet, type ExternalStore } from './externalStore'

/**
 * SDK 级快照：会话列表、总未读、连接状态。按 im 实例缓存同一个 store，多个组件共享一份 SDK 订阅。
 *
 * 为什么不直接拿 SDK 的读取方法当 getSnapshot：`conversations()` 每次返回新数组、还会触发后台对账，
 * 放进 getSnapshot 会无限重渲染并反复发请求；未登录时它还会同步抛「未登录」。
 */

const EMPTY: readonly ImConversation[] = Object.freeze([])

interface Stores {
  conversations?: ExternalStore<readonly ImConversation[]>
  totalUnread?: ExternalStore<number>
  connection?: ExternalStore<ImConnectionState>
  friends?: ExternalStore<readonly ImFriend[]>
}

const cache = new WeakMap<GuokitIm, Stores>()

function storesOf(im: GuokitIm): Stores {
  let s = cache.get(im)
  if (!s) cache.set(im, (s = {}))
  return s
}

/** 会话列表快照，置顶在前；未登录时是空数组（同一个冻结的空数组）。 */
export function conversationsStore(im: GuokitIm): ExternalStore<readonly ImConversation[]> {
  const s = storesOf(im)
  return (s.conversations ??= createConversationsStore(im))
}

/** 总未读（免打扰不计）；登出时 SDK 会推一次 0。 */
export function totalUnreadStore(im: GuokitIm): ExternalStore<number> {
  const s = storesOf(im)
  return (s.totalUnread ??= valueStore(im, 'totalUnread', () => im.totalUnread))
}

/** 实时连接状态。 */
export function connectionStore(im: GuokitIm): ExternalStore<ImConnectionState> {
  const s = storesOf(im)
  return (s.connection ??= valueStore(im, 'connection', () => im.connectionState))
}

function createConversationsStore(im: GuokitIm): ExternalStore<readonly ImConversation[]> {
  // snap 属于哪个账号：换号后、新账号的第一次 conversations 事件到达前，不能把旧账号的列表露出去。
  let snap: readonly ImConversation[] = EMPTY
  let owner: string | null = null
  let last: readonly ImConversation[] = EMPTY
  let offs: (() => void)[] = []

  const getSnapshot = (): readonly ImConversation[] => {
    const me = im.currentUserId
    if (me === null) {
      // 已登出：丢掉旧列表，同一账号再登录时也等新的一次事件
      snap = EMPTY
      owner = null
      return EMPTY
    }
    return me === owner ? snap : EMPTY
  }

  // 有效快照变了才通知（登出没有 conversations 事件，靠 connection / totalUnread 事件顺带复核）
  const check = () => {
    const v = getSnapshot()
    if (v === last) return
    last = v
    listeners.notify()
  }

  const listeners = new ListenerSet(
    () => {
      offs = [
        im.on('conversations', (list) => {
          // 事件只投递给当前账号（SDK 在投递时核过会话），收到即视为已登录
          const me = im.currentUserId
          if (me === null) return
          snap = list
          owner = me
          check()
        }),
        im.on('connection', check),
        im.on('totalUnread', check),
      ]
      // 取初值：只在已登录时调，且每次「从无到有订阅者」只调一次（它会顺带触发后台对账）
      const me = im.currentUserId
      if (me !== null) {
        try {
          snap = im.conversations()
          owner = me
        } catch {
          // 竞态下刚好登出：等事件
        }
      }
      last = getSnapshot()
    },
    () => {
      offs.forEach((f) => f())
      offs = []
    },
  )

  return { subscribe: (fn) => listeners.add(fn), getSnapshot }
}

/**
 * 原始值快照：SDK 自带不抛错、无副作用的 getter（`totalUnread` / `connectionState`），值是原始类型，
 * 天然引用稳定，直接当 getSnapshot；事件只用来通知。
 */
function valueStore<K extends 'totalUnread' | 'connection'>(
  im: GuokitIm,
  event: K,
  read: () => ImEvents[K],
): ExternalStore<ImEvents[K]> {
  let off: (() => void) | null = null
  let last: ImEvents[K] | undefined
  const listeners = new ListenerSet(
    () => {
      last = read()
      off = im.on(event, () => {
        const v = read()
        if (v === last) return
        last = v
        listeners.notify()
      })
    },
    () => {
      off?.()
      off = null
    },
  )
  return { subscribe: (fn) => listeners.add(fn), getSnapshot: read }
}

const NO_FRIENDS: readonly ImFriend[] = Object.freeze([])

/**
 * 好友快照（按 userId 升序）；未登录时是空数组。`friends()` 每次返回新数组、还会触发全量对账（最多 6 个请求），
 * 所以只在「从无到有订阅者」时调一次取初值并触发对账，之后靠 `friendsChanged` 事件更新。冷启动先是空的。
 */
export function friendsStore(im: GuokitIm): ExternalStore<readonly ImFriend[]> {
  const s = storesOf(im)
  return (s.friends ??= createFriendsStore(im))
}

function createFriendsStore(im: GuokitIm): ExternalStore<readonly ImFriend[]> {
  let snap: readonly ImFriend[] = NO_FRIENDS
  let owner: string | null = null
  let offs: (() => void)[] = []
  const getSnapshot = (): readonly ImFriend[] => {
    const me = im.currentUserId
    if (me === null) { snap = NO_FRIENDS; owner = null; return NO_FRIENDS }
    return me === owner ? snap : NO_FRIENDS
  }
  const listeners = new ListenerSet(
    () => {
      offs = [
        im.on('friendsChanged', (list) => {
          const me = im.currentUserId
          if (me === null) return
          snap = list
          owner = me
          listeners.notify()
        }),
        im.on('connection', () => listeners.notify()),
      ]
      const me = im.currentUserId
      if (me !== null) {
        try { snap = im.friends(); owner = me } catch { /* 刚好登出：等事件 */ }
      }
    },
    () => { offs.forEach((f) => f()); offs = [] },
  )
  return { subscribe: (fn) => listeners.add(fn), getSnapshot }
}
