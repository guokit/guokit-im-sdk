package imserver

import (
	"context"
	"net/url"
	"strconv"
)

// ConversationSettings 按「用户 + 对方」查会话设置；对方为 @cs 或 @cs:<主体标识> 即客服会话。
// 查不到回 VALIDATION（HTTP 404）。
func (c *Client) ConversationSettings(ctx context.Context, userID, peerID string) (*ConversationSettings, error) {
	return do[ConversationSettings](c, ctx, "GET", prefixIM, convPath(userID, peerID), nil, nil)
}

// SetConversationSettings 改置顶 / 免打扰，至少给一项。
func (c *Client) SetConversationSettings(ctx context.Context, userID, peerID string, in ConversationSettingsInput) (*ConversationSettings, error) {
	return do[ConversationSettings](c, ctx, "PUT", prefixIM, convPath(userID, peerID)+"/settings", nil, in)
}

// ClearConversation 清空该用户这一侧的聊天记录。
func (c *Client) ClearConversation(ctx context.Context, userID, peerID string) (*ConversationSettings, error) {
	return do[ConversationSettings](c, ctx, "POST", prefixIM, convPath(userID, peerID)+"/clear", nil, nil)
}

// DeleteConversation 删除会话：清空 + 从列表移除 + 取消置顶，免打扰保留。
func (c *Client) DeleteConversation(ctx context.Context, userID, peerID string) (*ConversationSettings, error) {
	return do[ConversationSettings](c, ctx, "DELETE", prefixIM, convPath(userID, peerID), nil, nil)
}

func convPath(userID, peerID string) string {
	return "/users/" + escape(userID) + "/conversations/" + escape(peerID)
}

// SendMessage 以 from 的身份给 to 发单聊消息。content 按 msgType 而定（如 text 为 {"text": "…"}），nil 发 {}。
func (c *Client) SendMessage(ctx context.Context, from, to, msgType string, content map[string]any, clientMsgID string) (*Message, error) {
	if content == nil {
		content = map[string]any{}
	}
	body := map[string]any{"from": from, "to": to, "type": msgType, "content": content, "client_msg_id": clientMsgID}
	return do[Message](c, ctx, "POST", prefixIM, "/messages", nil, body)
}

// SendGroupMessageOptions 是 SendGroupMessage 的可选参数。
type SendGroupMessageOptions struct {
	// At 只对 text 有效：被 @ 的 user_id，"@all" 为 @所有人；非空时写进 content.at。
	At []string
}

// SendGroupMessage 以 from 的身份发群消息（from 须在群里，不查禁言，可以 @all）。需服务端 ≥ v1.25.0。
func (c *Client) SendGroupMessage(ctx context.Context, from, groupID, msgType string, content map[string]any, clientMsgID string, opts *SendGroupMessageOptions) (*Message, error) {
	merged := make(map[string]any, len(content)+1) // 复制一份，不改调用方的 map
	for k, v := range content {
		merged[k] = v
	}
	if opts != nil && len(opts.At) > 0 {
		merged["at"] = opts.At
	}
	body := map[string]any{"from": from, "group_id": groupID, "type": msgType, "content": merged, "client_msg_id": clientMsgID}
	return do[Message](c, ctx, "POST", prefixIM, "/messages", nil, body)
}

// RecallMessage 撤回消息：不限时、不看站点开关，用于处理违规内容。不存在回 VALIDATION（HTTP 404）。
func (c *Client) RecallMessage(ctx context.Context, messageID int64) (*Message, error) {
	return do[Message](c, ctx, "POST", prefixIM, "/messages/"+strconv.FormatInt(messageID, 10)+"/recall", nil, nil)
}

// HistoryOptions 是 History 的可选参数。AfterSeq / BeforeSeq 为 nil 不发；Limit 为 0 用默认 30。
type HistoryOptions struct {
	AfterSeq  *int64
	BeforeSeq *int64
	Limit     int
}

// History 是会话的消息一页（审计用，不受成员身份限制），Items 按 seq 升序。
func (c *Client) History(ctx context.Context, conversationID int64, opts *HistoryOptions) (*MessagePage, error) {
	limit := 30
	q := url.Values{}
	if opts != nil {
		if opts.Limit != 0 {
			limit = opts.Limit
		}
		if opts.AfterSeq != nil {
			q.Set("after_seq", strconv.FormatInt(*opts.AfterSeq, 10))
		}
		if opts.BeforeSeq != nil {
			q.Set("before_seq", strconv.FormatInt(*opts.BeforeSeq, 10))
		}
	}
	q.Set("limit", strconv.Itoa(limit))
	return do[MessagePage](c, ctx, "GET", prefixIM, "/conversations/"+strconv.FormatInt(conversationID, 10)+"/messages", q, nil)
}
