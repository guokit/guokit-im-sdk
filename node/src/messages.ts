import { rawurlencode } from './client.js'
import { bool, list, toConversationSettings, toMessage, type ConversationSettings, type Json, type Message, type MessagePage } from './models.js'
import { UserMethods } from './users.js'

const convPath = (userId: string, peerId: string) =>
  '/users/' + rawurlencode(userId) + '/conversations/' + rawurlencode(peerId)

/** 内部：会话设置、消息、历史。 */
export class MessageMethods extends UserMethods {
  /** 按「用户 + 对方」查会话设置；对方为 `@cs` 或 `@cs:<主体标识>` 即客服会话。查不到抛 `VALIDATION`（HTTP 404）。 */
  async conversationSettings(userId: string, peerId: string): Promise<ConversationSettings> {
    return toConversationSettings(await this.call('GET', convPath(userId, peerId)))
  }

  /** 改置顶 / 免打扰，至少给一项。 */
  async setConversationSettings(userId: string, peerId: string, settings: { pinned?: boolean; muted?: boolean }): Promise<ConversationSettings> {
    const body: Record<string, boolean> = {}
    if (settings.pinned !== undefined) body.pinned = settings.pinned
    if (settings.muted !== undefined) body.muted = settings.muted
    return toConversationSettings(await this.call('PUT', convPath(userId, peerId) + '/settings', { body }))
  }

  /** 清空该用户这一侧的聊天记录。 */
  async clearConversation(userId: string, peerId: string): Promise<ConversationSettings> {
    return toConversationSettings(await this.call('POST', convPath(userId, peerId) + '/clear'))
  }

  /** 删除会话：清空 + 从列表移除 + 取消置顶，免打扰保留。 */
  async deleteConversation(userId: string, peerId: string): Promise<ConversationSettings> {
    return toConversationSettings(await this.call('DELETE', convPath(userId, peerId)))
  }

  /** 以 `from` 的身份给 `to` 发单聊消息；`clientMsgId` 是幂等键，重发沿用。 */
  async sendMessage(from: string, to: string, type: string, content: Json, clientMsgId: string): Promise<Message> {
    const d = await this.call('POST', '/messages', {
      body: { from, to, type, content: { ...content }, client_msg_id: clientMsgId },
    })
    return toMessage(d)
  }

  /**
   * 以某用户身份发群消息（`from` 须在群里，不查禁言，可以 @all）。`at` 只对 text 有效：被 @ 的 user_id，`@all` 为 @所有人。
   * 需服务端 ≥ v1.25.0。
   */
  async sendGroupMessage(from: string, groupId: string, type: string, content: Json, clientMsgId: string, options: { at?: string[] } = {}): Promise<Message> {
    const c: Json = { ...content }
    if (options.at && options.at.length > 0) c.at = [...options.at]
    const d = await this.call('POST', '/messages', {
      body: { from, group_id: groupId, type, content: c, client_msg_id: clientMsgId },
    })
    return toMessage(d)
  }

  /** 撤回消息：不限时、不看站点开关，用于处理违规内容。不存在抛 `VALIDATION`（HTTP 404）。 */
  async recallMessage(messageId: number): Promise<Message> {
    return toMessage(await this.call('POST', '/messages/' + messageId + '/recall'))
  }

  /** 会话消息（服务端审计查询），按 seq 升序；`limit` 默认 30。 */
  async history(conversationId: number, options: { afterSeq?: number; beforeSeq?: number; limit?: number } = {}): Promise<MessagePage> {
    const d = await this.call('GET', '/conversations/' + conversationId + '/messages', {
      query: { limit: options.limit ?? 30, after_seq: options.afterSeq, before_seq: options.beforeSeq },
    })
    return { items: list(d.items, toMessage), hasMore: bool(d.has_more) }
  }
}
