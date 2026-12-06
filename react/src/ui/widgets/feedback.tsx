import { createContext, useCallback, useContext, useMemo, useRef, useState, type ReactNode } from 'react'
import { useFocusTrap } from './useFocusTrap'

interface ConfirmOptions {
  title?: string
  content: string
  ok?: string
  /** 确定按钮用警示色。 */
  danger?: boolean
}

interface Feedback {
  /** 底部轻提示，2.5 秒后消失。 */
  toast(text: string): void
  /** 二次确认，确定返回 true。 */
  confirm(o: ConfirmOptions): Promise<boolean>
}

const Ctx = createContext<Feedback | null>(null)

function ConfirmBox({ o, labels, done }: { o: ConfirmOptions; labels: { ok: string; cancel: string }; done(v: boolean): void }) {
  const ref = useFocusTrap<HTMLDivElement>()
  return (
    <div className="gkim-dialog-layer gkim-dialog-layer--top" onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); done(false) } }}>
      <div className="gkim-scrim" onClick={() => done(false)} />
      <div className="gkim-dialog gkim-confirm" ref={ref} role="alertdialog" aria-modal="true" aria-label={o.title ?? o.content} tabIndex={-1}>
        {o.title && <h2 className="gkim-confirm__title">{o.title}</h2>}
        <p className="gkim-confirm__text">{o.content}</p>
        <div className="gkim-confirm__actions">
          <button type="button" className="gkim-btn" onClick={() => done(false)}>{labels.cancel}</button>
          <button type="button" data-autofocus className={o.danger ? 'gkim-btn gkim-btn--danger' : 'gkim-btn gkim-btn--primary'} onClick={() => done(true)}>{o.ok ?? labels.ok}</button>
        </div>
      </div>
    </div>
  )
}

export function FeedbackProvider({ labels, children }: { labels: { ok: string; cancel: string }; children: ReactNode }) {
  const [toastText, setToast] = useState<string | null>(null)
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  const [pending, setPending] = useState<{ o: ConfirmOptions; resolve(v: boolean): void } | null>(null)
  const toast = useCallback((text: string) => {
    setToast(text)
    clearTimeout(timer.current)
    timer.current = setTimeout(() => setToast(null), 2500)
  }, [])
  const confirm = useCallback((o: ConfirmOptions) => new Promise<boolean>((resolve) => setPending({ o, resolve })), [])
  const value = useMemo(() => ({ toast, confirm }), [toast, confirm])
  return (
    <Ctx.Provider value={value}>
      {children}
      {pending && <ConfirmBox o={pending.o} labels={labels} done={(v) => { pending.resolve(v); setPending(null) }} />}
      <div className="gkim-toast-region" role="status" aria-live="polite">{toastText && <div className="gkim-toast">{toastText}</div>}</div>
    </Ctx.Provider>
  )
}

export function useFeedback(): Feedback {
  const v = useContext(Ctx)
  if (!v) throw new Error('没有找到 GuokitImUi：IM 组件要放在 GuokitImUi 下面。')
  return v
}
