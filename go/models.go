package imserver

// 时间字段都是服务端的 "Y-m-d H:i:s"（东八区）字符串，不转 time.Time；可空的用 *string，nil 即 JSON null。
// 服务端多出来的字段一律忽略。

// PingResult 是 Ping 的返回：当前 API Key 所属的接入应用。
type PingResult struct {
	AppID int64  `json:"app_id"`
	Name  string `json:"name"`
}

// UserInput 是 ImportUsers 的一项。SearchKey 为 nil 不改，指向空串清掉。
type UserInput struct {
	UserID    string  `json:"user_id"`
	Nickname  string  `json:"nickname"`
	AvatarURL string  `json:"avatar_url"`
	SearchKey *string `json:"search_key,omitempty"`
}

// UserIDData 是 UpsertUser、Kick 的返回。
type UserIDData struct {
	UserID string `json:"user_id"`
}

// CountResult 是批量导入的写入条数。
type CountResult struct {
	Count int `json:"count"`
}

// Token 是用户（或坐席）令牌。
type Token struct {
	Token     string `json:"token"`
	ExpiresAt string `json:"expires_at"`
}

// UserStatus 是 SetUserStatus 的返回：0 封禁，1 正常。
type UserStatus struct {
	UserID string `json:"user_id"`
	Status int    `json:"status"`
}

// UserExport 是 ExportUser 的返回：资料、全部会话（含本人删除的）、黑名单、好友、好友分组、发出的好友申请与设备。
type UserExport struct {
	User           ExportUserInfo        `json:"user"`
	Conversations  []ExportConversation  `json:"conversations"`
	Blocks         []ExportBlock         `json:"blocks"`
	Friends        []ExportFriend        `json:"friends"`
	FriendGroups   []ExportFriendGroup   `json:"friend_groups"`
	FriendRequests []ExportFriendRequest `json:"friend_requests"`
	Devices        []ExportDevice        `json:"devices"`
}

// ExportUserInfo 是导出里的用户资料。
type ExportUserInfo struct {
	UserID    string `json:"user_id"`
	Nickname  string `json:"nickname"`
	AvatarURL string `json:"avatar_url"`
	Status    int    `json:"status"`
	CreatedAt string `json:"created_at"`
}

// ExportConversation 是导出里的一个会话。Type 为 c2c / service / group；
// GroupID、GroupName、Role、Quit 只有群会话带，其余会话为零值。
type ExportConversation struct {
	ConversationID int64   `json:"conversation_id"`
	Type           string  `json:"type"`
	PeerUserID     string  `json:"peer_user_id"`
	LastMsgAt      *string `json:"last_msg_at"`
	Pinned         bool    `json:"pinned"`
	Muted          bool    `json:"muted"`
	Visible        bool    `json:"visible"` // false 表示本人已删除该会话
	GroupID        string  `json:"group_id,omitempty"`
	GroupName      string  `json:"group_name,omitempty"`
	Role           int     `json:"role,omitempty"`
	Quit           bool    `json:"quit,omitempty"`
}

// ExportBlock 是导出里的一条黑名单（只有 user_id 与拉黑时间，不同于 BlockItem）。
type ExportBlock struct {
	UserID    string `json:"user_id"`
	CreatedAt string `json:"created_at"`
}

// ExportFriend 是导出里的一个好友。Source 为 request / server。
type ExportFriend struct {
	UserID    string  `json:"user_id"`
	Remark    string  `json:"remark"`
	GroupIDs  []int64 `json:"group_ids"`
	Source    string  `json:"source"`
	CreatedAt string  `json:"created_at"`
}

// ExportFriendGroup 是导出里的一个好友分组。
type ExportFriendGroup struct {
	ID        int64  `json:"id"`
	Name      string `json:"name"`
	Sort      int    `json:"sort"`
	CreatedAt string `json:"created_at"`
}

// ExportFriendRequest 是导出里他发出的一条好友申请。Status 为 pending / accepted / rejected / expired。
type ExportFriendRequest struct {
	UserID         string `json:"user_id"`
	Message        string `json:"message"`
	Source         string `json:"source"`
	ReferrerUserID string `json:"referrer_user_id"`
	Status         string `json:"status"`
	CreatedAt      string `json:"created_at"`
	UpdatedAt      string `json:"updated_at"`
}

