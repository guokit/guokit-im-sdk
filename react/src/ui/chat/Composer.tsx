import { useRef, useState, type KeyboardEvent } from 'react'
import { useImUi } from '../context'

export interface ComposerProps {
  /** 发文字；返回后清空输入框。 */
  onSend: (text: string, at: string[]) => Promise<void> | void
  onTyping?: () => void
  /** 非 null 时禁用输入区并显示提示（已退群）。 */
  disabledHint?: string | null
}

/** 输入区：Enter 发送，Shift+Enter 换行，输入法组字中的 Enter 不发送。文本框随内容增高，最多 6 行。 */
export function Composer({ onSend, onTyping, disabledHint }: ComposerProps) {
  const { strings: s } = useImUi()
  const [text, setText] = useState('')
  const ta = useRef<HTMLTextAreaElement>(null)
  if (disabledHint) return <div className="gkim-composer gkim-composer--disabled">{disabledHint}</div>
  const send = async () => {
    const t = text.trim()
    if (!t) return
    setText('')
    await onSend(t, [])
    ta.current?.focus()
  }
  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing && e.keyCode !== 229) {
      e.preventDefault()
      void send()
    }
  }
  return (
    <div className="gkim-composer">
      <label className="gkim-composer__field">
        <span className="gkim-sr-only">{s.inputPlaceholder}</span>
        <textarea ref={ta} rows={1} value={text} placeholder={s.inputPlaceholder}
          onChange={(e) => { setText(e.target.value); onTyping?.() }} onKeyDown={onKey} />
      </label>
      <div className="gkim-composer__foot">
        <span className="gkim-composer__hint">{s.enterToSend}</span>
        <button type="button" className="gkim-btn gkim-btn--primary gkim-composer__send" disabled={!text.trim()} onClick={send}>{s.send}</button>
      </div>
    </div>
  )
}
