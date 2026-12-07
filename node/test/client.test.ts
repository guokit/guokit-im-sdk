import { createServer, type IncomingHttpHeaders, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { afterAll, beforeAll, expect, test } from 'vitest'
import { ImError, ImServerClient } from '../src/index.js'

interface Seen { method: string; url: string; headers: IncomingHttpHeaders; body: string }
let seen: Seen[] = []
let reply: { status: number; body: string } = { status: 200, body: '' }
let server: Server
let base = ''

const ok = (data: unknown) => { reply = { status: 200, body: JSON.stringify({ code: 0, message: 'ok', data }) } }
const last = () => seen[seen.length - 1]

beforeAll(async () => {
  server = createServer((req, res) => {
    let body = ''
    req.on('data', c => (body += c))
    req.on('end', () => {
      seen.push({ method: req.method!, url: req.url!, headers: req.headers, body })
      res.writeHead(reply.status, { 'Content-Type': 'application/json' }).end(reply.body)
    })
  })
  await new Promise<void>(r => server.listen(0, '127.0.0.1', r))
  base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`
})
afterAll(() => new Promise<void>(r => server.close(() => r())))

const client = () => new ImServerClient({ baseUrl: base + '/sub/', apiKey: 'k1' })

test('用户：路径编码与 rawurlencode 一致、带 Key、驼峰返回', async () => {
  seen = []
  ok({ token: 't', expires_at: '2026-12-07 10:00:00' })
  expect(await client().issueToken("a@b c!'()*")).toEqual({ token: 't', expiresAt: '2026-12-07 10:00:00' })
  expect(last()).toMatchObject({ method: 'POST', url: '/sub/api/im/v1/server/users/a%40b%20c%21%27%28%29%2A/token', body: '' })
  expect(last().headers['x-api-key']).toBe('k1')
  expect(last().headers['content-type']).toBe('application/json')

  ok({ user_id: 'u1' })
  await client().upsertUser('u1', '张三', '', { searchKey: '' })
  expect(JSON.parse(last().body)).toEqual({ nickname: '张三', avatar_url: '', search_key: '' })

  ok({ items: [{ user_id: 'b', online: true }, { user_id: 'a', online: false }] })
  const m = await client().onlineStatus(['b', 'a', 'b'])
  expect([...m]).toEqual([['b', true], ['a', false]])

  ok(null)
  await expect(client().deleteUser('u1')).resolves.toBeUndefined()
  expect(last()).toMatchObject({ method: 'DELETE', url: '/sub/api/im/v1/server/users/u1' })
})

test('分页：空 cursor 不发，可选参数进 query', async () => {
  ok({ items: [{ user_id: 'u2', nickname: 'n', group_ids: [3], mutual: true }], next_cursor: '' })
  const p = await client().friends('u1', { cursor: '' })
  expect(last().url).toBe('/sub/api/im/v1/server/users/u1/friends?limit=200')
  expect(p.items[0]).toEqual({ userId: 'u2', nickname: 'n', avatarUrl: '', remark: '', groupIds: [3], mutual: true, createdAt: '' })

  ok({})
  await client().exportMessages('u1', { cursor: '42', limit: 10 })
  expect(last().url).toBe('/sub/api/im/v1/server/users/u1/export/messages?limit=10&cursor=42')

  ok({})
  await client().removeFriend('u1', 'u 2', { both: true })
  expect(last()).toMatchObject({ method: 'DELETE', url: '/sub/api/im/v1/server/users/u1/friends/u%202?both=true' })
})

test('会话与消息：请求体与模型', async () => {
  ok({ conversation_id: 7, peer_user_id: '@cs', pinned: true, pinned_at: '2026-12-07 10:00:00', muted: false, clear_seq: 0, unread: 2, visible: true })
  const s = await client().setConversationSettings('u1', '@cs', { pinned: true })
  expect(last()).toMatchObject({ method: 'PUT', url: '/sub/api/im/v1/server/users/u1/conversations/%40cs/settings', body: '{"pinned":true}' })
  expect(s).toMatchObject({ conversationId: 7, peerUserId: '@cs', groupId: '', pinnedAt: '2026-12-07 10:00:00', unread: 2 })

  ok({ id: 1, conversation_id: 9, seq: 3, from: 'u1', group_id: 'g1', type: 'text', content: { text: 'hi', at: ['@all'] }, client_msg_id: 'c1' })
  const msg = await client().sendGroupMessage('u1', 'g1', 'text', { text: 'hi' }, 'c1', { at: ['@all'] })
  expect(JSON.parse(last().body)).toEqual({ from: 'u1', group_id: 'g1', type: 'text', content: { text: 'hi', at: ['@all'] }, client_msg_id: 'c1' })
  expect(msg).toMatchObject({ id: 1, conversationId: 9, groupId: 'g1', senderRole: '', content: { text: 'hi', at: ['@all'] } })

  ok({ items: [], has_more: true })
  expect(await client().history(9, { beforeSeq: 20 })).toEqual({ items: [], hasMore: true })
  expect(last()).toMatchObject({ method: 'GET', url: '/sub/api/im/v1/server/conversations/9/messages?limit=30&before_seq=20' })
})

test('错误映射：业务码、非 JSON、连不上', async () => {
  reply = { status: 200, body: JSON.stringify({ code: 'IM_USER_NOT_FOUND', message: '用户不存在', data: {} }) }
  await expect(client().kick('x')).rejects.toMatchObject({ name: 'ImError', code: 'IM_USER_NOT_FOUND', message: '用户不存在', httpStatus: 200 })

  reply = { status: 502, body: '<html>bad gateway</html>' }
  await expect(client().ping()).rejects.toMatchObject({ code: 'INTERNAL', httpStatus: 502 })

  const err = await new ImServerClient({ baseUrl: 'http://127.0.0.1:1', apiKey: 'k' }).ping().catch(e => e)
  expect(err).toBeInstanceOf(ImError)
  expect(err).toMatchObject({ code: 'NETWORK', httpStatus: 0 })
  expect(err.cause).toBeDefined()
})
