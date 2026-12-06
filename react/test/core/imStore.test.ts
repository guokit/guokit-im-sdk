import { describe, expect, it } from 'vitest'
import { conversationsStore, totalUnreadStore } from '../../src/core/imStore'
import { cachedFeatures } from '../../src/core/features'
import { FakeIm, conv } from './fakeIm'

describe('imStore', () => {
  it('会话快照：同一 im 共享实例，首个订阅取一次初值，引用稳定，登出复位', () => {
    const im = new FakeIm()
    im.convs = [conv({ id: 1 })]
    const store = conversationsStore(im.asIm())
    expect(conversationsStore(im.asIm())).toBe(store)

    let n = 0
    const off1 = store.subscribe(() => n++)
    const off2 = store.subscribe(() => n++)
    expect(im.calls.filter((c) => c === 'conversations')).toHaveLength(1)
    const s1 = store.getSnapshot()
    expect(s1.map((c) => c.id)).toEqual([1])
    expect(store.getSnapshot()).toBe(s1)

    const next = [conv({ id: 2 })]
    im.fire('conversations', next)
    expect(store.getSnapshot()).toBe(next)
    expect(n).toBe(2)

    // 登出：SDK 不推 conversations，靠 totalUnread / connection 事件复核
    im.currentUserId = null
    im.fire('connection', 'disconnected')
    expect(store.getSnapshot()).toEqual([])
    expect(store.getSnapshot()).toBe(store.getSnapshot())
    expect(n).toBe(4)

    off1()
    off2()
    expect(im.listenerCount('conversations')).toBe(0)
  })

  it('未登录时订阅不调读取方法、快照为空', () => {
    const im = new FakeIm()
    im.currentUserId = null
    const store = conversationsStore(im.asIm())
    const off = store.subscribe(() => {})
    expect(im.calls).toEqual([])
    expect(store.getSnapshot()).toEqual([])
    off()
  })

  it('总未读：值变了才通知', () => {
    const im = new FakeIm()
    const store = totalUnreadStore(im.asIm())
    let n = 0
    const off = store.subscribe(() => n++)
    im.totalUnread = 3
    im.fire('totalUnread', 3)
    im.fire('totalUnread', 3)
    expect(store.getSnapshot()).toBe(3)
    expect(n).toBe(1)
    off()
  })
})

describe('cachedFeatures', () => {
  it('按账号缓存，换号失效；失败不缓存；未登录返回 rejected', async () => {
    const im = new FakeIm()
    let calls = 0
    let fail = true
    im.features = () => {
      calls++
      return fail ? Promise.reject(new Error('net')) : Promise.resolve({ fileMaxMb: calls } as any)
    }
    await expect(cachedFeatures(im.asIm())).rejects.toThrow('net')
    fail = false
    const f1 = await cachedFeatures(im.asIm())
    expect(await cachedFeatures(im.asIm())).toBe(f1)
    expect(calls).toBe(2)

    im.currentUserId = 'other'
    const f2 = await cachedFeatures(im.asIm())
    expect(f2).not.toBe(f1)
    expect(calls).toBe(3)

    im.currentUserId = null
    await expect(cachedFeatures(im.asIm())).rejects.toThrow('未登录')
  })
})
