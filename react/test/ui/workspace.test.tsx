// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { GuokitImUi, ImWorkspace, useImNavigator } from '../../src'
import { at, convRaw, flush, loggedInIm, mockResizeObserver, ok } from '../helpers/fakeIm'

const KICKED = 3503 // js/src/realtime.ts CODE_KICKED

afterEach(cleanup)

test('ImWorkspace 按容器宽度切宽窄屏；主题写成行内变量', async () => {
  const setWidth = mockResizeObserver()
  const { im } = await loggedInIm()
  const { container } = render(
    <GuokitImUi im={im} theme={{ accent: '#0F766E', avatarShape: 'rounded' }}><ImWorkspace /></GuokitImUi>,
  )
  const root = container.querySelector<HTMLElement>('.gkim-root')!
  expect(root.style.getPropertyValue('--gkim-accent')).toBe('#0F766E')
  expect(root.style.getPropertyValue('--gkim-avatar-radius')).toBe('25%')
  act(() => setWidth(1280))
  expect(container.querySelector('.gkim-workspace--wide')).not.toBeNull()
  expect(screen.getByRole('navigation')).toBeTruthy()
  act(() => setWidth(390))
  expect(container.querySelector('.gkim-workspace--narrow')).not.toBeNull()
  expect(screen.queryByRole('navigation')).toBeNull()
  im.dispose()
})

test('被踢下线转给 onKickedOut', async () => {
  mockResizeObserver()
  const { im } = await loggedInIm()
  const onKickedOut = vi.fn()
  render(<GuokitImUi im={im} callbacks={{ onKickedOut }}><div /></GuokitImUi>)
  // 服务端以「被踢」断开码关连接，SDK 走 kickedOut。
  act(() => im.hooks!.onDisconnected(KICKED))
  await act(async () => { await new Promise((r) => setTimeout(r)) })
  expect(onKickedOut).toHaveBeenCalled()
  im.dispose()
})

test('不放在 GuokitImUi 下面时抛错', () => {
  vi.spyOn(console, 'error').mockImplementation(() => {})
  function Probe() { useImNavigator(); return null }
  expect(() => render(<Probe />)).toThrow(/GuokitImUi/)
})

test('onNavigate 只在视图栈变化时回调，宿主内联传函数、重渲染不重复触发', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await loggedInIm([convRaw({ conversation_id: 1, max_seq: 0, peer: { user_id: 'u2', nickname: '林晓' } })])
  p.routes['GET /conversations/1/messages'] = () => ok({ items: [], has_more: false })
  const calls: unknown[] = []
  const ui = () => <GuokitImUi im={im} callbacks={{ onNavigate: (r) => calls.push(r) }}><ImWorkspace /></GuokitImUi>
  const { rerender } = render(ui())
  act(() => setWidth(1280))
  rerender(ui())
  expect(calls).toHaveLength(0)
  fireEvent.click(await screen.findByText('林晓'))
  await flush()
  expect(calls).toHaveLength(1)
  expect((calls[0] as { name: string }).name).toBe('chat')
  rerender(ui())
  rerender(ui())
  expect(calls).toHaveLength(1)
  im.dispose()
})

test('跨 768px 断点只搬页面不重挂：聊天草稿还在、不重新拉消息', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await loggedInIm([convRaw({ conversation_id: 1, max_seq: 0, peer: { user_id: 'u2', nickname: '林晓' } })])
  let loads = 0
  p.routes['GET /conversations/1/messages'] = () => { loads++; return ok({ items: [], has_more: false }) }
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(1280))
  fireEvent.click(await screen.findByText('林晓'))
  await flush()
  const box = screen.getByPlaceholderText<HTMLTextAreaElement>('发消息…')
  fireEvent.change(box, { target: { value: '没发完的话' } })
  expect(loads).toBe(1)
  act(() => setWidth(390))
  expect(container.querySelector('.gkim-workspace--narrow .gkim-narrow-page:not([hidden]) textarea')).toBe(box)
  act(() => setWidth(1280))
  expect(container.querySelector('.gkim-main textarea')).toBe(box)
  expect(box.value).toBe('没发完的话')
  await flush()
  expect(loads).toBe(1)
  im.dispose()
})

test('窄屏会话内搜索点结果压进来的锚点聊天，变宽提到主区时不重挂、不再请求', async () => {
  const setWidth = mockResizeObserver()
  const group = convRaw({ conversation_id: 9, type: 'group', max_seq: 9, peer: null, group: { group_id: 'g1', name: '报价群', member_count: 3, role: 0 } })
  const { im, p } = await loggedInIm([group])
  const hit = (seq: number, text: string) => ({ conversation_id: 9, message: { id: 900 + seq, client_msg_id: `c9-${seq}`, conversation_id: 9, seq, from: 'u2', type: 'text', content: { text }, group_id: 'g1', created_at: at } })
  p.routes['GET /friends'] = () => ok({ items: [], next_cursor: '' })
  p.routes['GET /messages/search'] = () => ok({ items: [hit(8, '下周把报价汇总'), hit(3, '报价我都问了')], next_cursor: '' })
  let loads = 0
  p.routes['GET /conversations/9/messages'] = () => { loads++; return ok({ items: [], has_more: false }) }
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(390))
  fireEvent.click(await screen.findByRole('button', { name: /搜索/ }))
  fireEvent.change(screen.getByRole('searchbox', { name: '搜索' }), { target: { value: '报价' } })
  await act(() => new Promise((res) => setTimeout(res, 350)))
  await act(flush)
  fireEvent.click(screen.getByText('2 条相关聊天记录').closest('button')!)
  await act(flush)
  const top = () => container.querySelector('.gkim-narrow-page:not([hidden])')!
  fireEvent.click(within(top() as HTMLElement).getAllByRole('button').find((b) => b.textContent!.includes('下周把报价汇总'))!)
  await act(flush)
  const box = within(top() as HTMLElement).getByPlaceholderText<HTMLTextAreaElement>('发消息…')
  const before = loads
  act(() => setWidth(1280))
  await act(flush)
  expect(container.querySelector('.gkim-main textarea')).toBe(box)
  expect(container.querySelector('.gkim-drawer-layer--side')).not.toBeNull()
  expect(loads).toBe(before)
  im.dispose()
})

