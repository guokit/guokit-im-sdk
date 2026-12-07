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

// ---- 群 ----

// Group 是群资料。Role（0 成员 / 1 管理员 / 2 群主）与 Quit（已退群）只有 CreateGroup（Role 恒为 2）
// 与 UserGroups 的项带（UserGroups 只列在群的，Quit 恒为 false），其余场景为零值。
type Group struct {
	GroupID         string  `json:"group_id"`
	ConversationID  int64   `json:"conversation_id"`
	Name            string  `json:"name"`
	AvatarURL       string  `json:"avatar_url"`
	OwnerID         string  `json:"owner_id"`
	Notice          string  `json:"notice"`
	NoticeBy        string  `json:"notice_by"` // 开放接口发布为 @system
	NoticeAt        *string `json:"notice_at"`
	MuteAll         bool    `json:"mute_all"`
	InviteAdminOnly bool    `json:"invite_admin_only"`
	MemberCount     int     `json:"member_count"`
	Dismissed       bool    `json:"dismissed"`
	CreatedAt       string  `json:"created_at"`
	Role            int     `json:"role"`
	Quit            bool    `json:"quit"`
}

// GroupSkipped 是没拉进群的人。Reason 为 not_found / disabled（服务端接口以系统身份操作，不会出现客户端的 blocked / not_friend）。
type GroupSkipped struct {
	UserID string `json:"user_id"`
	Reason string `json:"reason"`
}

// CreateGroupResult 是 CreateGroup 的返回。
type CreateGroupResult struct {
	Group   Group          `json:"group"`
	Skipped []GroupSkipped `json:"skipped"`
}

// UpdateGroupInput 是 UpdateGroup 的入参，nil 不改，至少给一项。
type UpdateGroupInput struct {
	Name            *string `json:"name,omitempty"`
	AvatarURL       *string `json:"avatar_url,omitempty"`
	Notice          *string `json:"notice,omitempty"`
	MuteAll         *bool   `json:"mute_all,omitempty"`
	InviteAdminOnly *bool   `json:"invite_admin_only,omitempty"`
}

// GroupMember 是群成员。Role 0 成员 / 1 管理员 / 2 群主；MuteUntil 没禁言为 nil。
type GroupMember struct {
	UserID    string  `json:"user_id"`
	Nickname  string  `json:"nickname"`
	AvatarURL string  `json:"avatar_url"`
	Role      int     `json:"role"`
	MuteUntil *string `json:"mute_until"`
	JoinedAt  string  `json:"joined_at"`
}

// GroupMemberPage 是 GroupMembers 的返回，NextCursor 为空串即没有下一页。
type GroupMemberPage struct {
	Items      []GroupMember `json:"items"`
	NextCursor string        `json:"next_cursor"`
}

// AddGroupMembersResult 是 AddGroupMembers 的返回。
type AddGroupMembersResult struct {
	Added   []string       `json:"added"`
	Skipped []GroupSkipped `json:"skipped"`
}

// SetGroupMemberInput 是 SetGroupMember 的入参，nil 不改，至少给一项。
type SetGroupMemberInput struct {
	Role        *int `json:"role,omitempty"`         // 0 成员 / 1 管理员；转让群主用 TransferGroup
	MuteMinutes *int `json:"mute_minutes,omitempty"` // 0–43200，0 解除禁言
}

// GroupMemberRole 是 SetGroupMember 的返回。
type GroupMemberRole struct {
	UserID    string  `json:"user_id"`
	Role      int     `json:"role"`
	MuteUntil *string `json:"mute_until"`
}

// GroupPage 是 UserGroups 的返回，NextCursor 为空串即没有下一页。
type GroupPage struct {
	Items      []Group `json:"items"`
	NextCursor string  `json:"next_cursor"`
}

// ---- 客服 ----

// ServiceSettings 是客服主体自己的设置；nil 的项用站点设置，文案给空串是不发。
type ServiceSettings struct {
	WelcomeText    *string `json:"welcome_text,omitempty"`
	QueueText      *string `json:"queue_text,omitempty"`
	OfflineText    *string `json:"offline_text,omitempty"`
	TimeoutText    *string `json:"timeout_text,omitempty"`    // 超时自动结束时的提示（v1.21.0 起）
	TransferText   *string `json:"transfer_text,omitempty"`   // 转接、同事接管时的提示（v1.21.0 起）
	TimeoutMinutes *int    `json:"timeout_minutes,omitempty"` // 1–1440
	RatingEnabled  *bool   `json:"rating_enabled,omitempty"`
	VisitorEnabled *bool   `json:"visitor_enabled,omitempty"` // 是否允许没登录的网页访客咨询，默认不允许
}

