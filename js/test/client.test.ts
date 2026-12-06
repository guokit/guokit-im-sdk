import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { GuokitIm, type ImEvents } from '../src/client.js'
import { ImKickedOutError } from '../src/errors.js'
import type { Realtime, RealtimeFactory, RealtimeHooks } from '../src/realtime.js'
import { fail, FakePlatform, flush, MemoryStorage, ok, token } from './fakes.js'

class FakeRt implements Realtime {
  tokens: string[] = []
  events: string[] = []
  closed = false
  constructor(public hooks: RealtimeHooks, private bad: () => boolean) {}
  connect(t: string) {
    this.tokens.push(t)
    if (this.bad()) this.hooks.onDisconnected(3500)
    else this.hooks.onConnected()
  }
  network(e: string) {
    this.events.push(e)
  }
  close() {
    this.closed = true
  }
}

let p: FakePlatform, im: GuokitIm, rts: FakeRt[], bad: boolean, provider: () => any, seen: [keyof ImEvents, any][]
const at = '2026-11-20 10:00:00'
const convRaw = (over: object = {}) => ({
  conversation_id: 1, type: 'c2c', peer: { user_id: 'u2' }, last_message: null, max_seq: 0, read_seq: 0, last_msg_at: at, ...over,
})
const of = (e: keyof ImEvents) => seen.filter(x => x[0] === e).map(x => x[1])

class TestIm extends GuokitIm {
  protected realtimeFactory: RealtimeFactory = (_url, _p, hooks) => {
    const rt = new FakeRt(hooks, () => bad)
    rts.push(rt)
    return rt
  }
}

beforeEach(() => {
  vi.spyOn(console, 'warn').mockImplementation(() => {})
  p = new FakePlatform()
  const empty = () => ok({ items: [], next_cursor: '', has_more: false })
  p.routes = {
    'GET /conversations': () => ok({ items: [convRaw({ max_seq: 3 })], next_cursor: '' }),
    'GET /conversations/changes': empty,
    'GET /recalls': empty,
  }
  rts = []
  bad = false
  seen = []
  let n = 0
  provider = () => token(`t${++n}`)
  im = new TestIm({ baseUrl: 'https://im.test/', tokenProvider: () => provider(), platform: p })
  for (const e of ['newMessage', 'messageUpdated', 'conversations', 'totalUnread', 'connection', 'kickedOut', 'typing'] as const) {
    im.on(e, v => seen.push([e, v]))
  }
})
afterEach(() => {
  im.dispose()
  vi.restoreAllMocks()
})

test('登录：推初值、连上后对账；登出总未读归零、监听退订', async () => {
  await im.login('u1')
  await flush()
  expect(of('connection')).toEqual(['connecting', 'connected'])
  expect(of('totalUnread')).toEqual([0, 3])
  expect([im.currentUserId, im.conversations()[0].unread]).toEqual(['u1', 3])
  im.logout()
  await flush()
  expect(of('totalUnread')).toEqual([0, 3, 0])
  expect([rts[0].closed, p.visibility.length, p.network.length, im.currentUserId]).toEqual([true, 0, 0, null])
  expect(() => im.conversations()).toThrow('未登录')
})

test('3500 换令牌重连 2 次后停，清掉坏令牌；再 login 会重新取', async () => {
  bad = true
  await im.login('u1')
  await flush()
  expect(rts[0].tokens).toEqual(['t1', 't2', 't3'])
  expect(im.connectionState).toBe('disconnected')
  bad = false
  await im.login('u1')
  expect([rts[0].tokens[3], im.connectionState]).toEqual(['t4', 'connected'])
})

test('3503 与 tokenProvider 抛 ImKickedOutError：先断开再发 kickedOut，不再重连', async () => {
  await im.login('u1')
  rts[0].hooks.onDisconnected(3503)
  expect(rts[0].closed).toBe(true)
  await flush()
  p.network[0]({ online: true })
  expect([of('kickedOut').length, rts.length, im.connectionState]).toEqual([1, 1, 'disconnected'])
  provider = () => { throw new ImKickedOutError() }
  await im.login('u2')
  await flush()
  expect(of('kickedOut').length).toBe(2)
})

