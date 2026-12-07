/**
 * 返回模型：字段名转驼峰，服务端缺的字段给零值（空串 / 0 / false / 空数组），可空时间为 null。
 * 时间保持服务端的东八区 `YYYY-MM-DD HH:mm:ss` 字符串。服务端多出来的字段不带出来。
 * `id`、`seq`、`conversationId` 是 number（服务端自增 id 到不了 2^53）。
 */

/** 通用 JSON 对象（消息内容、回调数据）。 */
export type Json = Record<string, any>

export interface PingResult {
  appId: number
  name: string
}

export interface UserIdData {
  userId: string
}

export interface CountResult {
  count: number
}

/** 用户令牌；`expiresAt` 是东八区时间。 */
export interface Token {
  token: string
  expiresAt: string
}

export interface UserStatus {
  userId: string
  /** 0 封禁，1 正常 */
  status: number
}

/** `importUsers` 的一项。`searchKey` 不给是不改、空串是清掉。 */
export interface UserInput {
  userId: string
  nickname?: string
  avatarUrl?: string
  searchKey?: string
}

/** `importFriends` 的一对，双向建立。 */
export interface FriendPair {
  userId: string
  friendId: string
}

export interface BlockItem {
  userId: string
  /** 被拉黑方不在 IM 用户里时为空串 */
  nickname: string
  avatarUrl: string
  createdAt: string
}

export interface BlockPage {
  items: BlockItem[]
  hasMore: boolean
}

export interface FriendItem {
  userId: string
  nickname: string
  avatarUrl: string
  /** 本人给他的备注，没设为空串 */
  remark: string
  /** 本人的分组 id，未分组为空数组 */
  groupIds: number[]
  /** 对方是否也把我当好友 */
  mutual: boolean
  createdAt: string
}

export interface FriendPage {
  items: FriendItem[]
  /** 空串即没有下一页 */
  nextCursor: string
}

/** 某用户在某会话里的设置（只属于本人）。 */
export interface ConversationSettings {
  conversationId: number
  /** 客服会话为 `@cs` / `@cs:<主体标识>`，群会话为空串 */
  peerUserId: string
  /** 只有群会话有，其余为空串 */
  groupId: string
  pinned: boolean
  pinnedAt: string | null
  muted: boolean
  clearSeq: number
  unread: number
  /** 是否出现在本人会话列表里（删除后为 false，有新消息时恢复） */
  visible: boolean
}

export interface Message {
  id: number
  conversationId: number
  seq: number
  /** 计数序号，只用来算未读；老服务端没有时为 0 */
  cseq: number
  from: string
  /** 群消息的群号，其余为空串 */
  groupId: string
  /** `text` `image` `voice` `file` `video` `location` `user_card` `custom` `recalled` `group_tip`，将来可能增加 */
  type: string
  /** 按 type 的内容，形状见接入文档 */
  content: Json
  clientMsgId: string
  /** 客服消息与群里 `@system` 消息的发送者角色：`agent` / `bot` / `system`；其余为空串 */
  senderRole: string
  createdAt: string
}

export interface MessagePage {
  items: Message[]
  hasMore: boolean
}

/** 导出的消息：撤回的保留原 `type` 与内容，另带撤回时间与撤回方。 */
export interface ExportedMessage extends Message {
  recalledAt: string | null
  /** `sender` / `agent` / `server` / `admin`；没撤回为空串 */
  recalledBy: string
}

export interface ExportMessagePage {
  items: ExportedMessage[]
  /** 空串即没有下一页 */
  nextCursor: string
}

export interface ExportUserProfile {
  userId: string
  nickname: string
  avatarUrl: string
  status: number
  createdAt: string
}

export interface ExportConversation {
  conversationId: number
  /** `c2c` / `service` / `group` */
  type: string
  peerUserId: string
  lastMsgAt: string | null
  pinned: boolean
  muted: boolean
  /** false 表示本人已删除该会话 */
  visible: boolean
  /** 以下四项只有群会话有，其余为零值 */
  groupId: string
  groupName: string
  role: number
  quit: boolean
}

export interface ExportBlock {
  userId: string
  createdAt: string
}

export interface ExportFriend {
  userId: string
  remark: string
  groupIds: number[]
  /** `request` / `server` */
  source: string
  createdAt: string
}

