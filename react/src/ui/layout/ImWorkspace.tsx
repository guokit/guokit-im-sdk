import { useContext, useEffect, useLayoutEffect, useRef, useState } from 'react'
import { useImUi } from '../context'
import { useTotalUnread } from '../hooks'
import { NavContext, topRoute, useNavState, type ImRoute, type NavContextValue, type NavState } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { Icon } from '../widgets/Icon'
import { Badge } from '../widgets/UnreadBadge'
import { DialogLayer, DrawerLayer, OverlayLayer, isSideDrawer } from './Layers'
import { PageHost, PagesContext, PageStore, Slot, useAttach, useDistinctRoutes, type Placed } from './pages'
import { useWide } from './useWide'

type Tab = 'messages' | 'contacts' | 'privacy'

function currentTab(st: NavState): Tab {
  if (st.main?.name === 'privacy' || st.main?.name === 'blocklist') return 'privacy'
  return st.list.name === 'contacts' ? 'contacts' : 'messages'
}

/** 三个入口：消息（总未读）/ 通讯录 / 隐私。宽屏是左侧导航条，窄屏是底页下方的标签条。 */
function useTabs(nav: NavContextValue) {
  const { strings: s } = useImUi()
  const unread = useTotalUnread()
  const cur = currentTab(nav.state)
  const go = (t: Tab) => {
    if (t === 'messages') nav.open({ name: 'conversations' })
    else if (t === 'contacts') nav.open({ name: 'contacts' })
    else nav.open({ name: 'privacy' })
  }
  return [
    { key: 'messages' as Tab, label: s.navMessages, icon: 'message' as const, badge: unread },
    { key: 'contacts' as Tab, label: s.contactsTitle, icon: 'contacts' as const, badge: 0 },
    { key: 'privacy' as Tab, label: s.privacyTitle, icon: 'shield' as const, badge: 0 },
  ].map((t) => ({ ...t, current: t.key === cur, onClick: () => go(t.key) }))
}

function Rail({ nav }: { nav: NavContextValue }) {
  const { im, me } = useImUi()
  const tabs = useTabs(nav)
  const uid = im.currentUserId ?? ''
  const item = (t: (typeof tabs)[number]) => (
    <button key={t.key} type="button" className="gkim-rail__item" aria-label={t.label} title={t.label}
      aria-current={t.current ? 'page' : undefined} onClick={t.onClick}>
      <Icon name={t.icon} size={22} />
      {t.badge > 0 && <Badge count={t.badge} />}
    </button>
  )
  return (
    <nav className="gkim-rail" aria-label="IM">
      <Avatar id={uid} name={me.nickname ?? ''} url={me.avatarUrl} size={36} />
      {item(tabs[0])}
      {item(tabs[1])}
      <div className="gkim-grow" />
      {item(tabs[2])}
    </nav>
  )
}

/** 窄屏底页下方的标签条（不是 nav 地标：窄屏只有一个页面栈）。 */
function TabBar({ nav }: { nav: NavContextValue }) {
  const tabs = useTabs(nav)
  return (
    <div className="gkim-tabbar" role="tablist" aria-label="IM">
      {tabs.map((t) => (
        <button key={t.key} type="button" role="tab" aria-selected={t.current} className="gkim-tabbar__item" onClick={t.onClick}>
          <span className="gkim-tabbar__icon"><Icon name={t.icon} size={22} />{t.badge > 0 && <Badge count={t.badge} />}</span>
          <span>{t.label}</span>
        </button>
      ))}
    </div>
  )
}

function Wide({ nav, st }: { nav: NavContextValue; st: NavState }) {
  const { back, close } = nav
  const { strings: s } = useImUi()
  const mainRef = useRef<HTMLDivElement>(null)
  useAttach(st.main, mainRef)
  // 会话内搜索与聊天并排（设计稿 19）：点命中进锚点后还要能操作主区
  const side = isSideDrawer(st.drawer)
  return (
    <>
      <Rail nav={nav} />
      {/* 隐私页独占主区（设计稿 12），列表栏收起 */}
      <Slot route={st.list} className={`gkim-listcol${st.main?.name === 'privacy' || st.main?.name === 'blocklist' ? ' gkim-listcol--hidden' : ''}`} />
      <div ref={mainRef} className={`gkim-main${side ? ' gkim-main--side' : ''}`}>
        {!st.main && <div className="gkim-empty gkim-main__empty">{s.selectConversation}</div>}
        <DrawerLayer stack={st.drawer} back={back} close={close} side={side} />
      </div>
      <DialogLayer stack={st.dialog} back={back} />
      <OverlayLayer stack={st.overlay} back={back} />
    </>
  )
}

