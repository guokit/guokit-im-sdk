import { createContext, useCallback, useContext, useMemo, useReducer } from 'react'
import type { ImConversation, ImMessage, ImTarget } from '@guokit-dev/im'

/**
 * 打开聊天的目标：`conversation` / `peer` / `group` / `service` / `anchor` 五选一；
 * `anchor` 可以同时带 `conversation` 省一次查找（同 Flutter `ImChatPage.anchor(message, conversation:)`）。
 */
export interface ChatRouteTarget {
  conversation?: ImConversation
  peer?: string
  group?: string
  /** 客服会话：serviceId，空串是平台客服（同 Flutter `ImChatPage.service`）。 */
  service?: string
  /** 定位到这条消息（锚点模式，FC §3.5）。 */
  anchor?: ImMessage
}

/** 内置视图栈的路由。各期往这里加成员；宽屏放在哪由 `routePlacement` 决定（spec §4）。 */
export type ImRoute =
  | { name: 'conversations' }
  | { name: 'chat'; target: ChatRouteTarget }
  | { name: 'report'; target: ImTarget; title: string; messageIds?: number[] }
  | { name: 'imageViewer'; images: ImMessage[]; index: number }
  | { name: 'videoPlayer'; message: ImMessage }
  // B 期
  | { name: 'contacts' }
  | { name: 'contactProfile'; userId: string }
  | { name: 'newFriends' }
  | { name: 'groupChats' }
  | { name: 'privacy' }
  | { name: 'blocklist' }
  /** `cardMessageId`：从聊天里的个人名片点开时那条名片消息的 id，陌生人加好友时带上（记推荐人）。 */
  | { name: 'userCard'; userId: string; cardMessageId?: number }
  | { name: 'friendSettings'; userId: string }
  | { name: 'friendGroups' }
  | { name: 'groupInfo'; groupId: string }
  | { name: 'groupMembers'; groupId: string }
  | { name: 'groupNotice'; groupId: string }
  | { name: 'addFriend' }
  /**
   * 不传 groupId 是发起群聊，传了是邀请进群。
   * `onPick` 只供组件内部用（发个人名片时单选好友，列表顶部带「我自己」，点一行即回调并关闭）。
   */
  | { name: 'selectFriends'; groupId?: string; onPick?: (userId: string) => void }
  // C 期
  /** 全局搜索：替换列表栏（宽屏）/ 整页（窄屏）。 */
  | { name: 'search' }
  /** 会话内搜索：抽屉。`keyword` 是从全局搜索带过来的关键词，带了就立即搜。 */
  | { name: 'convSearch'; conversationId: number; title: string; keyword?: string }
  /** 选择会话：把 `userId`（好友）的个人名片推荐过去（资料卡「推荐给朋友」）。对话框，窄屏整页。 */
  | { name: 'pickConversation'; userId: string }

export type ImRouteName = ImRoute['name']

/**
 * main 主区、list 列表栏、drawer 右侧抽屉（内部堆栈）、dialog 居中对话框、overlay 全屏遮罩（预览）。
 * 窄屏下 main / drawer / dialog 都变成整页 push，overlay 仍是遮罩。
 */
export type ImPlacement = 'main' | 'list' | 'drawer' | 'dialog' | 'overlay'

export const routePlacement: Record<ImRouteName, ImPlacement> = {
  conversations: 'list',
  chat: 'main',
  report: 'dialog',
  imageViewer: 'overlay',
  videoPlayer: 'overlay',
  contacts: 'list',
  contactProfile: 'main',
  newFriends: 'main',
  groupChats: 'main',
  privacy: 'main',
  blocklist: 'main',
  userCard: 'drawer',
  friendSettings: 'drawer',
  friendGroups: 'drawer',
  groupInfo: 'drawer',
  groupMembers: 'drawer',
  groupNotice: 'drawer',
  addFriend: 'dialog',
  selectFriends: 'dialog',
  search: 'list',
  convSearch: 'drawer',
  pickConversation: 'dialog',
}

export interface NavState {
  list: ImRoute
  main: ImRoute | null
  drawer: ImRoute[]
  dialog: ImRoute[]
  overlay: ImRoute[]
}

export const initialNav: NavState = { list: { name: 'conversations' }, main: null, drawer: [], dialog: [], overlay: [] }

type Action = { type: 'open'; route: ImRoute; as?: ImPlacement } | { type: 'back' } | { type: 'close' } | { type: 'promoteChat' }

