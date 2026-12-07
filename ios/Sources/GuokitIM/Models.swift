// 对应 Dart：flutter/lib/src/models.dart
//
// SDK 对外模型。两套序列化，别混：
// - `fromServer`：解析服务端响应 / 推送（接入文档 §3、§5），时间是东八区字符串。
// - `toJson()` / `init(json:)`：SDK 内部格式，给本地存储层用，时间是 UTC 毫秒时间戳。
//
// 与 Dart 的不可直译处：
// - Dart 的 `Map<String, dynamic>` 内容字段改用 `JSONValue`；
// - Dart 的 `copyWith(Object? x = _unset)` 改用双层可选：不传（nil）= 保持原值，传 `.some(nil)` = 清空；
// - Dart 的 `Duration` 改用秒（`TimeInterval`）。
import Foundation

// MARK: - JSONValue

/// 任意 JSON 值，用于自定义消息内容、extras 等无固定结构的字段。
public enum JSONValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    /// 从 `JSONSerialization` 产物（或任意 Any）转换。`NSNumber` 的布尔与数字按底层类型区分；
    /// 不认识的类型按 `.null` 处理（JSON 解码结果里不会出现）。
    public init(any v: Any?) {
        guard let v = v else { self = .null; return }
        if let j = v as? JSONValue { self = j; return }
        if v is NSNull { self = .null; return }
        if let s = v as? String { self = .string(s); return }
        if let n = v as? NSNumber {
            self = jsonIsBool(n) ? .bool(n.boolValue) : .number(n.doubleValue)
            return
        }
        if let a = v as? [Any] { self = .array(a.map { JSONValue(any: $0) }); return }
        if let m = v as? [String: Any] { self = .object(m.mapValues { JSONValue(any: $0) }); return }
        self = .null
    }

    /// 转回 `JSONSerialization` 可用的 Any。整数值的数字输出成 `Int`，避免 `1.0`。
    public func toAny() -> Any {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return b
        case .number(let d):
            if d == d.rounded(), abs(d) < 9.0e15 { return Int(d) }
            return d
        case .string(let s): return s
        case .array(let a): return a.map { $0.toAny() }
        case .object(let o): return o.mapValues { $0.toAny() }
        }
    }

    public var isNull: Bool { if case .null = self { return true } else { return false } }
    public var stringValue: String? { if case .string(let s) = self { return s } else { return nil } }
    public var boolValue: Bool? { if case .bool(let b) = self { return b } else { return nil } }
    public var doubleValue: Double? { if case .number(let d) = self { return d } else { return nil } }
    /// 数字截断取整（对应 Dart `num.toInt()`）。
    public var intValue: Int? {
        if case .number(let d) = self, d.isFinite { return Int(d) }
        return nil
    }
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a } else { return nil } }
    public var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o } else { return nil } }

    public subscript(key: String) -> JSONValue? { objectValue?[key] }

    /// 把 `[String: JSONValue]` 转成 `[String: Any]`。
    public static func anyObject(_ o: [String: JSONValue]) -> [String: Any] { o.mapValues { $0.toAny() } }
    /// 把 `[String: Any]` 转成 `[String: JSONValue]`。
    public static func object(from m: [String: Any]) -> [String: JSONValue] { m.mapValues { JSONValue(any: $0) } }
}

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral {
    public init(nilLiteral: ()) { self = .null }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(Dictionary(elements, uniquingKeysWith: { _, b in b }))
    }
}

// NSNumber 是不是布尔（JSONSerialization 与 Swift Bool 装箱都是 CFBoolean）。
private func jsonIsBool(_ n: NSNumber) -> Bool { CFGetTypeID(n) == CFBooleanGetTypeID() }

// MARK: - 解析辅助（对应 Dart 的 `as` 强转：类型不对就抛）

/// 解析服务端 / 存储 JSON 时类型不符。对应 Dart 的 TypeError / NoSuchMethodError。
public struct ImParseError: Error, Equatable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { "ImParseError: \(message)" }
}

private enum J {
    static func fail(_ key: String, _ want: String) -> ImParseError {
        ImParseError("字段 \(key) 应为 \(want)")
    }
    /// 数字（排除布尔）。
    static func num(_ v: Any?) -> NSNumber? {
        guard let n = v as? NSNumber, !jsonIsBool(n) else { return nil }
        return n
    }
    static func str(_ j: [String: Any], _ k: String) throws -> String {
        guard let s = j[k] as? String else { throw fail(k, "string") }
        return s
    }
    static func strOpt(_ j: [String: Any], _ k: String) throws -> String? {
        guard let v = j[k], !(v is NSNull) else { return nil }
        guard let s = v as? String else { throw fail(k, "string") }
        return s
    }
    static func int(_ j: [String: Any], _ k: String) throws -> Int {
        guard let n = num(j[k]) else { throw fail(k, "number") }
        return n.intValue
    }
    static func intOpt(_ j: [String: Any], _ k: String) throws -> Int? {
        guard let v = j[k], !(v is NSNull) else { return nil }
        guard let n = num(v) else { throw fail(k, "number") }
        return n.intValue
    }
    static func bool(_ j: [String: Any], _ k: String) throws -> Bool {
        guard let n = j[k] as? NSNumber, jsonIsBool(n) else { throw fail(k, "bool") }
        return n.boolValue
    }
    static func boolOpt(_ j: [String: Any], _ k: String) throws -> Bool? {
        guard let v = j[k], !(v is NSNull) else { return nil }
        guard let n = v as? NSNumber, jsonIsBool(n) else { throw fail(k, "bool") }
        return n.boolValue
    }
    /// 可空的子对象；存在但不是对象就抛。
    static func mapOpt(_ j: [String: Any], _ k: String) throws -> [String: Any]? {
        guard let v = j[k], !(v is NSNull) else { return nil }
        guard let m = v as? [String: Any] else { throw fail(k, "object") }
        return m
    }
    /// 对应 Dart `_map`：null 给空 Map，非 Map 抛。
    static func jsonMap(_ j: [String: Any], _ k: String) throws -> [String: JSONValue] {
        guard let m = try mapOpt(j, k) else { return [:] }
        return JSONValue.object(from: m)
    }
    static func fromMs(_ j: [String: Any], _ k: String) throws -> Date {
        Date(timeIntervalSince1970: Double(try int(j, k)) / 1000)
    }
    static func fromMsOpt(_ j: [String: Any], _ k: String) throws -> Date? {
        try intOpt(j, k).map { Date(timeIntervalSince1970: Double($0) / 1000) }
    }
    static func cst(_ j: [String: Any], _ k: String) throws -> Date { try parseCst(try str(j, k)) }
    static func cstOpt(_ j: [String: Any], _ k: String) throws -> Date? {
        try strOpt(j, k).map(parseCst)
    }
    /// 对应 Dart `_cstOrNull`：非字符串或空串都当没有。
    static func cstLenient(_ j: [String: Any], _ k: String) throws -> Date? {
        if let s = j[k] as? String, !s.isEmpty { return try parseCst(s) }
        return nil
    }
    static func ms(_ d: Date?) -> Any { d.map { Int(($0.timeIntervalSince1970 * 1000).rounded()) } ?? NSNull() }
    static func orNull(_ s: String?) -> Any { s ?? NSNull() }
    static func orNull(_ i: Int?) -> Any { i ?? NSNull() }
    /// 对应 Dart `_role`：只认 1、2，其余为 0。
    static func role(_ j: [String: Any], _ k: String) -> Int {
        if let n = num(j[k]), n.doubleValue == 1 || n.doubleValue == 2 { return n.intValue }
        return 0
    }
}

