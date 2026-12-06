import type { GuokitIm, ImGroupChange, ImGroupMember } from '@guokit-dev/im'
import { ListenerSet } from './externalStore'

/**
 * 九宫格群头像用的成员缓存（spec §6 B 期，口径同 Flutter `GroupAvatarCache`）。按 im 实例各一份。
 *
 * 有头像挂上（attach）才排队拉前 9 名成员，同时最多 3 个请求；进群、退群、移出、建群、解散，或改了群头像时
 * 重拉该群（拉到前先显示旧的，免得闪成单色块）。失败 1 分钟内不再试。
 */
export class GroupAvatarCache {
  static readonly maxConcurrent = 3
  static readonly retryAfterMs = 60_000
  private static readonly memberActions = new Set(['create', 'join', 'quit', 'kick', 'dismiss'])

  private members = new Map<string, ImGroupMember[]>()
  private stale = new Set<string>()
  private failedAt = new Map<string, number>()
  private wanted = new Map<string, number>()
  private queue: string[] = []
  private inflight = new Set<string>()
  private gen = new Map<string, number>()
  private listeners = new ListenerSet()
  private off: () => void

  constructor(
    private fetch: (groupId: string) => Promise<ImGroupMember[]>,
    subscribeChanges: (fn: (c: ImGroupChange) => void) => () => void,
    private now: () => number = Date.now,
  ) {
    this.off = subscribeChanges((c) => this.onChange(c))
  }

  private static byIm = new WeakMap<GuokitIm, GroupAvatarCache>()

  static of(im: GuokitIm): GroupAvatarCache {
    let c = GroupAvatarCache.byIm.get(im)
    if (!c) {
      c = new GroupAvatarCache(
        async (id) => (await im.groupMembers(id, { limit: 9 })).items,
        (fn) => im.on('groupChanged', fn),
      )
      GroupAvatarCache.byIm.set(im, c)
    }
    return c
  }

  /** 测试用：给某个实例换上自带的缓存。 */
  static set(im: GuokitIm, cache: GroupAvatarCache): void {
    GroupAvatarCache.byIm.set(im, cache)
  }

  subscribe = (fn: () => void): (() => void) => this.listeners.add(fn)

  /** 已拉到的前 9 名成员；没拉过或在拉为 undefined。没变化时引用不变。 */
  membersOf = (groupId: string): ImGroupMember[] | undefined => this.members.get(groupId.toLowerCase())

  attach(groupId: string): void {
    const k = groupId.toLowerCase()
    this.wanted.set(k, (this.wanted.get(k) ?? 0) + 1)
    this.enqueue(k)
  }

  detach(groupId: string): void {
    const k = groupId.toLowerCase()
    const n = (this.wanted.get(k) ?? 0) - 1
    if (n > 0) this.wanted.set(k, n)
    else {
      this.wanted.delete(k)
      this.queue = this.queue.filter((x) => x !== k)
    }
  }

  dispose(): void {
    this.off()
    this.listeners.clear()
  }

  private enqueue(k: string): void {
    if ((this.members.has(k) && !this.stale.has(k)) || this.inflight.has(k) || this.queue.includes(k)) return
    const failed = this.failedAt.get(k)
    if (failed !== undefined && this.now() - failed < GroupAvatarCache.retryAfterMs) return
    this.queue.push(k)
    this.pump()
  }

  private pump(): void {
    while (this.inflight.size < GroupAvatarCache.maxConcurrent && this.queue.length) {
      const k = this.queue.shift()!
      if (!this.wanted.has(k)) continue
      this.inflight.add(k)
      const g = this.gen.get(k) ?? 0
      this.fetch(k).then(
        (items) => {
          if ((this.gen.get(k) ?? 0) !== g) return
          this.members.set(k, items)
          this.stale.delete(k)
          this.failedAt.delete(k)
          this.listeners.notify()
        },
        () => {
          if ((this.gen.get(k) ?? 0) !== g) return
          this.failedAt.set(k, this.now())
        },
      ).finally(() => {
        this.inflight.delete(k)
        // 拉的途中被清掉的，还有人要就重拉。
        if ((this.gen.get(k) ?? 0) !== g && this.wanted.has(k)) this.enqueue(k)
        this.pump()
      })
    }
  }

  private onChange(c: ImGroupChange): void {
    const fields = (c.message.content as Record<string, unknown>)?.fields
    const avatarChanged = c.action === 'update' && !!fields && typeof fields === 'object' && 'avatar_url' in fields
    if (!GroupAvatarCache.memberActions.has(c.action) && !avatarChanged) return
    const k = c.groupId.toLowerCase()
    this.gen.set(k, (this.gen.get(k) ?? 0) + 1)
    this.failedAt.delete(k)
    if (!this.wanted.has(k)) {
      this.members.delete(k)
      this.stale.delete(k)
      return
    }
    if (this.members.has(k)) this.stale.add(k)
    if (!this.inflight.has(k)) this.enqueue(k)
  }
}