export interface ExportFriendGroup {
  id: number
  name: string
  sort: number
  createdAt: string
}

export interface ExportFriendRequest {
  /** 被申请人 */
  userId: string
  message: string
  source: string
  referrerUserId: string
  status: string
  createdAt: string
  updatedAt: string
}

export interface ExportDevice {
  platform: string
  deviceId: string
  appVersion: string
  lastSeenAt: string
  createdAt: string
}

/** 用户资料、全部会话（含本人删除的）、黑名单、好友、分组、发出的好友申请与推送设备。 */
export interface UserExport {
  user: ExportUserProfile
  conversations: ExportConversation[]
  blocks: ExportBlock[]
  friends: ExportFriend[]
  friendGroups: ExportFriendGroup[]
  friendRequests: ExportFriendRequest[]
  devices: ExportDevice[]
}

// ---- 群 ----

/** 群资料。`role` / `quit` 只在 `createGroup`（群主，2 / false）与 `userGroups`（该用户的角色）里有，其余为 0 / false。 */
export interface Group {
  groupId: string
  conversationId: number
  /** 可为空串，App 自己拼成员名 */
  name: string
  avatarUrl: string
  ownerId: string
  notice: string
  /** 公告发布人，开放接口发布为 `@system` */
  noticeBy: string
  noticeAt: string | null
  muteAll: boolean
  inviteAdminOnly: boolean
  memberCount: number
  dismissed: boolean
  createdAt: string
  /** 0 成员 / 1 管理员 / 2 群主 */
  role: number
  quit: boolean
}

/** 拉人时被跳过的人；`reason`：`not_found` / `disabled` / `blocked` / `not_friend`。 */
export interface GroupSkipped {
  userId: string
  reason: string
}

export interface CreateGroupResult {
  group: Group
  skipped: GroupSkipped[]
}

export interface CreateGroupOptions {
  /** 不给生成 g+16 位随机；已占用抛 VALIDATION */
  groupId?: string
  name?: string
  avatarUrl?: string
  /** 首批成员（不含群主），≤50 */
  members?: string[]
}

/** 只改传了的，至少一项。 */
export interface UpdateGroupFields {
  name?: string
  avatarUrl?: string
  notice?: string
  muteAll?: boolean
  inviteAdminOnly?: boolean
}

export interface GroupMember {
  userId: string
  nickname: string
  avatarUrl: string
  /** 0 成员 / 1 管理员 / 2 群主 */
  role: number
  /** 禁言到期时间，没禁言为 null */
  muteUntil: string | null
  joinedAt: string
}

export interface GroupMemberPage {
  items: GroupMember[]
  /** 空串即没有下一页 */
  nextCursor: string
}

export interface AddGroupMembersResult {
  added: string[]
  skipped: GroupSkipped[]
}

export interface GroupMemberRole {
  userId: string
  role: number
  muteUntil: string | null
}

export interface GroupPage {
  items: Group[]
  /** 空串即没有下一页 */
  nextCursor: string
}

// ---- 客服 ----

/** 主体自己的设置；没给的项用站点设置，文案给空串是不发。 */
export interface ServiceSettings {
  welcomeText?: string
  queueText?: string
  offlineText?: string
  /** 超时自动结束时的提示（服务端 ≥ v1.21.0） */
  timeoutText?: string
  /** 转接、同事接管时的提示（服务端 ≥ v1.21.0） */
  transferText?: string
  /** 1–1440 */
  timeoutMinutes?: number
  ratingEnabled?: boolean
  /** 是否允许没登录的网页访客咨询，默认不允许 */
  visitorEnabled?: boolean
}

export interface ServiceRef {
  serviceId: string
  /** 用户给它发消息用的 `@cs:<主体标识>` */
  userId: string
}

export interface ServiceStatus {
  serviceId: string
  /** 1 启用，0 停用 */
  status: number
}

export interface ServiceSummary {
  serviceId: string
  userId: string
  name: string
  avatarUrl: string
  /** 接入方的启停：1 启用，0 停用 */
  status: number
  /** 平台停用为 1；平台停用的你方启用了也不接待 */
  blocked: number
  settings: ServiceSettings
  /** 坐席数 */
  agents: number
  agentsOnline: number
  queueCount: number
}