export function navReducer(s: NavState, a: Action): NavState {
  switch (a.type) {
    case 'open': {
      const p = a.as ?? routePlacement[a.route.name]
      if (p === 'list') {
        // 换列表栏（切到另一个标签）时主区一起清掉；隐私、黑名单是整页（列表栏隐藏），切任何标签都要离开。
        // 全局搜索是消息标签里临时换掉列表栏，在会话列表与搜索之间进出保留主区；从搜索切到别的标签照常清掉。
        const pair = [a.route.name, s.list.name]
        const search = pair.includes('search') && pair.includes('conversations')
        const leave = (a.route.name !== s.list.name && !search) || s.main?.name === 'privacy' || s.main?.name === 'blocklist'
        return { ...s, list: a.route, main: leave ? null : s.main, drawer: [], dialog: [] }
      }
      // 主区换内容时，挂在旧内容上的抽屉与对话框一起关掉。
      if (p === 'main') return { ...s, main: a.route, drawer: [], dialog: [] }
      if (p === 'drawer') return { ...s, drawer: [...s.drawer, a.route] }
      if (p === 'dialog') return { ...s, dialog: [...s.dialog, a.route] }
      return { ...s, overlay: [...s.overlay, a.route] }
    }
    case 'back':
      if (s.overlay.length) return { ...s, overlay: s.overlay.slice(0, -1) }
      if (s.dialog.length) return { ...s, dialog: s.dialog.slice(0, -1) }
      if (s.drawer.length) return { ...s, drawer: s.drawer.slice(0, -1) }
      if (s.main) return { ...s, main: null }
      return s
    case 'close':
      return { ...s, drawer: [], dialog: [], overlay: [] }
    case 'promoteChat': {
      // 窄屏压进抽屉栈的聊天（会话内搜索点结果）在变宽后提到主区：最后一个（正在看的）当主区，抽屉里的聊天一次清掉
      // （宽屏同一路径下前面的聊天早被主区替换了），其余（会话内搜索、资料卡等）留着。
      const i = s.drawer.map((r) => r.name).lastIndexOf('chat')
      if (i < 0) return s
      return { ...s, main: s.drawer[i], drawer: s.drawer.filter((r) => r.name !== 'chat') }
    }
  }
}

/** 最上层的路由（窄屏当前页、宽屏最上层浮层或主区）。 */
export function topRoute(s: NavState): ImRoute | null {
  return s.overlay.at(-1) ?? s.dialog.at(-1) ?? s.drawer.at(-1) ?? s.main ?? null
}

export interface ImNavigator {
  /** 打开一个路由，按放置规则落到主区、列表栏、抽屉或对话框。 */
  open(route: ImRoute): void
  /** 退一层：遮罩 → 对话框 → 抽屉 → 主区。 */
  back(): void
  /** 关掉所有抽屉、对话框与遮罩。 */
  close(): void
}

export interface NavContextValue extends ImNavigator {
  state: NavState
  /** true 时 main / list 路由由视图栈自己渲染（ImWorkspace）；false 时交给 `onMainOrList`（单页组件）。 */
  workspace: boolean
  /** 内部用：把路由压到抽屉栈顶，不按放置规则（窄屏会话内搜索点结果，聊天压在搜索页上，返回回到结果）。 */
  push(route: ImRoute): void
  /** 内部用：把抽屉栈里的聊天提到主区（窄屏变宽屏时）。 */
  promoteChat(): void
}

export const NavContext = createContext<NavContextValue | null>(null)

/** 建一个视图栈。`onMainOrList` 给单页组件模式用：主区、列表栏类路由不入栈，交给它处理。 */
export function useNavState(workspace: boolean, onMainOrList?: (r: ImRoute) => void): NavContextValue {
  const [state, dispatch] = useReducer(navReducer, initialNav)
  const open = useCallback((route: ImRoute) => {
    const p = routePlacement[route.name]
    if (!workspace && (p === 'main' || p === 'list')) {
      // 单页组件模式：聊天交给宿主；资料卡换成抽屉；其他主区页（新的朋友、隐私…）也放进抽屉，列表栏类交给宿主。
      if (route.name === 'contactProfile') dispatch({ type: 'open', route: { name: 'userCard', userId: route.userId } })
      else if (p === 'main' && route.name !== 'chat') dispatch({ type: 'open', route, as: 'drawer' })
      else onMainOrList?.(route)
      return
    }
    dispatch({ type: 'open', route })
  }, [workspace, onMainOrList])
  const back = useCallback(() => dispatch({ type: 'back' }), [])
  const close = useCallback(() => dispatch({ type: 'close' }), [])
  const push = useCallback((route: ImRoute) => dispatch({ type: 'open', route, as: 'drawer' }), [])
  const promoteChat = useCallback(() => dispatch({ type: 'promoteChat' }), [])
  return useMemo(() => ({ state, open, back, close, workspace, push, promoteChat }), [state, open, back, close, workspace, push, promoteChat])
}

/** 组件内部用：带状态的视图栈。 */
export function useNavContext(): NavContextValue {
  const nav = useContext(NavContext)
  if (!nav) throw new Error('没有找到 GuokitImUi：IM 组件要放在 GuokitImUi 下面。')
  return nav
}

/** 当前视图栈：`open(route)`、`back()`、`close()`。要放在 `GuokitImUi` 下面。 */
export function useImNavigator(): ImNavigator {
  return useNavContext()
}
