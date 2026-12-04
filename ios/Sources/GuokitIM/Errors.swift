// 对应 Dart：flutter/lib/src/errors.dart
// SDK 对外抛出的错误类型。
import Foundation

/// IM 接口调用失败。
///
/// - `code`：服务端的字符串错误码（如 `IM_USER_NOT_FOUND`、`IM_TOKEN_INVALID`），或 SDK 自己的两个码：
///   - `NETWORK`：超时、断网、连接失败等，没拿到 HTTP 响应，此时 `httpStatus` 为 0；
///   - `BAD_RESPONSE`：拿到了响应但不是合法的响应包（如网关返回的 HTML 错误页）。
/// - `message`：服务端的中文说明，或 SDK 给出的原因。
/// - `httpStatus`：HTTP 状态码；业务失败多为 200（见接入文档 §3）。
public struct ImApiError: Error, Sendable, Equatable, CustomStringConvertible {
    public let code: String
    public let message: String
    public let httpStatus: Int

    public init(_ code: String, _ message: String, _ httpStatus: Int) {
        self.code = code
        self.message = message
        self.httpStatus = httpStatus
    }

    /// 令牌缺失 / 过期 / 用户被封或被踢（HTTP 401 `IM_TOKEN_INVALID`）。
    public var isTokenInvalid: Bool { code == "IM_TOKEN_INVALID" }

    /// 没拿到 HTTP 响应（超时、断网等）。
    public var isNetwork: Bool { code == "NETWORK" }

    /// 稍后重试可能成功：网络错误、HTTP 5xx、`IM_RATE_LIMITED`。
    /// 发送层据此把消息标为可重发的 `failed`（spec §3.5）。
    public var isTemporary: Bool {
        isNetwork || httpStatus >= 500 || code == "IM_RATE_LIMITED"
    }

    public var description: String { "ImApiError(\(code), HTTP \(httpStatus)): \(message)" }
}

/// 用户已被封禁或已登出，不应再尝试连接。
///
/// 约定（spec §3.6）：接入方的 `tokenProvider` 发现自家后端判定该用户已封禁 / 已登出时抛出本错误，
/// SDK 会走 `kickedOutStream` 并停止重连。抛其他错误则视为临时失败。
/// SDK 内部对它一律原样上抛，不包装成 `ImApiError`。
public struct ImKickedOutError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String = "用户已被封禁或已登出") { self.message = message }
    public var description: String { "ImKickedOutError: \(message)" }
}

/// 参数用错（编程错误）。对应 Dart 的 `ArgumentError`。
public struct ImArgumentError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { "ImArgumentError: \(message)" }
}

/// 调用时机不对（编程错误）：未登录、已登出、本地存储未打开等。对应 Dart 的 `StateError`。
///
/// 登出后还没返回的调用抛 `.loggedOut`；存储没 `open` 就读写抛 `.notOpen`。
public struct ImStateError: Error, Sendable, Equatable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { "ImStateError: \(message)" }

    /// 本地存储还没 `open`。
    public static let notOpen = ImStateError("ImStore 未打开")
    /// 这次登录已登出，旧账号的迟到调用一律拒绝。
    public static let loggedOut = ImStateError("已登出")
    /// 还没登录。
    public static let notLoggedIn = ImStateError("GuokitIM 未登录")
}
