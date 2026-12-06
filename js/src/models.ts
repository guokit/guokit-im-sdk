/**
 * 对外数据都是不带方法的普通对象：时间是毫秒时间戳，没有值的字段是 null（不是 undefined），
 * 派生字段直接算好。小程序 setData 传不了方法、Date 与 undefined，Vue / React 也好展开。
 * 每次变化给新对象，不原地改。
 */
import { parseCst } from './time.js'

type Json = Record<string, any>

/** 用户令牌：接入方后端签令牌接口的 `data` 原样返回即可。`expires_at` 是东八区 `YYYY-MM-DD HH:mm:ss`。 */
export interface ImToken {
  token: string
  expires_at: string
}

/** `sending` 发送中；`sent` 服务端已接收；`failed` 可 resend；`rejected` 被拉黑或被审核拒绝，不要重发。 */
export type ImMessageStatus = 'sending' | 'sent' | 'failed' | 'rejected'

export type ImConnectionState = 'connecting' | 'connected' | 'disconnected'

export interface ImMessage {
  /** 服务端消息 id；未确认（发送中 / 失败）时为 null。 */
  id: number | null
  /** 客户端生成的幂等 id，重发沿用。 */
  clientMsgId: string
  conversationId: number | null
  /** 会话内序号；未确认时为 null。 */
  seq: number | null
  /** 计数序号：只数正常消息，群变动消息（group_tip）不自增，未读按它算。未确认、老服务端为 null。 */
  cseq: number | null
  from: string
  /** SDK 推导：本人在别的设备发、而本地还不知道会话对方时为空串；群消息恒为空串（看 groupId）。 */
  to: string
  /** 群消息的群号，单聊、客服为 null。 */
  groupId: string | null
  isSelf: boolean
  /** `text` `image` `voice` `file` `video` `location` `user_card`（个人名片） `custom` `recalled` `group_tip`（群变动），将来可能增加，不认识的请兜底显示。 */
  type: string
  /** 按 type 的内容，形状见接入文档 §5.1。 */
  content: Json
  status: ImMessageStatus
  errorCode: string | null
  errorMessage: string | null
  createdAt: number
  /** 本设备按路径发的附件的本地路径。 */
  localPath: string | null
  /** 上传附件的临时链接何时取得，SDK 用它判断要不要续。 */
  urlFetchedAt: number | null
  /** 客服消息的发送者：`agent` / `bot` / `system`（群里 `@system` 的变动消息也是 system）；普通消息为 null。 */
  senderRole: string | null
  /** 机器人发的，内容由 AI 生成，界面上要标识。 */
  isBot: boolean
  isRecalled: boolean
  /** 谁撤回的：`sender` / `agent` / `server` / `admin`（群主或管理员）；没撤回为 null。 */
  recalledBy: string | null
  /** 语音、视频的秒数，其余为 null。 */
  duration: number | null
  /** 文件名，不是文件为 null。 */
  fileName: string | null
  /** 文件、视频的字节数；还没上传完可能为 null。 */
  fileSize: number | null
}

export interface ImMessagePreview {
  seq: number
  from: string
  type: string
  preview: string
  createdAt: number
}

/** 会话对方。资料以接入方自家用户系统为准，这里是 IM 里登记的副本，昵称头像可能是空串。 */
export interface ImPeer {
  userId: string
  nickname: string
  avatarUrl: string
  /** 本人给他设的好友备注，不是好友或没设为空串；有就优先显示。旧服务端没有，恒为空串。 */
  remark: string
}

/** 会话列表里的群信息（我的视角）。 */
export interface ImConversationGroup {
  groupId: string
  /** 可能是空串，请自己拼成员名。 */
  name: string
  avatarUrl: string
  memberCount: number
  /** 我的角色：2 群主、1 管理员、0 成员。 */
  role: ImGroupRole
  /** 我已退群、被移出或群已解散：之后的消息看不到，会话停在退群那条。 */
  quit: boolean
}

export type ImGroupRole = 0 | 1 | 2

