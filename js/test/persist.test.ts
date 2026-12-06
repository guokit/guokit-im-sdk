import { afterEach, beforeEach, expect, test, vi } from 'vitest'
import { conversationFromServer, makeMessage, messageFromServer, type ImMessage } from '../src/models.js'
import { Persist } from '../src/persist.js'
import { Store } from '../src/store.js'
import { MemoryStorage } from './fakes.js'

const conv = (over: object = {}) => conversationFromServer({
  conversation_id: 1, type: 'c2c', peer: { user_id: 'u2' }, last_message: null,
  max_seq: 0, read_seq: 0, last_msg_at: '2026-11-20 10:00:00', ...over,
})
const msg = (seq: number) => messageFromServer({
  id: 100 + seq, conversation_id: 1, seq, from: 'u2', type: 'text', content: { text: `m${seq}` },
  client_msg_id: `c${seq}`, created_at: '2026-11-20 10:00:00',
}, 'u1', 'u2')

const pre = Persist.prefix('https://im.test', 'u1')
const pending = (cid: string, over: Partial<ImMessage> = {}) => makeMessage({
  ...msg(1), id: null, seq: null, conversationId: null, clientMsgId: cid, from: 'u1', to: 'u2', isSelf: true,
  status: 'sending', ...over,
})

let disk: MemoryStorage
beforeEach(() => {
  disk = new MemoryStorage()
  vi.spyOn(console, 'warn').mockImplementation(() => {})
})
afterEach(() => vi.restoreAllMocks())

async function saved(fill: (s: Store) => void): Promise<void> {
  const s = new Store()
  const p = new Persist(disk, pre, s)
  await p.load()
  fill(s)
  await p.flush()
}

async function reopen(): Promise<Store> {
  const s = new Store()
  await new Persist(disk, pre, s).load()
  return s
}

test('往返：会话、消息、起点、游标还原；发送中变失败，图片类不留、名片留', async () => {
  await saved(s => {
    s.upsertConversations([conv({ max_seq: 3 })])
    for (const n of [1, 2, 3]) s.upsertMessage(msg(n))
    s.upsertMessage(makeMessage({ ...msg(3), localPath: 'blob:x' })) // 本地路径只在本次运行有效
    s.setSyncedSeq(1, 3)
    s.upsertMessage(pending('t'))
    s.upsertMessage(pending('img', { type: 'image', content: { url: 'x' } }))
    s.upsertMessage(pending('card', { type: 'user_card', content: { user_id: 'u3' } }))
    s.changesCursor = 'c9'
    s.recallsCursor = 'r9'
  })
  const s = await reopen()
  expect(s.conversations()).toMatchObject([{ id: 1, maxSeq: 3, unread: 3 }])
  expect(s.messages(1, 30).map(m => m.seq)).toEqual([1, 2, 3])
  expect(s.syncedSeq(1)).toBe(3)
  expect(s.messageById(103)!.localPath).toBeNull()
  expect(s.unconfirmed('u2')).toMatchObject([{ clientMsgId: 't', status: 'failed', errorCode: 'UNKNOWN' }, { clientMsgId: 'card', type: 'user_card' }])
  expect([s.changesCursor, s.recallsCursor]).toEqual(['c9', 'r9'])
})

test('每个会话只留最近 100 条，删掉的会话连键一起删', async () => {
  const s = new Store()
  const p = new Persist(disk, pre, s)
  await p.load()
  s.upsertConversations([conv({ max_seq: 150 })])
  for (let n = 1; n <= 150; n++) s.upsertMessage(msg(n))
  await p.flush()
  const kept = (await reopen()).messages(1, 200)
  expect([kept.length, kept[0].seq]).toEqual([100, 51])

  s.deleteConversation(1)
  await p.flush()
  expect(disk.data.has(`${pre}c:1`)).toBe(false)
  expect((await reopen()).conversations()).toEqual([])
})

test('读完之前不写、读的过程中关掉不灌入；坏数据按没有；clear 删光', async () => {
  await saved(s => s.upsertConversations([conv()]))
  const s = new Store()
  const p = new Persist(disk, pre, s)
  await p.flush() // 还没读：不能用空 Store 盖掉
  const loading = p.load()
  p.close()
  await loading
  expect(s.conversations()).toEqual([])
  expect((await reopen()).conversations()).toHaveLength(1)

  await new Persist(disk, pre, new Store()).clear()
  expect(disk.data.size).toBe(0)

  disk.data.set(`${pre}meta`, '{坏')
  expect((await reopen()).conversations()).toEqual([])
})

test('平台存储挂住时最多等 3 秒，按没有缓存继续', async () => {
  vi.useFakeTimers()
  const s = new Store()
  const loading = new Persist({ get: () => new Promise(() => {}), set: async () => {}, remove: async () => {} }, pre, s).load()
  await vi.advanceTimersByTimeAsync(3000)
  await loading
  vi.useRealTimers()
  expect(s.conversations()).toEqual([])
})
