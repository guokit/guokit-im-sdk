import { useId, useState } from 'react'
import { ImApiError, type GuokitIm, type ImMessage } from '@guokit-dev/im'
import { fill } from '../../../core/strings'
import { useImUi } from '../../context'
import { useFeedback } from '../../widgets/feedback'

/**
 * 已评价的接待：以 SDK 实例为键，存 sessionId → 评的星级（服务端回「无法评价」时为 0，不知道评了几星）。
 * 换了登录用户就清空。只记内存：换页面回来仍是已评价，刷新页面后丢失，再提交时靠服务端「无法评价」置回已评价。
 */
const rated = new WeakMap<GuokitIm, { userId: string | null; stars: Map<number, number> }>()

function ratedOf(im: GuokitIm): Map<number, number> {
  const userId = im.currentUserId
  let r = rated.get(im)
  if (!r || r.userId !== userId) {
    r = { userId, stars: new Map() }
    rated.set(im, r)
  }
  return r.stars
}

/** 客服评价邀请（`custom`，`content.data.kind === 'imcs_rating'`）的接待 id；不是评价邀请返回 null（FC §4.4）。 */
export function ratingSessionId(m: ImMessage): number | null {
  if (m.type !== 'custom') return null
  const d = m.content.data
  if (!d || typeof d !== 'object' || d.kind !== 'imcs_rating') return null
  const id = d.session_id
  return typeof id === 'number' && Number.isFinite(id) ? Math.trunc(id) : null
}

const MAX_COMMENT = 200

function Star() {
  return (
    <svg width="24" height="24" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true">
      <path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z" />
    </svg>
  )
}

/** 评价卡片：5 颗星 + 选填评语 + 提交；提交成功或服务端回「无法评价」（VALIDATION）后变成已评价。同 Flutter `ImRatingCard`。 */
export function RatingCard({ message, sessionId }: { message: ImMessage; sessionId: number }) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const commentId = useId()
  const [stars, setStars] = useState(0)
  const [comment, setComment] = useState('')
  const [busy, setBusy] = useState(false)
  const [, bump] = useState(0)
  const done = ratedOf(im).get(sessionId)
  const shown = done ?? stars
  const desc = typeof message.content.desc === 'string' ? message.content.desc.trim() : ''
  const label = (n: number) => fill(s.ratingScore, { n, label: s.ratingLevels[n - 1] ?? '' })

  const submit = async () => {
    if (busy || stars === 0) return
    setBusy(true)
    try {
      // rateCs 的参数校验是同步抛 RangeError，在 async 里 await 一并接住。
      await im.rateCs(sessionId, stars, comment.trim())
      ratedOf(im).set(sessionId, stars)
    } catch (e) {
      // 重复评价、已过期等：服务端不再接受，同样按已评价显示。
      if (e instanceof ImApiError && e.code === 'VALIDATION') ratedOf(im).set(sessionId, 0)
      else toast(e instanceof RangeError ? e.message : e instanceof ImApiError && e.message ? e.message : s.operationFailed)
    }
    setBusy(false)
    bump((x) => x + 1)
  }

  const starRow = done === undefined
    ? (
      <div className="gkim-rating__stars" role="radiogroup" aria-label={s.ratingTitle}>
        {[1, 2, 3, 4, 5].map((i) => (
          <button key={i} type="button" role="radio" aria-checked={stars === i} aria-label={label(i)} disabled={busy}
            className={`gkim-rating__star${i <= shown ? ' gkim-rating__star--on' : ''}`} onClick={() => setStars(i)}>
            <Star />
          </button>
        ))}
      </div>
    )
    : done > 0 && (
      <div className="gkim-rating__stars" role="img" aria-label={label(done)}>
        {[1, 2, 3, 4, 5].map((i) => <span key={i} className={`gkim-rating__star${i <= done ? ' gkim-rating__star--on' : ''}`}><Star /></span>)}
      </div>
    )

  return (
    <div className="gkim-framed gkim-rating">
      <span className="gkim-rating__title">{desc || s.ratingTitle}</span>
      {starRow}
      {shown > 0 && shown <= s.ratingLevels.length && <span className="gkim-rating__score">{label(shown)}</span>}
      {done !== undefined
        ? <span className="gkim-rating__done">{s.ratingDone}</span>
        : (
          <>
            <label className="gkim-rating__comment" htmlFor={commentId}>{s.ratingComment}</label>
            <textarea id={commentId} className="gkim-input" rows={2} maxLength={MAX_COMMENT} placeholder={s.ratingCommentHint}
              value={comment} disabled={busy} onChange={(e) => setComment(e.target.value)} />
            <span className="gkim-rating__count">{Array.from(comment).length}/{MAX_COMMENT}</span>
            <button type="button" className="gkim-btn gkim-btn--primary gkim-rating__submit" disabled={busy || stars === 0}
              onClick={() => void submit()}>{s.ratingSubmit}</button>
          </>
        )}
    </div>
  )
}
