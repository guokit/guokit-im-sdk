package imserver

import "fmt"

// SDK 自己产生的错误码；其余错误码都来自服务端响应包的 code。
const (
	CodeNetwork         = "NETWORK"          // 连接失败、超时、读响应失败（HTTPStatus 为 0）
	CodeInternal        = "INTERNAL"         // 响应不是合法的 JSON 响应包，或 data 解析失败
	CodeCallbackInvalid = "CALLBACK_INVALID" // 回调验签失败
)

// Error 是 SDK 的全部错误：业务错误（Code 为服务端错误码，如 IM_USER_NOT_FOUND）、
// 网络错误（NETWORK）、响应异常（INTERNAL）、回调验签失败（CALLBACK_INVALID）。
// 用 errors.As 取出；网络错误可以继续 errors.Is(err, context.DeadlineExceeded) 等判断原错误。
type Error struct {
	Code       string
	Message    string
	HTTPStatus int // 网络错误与回调验签失败为 0；4xx / 5xx 照响应包判断，不算网络错误
	cause      error
}

func (e *Error) Error() string {
	if e.HTTPStatus != 0 {
		return fmt.Sprintf("imserver: %s: %s (HTTP %d)", e.Code, e.Message, e.HTTPStatus)
	}
	return fmt.Sprintf("imserver: %s: %s", e.Code, e.Message)
}

// Unwrap 返回网络错误的原错误，其余为 nil。
func (e *Error) Unwrap() error { return e.cause }
