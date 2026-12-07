import { createServer, type IncomingHttpHeaders, type Server } from 'node:http'
import type { AddressInfo } from 'node:net'
import { afterAll, beforeAll, expect, test } from 'vitest'
import { ImServerClient } from '../src/index.js'

interface Seen { method: string; url: string; headers: IncomingHttpHeaders; body: string }
const seen: Seen[] = []
let data: unknown = {}
let server: Server
let im: ImServerClient

const last = () => seen[seen.length - 1]

beforeAll(async () => {
  server = createServer((req, res) => {
    let body = ''
    req.on('data', c => (body += c))
    req.on('end', () => {
      seen.push({ method: req.method!, url: req.url!, headers: req.headers, body })
      res.end(JSON.stringify({ code: 0, message: 'ok', data }))
    })
  })
  await new Promise<void>(r => server.listen(0, '127.0.0.1', r))
  im = new ImServerClient({ baseUrl: `http://127.0.0.1:${(server.address() as AddressInfo).port}`, apiKey: 'k1' })
})
afterAll(() => new Promise<void>(r => server.close(() => r())))

test('群：createGroup 带 skipped、setGroupMember、userGroups 分页', async () => {
  data = { group: { group_id: 'g1', conversation_id: 5, name: '群', notice_at: null, member_count: 2, role: 2 }, skipped: [{ user_id: 'u9', reason: 'not_found' }] }
  const r = await im.createGroup('u1', { name: '群', members: ['u2', 'u9'] })
  expect(last()).toMatchObject({ method: 'POST', url: '/api/im/v1/server/groups' })
  expect(JSON.parse(last().body)).toEqual({ owner_id: 'u1', name: '群', members: ['u2', 'u9'] })
  expect(r.group).toMatchObject({ groupId: 'g1', conversationId: 5, noticeAt: null, memberCount: 2, role: 2, quit: false, ownerId: '' })
  expect(r.skipped).toEqual([{ userId: 'u9', reason: 'not_found' }])

  data = { user_id: 'u 2', role: 0, mute_until: '2026-12-08 10:00:00' }
  expect(await im.setGroupMember('g1', 'u 2', { muteMinutes: 1440 })).toEqual({ userId: 'u 2', role: 0, muteUntil: '2026-12-08 10:00:00' })
  expect(last()).toMatchObject({ method: 'PUT', url: '/api/im/v1/server/groups/g1/members/u%202', body: '{"mute_minutes":1440}' })

  data = { items: [{ group_id: 'g1', role: 1 }], next_cursor: '5' }
  const p = await im.userGroups('u1', { cursor: '9', limit: 1 })
  expect(last().url).toBe('/api/im/v1/server/users/u1/groups?limit=1&cursor=9')
  expect([p.items[0].role, p.nextCursor]).toEqual([1, '5'])
})

test('客服：走 imcs 前缀、%40 编码、取 items、坐席令牌', async () => {
  data = { service_id: 'shop1', user_id: '@cs:shop1' }
  expect(await im.upsertService('shop1', '门店', { settings: { welcomeText: '你好', ratingEnabled: true } }))
    .toEqual({ serviceId: 'shop1', userId: '@cs:shop1' })
  expect(last()).toMatchObject({ method: 'PUT', url: '/api/imcs/v1/server/services/shop1' })
  expect(JSON.parse(last().body)).toEqual({ name: '门店', avatar_url: '', settings: { welcome_text: '你好', rating_enabled: true } })
  expect(last().headers['x-api-key']).toBe('k1')

  data = { items: [{ external_id: 'a@b', nickname: '小王', agent_id: 7, max_concurrent: 5, status: 'online', connected: true }] }
  expect(await im.serviceAgents('shop1')).toEqual([{ externalId: 'a@b', nickname: '小王', agentId: 7, maxConcurrent: 5, status: 'online', connected: true }])

  data = { token: 't', expires_at: '2026-12-07 12:00:00' }
  expect(await im.issueAgentToken('shop1', 'a@b')).toEqual({ token: 't', expiresAt: '2026-12-07 12:00:00' })
  expect(last()).toMatchObject({ method: 'POST', url: '/api/imcs/v1/server/services/shop1/agents/a%40b/token' })

  data = { items: [], next_cursor: '' }
  await im.services()
  expect(last().url).toBe('/api/imcs/v1/server/services?limit=50')
})
