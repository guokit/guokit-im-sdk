import { useCallback, useEffect, useLayoutEffect, useRef, useState, type ReactNode } from 'react'
import { createPortal } from 'react-dom'

export interface MenuEntry {
  label: string
  icon?: ReactNode
  danger?: boolean
  disabled?: boolean
  onSelect: () => void
  /** 二级菜单（如禁言时长）。 */
  children?: MenuEntry[]
}

export interface MenuProps {
  entries: MenuEntry[]
  /** 视口坐标：右键时是鼠标位置，按钮触发时是按钮左下角。 */
  x: number
  y: number
  onClose: () => void
  label?: string
}

/** 浮动菜单：贴着坐标弹、超出视口时翻转；上下键移动、Enter 选择、Esc 或点外面关闭，关闭后焦点还给触发点。 */
export function Menu({ entries, x, y, onClose, label }: MenuProps) {
  const ref = useRef<HTMLDivElement>(null)
  const [pos, setPos] = useState({ left: x, top: y })
  const [sub, setSub] = useState<number | null>(null)
  const [subLeft, setSubLeft] = useState(false)
  useLayoutEffect(() => {
    const el = ref.current
    if (!el) return
    const r = el.getBoundingClientRect()
    const vw = window.innerWidth, vh = window.innerHeight
    setPos({ left: x + r.width > vw - 8 ? Math.max(8, x - r.width) : x, top: y + r.height > vh - 8 ? Math.max(8, y - r.height) : y })
  }, [x, y])
  // 二级菜单默认往右弹；右侧放不下（菜单贴着右边缘，如抽屉里的群成员）就翻到左边。
  useLayoutEffect(() => {
    const el = ref.current?.querySelector<HTMLElement>('.gkim-menu--sub')
    if (!el || !ref.current) return setSubLeft(false)
    const r = ref.current.getBoundingClientRect()
    setSubLeft(r.right + el.offsetWidth + 12 > window.innerWidth)
  }, [sub, pos])
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null
    ref.current?.querySelector<HTMLElement>('[role="menuitem"]:not([disabled])')?.focus()
    const down = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) onClose() }
    document.addEventListener('mousedown', down, true)
    window.addEventListener('blur', onClose)
    return () => {
      document.removeEventListener('mousedown', down, true)
      window.removeEventListener('blur', onClose)
      if (prev && document.contains(prev)) prev.focus()
    }
  }, [onClose])
  const onKey = (e: React.KeyboardEvent) => {
    const items = Array.from(ref.current?.querySelectorAll<HTMLElement>(':scope > [role="menuitem"]:not([disabled])') ?? [])
    const i = items.indexOf(document.activeElement as HTMLElement)
    if (e.key === 'ArrowDown') { e.preventDefault(); items[(i + 1) % items.length]?.focus() }
    else if (e.key === 'ArrowUp') { e.preventDefault(); items[(i - 1 + items.length) % items.length]?.focus() }
    else if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); onClose() }
    else if (e.key === 'Tab') { e.preventDefault(); onClose() }
  }
  const menu = (
    <div ref={ref} className="gkim-menu gkim-root-menu" role="menu" aria-label={label} style={pos} onKeyDown={onKey}
      onContextMenu={(e) => e.preventDefault()}>
      {entries.map((it, i) => (
        <button key={i} type="button" role="menuitem" disabled={it.disabled}
          aria-haspopup={it.children ? 'menu' : undefined} aria-expanded={it.children ? sub === i : undefined}
          className={`gkim-menu__item${it.danger ? ' gkim-menu__item--danger' : ''}`}
          onMouseEnter={() => setSub(it.children ? i : null)}
          onKeyDown={(e) => { if (it.children && e.key === 'ArrowRight') { e.preventDefault(); setSub(i) } }}
          onClick={() => {
            if (it.children) { setSub(i); return }
            onClose()
            it.onSelect()
          }}>
          {it.icon}<span>{it.label}</span>{it.children && <span className="gkim-menu__arrow">›</span>}
          {it.children && sub === i && (
            <div className={`gkim-menu gkim-menu--sub${subLeft ? ' gkim-menu--sub-left' : ''}`} role="menu">
              {it.children.map((c, j) => (
                <span key={j} role="menuitem" tabIndex={0} className="gkim-menu__item"
                  onClick={(e) => { e.stopPropagation(); onClose(); c.onSelect() }}
                  onKeyDown={(e) => { if (e.key === 'Enter') { e.stopPropagation(); onClose(); c.onSelect() } }}>{c.label}</span>
              ))}
            </div>
          )}
        </button>
      ))}
    </div>
  )
  // 挂到 .gkim-root 外会丢掉 CSS 变量，所以挂到最近的 .gkim-root（找不到就 body）。
  const host = (typeof document !== 'undefined' && (document.activeElement?.closest('.gkim-root') ?? document.querySelector('.gkim-root'))) || document.body
  return createPortal(menu, host)
}

export interface MenuState { x: number; y: number }

/** 右键与触屏长按（500ms）打开同一个菜单。返回绑在目标元素上的事件与当前菜单位置。 */
export function useContextMenu() {
  const [at, setAt] = useState<MenuState | null>(null)
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  const start = useRef<{ x: number; y: number } | null>(null)
  const bind = {
    onContextMenu: (e: React.MouseEvent) => { e.preventDefault(); setAt({ x: e.clientX, y: e.clientY }) },
    onTouchStart: (e: React.TouchEvent) => {
      const t = e.touches[0]
      start.current = { x: t.clientX, y: t.clientY }
      timer.current = setTimeout(() => { if (start.current) setAt(start.current) }, 500)
    },
    onTouchMove: (e: React.TouchEvent) => {
      const t = e.touches[0], s = start.current
      if (s && Math.hypot(t.clientX - s.x, t.clientY - s.y) > 10) { clearTimeout(timer.current); start.current = null }
    },
    onTouchEnd: () => { clearTimeout(timer.current); start.current = null },
  }
  const close = useCallback(() => setAt(null), [])
  return { at, open: setAt, close, bind }
}