export interface ServiceItem {
  serviceId: string
  name: string
  status: number
  blocked: number
  updatedAt: string
}

export interface ServicePage {
  items: ServiceItem[]
  /** 空串即没有下一页 */
  nextCursor: string
}

export interface ServiceAgent {
  externalId: string
  nickname: string
  agentId: number
  maxConcurrent: number
  /** 坐席自己设的接待状态 */
  status: string
  /** 工作台此刻是否连着 */
  connected: boolean
}

/** 坐席入参；`maxConcurrent` 1–50，新建缺省 5，已有的不给不改。 */
export interface ServiceAgentInput {
  externalId: string
  nickname: string
  maxConcurrent?: number
}

export interface ReplaceAgentsResult {
  added: number
  updated: number
  removed: number
}

export interface ServiceSession {
  sessionId: number
  userId: string
  /** `queued` 排队中 / `bot` 机器人接待中 / `active` 人工接待中 */
  status: string
  /** 接待坐席的员工标识，排队中或不是你方坐席为空串 */
  agentExternalId: string
  agentOnline: boolean
  unread: number
  queuedAt: string
  lastMsgAt: string | null
}

/** `importServices` 的一项。 */
export interface ImportServiceInput {
  serviceId: string
  name: string
  avatarUrl?: string
  settings?: ServiceSettings
  agents?: ServiceAgentInput[]
}

export interface ImportServicesResult {
  services: number
  agents: number
}

/** 坐席标识；`removeServiceAgent` 返回的没有 `agentId`（为 0）。 */
export interface AgentRef {
  serviceId: string
  externalId: string
  agentId: number
}

// ---- 内部：从响应 data 映射 ----

export function obj(v: unknown): Json {
  return typeof v === 'object' && v !== null && !Array.isArray(v) ? (v as Json) : {}
}
export const str = (v: unknown): string => (typeof v === 'string' ? v : '')
export const num = (v: unknown): number => (typeof v === 'number' ? v : 0)
export const bool = (v: unknown): boolean => v === true
export const nstr = (v: unknown): string | null => (typeof v === 'string' ? v : null)
export function list<T>(v: unknown, fn: (o: Json) => T): T[] {
  return Array.isArray(v) ? v.map(x => fn(obj(x))) : []
}
export const strs = (v: unknown): string[] => (Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : [])
const nums = (v: unknown): number[] => (Array.isArray(v) ? v.filter((x): x is number => typeof x === 'number') : [])

export const toBlockItem = (o: Json): BlockItem => ({
  userId: str(o.user_id), nickname: str(o.nickname), avatarUrl: str(o.avatar_url), createdAt: str(o.created_at),
})

export const toFriendItem = (o: Json): FriendItem => ({
  userId: str(o.user_id), nickname: str(o.nickname), avatarUrl: str(o.avatar_url), remark: str(o.remark),
  groupIds: nums(o.group_ids), mutual: bool(o.mutual), createdAt: str(o.created_at),
})

export const toConversationSettings = (o: Json): ConversationSettings => ({
  conversationId: num(o.conversation_id), peerUserId: str(o.peer_user_id), groupId: str(o.group_id),
  pinned: bool(o.pinned), pinnedAt: nstr(o.pinned_at), muted: bool(o.muted), clearSeq: num(o.clear_seq),
  unread: num(o.unread), visible: bool(o.visible),
})

export const toMessage = (o: Json): Message => ({
  id: num(o.id), conversationId: num(o.conversation_id), seq: num(o.seq), cseq: num(o.cseq), from: str(o.from),
  groupId: str(o.group_id), type: str(o.type), content: obj(o.content), clientMsgId: str(o.client_msg_id),
  senderRole: str(o.sender_role), createdAt: str(o.created_at),
})

export const toExportedMessage = (o: Json): ExportedMessage => ({
  ...toMessage(o), recalledAt: nstr(o.recalled_at), recalledBy: str(o.recalled_by),
})

