// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { GuokitImUi, ImChat } from '../../src'
import { at, convRaw, fail, flush, loggedInIm, ok } from '../helpers/fakeIm'

afterEach(cleanup)

const raw = (seq: number, type: string, content: object, from = '@cs') => ({
  id: seq, client_msg_id: `c${seq}`, conversation_id: 1, seq, from, type, content, created_at: at,
})
const state = (over: object) => ok({ status: 'none', session_id: 7, queue_position: 0, agents_online: true, leave_enabled: false, ...over })

/** 平台客服会话（对方 `@cs`、没昵称），已读位置在 2。 */
async function csIm(items: object[]) {
  const r = await loggedInIm([convRaw({ type: 'service', peer: { user_id: '@cs', nickname: '' }, max_seq: 2, read_seq: 2, peer_read_seq: 2 })])
  r.p.routes['GET /conversations/1/messages'] = () => ok({ items, has_more: false })
  r.p.routes['POST /conversations/1/read'] = () => ok({ read_seq: 2 })
  r.p.routes['GET /me'] = () => ok({ features: { read_receipt: true } })
  return r
}
const states = (p: { requests: { url: string }[] }) => p.requests.filter((r) => r.url.includes('/imcs/v1/state')).length

test('service 打开：标题「客服」、状态条「智能助手接待中」，点「转人工」按返回状态更新；客服会话不显示已读', async () => {
  const { im, p } = await csIm([raw(1, 'text', { text: '您好，我是智能助手' }), raw(2, 'text', { text: '订单没发货' }, 'u1')])
  p.routes['GET /state'] = () => state({ status: 'bot' })
  p.routes['POST /handoff'] = () => state({ status: 'queued', queue_position: 3 })
  render(<GuokitImUi im={im}><ImChat service="" /></GuokitImUi>)
  await act(flush)
  await act(flush)
  expect(screen.getByRole('heading').textContent).toBe('客服')
  expect(screen.getByText('智能助手接待中')).toBeTruthy()
  expect(screen.getByText('订单没发货')).toBeTruthy()
  expect(screen.queryByText('已读')).toBeNull()

  fireEvent.click(screen.getByRole('button', { name: '转人工' }))
  await act(flush)
  expect(p.requests.some((r) => r.method === 'POST' && r.url.endsWith('/imcs/v1/handoff'))).toBe(true)
  expect(screen.getByText('排队中，前面还有 2 位')).toBeTruthy()
  expect(screen.queryByRole('button', { name: '转人工' })).toBeNull()
  im.dispose()
})

test('留联系方式：参数不合法的 RangeError 显示在表单下方；提交成功关闭、提示已提交并刷新状态', async () => {
  const { im, p } = await csIm([])
  p.routes['GET /state'] = () => state({ status: 'queued', queue_position: 1, agents_online: false, leave_enabled: true })
  const bodies: unknown[] = []
  p.routes['POST /leave'] = (r) => { bodies.push(JSON.parse(r.body!)); return ok({ ticket_no: 'L001' }) }
  render(<GuokitImUi im={im}><ImChat service="" /></GuokitImUi>)
  await act(flush)
  await act(flush)
  expect(screen.getByText('暂无客服在线，可以先留下联系方式')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: '留联系方式' }))
  const dialog = screen.getByRole('dialog', { name: '留下联系方式' })
  expect(dialog).toBeTruthy()

  fireEvent.click(screen.getByRole('button', { name: '提交' }))
  await act(flush)
  expect(screen.getByRole('alert').textContent).toBe('电话与邮箱至少填一项')
  expect(bodies).toEqual([])

  fireEvent.change(screen.getByLabelText('手机号'), { target: { value: '13800000000' } })
  const before = states(p)
  fireEvent.click(screen.getByRole('button', { name: '提交' }))
  await act(flush)
  await act(flush)
  expect(bodies).toHaveLength(1)
  expect(screen.queryByRole('dialog', { name: '留下联系方式' })).toBeNull()
  expect(screen.getByText('已提交')).toBeTruthy()
  expect(states(p)).toBe(before + 1)
  im.dispose()
})

test('评价卡片：选 4 星提交后变已评价；服务端回 VALIDATION 也按已评价显示', async () => {
  const invite = (seq: number, sid: number) => raw(seq, 'custom', { data: { kind: 'imcs_rating', session_id: sid }, desc: '请对本次服务进行评价' })
  const { im, p } = await csIm([invite(1, 7), invite(2, 8)])
  p.routes['GET /state'] = () => state({})
  const rated: unknown[] = []
  p.routes['POST /sessions/7/rating'] = (r) => { rated.push(JSON.parse(r.body!)); return ok({}) }
  p.routes['POST /sessions/8/rating'] = () => fail('VALIDATION', '无法评价')
  render(<GuokitImUi im={im}><ImChat service="" /></GuokitImUi>)
  await act(flush)
  await act(flush)
  const [submit] = screen.getAllByRole('button', { name: '提交评价' }) as HTMLButtonElement[]
  expect(submit.disabled).toBe(true)
  fireEvent.click(screen.getAllByRole('radio', { name: '4 星 · 满意' })[0])
  expect(screen.getByText('4 星 · 满意')).toBeTruthy()
  fireEvent.click(submit)
  await act(flush)
  expect(rated).toEqual([{ rating: 4 }])
  expect(screen.getAllByText('已评价，感谢您的反馈')).toHaveLength(1)
  expect(screen.getAllByRole('button', { name: '提交评价' })).toHaveLength(1)

  // 另一场接待：服务端说无法评价，不知道几星，只显示已评价
  fireEvent.click(screen.getByRole('radio', { name: '5 星 · 非常满意' }))
  fireEvent.click(screen.getByRole('button', { name: '提交评价' }))
  await act(flush)
  expect(screen.getAllByText('已评价，感谢您的反馈')).toHaveLength(2)
  expect(screen.queryByText('5 星 · 非常满意')).toBeNull()
  im.dispose()
})

test('service 与 peer 同传抛 TypeError', async () => {
  const { im } = await loggedInIm()
  const err = vi.spyOn(console, 'error').mockImplementation(() => {})
  expect(() => render(<GuokitImUi im={im}><ImChat service="" peer="u2" /></GuokitImUi>)).toThrow(TypeError)
  err.mockRestore()
  im.dispose()
})