// MARK: - 令牌

/// 用户令牌，由接入方的 `tokenProvider` 返回。
public struct ImToken: Sendable, Equatable {
    /// 不透明字符串，不要解析它。
    public let token: String
    /// 过期时间（UTC）。
    public let expiresAt: Date

    public init(token: String, expiresAt: Date) {
        self.token = token
        self.expiresAt = expiresAt
    }

    /// 解析接入方后端原样透传的签令牌结果 `{"token", "expires_at"}`（`expires_at` 为东八区字符串）。
    public static func fromServer(_ json: [String: Any]) throws -> ImToken {
        ImToken(token: try J.str(json, "token"), expiresAt: try J.cst(json, "expires_at"))
    }
}

// MARK: - 状态枚举

/// 本地消息状态。服务端拉来 / 推来的消息一律是 `sent`。
public enum ImMessageStatus: String, Sendable, Equatable, CaseIterable {
    /// 本设备发出、尚未拿到结果。
    case sending
    /// 服务端已接收（有 `id` / `seq`）。
    case sent
    /// 发送失败，可 `resend`（看 `errorCode` 决定是否值得重发）。
    case failed
    /// 被对方拉黑（`IM_BLOCKED`）或被发送前回调拒绝（`IM_MESSAGE_REJECTED`），不要重发。
    case rejected
}

/// 长连接状态。
public enum ImConnectionState: Sendable, Equatable {
    case connecting, connected, disconnected
}

// MARK: - 消息

/// 一条消息。
///
/// 服务端消息对象没有 `to`，`to` 由 SDK 推导（见 `fromServer`）。
/// `isSelf` 是构造时定下的字段（`from == 当前用户`），不是运行时计算——
/// 模型里不持有当前用户，切换账号时各用户的本地库本来就是分开的。
///
/// 没有 `Identifiable`：`id` 在本地「发送中 / 失败」时为 nil，列表里请用 `clientMsgId` 做标识。
public struct ImMessage: Sendable, Equatable, CustomStringConvertible {
    /// 服务端消息 id；本地「发送中 / 失败」时为 nil。
    public var id: Int?
    /// 客户端生成的幂等 id（UUID v4），重发时沿用。
    public var clientMsgId: String
    /// 会话 id；首条消息发送成功前为 nil。
    public var conversationId: Int?
    /// 会话内序号；未确认时为 nil。
    public var seq: Int?
    /// 计数序号：只数正常消息，群变动消息（`group_tip`）不自增，未读按它算。未确认、老服务端为 nil。
    public var cseq: Int?
    public var from: String
    /// 单聊、客服的对方；群消息恒为空串（看 `groupId`）。
    public var to: String
    /// 群消息的群号，单聊、客服为 nil。
    public var groupId: String?
    /// 是否当前用户发出（含本人在其他设备发出的）。
    public var isSelf: Bool
    /// `text` / `image` / `voice` / `file` / `video` / `location` / `user_card` / `custom`，已撤回的为 `recalled`（见 `isRecalled`），
    /// 群变动为 `group_tip`。保留字符串，服务端将来加类型时不至于解析失败，App 遇到不认识的类型请兜底显示。
    public var type: String
    /// 按 `type` 的内容，形状见接入文档 §5.1。
    public var content: [String: JSONValue]
    public var status: ImMessageStatus
    /// 失败 / 拒收时的错误码（服务端码或 `NETWORK`），成功时为 nil。
    public var errorCode: String?
    public var errorMessage: String?
    /// 服务端时间（UTC）；本地未确认的消息为本机发送时刻。
    public var createdAt: Date
    /// 本设备发出的图片、语音、文件、视频的本地文件路径（重发时重读用），其余为 nil；撤回后清空（文件本身不删）。
    public var localPath: String?
    /// 上传的图片、语音、文件、视频（content 有 `attachment_id`）的临时链接是何时取得的（UTC），用来判断是否该重拉（spec §3.5）。
    /// 其余消息为 nil。
    public var urlFetchedAt: Date?
    /// 客服消息的发送者：`agent` 坐席 / `bot` 机器人 / `system` 系统提示；普通消息为 nil。
    /// 旧版服务端、以及升级 SDK 前已缓存在本地的客服消息也是 nil，按坐席显示即可。
    /// 保留字符串，服务端将来加取值时不至于解析失败，不认识的按 `system` 处理。
    public var senderRole: String?

    public init(
        id: Int? = nil,
        clientMsgId: String,
        conversationId: Int? = nil,
        seq: Int? = nil,
        cseq: Int? = nil,
        from: String,
        to: String,
        isSelf: Bool,
        type: String,
        content: [String: JSONValue],
        status: ImMessageStatus,
        errorCode: String? = nil,
        errorMessage: String? = nil,
        createdAt: Date,
        localPath: String? = nil,
        urlFetchedAt: Date? = nil,
        senderRole: String? = nil,
        groupId: String? = nil
    ) {
        self.id = id
        self.clientMsgId = clientMsgId
        self.conversationId = conversationId
        self.seq = seq
        self.cseq = cseq
        self.from = from
        self.to = to
        self.isSelf = isSelf
        self.type = type
        self.content = content
        self.status = status
        self.errorCode = errorCode
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.localPath = localPath
        self.urlFetchedAt = urlFetchedAt
        self.senderRole = senderRole
        self.groupId = groupId
    }

    /// 解析服务端消息对象（发消息返回、拉消息列表、推送里的 `message`）。
    ///
    /// - `me`：当前登录用户 id，用来算 `isSelf` 与 `to`。
    /// - `peerId`：会话对方的 user_id。`from == me` 时 `to` 取它；调用方须传入，
    ///   缺省时 `to` 为空串（这条消息本人在别的设备发出、而本地还不知道会话对方）。
    /// - `from != me` 时 `to = me`，与 `peerId` 无关。
    /// - 上传图（content 有 `attachment_id`）的链接是服务端读取时现签的，`urlFetchedAt` 取本机当前时间。
    public static func fromServer(_ json: [String: Any], me: String, peerId: String? = nil) throws -> ImMessage {
        let from = try J.str(json, "from")
        let isSelf = from == me
        let content = try J.jsonMap(json, "content")
        let gid = try J.strOpt(json, "group_id")
        let groupId = (gid == nil || gid!.isEmpty) ? nil : gid
        return ImMessage(
            id: try J.intOpt(json, "id"),
            clientMsgId: try J.str(json, "client_msg_id"),
            conversationId: try J.intOpt(json, "conversation_id"),
            seq: try J.intOpt(json, "seq"),
            cseq: try J.intOpt(json, "cseq"),
            from: from,
            to: groupId != nil ? "" : (isSelf ? (peerId ?? "") : me),
            isSelf: isSelf,
            type: try J.str(json, "type"),
            content: content,
            status: .sent,
            createdAt: try J.cst(json, "created_at"),
            urlFetchedAt: content.keys.contains("attachment_id") ? Date() : nil,
            senderRole: try J.strOpt(json, "sender_role"),
            groupId: groupId
        )
    }

