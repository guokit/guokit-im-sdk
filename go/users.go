package imserver

import (
	"context"
	"net/url"
	"strconv"
)

// Ping 是连通与 API Key 自检，返回当前接入应用。
func (c *Client) Ping(ctx context.Context) (*PingResult, error) {
	return do[PingResult](c, ctx, "GET", prefixIM, "/ping", nil, nil)
}

// UpsertUserOptions 是 UpsertUser 的可选参数。
type UpsertUserOptions struct {
	// SearchKey 是搜索号（服务端 ≥ v1.30.0）：nil 不改、指向空串清掉；已被别人占用回 IM_SEARCH_KEY_TAKEN。
	SearchKey *string
}

// UpsertUser 导入或更新单个用户。
func (c *Client) UpsertUser(ctx context.Context, userID, nickname, avatarURL string, opts *UpsertUserOptions) (*UserIDData, error) {
	body := map[string]any{"nickname": nickname, "avatar_url": avatarURL}
	if opts != nil && opts.SearchKey != nil {
		body["search_key"] = *opts.SearchKey
	}
	return do[UserIDData](c, ctx, "PUT", prefixIM, "/users/"+escape(userID), nil, body)
}

// ImportUsers 批量导入 1–100 个用户，任一项不合法整批拒绝；任一项搜索号被占用整批回滚并回 IM_SEARCH_KEY_TAKEN。
func (c *Client) ImportUsers(ctx context.Context, users []UserInput) (*CountResult, error) {
	if users == nil {
		users = []UserInput{}
	}
	return do[CountResult](c, ctx, "POST", prefixIM, "/users/batch", nil, map[string]any{"users": users})
}

// OnlineStatus 批量查询在线状态（1–100 个），返回 userID → 是否在线；不存在、被封禁的用户为 false。
// 返回的是 Go map，不保留请求顺序（PHP 版按请求顺序）。这是在线状态的权威来源，user_state 回调只是提醒。
func (c *Client) OnlineStatus(ctx context.Context, userIDs []string) (map[string]bool, error) {
	if userIDs == nil {
		userIDs = []string{}
	}
	var data struct {
		Items []struct {
			UserID string `json:"user_id"`
			Online bool   `json:"online"`
		} `json:"items"`
	}
	if err := c.call(ctx, "POST", prefixIM, "/users/online", nil, map[string]any{"user_ids": userIDs}, &data); err != nil {
		return nil, err
	}
	out := make(map[string]bool, len(data.Items))
	for _, it := range data.Items {
		out[it.UserID] = it.Online
	}
	return out, nil
}

// IssueToken 给用户签令牌。
func (c *Client) IssueToken(ctx context.Context, userID string) (*Token, error) {
	return do[Token](c, ctx, "POST", prefixIM, "/users/"+escape(userID)+"/token", nil, nil)
}

// SetUserStatus 设用户状态：0 封禁，1 正常。
func (c *Client) SetUserStatus(ctx context.Context, userID string, status int) (*UserStatus, error) {
	return do[UserStatus](c, ctx, "PATCH", prefixIM, "/users/"+escape(userID), nil, map[string]any{"status": status})
}

// Kick 让用户的全部连接下线。
func (c *Client) Kick(ctx context.Context, userID string) (*UserIDData, error) {
	return do[UserIDData](c, ctx, "POST", prefixIM, "/users/"+escape(userID)+"/kick", nil, nil)
}

// DeleteUser 注销用户：立即执行、不可恢复，幂等。要导出请先调 ExportUser / ExportMessages。需服务端 ≥ v1.23.0。
func (c *Client) DeleteUser(ctx context.Context, userID string) error {
	return c.call(ctx, "DELETE", prefixIM, "/users/"+escape(userID), nil, nil, nil)
}

// ExportUser 导出用户资料、全部会话、黑名单、好友与设备。需服务端 ≥ v1.23.0。
func (c *Client) ExportUser(ctx context.Context, userID string) (*UserExport, error) {
	return do[UserExport](c, ctx, "GET", prefixIM, "/users/"+escape(userID)+"/export", nil, nil)
}

