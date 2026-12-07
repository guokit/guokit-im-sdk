package imserver

import (
	"context"
	"testing"
)

func TestGroups(t *testing.T) {
	ctx := context.Background()
	c, got := fake(t, 200, ok(`{"group":{"group_id":"g1","member_count":2,"notice_at":null,"role":2},"skipped":[{"user_id":"gone","reason":"not_found"}]}`))
	r, err := c.CreateGroup(ctx, "u1", &CreateGroupOptions{GroupID: "g1", Members: []string{"u2", "gone"}})
	if err != nil || r.Group.GroupID != "g1" || r.Group.Role != 2 || len(r.Skipped) != 1 || r.Skipped[0].Reason != "not_found" {
		t.Fatalf("CreateGroup = %+v, %v", r, err)
	}
	check(t, got, "POST", pre+"/groups", `{"owner_id":"u1","group_id":"g1","members":["u2","gone"]}`)

	c, got = fake(t, 200, ok(`{"user_id":"u 2","role":0,"mute_until":"2026-12-08 10:00:00"}`))
	zero, mins := 0, 60
	m, err := c.SetGroupMember(ctx, "g1", "u 2", SetGroupMemberInput{Role: &zero, MuteMinutes: &mins})
	if err != nil || m.UserID != "u 2" || *m.MuteUntil != "2026-12-08 10:00:00" {
		t.Fatalf("SetGroupMember = %+v, %v", m, err)
	}
	check(t, got, "PUT", pre+"/groups/g1/members/u%202", `{"role":0,"mute_minutes":60}`)

	c, got = fake(t, 200, ok(`{"items":[{"group_id":"g1","role":1}],"next_cursor":"g1"}`))
	p, err := c.UserGroups(ctx, "u1", &CursorOptions{Cursor: "g0", Limit: 1})
	if err != nil || p.NextCursor != "g1" || p.Items[0].Role != 1 {
		t.Fatalf("UserGroups = %+v, %v", p, err)
	}
	check(t, got, "GET", pre+"/users/u1/groups?cursor=g0&limit=1", "")
}

func TestServices(t *testing.T) {
	ctx := context.Background()
	const cs = "/im/api/imcs/v1/server"
	c, got := fake(t, 200, ok(`{"service_id":"shop@1","user_id":"@cs:shop@1"}`))
	ref, err := c.UpsertService(ctx, "shop@1", "甲店", &UpsertServiceOptions{Settings: &ServiceSettings{}})
	if err != nil || ref.UserID != "@cs:shop@1" {
		t.Fatalf("UpsertService = %+v, %v", ref, err)
	}
	check(t, got, "PUT", cs+"/services/shop%401", `{"name":"甲店","avatar_url":"","settings":{}}`)

	c, got = fake(t, 200, ok(`{"items":[{"external_id":"e1","agent_id":1099511627777,"status":"online","connected":true}]}`))
	agents, err := c.ServiceAgents(ctx, "shop_1")
	if err != nil || len(agents) != 1 || agents[0].ExternalID != "e1" || agents[0].AgentID != 1099511627777 || !agents[0].Connected {
		t.Fatalf("ServiceAgents = %+v, %v", agents, err)
	}
	check(t, got, "GET", cs+"/services/shop_1/agents", "")
	_, _ = c.Services(ctx, nil)
	check(t, got, "GET", cs+"/services?limit=50", "")

	c, got = fake(t, 200, ok(`{"token":"atk","expires_at":"2026-12-07 12:00:00"}`))
	tok, err := c.IssueAgentToken(ctx, "shop_1", "e@x")
	if err != nil || tok.Token != "atk" {
		t.Fatalf("IssueAgentToken = %+v, %v", tok, err)
	}
	check(t, got, "POST", cs+"/services/shop_1/agents/e%40x/token", "")
}
