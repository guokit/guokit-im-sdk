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
