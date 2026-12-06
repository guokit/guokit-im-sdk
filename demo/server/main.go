// 演示后端：替演示客户端向 IM 签令牌，也是「接入方后端」的最小样板。
//
// 真实接入里，令牌由接入方自家后端用 API Key 调 IM 开放接口签发，客户端绝不持有 API Key。
// 这里把账号写死成 6 个演示账号，谁都能选一个登录——这是演示站的设计，不要照搬到生产。
//
// 环境变量：IM_BASE_URL、IM_API_KEY 必填；IM_PUBLIC_URL（客户端访问 IM 的地址，默认同 IM_BASE_URL）、
// DEMO_ADDR（默认 :8090）、DEMO_STATIC（演示客户端 Web 版目录，可空）、
// DEMO_EPOCH_FILE（演示数据清空后写入的时间戳文件，可空；内容原样下发给客户端判断要不要清本地缓存）。
//
//	IM_BASE_URL=https://im.example.com IM_API_KEY=xxx go run .          # 起服务
//	IM_BASE_URL=https://im.example.com IM_API_KEY=xxx go run . seed     # 灌演示数据（可重跑）
package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"sync"
	"time"
)

// Account 是一个预置演示账号。
type Account struct {
	UserID    string `json:"user_id"`
	Nickname  string `json:"nickname"`
	AvatarURL string `json:"avatar_url"`
	// SearchKey 搜索号，「添加好友」按它精确查人；不下发给客户端。
	SearchKey string `json:"-"`
	// Loner 不进两两好友与演示群（seed 只给她和王磊加好友，供王磊推名片），留着演示「搜索号加好友」。
	Loner bool `json:"-"`
}

// accounts 是全部演示账号。user_id 须匹配 ^[A-Za-z0-9_-]{1,64}$。
var accounts = []Account{
	{UserID: "demo_lin", Nickname: "林晓", SearchKey: "linxiao"},
	{UserID: "demo_wang", Nickname: "王磊", SearchKey: "wanglei"},
	{UserID: "demo_chen", Nickname: "陈思远", SearchKey: "chensiyuan"},
	{UserID: "demo_zhou", Nickname: "周婷", SearchKey: "zhouting"},
	{UserID: "demo_liu", Nickname: "刘洋", SearchKey: "liuyang"},
	{UserID: "demo_zhao", Nickname: "赵敏", SearchKey: "zhaomin"},
	{UserID: "demo_feng", Nickname: "冯雪", SearchKey: "fengxue", Loner: true},
}

// demoGroupID 是演示群的固定群号，群主是第一个账号。
const demoGroupID = "demo_group"

func findAccount(id string) (Account, bool) {
	for _, a := range accounts {
		if a.UserID == id {
			return a, true
		}
	}
	return Account{}, false
}

// IMError 是 IM 开放接口返回的业务错误（HTTP 200 + 非 0 的 code 也算）。
type IMError struct {
	Status  int
	Code    string
	Message string
}

func (e *IMError) Error() string { return fmt.Sprintf("IM %d %s：%s", e.Status, e.Code, e.Message) }

// IMClient 调 IM 开放接口（/api/im/v1/server，X-Api-Key 鉴权）。
type IMClient struct {
	BaseURL string
	// PublicURL 是客户端访问 IM 用的地址，下发给演示客户端；演示后端走内网时与 BaseURL 不同。
	PublicURL string
	APIKey    string
	HTTP      *http.Client
}

// Call 发一次请求，按响应信封里的 code 判断成败，成功时把 data 解到 out（可为 nil）。
func (c *IMClient) Call(method, path string, body, out any) error {
	var rd io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		rd = bytes.NewReader(b)
	}
	req, err := http.NewRequest(method, strings.TrimRight(c.BaseURL, "/")+"/api/im/v1/server"+path, rd)
	if err != nil {
		return err
	}
	req.Header.Set("X-Api-Key", c.APIKey)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	var env struct {
		Code    json.RawMessage `json:"code"`
		Message string          `json:"message"`
		Data    json.RawMessage `json:"data"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&env); err != nil {
		return &IMError{Status: resp.StatusCode, Code: "BAD_RESPONSE", Message: err.Error()}
	}
	code := strings.Trim(string(env.Code), `"`)
	if code != "0" {
		return &IMError{Status: resp.StatusCode, Code: code, Message: env.Message}
	}
	if out != nil && len(env.Data) > 0 {
		return json.Unmarshal(env.Data, out)
	}
	return nil
}

// IssueToken 补齐演示账号资料（幂等）后签令牌，返回 IM 原样的 {token, expires_at}。
func (c *IMClient) IssueToken(a Account) (map[string]any, error) {
	if err := c.Call(http.MethodPut, "/users/"+url.PathEscape(a.UserID),
		map[string]string{"nickname": a.Nickname, "avatar_url": a.AvatarURL}, nil); err != nil {
		return nil, err
	}
	var tok map[string]any
	if err := c.Call(http.MethodPost, "/users/"+url.PathEscape(a.UserID)+"/token", nil, &tok); err != nil {
		return nil, err
	}
	return tok, nil
}

