package main

import (
	"errors"
	"fmt"
	"net/http"
	"strings"
)

// seedMessage 是一条开场消息。client_msg_id 固定，重跑时 IM 返回原消息，不会重复。
type seedMessage struct {
	ID      string
	From    string
	To      string // 单聊对方；与 GroupID 二选一
	GroupID string
	Type    string
	Content map[string]any
}

var seedMessages = []seedMessage{
	{ID: "seed-01", From: "demo_lin", To: "demo_wang", Type: "text",
		Content: map[string]any{"text": "周末的样片拍完了，我先发几张你看看效果"}},
	{ID: "seed-02", From: "demo_wang", To: "demo_lin", Type: "text",
		Content: map[string]any{"text": "好呀，发来看看"}},
	{ID: "seed-03", From: "demo_chen", To: "demo_lin", Type: "text",
		Content: map[string]any{"text": "好的，我晚点把合同发你"}},
	{ID: "seed-04", From: "demo_zhao", To: "demo_lin", Type: "custom",
		Content: map[string]any{
			"desc": "[订单] 评审会议室预订",
			"data": map[string]any{"im_card": map[string]any{
				"kind":     "order",
				"title":    "评审会议室预订 · 3F 大会议室",
				"subtitle": "明天 15:00–17:00",
				"fields": []map[string]string{
					{"label": "预订单号", "value": "BK20261206031"},
					{"label": "状态", "value": "已确认"},
				},
			}},
		}},
	{ID: "seed-05", From: "demo_wang", GroupID: demoGroupID, Type: "text",
		Content: map[string]any{"text": "欢迎大家来到演示群，这里可以试试 @ 成员"}},
	{ID: "seed-06", From: "demo_zhou", GroupID: demoGroupID, Type: "location",
		Content: map[string]any{"lat": 39.9937, "lng": 116.4806, "name": "望京 SOHO T3", "address": "北京市朝阳区阜通东大街 6 号"}},
	{ID: "seed-07", From: "demo_wang", GroupID: demoGroupID, Type: "text",
		Content: map[string]any{"text": "@林晓 明天的评审改到下午三点，会议室不变", "at": []string{"demo_lin"}}},
	// 王磊把冯雪的名片推给林晓：林晓与冯雪不是好友，点开名片可演示「通过名片加好友」
	{ID: "seed-08", From: "demo_wang", To: "demo_lin", Type: "user_card",
		Content: map[string]any{"user_id": "demo_feng"}},
}

// seed 灌演示数据：7 个用户（都有搜索号）、除冯雪外两两好友（冯雪只和王磊是好友，名片只能推好友的）、一个演示群、几条开场消息。每一步都可重跑。
// 好友分组没有开放接口，不灌。
func seed(im *IMClient) error {
	for _, a := range accounts {
		if err := im.Call(http.MethodPut, "/users/"+a.UserID,
			map[string]string{"nickname": a.Nickname, "avatar_url": a.AvatarURL, "search_key": a.SearchKey}, nil); err != nil {
			return fmt.Errorf("建用户 %s：%w", a.UserID, err)
		}
	}

	var social []Account
	for _, a := range accounts {
		if !a.Loner {
			social = append(social, a)
		}
	}

	// 好友是双向的，一对只建一次。
	var pairs []map[string]string
	for i := range social {
		for j := i + 1; j < len(social); j++ {
			pairs = append(pairs, map[string]string{"user_id": social[i].UserID, "friend_id": social[j].UserID})
		}
	}
	pairs = append(pairs, map[string]string{"user_id": "demo_wang", "friend_id": "demo_feng"})
	if err := im.Call(http.MethodPost, "/friends/batch", map[string]any{"pairs": pairs}, nil); err != nil {
		return fmt.Errorf("建好友：%w", err)
	}

	members := make([]string, 0, len(social)-1)
	for _, a := range social[1:] {
		members = append(members, a.UserID)
	}
	err := im.Call(http.MethodPost, "/groups", map[string]any{
		"group_id": demoGroupID,
		"owner_id": social[0].UserID,
		"name":     "产品交流群",
		"members":  members,
	}, nil)
	var ie *IMError
	if err != nil && !(errors.As(err, &ie) && strings.Contains(ie.Message, "已占用")) {
		return fmt.Errorf("建演示群：%w", err)
	}

	for _, m := range seedMessages {
		body := map[string]any{"from": m.From, "type": m.Type, "content": m.Content, "client_msg_id": m.ID}
		if m.GroupID != "" {
			body["group_id"] = m.GroupID
		} else {
			body["to"] = m.To
		}
		if err := im.Call(http.MethodPost, "/messages", body, nil); err != nil {
			return fmt.Errorf("发开场消息 %s：%w", m.ID, err)
		}
	}
	return nil
}
