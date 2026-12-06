import { useCallback, useEffect, useRef, useState, type ReactNode } from 'react'
import type { ImCsState } from '@guokit-dev/im'
import type { ChatController } from '../../../core/chatController'
import { fill } from '../../../core/strings'
import { useImUi } from '../../context'
import { useFeedback } from '../../widgets/feedback'
import { CsLeaveDialog } from './CsLeaveDialog'

/** 500ms 内连来几条对方消息只刷一次。 */
const MERGE_MS = 500

/**
 * 客服会话顶部的接待状态条（FC §4.2）：挂上时取一次，之后每来一条对方新消息（500ms 内合并）、留言成功后各取一次；
 * 转人工直接用接口返回的状态。服务端不推送状态；取不到（站点没装客服、网络）或没有进行中的咨询时不显示。
 */
export function CsStatusBar({ serviceId, ctl }: { serviceId: string; ctl: ChatController }) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const [st, setSt] = useState<ImCsState | null>(null)
  const [handing, setHanding] = useState(false)
  const [leaving, setLeaving] = useState(false)
  // 每次取状态加一；回来时轮次变了（又发了一次、转人工已拿到新状态、已卸载）就丢掉。
  const round = useRef(0)
  const platform = serviceId === ''

  const refresh = useCallback(async () => {
    const r = ++round.current
    try {
      const x = await im.csState(platform ? {} : { serviceId })
      if (r === round.current) setSt(x)
    } catch {
      if (r === round.current) setSt(null)
    }
  }, [im, serviceId, platform])

  useEffect(() => {
    void refresh()
    let timer: ReturnType<typeof setTimeout> | null = null
    const off = ctl.onNewMessage((m) => {
      if (m.isSelf || timer) return
      timer = setTimeout(() => { timer = null; void refresh() }, MERGE_MS)
    })
    return () => {
      off()
      if (timer) clearTimeout(timer)
      round.current++
    }
  }, [refresh, ctl])

  const handoff = async () => {
    if (handing) return
    setHanding(true)
    try {
      const x = await im.handoffCs()
      round.current++
      setSt(x)
    } catch {
      toast(s.operationFailed)
    } finally {
      setHanding(false)
    }
  }

  const leaveDone = (ok: boolean) => {
    setLeaving(false)
    if (!ok) return
    toast(s.leaveDone)
    void refresh()
  }

  if (!st || st.status === 'none') return null
  let text: string
  let tone: 'ok' | 'wait' | 'off'
  let action: ReactNode = null
  if (st.status === 'bot') {
    text = s.csBot
    tone = 'ok'
    // 转人工只有平台客服支持。
    if (platform) {
      action = (
        <button type="button" className="gkim-btn gkim-btn--sm gkim-cs__outline" disabled={handing} onClick={() => void handoff()}>
          {handing ? <span className="gkim-cs__spin" role="img" aria-label="…" /> : s.csHandoff}
        </button>
      )
    }
  } else if (st.status === 'active') {
    text = s.csActive
    tone = 'ok'
  } else if (st.agentsOnline) {
    const ahead = st.queuePosition - 1
    text = ahead > 0 ? fill(s.csQueued, { n: ahead }) : s.csQueuedNext
    tone = 'wait'
  } else {
    tone = 'off'
    // 留言只有平台客服支持。
    if (st.canLeave && platform) {
      text = s.csOffline
      action = <button type="button" className="gkim-btn gkim-btn--sm gkim-btn--primary" onClick={() => setLeaving(true)}>{s.csLeave}</button>
    } else {
      text = s.csOfflineWait
    }
  }

  return (
    <>
      <div className={`gkim-cs${st.status === 'queued' ? ' gkim-cs--queued' : ''}`} data-status={st.status}>
        <span className={`gkim-cs__dot gkim-cs__dot--${tone}`} aria-hidden="true" />
        <span className="gkim-cs__text" role="status">{text}</span>
        {action}
      </div>
      {leaving && <CsLeaveDialog onDone={leaveDone} />}
    </>
  )
}