test('kickedOut 监听器里登出再登录别的账号，不影响新会话', async () => {
  im.on('kickedOut', () => {
    im.logout()
    void im.login('u2')
  })
  await im.login('u1')
  rts[0].hooks.onDisconnected(3503)
  await flush()
  expect([im.currentUserId, im.connectionState, rts[1].closed]).toEqual(['u2', 'connected', false])
})

test('换号：旧账号在途的结果不进新账号', async () => {
  await im.login('u1')
  await flush()
  let reply!: (r: any) => void
  p.routes['GET /conversations/1/messages'] = () => new Promise(r => (reply = r))
  const loading = im.messages(1)
  await flush()
  p.routes['GET /conversations'] = () => ok({ items: [], next_cursor: '' })
  await im.login('u2')
  reply(ok({ items: [], has_more: false }))
  await expect(loading).rejects.toThrow('已登出')
  rts[0].hooks.onPublication({ event: 'read_all' })
  rts[0].hooks.onDisconnected(3503)
  await flush()
  expect([im.currentUserId, im.connectionState, im.conversations()]).toEqual(['u2', 'connected', []])
})

test('前后台：离开 10 秒以上丢连接重连，不足只补对账；浏览器不丢', async () => {
  await im.login('u1')
  await flush()
  const now = vi.spyOn(Date, 'now')
  const leave = (ms: number) => {
    now.mockReturnValue(1e12)
    p.visibility[0](false)
    now.mockReturnValue(1e12 + ms)
    p.visibility[0](true)
  }
  leave(3000)
  expect(rts[0].events).toEqual(['online'])
  leave(60_000)
  expect(rts[0].events).toEqual(['online', 'offline', 'online'])
  p.network[0]({ online: true, switched: true })
  expect(rts[0].events.slice(3)).toEqual(['offline', 'online'])
  rts[0].hooks.onConnecting() // 回来时已在重连：不再丢一次
  leave(60_000)
  expect(rts[0].events.slice(5)).toEqual(['online'])
  rts[0].hooks.onConnected()
  p.suspends = false
  leave(60_000)
  expect(rts[0].events.slice(6)).toEqual(['online'])
})

test('取令牌失败报 disconnected，恢复网络时自动再连', async () => {
  const good = provider
  provider = () => { throw new Error('断网') }
  await im.login('u1')
  expect(im.connectionState).toBe('disconnected')
  provider = good
  p.network[0]({ online: true })
  await flush()
  expect(im.connectionState).toBe('connected')
})

test('清空过的会话打开后是空页：断线期间的消息照样补', async () => {
  p.routes['GET /conversations'] = () => ok({ items: [convRaw({ max_seq: 5, read_seq: 5, clear_seq: 5 })], next_cursor: '' })
  await im.login('u1')
  await flush()
  const raw = (seq: number) => ({ id: seq, conversation_id: 1, seq, from: 'u2', type: 'text', content: { text: 'x' }, client_msg_id: 'c' + seq, created_at: at })
  p.routes['GET /conversations/1/messages'] = () => ok({ items: [], has_more: false })
  expect(await im.messages(1)).toEqual([])
  p.routes['GET /conversations'] = () => ok({ items: [convRaw({ max_seq: 7, read_seq: 5, clear_seq: 5 })], next_cursor: '' })
  p.routes['GET /conversations/1/messages'] = () => ok({ items: [raw(6), raw(7)], has_more: false })
  rts[0].hooks.onConnected()
  await flush()
  expect(of('newMessage').map(m => m.seq)).toEqual([6, 7])
})

