import { ClientCore, rawurlencode } from './client.js'
import {
  bool, list, num, str, toBlockItem, toExportedMessage, toFriendItem, toUserExport,
  type BlockPage, type CountResult, type ExportMessagePage, type FriendItem, type FriendPage, type FriendPair,
  type PingResult, type Token, type UserExport, type UserIdData, type UserInput, type UserStatus,
} from './models.js'

const userPath = (userId: string) => '/users/' + rawurlencode(userId)

/** 内部：连通、用户、令牌、黑名单、好友。 */
export class UserMethods extends ClientCore {
  /** 鉴权探针：返回 API Key 所属应用。 */
  async ping(): Promise<PingResult> {
    const d = await this.call('GET', '/ping')
    return { appId: num(d.app_id), name: str(d.name) }
  }

  /**
   * 导入或更新单个用户。`searchKey` 是搜索号（服务端 ≥ v1.30.0）：不给不改、空串清掉；
   * 已被别人占用抛 `IM_SEARCH_KEY_TAKEN`。
   */
  async upsertUser(userId: string, nickname = '', avatarUrl = '', options: { searchKey?: string } = {}): Promise<UserIdData> {
    const body: Record<string, string> = { nickname, avatar_url: avatarUrl }
    if (options.searchKey !== undefined) body.search_key = options.searchKey
    const d = await this.call('PUT', userPath(userId), { body })
    return { userId: str(d.user_id) }
  }

  /** 批量导入 1–100 个用户；任一 `searchKey` 被占用整批回滚并抛 `IM_SEARCH_KEY_TAKEN`。 */
  async importUsers(users: UserInput[]): Promise<CountResult> {
    const body = users.map(u => {
      const o: Record<string, string> = { user_id: u.userId }
      if (u.nickname !== undefined) o.nickname = u.nickname
      if (u.avatarUrl !== undefined) o.avatar_url = u.avatarUrl
      if (u.searchKey !== undefined) o.search_key = u.searchKey
      return o
    })
    const d = await this.call('POST', '/users/batch', { body: { users: body } })
    return { count: num(d.count) }
  }

  /**
   * 批量查询在线状态（1–100 个）。返回按请求顺序的 `Map<userId, 在线>`，重复的 id 只出现一次；
   * 不存在、被封禁的为 false。这是在线状态的权威来源，`user_state` 回调只是提醒。
   */
  async onlineStatus(userIds: string[]): Promise<Map<string, boolean>> {
    const d = await this.call('POST', '/users/online', { body: { user_ids: userIds } })
    const out = new Map<string, boolean>()
    for (const o of list(d.items, x => x)) out.set(String(o.user_id ?? ''), bool(o.online))
    return out
  }

  async issueToken(userId: string): Promise<Token> {
    const d = await this.call('POST', userPath(userId) + '/token')
    return { token: str(d.token), expiresAt: str(d.expires_at) }
  }

  /** `status`：0 封禁，1 正常。 */
  async setUserStatus(userId: string, status: number): Promise<UserStatus> {
    const d = await this.call('PATCH', userPath(userId), { body: { status } })
    return { userId: str(d.user_id), status: num(d.status) }
  }

  async kick(userId: string): Promise<UserIdData> {
    const d = await this.call('POST', userPath(userId) + '/kick')
    return { userId: str(d.user_id) }
  }

  /** 注销用户：立即执行、不可恢复，幂等。要导出请先调 `exportUser` / `exportMessages`。需服务端 ≥ v1.23.0 */
  async deleteUser(userId: string): Promise<void> {
    await this.call('DELETE', userPath(userId))
  }

  /** 导出用户资料、全部会话、黑名单、好友与推送设备。需服务端 ≥ v1.23.0 */
  async exportUser(userId: string): Promise<UserExport> {
    return toUserExport(await this.call('GET', userPath(userId) + '/export'))
  }

  /** 导出用户自己发出的消息一页（`limit` 默认 100），`nextCursor` 为空串即没有下一页。需服务端 ≥ v1.23.0 */
  async exportMessages(userId: string, options: { cursor?: string; limit?: number } = {}): Promise<ExportMessagePage> {
    const d = await this.call('GET', userPath(userId) + '/export/messages', {
      query: { limit: options.limit ?? 100, cursor: options.cursor || undefined },
    })
    return { items: list(d.items, toExportedMessage), nextCursor: str(d.next_cursor) }
  }

  async block(userId: string, target: string): Promise<void> {
    await this.call('PUT', userPath(userId) + '/blocks/' + rawurlencode(target))
  }

  async unblock(userId: string, target: string): Promise<void> {
    await this.call('DELETE', userPath(userId) + '/blocks/' + rawurlencode(target))
  }

  /** 黑名单一页（按拉黑时间倒序），`offset` 默认 0、`limit` 默认 50。 */
  async blocks(userId: string, options: { offset?: number; limit?: number } = {}): Promise<BlockPage> {
    const d = await this.call('GET', userPath(userId) + '/blocks', {
      query: { offset: options.offset ?? 0, limit: options.limit ?? 50 },
    })
    return { items: list(d.items, toBlockItem), hasMore: bool(d.has_more) }
  }

  /**
   * 建立双向好友，不看加好友方式与黑名单；双方须已导入、未注销且是普通用户。幂等。
   * `remark` 非空时设 `userId` 一侧的备注。返回 `userId` 一侧的好友项。
   */
  async addFriend(userId: string, target: string, options: { remark?: string } = {}): Promise<FriendItem> {
    const remark = options.remark ?? ''
    const d = await this.call('PUT', friendPath(userId, target), remark === '' ? {} : { body: { remark } })
    return toFriendItem(d)
  }

  /** 解除好友：默认只删 `userId` 一侧，`both` 为 true 时双向都删。幂等。 */
  async removeFriend(userId: string, target: string, options: { both?: boolean } = {}): Promise<void> {
    await this.call('DELETE', friendPath(userId, target), options.both ? { query: { both: 'true' } } : {})
  }

  /** 1–100 对，每对双向建立，任一不合法整批拒绝。 */
  async importFriends(pairs: FriendPair[]): Promise<CountResult> {
    const body = pairs.map(p => ({ user_id: p.userId, friend_id: p.friendId }))
    const d = await this.call('POST', '/friends/batch', { body: { pairs: body } })
    return { count: num(d.count) }
  }

  /** 好友列表，按 user_id 升序翻页（`limit` 默认 200）；`nextCursor` 为空串即没有下一页。 */
  async friends(userId: string, options: { cursor?: string; limit?: number } = {}): Promise<FriendPage> {
    const d = await this.call('GET', userPath(userId) + '/friends', {
      query: { limit: options.limit ?? 200, cursor: options.cursor || undefined },
    })
    return { items: list(d.items, toFriendItem), nextCursor: str(d.next_cursor) }
  }
}

function friendPath(userId: string, target: string): string {
  return userPath(userId) + '/friends/' + rawurlencode(target)
}
