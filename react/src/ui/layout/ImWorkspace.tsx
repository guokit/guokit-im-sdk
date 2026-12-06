import { useEffect, useRef } from 'react'
import { useImUi } from '../context'
import { useTotalUnread } from '../hooks'
import { NavContext, topRoute, useNavState, type NavContextValue } from '../navigator'
import { renderRoute } from '../routes'
import { Avatar } from '../widgets/Avatar'
import { Icon } from '../widgets/Icon'
import { Badge } from '../widgets/UnreadBadge'
import { FrameContext } from './frame'
import { DialogLayer, DrawerLayer, OverlayLayer } from './Layers'
import { useWide } from './useWide'

function Rail() {
  const { im, me, strings: s } = useImUi()
  const unread = useTotalUnread()
  const uid = im.currentUserId ?? ''
  return (
    <nav className="gkim-rail" aria-label="IM">
      <Avatar id={uid} name={me.nickname ?? ''} url={me.avatarUrl} size={36} />
      <button type="button" className="gkim-rail__item" aria-label={s.navMessages} aria-current="page">
        <Icon name="message" size={22} />
        <Badge count={unread} />
      </button>
    </nav>
  )
}

function Wide({ nav }: { nav: NavContextValue }) {
  const { state: st, back, close } = nav
  const { strings: s } = useImUi()
  const noop = () => {}
  return (
    <>
      <Rail />
      <div className="gkim-listcol">
        <FrameContext.Provider value={{ kind: 'list', canBack: false, back: noop, close: noop }}>{renderRoute(st.list)}</FrameContext.Provider>
      </div>
      <div className="gkim-main">
        {st.main
          ? <FrameContext.Provider value={{ kind: 'main', canBack: false, back, close }}>{renderRoute(st.main)}</FrameContext.Provider>
          : <div className="gkim-empty gkim-main__empty">{s.selectConversation}</div>}
        <DrawerLayer stack={st.drawer} back={back} close={close} />
      </div>
      <DialogLayer stack={st.dialog} back={back} />
      <OverlayLayer stack={st.overlay} back={back} />
    </>
  )
}

/** 窄屏：列表、主区、抽屉、对话框连成一个页面栈，只显示栈顶，下面的保留挂载。 */
function Narrow({ nav }: { nav: NavContextValue }) {
  const { state: st, back } = nav
  const pages = [
    { key: 'list', route: st.list },
    ...(st.main ? [{ key: 'main', route: st.main }] : []),
    ...st.drawer.map((route, i) => ({ key: `d${i}`, route })),
    ...st.dialog.map((route, i) => ({ key: `g${i}`, route })),
  ]
  return (
    <>
      {pages.map((p, i) => (
        <div key={p.key} className="gkim-stack-item gkim-narrow-page" hidden={i !== pages.length - 1}>
          <FrameContext.Provider value={{ kind: 'page', canBack: i > 0, back, close: back }}>{renderRoute(p.route)}</FrameContext.Provider>
        </div>
      ))}
      <OverlayLayer stack={st.overlay} back={back} />
    </>
  )
}

export interface ImWorkspaceProps {
  className?: string
}

/**
 * 开箱即用的整页，撑满父容器。容器宽 ≥ 768px 时导航条 + 列表栏 + 主区 + 右侧抽屉，
 * 否则单栏页面栈（样式照 Flutter 稿）。
 */
export function ImWorkspace({ className }: ImWorkspaceProps) {
  const ref = useRef<HTMLDivElement>(null)
  const wide = useWide(ref)
  const { callbacks } = useImUi()
  const nav = useNavState(true)
  // 只在视图栈变化时回调：回调走 ref 取最新，宿主内联传函数、重渲染都不会重复触发；挂载时不回调。
  const onNavigate = useRef(callbacks.onNavigate)
  onNavigate.current = callbacks.onNavigate
  const last = useRef(nav.state)
  useEffect(() => {
    if (last.current === nav.state) return
    last.current = nav.state
    onNavigate.current?.(topRoute(nav.state))
  }, [nav.state])
  return (
    <NavContext.Provider value={nav}>
      <div ref={ref} className={`gkim-workspace gkim-workspace--${wide ? 'wide' : 'narrow'}${className ? ' ' + className : ''}`}>
        {wide ? <Wide nav={nav} /> : <Narrow nav={nav} />}
      </div>
    </NavContext.Provider>
  )
}
