// 对应 Dart：flutter/lib/src/errors.dart；iOS：Errors.swift
// SDK 对外抛出的异常类型，全部继承 Exception。
package io.github.guokit.im

/**
 * IM 接口调用失败。
 *
 * - [code]：服务端的字符串错误码（如 `IM_USER_NOT_FOUND`、`IM_TOKEN_INVALID`），或 SDK 自己的两个码：
 *   - `NETWORK`：超时、断网、连接失败等，没拿到 HTTP 响应，此时 [httpStatus] 为 0；
 *   - `BAD_RESPONSE`：拿到了响应但不是合法的响应包（如网关返回的 HTML 错误页）。
 * - [message]：服务端的中文说明，或 SDK 给出的原因。
 * - [httpStatus]：HTTP 状态码；业务失败多为 200（见接入文档 §3）。
 */
public class ImApiError(
    public val code: String,
    override val message: String,
    public val httpStatus: Int,
) : Exception(message) {
    /** 令牌缺失 / 过期 / 用户被封或被踢（HTTP 401 `IM_TOKEN_INVALID`）。 */
    public val isTokenInvalid: Boolean get() = code == "IM_TOKEN_INVALID"

    /** 没拿到 HTTP 响应（超时、断网等）。 */
    public val isNetwork: Boolean get() = code == "NETWORK"

    /** 稍后重试可能成功：网络错误、HTTP 5xx、`IM_RATE_LIMITED`。发送层据此把消息标为可重发的 `FAILED`。 */
    public val isTemporary: Boolean
        get() = isNetwork || httpStatus >= 500 || code == "IM_RATE_LIMITED"

    override fun toString(): String = "ImApiError($code, HTTP $httpStatus): $message"
}

/**
 * 用户已被封禁或已登出，不应再尝试连接。
 *
 * 约定：接入方的 `tokenProvider` 发现自家后端判定该用户已封禁 / 已登出时抛出本异常，
 * SDK 会走 `kickedOutFlow` 并停止重连。抛其他异常则视为临时失败。
 * SDK 内部对它一律原样上抛，不包装成 [ImApiError]。
 */
public class ImKickedOutError(
    override val message: String = "用户已被封禁或已登出",
) : Exception(message) {
    override fun toString(): String = "ImKickedOutError: $message"
}

/** 参数用错（编程错误）。对应 Dart 的 `ArgumentError`。 */
public class ImArgumentError(override val message: String) : Exception(message) {
    override fun toString(): String = "ImArgumentError: $message"
}

/**
 * 调用时机不对（编程错误）：未登录、已登出、本地存储未打开等。对应 Dart 的 `StateError`。
 *
 * 登出后还没返回的调用抛 [loggedOut]；存储没 `open` 就读写抛 [notOpen]。
 */
public class ImStateError(override val message: String) : Exception(message) {
    override fun toString(): String = "ImStateError: $message"

    public companion object {
        /** 本地存储还没 `open`。 */
        public val notOpen: ImStateError get() = ImStateError("ImStore 未打开")

        /** 这次登录已登出，旧账号的迟到调用一律拒绝。 */
        public val loggedOut: ImStateError get() = ImStateError("已登出")

        /** 还没登录。 */
        public val notLoggedIn: ImStateError get() = ImStateError("GuokitIM 未登录")
    }
}

/** 时间字符串格式不对。对应 Dart 的 `FormatException`。 */
public class ImFormatError(
    override val message: String,
    public val source: String? = null,
) : Exception(message) {
    override fun toString(): String =
        if (source == null) "ImFormatError: $message" else "ImFormatError: $message ($source)"
}

/** 解析服务端 / 存储 JSON 时类型不符。对应 Dart 的 TypeError / NoSuchMethodError。 */
public class ImParseError(override val message: String) : Exception(message) {
    override fun toString(): String = "ImParseError: $message"
}
