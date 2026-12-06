import { createContext, useCallback, useContext, useEffect, useMemo, useRef, type CSSProperties, type ReactNode } from 'react'
import { csUserId, type GuokitIm, type ImMessage } from '@guokit-dev/im'
import { anchorTarget } from '../core/chatController'
import { mergeStrings, type ImUiStrings } from '../core/strings'
import { NavContext, useNavState, type ChatRouteTarget, type ImRoute } from './navigator'
import { themeVars, type ImUiTheme } from './theme'
import type { ImChatTarget, ImMe, ImMenuItem, ImMessageRenderer, ImMoreItem, ImUiCallbacks } from './types'
import { LayerHost, isSideDrawer } from './layout/Layers'
import { FeedbackProvider } from './widgets/feedback'

export interface GuokitImUiProps {
  /** SDK 实例，由宿主 new、login、销毁；组件只订阅。 */
  im: GuokitIm
  me?: ImMe
  theme?: ImUiTheme
  /** 部分覆盖默认中文文案，浅合并。 */
  strings?: Partial<ImUiStrings>
  callbacks?: ImUiCallbacks
  /** 按消息 type 覆盖气泡，返回 null 走默认。 */
  messageRenderers?: Record<string, ImMessageRenderer>
  /** 「+」菜单的宿主扩展项；没有时「+」按钮隐藏。 */
  moreItems?: ImMoreItem[]
  /** 追加到消息「更多」与右键菜单末尾。 */
  menuItems?: (message: ImMessage) => ImMenuItem[]
  className?: string
  style?: CSSProperties
  children?: ReactNode
}

export interface ImUiContextValue {
  im: GuokitIm
  me: ImMe
  strings: ImUiStrings
  callbacks: ImUiCallbacks
  messageRenderers: Record<string, ImMessageRenderer>
  moreItems: ImMoreItem[]
  menuItems?: (message: ImMessage) => ImMenuItem[]
}

const UiContext = createContext<ImUiContextValue | null>(null)
const EMPTY = {}
const NO_ITEMS: ImMoreItem[] = []

/** 把打开聊天的路由目标换成交给宿主的 `ImChatTarget`。 */
export function chatTargetOf(t: ChatRouteTarget): ImChatTarget {
  const c = t.conversation
  if (t.anchor) {
    const a = anchorTarget(t.anchor, c)
    return { peerId: a?.peerId ?? null, groupId: a?.groupId ?? null, conversationId: t.anchor.conversationId, to: a?.peerId ?? '' }
  }
  if (t.service !== undefined) {
    const peerId = csUserId(t.service)
    return { peerId, groupId: null, conversationId: null, to: peerId }
  }
  const peerId = c ? (c.group ? null : c.peer?.userId ?? null) : t.peer ?? null
  const groupId = c ? c.group?.groupId ?? null : t.group ?? null
  return { peerId, groupId, conversationId: c?.id ?? null, to: peerId ?? '' }
}

/**
 * IM 组件的根，对应 Flutter 的 `GuokitImUi`。下面放 `ImWorkspace`（整页）或单页组件。
 * 单页组件模式下，抽屉、对话框类页面由这里自带的浮层宿主渲染；主区、列表栏类走回调。
 */
export function GuokitImUi(props: GuokitImUiProps) {
  const { im, me, theme, strings, callbacks, messageRenderers, moreItems, menuItems, className, style, children } = props
  const merged = useMemo(() => mergeStrings(strings), [strings])
  const cb = callbacks ?? (EMPTY as ImUiCallbacks)
  const value = useMemo<ImUiContextValue>(() => ({
    im, me: me ?? EMPTY, strings: merged, callbacks: cb,
    messageRenderers: messageRenderers ?? EMPTY, moreItems: moreItems ?? NO_ITEMS, menuItems,
  }), [im, me, merged, cb, messageRenderers, moreItems, menuItems])

  // 回调对象宿主常常每次渲染新建，用 ref 取最新的，订阅只跟着 im 走。
  const cbRef = useRef(cb)
  cbRef.current = cb
  useEffect(() => im.on('kickedOut', () => cbRef.current.onKickedOut?.()), [im])

  const onMainOrList = useCallback((r: ImRoute) => {
    if (r.name === 'chat') cbRef.current.onOpenConversation?.(chatTargetOf(r.target), r.target)
  }, [])
  const nav = useNavState(false, onMainOrList)

  return (
    <UiContext.Provider value={value}>
      <NavContext.Provider value={nav}>
        {/* 会话内搜索侧栏打开时根节点加 gkim-root--side，默认右侧让出侧栏宽度，宿主的聊天不被挡（宿主可用 CSS 覆盖）。 */}
        <div className={`gkim-root${isSideDrawer(nav.state.drawer) ? ' gkim-root--side' : ''}${className ? ' ' + className : ''}`} style={{ ...themeVars(theme), ...style }}>
          <FeedbackProvider labels={{ ok: merged.confirm, cancel: merged.cancel }}>
            {children}
            <LayerHost />
          </FeedbackProvider>
        </div>
      </NavContext.Provider>
    </UiContext.Provider>
  )
}

/** 组件内部用：取 Provider 数据。 */
export function useImUi(): ImUiContextValue {
  const v = useContext(UiContext)
  if (!v) throw new Error('没有找到 GuokitImUi：IM 组件要放在 GuokitImUi 下面。')
  return v
}

/** 当前的 SDK 实例。 */
export function useIm(): GuokitIm {
  return useImUi().im
}
