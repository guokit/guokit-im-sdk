import { useCallback, useEffect, useState } from 'react'
import { ImApiError, type GuokitIm, type ImFriend, type ImFriendGroup } from '@guokit-dev/im'
import type { ImUiCallbacks } from '../types'
import type { ImNavigator } from '../navigator'

/** 好友显示名：备注 > 昵称 > userId（同 Flutter `friendDisplayName`）。 */
export function friendDisplayName(f: ImFriend): string {
  return f.remark !== '' ? f.remark : f.nickname !== '' ? f.nickname : f.userId
}

/** 接口错误的提示：服务端给了原因就用它，否则兜底文案。 */
export function errorText(e: unknown, fallback: string): string {
  return e instanceof ImApiError && e.message ? e.message : fallback
}

/** 本地时区 yyyy/MM/dd，同 Flutter `imDate`。 */
export function ymd(ms: number): string {
  const d = new Date(ms)
  return `${d.getFullYear()}/${String(d.getMonth() + 1).padStart(2, '0')}/${String(d.getDate()).padStart(2, '0')}`
}

/** 未登录时 SDK 读取方法同步抛错，这里吞掉返回兜底值。 */
export function safe<T>(f: () => T, fallback: T): T {
  try { return f() } catch { return fallback }
}

// ---------------- 陌生人资料提示 ----------------
// SDK 拿不到陌生人的资料，路由又只带 userId：从哪进来的（好友申请、搜索结果、群成员）就先把昵称头像记在这里，资料卡来取。

export interface UserHint { nickname: string; avatarUrl: string }

const hints = new WeakMap<GuokitIm, Map<string, UserHint>>()

/** 打开资料卡前记下对方昵称与头像（陌生人用）；空串不覆盖已有的。 */
export function rememberUser(im: GuokitIm, userId: string, hint: Partial<UserHint>) {
  let m = hints.get(im)
  if (!m) hints.set(im, (m = new Map()))
  const old = m.get(userId)
  m.set(userId, { nickname: hint.nickname || old?.nickname || '', avatarUrl: hint.avatarUrl || old?.avatarUrl || '' })
}

export function userHint(im: GuokitIm, userId: string): UserHint {
  const h = hints.get(im)?.get(userId)
  if (h) return h
  // 有单聊会话时会话里带对方资料（store 原对象，读取不发请求）。
  const p = safe(() => im.conversationWith(userId), null)?.peer
  return { nickname: p?.nickname ?? '', avatarUrl: p?.avatarUrl ?? '' }
}

/**
 * 打开某人的资料卡：自己不响应；宿主传了 `onAvatarTap` 走宿主（只给 userId），否则打开内置资料卡（同 Flutter `openUserCard`）。
 * 从聊天里的个人名片点开时带 `cardMessageId`（那条名片消息的 id），陌生人形态加好友时随申请带上。
 */
export function openUserCard(
  ctx: { im: GuokitIm; callbacks: ImUiCallbacks; nav: ImNavigator },
  userId: string,
  hint?: Partial<UserHint>,
  route: 'userCard' | 'contactProfile' = 'userCard',
  cardMessageId?: number,
) {
  if (userId === ctx.im.currentUserId) return
  if (hint) rememberUser(ctx.im, userId, hint)
  if (ctx.callbacks.onAvatarTap) { ctx.callbacks.onAvatarTap(userId); return }
  ctx.nav.open(route === 'userCard' && cardMessageId !== undefined ? { name: route, userId, cardMessageId } : { name: route, userId })
}

// ---------------- 页面间的刷新信号 ----------------
// 本设备改了分组或处理了申请，服务端不一定推回本设备；同一个 im 下的通讯录页互相通知一声。

type Channel = 'groups' | 'pending'
const buses = new WeakMap<GuokitIm, Map<Channel, Set<() => void>>>()

function listeners(im: GuokitIm, ch: Channel): Set<() => void> {
  let m = buses.get(im)
  if (!m) buses.set(im, (m = new Map()))
  let s = m.get(ch)
  if (!s) m.set(ch, (s = new Set()))
  return s
}

export function notifyContacts(im: GuokitIm, ch: Channel) {
  for (const f of [...listeners(im, ch)]) f()
}

function onContacts(im: GuokitIm, ch: Channel, f: () => void): () => void {
  const s = listeners(im, ch)
  s.add(f)
  return () => { s.delete(f) }
}

/** 按 sort、再按 id 排。 */
export function sortGroups(g: readonly ImFriendGroup[]): ImFriendGroup[] {
  return [...g].sort((a, b) => a.sort - b.sort || a.id - b.id)
}

/** 好友分组：挂载时拉一次，`friendGroupsChanged` 或本设备改过分组时重拉。null 表示还没拉到。 */
export function useFriendGroups(im: GuokitIm): [ImFriendGroup[] | null, () => Promise<void>] {
  const [groups, setGroups] = useState<ImFriendGroup[] | null>(null)
  const load = useCallback(async () => {
    try {
      const g = await im.friendGroups()
      setGroups(sortGroups(g))
    } catch {
      setGroups((old) => old ?? [])
    }
  }, [im])
  useEffect(() => {
    if (im.currentUserId === null) { setGroups([]); return }
    void load()
    const off1 = im.on('friendGroupsChanged', () => { void load() })
    const off2 = onContacts(im, 'groups', () => { void load() })
    return () => { off1(); off2() }
  }, [im, load])
  return [groups, load]
}

/** 待处理的好友申请数：收到的第一页（50 条）里 pending 的条数（同 FB §4.3）。 */
export function usePendingCount(im: GuokitIm): number {
  const [n, setN] = useState(0)
  useEffect(() => {
    if (im.currentUserId === null) return
    let alive = true
    const load = async () => {
      try {
        const r = await im.friendRequests('in', { limit: 50 })
        if (alive) setN(r.items.filter((x) => x.status === 'pending').length)
      } catch { /* 角标拉不到就不显示 */ }
    }
    void load()
    const off1 = im.on('friendRequest', () => { void load() })
    const off2 = onContacts(im, 'pending', () => { void load() })
    return () => { alive = false; off1(); off2() }
  }, [im])
  return n
}
