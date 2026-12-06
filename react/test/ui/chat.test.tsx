// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, beforeAll, expect, test, vi } from 'vitest'
import { GuokitImUi, ImChat, ImConversationList } from '../../src'
import { at, convRaw, flush, loggedInIm, ok } from '../helpers/fakeIm'

afterEach(cleanup)
beforeAll(() => {
  // jsdom 没有这两个。
  globalThis.URL.createObjectURL ??= () => 'blob:x'
  globalThis.URL.revokeObjectURL ??= () => {}
})

const raw = (seq: number, type: string, content: object, from = 'u2') => ({
  id: seq, client_msg_id: `c${seq}`, conversation_id: 1, seq, from, type, content, created_at: at,
})

test('会话列表：未读角标 99+、免打扰小红点、点会话走 onOpenConversation', async () => {
  const { im } = await loggedInIm([
    convRaw({ conversation_id: 1, max_seq: 150, peer: { user_id: 'u2', nickname: '林晓' } }),
    convRaw({ conversation_id: 2, max_seq: 5, muted: true, peer: { user_id: 'u3', nickname: '陈思' } }),
  ])
  const onOpenConversation = vi.fn()
  const { container } = render(<GuokitImUi im={im} callbacks={{ onOpenConversation }}><ImConversationList /></GuokitImUi>)
  await act(flush)
  expect(screen.getByText('99+')).toBeTruthy()
  expect(container.querySelector('.gkim-badge--dot')).not.toBeNull()
  fireEvent.click(screen.getByRole('button', { name: /林晓/ }))
  expect(onOpenConversation).toHaveBeenCalledWith({ peerId: 'u2', groupId: null, conversationId: 1, to: 'u2' }, expect.objectContaining({ conversation: expect.anything() }))
  im.dispose()
})

test('聊天页：每种气泡各一条，按 peerReadSeq 显示已读 / 未读，Enter 发送、组字中不发', async () => {
  const { im, p } = await loggedInIm([convRaw({ max_seq: 9, read_seq: 9, peer_read_seq: 8 })])
  p.routes['GET /conversations/1/messages'] = () => ok({
    items: [
      raw(1, 'text', { text: '你好' }),
      raw(2, 'image', { attachment_id: 1, width: 100, height: 50 }),
      raw(3, 'file', { attachment_id: 2, name: '行程单.xlsx', size: 2048 }),
      raw(4, 'voice', { attachment_id: 3, duration: 5 }),
      raw(5, 'video', { attachment_id: 4, duration: 65, width: 320, height: 180, size: 1 }),
      raw(6, 'location', { lat: 1, lng: 2, name: '人民广场', address: '黄浦区' }),
      raw(7, 'custom', { data: { im_card: { title: '订单 20261128', kind: 'order' } }, desc: '订单' }),
      raw(8, 'text', { text: '已读的' }, 'u1'),
      raw(9, 'text', { text: '未读的' }, 'u1'),
    ],
    has_more: false,
  })
  p.routes['POST /conversations/1/read'] = () => ok({ read_seq: 9 })
  p.routes['GET /me'] = () => ok({ features: { recall_minutes: 2, read_receipt: true } })
  p.routes['POST /attachments/url'] = () => ok({ url: 'https://x/1' })
  const sent: string[] = []
  p.routes['POST /messages'] = (r) => {
    const b = JSON.parse(r.body!)
    sent.push(b.content.text)
    return ok({ id: 10, conversation_id: 1, seq: 10, from: 'u1', type: b.type, content: b.content, client_msg_id: b.client_msg_id, created_at: at })
  }
  const conv = im.conversations()[0]
  render(<GuokitImUi im={im}><ImChat conversation={conv} /></GuokitImUi>)
  await act(flush)
  await act(flush)
  expect(screen.getByText('你好')).toBeTruthy()
  expect(screen.getByText('行程单.xlsx')).toBeTruthy()
  expect(screen.getByRole('button', { name: /\[语音\]/ })).toBeTruthy()
  expect(screen.getByText('1:05')).toBeTruthy()
  expect(screen.getByText('人民广场')).toBeTruthy()
  expect(screen.getByText('订单 20261128')).toBeTruthy()
  expect(screen.getByText('已读')).toBeTruthy()
  expect(screen.getByText('未读')).toBeTruthy()

  const box = screen.getByPlaceholderText('发消息…')
  fireEvent.change(box, { target: { value: '组字中' } })
  fireEvent.keyDown(box, { key: 'Enter', isComposing: true })
  fireEvent.change(box, { target: { value: '发出去' } })
  fireEvent.keyDown(box, { key: 'Enter', shiftKey: true })
  expect(sent).toEqual([])
  fireEvent.keyDown(box, { key: 'Enter' })
  await act(flush)
  expect(sent).toEqual(['发出去'])
  im.dispose()
})

test('错误入参：<ImChat peer="" /> 抛错', async () => {
  vi.spyOn(console, 'error').mockImplementation(() => {})
  const { im } = await loggedInIm()
  expect(() => render(<GuokitImUi im={im}><ImChat peer="" /></GuokitImUi>)).toThrow(/peer/)
  im.dispose()
})