    /// 读取 `toJson()` 的产物（存储层用）。
    public init(json: [String: Any]) throws {
        guard let status = ImMessageStatus(rawValue: try J.str(json, "status")) else {
            throw ImParseError("未知的消息状态 \(json["status"] ?? "")")
        }
        self.init(
            id: try J.intOpt(json, "id"),
            clientMsgId: try J.str(json, "client_msg_id"),
            conversationId: try J.intOpt(json, "conversation_id"),
            seq: try J.intOpt(json, "seq"),
            cseq: try J.intOpt(json, "cseq"),
            from: try J.str(json, "from"),
            to: try J.str(json, "to"),
            isSelf: try J.bool(json, "is_self"),
            type: try J.str(json, "type"),
            content: try J.jsonMap(json, "content"),
            status: status,
            errorCode: try J.strOpt(json, "error_code"),
            errorMessage: try J.strOpt(json, "error_message"),
            createdAt: try J.fromMs(json, "created_at"),
            localPath: try J.strOpt(json, "local_path"),
            urlFetchedAt: try J.fromMsOpt(json, "url_fetched_at"),
            senderRole: try J.strOpt(json, "sender_role"),
            groupId: try J.strOpt(json, "group_id")
        )
    }

    /// 是否机器人发的。内容由 AI 生成，**界面上要向用户标识**（如「AI 生成」）。
    public var isBot: Bool { senderRole == "bot" }

    /// 是否已撤回。原文已不在，界面显示「消息已撤回」即可；撤回不可逆。
    public var isRecalled: Bool { type == "recalled" }

    /// 谁撤回的：`sender` 发送者 / `agent` 坐席 / `server` 接入方 / `admin` 群主或管理员；没撤回为 nil。
    public var recalledBy: String? { isRecalled ? content["by"]?.stringValue : nil }

    /// 语音时长（秒）；不是语音为 nil。
    public var voiceDuration: TimeInterval? {
        guard type == "voice", let d = content["duration"]?.intValue else { return nil }
        return TimeInterval(d)
    }

    /// 视频时长（秒），发送端上报；不是视频为 nil。
    public var videoDuration: TimeInterval? {
        guard type == "video", let d = content["duration"]?.intValue else { return nil }
        return TimeInterval(d)
    }

    /// 文件名；不是文件为 nil。
    public var fileName: String? { type == "file" ? content["name"]?.stringValue : nil }

    /// 文件、视频的字节数；其余类型为 nil，本设备发出、还没上传完的也是 nil。
    public var fileSize: Int? {
        type == "file" || type == "video" ? content["size"]?.intValue : nil
    }

    /// 业务卡片（接入文档 §5.9）：custom 消息的 `content["data"]["im_card"]`；
    /// 不是 custom、没带卡片或卡片缺 `title` 时为 nil，调用方退回显示 `desc`（格式由服务端发送时把关）。
    public var card: ImCard? { type == "custom" ? ImCard.tryParse(content["data"]) : nil }

    /// 个人名片（接入文档 §5.1，服务端 v1.32.0 起）：`user_card` 消息的 `{user_id, nickname, avatar_url}`。
    /// 昵称头像是发送那一刻的快照；本设备刚发出、还没确认的只有 `userId`。不是名片或缺 `user_id` 时为 nil。
    public var userCard: ImUserCard? { type == "user_card" ? ImUserCard.tryParse(content) : nil }

    /// 复制并替换部分字段。可空字段用双层可选：不传（nil）= 保持原值；传 `.some(nil)` = 清空
    /// （如重发前清掉 `errorCode`）；传 `.some(x)` 或直接传值 = 设置。
    public func copyWith(
        id: Int?? = nil,
        clientMsgId: String? = nil,
        conversationId: Int?? = nil,
        seq: Int?? = nil,
        cseq: Int?? = nil,
        from: String? = nil,
        to: String? = nil,
        isSelf: Bool? = nil,
        type: String? = nil,
        content: [String: JSONValue]? = nil,
        status: ImMessageStatus? = nil,
        errorCode: String?? = nil,
        errorMessage: String?? = nil,
        createdAt: Date? = nil,
        localPath: String?? = nil,
        urlFetchedAt: Date?? = nil,
        senderRole: String?? = nil,
        groupId: String?? = nil
    ) -> ImMessage {
        ImMessage(
            id: id ?? self.id,
            clientMsgId: clientMsgId ?? self.clientMsgId,
            conversationId: conversationId ?? self.conversationId,
            seq: seq ?? self.seq,
            cseq: cseq ?? self.cseq,
            from: from ?? self.from,
            to: to ?? self.to,
            isSelf: isSelf ?? self.isSelf,
            type: type ?? self.type,
            content: content ?? self.content,
            status: status ?? self.status,
            errorCode: errorCode ?? self.errorCode,
            errorMessage: errorMessage ?? self.errorMessage,
            createdAt: createdAt ?? self.createdAt,
            localPath: localPath ?? self.localPath,
            urlFetchedAt: urlFetchedAt ?? self.urlFetchedAt,
            senderRole: senderRole ?? self.senderRole,
            groupId: groupId ?? self.groupId
        )
    }

    /// SDK 内部格式（存储层用）：`content` 仍是对象，`created_at` 为 UTC 毫秒时间戳，`status` 为枚举名。
    /// 空值写 `NSNull`，键齐全（与 Dart 一致）。
    public func toJson() -> [String: Any] {
        [
            "id": J.orNull(id),
            "client_msg_id": clientMsgId,
            "conversation_id": J.orNull(conversationId),
            "seq": J.orNull(seq),
            "cseq": J.orNull(cseq),
            "from": from,
            "to": to,
            "is_self": isSelf,
            "type": type,
            "content": JSONValue.anyObject(content),
            "status": status.rawValue,
            "error_code": J.orNull(errorCode),
            "error_message": J.orNull(errorMessage),
            "created_at": J.ms(createdAt),
            "local_path": J.orNull(localPath),
            "url_fetched_at": J.ms(urlFetchedAt),
            "sender_role": J.orNull(senderRole),
            "group_id": J.orNull(groupId),
        ]
    }

    public var description: String {
        "ImMessage(id: \(id.map(String.init) ?? "nil"), cmid: \(clientMsgId), conv: \(conversationId.map(String.init) ?? "nil"), "
            + "seq: \(seq.map(String.init) ?? "nil"), \(from)→\(to), \(type), \(status.rawValue)\(errorCode.map { " \($0)" } ?? ""))"
    }
}

// MARK: - 业务卡片