export interface ImConversation {
  id: number
  /** `c2c` 单聊 / `service` 客服 / `group` 群，将来可能增加。 */
  type: string
  /** 会话对方；群会话为 null，请判空。 */
  peer: ImPeer | null
  /** 群会话的群信息，其余为 null。判断是不是群用 `group !== null`。 */
  group: ImConversationGroup | null
  /** 群会话里有未读的 @ 我的消息；标已读后变 false。 */
  atMe: boolean
  /** 客服主体标识：平台客服是空串；不是客服会话为 null。 */
  serviceId: string | null
  lastMessage: ImMessagePreview | null
  maxSeq: number
  readSeq: number
  /** 计数序号（群变动消息不计）的上界与已读位置；两项都非 null 时未读 = maxCseq − readCseq，否则按 maxSeq − readSeq（老服务端）。 */
  maxCseq: number | null
  readCseq: number | null
  /** 未读数，群变动消息不计（老服务端计入）。 */
  unread: number
  lastMsgAt: number
  pinnedAt: number | null
  pinned: boolean
  /** 免打扰：unread 照常计数，但不计入总未读。 */
  muted: boolean
  /** 本人清空到的序号。 */
  clearSeq: number
  /** 自己发的 `seq <= peerReadSeq` 的消息对方已读；为 null 时不要显示「已读 / 未读」。 */
  peerReadSeq: number | null
  isService: boolean
}

/** 站点开关。旧版服务端没有的按没开启。 */
export interface ImFeatures {
  /** 撤回时限（分钟），0 = 没开启。 */
  recallMinutes: number
  readReceipt: boolean
  /** 文件大小上限（MB），0 = 不能发。 */
  fileMaxMb: number
  videoMaxMb: number
  /** 只允许好友互发：为 true 时给陌生人发消息会被拒（`IM_NOT_FRIEND`），聊天入口宜提示「加好友后才能聊天」。 */
  friendOnly: boolean
  /** 本人的加好友方式（不是站点开关，同在 /me 里）：0 需要验证、1 任何人直接加、2 不允许任何人加。 */
  addPolicy: ImFriendAddPolicy
  /** 本人是否允许别人通过个人名片加我（不是站点开关，同在 /me 里）；旧服务端没有，按 true。 */
  addByCard: boolean
}

/** 加好友方式：0 需要验证、1 任何人直接加、2 不允许任何人加。 */
export type ImFriendAddPolicy = 0 | 1 | 2

/** 好友。一行 = 我把他当好友；mutual 为 false 表示对方已单向删了我。 */
export interface ImFriend {
  userId: string
  nickname: string
  avatarUrl: string
  /** 备注，没设为空串 */
  remark: string
  /** 本人分组 id；可能残留已删分组的 id，按 friendGroups() 过滤 */
  groupIds: number[]
  mutual: boolean
  createdAt: number
}

export type ImFriendRequestStatus = 'pending' | 'accepted' | 'rejected' | 'expired'

/** 好友申请。userId 是对方：收到的是申请人，发出的是被申请人。 */
export interface ImFriendRequest {
  requestId: number
  userId: string
  nickname: string
  avatarUrl: string
  message: string
  status: ImFriendRequestStatus
  createdAt: number
  updatedAt: number
  /** 申请来源：空串未标注、`card` 通过个人名片。旧服务端恒为空串。 */
  source: '' | 'card'
  /** 推荐人（名片发送者，昵称为当前昵称）；没有推荐人或已注销为 null。可显示成「通过 李四 的名片」。 */
  referrer: { userId: string; nickname: string } | null
}

export interface ImFriendGroup {
  id: number
  name: string
  sort: number
}

/** friend：已经是或直接成为好友；pending：已发申请，requestId 是申请 id。 */
export interface ImAddFriendResult {
  status: 'friend' | 'pending'
  requestId: number | null
}

/** 群资料（我的视角）。 */
export interface ImGroup {
  groupId: string
  conversationId: number
  name: string
  avatarUrl: string
  ownerId: string
  notice: string
  /** 公告发布人，接入方后端发布为 `@system`。 */
  noticeBy: string
  noticeAt: number | null
  /** 全员禁言（群主、管理员不受限）。 */
  muteAll: boolean
  /** 只有群主和管理员能拉人。 */
  inviteAdminOnly: boolean
  memberCount: number
  dismissed: boolean
  createdAt: number
  role: ImGroupRole
  quit: boolean
  /** 我的禁言到期时间，没禁言为 null。 */
  muteUntil: number | null
}

