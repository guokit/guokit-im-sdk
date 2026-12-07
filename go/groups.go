package imserver

import "context"

// 群组方法需服务端 ≥ v1.25.0，均以系统身份操作（不查角色）。

// CreateGroupOptions 是 CreateGroup 的可选参数，零值不发。
type CreateGroupOptions struct {
	GroupID   string   `json:"group_id,omitempty"`   // 不给生成 g+16 位随机；已占用回 VALIDATION
	Name      string   `json:"name,omitempty"`       // 可为空，App 自己拼成员名
	AvatarURL string   `json:"avatar_url,omitempty"` // http(s) 链接
	Members   []string `json:"members,omitempty"`    // 首批成员，不含群主，≤50
}

// CreateGroup 建群（不查黑名单与好友，不受每人建群上限限制）。拉不进来的人在 Skipped 里。
func (c *Client) CreateGroup(ctx context.Context, ownerID string, opts *CreateGroupOptions) (*CreateGroupResult, error) {
	body := struct {
		OwnerID string `json:"owner_id"`
		CreateGroupOptions
	}{OwnerID: ownerID}
	if opts != nil {
		body.CreateGroupOptions = *opts
	}
	return do[CreateGroupResult](c, ctx, "POST", prefixIM, "/groups", nil, body)
}

// Group 取群资料；已解散的照样返回（Dismissed 为 true），群号不存在回 IM_GROUP_NOT_FOUND。
func (c *Client) Group(ctx context.Context, groupID string) (*Group, error) {
	return do[Group](c, ctx, "GET", prefixIM, groupPath(groupID), nil, nil)
}

// UpdateGroup 改群资料与公告，只改给了的字段，至少一项。
func (c *Client) UpdateGroup(ctx context.Context, groupID string, fields UpdateGroupInput) (*Group, error) {
	return do[Group](c, ctx, "PUT", prefixIM, groupPath(groupID), nil, fields)
}

// DismissGroup 解散群：全员退出，聊天记录保留。
func (c *Client) DismissGroup(ctx context.Context, groupID string) error {
	return c.call(ctx, "DELETE", prefixIM, groupPath(groupID), nil, nil, nil)
}

// GroupMembers 是在群成员一页，按进群先后（Limit 默认 50）。
func (c *Client) GroupMembers(ctx context.Context, groupID string, opts *CursorOptions) (*GroupMemberPage, error) {
	return do[GroupMemberPage](c, ctx, "GET", prefixIM, groupPath(groupID)+"/members", cursorQuery(opts, 50), nil)
}

// AddGroupMembers 拉人进群，1–50 人；加完超人数上限整批回 IM_GROUP_FULL。
func (c *Client) AddGroupMembers(ctx context.Context, groupID string, userIDs []string) (*AddGroupMembersResult, error) {
	if userIDs == nil {
		userIDs = []string{}
	}
	return do[AddGroupMembersResult](c, ctx, "POST", prefixIM, groupPath(groupID)+"/members", nil, map[string]any{"user_ids": userIDs})
}

// RemoveGroupMember 移出群成员；群主不能移出（先转让）。
func (c *Client) RemoveGroupMember(ctx context.Context, groupID, userID string) error {
	return c.call(ctx, "DELETE", prefixIM, groupMemberPath(groupID, userID), nil, nil, nil)
}

// SetGroupMember 设成员角色或禁言，至少给一项。
func (c *Client) SetGroupMember(ctx context.Context, groupID, userID string, in SetGroupMemberInput) (*GroupMemberRole, error) {
	return do[GroupMemberRole](c, ctx, "PUT", prefixIM, groupMemberPath(groupID, userID), nil, in)
}

// TransferGroup 转让群主给 userID，原群主变成员。
func (c *Client) TransferGroup(ctx context.Context, groupID, userID string) error {
	return c.call(ctx, "POST", prefixIM, groupPath(groupID)+"/transfer", nil, map[string]any{"user_id": userID}, nil)
}

// UserGroups 是该用户在的群一页（已退、已解散的不列），每项带他的 Role（Limit 默认 50）。
func (c *Client) UserGroups(ctx context.Context, userID string, opts *CursorOptions) (*GroupPage, error) {
	return do[GroupPage](c, ctx, "GET", prefixIM, "/users/"+escape(userID)+"/groups", cursorQuery(opts, 50), nil)
}

func groupPath(groupID string) string { return "/groups/" + escape(groupID) }

func groupMemberPath(groupID, userID string) string {
	return groupPath(groupID) + "/members/" + escape(userID)
}
