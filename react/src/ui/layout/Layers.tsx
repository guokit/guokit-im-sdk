import { useContext, useMemo, type KeyboardEvent, type ReactNode } from 'react'
import { useNavContext, type ImRoute, type NavState } from '../navigator'
import { renderRoute } from '../routes'
import { FrameContext, type Frame } from './frame'
import { PagesContext, Slot, useAttach } from './pages'
import { useFocusTrap } from '../widgets/useFocusTrap'

function escToBack(back: () => void) {
  return (e: KeyboardEvent) => {
    if (e.key === 'Escape') { e.stopPropagation(); back() }
  }
}

function FrameBox({ frame, children }: { frame: Frame; children: ReactNode }) {
  return <FrameContext.Provider value={frame}>{children}</FrameContext.Provider>
}

/** 栈顶是会话内搜索时抽屉做成不盖遮罩的侧栏（设计稿 19）：点结果打开的聊天在旁边，仍可操作。 */
export function isSideDrawer(stack: NavState['drawer']): boolean {
  return stack[stack.length - 1]?.name === 'convSearch'
}

/** 右侧抽屉：只显示栈顶，下面的保留挂载（返回时状态还在）。 */
export function DrawerLayer({ stack, back, close, side = false }: { stack: NavState['drawer']; back(): void; close(): void; side?: boolean }) {
  const ref = useFocusTrap<HTMLDivElement>(stack.length > 0 && !side)
  // 整页模式页面由 PageHost 渲染，这里只放槽位；槽位按路由做 key，中间有页出栈时其余页不换槽位
  const pages = useContext(PagesContext)
  if (!stack.length) return null
  // side：非模态侧栏（宽屏会话内搜索，设计稿 19），不盖遮罩、主区让出宽度仍可操作
  return (
    <div className={`gkim-drawer-layer${side ? ' gkim-drawer-layer--side' : ''}`}>
      {!side && <div className="gkim-scrim" onClick={close} />}
      <aside className="gkim-drawer" ref={ref} tabIndex={-1} onKeyDown={escToBack(back)}>
        {stack.map((r, i) => pages
          ? <Slot key={pages.key(r)} route={r} className="gkim-stack-item" hidden={i !== stack.length - 1} />
          : (
            <div key={i} className="gkim-stack-item" hidden={i !== stack.length - 1}>
              <FrameBox frame={{ kind: 'drawer', canBack: i > 0, back, close }}>{renderRoute(r)}</FrameBox>
            </div>
          ))}
      </aside>
    </div>
  )
}

function DialogBox({ children, back, route = null }: { children?: ReactNode; back(): void; route?: ImRoute | null }) {
  const ref = useFocusTrap<HTMLDivElement>()
  useAttach(route, ref)
  return (
    <div className="gkim-dialog-layer" onKeyDown={escToBack(back)}>
      <div className="gkim-scrim" onClick={back} />
      <div className="gkim-dialog" ref={ref} tabIndex={-1}>{children}</div>
    </div>
  )
}

/** 居中对话框，可以叠多层，每层一个遮罩。 */
export function DialogLayer({ stack, back }: { stack: NavState['dialog']; back(): void }) {
  const pages = useContext(PagesContext)
  return (
    <>
      {stack.map((r, i) => pages ? <DialogBox key={pages.key(r)} back={back} route={r} /> : (
        <DialogBox key={i} back={back}>
          <FrameBox frame={{ kind: 'dialog', canBack: false, back, close: back }}>{renderRoute(r)}</FrameBox>
        </DialogBox>
      ))}
    </>
  )
}

function OverlayBox({ children, back, route = null }: { children?: ReactNode; back(): void; route?: ImRoute | null }) {
  const ref = useFocusTrap<HTMLDivElement>()
  useAttach(route, ref)
  return <div className="gkim-overlay" ref={ref} tabIndex={-1} onKeyDown={escToBack(back)}>{children}</div>
}

/** 全屏遮罩（图片、视频预览），宽窄屏都是遮罩。 */
export function OverlayLayer({ stack, back }: { stack: NavState['overlay']; back(): void }) {
  const pages = useContext(PagesContext)
  return (
    <>
      {stack.map((r, i) => pages ? <OverlayBox key={pages.key(r)} back={back} route={r} /> : (
        <OverlayBox key={i} back={back}>
          <FrameBox frame={{ kind: 'dialog', canBack: false, back, close: back }}>{renderRoute(r)}</FrameBox>
        </OverlayBox>
      ))}
    </>
  )
}

/** 单页组件模式的浮层宿主：渲染 Provider 视图栈里的抽屉、对话框与遮罩。 */
export function LayerHost() {
  const { state: st, back, close } = useNavContext()
  return useMemo(() => (
    <>
      <DrawerLayer stack={st.drawer} back={back} close={close} side={isSideDrawer(st.drawer)} />
      <DialogLayer stack={st.dialog} back={back} />
      <OverlayLayer stack={st.overlay} back={back} />
    </>
  ), [st, back, close])
}