export interface ImGroupMember {
  userId: string
  nickname: string
  avatarUrl: string
  role: ImGroupRole
  muteUntil: number | null
  joinedAt: number
}

/** 拉人时被跳过的人：`not_found` 不存在或已注销、`disabled` 封禁、`blocked` 对方拉黑了你、`not_friend` 站点只允许好友互发而不是好友。 */
export interface ImGroupSkipped {
  userId: string
  reason: string
}

/** 一条搜索结果：conversation 取本地会话，本地还没有的为 null（用 message.conversationId 自己取）。 */
export interface ImSearchHit {
  conversation: ImConversation | null
  message: ImMessage
}

/** 搜索一页结果；nextCursor 为 null 表示没有更多。 */
export interface ImSearchResult {
  items: ImSearchHit[]
  nextCursor: string | null
}

/** 群变动（收到 `group_tip` 消息时发）。action 见接入文档 §5.18，将来可能增加。 */
export interface ImGroupChange {
  conversationId: number
  groupId: string
  action: string
  /** 操作人；接入方后端操作为 `@system`。 */
  operator: string
  targets: string[]
  message: ImMessage
}

/** 发送目标：对方 user_id（单聊、客服号），或群。 */
export type ImTarget = string | { groupId: string }

export interface ImSendProgress {
  clientMsgId: string
  sent: number
  total: number
}

export interface ImTyping {
  conversationId: number
  from: string
  /** true 显示，false 收起。 */
  active: boolean
}

export interface ImBlockItem {
  userId: string
  createdAt: number
  /** 被拉黑方的 IM 昵称、头像；对方没导入过 IM 或服务端早于 v1.30.0 时为空串。 */
  nickname: string
  avatarUrl: string
}

/** searchUser 搜到的人（服务端 ≥ v1.30.0）。 */
export interface ImUserSearchResult {
  userId: string
  nickname: string
  avatarUrl: string
  /** 按哪个字段命中。服务端不返回搜索号本身，界面显示用户输入的那串即可。 */
  matchedBy: 'user_id' | 'search_key'
  /** 他是否已在我的好友列表里。 */
  isFriend: boolean
  /** 搜到的是不是我自己。 */
  isSelf: boolean
}

/** 举报原因编码：色情低俗、诈骗、骚扰辱骂、广告营销、违法违规、其他。 */
export const reportReasons = ['porn', 'fraud', 'harass', 'ad', 'illegal', 'other'] as const
export type ImReportReason = (typeof reportReasons)[number]

export interface ImReportResult {
  reportId: number
  /** true：对同一个人已有待处理的举报，返回的是原单，没有新建 */
  duplicated: boolean
}

export type ImCsStatus = 'none' | 'bot' | 'queued' | 'active'

export interface ImCsState {
  status: ImCsStatus
  sessionId: number
  /** 排队名次（含自己），非排队为 0。 */
  queuePosition: number
  agentsOnline: boolean
  leaveEnabled: boolean
  /** 现在可以给用户「留联系方式」的表单。 */
  canLeave: boolean
}

export interface ImCard {
  title: string
  kind: string | null
  subtitle: string | null
  image: string | null
  fields: { label: string; value: string }[]
  webLink: string | null
  appLink: string | null
  mpPath: string | null
  mpAppid: string | null
}

/** 个人名片（`user_card`）：昵称、头像是发送那一刻的快照，要最新资料按 userId 自己查。 */
export interface ImUserCard {
  userId: string
  nickname: string
  avatarUrl: string
}

// ---------------- 构造与解析（内部） ----------------

type MessageDerived = 'isBot' | 'isRecalled' | 'recalledBy' | 'duration' | 'fileName' | 'fileSize'
export type MessageBase = Omit<ImMessage, MessageDerived>

const numOrNull = (v: unknown) => (typeof v === 'number' ? v : null)
const strOrNull = (v: unknown) => (typeof v === 'string' ? v : null)

