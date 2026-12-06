import { useLayoutEffect, useState, type RefObject } from 'react'

/** 宽屏断点：看容器宽度，不看视口，宿主把整页嵌在局部也能切对。 */
export const WIDE_MIN = 768

export function useWide(ref: RefObject<HTMLElement | null>): boolean {
  const [wide, setWide] = useState(true)
  useLayoutEffect(() => observeWide(ref.current, setWide), [ref])
  return wide
}

/** 同 useWide，元素经 state 传入（元素会换时用，如输入区禁用与否是两个元素）。 */
export function useWideEl(el: HTMLElement | null): boolean {
  const [wide, setWide] = useState(true)
  useLayoutEffect(() => observeWide(el, setWide), [el])
  return wide
}

function observeWide(el: HTMLElement | null, set: (wide: boolean) => void) {
  if (!el || typeof ResizeObserver === 'undefined') return
  // 量外框宽度：宽窄两种布局内边距不同（如输入区），量内容宽度会在断点附近来回切
  const ro = new ResizeObserver((entries) => {
    const e = entries[0]
    const w = e?.borderBoxSize?.[0]?.inlineSize ?? e?.contentRect.width ?? el.clientWidth
    set(w >= WIDE_MIN)
  })
  ro.observe(el, { box: 'border-box' })
  return () => ro.disconnect()
}
