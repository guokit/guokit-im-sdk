import { MessageMethods } from './messages.js'

/**
 * IM 服务端接口客户端：`new ImServerClient({ baseUrl, apiKey, timeoutMs: 5000 })`。
 * 每个方法返回类型化的结果，失败抛 `ImError`。方法按组写在 users.ts、messages.ts … 里，经继承合成这一个类。
 */
export class ImServerClient extends MessageMethods {}

export { ImError } from './errors.js'
export type { ImServerClientOptions } from './client.js'
export { callbackAck, callbackAllow, callbackReject, verifyCallback, type CallbackEvent, type VerifyCallbackOptions } from './callback.js'
export type {
  BlockItem, BlockPage, ConversationSettings, CountResult, ExportBlock, ExportConversation, ExportDevice, ExportFriend,
  ExportFriendGroup, ExportFriendRequest, ExportMessagePage, ExportUserProfile, ExportedMessage, FriendItem, FriendPage,
  FriendPair, Json, Message, MessagePage, PingResult, Token, UserExport, UserIdData, UserInput, UserStatus,
} from './models.js'