export function makeMessage(b: MessageBase): ImMessage {
  const { type, content } = b
  return {
    ...b,
    groupId: b.groupId ?? null, // 老版本落盘的消息没有
    cseq: b.cseq ?? null,
    isBot: b.senderRole === 'bot',
    isRecalled: type === 'recalled',
    recalledBy: type === 'recalled' ? strOrNull(content.by) : null,
    duration: type === 'voice' || type === 'video' ? numOrNull(content.duration) : null,
    fileName: type === 'file' ? strOrNull(content.name) : null,
    fileSize: type === 'file' || type === 'video' ? numOrNull(content.size) : null,
  }
}

export function patchMessage(m: ImMessage, patch: Partial<MessageBase>): ImMessage {
  return makeMessage({ ...m, ...patch })
}

/** 服务端消息没有 to：别人发来的就是我；本人发的取会话对方，不知道时为空串。 */
export function messageFromServer(j: Json, me: string, peerId?: string | null): ImMessage {
  const isSelf = j.from === me
  const content: Json = j.content ?? {}
  const groupId: string | null = j.group_id || null
  return makeMessage({
    id: j.id,
    clientMsgId: j.client_msg_id,
    conversationId: j.conversation_id,
    seq: j.seq,
    cseq: j.cseq ?? null,
    from: j.from,
    to: groupId ? '' : isSelf ? (peerId ?? '') : me,
    groupId,
    isSelf,
    type: j.type,
    content,
    status: 'sent',
    errorCode: null,
    errorMessage: null,
    createdAt: parseCst(j.created_at),
    localPath: null,
    urlFetchedAt: 'attachment_id' in content ? Date.now() : null,
    senderRole: j.sender_role ?? null,
  })
}

type ConversationDerived = 'serviceId' | 'unread' | 'pinned' | 'isService'
export type ConversationBase = Omit<ImConversation, ConversationDerived>

export function makeConversation(b: ConversationBase): ImConversation {
  const maxCseq = b.maxCseq ?? null // 老版本落盘的会话没有
  const readCseq = b.readCseq ?? null
  return {
    ...b,
    group: b.group ?? null, // 老版本落盘的会话没有这两项
    atMe: b.atMe ?? false,
    maxCseq,
    readCseq,
    serviceId: b.peer ? csServiceId(b.peer.userId) : null,
    unread: hasCseq({ maxCseq, readCseq }) ? Math.max(0, maxCseq! - readCseq!) : Math.max(0, b.maxSeq - b.readSeq),
    pinned: b.pinnedAt !== null,
    isService: b.type === 'service',
  }
}

/** 会话按计数序号算未读（新服务端）：maxCseq、readCseq 都非 null。 */
export const hasCseq = (c: { maxCseq?: number | null; readCseq?: number | null }): boolean =>
  c.maxCseq != null && c.readCseq != null

export function patchConversation(c: ImConversation, patch: Partial<ConversationBase>): ImConversation {
  return makeConversation({ ...c, ...patch })
}

export function conversationFromServer(j: Json): ImConversation {
  const last = j.last_message
  return makeConversation({
    id: j.conversation_id,
    type: j.type,
    peer: j.peer
      ? { userId: j.peer.user_id, nickname: j.peer.nickname ?? '', avatarUrl: j.peer.avatar_url ?? '', remark: j.peer.remark ?? '' }
      : null,
    group: j.group
      ? {
          groupId: j.group.group_id, name: j.group.name ?? '', avatarUrl: j.group.avatar_url ?? '',
          memberCount: j.group.member_count ?? 0, role: roleOf(j.group.role), quit: j.group.quit ?? false,
        }
      : null,
    atMe: j.at_me ?? false,
    lastMessage: last
      ? { seq: last.seq, from: last.from, type: last.type, preview: last.preview, createdAt: parseCst(last.created_at) }
      : null,
    maxSeq: j.max_seq,
    readSeq: j.read_seq,
    maxCseq: j.max_cseq ?? null,
    readCseq: j.read_cseq ?? null,
    lastMsgAt: parseCst(j.last_msg_at),
    pinnedAt: j.pinned_at ? parseCst(j.pinned_at) : null,
    muted: j.muted ?? false,
    clearSeq: j.clear_seq ?? 0,
    peerReadSeq: j.peer_read_seq ?? null,
  })
}

