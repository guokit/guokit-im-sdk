import { useLayoutEffect, useState, type RefObject } from 'react'

/** 宽屏断点：看容器宽度，不看视口，宿主把整页嵌在局部也能切对。 */
export const WIDE_MIN = 768

export function useWide(ref: RefObject<HTMLElement | null>): boolean {
  const [wide, setWide] = useState(true)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el || typeof ResizeObserver === 'undefined') return
    const ro = new ResizeObserver((entries) => {
      const w = entries[0]?.contentRect.width ?? el.clientWidth
      setWide(w >= WIDE_MIN)
    })
    ro.observe(el)
    return () => ro.disconnect()
  }, [ref])
  return wide
}
