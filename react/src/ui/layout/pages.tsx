import { createContext, useContext, useLayoutEffect, useRef, type KeyboardEvent, type RefObject } from 'react'
import { createPortal } from 'react-dom'
import type { ImRoute, NavState } from '../navigator'
import { renderRoute } from '../routes'
import { FrameContext, type Frame } from './frame'

/**
 * 整页模式的页面宿主：每个在栈里的路由（按对象认）有一个自己的 div，页面经 portal 渲染进去，
 * 宽窄屏只把这个 div 搬到对应的槽位。portal 的容器不变 React 就不重挂，跨 768px 断点、
 * 窄屏压进抽屉的聊天变宽后提到主区，页面里的输入、草稿与已加载的数据都还在。
 */
export class PageStore {
  private divs = new Map<ImRoute, HTMLDivElement>()
  private ids = new WeakMap<ImRoute, number>()
  private seq = 0
  /** 每个 div 里各滚动容器最后的位置：搬家会把元素摘下文档，滚动位置跟着丢，挂回去时补上。 */
  private scrolls = new WeakMap<HTMLDivElement, Map<Element, [number, number]>>()
  /** 刚搬过家、还没补回滚动位置的 div：落进隐藏槽位（窄屏下层页）时设 scrollTop 不生效，等它显示出来再补。 */
  private pending = new Set<HTMLDivElement>()
  /** 补完滚动后多久撤掉 gkim-pagehost--moved（临时关滚动锚定，等行高落定）。 */
  private settle = new WeakMap<HTMLDivElement, ReturnType<typeof setTimeout>>()

  key(r: ImRoute): number {
    let id = this.ids.get(r)
    if (id === undefined) this.ids.set(r, (id = ++this.seq))
    return id
  }

  div(r: ImRoute): HTMLDivElement {
    let d = this.divs.get(r)
    if (!d) {
      d = document.createElement('div')
      d.className = 'gkim-pagehost'
      const saved = new Map<Element, [number, number]>()
      d.addEventListener('scroll', (e) => {
        const t = e.target as Element
        // 隐藏（display: none）时浏览器把滚动清零也会发 scroll，不能拿它覆盖
        if (t.getClientRects().length) saved.set(t, [t.scrollTop, t.scrollLeft])
      }, true)
      this.scrolls.set(d, saved)
      this.divs.set(r, d)
    }
    return d
  }

  /** 放进槽位最前面（窄屏底页后面还有标签条，宽屏主区后面还有抽屉层）。 */
  attach(r: ImRoute, slot: HTMLElement) {
    const d = this.div(r)
    if (d.parentNode === slot) return
    slot.insertBefore(d, slot.firstChild)
    clearTimeout(this.settle.get(d))
    d.classList.add('gkim-pagehost--moved')
    this.pending.add(d)
  }

  /** 每次提交后调：搬过家且槽位已经显示的 div 补回滚动位置。 */
  flush() {
    for (const d of this.pending) {
      if (!d.isConnected) { this.pending.delete(d); continue }
      // div 本身 display: contents 没有盒子，看槽位
      if (!d.parentElement?.getClientRects().length) continue
      this.pending.delete(d)
      const saved = this.scrolls.get(d)!
      for (const [el, [top, left]] of saved) {
        if (!d.contains(el)) { saved.delete(el); continue }
        el.scrollTop = top
        el.scrollLeft = left
      }
      this.settle.set(d, setTimeout(() => d.classList.remove('gkim-pagehost--moved'), 1000))
    }
  }

  detach(r: ImRoute, slot: HTMLElement) {
    const d = this.divs.get(r)
    if (d?.parentNode === slot) slot.removeChild(d)
  }

  /** 出栈的路由丢掉它的 div（React 已经卸掉了里面的页面）。 */
  prune(live: ImRoute[]) {
    const keep = new Set(live)
    for (const [r, d] of this.divs) {
      if (keep.has(r)) continue
      d.remove()
      clearTimeout(this.settle.get(d))
      this.divs.delete(r)
      this.pending.delete(d)
    }
  }
}

export const PagesContext = createContext<PageStore | null>(null)

/** 把路由的页面挂进 ref 指的元素；不在整页模式（没有 PageStore）时什么都不做。 */
export function useAttach(route: ImRoute | null, ref: RefObject<HTMLElement | null>) {
  const store = useContext(PagesContext)
  useLayoutEffect(() => {
    const el = ref.current
    if (!store || !route || !el) return
    store.attach(route, el)
    return () => store.detach(route, el)
  }, [store, route, ref])
}

/** 只是挂载点的槽位：渲染一个元素，把路由的页面挂进去。 */
export function Slot({ route, className, hidden }: { route: ImRoute; className?: string; hidden?: boolean }) {
  const ref = useRef<HTMLDivElement>(null)
  useAttach(route, ref)
  return <div ref={ref} className={className} hidden={hidden} />
}

export interface Placed {
  route: ImRoute
  frame: Frame
  /** 宽屏抽屉、对话框与预览层里按 Esc 返回。 */
  esc?: () => void
}

/**
 * 同一个路由对象在栈里出现两次（宿主拿常量 open 两次）时换成稳定的副本，
 * 免得两处槽位抢同一个 div。
 */
export function useDistinctRoutes(st: NavState): NavState {
  const copies = useRef(new WeakMap<ImRoute, ImRoute[]>())
  const seen = new Map<ImRoute, number>()
  let changed = false
  const fix = (r: ImRoute): ImRoute => {
    const n = seen.get(r) ?? 0
    seen.set(r, n + 1)
    if (n === 0) return r
    changed = true
    const list = copies.current.get(r) ?? []
    copies.current.set(r, list)
    return (list[n - 1] ??= { ...r })
  }
  const next = { list: fix(st.list), main: st.main && fix(st.main), drawer: st.drawer.map(fix), dialog: st.dialog.map(fix), overlay: st.overlay.map(fix) }
  return changed ? next : st
}

function escToBack(back: () => void) {
  return (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.stopPropagation(); back() }
  }
}

/**
 * 页面都渲染在这里（React 树里的位置不随宽窄屏变），DOM 落在各自的 div 里。
 * React 事件沿 React 树冒泡，到不了槽位外面的抽屉与对话框，所以 Esc 返回挂在这一层。
 */
export function PageHost({ store, placed }: { store: PageStore; placed: Placed[] }) {
  // 排在宽窄屏布局后面，槽位的挂载已经做完
  useLayoutEffect(() => {
    store.prune(placed.map((p) => p.route))
    store.flush()
  })
  if (typeof document === 'undefined') return null
  return (
    <div className="gkim-pagehosts" hidden>
      {placed.map((p) => (
        <div key={store.key(p.route)} onKeyDown={p.esc && escToBack(p.esc)}>
          {createPortal(<FrameContext.Provider value={p.frame}>{renderRoute(p.route)}</FrameContext.Provider>, store.div(p.route))}
        </div>
      ))}
    </div>
  )
}