const roleOf = (v: unknown): ImGroupRole => (v === 1 || v === 2 ? v : 0)
const timeOrNull = (v: unknown) => (typeof v === 'string' && v ? parseCst(v) : null)

export function groupFromServer(j: Json): ImGroup {
  return {
    groupId: j.group_id,
    conversationId: j.conversation_id,
    name: j.name ?? '',
    avatarUrl: j.avatar_url ?? '',
    ownerId: j.owner_id ?? '',
    notice: j.notice ?? '',
    noticeBy: j.notice_by ?? '',
    noticeAt: timeOrNull(j.notice_at),
    muteAll: j.mute_all ?? false,
    inviteAdminOnly: j.invite_admin_only ?? false,
    memberCount: j.member_count ?? 0,
    dismissed: j.dismissed ?? false,
    createdAt: j.created_at ? parseCst(j.created_at) : 0,
    role: roleOf(j.role),
    quit: j.quit ?? false,
    muteUntil: timeOrNull(j.mute_until),
  }
}

export function groupMemberFromServer(j: Json): ImGroupMember {
  return {
    userId: j.user_id,
    nickname: j.nickname ?? '',
    avatarUrl: j.avatar_url ?? '',
    role: roleOf(j.role),
    muteUntil: timeOrNull(j.mute_until),
    joinedAt: j.joined_at ? parseCst(j.joined_at) : 0,
  }
}

export function featuresFromServer(j: Json): ImFeatures {
  const f: Json = j.features ?? {}
  return {
    recallMinutes: f.recall_minutes ?? 0,
    readReceipt: f.read_receipt ?? false,
    fileMaxMb: f.file_max_mb ?? 0,
    videoMaxMb: f.video_max_mb ?? 0,
    friendOnly: f.friend_only ?? false,
    addPolicy: ([0, 1, 2].includes(j.add_policy) ? j.add_policy : 0) as ImFriendAddPolicy,
    addByCard: j.add_by_card ?? true,
  }
}

export function friendFromServer(j: Json): ImFriend {
  return {
    userId: j.user_id,
    nickname: j.nickname ?? '',
    avatarUrl: j.avatar_url ?? '',
    remark: j.remark ?? '',
    groupIds: Array.isArray(j.group_ids) ? j.group_ids : [],
    mutual: j.mutual ?? false,
    createdAt: j.created_at ? parseCst(j.created_at) : 0,
  }
}

export function friendRequestFromServer(j: Json): ImFriendRequest {
  return {
    requestId: j.request_id,
    userId: j.user_id,
    nickname: j.nickname ?? '',
    avatarUrl: j.avatar_url ?? '',
    message: j.message ?? '',
    status: j.status,
    createdAt: parseCst(j.created_at),
    updatedAt: parseCst(j.updated_at),
    source: j.source === 'card' ? 'card' : '',
    referrer: j.referrer?.user_id ? { userId: j.referrer.user_id, nickname: j.referrer.nickname ?? '' } : null,
  }
}

const CS_STATUS = ['none', 'bot', 'queued', 'active']

export function csStateFromServer(j: Json): ImCsState {
  const status: ImCsStatus = CS_STATUS.includes(j.status) ? j.status : 'none'
  const agentsOnline: boolean = j.agents_online ?? true
  const leaveEnabled: boolean = j.leave_enabled ?? false
  return {
    status,
    sessionId: j.session_id,
    queuePosition: j.queue_position,
    agentsOnline,
    leaveEnabled,
    canLeave: status === 'queued' && !agentsOnline && leaveEnabled,
  }
}

/** 会话预览文字，口径同服务端：text 前 50 字，file 与 user_card 连前缀合计 50，custom 取 desc 不截，不认识的空串。 */
export function previewOf(m: ImMessage): string {
  switch (m.type) {
    case 'text':
      return first50(m.content.text ?? '')
    case 'image':
      return '[图片]'
    case 'voice':
      return '[语音]'
    case 'file':
      return first50(`[文件] ${m.content.name ?? ''}`)
    case 'video':
      return '[视频]'
    case 'recalled':
      return '[消息已撤回]'
    case 'location':
      return '[位置]'
    case 'user_card':
      return first50(`[个人名片] ${m.content.nickname ?? ''}`)
    case 'custom':
      return m.content.desc ?? ''
    case 'group_tip':
      return groupTipPreview(m.content)
    default:
      return ''
  }
}

