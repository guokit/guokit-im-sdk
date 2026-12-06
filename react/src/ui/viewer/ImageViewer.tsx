import { useEffect, useState, type KeyboardEvent, type WheelEvent } from 'react'
import type { ImMessage } from '@guokit-dev/im'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { Icon } from '../widgets/Icon'

const MIN = 1, MAX = 4

/** 图片预览：全屏遮罩，滚轮或按钮缩放、双击放大，← → 切换同会话已加载的图片，Esc 关闭，可在新标签页打开原图（设计稿 05）。 */
export function ImageViewer({ images, index }: { images: ImMessage[]; index: number }) {
  const { im, strings: s } = useImUi()
  const frame = useFrame()
  const [i, setI] = useState(index)
  const [scale, setScale] = useState(1)
  const [urls, setUrls] = useState<Record<string, string | null>>({})
  const m = images[i]
  useEffect(() => {
    if (!m || m.clientMsgId in urls) return
    let alive = true
    im.imageUrl(m).then((u) => { if (alive) setUrls((x) => ({ ...x, [m.clientMsgId]: u })) }, () => {})
    return () => { alive = false }
  }, [im, m, urls])
  const go = (d: number) => { const n = i + d; if (n >= 0 && n < images.length) { setI(n); setScale(1) } }
  const zoom = (d: number) => setScale((v) => Math.min(MAX, Math.max(MIN, +(v + d).toFixed(2))))
  const onKey = (e: KeyboardEvent) => {
    if (e.key === 'ArrowLeft') go(-1)
    else if (e.key === 'ArrowRight') go(1)
    else if (e.key === '+' || e.key === '=') zoom(0.5)
    else if (e.key === '-') zoom(-0.5)
  }
  const onWheel = (e: WheelEvent) => zoom(e.deltaY < 0 ? 0.25 : -0.25)
  const url = m ? urls[m.clientMsgId] : null
  return (
    <div className="gkim-viewer" onKeyDown={onKey}>
      <div className="gkim-viewer__bar">
        <span className="gkim-viewer__count">{fill(s.imageIndex, { n: i + 1, total: images.length })}</span>
        <button type="button" className="gkim-viewer__btn" aria-label={s.zoomOut} disabled={scale <= MIN} onClick={() => zoom(-0.5)}><Icon name="zoomOut" /></button>
        <button type="button" className="gkim-viewer__btn" aria-label={s.zoomIn} disabled={scale >= MAX} onClick={() => zoom(0.5)}><Icon name="zoomIn" /></button>
        {url && <a className="gkim-viewer__btn" href={url} target="_blank" rel="noopener" aria-label={s.openOriginal} title={s.openOriginal}><Icon name="external" /></a>}
        <button type="button" className="gkim-viewer__btn" aria-label={s.close} data-autofocus onClick={frame.close}><Icon name="close" /></button>
      </div>
      <div className="gkim-viewer__stage" onWheel={onWheel} onClick={(e) => { if (e.target === e.currentTarget) frame.close() }}>
        {url
          ? <img src={url} alt={s.image} style={{ transform: `scale(${scale})` }} onDoubleClick={() => setScale((v) => (v > 1 ? 1 : 2))} draggable={false} />
          : <span className="gkim-msglist__spinner" role="img" aria-label="…" />}
        {i > 0 && <button type="button" className="gkim-viewer__nav gkim-viewer__nav--prev" aria-label={s.prevImage} onClick={() => go(-1)}><Icon name="back" size={28} /></button>}
        {i < images.length - 1 && <button type="button" className="gkim-viewer__nav gkim-viewer__nav--next" aria-label={s.nextImage} onClick={() => go(1)}><Icon name="back" size={28} /></button>}
      </div>
    </div>
  )
}
