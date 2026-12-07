import { rawurlencode } from './client.js'
import { MessageMethods } from './messages.js'
import {
  list, nstr, num, obj, str, strs, toGroup, toGroupMember, toGroupSkipped,
  type AddGroupMembersResult, type CreateGroupOptions, type CreateGroupResult, type Group, type GroupMemberPage,
  type GroupMemberRole, type GroupPage, type Json, type UpdateGroupFields,
} from './models.js'

const groupPath = (groupId: string) => '/groups/' + rawurlencode(groupId)
const memberPath = (groupId: string, userId: string) => groupPath(groupId) + '/members/' + rawurlencode(userId)

/** 内部：群（系统身份，不查角色）。需服务端 ≥ v1.25.0。 */
export class GroupMethods extends MessageMethods {
  /** 建群：不查黑名单与好友，不受每人建群上限限制。返回群资料与被跳过的成员。 */
  async createGroup(ownerId: string, options: CreateGroupOptions = {}): Promise<CreateGroupResult> {
    const body: Json = { owner_id: ownerId }
    if (options.groupId !== undefined) body.group_id = options.groupId
    if (options.name !== undefined) body.name = options.name
    if (options.avatarUrl !== undefined) body.avatar_url = options.avatarUrl
    if (options.members !== undefined) body.members = options.members
    const d = await this.call('POST', '/groups', { body })
    return { group: toGroup(obj(d.group)), skipped: list(d.skipped, toGroupSkipped) }
  }

  /** 群资料；已解散的照样返回（`dismissed` 为 true），群号不存在抛 `IM_GROUP_NOT_FOUND`。 */
  async group(groupId: string): Promise<Group> {
    return toGroup(await this.call('GET', groupPath(groupId)))
  }

  /** 改群资料：只改传了的，至少一项。 */
  async updateGroup(groupId: string, fields: UpdateGroupFields): Promise<Group> {
    const body: Json = {}
    if (fields.name !== undefined) body.name = fields.name
    if (fields.avatarUrl !== undefined) body.avatar_url = fields.avatarUrl
    if (fields.notice !== undefined) body.notice = fields.notice
    if (fields.muteAll !== undefined) body.mute_all = fields.muteAll
    if (fields.inviteAdminOnly !== undefined) body.invite_admin_only = fields.inviteAdminOnly
    return toGroup(await this.call('PUT', groupPath(groupId), { body }))
  }

  /** 解散群：全员退出，聊天记录保留。 */
  async dismissGroup(groupId: string): Promise<void> {
    await this.call('DELETE', groupPath(groupId))
  }

  /** 在群成员，按进群先后翻页（`limit` 默认 50）。 */
  async groupMembers(groupId: string, options: { cursor?: string; limit?: number } = {}): Promise<GroupMemberPage> {
    const d = await this.call('GET', groupPath(groupId) + '/members', {
      query: { limit: options.limit ?? 50, cursor: options.cursor || undefined },
    })
    return { items: list(d.items, toGroupMember), nextCursor: str(d.next_cursor) }
  }

  /** 拉人进群 1–50 人；加完超人数上限整批抛 `IM_GROUP_FULL`。 */
  async addGroupMembers(groupId: string, userIds: string[]): Promise<AddGroupMembersResult> {
    const d = await this.call('POST', groupPath(groupId) + '/members', { body: { user_ids: userIds } })
    return { added: strs(d.added), skipped: list(d.skipped, toGroupSkipped) }
  }

  /** 移出群成员；群主不能移出（先转让）。 */
  async removeGroupMember(groupId: string, userId: string): Promise<void> {
    await this.call('DELETE', memberPath(groupId, userId))
  }

  /** 设角色（0 成员 / 1 管理员）或禁言分钟数（0–43200，0 解除），至少一项。 */
  async setGroupMember(groupId: string, userId: string, fields: { role?: number; muteMinutes?: number }): Promise<GroupMemberRole> {
    const body: Json = {}
    if (fields.role !== undefined) body.role = fields.role
    if (fields.muteMinutes !== undefined) body.mute_minutes = fields.muteMinutes
    const d = await this.call('PUT', memberPath(groupId, userId), { body })
    return { userId: str(d.user_id), role: num(d.role), muteUntil: nstr(d.mute_until) }
  }

  /** 转让群主，原群主变成员。 */
  async transferGroup(groupId: string, userId: string): Promise<void> {
    await this.call('POST', groupPath(groupId) + '/transfer', { body: { user_id: userId } })
  }

  /** 该用户在的群（已退、已解散的不列），每项带他的 `role`；`limit` 默认 50。 */
  async userGroups(userId: string, options: { cursor?: string; limit?: number } = {}): Promise<GroupPage> {
    const d = await this.call('GET', '/users/' + rawurlencode(userId) + '/groups', {
      query: { limit: options.limit ?? 50, cursor: options.cursor || undefined },
    })
    return { items: list(d.items, toGroup), nextCursor: str(d.next_cursor) }
  }
}