// ExportMessages 导出用户自己发出的消息一页（Limit 默认 100）。需服务端 ≥ v1.23.0。
func (c *Client) ExportMessages(ctx context.Context, userID string, opts *CursorOptions) (*ExportMessagePage, error) {
	return do[ExportMessagePage](c, ctx, "GET", prefixIM, "/users/"+escape(userID)+"/export/messages", cursorQuery(opts, 100), nil)
}

// Block 让 userID 拉黑 target，幂等。
func (c *Client) Block(ctx context.Context, userID, target string) error {
	return c.call(ctx, "PUT", prefixIM, blockPath(userID, target), nil, nil, nil)
}

// Unblock 让 userID 取消拉黑 target，幂等。
func (c *Client) Unblock(ctx context.Context, userID, target string) error {
	return c.call(ctx, "DELETE", prefixIM, blockPath(userID, target), nil, nil, nil)
}

// BlocksOptions 是 Blocks 的可选参数，Limit 为 0 用默认 50。
type BlocksOptions struct {
	Offset int
	Limit  int
}

// Blocks 是 userID 的黑名单一页。
func (c *Client) Blocks(ctx context.Context, userID string, opts *BlocksOptions) (*BlockPage, error) {
	offset, limit := 0, 50
	if opts != nil {
		offset = opts.Offset
		if opts.Limit != 0 {
			limit = opts.Limit
		}
	}
	q := url.Values{"offset": {strconv.Itoa(offset)}, "limit": {strconv.Itoa(limit)}}
	return do[BlockPage](c, ctx, "GET", prefixIM, "/users/"+escape(userID)+"/blocks", q, nil)
}

func blockPath(userID, target string) string {
	return "/users/" + escape(userID) + "/blocks/" + escape(target)
}

// AddFriendOptions 是 AddFriend 的可选参数。
type AddFriendOptions struct {
	Remark string // 非空时设 userID 一侧的备注
}

// AddFriend 建立双向好友，不看加好友方式与黑名单；双方须已导入、未注销且是普通用户。幂等。
// 返回 userID 一侧的好友项。
func (c *Client) AddFriend(ctx context.Context, userID, target string, opts *AddFriendOptions) (*FriendItem, error) {
	var body any
	if opts != nil && opts.Remark != "" {
		body = map[string]any{"remark": opts.Remark}
	}
	return do[FriendItem](c, ctx, "PUT", prefixIM, friendPath(userID, target), nil, body)
}

// RemoveFriendOptions 是 RemoveFriend 的可选参数。
type RemoveFriendOptions struct {
	Both bool // true 时双向都删，默认只删 userID 一侧
}

// RemoveFriend 解除好友，幂等。
func (c *Client) RemoveFriend(ctx context.Context, userID, target string, opts *RemoveFriendOptions) error {
	var q url.Values
	if opts != nil && opts.Both {
		q = url.Values{"both": {"true"}}
	}
	return c.call(ctx, "DELETE", prefixIM, friendPath(userID, target), q, nil, nil)
}

// ImportFriends 批量建立好友，1–100 对，每对双向建立，任一不合法整批拒绝。
func (c *Client) ImportFriends(ctx context.Context, pairs []FriendPair) (*CountResult, error) {
	if pairs == nil {
		pairs = []FriendPair{}
	}
	return do[CountResult](c, ctx, "POST", prefixIM, "/friends/batch", nil, map[string]any{"pairs": pairs})
}

// Friends 是好友列表一页，按 user_id 升序（Limit 默认 200）。
func (c *Client) Friends(ctx context.Context, userID string, opts *CursorOptions) (*FriendPage, error) {
	return do[FriendPage](c, ctx, "GET", prefixIM, "/users/"+escape(userID)+"/friends", cursorQuery(opts, 200), nil)
}

func friendPath(userID, target string) string {
	return "/users/" + escape(userID) + "/friends/" + escape(target)
}