/// 业务卡片 `custom.data.im_card` 的一行关键信息，是发送那一刻的快照。
public struct ImCardField: Sendable, Equatable {
    public let label: String
    public let value: String
    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// 业务卡片外壳（接入文档 §5.9）。发送时把同形状的对象放进 `sendCustom` 的 `data["im_card"]`，
/// 服务端校验；这里只负责解析，渲染由 App 自己做。
///
/// 各端取自己能用的链接：网站 / H5 用 `webLink`，原生 App 用 `appLink`，
/// 小程序用 `mpPath`（`mpAppid` 不为空时跳到另一个小程序）。
public struct ImCard: Sendable, Equatable {
    public let title: String
    /// 推荐 `order` / `product` / `service` / `article` / `page`，只用来显示类型名和图标。
    public let kind: String?
    public let subtitle: String?
    /// 封面或缩略图（https）。
    public let image: String?
    /// 关键信息，发送那一刻的快照，最新状态以点开详情为准。
    public let fields: [ImCardField]
    /// 网站、H5、客服工作台用（https）。
    public let webLink: String?
    /// 原生 App 内跳转用，例如 `example://order/1`。
    public let appLink: String?
    /// 小程序页面路径，例如 `/pages/order/detail?id=1`。
    public let mpPath: String?
    /// 为空：跳本小程序内的 `mpPath`；不为空：跳到这个 AppID 的小程序。
    public let mpAppid: String?

    public init(
        title: String,
        kind: String? = nil,
        subtitle: String? = nil,
        image: String? = nil,
        fields: [ImCardField] = [],
        webLink: String? = nil,
        appLink: String? = nil,
        mpPath: String? = nil,
        mpAppid: String? = nil
    ) {
        self.title = title
        self.kind = kind
        self.subtitle = subtitle
        self.image = image
        self.fields = fields
        self.webLink = webLink
        self.appLink = appLink
        self.mpPath = mpPath
        self.mpAppid = mpAppid
    }

    /// 解析 custom 消息的 `content["data"]`，取其中的 `im_card`。
    ///
    /// 没带卡片、`title` 不是非空字符串时返回 nil；其余字段类型不对按缺省处理，
    /// `fields` 只收 label、value 都是非空字符串的项。不抛错。
    public static func tryParse(_ data: JSONValue?) -> ImCard? {
        guard let c = data?["im_card"]?.objectValue else { return nil }
        guard let title = c["title"]?.stringValue,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        func str(_ key: String) -> String? {
            if let v = c[key]?.stringValue, !v.isEmpty { return v }
            return nil
        }
        var fields: [ImCardField] = []
        for f in c["fields"]?.arrayValue ?? [] {
            guard let o = f.objectValue,
                  let label = o["label"]?.stringValue, !label.isEmpty,
                  let value = o["value"]?.stringValue, !value.isEmpty else { continue }
            fields.append(ImCardField(label: label, value: value))
        }
        return ImCard(
            title: title, kind: str("kind"), subtitle: str("subtitle"), image: str("image"),
            fields: fields, webLink: str("web_link"), appLink: str("app_link"),
            mpPath: str("mp_path"), mpAppid: str("mp_appid"))
    }
}

// MARK: - 个人名片

/// 个人名片消息的内容（`ImMessage.userCard`）。点开名片加好友时，把这条消息的 `id` 作为
/// `addFriend` 的 `cardMessageId` 带上，对方的申请里就会显示推荐人。
public struct ImUserCard: Sendable, Equatable {
    public let userId: String
    /// 发送那一刻的昵称快照，之后对方改资料不回写；没有为空串。
    public let nickname: String
    /// 发送那一刻的头像快照；没有为空串。
    public let avatarUrl: String

    public init(userId: String, nickname: String = "", avatarUrl: String = "") {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }

    /// 解析 `user_card` 消息的 content；`user_id` 不是非空字符串时返回 nil，其余字段类型不对按空串。不抛错。
    public static func tryParse(_ content: [String: JSONValue]) -> ImUserCard? {
        guard let uid = content["user_id"]?.stringValue, !uid.isEmpty else { return nil }
        return ImUserCard(
            userId: uid,
            nickname: content["nickname"]?.stringValue ?? "",
            avatarUrl: content["avatar_url"]?.stringValue ?? "")
    }
}

// MARK: - 会话

/// 会话列表里的最后一条消息摘要（不是完整消息，服务端只给这几个字段）。
public struct ImMessagePreview: Sendable, Equatable {
    public let seq: Int
    public let from: String
    public let type: String
    /// 预览文字：text 前 50 字，image `[图片]`，voice `[语音]`，file `[文件] 名字`（共 50 字以内），video `[视频]`，
    /// location `[位置]`，user_card `[个人名片] 昵称`（共 50 字以内），custom 取 `desc`，已撤回 `[消息已撤回]`。
    public let preview: String
    public let createdAt: Date

    public init(seq: Int, from: String, type: String, preview: String, createdAt: Date) {
        self.seq = seq
        self.from = from
        self.type = type
        self.preview = preview
        self.createdAt = createdAt
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImMessagePreview {
        ImMessagePreview(
            seq: try J.int(json, "seq"), from: try J.str(json, "from"), type: try J.str(json, "type"),
            preview: try J.str(json, "preview"), createdAt: try J.cst(json, "created_at"))
    }

    /// 存储格式，时间为 UTC 毫秒时间戳。
    public init(json: [String: Any]) throws {
        self.init(
            seq: try J.int(json, "seq"), from: try J.str(json, "from"), type: try J.str(json, "type"),
            preview: try J.str(json, "preview"), createdAt: try J.fromMs(json, "created_at"))
    }

    public func toJson() -> [String: Any] {
        ["seq": seq, "from": from, "type": type, "preview": preview, "created_at": J.ms(createdAt)]
    }
}

/// 会话对方（服务端 User 形状）。资料以接入方自家用户系统为准，这里只是 IM 里登记的副本。
public struct ImPeer: Sendable, Equatable {
    /// 客服是 `@cs`（平台客服）或 `@cs:<主体标识>`，见 `ImConversation.serviceId`。
    public let userId: String
    /// 可能为空串。
    public let nickname: String
    /// 可能为空串。
    public let avatarUrl: String
    /// 本人给他设的好友备注，不是好友或没设为空串；有就优先显示。旧服务端恒为空串。
    public let remark: String

    public init(userId: String, nickname: String, avatarUrl: String, remark: String = "") {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.remark = remark
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImPeer {
        ImPeer(
            userId: try J.str(json, "user_id"),
            nickname: try J.strOpt(json, "nickname") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            remark: try J.strOpt(json, "remark") ?? "")
    }

    /// 存储格式与 `fromServer` 键名相同。
    public init(json: [String: Any]) throws { self = try ImPeer.fromServer(json) }

    public func copyWith(remark: String? = nil) -> ImPeer {
        ImPeer(userId: userId, nickname: nickname, avatarUrl: avatarUrl, remark: remark ?? self.remark)
    }

    public func toJson() -> [String: Any] {
        ["user_id": userId, "nickname": nickname, "avatar_url": avatarUrl, "remark": remark]
    }
}

/// 从客服号取主体标识：平台客服 `@cs` 是空串，`@cs:<主体标识>` 是主体标识，不是客服返回 nil。
public func csServiceId(_ userId: String) -> String? {
    if userId == "@cs" { return "" }
    return userId.hasPrefix("@cs:") ? String(userId.dropFirst(4)) : nil
}

/// 客服主体的客服号，发消息时当对方 id 用；`serviceId` 不传是平台客服。
public func csUserId(_ serviceId: String? = nil) -> String {
    guard let s = serviceId, !s.isEmpty else { return "@cs" }
    return "@cs:\(s)"
}

/// 会话列表里的群信息（我的视角）。
public struct ImConversationGroup: Sendable, Equatable {
    public let groupId: String
    /// 可能是空串，请自己拼成员名。
    public let name: String
    public let avatarUrl: String
    public let memberCount: Int
    /// 我的角色：2 群主、1 管理员、0 成员。
    public let role: Int
    /// 我已退群、被移出或群已解散：之后的消息看不到，会话停在退群那条。
    public let quit: Bool

