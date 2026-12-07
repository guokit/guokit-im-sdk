package imserver

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"
)

type captured struct {
	method, uri, body, key, ctype string
}

// fake 起一个假服务：记下最后一次请求，按给定状态码与响应体回。baseURL 带子路径与末尾 /。
func fake(t *testing.T, status int, resp string) (*Client, *captured) {
	t.Helper()
	got := &captured{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		*got = captured{r.Method, r.RequestURI, string(b), r.Header.Get("X-Api-Key"), r.Header.Get("Content-Type")}
		w.WriteHeader(status)
		_, _ = io.WriteString(w, resp)
	}))
	t.Cleanup(srv.Close)
	return New(srv.URL+"/im/", "imk_test"), got
}

func ok(data string) string { return `{"code":0,"message":"ok","data":` + data + `}` }

func check(t *testing.T, got *captured, method, uri, body string) {
	t.Helper()
	if got.method != method || got.uri != uri {
		t.Fatalf("请求 = %s %s，要 %s %s", got.method, got.uri, method, uri)
	}
	if body == "" {
		if got.body != "" {
			t.Fatalf("不该带请求体，实际 %s", got.body)
		}
		return
	}
	var a, b any
	_ = json.Unmarshal([]byte(got.body), &a)
	_ = json.Unmarshal([]byte(body), &b)
	if !reflect.DeepEqual(a, b) {
		t.Fatalf("请求体 = %s，要 %s", got.body, body)
	}
}

const pre = "/im/api/im/v1/server"

func TestEscapeMatchesRawurlencode(t *testing.T) {
	in := "aZ09-_.~ @:/+!*'()中"
	want := "aZ09-_.~%20%40%3A%2F%2B%21%2A%27%28%29%E4%B8%AD"
	if got := escape(in); got != want {
		t.Fatalf("escape = %s，要 %s", got, want)
	}
}

func TestUsers(t *testing.T) {
	ctx := context.Background()
	c, got := fake(t, 200, ok(`{"token":"tk","expires_at":"2026-11-27 10:00:00"}`))
	tok, err := c.IssueToken(ctx, "u 1")
	if err != nil || tok.Token != "tk" || tok.ExpiresAt != "2026-11-27 10:00:00" {
		t.Fatalf("IssueToken = %+v, %v", tok, err)
	}
	check(t, got, "POST", pre+"/users/u%201/token", "")
	if got.key != "imk_test" || got.ctype != "application/json" {
		t.Fatalf("请求头 key=%q ctype=%q", got.key, got.ctype)
	}

	c, got = fake(t, 200, ok(`{"user_id":"u1"}`))
	if _, err := c.UpsertUser(ctx, "u1", "张三", "", nil); err != nil {
		t.Fatal(err)
	}
	check(t, got, "PUT", pre+"/users/u1", `{"nickname":"张三","avatar_url":""}`)
	empty := ""
	_, _ = c.UpsertUser(ctx, "u1", "张三", "", &UpsertUserOptions{SearchKey: &empty})
	check(t, got, "PUT", pre+"/users/u1", `{"nickname":"张三","avatar_url":"","search_key":""}`)

	c, got = fake(t, 200, ok(`{"items":[{"user_id":"u1","online":true},{"user_id":"u2","online":false}]}`))
	m, err := c.OnlineStatus(ctx, []string{"u1", "u2"})
	if err != nil || !reflect.DeepEqual(m, map[string]bool{"u1": true, "u2": false}) {
		t.Fatalf("OnlineStatus = %v, %v", m, err)
	}
	check(t, got, "POST", pre+"/users/online", `{"user_ids":["u1","u2"]}`)

	c, got = fake(t, 200, ok(`{}`))
	if err := c.DeleteUser(ctx, "u 1"); err != nil {
		t.Fatal(err)
	}
	check(t, got, "DELETE", pre+"/users/u%201", "")

	c, got = fake(t, 200, ok(`{"items":[{"id":5,"type":"text","content":{"text":"hi"},"recalled_at":"2026-12-01 10:00:00","recalled_by":"user"}],"next_cursor":"5"}`))
	p, err := c.ExportMessages(ctx, "u1", &CursorOptions{Cursor: "42", Limit: 10})
	if err != nil || p.NextCursor != "5" || p.Items[0].ID != 5 || *p.Items[0].RecalledAt != "2026-12-01 10:00:00" || p.Items[0].Content["text"] != "hi" {
		t.Fatalf("ExportMessages = %+v, %v", p, err)
	}
	check(t, got, "GET", pre+"/users/u1/export/messages?cursor=42&limit=10", "")
}