test('搜消息：本人发的按本地会话对方推 to，本地没有的会话为 null；结果不进本地消息库；服务端拒绝走 rejects', async () => {
  await im.login('u1')
  await flush()
  const raw = (id: number, conv: number, from: string) => ({
    id, conversation_id: conv, seq: id, from, type: 'text', content: { text: 'Hello' }, client_msg_id: 'c' + id, created_at: at,
  })
  p.routes['GET /messages/search'] = () => ok({
    items: [{ conversation_id: 1, message: raw(12, 1, 'u1') }, { conversation_id: 9, message: raw(11, 9, 'u3') }], next_cursor: 'aToxMQ',
  })
  const r = await im.searchMessages('hello 你', { limit: 2 })
  expect(r.nextCursor).toBe('aToxMQ')
  expect(r.items.map(it => [it.conversation?.id ?? null, it.message.id, it.message.to])).toEqual([[1, 12, 'u2'], [null, 11, 'u1']])
  expect(p.requests[p.requests.length - 1].url).toContain('/messages/search?keyword=hello%20%E4%BD%A0&limit=2')
  expect((im as any).s.store.messageById(12)).toBeNull()
  p.routes['GET /messages/search'] = () => fail('VALIDATION', 400)
  await expect(im.searchMessages(' ')).rejects.toMatchObject({ code: 'VALIDATION' })
})

test('正在输入：显示后到期收起', async () => {
  await im.login('u1')
  rts[0].hooks.onPublication({ event: 'typing', conversation_id: 1, from: 'u2', expires_in: 0.01 })
  await new Promise(r => setTimeout(r, 30))
  expect(of('typing').map(t => t.active)).toEqual([true, false])
})

test('一键清未读后打开会话仍上报一次已读', async () => {
  await im.login('u1')
  await flush()
  p.routes['POST /conversations/read-all'] = () => ok({ updated: 1 })
  p.routes['POST /conversations/1/read'] = () => ok({ read_seq: 3, unread: 0 })
  await im.markAllRead()
  await im.markRead(1)
  await im.markRead(1)
  expect(p.requests.filter(r => r.url.endsWith('/conversations/1/read'))).toHaveLength(1)
})

test('参数错误同步抛，服务端拒绝走 rejects', async () => {
  expect(() => new GuokitIm({ baseUrl: 'im.test', tokenProvider: provider, platform: p })).toThrow(TypeError)
  expect(() => new GuokitIm({ baseUrl: 'https://im.test', tokenProvider: provider })).toThrow('uniPlatform')
  await im.login('u1')
  expect(() => im.rateCs(1, 6)).toThrow(RangeError)
  expect(() => im.leaveCs({ name: '张三' })).toThrow('至少填一项')
  expect(() => im.leaveCs({ email: '长'.repeat(41) })).toThrow('120 字节')
  p.routes['POST /handoff'] = () => fail('VALIDATION', 400)
  await expect(im.handoffCs()).rejects.toMatchObject({ code: 'VALIDATION' })
})

test('好友：调过 friends() 才对账、回写会话备注；friend_changed 推送更新缓存与备注；旧服务端没有 /friends 不影响会话', async () => {
  const friendsSeen: any[] = []
  im.on('friendsChanged', v => friendsSeen.push(v))
  let friendCalls = 0
  p.routes['GET /friends'] = () => {
    friendCalls++
    return ok({ items: [{ user_id: 'u2', nickname: '乙', remark: '老乙', group_ids: [3], mutual: true, created_at: at }], next_cursor: '' })
  }
  await im.login('u1')
  await flush()
  expect(friendCalls).toBe(0) // 没调过 friends() 不拉
  expect(im.friends()).toEqual([])
  await flush()
  expect(friendCalls).toBe(1)
  expect(im.friend('u2')?.remark).toBe('老乙')
  expect(im.conversations()[0].peer?.remark).toBe('老乙')
  expect(friendsSeen[friendsSeen.length - 1].map((f: any) => f.userId)).toEqual(['u2'])

  rts[0].hooks.onPublication({ event: 'friend_changed', action: 'removed', friend: { user_id: 'u2' } })
  await flush()
  expect(im.friend('u2')).toBeNull()
  expect(im.conversations()[0].peer?.remark).toBe('')

  delete p.routes['GET /friends'] // 旧服务端：404
  rts[0].hooks.onConnected()
  await flush()
  expect(im.conversations().length).toBe(1)
})