    public init(groupId: String, name: String = "", avatarUrl: String = "", memberCount: Int = 0, role: Int = 0, quit: Bool = false) {
        self.groupId = groupId
        self.name = name
        self.avatarUrl = avatarUrl
        self.memberCount = memberCount
        self.role = role
        self.quit = quit
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImConversationGroup {
        ImConversationGroup(
            groupId: try J.str(json, "group_id"),
            name: try J.strOpt(json, "name") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            memberCount: try J.intOpt(json, "member_count") ?? 0,
            role: J.role(json, "role"),
            quit: try J.boolOpt(json, "quit") ?? false)
    }

    /// 存储格式与 `fromServer` 键名相同。
    public init(json: [String: Any]) throws { self = try ImConversationGroup.fromServer(json) }

    public func copyWith(name: String? = nil, avatarUrl: String? = nil, memberCount: Int? = nil, role: Int? = nil, quit: Bool? = nil) -> ImConversationGroup {
        ImConversationGroup(
            groupId: groupId, name: name ?? self.name, avatarUrl: avatarUrl ?? self.avatarUrl,
            memberCount: memberCount ?? self.memberCount, role: role ?? self.role, quit: quit ?? self.quit)
    }

    public func toJson() -> [String: Any] {
        ["group_id": groupId, "name": name, "avatar_url": avatarUrl,
         "member_count": memberCount, "role": role, "quit": quit]
    }
}

/// 群会话的 `ImConversation.peer` 占位：保持非空，老代码 `conv.peer.xxx` 不受影响。判断是不是群用 `group != nil`。
private let groupPeer = ImPeer(userId: "", nickname: "", avatarUrl: "")

/// 一个会话（单聊、客服或群）。
///
/// `unread` 是计算属性（服务端口径），不单独存：`maxCseq`、`readCseq` 都非 nil 时为 `maxCseq − readCseq`
/// （群变动消息不计），否则为 `maxSeq − readSeq`（老服务端）。收到 `read` / `read_all` 推送只改已读位置，未读自动跟着变。
public struct ImConversation: Sendable, Equatable, Identifiable {
    public let id: Int
    /// `c2c` 普通单聊 / `service` 客服 / `group` 群。
    public let type: String
    /// 会话对方。群会话是 `userId` 为空串的占位（不是 nil），判断是不是群用 `group != nil`。
    public let peer: ImPeer
    /// 本人清空过记录且之后没有新消息时为 nil；极少数情况下服务端也会不给。
    public let lastMessage: ImMessagePreview?
    public let maxSeq: Int
    public let readSeq: Int
    /// 计数序号（群变动消息不计）的上界与已读位置；老服务端、升级前的本地缓存为 nil，此时按 seq 算未读。
    public let maxCseq: Int?
    public let readCseq: Int?
    /// 最后消息时间（UTC），会话列表里非置顶会话按它倒序。
    public let lastMsgAt: Date
    /// 本人置顶该会话的时间（UTC），未置顶为 nil。
    public let pinnedAt: Date?
    /// 本人对该会话开了免打扰：`unread` 照常计数（可显示成小红点），但不计入总未读。
    public let muted: Bool
    /// 本人清空到的序号，`seq <= clearSeq` 的消息看不到；没清空过为 0。
    public let clearSeq: Int
    /// 对方读到哪条：自己发的 `seq <= peerReadSeq` 的消息即对方已读。
    /// 站点没开启对方已读、旧版服务端、客服会话为 nil，不要显示「已读 / 未读」。
    public let peerReadSeq: Int?
    /// 群会话的群信息，其余为 nil。
    public let group: ImConversationGroup?
    /// 群会话里有未读的 @ 我的消息；标已读后变 false。
    public let atMe: Bool

    public init(
        id: Int, type: String, peer: ImPeer, lastMessage: ImMessagePreview? = nil,
        maxSeq: Int, readSeq: Int, maxCseq: Int? = nil, readCseq: Int? = nil,
        lastMsgAt: Date, pinnedAt: Date? = nil, muted: Bool = false, clearSeq: Int = 0,
        peerReadSeq: Int? = nil, group: ImConversationGroup? = nil, atMe: Bool = false
    ) {
        self.id = id
        self.type = type
        self.peer = peer
        self.lastMessage = lastMessage
        self.maxSeq = maxSeq
        self.readSeq = readSeq
        self.maxCseq = maxCseq
        self.readCseq = readCseq
        self.lastMsgAt = lastMsgAt
        self.pinnedAt = pinnedAt
        self.muted = muted
        self.clearSeq = clearSeq
        self.peerReadSeq = peerReadSeq
        self.group = group
        self.atMe = atMe
    }

    /// 解析会话列表的一项（接入文档 §5.2 / §10.2）。服务端的 `unread` 字段不读，见 `unread`。
    /// 旧版服务端没有 `pinned_at` / `muted` / `clear_seq`，按未置顶、未免打扰、没清空过处理。
    public static func fromServer(_ json: [String: Any]) throws -> ImConversation {
        ImConversation(
            id: try J.int(json, "conversation_id"),
            type: try J.str(json, "type"),
            peer: try J.mapOpt(json, "peer").map(ImPeer.fromServer) ?? groupPeer,
            lastMessage: try J.mapOpt(json, "last_message").map(ImMessagePreview.fromServer),
            maxSeq: try J.int(json, "max_seq"),
            readSeq: try J.int(json, "read_seq"),
            maxCseq: try J.intOpt(json, "max_cseq"),
            readCseq: try J.intOpt(json, "read_cseq"),
            lastMsgAt: try J.cst(json, "last_msg_at"),
            pinnedAt: try J.cstOpt(json, "pinned_at"),
            muted: try J.boolOpt(json, "muted") ?? false,
            clearSeq: try J.intOpt(json, "clear_seq") ?? 0,
            peerReadSeq: try J.intOpt(json, "peer_read_seq"),
            group: try J.mapOpt(json, "group").map(ImConversationGroup.fromServer),
            atMe: try J.boolOpt(json, "at_me") ?? false)
    }