export function toUserExport(d: Json): UserExport {
  const u = obj(d.user)
  return {
    user: { userId: str(u.user_id), nickname: str(u.nickname), avatarUrl: str(u.avatar_url), status: num(u.status), createdAt: str(u.created_at) },
    conversations: list(d.conversations, o => ({
      conversationId: num(o.conversation_id), type: str(o.type), peerUserId: str(o.peer_user_id), lastMsgAt: nstr(o.last_msg_at),
      pinned: bool(o.pinned), muted: bool(o.muted), visible: bool(o.visible),
      groupId: str(o.group_id), groupName: str(o.group_name), role: num(o.role), quit: bool(o.quit),
    })),
    blocks: list(d.blocks, o => ({ userId: str(o.user_id), createdAt: str(o.created_at) })),
    friends: list(d.friends, o => ({
      userId: str(o.user_id), remark: str(o.remark), groupIds: nums(o.group_ids), source: str(o.source), createdAt: str(o.created_at),
    })),
    friendGroups: list(d.friend_groups, o => ({ id: num(o.id), name: str(o.name), sort: num(o.sort), createdAt: str(o.created_at) })),
    friendRequests: list(d.friend_requests, o => ({
      userId: str(o.user_id), message: str(o.message), source: str(o.source), referrerUserId: str(o.referrer_user_id),
      status: str(o.status), createdAt: str(o.created_at), updatedAt: str(o.updated_at),
    })),
    devices: list(d.devices, o => ({
      platform: str(o.platform), deviceId: str(o.device_id), appVersion: str(o.app_version),
      lastSeenAt: str(o.last_seen_at), createdAt: str(o.created_at),
    })),
  }
}

export const toGroup = (o: Json): Group => ({
  groupId: str(o.group_id), conversationId: num(o.conversation_id), name: str(o.name), avatarUrl: str(o.avatar_url),
  ownerId: str(o.owner_id), notice: str(o.notice), noticeBy: str(o.notice_by), noticeAt: nstr(o.notice_at),
  muteAll: bool(o.mute_all), inviteAdminOnly: bool(o.invite_admin_only), memberCount: num(o.member_count),
  dismissed: bool(o.dismissed), createdAt: str(o.created_at), role: num(o.role), quit: bool(o.quit),
})

export const toGroupSkipped = (o: Json): GroupSkipped => ({ userId: str(o.user_id), reason: str(o.reason) })

export const toGroupMember = (o: Json): GroupMember => ({
  userId: str(o.user_id), nickname: str(o.nickname), avatarUrl: str(o.avatar_url), role: num(o.role),
  muteUntil: nstr(o.mute_until), joinedAt: str(o.joined_at),
})

const SETTING_KEYS: [keyof ServiceSettings, string][] = [
  ['welcomeText', 'welcome_text'], ['queueText', 'queue_text'], ['offlineText', 'offline_text'],
  ['timeoutText', 'timeout_text'], ['transferText', 'transfer_text'], ['timeoutMinutes', 'timeout_minutes'],
  ['ratingEnabled', 'rating_enabled'], ['visitorEnabled', 'visitor_enabled'],
]

/** 设置入参转下划线，只带给了的项。 */
export function settingsBody(s: ServiceSettings): Json {
  const out: Json = {}
  for (const [k, snake] of SETTING_KEYS) if (s[k] !== undefined) out[snake] = s[k]
  return out
}

/** 设置出参转驼峰，只带服务端有的项。 */
export function toServiceSettings(o: Json): ServiceSettings {
  const out: Json = {}
  for (const [k, snake] of SETTING_KEYS) if (o[snake] !== undefined && o[snake] !== null) out[k] = o[snake]
  return out as ServiceSettings
}

export const toServiceAgent = (o: Json): ServiceAgent => ({
  externalId: str(o.external_id), nickname: str(o.nickname), agentId: num(o.agent_id),
  maxConcurrent: num(o.max_concurrent), status: str(o.status), connected: bool(o.connected),
})

export const toServiceSession = (o: Json): ServiceSession => ({
  sessionId: num(o.session_id), userId: str(o.user_id), status: str(o.status), agentExternalId: str(o.agent_external_id),
  agentOnline: bool(o.agent_online), unread: num(o.unread), queuedAt: str(o.queued_at), lastMsgAt: nstr(o.last_msg_at),
})

export function agentBody(a: ServiceAgentInput): Json {
  const o: Json = { external_id: a.externalId, nickname: a.nickname }
  if (a.maxConcurrent !== undefined) o.max_concurrent = a.maxConcurrent
  return o
}