// ExportDevice 是导出里的一台推送设备。
type ExportDevice struct {
	Platform   string `json:"platform"`
	DeviceID   string `json:"device_id"`
	AppVersion string `json:"app_version"`
	LastSeenAt string `json:"last_seen_at"`
	CreatedAt  string `json:"created_at"`
}

// Message 是消息对象。Content 按 Type 而定，保持通用 JSON（数字解成 float64）；
// GroupID 只有群消息带，SenderRole 只有客服消息与群里 @system 的消息带。
type Message struct {
	ID             int64          `json:"id"`
	ConversationID int64          `json:"conversation_id"`
	Seq            int64          `json:"seq"`
	Cseq           int64          `json:"cseq"`
	From           string         `json:"from"`
	GroupID        string         `json:"group_id,omitempty"`
	Type           string         `json:"type"`
	Content        map[string]any `json:"content"`
	ClientMsgID    string         `json:"client_msg_id"`
	SenderRole     string         `json:"sender_role,omitempty"`
	CreatedAt      string         `json:"created_at"`
}

// MessagePage 是 History 的返回，Items 按 seq 升序。
type MessagePage struct {
	Items   []Message `json:"items"`
	HasMore bool      `json:"has_more"`
}

// ExportedMessage 是导出的消息原文：撤回的保留原 Type 与 Content，另带撤回时间与撤回方。
type ExportedMessage struct {
	Message
	RecalledAt *string `json:"recalled_at"`
	RecalledBy string  `json:"recalled_by"`
}

// ExportMessagePage 是 ExportMessages 的返回，NextCursor 为空串即没有下一页。
type ExportMessagePage struct {
	Items      []ExportedMessage `json:"items"`
	NextCursor string            `json:"next_cursor"`
}

// BlockItem 是黑名单的一项；被拉黑方不在 IM 用户里时昵称头像为空串。
type BlockItem struct {
	UserID    string `json:"user_id"`
	Nickname  string `json:"nickname"`
	AvatarURL string `json:"avatar_url"`
	CreatedAt string `json:"created_at"`
}

// BlockPage 是 Blocks 的返回。
type BlockPage struct {
	Items   []BlockItem `json:"items"`
	HasMore bool        `json:"has_more"`
}

// FriendPair 是 ImportFriends 的一对，双向建立。
type FriendPair struct {
	UserID   string `json:"user_id"`
	FriendID string `json:"friend_id"`
}

// FriendItem 是好友项。Mutual 为对方是否也把我当好友。
type FriendItem struct {
	UserID    string  `json:"user_id"`
	Nickname  string  `json:"nickname"`
	AvatarURL string  `json:"avatar_url"`
	Remark    string  `json:"remark"`
	GroupIDs  []int64 `json:"group_ids"`
	Mutual    bool    `json:"mutual"`
	CreatedAt string  `json:"created_at"`
}

// FriendPage 是 Friends 的返回，NextCursor 为空串即没有下一页。
type FriendPage struct {
	Items      []FriendItem `json:"items"`
	NextCursor string       `json:"next_cursor"`
}

// ConversationSettings 是某用户在某会话里的设置。群会话 PeerUserID 为空串、带 GroupID。
type ConversationSettings struct {
	ConversationID int64   `json:"conversation_id"`
	PeerUserID     string  `json:"peer_user_id"`
	GroupID        string  `json:"group_id,omitempty"`
	Pinned         bool    `json:"pinned"`
	PinnedAt       *string `json:"pinned_at"`
	Muted          bool    `json:"muted"`
	ClearSeq       int64   `json:"clear_seq"`
	Unread         int64   `json:"unread"`
	Visible        bool    `json:"visible"` // 删除后为 false，有新消息时恢复
}

// ConversationSettingsInput 是 SetConversationSettings 的入参，至少给一项；nil 不改。
type ConversationSettingsInput struct {
	Pinned *bool `json:"pinned,omitempty"`
	Muted  *bool `json:"muted,omitempty"`
}