func TestBlocksAndFriends(t *testing.T) {
	ctx := context.Background()
	c, got := fake(t, 200, ok(`{}`))
	if err := c.Block(ctx, "u1", "a@b"); err != nil {
		t.Fatal(err)
	}
	check(t, got, "PUT", pre+"/users/u1/blocks/a%40b", "")
	_, _ = c.Blocks(ctx, "u1", nil)
	check(t, got, "GET", pre+"/users/u1/blocks?limit=50&offset=0", "")

	c, got = fake(t, 200, ok(`{"user_id":"u2","remark":"老李","group_ids":[3],"mutual":true}`))
	f, err := c.AddFriend(ctx, "u1", "u2", &AddFriendOptions{Remark: "老李"})
	if err != nil || f.Remark != "老李" || f.GroupIDs[0] != 3 || !f.Mutual {
		t.Fatalf("AddFriend = %+v, %v", f, err)
	}
	check(t, got, "PUT", pre+"/users/u1/friends/u2", `{"remark":"老李"}`)
	_, _ = c.AddFriend(ctx, "u1", "u2", nil)
	check(t, got, "PUT", pre+"/users/u1/friends/u2", "")
	_ = c.RemoveFriend(ctx, "u1", "u2", &RemoveFriendOptions{Both: true})
	check(t, got, "DELETE", pre+"/users/u1/friends/u2?both=true", "")
	_, _ = c.Friends(ctx, "u1", &CursorOptions{})
	check(t, got, "GET", pre+"/users/u1/friends?limit=200", "")
}

func TestConversationsAndMessages(t *testing.T) {
	ctx := context.Background()
	c, got := fake(t, 200, ok(`{"conversation_id":7,"peer_user_id":"@cs","pinned":false,"pinned_at":null,"muted":true,"clear_seq":0,"unread":2,"visible":true}`))
	s, err := c.ConversationSettings(ctx, "u 1", "@cs")
	if err != nil || s.ConversationID != 7 || s.PinnedAt != nil || !s.Muted || s.Unread != 2 {
		t.Fatalf("ConversationSettings = %+v, %v", s, err)
	}
	check(t, got, "GET", pre+"/users/u%201/conversations/%40cs", "")
	pin := true
	_, _ = c.SetConversationSettings(ctx, "u1", "u2", ConversationSettingsInput{Pinned: &pin})
	check(t, got, "PUT", pre+"/users/u1/conversations/u2/settings", `{"pinned":true}`)

	c, got = fake(t, 200, ok(`{"id":9,"conversation_id":3,"seq":1,"from":"u1","group_id":"g1","type":"text","content":{"text":"hi"},"client_msg_id":"c1"}`))
	msg, err := c.SendGroupMessage(ctx, "u1", "g1", "text", map[string]any{"text": "hi"}, "c1", &SendGroupMessageOptions{At: []string{"@all"}})
	if err != nil || msg.ID != 9 || msg.GroupID != "g1" {
		t.Fatalf("SendGroupMessage = %+v, %v", msg, err)
	}
	check(t, got, "POST", pre+"/messages", `{"from":"u1","group_id":"g1","type":"text","content":{"text":"hi","at":["@all"]},"client_msg_id":"c1"}`)
	_, _ = c.RecallMessage(ctx, 1024)
	check(t, got, "POST", pre+"/messages/1024/recall", "")
	after := int64(5)
	_, _ = c.History(ctx, 3, &HistoryOptions{AfterSeq: &after})
	check(t, got, "GET", pre+"/conversations/3/messages?after_seq=5&limit=30", "")
}

func TestErrors(t *testing.T) {
	ctx := context.Background()
	var e *Error

	c, _ := fake(t, 200, `{"code":"IM_USER_NOT_FOUND","message":"用户不存在","data":{}}`)
	_, err := c.IssueToken(ctx, "nobody")
	if !errors.As(err, &e) || e.Code != "IM_USER_NOT_FOUND" || e.Message != "用户不存在" || e.HTTPStatus != 200 {
		t.Fatalf("业务错误 = %#v", err)
	}

	c, _ = fake(t, 502, `<html>Bad Gateway</html>`)
	if err := c.DeleteUser(ctx, "u1"); !errors.As(err, &e) || e.Code != CodeInternal || e.HTTPStatus != 502 {
		t.Fatalf("非 JSON = %#v", err)
	}

	c = New("http://127.0.0.1:1", "k")
	_, err = c.Ping(ctx)
	if !errors.As(err, &e) || e.Code != CodeNetwork || e.HTTPStatus != 0 || errors.Unwrap(err) == nil {
		t.Fatalf("连不上 = %#v", err)
	}

	c, _ = fake(t, 200, `{"code":0,"message":"ok","data":null}`)
	if r, err := c.Ping(ctx); err != nil || r.AppID != 0 {
		t.Fatalf("data 为 null 应给零值：%+v, %v", r, err)
	}
	if !strings.Contains(e.Error(), "NETWORK") {
		t.Fatalf("Error() = %s", e.Error())
	}
}
