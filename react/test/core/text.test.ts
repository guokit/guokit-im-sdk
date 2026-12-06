import { describe, expect, it } from 'vitest'
import { MentionEditing } from '../../src/core/mention'
import {
  conversationSummary,
  conversationTitle,
  formatConversationTime,
  formatMessageTime,
  formatUnread,
  tipText,
} from '../../src/core/format'
import { defaultStrings as s } from '../../src/core/strings'
import { conv, msg } from './fakeIm'

describe('MentionEditing', () => {
  it('插入替换输入的 @，退格碰到整段删掉，发送取 at 列表', () => {
    const e = new MentionEditing()
    const v = e.insert({ text: '你好@', cursor: 3 }, 2, { userId: 'u1', name: '张三' })
    expect(v).toEqual({ text: '你好@张三 ', cursor: 6 })
    expect(e.atIds(v.text)).toEqual(['u1'])

    // 在末尾退格一个字符（删掉空格）→ 整段 @张三 删除
    const next = { text: '你好@张三', cursor: 5 }
    expect(e.onChanged(v.text, next)).toEqual({ text: '你好', cursor: 2 })
    expect(e.atIds('你好')).toEqual([])

    // 普通删除不受影响，原样返回同一对象
    const plain = { text: '你好@张三 ', cursor: 6 }
    expect(e.onChanged('你好@张三 啊', plain)).toBe(plain)
  })

  it('atIndex 处不是 @ 时插在光标处', () => {
    const e = new MentionEditing()
    expect(e.insert({ text: 'ab', cursor: 1 }, 5, { userId: '@all', name: '所有人' })).toEqual({ text: 'a@所有人 b', cursor: 6 })
  })
})

describe('format', () => {
  const now = new Date(2026, 11, 6, 15, 30) // 2026-12-06 周日
  const at = (y: number, mo: number, d: number, h = 9, mi = 5) => new Date(y, mo - 1, d, h, mi).getTime()

  it('会话列表时间与消息分隔时间', () => {
    expect(formatConversationTime(at(2026, 12, 6), s, now)).toBe('09:05')
    expect(formatConversationTime(at(2026, 12, 5), s, now)).toBe('昨天')
    expect(formatConversationTime(at(2026, 12, 1), s, now)).toBe('星期二')
    expect(formatConversationTime(at(2026, 11, 20), s, now)).toBe('11/20')
    expect(formatConversationTime(at(2025, 3, 2), s, now)).toBe('2025/3/2')
    expect(formatMessageTime(at(2026, 12, 6), s, now)).toBe('09:05')
    expect(formatMessageTime(at(2026, 12, 5, 23, 0), s, now)).toBe('昨天 23:00')
  })

  it('标题、摘要、未读', () => {
    expect(conversationTitle(conv({ id: 1, peer: { userId: 'u', nickname: 'N', avatarUrl: '', remark: 'R' } }), s)).toBe('R')
    const g = conv({ id: 2, peer: null, group: { groupId: 'g', name: '', avatarUrl: '', memberCount: 3, role: 0, quit: false } })
    expect(conversationTitle(g, s)).toBe('群聊')
    const last = { seq: 1, from: 'u', type: 'image', preview: '[图片]', createdAt: 0 }
    expect(conversationSummary({ ...g, atMe: true, unread: 2, lastMessage: last }, s)).toEqual({ atMe: '[有人@我] ', text: '[图片]' })
    expect(conversationSummary({ ...g, atMe: true, unread: 0 }, s).atMe).toBe('')
    expect(formatUnread(100)).toBe('99+')
    expect(formatUnread(7)).toBe('7')
  })

  it('tipText：撤回与群变动', () => {
    const nameOf = (id: string) => (id === 'a' ? '阿甲' : id)
    const opts = { nameOf, me: 'me', isGroup: true }
    expect(tipText(msg({ clientMsgId: '1', type: 'recalled', isRecalled: true, from: 'a', recalledBy: 'sender' }), s, opts)).toBe('阿甲撤回了一条消息')
    expect(tipText(msg({ clientMsgId: '2', type: 'recalled', isRecalled: true, isSelf: true, recalledBy: 'admin' }), s, opts)).toBe('管理员撤回了一条消息')
    const tip = (content: Record<string, unknown>) => tipText(msg({ clientMsgId: 't', type: 'group_tip', content }), s, opts)
    // b 已退群，nameOf 查不到，用昵称快照
    expect(tip({ action: 'join', operator: 'a', targets: ['me', 'b'], names: { b: '阿乙' } })).toBe('阿甲邀请你、阿乙加入了群聊')
    expect(tip({ action: 'update', operator: '@system', fields: { name: '新群' } })).toBe('系统将群名改为「新群」')
    expect(tip({ action: 'mute', targets: ['a'], until: null })).toBe('阿甲被解除禁言')
    expect(tip({ action: 'whatever' })).toBe('[群通知]')
  })
})
