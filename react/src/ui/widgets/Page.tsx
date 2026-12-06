import { useId, type ReactNode } from 'react'
import { useImUi } from '../context'
import { useFrame } from '../layout/frame'
import { Icon } from './Icon'

export interface PageProps {
  title: ReactNode
  /** 标题右侧的按钮。 */
  actions?: ReactNode
  /** 头部下方、正文上方的一条（断线横条、客服状态条）。 */
  banner?: ReactNode
  /** 底部固定区（输入区、对话框按钮）。 */
  footer?: ReactNode
  children?: ReactNode
  className?: string
  /** 正文自己管滚动（聊天消息列表）时传 false。 */
  scroll?: boolean
}

/** 内置页的骨架：头部 + 正文 + 底部。按所在的框画返回或关闭，对话框框里画成卡片。 */
export function Page({ title, actions, banner, footer, children, className, scroll = true }: PageProps) {
  const f = useFrame()
  const s = useImUi().strings
  const titleId = useId()
  const dialog = f.kind === 'dialog'
  return (
    <section className={`gkim-page gkim-page--${f.kind}${className ? ' ' + className : ''}`}
      role={dialog ? 'dialog' : undefined} aria-modal={dialog || undefined} aria-labelledby={titleId}>
      <header className="gkim-page__head">
        {f.canBack && (
          <button type="button" className="gkim-iconbtn" aria-label={s.back} onClick={f.back}><Icon name="back" /></button>
        )}
        <h2 id={titleId} className="gkim-page__title">{title}</h2>
        <div className="gkim-page__actions">
          {actions}
          {(f.kind === 'drawer' || dialog) && (
            <button type="button" className="gkim-iconbtn" aria-label={s.close} onClick={f.close}><Icon name="close" /></button>
          )}
        </div>
      </header>
      {banner}
      <div className={scroll ? 'gkim-page__body gkim-page__body--scroll' : 'gkim-page__body'}>{children}</div>
      {footer && <footer className="gkim-page__foot">{footer}</footer>}
    </section>
  )
}
