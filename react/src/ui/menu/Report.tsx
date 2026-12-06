import { useState } from 'react'
import { ImApiError, reportReasons, type ImReportReason, type ImTarget } from '@guokit-dev/im'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { useFeedback } from '../widgets/feedback'
import { Page } from '../widgets/Page'

/** 举报：原因单选两列，可勾选同时加入黑名单（设计稿 06，口径同 Flutter `showReportSheet`）。 */
export function ReportDialog({ target, title, messageIds }: { target: ImTarget; title: string; messageIds?: number[] }) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const frame = useFrame()
  const [reason, setReason] = useState<ImReportReason | null>(null)
  const [block, setBlock] = useState(false)
  const [busy, setBusy] = useState(false)
  const submit = async () => {
    if (!reason) return
    setBusy(true)
    let tip: string
    try {
      const r = await im.report(typeof target === 'string' ? target : target.groupId, reason, { messageIds: messageIds?.length ? messageIds : undefined, block })
      tip = r.duplicated ? s.reportDuplicated : s.reported
    } catch (e) {
      tip = e instanceof ImApiError && e.message ? e.message : s.operationFailed
    }
    toast(tip)
    frame.close()
  }
  return (
    <Page title={title} className="gkim-report"
      footer={<>
        <button type="button" className="gkim-btn" onClick={frame.close}>{s.cancel}</button>
        <button type="button" className="gkim-btn gkim-btn--primary" disabled={!reason || busy} onClick={submit}>{s.submit}</button>
      </>}>
      <fieldset className="gkim-report__reasons">
        <legend className="gkim-sr-only">{title}</legend>
        {reportReasons.map((r) => (
          <label key={r} className={`gkim-choice${reason === r ? ' gkim-choice--on' : ''}`}>
            <input type="radio" name="gkim-report-reason" value={r} checked={reason === r} disabled={busy} onChange={() => setReason(r)} />
            <span>{s.reportReasons[r] ?? r}</span>
          </label>
        ))}
      </fieldset>
      <label className="gkim-check">
        <input type="checkbox" checked={block} disabled={busy} onChange={(e) => setBlock(e.target.checked)} />
        <span>{s.alsoBlock}</span>
      </label>
    </Page>
  )
}
