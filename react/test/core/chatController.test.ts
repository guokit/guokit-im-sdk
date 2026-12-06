import { describe, expect, it } from 'vitest'
import { ChatController } from '../../src/core/chatController'
import { FakeIm, conv, flush, msg } from './fakeIm'

const seqs = (c: ChatController) => c.getSnapshot().messages.map((m) => m.seq ?? m.clientMsgId)

describe('ChatController', () => {
  it('按 clientMsgId 合并、按 seq 排序，未确认的排最后；新消息标已读', async () => {
    const im = new FakeIm()
    im.convs = [conv({ id: 1 })]
    const pending = msg({ clientMsgId: 'p', isSelf: true, from: 'me', status: 'sending', createdAt: 9 })
    im.pages = [[msg({ clientMsgId: 'b', seq: 2 }), pending, msg({ clientMsgId: 'a', seq: 1 })]]
    const c = new ChatController(im.asIm(), { peer: 'bob' })
    await c.start()

    const s1 = c.getSnapshot()
    expect(c.getSnapshot()).toBe(s1) // 没变化时引用稳定
    expect(seqs(c)).toEqual([1, 2, 'p'])
    expect(s1.loading).toBe(false)
    expect(s1.hasMore).toBe(false)

    // 发送中的那条确认了：同一 clientMsgId 合并，不重复
    im.fire('messageUpdated', { ...pending, status: 'sent', seq: 3 })
    expect(seqs(c)).toEqual([1, 2, 3])

    const got: string[] = []
    c.onNewMessage((m) => got.push(m.clientMsgId))
    im.calls = []
    im.fire('newMessage', msg({ clientMsgId: 'd', seq: 4 }))
    expect(seqs(c)).toEqual([1, 2, 3, 4])
    expect(got).toEqual(['d'])
    expect(im.calls).toContain('markRead:1')

    // 别的会话的消息不进来
    im.fire('newMessage', msg({ clientMsgId: 'x', seq: 1, conversationId: 2, from: 'carol', to: 'me' }))
    expect(seqs(c)).toEqual([1, 2, 3, 4])
    c.dispose()
    expect(im.listenerCount('newMessage')).toBe(0)
  })

  it('loadMore 用最早一条已确认消息作 before', async () => {
    const im = new FakeIm()
    im.convs = [conv({ id: 1 })]
    const page = Array.from({ length: 30 }, (_, i) => msg({ clientMsgId: `m${i}`, seq: 5 + i }))
    im.pages = [[...page, msg({ clientMsgId: 'p', status: 'failed', isSelf: true, from: 'me', createdAt: 1 })], [msg({ clientMsgId: 'old', seq: 4 })]]
    const c = new ChatController(im.asIm(), { conversation: im.convs[0] })
    await c.start()
    expect(c.getSnapshot().hasMore).toBe(true)

    await c.loadMore()
    expect(im.messagesArgs[1].opts.before?.seq).toBe(5)
    expect(seqs(c)[0]).toBe(4)
    expect(c.getSnapshot().hasMore).toBe(false) // 不满一页
    expect(c.getSnapshot().loadingMore).toBe(false)
  })

  it('没有会话时显示 pendingTo，首条发送成功后接管会话并拉历史', async () => {
    const im = new FakeIm()
    const p = msg({ clientMsgId: 'p', conversationId: null, isSelf: true, from: 'me', to: 'bob', status: 'sending' })
    im.pending = [p]
    const c = new ChatController(im.asIm(), { peer: 'bob' })
    await c.start()
    expect(seqs(c)).toEqual(['p'])
    expect(c.getSnapshot().hasMore).toBe(false)
    expect(c.getSnapshot().conversation).toBeNull()

    // 发送成功：SDK 已建会话
    im.convs = [conv({ id: 9 })]
    im.pages = [[msg({ clientMsgId: 'p', conversationId: 9, seq: 1, isSelf: true, from: 'me' })]]
    im.fire('messageUpdated', { ...p, status: 'sent', conversationId: 9, seq: 1 })
    await flush()
    expect(c.getSnapshot().conversationId).toBe(9)
    expect(im.messagesArgs).toEqual([{ id: 9, opts: { limit: 30 } }])
    expect(seqs(c)).toEqual([1])
  })

  it('rejected 不重发，failed 走 SDK resend', async () => {
    const im = new FakeIm()
    const c = new ChatController(im.asIm(), { peer: 'bob' })
    await c.start()
    const rejected = msg({ clientMsgId: 'r', status: 'rejected', isSelf: true, from: 'me', conversationId: null })
    await expect(c.resend(rejected)).rejects.toThrow(TypeError)
    expect(im.calls).not.toContain('resend')

    const r = await c.resend({ ...rejected, status: 'failed' })
    expect(r.status).toBe('sent')
    expect(im.calls).toContain('resend')
  })

  it('上传进度：total 为 0 时是 null（不算百分比），到终态移除', async () => {
    const im = new FakeIm()
    const p = msg({ clientMsgId: 'p', conversationId: null, isSelf: true, from: 'me', to: 'bob', status: 'sending' })
    im.pending = [p]
    const c = new ChatController(im.asIm(), { peer: 'bob' })
    await c.start()
    im.fire('sendProgress', { clientMsgId: 'p', sent: 10, total: 0 })
    expect(c.getSnapshot().progress).toEqual({ p: null })
    im.fire('sendProgress', { clientMsgId: 'p', sent: 5, total: 10 })
    expect(c.getSnapshot().progress).toEqual({ p: 0.5 })
    im.fire('messageUpdated', { ...p, status: 'failed' })
    expect(c.getSnapshot().progress).toEqual({})
  })

  it('目标为空串时同步抛 TypeError', () => {
    const im = new FakeIm()
    expect(() => new ChatController(im.asIm(), { peer: '' })).toThrow(TypeError)
  })
})
