import type { ReactNode } from 'react'
import type { ImCard, ImMessage } from '@guokit-dev/im'
import type { ChatTargetInfo } from '../core/chatController'

/**
 * 当前聊天的对象，给「+」菜单的宿主扩展项用：单聊 `im.sendCustom(target.to, …)`，群聊 `im.sendCustom({ groupId: target.groupId }, …)`。
 * 字段同 Flutter `ImChatTarget`：peerId 单聊对方（群聊 null）、groupId 群号（单聊 null）、conversationId 会话 id（还没有会话时 null）、to 群聊为空串。
 */
export type ImChatTarget = ChatTargetInfo

/** 「+」菜单里宿主追加的一项。 */
export interface ImMoreItem {
  icon?: ReactNode
  label: string
  onClick: (target: ImChatTarget) => void
}

/** 消息「更多」与右键菜单里宿主追加的一项。 */
export interface ImMenuItem {
  icon?: ReactNode
  label: string
  onClick: (message: ImMessage) => void
}

/** 交给宿主处理的事件。传了就走宿主；没传时打开组件内置页（语义同 Flutter `ImUiCallbacks`）。 */
export interface ImUiCallbacks {
  /** 点头像，参数是 userId；点自己不回调。不传时打开内置资料卡（B 期）。 */
  onAvatarTap?: (userId: string) => void
  /** 点业务卡片。不传时打开卡片链接：优先 webLink，其次 appLink，新标签页打开。 */
  onCardTap?: (card: ImCard, message: ImMessage) => void
  /** 点位置消息。不传时位置气泡不可点。 */
  onLocationTap?: (message: ImMessage) => void
  /** 点群聊右上角的群资料按钮。不传时打开内置群资料（B 期）。 */
  onGroupInfoTap?: (groupId: string) => void
  /** 当前账号在别处登录或被服务端踢下线。宿主一般回登录页。 */
  onKickedOut?: () => void
  /**
   * 单页组件里点会话或「发消息」。`ImWorkspace` 内由组件自己打开，不回调。
   * 第二个参数是原始打开目标：搜索结果带 `anchor`、客服带 `service` 时，宿主据此放 `<ImChat anchor={…} />` / `<ImChat service={…} />`。
   */
  onOpenConversation?: (target: ImChatTarget, opened: import('./navigator').ChatRouteTarget) => void
  /** 内置视图栈变化（`ImWorkspace` 内），参数是最上层路由；宿主要接浏览器后退键时用。 */
  onNavigate?: (route: import('./navigator').ImRoute | null) => void
}

/** 按消息 type 覆盖气泡内容；返回 null 时走默认渲染。 */
export type ImMessageRenderer = (message: ImMessage) => ReactNode | null

/** 本人昵称与头像：SDK 不提供本人资料，聊天页本人头像用（群聊里优先用群成员资料）。 */
export interface ImMe {
  nickname?: string
  avatarUrl?: string
}
