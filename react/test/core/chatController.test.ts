import { describe, expect, it } from 'vitest'
import type { ImMessage } from '@guokit-dev/im'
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

describe('ChatController 锚点模式', () => {
  type Opts = { before?: ImMessage | null; after?: ImMessage | null; limit?: number }
  const page = (from: number, n: number) => Array.from({ length: n }, (_, i) => msg({ clientMsgId: `m${from + i}`, seq: from + i }))
  const anchor = msg({ clientMsgId: 'm100', seq: 100 })
  /** messages() 按「before / after / latest」分别排队应答；每次调用先记下参数，应答可以是挂起的 Promise。 */
  function setup(replies: Record<'before' | 'after' | 'latest', (() => Promise<ImMessage[]>)[]>) {
    const im = new FakeIm()
    im.convs = [conv({ id: 1 })]
    const calls: string[] = []
    im.messages = (_id: number, o: Opts = {}) => {
      const kind = o.before ? 'before' : o.after ? 'after' : 'latest'
      calls.push(`${kind}:${(o.before ?? o.after)?.seq ?? ''}`)
      const r = replies[kind].shift()
      return r ? r() : Promise.resolve([])
    }
    const c = new ChatController(im.asIm(), { anchor })
    return { im, c, calls }
  }
  const later = <T,>() => {
    let resolve!: (v: T) => void
    let reject!: (e: unknown) => void
    const p = new Promise<T>((a, b) => { resolve = a; reject = b })
    return { p, resolve, reject }
  }

  it('进场并发取前后各一页并合并；守卫：新消息不进列表只记红点、不标已读，更新只认已有的', async () => {
    const before = later<ImMessage[]>()
    const { im, c, calls } = setup({ before: [() => before.p], after: [async () => page(101, 5)], latest: [] })
    const started = c.start()
    await flush()
    expect(calls).toEqual(['before:100', 'after:100']) // 两路同时发出
    before.resolve(page(70, 30))
    await started

    const s = c.getSnapshot()
    expect(s.anchor).toBe(anchor)
    expect(s.messages.length).toBe(36)
    expect(s.hasMore).toBe(true)
    expect(s.hasNewer).toBe(false)
    expect(im.calls.filter((x) => x.startsWith('markRead'))).toEqual([])

    const got: string[] = []
    c.onNewMessage((m) => got.push(m.clientMsgId))
    im.fire('newMessage', msg({ clientMsgId: 'n', seq: 200 }))
    im.fire('messageUpdated', msg({ clientMsgId: 'x', seq: 201 }))
    im.fire('messageUpdated', { ...anchor, isRecalled: true })
    expect(c.getSnapshot().messages.length).toBe(36)
    expect(c.getSnapshot().messages.find((m) => m.seq === 100)?.isRecalled).toBe(true)
    expect(c.getSnapshot().newerSuppressed).toBe(true)
    expect(got).toEqual(['n']) // 不进列表但仍回调（客服状态条靠它刷新）
    expect(im.calls.filter((x) => x.startsWith('markRead'))).toEqual([])
  })

  it('回到最新：在途的 loadMore 结果按轮次丢弃，退出锚点模式并标已读；失败留在锚点模式', async () => {
    const more = later<ImMessage[]>()
    const { im, c, calls } = setup({
      before: [async () => page(70, 30), () => more.p],
      after: [async () => page(101, 30)],
      latest: [() => Promise.reject(new Error('离线')), async () => page(300, 30)],
    })
    await c.start()
    expect(c.getSnapshot().hasNewer).toBe(true)
    void c.loadMore()
    expect(c.getSnapshot().loadingMore).toBe(true)

    // 第一次失败：列表复原
    expect(await c.backToLatest()).toBe(false)
    expect(c.getSnapshot().anchor).toBe(anchor)
    expect(c.getSnapshot().messages.length).toBe(61)

    // 第二次成功，之后旧的 loadMore 才回来
    expect(await c.backToLatest()).toBe(true)
    more.resolve(page(40, 30))
    await flush()
    const s = c.getSnapshot()
    expect(s.anchor).toBeNull()
    expect(s.messages.map((m) => m.seq)).toEqual(page(300, 30).map((m) => m.seq))
    expect(s.loading || s.loadingMore || s.hasNewer || s.newerSuppressed).toBe(false)
    expect(im.calls).toContain('markRead:1')
    expect(calls.at(-1)).toBe('latest:')
  })

  it('loadNewer 用最后一条已确认消息作 after，拉到不满一页后自然退出：并入未确认消息、标已读', async () => {
    const { im, c, calls } = setup({
      before: [async () => []],
      after: [async () => page(101, 30), async () => page(131, 3)],
      latest: [],
    })
    await c.start()
    expect(c.getSnapshot().hasMore).toBe(false) // before 页为空
    await c.loadNewer()
    expect(calls.at(-1)).toBe('after:130')
    expect(c.getSnapshot().hasNewer).toBe(false)

    im.pending = [msg({ clientMsgId: 'p', isSelf: true, from: 'me', status: 'failed', createdAt: 1 })]
    await c.settleAtLatest()
    expect(c.getSnapshot().anchor).toBeNull()
    expect(c.getSnapshot().messages.at(-1)?.clientMsgId).toBe('p')
    expect(im.calls).toContain('markRead:1')
  })

  it('任一路失败退回最新一页；推不出对方的锚点同步抛 TypeError', async () => {
    const { c } = setup({ before: [async () => []], after: [() => Promise.reject(new Error('x'))], latest: [async () => page(1, 3)] })
    await c.start()
    expect(c.getSnapshot().anchor).toBeNull()
    expect(c.getSnapshot().messages.length).toBe(3)

    const im = new FakeIm()
    const mine = msg({ clientMsgId: 's', seq: 5, isSelf: true, from: 'me' })
    expect(() => new ChatController(im.asIm(), { anchor: mine })).toThrow(TypeError)
    expect(new ChatController(im.asIm(), { anchor: mine, conversation: conv({ id: 1 }) }).peerId).toBe('bob')
  })
  it('客服会话判定：有会话看 type，没有会话看对方 id；客服会话 peerReadSeq 为 null', async () => {
    const im = new FakeIm()
    expect(new ChatController(im.asIm(), { peer: '@cs:shop' }).serviceId).toBe('shop')
    expect(new ChatController(im.asIm(), { peer: 'bob' }).serviceId).toBeNull()
    const cs = conv({ id: 1, type: 'service', serviceId: '', peerReadSeq: 5, peer: { userId: '@cs', nickname: '', avatarUrl: '', remark: '' } })
    const c = new ChatController(im.asIm(), { conversation: cs })
    expect(c.getSnapshot().serviceId).toBe('')
    expect(c.getSnapshot().peerReadSeq).toBeNull()
  })
})
