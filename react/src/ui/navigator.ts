import { createContext, useCallback, useContext, useMemo, useReducer } from 'react'
import type { ImConversation, ImMessage, ImTarget } from '@guokit-dev/im'

/** 打开聊天的目标：三选一（C 期再加 service / anchor）。 */
export interface ChatRouteTarget {
  conversation?: ImConversation
  peer?: string
  group?: string
}

/** 内置视图栈的路由。各期往这里加成员；宽屏放在哪由 `routePlacement` 决定（spec §4）。 */
export type ImRoute =
  | { name: 'conversations' }
  | { name: 'chat'; target: ChatRouteTarget }
  | { name: 'report'; target: ImTarget; title: string; messageIds?: number[] }
  | { name: 'imageViewer'; conversationId: number; clientMsgId: string }
  | { name: 'videoPlayer'; message: ImMessage }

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
}

export interface NavState {
  list: ImRoute
  main: ImRoute | null
  drawer: ImRoute[]
  dialog: ImRoute[]
  overlay: ImRoute[]
}

export const initialNav: NavState = { list: { name: 'conversations' }, main: null, drawer: [], dialog: [], overlay: [] }

type Action = { type: 'open'; route: ImRoute } | { type: 'back' } | { type: 'close' }

export function navReducer(s: NavState, a: Action): NavState {
  switch (a.type) {
    case 'open': {
      const p = routePlacement[a.route.name]
      if (p === 'list') return { ...s, list: a.route, drawer: [], dialog: [] }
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
}

export const NavContext = createContext<NavContextValue | null>(null)

/** 建一个视图栈。`onMainOrList` 给单页组件模式用：主区、列表栏类路由不入栈，交给它处理。 */
export function useNavState(workspace: boolean, onMainOrList?: (r: ImRoute) => void): NavContextValue {
  const [state, dispatch] = useReducer(navReducer, initialNav)
  const open = useCallback((route: ImRoute) => {
    const p = routePlacement[route.name]
    if (!workspace && (p === 'main' || p === 'list')) {
      onMainOrList?.(route)
      return
    }
    dispatch({ type: 'open', route })
  }, [workspace, onMainOrList])
  const back = useCallback(() => dispatch({ type: 'back' }), [])
  const close = useCallback(() => dispatch({ type: 'close' }), [])
  return useMemo(() => ({ state, open, back, close, workspace }), [state, open, back, close, workspace])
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
