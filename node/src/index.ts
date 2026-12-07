import { ServiceMethods } from './services.js'

/**
 * IM 服务端接口客户端：`new ImServerClient({ baseUrl, apiKey, timeoutMs: 5000 })`。
 * 每个方法返回类型化的结果，失败抛 `ImError`。方法按组写在 users.ts → messages.ts → groups.ts → services.ts，
 * 经继承合成这一个类。
 */
export class ImServerClient extends ServiceMethods {}

export { ImError } from './errors.js'
export type { ImServerClientOptions } from './client.js'
export { callbackAck, callbackAllow, callbackReject, verifyCallback, type CallbackEvent, type VerifyCallbackOptions } from './callback.js'
export type {
  AddGroupMembersResult, AgentRef, BlockItem, BlockPage, ConversationSettings, CountResult, CreateGroupOptions, CreateGroupResult,
  ExportBlock, ExportConversation, ExportDevice, ExportFriend, ExportFriendGroup, ExportFriendRequest, ExportMessagePage,
  ExportUserProfile, ExportedMessage, FriendItem, FriendPage, FriendPair, Group, GroupMember, GroupMemberPage, GroupMemberRole,
  GroupPage, GroupSkipped, ImportServiceInput, ImportServicesResult, Json, Message, MessagePage, PingResult, ReplaceAgentsResult,
  ServiceAgent, ServiceAgentInput, ServiceItem, ServicePage, ServiceRef, ServiceSession, ServiceSettings, ServiceStatus,
  ServiceSummary, Token, UpdateGroupFields, UserExport, UserIdData, UserInput, UserStatus,
} from './models.js'
