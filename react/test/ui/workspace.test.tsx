// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { GuokitImUi, ImWorkspace, useImNavigator } from '../../src'
import { convRaw, flush, loggedInIm, mockResizeObserver, ok } from '../helpers/fakeIm'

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
