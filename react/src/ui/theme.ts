import type { CSSProperties } from 'react'

/** 头像形状：circle 圆形，rounded 圆角方形。 */
export type ImAvatarShape = 'circle' | 'rounded'

/**
 * 皮肤。每项对应 `.gkim-root` 上的一个 CSS 变量，没设的用样式表里的默认值；
 * 宿主也可以在 `@layer gkim` 之后直接写 CSS 覆盖这些变量。对照 Flutter `ImUiTheme`。
 */
export interface ImUiTheme {
  /** 强调色，默认 #2563EB。本人气泡、按钮、选中态都跟它。 */
  accent?: string
  /** 本人气泡底色，默认跟 accent。 */
  selfBubble?: string
  selfBubbleText?: string
  peerBubble?: string
  peerBubbleText?: string
  /** 气泡圆角，默认 12；靠头像的那个角固定为 4。数字按 px。 */
  bubbleRadius?: number | string
  /** 单聊头像形状，默认 circle。 */
  avatarShape?: ImAvatarShape
  /** 群头像形状，默认 rounded。 */
  groupAvatarShape?: ImAvatarShape
  /** 聊天页头像边长，默认 40；会话列表是它的 1.2 倍。 */
  avatarSize?: number
  /** 聊天页背景，默认 #F5F6F8。 */
  chatBackground?: string
  /** 时间分隔字号，默认 12。 */
  timeDividerSize?: number
}

const px = (v: number | string) => (typeof v === 'number' ? `${v}px` : v)
const radius = (s: ImAvatarShape) => (s === 'circle' ? '50%' : '25%')

/** 把 theme 写成 `.gkim-root` 的行内 CSS 变量。 */
export function themeVars(t: ImUiTheme | undefined): CSSProperties {
  const v: Record<string, string> = {}
  if (!t) return v
  if (t.accent) v['--gkim-accent'] = t.accent
  if (t.selfBubble) v['--gkim-bubble-self-bg'] = t.selfBubble
  if (t.selfBubbleText) v['--gkim-bubble-self-fg'] = t.selfBubbleText
  if (t.peerBubble) v['--gkim-bubble-peer-bg'] = t.peerBubble
  if (t.peerBubbleText) v['--gkim-bubble-peer-fg'] = t.peerBubbleText
  if (t.bubbleRadius != null) v['--gkim-bubble-radius'] = px(t.bubbleRadius)
  if (t.avatarShape) v['--gkim-avatar-radius'] = radius(t.avatarShape)
  if (t.groupAvatarShape) v['--gkim-group-avatar-radius'] = radius(t.groupAvatarShape)
  if (t.avatarSize != null) v['--gkim-avatar-size'] = px(t.avatarSize)
  if (t.chatBackground) v['--gkim-chat-bg'] = t.chatBackground
  if (t.timeDividerSize != null) v['--gkim-time-divider-size'] = px(t.timeDividerSize)
  return v as CSSProperties
}
