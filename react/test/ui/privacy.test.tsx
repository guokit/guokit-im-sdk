// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import { GuokitImUi, ImWorkspace } from '../../src'
import { fail, flush, loggedInIm, mockResizeObserver, ok } from '../helpers/fakeIm'
import { initialNav, navReducer, type ImRoute, type NavState } from '../../src/ui/navigator'

afterEach(cleanup)

test('宽屏隐私页：读出加好友方式、切换即保存（失败回滚）；黑名单同页列出，移出即 unblock', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await loggedInIm()
  p.routes['GET /me'] = () => ok({ features: { add_policy: 0 } })
  p.routes['GET /blocks'] = () => ok({ items: [
    { user_id: 'u3', created_at: '2026-11-30 10:00:00', nickname: '推广小号' },
    { user_id: 'u_8891', created_at: '2026-10-18 10:00:00' },
  ], has_more: false })
  p.routes['PUT /me/friend-settings'] = () => ok({})
  p.routes['DELETE /blocks/u3'] = () => ok({})
  render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(1280))
  fireEvent.click(screen.getByRole('button', { name: '隐私' }))
  await act(async () => { await flush() })
  const radios = screen.getAllByRole<HTMLInputElement>('radio')
  expect(radios.map((r) => r.checked)).toEqual([true, false, false])
  fireEvent.click(radios[2])
  await act(async () => { await flush() })
  expect(JSON.parse(p.requests.find((r) => r.method === 'PUT')!.body!)).toEqual({ add_policy: 2 })
  p.routes['PUT /me/friend-settings'] = () => fail('IM_RATE_LIMITED')
  fireEvent.click(radios[1])
  await act(async () => { await flush() })
  expect(screen.getAllByRole<HTMLInputElement>('radio').map((r) => r.checked)).toEqual([false, false, true])
  expect(screen.getByText('用户 u_8891')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: '移出 推广小号' }))
  await act(async () => { await flush() })
  expect(screen.queryByText('推广小号')).toBeNull()
  im.dispose()
})

test('离开隐私 / 黑名单：切任何标签都清掉主区；同一标签再点保留主区里的会话', () => {
  const open = (st: NavState, route: ImRoute) => navReducer(st, { type: 'open', route })
  let st = open(initialNav, { name: 'privacy' })
  expect(open(st, { name: 'conversations' }).main).toBeNull()
  st = open(open(initialNav, { name: 'contacts' }), { name: 'blocklist' })
  expect(open(st, { name: 'contacts' }).main).toBeNull()
  st = open(initialNav, { name: 'chat', target: { peer: 'u2' } })
  expect(open(st, { name: 'conversations' }).main?.name).toBe('chat')
  expect(open(st, { name: 'contacts' }).main).toBeNull()
})