/** 群变动消息的预览，口径同服务端：人名取 content 的昵称快照 `names`，没有时用 user_id。 */
function groupTipPreview(c: Json): string {
  const name = (id: unknown): string => {
    const n = c.names?.[String(id)]
    return typeof n === 'string' && n !== '' ? n : String(id ?? '')
  }
  const who = c.operator === '@system' ? '系统' : name(c.operator)
  const targets = Array.isArray(c.targets) ? c.targets.map(name).join('、') : ''
  switch (c.action) {
    case 'create':
      return first50(`${who} 创建了群聊`)
    case 'join':
      return first50(`${who} 邀请 ${targets} 加入了群聊`)
    case 'quit':
      return first50(`${targets} 退出了群聊`)
    case 'kick':
      return first50(`${who} 将 ${targets} 移出了群聊`)
    case 'dismiss':
      return '群聊已解散'
    case 'update':
      return first50(typeof c.fields?.name === 'string' ? `${who} 将群名改为「${c.fields.name}」` : `${who} 修改了群资料`)
    case 'notice':
      return first50(`${who} 更新了群公告`)
    case 'role':
      return first50(c.role === 1 ? `${targets} 成为管理员` : `${targets} 不再是管理员`)
    case 'transfer':
      return first50(`${targets} 成为新群主`)
    case 'mute':
      return first50(c.until ? `${targets} 被禁言` : `${targets} 被解除禁言`)
    default:
      return '[群通知]'
  }
}

const first50 = (s: string) => Array.from(s).slice(0, 50).join('')

// ---------------- 对外工具 ----------------

/** 从客服号取主体标识：`@cs` 是空串，`@cs:<主体标识>` 是主体标识，不是客服为 null。 */
export function csServiceId(userId: string): string | null {
  if (userId === '@cs') return ''
  return userId.startsWith('@cs:') ? userId.slice(4) : null
}

/** 客服号，发消息时当对方 id 用；不传主体标识是平台客服。 */
export function csUserId(serviceId?: string | null): string {
  return serviceId ? `@cs:${serviceId}` : '@cs'
}

/** 业务卡片（接入文档 §5.9）；不是 custom、没带卡片或缺 title 为 null，退回显示 desc。 */
export function messageCard(m: Pick<ImMessage, 'type' | 'content'>): ImCard | null {
  const c = m.type === 'custom' ? m.content.data?.im_card : null
  if (!c || typeof c !== 'object' || typeof c.title !== 'string' || !c.title.trim()) return null
  const str = (k: string): string | null => (typeof c[k] === 'string' && c[k] ? c[k] : null)
  const filled = (v: unknown) => typeof v === 'string' && v !== ''
  return {
    title: c.title,
    kind: str('kind'),
    subtitle: str('subtitle'),
    image: str('image'),
    fields: (Array.isArray(c.fields) ? c.fields : [])
      .filter((f: any) => f && filled(f.label) && filled(f.value))
      .map((f: any) => ({ label: f.label, value: f.value })),
    webLink: str('web_link'),
    appLink: str('app_link'),
    mpPath: str('mp_path'),
    mpAppid: str('mp_appid'),
  }
}

/** 个人名片（接入文档 §5.1）；不是 user_card 或缺 user_id 为 null。点开加好友时把 m.id 作为 cardMessageId 传给 addFriend。 */
export function userCardOf(m: Pick<ImMessage, 'type' | 'content'>): ImUserCard | null {
  const c = m.type === 'user_card' ? m.content : null
  if (!c || typeof c.user_id !== 'string' || !c.user_id) return null
  const str = (v: unknown) => (typeof v === 'string' ? v : '')
  return { userId: c.user_id, nickname: str(c.nickname), avatarUrl: str(c.avatar_url) }
}