    /// 读取 `toJson()` 的产物（存储层用）。
    public init(json: [String: Any]) throws {
        self.init(
            id: try J.int(json, "id"),
            type: try J.str(json, "type"),
            peer: try J.mapOpt(json, "peer").map(ImPeer.init(json:)) ?? groupPeer,
            lastMessage: try J.mapOpt(json, "last_message").map(ImMessagePreview.init(json:)),
            maxSeq: try J.int(json, "max_seq"),
            readSeq: try J.int(json, "read_seq"),
            maxCseq: try J.intOpt(json, "max_cseq"),
            readCseq: try J.intOpt(json, "read_cseq"),
            lastMsgAt: try J.fromMs(json, "last_msg_at"),
            pinnedAt: try J.fromMsOpt(json, "pinned_at"),
            muted: try J.boolOpt(json, "muted") ?? false,
            clearSeq: try J.intOpt(json, "clear_seq") ?? 0,
            peerReadSeq: try J.intOpt(json, "peer_read_seq"),
            group: try J.mapOpt(json, "group").map(ImConversationGroup.init(json:)),
            atMe: try J.boolOpt(json, "at_me") ?? false)
    }

    public var isGroup: Bool { group != nil }

    /// 客服会话的主体标识：平台客服是空串，其他主体是它的标识；不是客服会话为 nil。
    public var serviceId: String? { csServiceId(peer.userId) }

    /// 按计数序号算未读：`maxCseq`、`readCseq` 都非 nil。
    public var hasCseq: Bool { maxCseq != nil && readCseq != nil }

    public var isService: Bool { type == "service" }

    public var pinned: Bool { pinnedAt != nil }

    /// 未读数，群变动消息不计（老服务端计入）。
    public var unread: Int {
        let (top, read) = hasCseq ? (maxCseq!, readCseq!) : (maxSeq, readSeq)
        return top > read ? top - read : 0
    }

    /// 可空字段用双层可选：不传（nil）= 保持原值；传 `.some(nil)` = 清空。
    public func copyWith(
        type: String? = nil,
        peer: ImPeer? = nil,
        lastMessage: ImMessagePreview?? = nil,
        maxSeq: Int? = nil,
        readSeq: Int? = nil,
        maxCseq: Int?? = nil,
        readCseq: Int?? = nil,
        lastMsgAt: Date? = nil,
        pinnedAt: Date?? = nil,
        muted: Bool? = nil,
        clearSeq: Int? = nil,
        peerReadSeq: Int?? = nil,
        group: ImConversationGroup?? = nil,
        atMe: Bool? = nil
    ) -> ImConversation {
        ImConversation(
            id: id,
            type: type ?? self.type,
            peer: peer ?? self.peer,
            lastMessage: lastMessage ?? self.lastMessage,
            maxSeq: maxSeq ?? self.maxSeq,
            readSeq: readSeq ?? self.readSeq,
            maxCseq: maxCseq ?? self.maxCseq,
            readCseq: readCseq ?? self.readCseq,
            lastMsgAt: lastMsgAt ?? self.lastMsgAt,
            pinnedAt: pinnedAt ?? self.pinnedAt,
            muted: muted ?? self.muted,
            clearSeq: clearSeq ?? self.clearSeq,
            peerReadSeq: peerReadSeq ?? self.peerReadSeq,
            group: group ?? self.group,
            atMe: atMe ?? self.atMe)
    }

    /// SDK 内部格式（存储层用），时间为 UTC 毫秒时间戳。
    public func toJson() -> [String: Any] {
        [
            "id": id,
            "type": type,
            "peer": peer.toJson(),
            "last_message": lastMessage?.toJson() ?? NSNull(),
            "max_seq": maxSeq,
            "read_seq": readSeq,
            "max_cseq": J.orNull(maxCseq),
            "read_cseq": J.orNull(readCseq),
            "last_msg_at": J.ms(lastMsgAt),
            "pinned_at": J.ms(pinnedAt),
            "muted": muted,
            "clear_seq": clearSeq,
            "peer_read_seq": J.orNull(peerReadSeq),
            "group": group?.toJson() ?? NSNull(),
            "at_me": atMe,
        ]
    }
}

// MARK: - 群

/// 群资料（我的视角，`GuokitIM.group`）。
public struct ImGroup: Sendable, Equatable, Identifiable {
    public let groupId: String
    public let conversationId: Int
    public let name: String
    public let avatarUrl: String
    public let ownerId: String
    public let notice: String
    /// 公告发布人，接入方后端发布为 `@system`。
    public let noticeBy: String
    public let noticeAt: Date?
    /// 全员禁言（群主、管理员不受限）。
    public let muteAll: Bool
    /// 只有群主和管理员能拉人。
    public let inviteAdminOnly: Bool
    public let memberCount: Int
    public let dismissed: Bool
    public let createdAt: Date
    /// 我的角色：2 群主、1 管理员、0 成员。
    public let role: Int
    public let quit: Bool
    /// 我的禁言到期时间（UTC），没禁言为 nil。
    public let muteUntil: Date?

    public var id: String { groupId }

    public init(
        groupId: String, conversationId: Int, name: String, avatarUrl: String, ownerId: String,
        notice: String, noticeBy: String, noticeAt: Date? = nil, muteAll: Bool, inviteAdminOnly: Bool,
        memberCount: Int, dismissed: Bool, createdAt: Date, role: Int, quit: Bool, muteUntil: Date? = nil
    ) {
        self.groupId = groupId
        self.conversationId = conversationId
        self.name = name
        self.avatarUrl = avatarUrl
        self.ownerId = ownerId
        self.notice = notice
        self.noticeBy = noticeBy
        self.noticeAt = noticeAt
        self.muteAll = muteAll
        self.inviteAdminOnly = inviteAdminOnly
        self.memberCount = memberCount
        self.dismissed = dismissed
        self.createdAt = createdAt
        self.role = role
        self.quit = quit
        self.muteUntil = muteUntil
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImGroup {
        ImGroup(
            groupId: try J.str(json, "group_id"),
            conversationId: try J.int(json, "conversation_id"),
            name: try J.strOpt(json, "name") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            ownerId: try J.strOpt(json, "owner_id") ?? "",
            notice: try J.strOpt(json, "notice") ?? "",
            noticeBy: try J.strOpt(json, "notice_by") ?? "",
            noticeAt: try J.cstLenient(json, "notice_at"),
            muteAll: try J.boolOpt(json, "mute_all") ?? false,
            inviteAdminOnly: try J.boolOpt(json, "invite_admin_only") ?? false,
            memberCount: try J.intOpt(json, "member_count") ?? 0,
            dismissed: try J.boolOpt(json, "dismissed") ?? false,
            createdAt: try J.cst(json, "created_at"),
            role: J.role(json, "role"),
            quit: try J.boolOpt(json, "quit") ?? false,
            muteUntil: try J.cstLenient(json, "mute_until"))
    }
}

/// 群成员（`GuokitIM.groupMembers`）。
public struct ImGroupMember: Sendable, Equatable, Identifiable {
    public let userId: String
    public let nickname: String
    public let avatarUrl: String
    public let role: Int
    public let muteUntil: Date?
    public let joinedAt: Date

    public var id: String { userId }

    public init(userId: String, nickname: String, avatarUrl: String, role: Int, muteUntil: Date? = nil, joinedAt: Date) {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.role = role
        self.muteUntil = muteUntil
        self.joinedAt = joinedAt
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImGroupMember {
        ImGroupMember(
            userId: try J.str(json, "user_id"),
            nickname: try J.strOpt(json, "nickname") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            role: J.role(json, "role"),
            muteUntil: try J.cstLenient(json, "mute_until"),
            joinedAt: try J.cst(json, "joined_at"))
    }
}

/// 拉人时被跳过的人：`not_found` 不存在或已注销、`disabled` 封禁、`blocked` 对方拉黑了你、
/// `not_friend` 站点只允许好友互发而不是好友。
public struct ImGroupSkipped: Sendable, Equatable {
    public let userId: String
    public let reason: String