test('宽屏抽屉里的页面按 Esc 返回（页面渲染在宿主层，Esc 挂在那里）', async () => {
  const setWidth = mockResizeObserver()
  const group = convRaw({ conversation_id: 9, type: 'group', max_seq: 0, peer: null, group: { group_id: 'g1', name: '报价群', member_count: 3, role: 0 } })
  const { im, p } = await loggedInIm([group])
  p.routes['GET /conversations/9/messages'] = () => ok({ items: [], has_more: false })
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(1280))
  fireEvent.click(await screen.findByText('报价群'))
  await flush()
  fireEvent.click(screen.getByRole('button', { name: '群聊信息' }))
  await act(flush)
  const inDrawer = container.querySelector<HTMLElement>('.gkim-drawer .gkim-pagehost button')!
  expect(inDrawer).not.toBeNull()
  fireEvent.keyDown(inDrawer, { key: 'Escape' })
  expect(container.querySelector('.gkim-drawer')).toBeNull()
  im.dispose()
})

test('图片预览层跨断点不重挂', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await loggedInIm([convRaw({ conversation_id: 1, max_seq: 1, peer: { user_id: 'u2', nickname: '林晓' } })])
  p.routes['GET /conversations/1/messages'] = () => ok({
    items: [{ id: 1, client_msg_id: 'c1', conversation_id: 1, seq: 1, from: 'u2', type: 'image', content: { attachment_id: 1, width: 100, height: 50 }, created_at: at }],
    has_more: false,
  })
  p.routes['POST /attachments/url'] = () => ok({ url: 'https://x/1' })
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(1280))
  fireEvent.click(await screen.findByText('林晓'))
  await act(flush)
  fireEvent.click(container.querySelector('button.gkim-media')!)
  await act(flush)
  const page = container.querySelector('.gkim-overlay > .gkim-pagehost > *')
  expect(page).not.toBeNull()
  act(() => setWidth(390))
  expect(container.querySelector('.gkim-overlay > .gkim-pagehost > *')).toBe(page)
  fireEvent.keyDown(page!, { key: 'Escape' })
  expect(container.querySelector('.gkim-overlay')).toBeNull()
  im.dispose()
})

test('搬进隐藏槽位的页面，槽位显示出来时补回滚动位置', async () => {
  const { PageStore } = await import('../../src/ui/layout/pages')
  const store = new PageStore()
  const route = { name: 'conversations' as const }
  const d = store.div(route)
  const list = document.createElement('div')
  let top = 0
  Object.defineProperty(list, 'scrollTop', { get: () => top, set: (v: number) => { top = v } })
  d.appendChild(list)
  let shown = true
  list.getClientRects = () => (shown ? [{}] : []) as unknown as DOMRectList
  top = 240
  list.dispatchEvent(new Event('scroll'))
  shown = false
  top = 0 // 隐藏时浏览器清零并发 scroll，不算数
  list.dispatchEvent(new Event('scroll'))
  shown = true
  const slot = (shown: boolean) => {
    const el = document.createElement('div')
    el.getClientRects = () => (shown ? [{}] : []) as unknown as DOMRectList
    document.body.appendChild(el)
    return el
  }
  const a = slot(true), b = slot(false)
  vi.useFakeTimers()
  store.attach(route, a)
  top = 0 // 摘下文档、挂回去，浏览器把滚动位置清零
  store.attach(route, b)
  store.flush()
  expect(top).toBe(0)
  expect(d.classList.contains('gkim-pagehost--moved')).toBe(true) // 搬家期间关滚动锚定
  b.getClientRects = () => [{}] as unknown as DOMRectList
  store.flush()
  expect(top).toBe(240)
  vi.advanceTimersByTime(1000)
  expect(d.classList.contains('gkim-pagehost--moved')).toBe(false) // 行高落定后恢复锚定
  vi.useRealTimers()
  top = 10
  store.flush()
  expect(top).toBe(10) // 补过一次就不再管
  a.remove(); b.remove()
})

test('抽屉中间有页出栈时，其余页不换槽位（槽位按路由做 key）', async () => {
  const { PageStore, PagesContext } = await import('../../src/ui/layout/pages')
  const { DrawerLayer } = await import('../../src/ui/layout/Layers')
  const store = new PageStore()
  const a = { name: 'userCard' as const, userId: 'u2' }
  const b = { name: 'chat' as const, target: { peer: 'u2' } }
  const c = { name: 'convSearch' as const, conversationId: 1, title: '林晓' }
  const ui = (stack: (typeof a | typeof b | typeof c)[]) => (
    <PagesContext.Provider value={store}><DrawerLayer stack={stack} back={() => {}} close={() => {}} /></PagesContext.Provider>
  )
  const { rerender } = render(ui([a, b, c]))
  const slot = store.div(c).parentElement
  expect(slot).not.toBeNull()
  rerender(ui([a, c]))
  expect(store.div(c).parentElement).toBe(slot)
})