// AgentInput 是 ReplaceServiceAgents 与 ImportServices 里的一名坐席。MaxConcurrent 为 nil 时新建缺省 5、已有的不改。
type AgentInput struct {
	ExternalID    string `json:"external_id"`
	Nickname      string `json:"nickname"`
	MaxConcurrent *int   `json:"max_concurrent,omitempty"`
}

// ServiceInput 是 ImportServices 的一个主体。Settings 为 nil 不改已有设置。
type ServiceInput struct {
	ServiceID string           `json:"service_id"`
	Name      string           `json:"name"`
	AvatarURL string           `json:"avatar_url"`
	Settings  *ServiceSettings `json:"settings,omitempty"`
	Agents    []AgentInput     `json:"agents,omitempty"`
}

// ServiceRef 是 UpsertService 的返回。UserID 为 @cs:<主体标识>。
type ServiceRef struct {
	ServiceID string `json:"service_id"`
	UserID    string `json:"user_id"`
}

// ServiceStatus 是 SetServiceStatus 的返回。
type ServiceStatus struct {
	ServiceID string `json:"service_id"`
	Status    int    `json:"status"`
}

// ServiceSummary 是主体资料与此刻的接待情况。Status 为你方启停，Blocked 为平台停用（1 停用）。
type ServiceSummary struct {
	ServiceID    string          `json:"service_id"`
	UserID       string          `json:"user_id"`
	Name         string          `json:"name"`
	AvatarURL    string          `json:"avatar_url"`
	Status       int             `json:"status"`
	Blocked      int             `json:"blocked"`
	Settings     ServiceSettings `json:"settings"`
	Agents       int             `json:"agents"`
	AgentsOnline int             `json:"agents_online"`
	QueueCount   int             `json:"queue_count"`
}

// ServiceItem 是主体列表的一项。
type ServiceItem struct {
	ServiceID string `json:"service_id"`
	Name      string `json:"name"`
	Status    int    `json:"status"`
	Blocked   int    `json:"blocked"`
	UpdatedAt string `json:"updated_at"`
}

// ServicePage 是 Services 的返回，NextCursor 为空串即没有下一页。
type ServicePage struct {
	Items      []ServiceItem `json:"items"`
	NextCursor string        `json:"next_cursor"`
}

// ServiceAgent 是主体的一名在职坐席。Status 为 online / away / offline（坐席自己设的），Connected 为此刻是否连着。
type ServiceAgent struct {
	ExternalID    string `json:"external_id"`
	Nickname      string `json:"nickname"`
	AgentID       int64  `json:"agent_id"`
	MaxConcurrent int    `json:"max_concurrent"`
	Status        string `json:"status"`
	Connected     bool   `json:"connected"`
}

// ReplaceAgentsResult 是坐席整份替换改了几个。
type ReplaceAgentsResult struct {
	Added   int `json:"added"`
	Updated int `json:"updated"`
	Removed int `json:"removed"`
}

// ServiceSession 是一条未结束的接待。Status 为 queued 排队中 / bot 机器人接待中 / active 人工接待中；排队中的 AgentExternalID 为空串。
type ServiceSession struct {
	SessionID       int64   `json:"session_id"`
	UserID          string  `json:"user_id"`
	Status          string  `json:"status"`
	AgentExternalID string  `json:"agent_external_id"`
	AgentOnline     bool    `json:"agent_online"`
	Unread          int64   `json:"unread"`
	QueuedAt        string  `json:"queued_at"`
	LastMsgAt       *string `json:"last_msg_at"`
}

// ImportServicesResult 是 ImportServices 写入的主体数与坐席数。
type ImportServicesResult struct {
	Services int `json:"services"`
	Agents   int `json:"agents"`
}

// AgentRef 是 UpsertServiceAgent 与 RemoveServiceAgent 的返回；后者没有 AgentID（为 0）。
type AgentRef struct {
	ServiceID  string `json:"service_id"`
	ExternalID string `json:"external_id"`
	AgentID    int64  `json:"agent_id,omitempty"`
}