/** 窄屏页面栈的顺序：列表、主区、抽屉、对话框。 */
function narrowPages(st: NavState): ImRoute[] {
  return [st.list, ...(st.main ? [st.main] : []), ...st.drawer, ...st.dialog]
}

function NarrowPage({ route, top, nav }: { route: ImRoute; top: boolean; nav?: NavContextValue }) {
  const ref = useRef<HTMLDivElement>(null)
  useAttach(route, ref)
  return <div ref={ref} className="gkim-stack-item gkim-narrow-page" hidden={!top}>{nav && <TabBar nav={nav} />}</div>
}

/** 窄屏：列表、主区、抽屉、对话框连成一个页面栈，只显示栈顶，下面的保留挂载。 */
function Narrow({ nav, st }: { nav: NavContextValue; st: NavState }) {
  const store = useContext(PagesContext)!
  const pages = narrowPages(st)
  // 按路由做 key：开着对话框再压抽屉（对话框仍在最上，同宽屏与 back 的顺序）时，对话框不换槽位
  return (
    <>
      {pages.map((r, i) => <NarrowPage key={store.key(r)} route={r} top={i === pages.length - 1} nav={i === 0 ? nav : undefined} />)}
      <OverlayLayer stack={st.overlay} back={nav.back} />
    </>
  )
}

/** 每个页面在当前布局里的框（决定头部画返回还是关闭）。 */
function placePages(st: NavState, wide: boolean, back: () => void, close: () => void): Placed[] {
  // 预览层宽窄屏都是全屏遮罩
  const overlays = st.overlay.map((route): Placed => ({ route, frame: { kind: 'dialog', canBack: false, back, close: back }, esc: back }))
  if (!wide) return [...narrowPages(st).map((route, i): Placed => ({ route, frame: { kind: 'page', canBack: i > 0, back, close: back } })), ...overlays]
  const noop = () => {}
  return [
    { route: st.list, frame: { kind: 'list', canBack: false, back: noop, close: noop } },
    ...(st.main ? [{ route: st.main, frame: { kind: 'main', canBack: false, back, close } } as Placed] : []),
    ...st.drawer.map((route, i): Placed => ({ route, frame: { kind: 'drawer', canBack: i > 0, back, close }, esc: back })),
    ...st.dialog.map((route): Placed => ({ route, frame: { kind: 'dialog', canBack: false, back, close: back }, esc: back })),
    ...overlays,
  ]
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
  const [store] = useState(() => new PageStore())
  const st = useDistinctRoutes(nav.state)
  // 只在视图栈变化时回调：回调走 ref 取最新，宿主内联传函数、重渲染都不会重复触发；挂载时不回调。
  const onNavigate = useRef(callbacks.onNavigate)
  onNavigate.current = callbacks.onNavigate
  // 窄屏把锚点聊天压进了抽屉栈，变宽后提到主区（否则宽屏会把它画成 360px 的模态抽屉）。绘制前做，不闪。
  const hasDrawerChat = nav.state.drawer.some((r) => r.name === 'chat')
  useLayoutEffect(() => {
    if (wide && hasDrawerChat) nav.promoteChat()
  }, [wide, hasDrawerChat, nav])
  const last = useRef(nav.state)
  useEffect(() => {
    if (last.current === nav.state) return
    last.current = nav.state
    onNavigate.current?.(topRoute(nav.state))
  }, [nav.state])
  return (
    <NavContext.Provider value={nav}>
      <PagesContext.Provider value={store}>
        <div ref={ref} className={`gkim-workspace gkim-workspace--${wide ? 'wide' : 'narrow'}${className ? ' ' + className : ''}`}>
          {wide ? <Wide nav={nav} st={st} /> : <Narrow nav={nav} st={st} />}
          <PageHost store={store} placed={placePages(st, wide, nav.back, nav.close)} />
        </div>
      </PagesContext.Provider>
    </NavContext.Provider>
  )
}
