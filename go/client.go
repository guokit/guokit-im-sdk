// Package imserver 是 IM 服务端接口的 Go SDK：导入用户、签令牌、代发消息、管群与客服、验回调。
// 方法与 PHP SDK（guokit/im）一一对应，接口口径见仓库 spec/openapi.yaml。
package imserver

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

const (
	prefixIM = "/api/im/v1/server"
	prefixCS = "/api/imcs/v1/server"

	defaultTimeout = 5 * time.Second
)

// Client 是 IM 服务端接口客户端，可并发使用。每个方法失败返回 *Error。
type Client struct {
	baseURL string
	apiKey  string
	http    *http.Client
}

// Option 配置 Client。
type Option func(*Client)

// WithTimeout 设单次请求的超时（含连接与读完响应），默认 5 秒。
func WithTimeout(d time.Duration) Option {
	return func(c *Client) { c.http.Timeout = d }
}

// New 建客户端。baseURL 是 IM 服务地址，可以带子路径（如 https://x.com/im），末尾的 / 会去掉。
func New(baseURL, apiKey string, opts ...Option) *Client {
	c := &Client{
		baseURL: strings.TrimRight(baseURL, "/"),
		apiKey:  apiKey,
		http:    &http.Client{Timeout: defaultTimeout},
	}
	for _, o := range opts {
		o(c)
	}
	return c
}

// call 发请求并把响应包的 data 解到 out（out 为 nil 时丢弃 data）。
// body 为 nil 时不带请求体；query 为 nil 时不带查询串。
func (c *Client) call(ctx context.Context, method, prefix, path string, query url.Values, body, out any) error {
	u := c.baseURL + prefix + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	var rd io.Reader
	if body != nil {
		b, err := marshal(body)
		if err != nil {
			return &Error{Code: CodeInternal, Message: "请求体编码失败：" + err.Error(), cause: err}
		}
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequestWithContext(ctx, method, u, rd)
	if err != nil {
		return &Error{Code: CodeNetwork, Message: err.Error(), cause: err}
	}
	req.Header.Set("X-Api-Key", c.apiKey)
	req.Header.Set("Content-Type", "application/json")

	res, err := c.http.Do(req)
	if err != nil {
		return &Error{Code: CodeNetwork, Message: err.Error(), cause: err}
	}
	defer res.Body.Close()
	raw, err := io.ReadAll(res.Body)
	if err != nil {
		return &Error{Code: CodeNetwork, Message: err.Error(), cause: err}
	}
	return decodeEnvelope(raw, res.StatusCode, out)
}

func decodeEnvelope(raw []byte, status int, out any) error {
	var env map[string]json.RawMessage
	if err := json.Unmarshal(raw, &env); err != nil || env == nil {
		return badEnvelope(status)
	}
	code, ok := env["code"]
	if !ok {
		return badEnvelope(status)
	}
	if string(bytes.TrimSpace(code)) != "0" {
		return &Error{Code: jsonScalar(code), Message: jsonScalar(env["message"]), HTTPStatus: status}
	}
	data := bytes.TrimSpace(env["data"])
	if out == nil || len(data) == 0 || data[0] != '{' {
		return nil // data 缺失、为 null 或不是对象：当空对象，out 保持零值
	}
	if err := json.Unmarshal(data, out); err != nil {
		return &Error{Code: CodeInternal, Message: "响应 data 解析失败（HTTP " + strconv.Itoa(status) + "）：" + err.Error(), HTTPStatus: status, cause: err}
	}
	return nil
}

func badEnvelope(status int) error {
	return &Error{Code: CodeInternal, Message: "响应不是合法的 JSON 响应包（HTTP " + strconv.Itoa(status) + "）", HTTPStatus: status}
}

// jsonScalar 照 PHP 的 (string) 转换：字符串取原文，数字取字面，true 为 "1"，false / null / 缺失为空串。
func jsonScalar(v json.RawMessage) string {
	v = bytes.TrimSpace(v)
	if len(v) == 0 {
		return ""
	}
	switch v[0] {
	case '"':
		var s string
		if json.Unmarshal(v, &s) == nil {
			return s
		}
	case 't':
		return "1"
	case 'f', 'n':
		return ""
	}
	return string(v)
}

// marshal 是不转义 < > & 的 json.Marshal，去掉末尾换行。
func marshal(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, err
	}
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), nil
}

// escape 与 PHP rawurlencode 逐字节一致：除 A-Za-z0-9 - _ . ~ 外一律 %XX（大写十六进制）。
// url.PathEscape 不编 @ 与 :，不能直接用。
func escape(s string) string {
	const hex = "0123456789ABCDEF"
	var b strings.Builder
	for i := 0; i < len(s); i++ {
		ch := s[i]
		if 'A' <= ch && ch <= 'Z' || 'a' <= ch && ch <= 'z' || '0' <= ch && ch <= '9' ||
			ch == '-' || ch == '_' || ch == '.' || ch == '~' {
			b.WriteByte(ch)
			continue
		}
		b.WriteByte('%')
		b.WriteByte(hex[ch>>4])
		b.WriteByte(hex[ch&15])
	}
	return b.String()
}

// CursorOptions 是游标翻页的可选参数。Cursor 为空串取第一页（不发）；Limit 为 0 用该方法的默认值。
type CursorOptions struct {
	Cursor string
	Limit  int
}

// cursorQuery 照 PHP：limit 总是发，cursor 非空才发。
func cursorQuery(o *CursorOptions, defLimit int) url.Values {
	q := url.Values{}
	limit, cursor := defLimit, ""
	if o != nil {
		if o.Limit != 0 {
			limit = o.Limit
		}
		cursor = o.Cursor
	}
	q.Set("limit", strconv.Itoa(limit))
	if cursor != "" {
		q.Set("cursor", cursor)
	}
	return q
}

// do 发请求并返回解好的 data；失败返回 nil 与 *Error。
func do[T any](c *Client, ctx context.Context, method, prefix, path string, query url.Values, body any) (*T, error) {
	out := new(T)
	if err := c.call(ctx, method, prefix, path, query, body, out); err != nil {
		return nil, err
	}
	return out, nil
}
