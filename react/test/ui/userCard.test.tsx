// @vitest-environment jsdom
// 个人名片（spec 2026-12-06 §5，S9）：气泡点开加好友带来源、「+」发名片、客服无入口、隐私开关、申请列表推荐人。
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import { GuokitImUi, ImChat, ImPrivacy } from '../../src'
import { ImNewFriends } from '../../src/ui/contacts'
import { at, convRaw, fail, flush, loggedInIm, mockResizeObserver, ok, type FakePlatform } from '../helpers/fakeIm'

afterEach(cleanup)

const bodyOf = (p: FakePlatform, method: string, path: string) =>
  JSON.parse(p.requests.find((r) => r.method === method && r.url.includes(path))!.body!)

async function chat(convs: object[], items: object[] = []) {
  const r = await loggedInIm(convs)
  r.p.routes['GET /conversations/1/messages'] = () => ok({ items, has_more: false })
  r.p.routes['GET /me'] = () => ok({ features: { file_max_mb: 10 } })
  r.p.routes['GET /friends'] = () => ok({ items: [], next_cursor: '' })
  r.p.routes['GET /friend-groups'] = () => ok({ items: [] })
  return r
}

test('名片气泡：头像昵称与「个人名片」；点开陌生人资料卡，加好友带 card_message_id', async () => {
  const card = { id: 11, conversation_id: 1, seq: 1, from: 'u2', type: 'user_card', content: { user_id: 'u9', nickname: '冯雪', avatar_url: '' }, client_msg_id: 'c11', created_at: at }
  const { im, p } = await chat([convRaw({ max_seq: 1 })], [card])
  p.routes['POST /friends'] = () => ok({ status: 'pending', request_id: 9 })
  render(<GuokitImUi im={im}><ImChat conversation={im.conversations()[0]} /></GuokitImUi>)
  for (let i = 0; i < 3; i++) await act(flush)
  fireEvent.click(screen.getByRole('button', { name: '个人名片 冯雪' }))
  await act(flush)
  expect(screen.getByText('还不是好友')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: '发送申请' }))
  await act(flush)
  expect(bodyOf(p, 'POST', '/friends')).toEqual({ target: 'u9', source: 'card', card_message_id: 11 })
  im.dispose()
})

test('「+」→ 个人名片 → 选「我自己」：发出 user_card', async () => {
  const { im, p } = await chat([convRaw({ max_seq: 0 })])
  const sent: any[] = []
  p.routes['POST /messages'] = (r) => {
    const b = JSON.parse(r.body!)
    sent.push(b)
    return ok({ id: 1, conversation_id: 1, seq: 1, from: 'u1', type: b.type, content: { ...b.content, nickname: '小明' }, client_msg_id: b.client_msg_id, created_at: at })
  }
  render(<GuokitImUi im={im} me={{ nickname: '小明' }}><ImChat conversation={im.conversations()[0]} /></GuokitImUi>)
  for (let i = 0; i < 2; i++) await act(flush)
  fireEvent.click(screen.getByRole('button', { name: '更多' }))
  fireEvent.click(screen.getByRole('menuitem', { name: '个人名片' }))
  await act(flush)
  expect(screen.getByRole('dialog', { name: '选择好友' })).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: /我自己/ }))
  for (let i = 0; i < 3; i++) await act(flush)
  expect(screen.queryByRole('dialog', { name: '选择好友' })).toBeNull()
  expect(sent.map((b) => [b.type, b.content])).toEqual([['user_card', { user_id: 'u1' }]])
  expect(screen.getByRole('button', { name: '个人名片 小明' })).toBeTruthy()
  im.dispose()
})

test('客服会话：宽屏没有「+」，窄屏面板里没有「个人名片」', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await chat([convRaw({ type: 'service', peer: { user_id: '@cs', nickname: '' }, max_seq: 0 })])
  p.routes['GET /state'] = () => ok({ status: 'bot' })
  render(<GuokitImUi im={im}><ImChat service="" /></GuokitImUi>)
  for (let i = 0; i < 2; i++) await act(flush)
  expect(screen.queryByRole('button', { name: '更多' })).toBeNull()
  act(() => setWidth(390))
  fireEvent.click(screen.getByRole('button', { name: '更多' }))
  expect(screen.getByRole('button', { name: '文件' })).toBeTruthy()
  expect(screen.queryByRole('button', { name: '个人名片' })).toBeNull()
  im.dispose()
})

test('隐私页「允许通过名片添加我」：读 features，切换即写，失败回滚', async () => {
  const { im, p } = await loggedInIm()
  p.routes['GET /me'] = () => ok({ features: { add_policy: 0, add_by_card: true } })
  p.routes['GET /blocks'] = () => ok({ items: [], has_more: false })
  p.routes['PUT /me/friend-settings'] = () => ok({})
  render(<GuokitImUi im={im}><ImPrivacy /></GuokitImUi>)
  await act(flush)
  const sw = () => screen.getByRole('switch', { name: '允许通过名片添加我' })
  expect(sw().getAttribute('aria-checked')).toBe('true')
  fireEvent.click(sw())
  await act(flush)
  expect(bodyOf(p, 'PUT', '/me/friend-settings')).toEqual({ add_by_card: false })
  expect(sw().getAttribute('aria-checked')).toBe('false')
  p.routes['PUT /me/friend-settings'] = () => fail('IM_RATE_LIMITED', '操作太频繁')
  fireEvent.click(sw())
  await act(flush)
  expect(sw().getAttribute('aria-checked')).toBe('false')
  expect(screen.getByText('操作太频繁')).toBeTruthy()
  im.dispose()
})

test('新的朋友：收到的有推荐人时显示「通过 X 的名片」，发出的不显示', async () => {
  const { im, p } = await loggedInIm()
  const req = { request_id: 1, user_id: 'u9', nickname: '冯雪', message: '你好', status: 'pending', created_at: at, updated_at: at, source: 'card', referrer: { user_id: 'u2', nickname: '王磊' } }
  p.routes['GET /friend-requests'] = () => ok({ items: [req], next_cursor: '' })
  render(<GuokitImUi im={im}><ImNewFriends /></GuokitImUi>)
  await act(flush)
  const vias = screen.getAllByText('通过 王磊 的名片', { exact: true })
  expect(vias).toHaveLength(1)
  expect(vias[0].closest('[role="tabpanel"]')!.getAttribute('aria-label')).toBe('收到的')
  im.dispose()
})
