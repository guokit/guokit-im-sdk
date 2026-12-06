import { expect, test, vi } from 'vitest'
import { Emitter } from '../src/emitter.js'
import { ImKickedOutError, isKickedOut } from '../src/errors.js'
import { conversationFromServer, featuresFromServer, friendRequestFromServer, makeMessage, messageCard, messageFromServer, previewOf, userCardOf } from '../src/models.js'
import { parseCst } from '../src/time.js'

const raw = (over: object = {}) => ({
  id: 1024, conversation_id: 12, seq: 37, from: 'u2', type: 'text', content: { text: '你好' },
  client_msg_id: 'c1', created_at: '2026-11-20 10:00:00', ...over,
})

test('东八区时间，跨日借位；格式不对抛错', () => {
  expect(parseCst('2026-11-20 03:00:00')).toBe(Date.UTC(2026, 10, 19, 19))
  expect(() => parseCst('2026-11-20T10:00:00Z')).toThrow(RangeError)
})

test('消息推导 to / isSelf，派生字段', () => {
  expect(messageFromServer(raw(), 'u1', 'u2')).toMatchObject({ to: 'u1', isSelf: false, status: 'sent' })
  expect(messageFromServer(raw(), 'u2', 'u9')).toMatchObject({ to: 'u9', isSelf: true })
  expect(messageFromServer(raw({ from: '@cs', sender_role: 'bot' }), 'u1').isBot).toBe(true)
  expect(messageFromServer(raw({ type: 'recalled', content: { by: 'server' } }), 'u1'))
    .toMatchObject({ isRecalled: true, recalledBy: 'server' })
})

test('没有 peer 的会话照常解析（将来的群），客服会话带主体标识', () => {
  const j = { conversation_id: 5, type: 'group', last_message: null, max_seq: 9, read_seq: 4, last_msg_at: '2026-11-20 10:00:00' }
  expect(conversationFromServer(j)).toMatchObject({ id: 5, peer: null, serviceId: null, unread: 5, pinnedAt: null, peerReadSeq: null })
  const cs = conversationFromServer({ ...j, type: 'service', peer: { user_id: '@cs:s1' }, pinned_at: '2026-11-20 10:00:00' })
  expect(cs).toMatchObject({ serviceId: 's1', isService: true, pinned: true, peer: { nickname: '', avatarUrl: '' } })
})

test('群会话与群消息：peer 为 null、带 group 与 atMe；群消息 to 为空串带 groupId；老缓存缺字段兜底', () => {
  const j = {
    conversation_id: 6, type: 'group', peer: null, last_message: null, max_seq: 9, read_seq: 4, last_msg_at: '2026-11-20 10:00:00',
    group: { group_id: 'g1', name: '', avatar_url: '', member_count: 3, role: 1, quit: false }, at_me: true,
  }
  expect(conversationFromServer(j)).toMatchObject({ peer: null, atMe: true, unread: 5, group: { groupId: 'g1', memberCount: 3, role: 1, quit: false } })
  expect(messageFromServer(raw({ group_id: 'g1' }), 'u2')).toMatchObject({ to: '', groupId: 'g1', isSelf: true })
  const old = makeMessage({ ...messageFromServer(raw(), 'u1'), groupId: undefined as any })
  expect(old.groupId).toBeNull()
  const tip = messageFromServer(raw({ type: 'group_tip', from: '@system', content: { action: 'kick', operator: '@system', targets: ['u3'] } }), 'u1')
  expect(previewOf(tip)).toBe('系统 将 u3 移出了群聊')
  const named = messageFromServer(raw({ type: 'group_tip', content: { action: 'join', operator: 'u2', targets: ['u3', 'u4'], names: { u2: '林晓', u3: '周婷' } } }), 'u1')
  expect(previewOf(named)).toBe('林晓 邀请 周婷、u4 加入了群聊')
})

test('预览：text 与 file 截 50 码点，custom 不截', () => {
  const m = (type: string, content: object) => makeMessage({ ...messageFromServer(raw(), 'u1'), type, content })
  expect(previewOf(m('text', { text: '😀'.repeat(60) }))).toBe('😀'.repeat(50))
  expect(previewOf(m('file', { name: '长'.repeat(60) }))).toBe('[文件] ' + '长'.repeat(45))
  expect(previewOf(m('custom', { desc: '长'.repeat(60) }))).toHaveLength(60)
  expect(previewOf(m('新类型', {}))).toBe('')
})

test('业务卡片：坏字段按缺省，缺 title 为 null', () => {
  const fields = [{ label: '金额', value: '¥99' }, { label: '', value: 'x' }, { label: '数量', value: 2 }, null]
  expect(messageCard({ type: 'custom', content: { data: { im_card: { title: '订单', image: 123, fields } } } }))
    .toMatchObject({ title: '订单', image: null, fields: [{ label: '金额', value: '¥99' }] })
  expect(messageCard({ type: 'custom', content: { data: { im_card: { kind: 'order' } } } })).toBeNull()
})

test('个人名片：解析快照、预览连前缀截 50；不是名片或缺 user_id 为 null', () => {
  const card = messageFromServer(raw({ type: 'user_card', content: { user_id: 'u3', nickname: '周婷', avatar_url: 'a.png' } }), 'u1')
  expect(userCardOf(card)).toEqual({ userId: 'u3', nickname: '周婷', avatarUrl: 'a.png' })
  expect(previewOf(card)).toBe('[个人名片] 周婷')
  expect(previewOf(makeMessage({ ...card, content: { user_id: 'u3', nickname: '长'.repeat(60) } }))).toBe('[个人名片] ' + '长'.repeat(43))
  expect(userCardOf({ type: 'user_card', content: { nickname: 'x' } })).toBeNull()
  expect(userCardOf({ type: 'text', content: { user_id: 'u3' } })).toBeNull()
})

test('好友申请带来源与推荐人，旧服务端缺省；features.addByCard 缺省 true', () => {
  const j = { request_id: 1, user_id: 'u2', status: 'pending', created_at: '2026-11-20 10:00:00', updated_at: '2026-11-20 10:00:00' }
  expect(friendRequestFromServer({ ...j, source: 'card', referrer: { user_id: 'u3', nickname: '李四' } }))
    .toMatchObject({ source: 'card', referrer: { userId: 'u3', nickname: '李四' } })
  expect(friendRequestFromServer(j)).toMatchObject({ source: '', referrer: null })
  expect(featuresFromServer({}).addByCard).toBe(true)
  expect(featuresFromServer({ add_by_card: false }).addByCard).toBe(false)
})

test('事件下一拍投递、会话作废后不送、监听器抛错不影响别人', async () => {
  const spy = vi.spyOn(console, 'error').mockImplementation(() => {})
  const e = new Emitter<{ a: number }>()
  const got: number[] = []
  let alive = true
  e.on('a', () => { throw new Error('x') })
  const off = e.on('a', v => got.push(v))
  e.emit('a', 1)
  expect(got).toEqual([])
  e.emit('a', 2, () => alive)
  alive = false
  await Promise.resolve()
  expect(got).toEqual([1])
  off()
  e.emit('a', 3)
  await Promise.resolve()
  expect(got).toEqual([1])
  spy.mockRestore()
})

test('踢下线按 name 认，不只靠 instanceof', () => {
  expect(isKickedOut(new ImKickedOutError())).toBe(true)
  expect(isKickedOut({ name: 'ImKickedOutError' })).toBe(true)
  expect(isKickedOut(new Error('x'))).toBe(false)
})
