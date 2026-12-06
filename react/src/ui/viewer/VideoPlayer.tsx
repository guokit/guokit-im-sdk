import { useEffect, useState } from 'react'
import type { ImMessage } from '@guokit-dev/im'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { Icon } from '../widgets/Icon'

/** 视频：遮罩里用原生 `<video controls>` 播放。 */
export function VideoPlayer({ message }: { message: ImMessage }) {
  const { im, strings: s } = useImUi()
  const frame = useFrame()
  const [url, setUrl] = useState<string | null>(null)
  const [failed, setFailed] = useState(false)
  useEffect(() => {
    let alive = true
    im.videoUrl(message).then((u) => { if (alive) { setUrl(u); if (!u) setFailed(true) } }, () => alive && setFailed(true))
    return () => { alive = false }
  }, [im, message])
  return (
    <div className="gkim-viewer">
      <div className="gkim-viewer__bar">
        <span className="gkim-viewer__count" />
        <button type="button" className="gkim-viewer__btn" aria-label={s.close} data-autofocus onClick={frame.close}><Icon name="close" /></button>
      </div>
      <div className="gkim-viewer__stage" onClick={(e) => { if (e.target === e.currentTarget) frame.close() }}>
        {url ? <video src={url} controls autoPlay playsInline />
          : failed ? <span>{s.operationFailed}</span> : <span className="gkim-msglist__spinner" role="img" aria-label="…" />}
      </div>
    </div>
  )
}
