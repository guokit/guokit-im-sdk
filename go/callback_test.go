package imserver

import (
	"errors"
	"strings"
	"testing"
	"time"
)

// 三门语言共用的固定向量（spec 第 4 节）。
const (
	cbSecret = "s3cret"
	cbTS     = "1700000000"
	cbBody   = `{"event":"before_send","data":{"from":"u1","to":"u2"}}`
	cbSig    = "5875f644ee21d2b48c6b85c0e89d675b8cb522edc45884eaa7f8442b392b6917"
)

func at(sec int64) CallbackOption { return WithNow(func() time.Time { return time.Unix(sec, 0) }) }

func TestVerifyCallbackOK(t *testing.T) {
	e, err := VerifyCallback([]byte(cbBody), cbTS, cbSig, cbSecret, at(1700000000+300))
	if err != nil || e.Name != "before_send" || e.Data["from"] != "u1" || e.Data["to"] != "u2" {
		t.Fatalf("VerifyCallback = %+v, %v", e, err)
	}
}

func TestVerifyCallbackRejects(t *testing.T) {
	cases := map[string]func() error{
		"改一个字节": func() error {
			_, err := VerifyCallback([]byte(strings.Replace(cbBody, "u2", "u3", 1)), cbTS, cbSig, cbSecret, at(1700000000))
			return err
		},
		"过期": func() error {
			_, err := VerifyCallback([]byte(cbBody), cbTS, cbSig, cbSecret, at(1700000000+301))
			return err
		},
		"非数字时间戳": func() error {
			_, err := VerifyCallback([]byte(cbBody), "17e8", cbSig, cbSecret, at(1700000000))
			return err
		},
		"空时间戳": func() error {
			_, err := VerifyCallback([]byte(cbBody), "", cbSig, cbSecret, at(1700000000))
			return err
		},
	}
	for name, f := range cases {
		var e *Error
		if err := f(); !errors.As(err, &e) || e.Code != CodeCallbackInvalid {
			t.Errorf("%s：应为 CALLBACK_INVALID，实际 %v", name, err)
		}
	}
}

func TestCallbackReplies(t *testing.T) {
	for got, want := range map[string]string{
		string(Reject("含中文/斜杠<a>")): `{"code":0,"data":{"allow":false,"reason":"含中文/斜杠<a>"}}`,
		string(Allow()):             `{"code":0,"data":{"allow":true}}`,
		string(Ack()):               `{"code":0}`,
	} {
		if got != want {
			t.Errorf("应答 = %s，要 %s", got, want)
		}
	}
}
