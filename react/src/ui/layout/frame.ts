import { createContext, useContext } from 'react'

/**
 * 页面所在的框：宽屏 main / list / drawer / dialog，窄屏 page（整页，带返回）。
 * 页面组件据此决定头部画返回、关闭还是什么都不画。
 */
export interface Frame {
  kind: 'main' | 'list' | 'drawer' | 'dialog' | 'page' | 'standalone'
  /** 头部要不要画返回（窄屏非底页、抽屉内堆栈非底层）。 */
  canBack: boolean
  back(): void
  /** 关掉这一层（抽屉整体、对话框）。 */
  close(): void
}

const noop = () => {}
export const FrameContext = createContext<Frame>({ kind: 'standalone', canBack: false, back: noop, close: noop })

export function useFrame(): Frame {
  return useContext(FrameContext)
}
