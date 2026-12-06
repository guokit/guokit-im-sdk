// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, beforeAll, expect, test, vi } from 'vitest'
import { GuokitImUi, ImChat } from '../../src'
import { at, convRaw, fail, flush, loggedInIm, ok } from '../helpers/fakeIm'

// jsdom 解不了视频，读元信息直接给值。
vi.mock('../../src/core/media', async (orig) => ({
  ...(await orig<typeof import('../../src/core/media')>()),
  readVideoMeta: async () => ({ durationMs: 3000, width: 320, height: 180 }),
}))

afterEach(cleanup)
beforeAll(() => {
  globalThis.URL.createObjectURL ??= () => 'blob:x'
  globalThis.URL.revokeObjectURL ??= () => {}
})

async function setup(post: (b: any) => ReturnType<typeof ok>) {
  const { im, p } = await loggedInIm([convRaw({ max_seq: 0 })])
  p.routes['GET /conversations/1/messages'] = () => ok({ items: [], has_more: false })
  p.routes['GET /me'] = () => ok({ features: { recall_minutes: 2, file_max_mb: 10, video_max_mb: 10 } })
  const types: string[] = []
  p.routes['POST /messages'] = (r) => { const b = JSON.parse(r.body!); types.push(b.type); return post(b) }
  render(<GuokitImUi im={im}><ImChat conversation={im.conversations()[0]} /></GuokitImUi>)
  await act(flush)
  await act(flush)
  return { im, p, types }
}

const echo = (b: any) => ok({ id: 1, conversation_id: 1, seq: 1, from: 'u1', type: b.type, content: b.content, client_msg_id: b.client_msg_id, created_at: at })

test('粘贴进附件条，按 MIME 白名单分流：png 发图、mp4 发视频、svg 发文件；可逐个移除', async () => {
  const { im, types } = await setup(echo)
  const box = screen.getByPlaceholderText('发消息…')
  const files = [
    new File(['a'], 'a.png', { type: 'image/png' }),
    new File(['b'], 'b.mp4', { type: 'video/mp4' }),
    new File(['c'], 'c.svg', { type: 'image/svg+xml' }),
    new File(['d'], 'd.txt', { type: 'text/plain' }),
  ]
  fireEvent.paste(box, { clipboardData: { files } })
  expect(screen.getAllByRole('button', { name: /移除/ })).toHaveLength(4)
  fireEvent.click(screen.getByRole('button', { name: '移除 d.txt' }))
  fireEvent.keyDown(box, { key: 'Enter' })
  for (let i = 0; i < 6; i++) await act(flush)
  expect(types).toEqual(['image', 'video', 'file'])
  im.dispose()
})

test('被拒收的消息只提示原因、不给重发', async () => {
  const { im, types } = await setup(() => fail('IM_BLOCKED', '对方已把你加入黑名单'))
  const box = screen.getByPlaceholderText('发消息…')
  fireEvent.change(box, { target: { value: '在吗' } })
  fireEvent.keyDown(box, { key: 'Enter' })
  for (let i = 0; i < 3; i++) await act(flush)
  fireEvent.click(screen.getByRole('button', { name: '消息未能发出' }))
  await act(flush)
  expect(types).toEqual(['text'])
  expect(screen.getAllByText('对方已把你加入黑名单').length).toBeGreaterThan(0)
  im.dispose()
})
