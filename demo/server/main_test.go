package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// fakeIM 模拟 IM 开放接口：校验 X-Api-Key，记下调用顺序。
func fakeIM(t *testing.T, calls *[]string) *httptest.Server {
	t.Helper()
	return httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		*calls = append(*calls, r.Method+" "+r.URL.Path)
		if r.Header.Get("X-Api-Key") != "k" {
			w.WriteHeader(http.StatusUnauthorized)
			_ = json.NewEncoder(w).Encode(map[string]any{"code": "IM_KEY_INVALID", "message": "API Key 无效"})
			return
		}
		data := map[string]any{"user_id": "demo_lin"}
		if strings.HasSuffix(r.URL.Path, "/token") {
			data = map[string]any{"token": "tok", "expires_at": "2026-12-12 10:00:00"}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"code": 0, "message": "ok", "data": data})
	}))
}

func TestTokenForDemoAccount(t *testing.T) {
	var calls []string
	srv := fakeIM(t, &calls)
	defer srv.Close()
	im := &IMClient{BaseURL: srv.URL, PublicURL: srv.URL, APIKey: "k", HTTP: &http.Client{Timeout: time.Second}}
	h := newHandler(im, newLimiter(30, time.Minute), "")

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/demo/token", strings.NewReader(`{"user_id":"demo_lin"}`)))

	var resp struct {
		Code json.RawMessage   `json:"code"`
		Data map[string]string `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if rec.Code != http.StatusOK || string(resp.Code) != "0" || resp.Data["token"] != "tok" {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String())
	}
	want := []string{"PUT /api/im/v1/server/users/demo_lin", "POST /api/im/v1/server/users/demo_lin/token"}
	if strings.Join(calls, ",") != strings.Join(want, ",") {
		t.Fatalf("calls=%v", calls)
	}
}

func TestTokenRejectsUnknownAccount(t *testing.T) {
	var calls []string
	srv := fakeIM(t, &calls)
	defer srv.Close()
	im := &IMClient{BaseURL: srv.URL, APIKey: "k", HTTP: &http.Client{Timeout: time.Second}}
	h := newHandler(im, newLimiter(30, time.Minute), "")

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/demo/token", strings.NewReader(`{"user_id":"admin"}`)))
	if rec.Code != http.StatusBadRequest || len(calls) != 0 {
		t.Fatalf("status=%d calls=%v", rec.Code, calls)
	}
}

func TestAccountsCarriesEpoch(t *testing.T) {
	file := filepath.Join(t.TempDir(), "epoch")
	if err := os.WriteFile(file, []byte("2026-12-08 04:00:01\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Setenv("DEMO_EPOCH_FILE", file)
	im := &IMClient{BaseURL: "http://im.invalid", PublicURL: "https://im.example.com", APIKey: "k"}
	h := newHandler(im, newLimiter(30, time.Minute), "")

	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/demo/accounts", nil))

	var resp struct {
		Data struct {
			Epoch     string `json:"epoch"`
			IMBaseURL string `json:"im_base_url"`
		} `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
		t.Fatal(err)
	}
	if rec.Code != http.StatusOK || resp.Data.Epoch != "2026-12-08 04:00:01" || resp.Data.IMBaseURL != "https://im.example.com" {
		t.Fatalf("status=%d body=%s", rec.Code, rec.Body.String())
	}
}