test('名片加好友：cardMessageId 透传、非正整数同步抛；friend_request 推送带推荐人', async () => {
  const reqs: any[] = []
  im.on('friendRequest', v => reqs.push(v))
  p.routes['POST /friends'] = () => ok({ status: 'pending', request_id: 31 })
  await im.login('u1')
  await im.addFriend('u3', '', { cardMessageId: 9001 })
  expect(JSON.parse(p.requests.find(r => r.url.endsWith('/friends'))!.body!)).toEqual({ target: 'u3', source: 'card', card_message_id: 9001 })
  expect(() => im.addFriend('u3', '', { cardMessageId: 0 })).toThrow(TypeError)
  rts[0].hooks.onPublication({
    event: 'friend_request',
    request: { request_id: 31, user_id: 'u4', status: 'pending', source: 'card', referrer: { user_id: 'u2', nickname: '乙' }, created_at: at, updated_at: at },
  })
  await flush()
  expect(reqs[0]).toMatchObject({ source: 'card', referrer: { userId: 'u2', nickname: '乙' } })
})

test('本地缓存：重新登录先出上次的列表再连；cache:false 不写；clearCache 删光', async () => {
  const disk = new MemoryStorage()
  p.storage = disk
  await im.login('u1')
  await flush()
  im.logout()
  await flush()
  expect(disk.data.size).toBeGreaterThan(0)

  seen = []
  p.routes['GET /conversations'] = () => new Promise(() => {}) // 服务端不回：只能来自缓存
  await im.login('u1')
  await flush()
  expect(of('conversations').slice(-1)[0]).toMatchObject([{ id: 1, maxSeq: 3 }])
  im.logout({ clearCache: true })
  await flush()
  expect(disk.data.size).toBe(0)

  const off = new TestIm({ baseUrl: 'https://im.test/', tokenProvider: () => provider(), platform: p, cache: false })
  await off.login('u1')
  await flush()
  off.dispose()
  await flush()
  expect(disk.data.size).toBe(0)
})

test('messages(after)：本地缺口时按 after_seq 拉并入库，本地连续满页不发请求；参数错误同步抛', async () => {
  p.routes['GET /conversations'] = () => ok({ items: [convRaw({ max_seq: 40 })], next_cursor: '' })
  await im.login('u1')
  await flush()
  const raw = (seq: number) => ({ id: seq, conversation_id: 1, seq, from: 'u2', type: 'text', content: { text: 'x' }, client_msg_id: 'c' + seq, created_at: at })
  p.routes['GET /conversations/1/messages'] = () => ok({ items: [raw(10)], has_more: false })
  const [anchor] = await im.messages(1, { before: { seq: 11 } as never }) // 搜索命中那条，先作为上一页拉进本地
  const range = (a: number, b: number) => Array.from({ length: b - a + 1 }, (_, i) => raw(a + i))
  p.routes['GET /conversations/1/messages'] = (r) => {
    expect(r.url).toContain('after_seq=10')
    return ok({ items: range(11, 13), has_more: false })
  }
  expect((await im.messages(1, { after: anchor, limit: 3 })).map(m => m.seq)).toEqual([11, 12, 13])
  const before = p.requests.length
  expect((await im.messages(1, { after: anchor, limit: 3 })).map(m => m.seq)).toEqual([11, 12, 13])
  expect(p.requests.length).toBe(before)
  expect(() => im.messages(1, { after: anchor, before: anchor })).toThrow(TypeError)
  expect(() => im.messages(1, { after: { ...anchor, seq: null } })).toThrow(TypeError)
})
