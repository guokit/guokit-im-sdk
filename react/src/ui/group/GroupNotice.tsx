import { useState } from 'react'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import { Avatar } from '../widgets/Avatar'
import { useFeedback } from '../widgets/feedback'
import { Page } from '../widgets/Page'
import { errorText, useGroup, useMembers, ymd } from './shared'

const MAX = 1000

/**
 * 群公告（设计稿 17，口径同 Flutter `ImGroupNoticePage`）：查看发布人、时间、正文；群主和管理员点「编辑」
 * 在同一页切到编辑态（≤1000 字带计数），「发布」调 `updateGroup({notice})`，服务端会在群里发提示消息。
 * 接入方后端发布的（noticeBy 为 `@system`）显示「系统」。
 */
export function GroupNoticePage({ groupId }: { groupId: string }) {
  const { im, strings: s } = useImUi()
  const { toast } = useFeedback()
  const { group: g, error, setGroup } = useGroup(groupId)
  const { map } = useMembers(groupId)
  const [text, setText] = useState<string | null>(null)
  const [busy, setBusy] = useState(false)

  if (!g) {
    return <Page title={s.groupNotice}><div className="gkim-empty gkim-grow">{error ? errorText(error, s) : ''}</div></Page>
  }

  const canEdit = g.role >= 1 && !g.quit && !g.dismissed

  if (text !== null) {
    const publish = async () => {
      setBusy(true)
      try {
        setGroup(await im.updateGroup(g.groupId, { notice: text.trim() }))
        setText(null)
      } catch (e) {
        toast(errorText(e, s))
      } finally {
        setBusy(false)
      }
    }
    return (
      <Page title={s.groupNotice} className="gkim-gnotice gkim-gnotice--edit"
        actions={<>
          <button type="button" className="gkim-gnotice__link" disabled={busy} onClick={() => setText(null)}>{s.cancel}</button>
          <button type="button" className="gkim-btn gkim-btn--primary gkim-gnotice__publish" disabled={busy || text.trim() === g.notice} onClick={publish}>{s.publish}</button>
        </>}>
        <textarea className="gkim-gnotice__field" aria-label={s.groupNotice} placeholder={s.noticeHint} maxLength={MAX} autoFocus
          value={text} onChange={(e) => setText(e.target.value)}
          onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); if (!busy) setText(null) } }} />
        <div className="gkim-gnotice__foot">
          <span>{s.noticePublishTip}</span>
          <span>{text.length} / {MAX}</span>
        </div>
      </Page>
    )
  }

  const by = g.noticeBy
  const isSystem = by === '@system'
  const m = isSystem ? undefined : map.get(by)
  const name = isSystem ? s.system : m?.nickname || by
  return (
    <Page title={s.groupNotice} className="gkim-gnotice"
      actions={canEdit && <button type="button" className="gkim-gnotice__link" onClick={() => setText(g.notice)}>{s.editNotice}</button>}>
      {g.notice === ''
        ? <div className="gkim-empty gkim-gnotice__empty">{s.emptyNotice}</div>
        : (
          <>
            {by !== '' && (
              <div className="gkim-gnotice__by">
                <Avatar id={by} name={name} url={m?.avatarUrl || undefined} size={36} />
                <div>
                  <div className="gkim-gnotice__name">{name}</div>
                  {g.noticeAt !== null && <div className="gkim-gnotice__time">{fill(s.noticePublishedAt, { date: ymd(g.noticeAt, true) })}</div>}
                </div>
              </div>
            )}
            <div className="gkim-gnotice__text">{g.notice}</div>
          </>
        )}
      <p className="gkim-gnotice__tip">{s.noticeEditTip}</p>
    </Page>
  )
}