    public init(userId: String, reason: String) {
        self.userId = userId
        self.reason = reason
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImGroupSkipped {
        ImGroupSkipped(userId: try J.str(json, "user_id"), reason: try J.str(json, "reason"))
    }
}

/// 一条搜索结果（`GuokitIM.searchMessages`）：`conversation` 取本地会话，本地还没有的为 nil（用 `message.conversationId` 自己取）。
public struct ImSearchHit: Sendable, Equatable {
    public let conversation: ImConversation?
    public let message: ImMessage
    public init(conversation: ImConversation?, message: ImMessage) {
        self.conversation = conversation
        self.message = message
    }
}

/// 搜索一页结果；`nextCursor` 为 nil 表示没有更多。
public struct ImSearchResult: Sendable, Equatable {
    public let items: [ImSearchHit]
    public let nextCursor: String?
    public init(items: [ImSearchHit], nextCursor: String?) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

/// 群变动（收到 `group_tip` 消息时发，`groupChangedStream`）。action 见接入文档 §5.18，将来可能增加。
public struct ImGroupChange: Sendable, Equatable {
    public let conversationId: Int
    public let groupId: String
    public let action: String
    /// 操作人；接入方后端操作为 `@system`。
    public let `operator`: String
    public let targets: [String]
    public let message: ImMessage

    public init(conversationId: Int, groupId: String, action: String, operator: String, targets: [String], message: ImMessage) {
        self.conversationId = conversationId
        self.groupId = groupId
        self.action = action
        self.operator = `operator`
        self.targets = targets
        self.message = message
    }
}

// MARK: - 站点开关

/// 站点开关（`GuokitIM.features`）。旧版服务端没有，全部按没开启。
public struct ImFeatures: Sendable, Equatable {
    /// 撤回时限（分钟），0 = 没开启，不要显示「撤回」。
    public let recallMinutes: Int
    /// 是否显示对方已读。
    public let readReceipt: Bool
    /// 当前用户能发的文件大小上限（MB），0 = 不能发，不要显示「文件」。
    public let fileMaxMb: Int
    /// 当前用户能发的视频大小上限（MB），0 = 不能发，不要显示「视频」。
    public let videoMaxMb: Int
    /// 只允许好友互发：为 true 时给陌生人发消息会被拒（`IM_NOT_FRIEND`），聊天入口宜提示「加好友后才能聊天」。
    public let friendOnly: Bool
    /// 本人的加好友方式（不是站点开关，同在 /me 里）：0 需要验证、1 任何人直接加、2 不允许任何人加。
    public let addPolicy: Int
    /// 本人是否允许别人通过个人名片加我（同在 /me 里，服务端 v1.32.0 起）；旧版服务端没有，按允许。
    public let addByCard: Bool

    public init(recallMinutes: Int, readReceipt: Bool, fileMaxMb: Int = 0, videoMaxMb: Int = 0, friendOnly: Bool = false, addPolicy: Int = 0, addByCard: Bool = true) {
        self.recallMinutes = recallMinutes
        self.readReceipt = readReceipt
        self.fileMaxMb = fileMaxMb
        self.videoMaxMb = videoMaxMb
        self.friendOnly = friendOnly
        self.addPolicy = addPolicy
        self.addByCard = addByCard
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImFeatures {
        let f = try J.mapOpt(json, "features") ?? [:]
        let policy = try J.intOpt(json, "add_policy") ?? 0
        return ImFeatures(
            recallMinutes: try J.intOpt(f, "recall_minutes") ?? 0,
            readReceipt: try J.boolOpt(f, "read_receipt") ?? false,
            fileMaxMb: try J.intOpt(f, "file_max_mb") ?? 0,
            videoMaxMb: try J.intOpt(f, "video_max_mb") ?? 0,
            friendOnly: try J.boolOpt(f, "friend_only") ?? false,
            addPolicy: policy >= 0 && policy <= 2 ? policy : 0,
            addByCard: try J.boolOpt(json, "add_by_card") ?? true)
    }
}

// MARK: - 好友

/// 好友（接入文档 §5.17）。一行 = 我把他当好友；`mutual` 为 false 表示对方已单向删了我。
public struct ImFriend: Sendable, Equatable, Identifiable {
    public let userId: String
    public let nickname: String
    public let avatarUrl: String
    /// 备注，没设为空串。
    public let remark: String
    /// 本人分组 id；可能残留已删分组的 id，按 `friendGroups()` 过滤。
    public let groupIds: [Int]
    public let mutual: Bool
    /// 成为好友的时间（UTC）。
    public let createdAt: Date?

    public var id: String { userId }

    public init(userId: String, nickname: String = "", avatarUrl: String = "", remark: String = "", groupIds: [Int] = [], mutual: Bool = false, createdAt: Date? = nil) {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.remark = remark
        self.groupIds = groupIds
        self.mutual = mutual
        self.createdAt = createdAt
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImFriend {
        var gids: [Int] = []
        if let raw = json["group_ids"], !(raw is NSNull) {
            guard let list = raw as? [Any] else { throw J.fail("group_ids", "array") }
            for v in list {
                guard let n = J.num(v) else { throw J.fail("group_ids", "number array") }
                gids.append(n.intValue)
            }
        }
        return ImFriend(
            userId: try J.str(json, "user_id"),
            nickname: try J.strOpt(json, "nickname") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            remark: try J.strOpt(json, "remark") ?? "",
            groupIds: gids,
            mutual: try J.boolOpt(json, "mutual") ?? false,
            createdAt: try J.cstOpt(json, "created_at"))
    }
}

/// 好友申请。`userId` 是对方：收到的是申请人，发出的是被申请人。
public struct ImFriendRequest: Sendable, Equatable, Identifiable {
    public let requestId: Int
    public let userId: String
    public let nickname: String
    public let avatarUrl: String
    public let message: String
    /// `pending` / `accepted` / `rejected` / `expired`（待处理超过 30 天）。
    public let status: String
    public let createdAt: Date
    public let updatedAt: Date
    /// 申请来源（服务端 v1.32.0 起）：空串 = 未标注，`card` = 通过个人名片。
    public let source: String
    /// 推荐人（名片发送者）；没有推荐人或推荐人已注销时为 nil。可显示成「通过 李四 的名片」。
    public let referrer: ImFriendReferrer?

    public var id: Int { requestId }

