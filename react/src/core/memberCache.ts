import type { GuokitIm, ImGroupMember } from '@guokit-dev/im'
import { ListenerSet, type ExternalStore } from './externalStore'

/**
 * 群成员名缓存：userId → 昵称、头像、角色。消息里没有发送人资料，群聊靠它解析。同 Flutter `GroupMemberCache`。
 *
 * `start()` 后拉全部成员（500 人封顶，每页 100 按游标翻），收到本群的 `groupChanged` 时重拉。
 * 快照是按进群先后排的 `ReadonlyMap`，每次重拉成功换一个新 Map。
 */
export class MemberCache implements ExternalStore<ReadonlyMap<string, ImGroupMember>> {
  static readonly max = 500

  private map: ReadonlyMap<string, ImGroupMember> = new Map()
  private list: readonly ImGroupMember[] | null = null
  private gen = 0
  private disposed = false
  private off: (() => void) | null = null
  private listeners = new ListenerSet()

  constructor(
    readonly im: GuokitIm,
    readonly groupId: string,
  ) {}

  subscribe = (fn: () => void): (() => void) => this.listeners.add(fn)

  getSnapshot = (): ReadonlyMap<string, ImGroupMember> => this.map

  /** 开始监听群变动并拉第一次。重复调用无效。 */
  start(): void {
    if (this.off || this.disposed) return
    const gid = this.groupId.toLowerCase()
    this.off = this.im.on('groupChanged', (c) => {
      if (c.groupId.toLowerCase() === gid) void this.reload()
    })
    void this.reload()
  }

  /** 当前在群的成员，按进群先后。 */
  get members(): readonly ImGroupMember[] {
    return (this.list ??= [...this.map.values()])
  }

  get(userId: string): ImGroupMember | undefined {
    return this.map.get(userId)
  }

  /** 显示名：在缓存里用昵称（空时 userId），不在（已退群）用 userId。 */
  nameOf(userId: string): string {
    const m = this.map.get(userId)
    return !m || m.nickname === '' ? userId : m.nickname
  }

  async reload(): Promise<void> {
    const gen = ++this.gen
    const next = new Map<string, ImGroupMember>()
    let cursor: string | null = null
    try {
      do {
        const page: { items: ImGroupMember[]; nextCursor: string | null } = await this.im.groupMembers(this.groupId, {
          cursor,
          limit: 100,
        })
        for (const m of page.items) next.set(m.userId, m)
        cursor = page.nextCursor
      } while (cursor !== null && next.size < MemberCache.max)
    } catch {
      // 拉不到就沿用旧的；名字退回显示 userId
      return
    }
    if (this.disposed || gen !== this.gen) return
    this.map = next
    this.list = null
    this.listeners.notify()
  }

  dispose(): void {
    this.disposed = true
    this.off?.()
    this.off = null
    this.listeners.clear()
  }
}
