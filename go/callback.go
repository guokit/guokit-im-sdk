package imserver

import (
	"bytes"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"strconv"
	"time"
)

// CallbackEvent 是验签通过后的回调事件。Name 为 before_send / after_send / message_recalled / user_state /
// resolve_user / cs_session / report / friend_changed / group_changed（不认识的事件也请回 Ack）；
// Data 为事件数据（通用 JSON，数字解成 float64），不是对象时为空 map。
type CallbackEvent struct {
	Name string
	Data map[string]any
}

// CallbackOption 配置 VerifyCallback。
type CallbackOption func(*callbackConfig)

type callbackConfig struct {
	window time.Duration
	now    func() time.Time
}

// WithWindow 设时间戳允许与本机相差的范围，默认 300 秒。
func WithWindow(d time.Duration) CallbackOption {
	return func(c *callbackConfig) { c.window = d }
}

// WithNow 注入当前时间（测试用），默认 time.Now。
func WithNow(now func() time.Time) CallbackOption {
	return func(c *callbackConfig) { c.now = now }
}

// VerifyCallback 校验回调并解出事件。raw 必须是原始请求体，不要先解 JSON 再编码；
// ts、sig 取请求头 X-Im-Timestamp、X-Im-Signature（缺失传空串）。任一不过返回 Code 为 CALLBACK_INVALID 的 *Error。
func VerifyCallback(raw []byte, ts, sig, secret string, opts ...CallbackOption) (*CallbackEvent, error) {
	cfg := callbackConfig{window: 300 * time.Second, now: time.Now}
	for _, o := range opts {
		o(&cfg)
	}
	if !allDigits(ts) {
		return nil, callbackErr("回调时间戳缺失或不是数字")
	}
	n, err := strconv.ParseInt(ts, 10, 64)
	diff := cfg.now().Unix() - n
	if diff < 0 {
		diff = -diff
	}
	if err != nil || diff > int64(cfg.window/time.Second) {
		return nil, callbackErr("回调时间戳已过期")
	}
	mac := hmac.New(sha256.New, []byte(secret))
	mac.Write([]byte(ts + "\n"))
	mac.Write(raw)
	expect := hex.EncodeToString(mac.Sum(nil))
	if !hmac.Equal([]byte(expect), []byte(sig)) {
		return nil, callbackErr("回调签名不匹配")
	}
	var payload map[string]json.RawMessage
	var name string
	if json.Unmarshal(raw, &payload) != nil || json.Unmarshal(payload["event"], &name) != nil ||
		!bytes.HasPrefix(bytes.TrimSpace(payload["event"]), []byte(`"`)) {
		return nil, callbackErr("回调请求体不是合法的事件 JSON")
	}
	data := map[string]any{}
	if d := bytes.TrimSpace(payload["data"]); len(d) > 0 && d[0] == '{' {
		_ = json.Unmarshal(d, &data)
	}
	return &CallbackEvent{Name: name, Data: data}, nil
}

func allDigits(s string) bool {
	if s == "" {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			return false
		}
	}
	return true
}

func callbackErr(msg string) error { return &Error{Code: CodeCallbackInvalid, Message: msg} }

// Allow 是 before_send 等拦截类回调的放行应答：{"code":0,"data":{"allow":true}}。
func Allow() []byte { return []byte(`{"code":0,"data":{"allow":true}}`) }

// Reject 是拦截应答：{"code":0,"data":{"allow":false,"reason":"…"}}（中文与 / 不转义）。
func Reject(reason string) []byte {
	var v struct {
		Code int `json:"code"`
		Data struct {
			Allow  bool   `json:"allow"`
			Reason string `json:"reason"`
		} `json:"data"`
	}
	v.Data.Reason = reason
	b, _ := marshal(v) // 只含 int、bool、string，不会失败
	return b
}

// Ack 是通知类回调的应答：{"code":0}。
func Ack() []byte { return []byte(`{"code":0}`) }