// limiter 是按 IP 的固定窗口限速。
type limiter struct {
	mu     sync.Mutex
	per    int
	window time.Duration
	hits   map[string]*bucket
	now    func() time.Time
}

type bucket struct {
	start time.Time
	n     int
}

func newLimiter(per int, window time.Duration) *limiter {
	return &limiter{per: per, window: window, hits: map[string]*bucket{}, now: time.Now}
}

func (l *limiter) allow(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := l.now()
	b := l.hits[key]
	if b == nil || now.Sub(b.start) >= l.window {
		if len(l.hits) > 10000 { // 防止长期运行时表无限长
			l.hits = map[string]*bucket{}
		}
		l.hits[key] = &bucket{start: now, n: 1}
		return true
	}
	if b.n >= l.per {
		return false
	}
	b.n++
	return true
}

func clientIP(r *http.Request) string {
	if xf := r.Header.Get("X-Forwarded-For"); xf != "" {
		return strings.TrimSpace(strings.Split(xf, ",")[0])
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
}

func writeJSON(w http.ResponseWriter, status int, code any, msg string, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]any{"code": code, "message": msg, "data": data})
}

// cors 放开 /demo/*：演示站公开，不带凭据。本机调试时 flutter run -d chrome 的端口与演示后端不同源。
func cors(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/demo/") {
			w.Header().Set("Access-Control-Allow-Origin", "*")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}

// readEpoch 读演示数据的纪元（每天清库重灌后由定时脚本写入当前时间）。没配或读不到时为空串。
//
// 清库后服务端 seq 从头开始，客户端本地缓存的游标比它大会拉不到新消息：客户端发现纪元变了就清本地缓存。
// 每次请求都读文件，定时脚本改写后不用重启演示后端。
func readEpoch(file string) string {
	if file == "" {
		return ""
	}
	b, err := os.ReadFile(file)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(b))
}

// newHandler 组装路由。static 非空时同进程托管演示客户端的 Web 版。
func newHandler(im *IMClient, lim *limiter, static string) http.Handler {
	epochFile := os.Getenv("DEMO_EPOCH_FILE")
	mux := http.NewServeMux()
	mux.HandleFunc("GET /demo/accounts", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, 0, "ok", map[string]any{
			"items": accounts, "im_base_url": im.PublicURL, "epoch": readEpoch(epochFile),
		})
	})
	mux.HandleFunc("POST /demo/token", func(w http.ResponseWriter, r *http.Request) {
		if !lim.allow(clientIP(r)) {
			writeJSON(w, http.StatusTooManyRequests, "DEMO_RATE_LIMITED", "请求过于频繁，请稍后再试", nil)
			return
		}
		var req struct {
			UserID string `json:"user_id"`
		}
		if err := json.NewDecoder(io.LimitReader(r.Body, 4096)).Decode(&req); err != nil {
			writeJSON(w, http.StatusBadRequest, "VALIDATION", "参数不合法", nil)
			return
		}
		a, ok := findAccount(req.UserID)
		if !ok {
			writeJSON(w, http.StatusBadRequest, "DEMO_UNKNOWN_ACCOUNT", "只能登录演示账号", nil)
			return
		}
		tok, err := im.IssueToken(a)
		if err != nil {
			var ie *IMError
			if errors.As(err, &ie) {
				// 例如账号被举报封禁后的 IM_USER_DISABLED，原样交给客户端。
				writeJSON(w, http.StatusOK, ie.Code, ie.Message, nil)
				return
			}
			log.Printf("签令牌失败：%v", err)
			writeJSON(w, http.StatusBadGateway, "IM_UNAVAILABLE", "IM 服务暂时不可用", nil)
			return
		}
		writeJSON(w, http.StatusOK, 0, "ok", tok)
	})
	if static != "" {
		mux.Handle("/", http.FileServer(http.Dir(static)))
	}
	return cors(mux)
}

func main() {
	im := &IMClient{
		BaseURL: os.Getenv("IM_BASE_URL"),
		APIKey:  os.Getenv("IM_API_KEY"),
		HTTP:    &http.Client{Timeout: 10 * time.Second},
	}
	if im.BaseURL == "" || im.APIKey == "" {
		log.Fatal("需要环境变量 IM_BASE_URL 与 IM_API_KEY")
	}
	im.PublicURL = os.Getenv("IM_PUBLIC_URL")
	if im.PublicURL == "" {
		im.PublicURL = im.BaseURL
	}
	if len(os.Args) > 1 && os.Args[1] == "seed" {
		if err := seed(im); err != nil {
			log.Fatalf("seed 失败：%v", err)
		}
		log.Print("seed 完成")
		return
	}
	addr := os.Getenv("DEMO_ADDR")
	if addr == "" {
		addr = ":8090"
	}
	log.Printf("演示后端监听 %s，IM=%s", addr, im.BaseURL)
	srv := &http.Server{
		Addr:              addr,
		Handler:           newHandler(im, newLimiter(30, time.Minute), os.Getenv("DEMO_STATIC")),
		ReadHeaderTimeout: 10 * time.Second,
	}
	log.Fatal(srv.ListenAndServe())
}