    public init(requestId: Int, userId: String, nickname: String, avatarUrl: String, message: String, status: String, createdAt: Date, updatedAt: Date, source: String = "", referrer: ImFriendReferrer? = nil) {
        self.requestId = requestId
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.message = message
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.referrer = referrer
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImFriendRequest {
        ImFriendRequest(
            requestId: try J.int(json, "request_id"),
            userId: try J.str(json, "user_id"),
            nickname: try J.strOpt(json, "nickname") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            message: try J.strOpt(json, "message") ?? "",
            status: try J.str(json, "status"),
            createdAt: try J.cst(json, "created_at"),
            updatedAt: try J.cst(json, "updated_at"),
            source: try J.strOpt(json, "source") ?? "",
            referrer: try J.mapOpt(json, "referrer").map(ImFriendReferrer.fromServer))
    }
}

/// 好友申请的推荐人（名片发送者）。昵称为当前昵称。
public struct ImFriendReferrer: Sendable, Equatable {
    public let userId: String
    public let nickname: String

    public init(userId: String, nickname: String = "") {
        self.userId = userId
        self.nickname = nickname
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImFriendReferrer {
        ImFriendReferrer(userId: try J.str(json, "user_id"), nickname: try J.strOpt(json, "nickname") ?? "")
    }
}

/// 好友分组。
public struct ImFriendGroup: Sendable, Equatable, Identifiable {
    public let id: Int
    public let name: String
    public let sort: Int

    public init(id: Int, name: String, sort: Int) {
        self.id = id
        self.name = name
        self.sort = sort
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImFriendGroup {
        ImFriendGroup(id: try J.int(json, "id"), name: try J.str(json, "name"), sort: try J.intOpt(json, "sort") ?? 0)
    }
}

// MARK: - 事件载荷

/// 上传进度（`sendProgressStream`）。
public struct ImSendProgress: Sendable, Equatable {
    /// 哪条消息，对应 `ImMessage.clientMsgId`。
    public let clientMsgId: String
    /// 已交给系统发送的字节数。等于 `total` 只表示发完了，服务端可能还在存，结果以消息状态为准。
    public let sent: Int
    public let total: Int

    public init(clientMsgId: String, sent: Int, total: Int) {
        self.clientMsgId = clientMsgId
        self.sent = sent
        self.total = total
    }
}

/// 「正在输入」的变化（`typingStream`）。
public struct ImTyping: Sendable, Equatable {
    public let conversationId: Int
    /// 正在输入的人；客服会话里是客服号（`@cs` 或 `@cs:<主体标识>`）。
    public let from: String
    /// true 显示「正在输入」，false 收起（过期，或收到了他的消息）。
    public let active: Bool

    public init(conversationId: Int, from: String, active: Bool) {
        self.conversationId = conversationId
        self.from = from
        self.active = active
    }
}

/// 黑名单的一项。只有 user_id，昵称头像请用 App 自家资料展示。
public struct ImBlockItem: Sendable, Equatable, Identifiable {
    public let userId: String
    /// 拉黑时间（UTC）。
    public let createdAt: Date
    /// 被拉黑方的 IM 昵称、头像；对方没导入过 IM 或服务端早于 v1.30.0 时为空串。
    public let nickname: String
    public let avatarUrl: String

    public var id: String { userId }

    public init(userId: String, createdAt: Date, nickname: String = "", avatarUrl: String = "") {
        self.userId = userId
        self.createdAt = createdAt
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImBlockItem {
        ImBlockItem(
            userId: try J.str(json, "user_id"), createdAt: try J.cst(json, "created_at"),
            nickname: try J.strOpt(json, "nickname") ?? "", avatarUrl: try J.strOpt(json, "avatar_url") ?? ""
        )
    }
}

/// `searchUser` 搜到的人（服务端 ≥ v1.30.0）。
public struct ImUserSearchResult: Sendable, Equatable {
    public let userId: String
    public let nickname: String
    public let avatarUrl: String
    /// 按哪个字段命中：`user_id` 或 `search_key`。服务端不返回搜索号本身，界面显示用户输入的那串即可。
    public let matchedBy: String
    /// 他是否已在我的好友列表里。
    public let isFriend: Bool
    /// 搜到的是不是我自己。
    public let isSelf: Bool

    public init(userId: String, nickname: String, avatarUrl: String, matchedBy: String, isFriend: Bool, isSelf: Bool) {
        self.userId = userId
        self.nickname = nickname
        self.avatarUrl = avatarUrl
        self.matchedBy = matchedBy
        self.isFriend = isFriend
        self.isSelf = isSelf
    }

    public static func fromServer(_ json: [String: Any]) throws -> ImUserSearchResult {
        ImUserSearchResult(
            userId: try J.str(json, "user_id"),
            nickname: try J.strOpt(json, "nickname") ?? "",
            avatarUrl: try J.strOpt(json, "avatar_url") ?? "",
            matchedBy: try J.strOpt(json, "matched_by") == "search_key" ? "search_key" : "user_id",
            isFriend: try J.boolOpt(json, "is_friend") ?? false,
            isSelf: try J.boolOpt(json, "is_self") ?? false
        )
    }
}

/// 举报原因编码（接入文档 §5.16）：色情低俗、诈骗、骚扰辱骂、广告营销、违法违规、其他。
public let reportReasons = ["porn", "fraud", "harass", "ad", "illegal", "other"]

// MARK: - 客服

/// 客服接待状态（接入文档 §10.4）。
public enum ImCsStatus: String, Sendable, Equatable, CaseIterable {
    /// 当前没有进行中的咨询。
    case none
    /// 机器人接待中，可以放「转人工」按钮（见 `GuokitIM.handoffCs`）。
    case bot
    /// 排队中。
    case queued
    /// 坐席接待中。
    case active
}

/// `GET /api/imcs/v1/state` 的结果，用于客服会话页顶部的状态条。服务端不推送，按需刷新。
public struct ImCsState: Sendable, Equatable {
    public let status: ImCsStatus
    /// 当前这次接待的 id；`.none` 时为 0。
    public let sessionId: Int
    /// 排队名次（含自己，排第一为 1）；非 `.queued` 时为 0。
    public let queuePosition: Int
    /// 是否有坐席在（在线或忙碌）；坐席都满额时仍为 true。v1.13.0 之前的服务端不给，按 true。
    public let agentsOnline: Bool
    /// 站点是否开启了留言。v1.13.0 之前的服务端不给，按 false。
    public let leaveEnabled: Bool

    public init(status: ImCsStatus, sessionId: Int, queuePosition: Int, agentsOnline: Bool = true, leaveEnabled: Bool = false) {
        self.status = status
        self.sessionId = sessionId
        self.queuePosition = queuePosition
        self.agentsOnline = agentsOnline
        self.leaveEnabled = leaveEnabled
    }

    /// 不认识的 status 按 `.none` 处理，服务端将来加状态时不至于解析失败。
    public static func fromServer(_ json: [String: Any]) throws -> ImCsState {
        ImCsState(
            status: (json["status"] as? String).flatMap(ImCsStatus.init(rawValue:)) ?? .none,
            sessionId: try J.int(json, "session_id"),
            queuePosition: try J.int(json, "queue_position"),
            agentsOnline: try J.boolOpt(json, "agents_online") ?? true,
            leaveEnabled: try J.boolOpt(json, "leave_enabled") ?? false)
    }

    /// 现在可以给用户「留联系方式」的表单（见 `GuokitIM.leaveCs`）：排队中、没有坐席在、站点开了留言。
    public var canLeave: Bool { status == .queued && !agentsOnline && leaveEnabled }
}
