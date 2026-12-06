import { useId, useState, type FormEvent } from 'react'
import { ImApiError } from '@guokit-dev/im'
import { useImUi } from '../../context'
import { useFocusTrap } from '../../widgets/useFocusTrap'

/**
 * 「留下联系方式」对话框（FC §4.3，设计稿 20 居中对话框）：称呼（选填）、手机号、邮箱（选填）。只有平台客服支持。
 * 参数不合法 `leaveCs` 同步抛 RangeError，接口错误（含限流）显示服务端原话，都显示在表单下方，不自动重试。
 * 提交成功调 `onDone(true)`，取消 / Esc / 点遮罩调 `onDone(false)`。
 */
export function CsLeaveDialog({ onDone }: { onDone: (ok: boolean) => void }) {
  const { im, strings: s } = useImUi()
  const ref = useFocusTrap<HTMLFormElement>()
  const titleId = useId()
  const [name, setName] = useState('')
  const [phone, setPhone] = useState('')
  const [email, setEmail] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const submit = async (e: FormEvent) => {
    e.preventDefault()
    if (busy) return
    setBusy(true)
    setError(null)
    try {
      // leaveCs 的参数校验是同步抛 RangeError，在 async 里 await 一并接住。
      await im.leaveCs({ name, phone, email })
      onDone(true)
      return
    } catch (err) {
      setError(err instanceof RangeError ? err.message : err instanceof ImApiError && err.message ? err.message : s.operationFailed)
    }
    setBusy(false)
  }
  const cancel = () => { if (!busy) onDone(false) }

  const field = (label: string, value: string, set: (v: string) => void, type: string, autoComplete: string, placeholder?: string) => (
    <label className="gkim-csleave__field">
      <span>{label}</span>
      <input className="gkim-input" type={type} value={value} placeholder={placeholder} autoComplete={autoComplete}
        disabled={busy} onChange={(e) => set(e.target.value)} />
    </label>
  )

  return (
    <div className="gkim-dialog-layer gkim-dialog-layer--top" onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); cancel() } }}>
      <div className="gkim-scrim" onClick={cancel} />
      <form className="gkim-dialog gkim-csleave" ref={ref} role="dialog" aria-modal="true" aria-labelledby={titleId} tabIndex={-1}
        onSubmit={(e) => void submit(e)} noValidate>
        <h2 id={titleId} className="gkim-confirm__title">{s.leaveTitle}</h2>
        <p className="gkim-csleave__tip">{s.leaveTip}</p>
        {field(s.leaveName, name, setName, 'text', 'name')}
        {field(s.leavePhone, phone, setPhone, 'tel', 'tel')}
        {field(s.leaveEmail, email, setEmail, 'email', 'email', s.leaveOptional)}
        <p className={`gkim-csleave__hint${error ? ' gkim-csleave__hint--error' : ''}`} role={error ? 'alert' : undefined}>{error ?? s.leaveContactTip}</p>
        <div className="gkim-confirm__actions">
          <button type="button" className="gkim-btn" disabled={busy} onClick={cancel}>{s.cancel}</button>
          <button type="submit" className="gkim-btn gkim-btn--primary" disabled={busy}>{s.submit}</button>
        </div>
      </form>
    </div>
  )
}
