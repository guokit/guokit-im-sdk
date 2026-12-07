package imserver

import "context"

// 客服接口走 /api/imcs/v1/server。services、replaceServiceAgents、serviceSessions、importServices、
// removeServiceAgent 需服务端 ≥ v1.21.0。

// UpsertServiceOptions 是 UpsertService 的可选参数。
type UpsertServiceOptions struct {
	AvatarURL string
	// Settings 为 nil 不改已有设置；非 nil 整个替换（指向零值发 {}，即全部用站点设置）。
	Settings *ServiceSettings
}

// UpsertService 建或改一个客服主体，返回 service_id 与用户给它发消息用的 user_id（@cs:<主体标识>）。
func (c *Client) UpsertService(ctx context.Context, serviceID, name string, opts *UpsertServiceOptions) (*ServiceRef, error) {
	body := map[string]any{"name": name, "avatar_url": ""}
	if opts != nil {
		body["avatar_url"] = opts.AvatarURL
		if opts.Settings != nil {
			body["settings"] = opts.Settings
		}
	}
	return do[ServiceRef](c, ctx, "PUT", prefixCS, servicePath(serviceID), nil, body)
}

// SetServiceStatus 1 启用，0 停用（用户发不进来，未结束的接待结束，坐席断开）。平台停用的你方启用了也不接待。
func (c *Client) SetServiceStatus(ctx context.Context, serviceID string, status int) (*ServiceStatus, error) {
	return do[ServiceStatus](c, ctx, "PATCH", prefixCS, servicePath(serviceID), nil, map[string]any{"status": status})
}

// ServiceSummary 是主体资料、坐席数、在线坐席数与排队数。
func (c *Client) ServiceSummary(ctx context.Context, serviceID string) (*ServiceSummary, error) {
	return do[ServiceSummary](c, ctx, "GET", prefixCS, servicePath(serviceID)+"/summary", nil, nil)
}

// Services 是主体列表一页，对账用（Limit 默认 50，服务端最多 100）。空 Cursor 不发。
func (c *Client) Services(ctx context.Context, opts *CursorOptions) (*ServicePage, error) {
	return do[ServicePage](c, ctx, "GET", prefixCS, "/services", cursorQuery(opts, 50), nil)
}

// ServiceAgents 是主体在职的全部坐席。
func (c *Client) ServiceAgents(ctx context.Context, serviceID string) ([]ServiceAgent, error) {
	var data struct {
		Items []ServiceAgent `json:"items"`
	}
	if err := c.call(ctx, "GET", prefixCS, servicePath(serviceID)+"/agents", nil, nil, &data); err != nil {
		return nil, err
	}
	return data.Items, nil
}

// ReplaceServiceAgents 坐席整份替换：多的移除，少的补上，没变的不动；空切片（含 nil）是全部移除。
// 最多 500 个，external_id 不区分大小写、不能重复。
func (c *Client) ReplaceServiceAgents(ctx context.Context, serviceID string, agents []AgentInput) (*ReplaceAgentsResult, error) {
	if agents == nil {
		agents = []AgentInput{}
	}
	return do[ReplaceAgentsResult](c, ctx, "PUT", prefixCS, servicePath(serviceID)+"/agents", nil, map[string]any{"agents": agents})
}

// ServiceSessions 是主体未结束的接待（排队中与接待中），最近有消息的在前，最多 200 条。
func (c *Client) ServiceSessions(ctx context.Context, serviceID string) ([]ServiceSession, error) {
	var data struct {
		Items []ServiceSession `json:"items"`
	}
	if err := c.call(ctx, "GET", prefixCS, servicePath(serviceID)+"/sessions", nil, nil, &data); err != nil {
		return nil, err
	}
	return data.Items, nil
}

// ImportServices 批量导入主体与坐席，首次接入用：最多 100 个主体、合计 500 个坐席。遇错即停，可整批重试。
func (c *Client) ImportServices(ctx context.Context, services []ServiceInput) (*ImportServicesResult, error) {
	if services == nil {
		services = []ServiceInput{}
	}
	return do[ImportServicesResult](c, ctx, "POST", prefixCS, "/services/batch", nil, map[string]any{"services": services})
}

// UpsertServiceAgentOptions 是 UpsertServiceAgent 的可选参数。
type UpsertServiceAgentOptions struct {
	MaxConcurrent *int // 同时接待上限 1–50；新建缺省 5，已有的 nil 不改
}

// UpsertServiceAgent 建或改一名坐席（你方员工）；移除过的重新启用。
func (c *Client) UpsertServiceAgent(ctx context.Context, serviceID, externalID, nickname string, opts *UpsertServiceAgentOptions) (*AgentRef, error) {
	body := map[string]any{"nickname": nickname}
	if opts != nil && opts.MaxConcurrent != nil {
		body["max_concurrent"] = *opts.MaxConcurrent
	}
	return do[AgentRef](c, ctx, "PUT", prefixCS, agentPath(serviceID, externalID), nil, body)
}

// RemoveServiceAgent 移除坐席：令牌失效、断开，接待中的转回排队。本来就不在的也算成功。返回的 AgentID 为 0。
func (c *Client) RemoveServiceAgent(ctx context.Context, serviceID, externalID string) (*AgentRef, error) {
	return do[AgentRef](c, ctx, "DELETE", prefixCS, agentPath(serviceID, externalID), nil, nil)
}

// IssueAgentToken 签坐席令牌（2 小时，工作台页面自动续期）。签之前请自己确认该员工有权限。
func (c *Client) IssueAgentToken(ctx context.Context, serviceID, externalID string) (*Token, error) {
	return do[Token](c, ctx, "POST", prefixCS, agentPath(serviceID, externalID)+"/token", nil, nil)
}

func servicePath(serviceID string) string { return "/services/" + escape(serviceID) }

func agentPath(serviceID, externalID string) string {
	return servicePath(serviceID) + "/agents/" + escape(externalID)
}
