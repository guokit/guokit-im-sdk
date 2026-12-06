import { useRef, useState, type PointerEvent, type ReactNode } from 'react'
import { indexLetters, type IndexSection } from '../../core/pinyinIndex'
import { useImUi } from '../context'

const TOP = '↑'
const BAR = [TOP, ...indexLetters]

export interface IndexedListProps<T> {
  sections: IndexSection<T>[]
  renderItem: (item: T) => ReactNode
  keyOf: (item: T) => string
  /** 跟着列表一起滚的头部（搜索框、入口、分组）。 */
  header?: ReactNode
  /** 列表末尾（空态、人数）。 */
  footer?: ReactNode
  className?: string
}

/** 首字母分节列表 + 右侧 ↑ A–Z # 索引条（可点可拖）。通讯录与选择好友共用，同 Flutter `ImIndexedList`。 */
export function IndexedList<T>({ sections, renderItem, keyOf, header, footer, className }: IndexedListProps<T>) {
  const s = useImUi().strings
  const scroller = useRef<HTMLDivElement>(null)
  const [touching, setTouching] = useState<string | null>(null)
  const present = new Set(sections.map((x) => x.letter))

  // 跳到该节；没有就跳它后面最近的一节，后面没有就最后一节。
  const jump = (letter: string) => {
    const box = scroller.current
    if (!box) return
    if (letter === TOP || !sections.length) { box.scrollTop = 0; return }
    const want = indexLetters.indexOf(letter as never)
    const target = sections.find((x) => indexLetters.indexOf(x.letter) >= want) ?? sections[sections.length - 1]
    const el = box.querySelector<HTMLElement>(`[data-letter="${target.letter}"]`)
    if (el) box.scrollTop = el.offsetTop
  }
  const touch = (e: PointerEvent<HTMLDivElement>) => {
    const r = e.currentTarget.getBoundingClientRect()
    const i = Math.min(BAR.length - 1, Math.max(0, Math.floor(((e.clientY - r.top) / r.height) * BAR.length)))
    const l = BAR[i]
    if (l === touching) return
    setTouching(l)
    jump(l)
  }
  return (
    <div className={`gkim-indexed${className ? ' ' + className : ''}`}>
      <div className="gkim-indexed__scroll" ref={scroller}>
        {header}
        {sections.map((sec) => (
          <section key={sec.letter} aria-label={sec.letter}>
            <h3 className="gkim-indexed__head" data-letter={sec.letter}>{sec.letter}</h3>
            <ul className="gkim-indexed__list">
              {sec.items.map((it) => <li key={keyOf(it)}>{renderItem(it)}</li>)}
            </ul>
          </section>
        ))}
        {footer}
      </div>
      {sections.length > 0 && (
        <div className="gkim-indexbar" role="toolbar" aria-label={s.indexBar}
          onPointerDown={(e) => { e.currentTarget.setPointerCapture?.(e.pointerId); touch(e) }}
          onPointerMove={(e) => { if (touching) touch(e) }}
          onPointerUp={() => setTouching(null)} onPointerCancel={() => setTouching(null)}>
          {BAR.map((l) => (
            <button key={l} type="button" tabIndex={-1} aria-label={l}
              className={`gkim-indexbar__l${present.has(l as never) ? ' gkim-indexbar__l--on' : ''}`}
              onKeyDown={(e) => { if (e.key === 'Enter') jump(l) }}>{l}</button>
          ))}
        </div>
      )}
      {touching && touching !== TOP && <div className="gkim-indexbubble" aria-hidden="true">{touching}</div>}
    </div>
  )
}
