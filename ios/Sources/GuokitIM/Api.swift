// 对应 Dart：flutter/lib/src/api.dart
// IM 客户端 HTTP 接口（接入文档 §5）。
//
// 只做传输：拼前缀、带令牌、解析响应包、401 换令牌重试一次。
// 返回值约定：
// - 不依赖当前用户就能解析的，直接转模型：`me` → `ImPeer`、`conversations` → `ImConversation`、`blocks` → `ImBlockItem`；
// - 消息相关（`sendMessage`、`messages`）返回服务端原始对象（`[String: JSONValue]`），
//   因为推导 `to` 需要当前用户与会话对方，由上层调 `ImMessage.fromServer(JSONValue.anyObject(m), me:)`。
//
// 与 Dart 的不可直译处：
// - Dart 的 record 返回值改成带标签的元组；原始 Map 改成 `[String: JSONValue]`（可跨 actor 传递）。
// - Dart 的 `http.Client` 注入点改成注入 `URLSession`（测试用 `URLSessionConfiguration.protocolClasses` 拦截）。
// - 超时：Dart 是「不再等、底层请求不中断」；这里超时会取消底层请求。对调用方都是抛 `NETWORK`。
// - 上传：Dart 的 `Stream<List<int>>` 改成 `AsyncThrowingStream<Data, Error>`；multipart 请求体经
//   bound stream 对边读边写给 `URLSession`，进度按「文件字节已交给系统」报（与 Dart 一样只算文件部分，换令牌重发时从头计）。
// - Dart 的 `StateError('已登出')` 改成 `ImStateError.loggedOut`，`ArgumentError` 改成 `ImArgumentError`（都在 Errors.swift）。
import Foundation

/// 服务端原始对象。
typealias ImRawMap = [String: JSONValue]

/// 要上传的内容：字节数与取流的方法。每次尝试（含换令牌重发）都重新取，流只能读一次。
struct ImUploadBody: Sendable {
    let length: Int
    let stream: AsyncThrowingStream<Data, Error>

    init(length: Int, stream: AsyncThrowingStream<Data, Error>) {
        self.length = length
        self.stream = stream
    }

    /// 内存里的字节：按 64KB 分块，只为进度看得出变化（对应 Dart sender 的 `_bytesBody`）。
    static func bytes(_ data: Data) -> ImUploadBody {
        let step = 65536
        let stream = AsyncThrowingStream<Data, Error> { c in
            var i = data.startIndex
            while i < data.endIndex {
                let j = data.index(i, offsetBy: step, limitedBy: data.endIndex) ?? data.endIndex
                c.yield(data[i..<j])
                i = j
            }
            c.finish()
        }
        return ImUploadBody(length: data.count, stream: stream)
    }
}

final class ImApi: @unchecked Sendable {
    /// - Parameters:
    ///   - session: 测试注入点；不传则自建一个，`close()` 时只关自建的。
    init(
        baseURL: URL,
        tokens: TokenManager,
        session: URLSession? = nil,
        timeout: TimeInterval = 15,
        uploadTimeout: TimeInterval = 60,
        mediaUploadTimeout: TimeInterval = 300
    ) {
        var b = baseURL.absoluteString
        if b.hasSuffix("/") { b.removeLast() }
        base = b
        self.tokens = tokens
        if let s = session {
            self.session = s
            ownsSession = false
        } else {
            self.session = URLSession(configuration: .ephemeral)
            ownsSession = true
        }
        self.timeout = timeout
        self.uploadTimeout = uploadTimeout
        self.mediaUploadTimeout = mediaUploadTimeout
    }

    static let prefix = "/api/im/v1"

    /// 客服接口前缀（接入文档 §10.4、§10.5），鉴权与 IM 客户端接口相同。
    static let csPrefix = "/api/imcs/v1"

    private let base: String
    private let tokens: TokenManager
    private let session: URLSession
    private let ownsSession: Bool

    /// 单次请求（发出到读完响应体）的超时，超时抛 `ImApiError("NETWORK", …, 0)`。
    let timeout: TimeInterval

    /// 上传图片、语音的超时：图片最大 8MB，慢网下 15 秒不够。
    let uploadTimeout: TimeInterval

    /// 上传文件、视频的超时。
    let mediaUploadTimeout: TimeInterval

    /// `GET /me`：当前用户，可用作令牌自检。
    func me() async throws -> ImPeer {
        try ImPeer.fromServer(R.anyObject(try await json("GET", "/me")))
    }

    /// `GET /me` 的站点开关。
    func features() async throws -> ImFeatures {
        try ImFeatures.fromServer(R.anyObject(try await json("GET", "/me")))
    }

    /// `POST /messages/{id}/recall`：撤回，返回撤回后的消息对象（原始对象）。
    func recall(_ messageId: Int) async throws -> ImRawMap {
        try R.map(try await json("POST", "/messages/\(messageId)/recall"))
    }

    /// `GET /recalls`：撤回增量一页，`items` 每项含 `conversation_id` / `message_id` / `seq` / `message`。
    func recalls(cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImRawMap], nextCursor: String, hasMore: Bool)
    {
        let d = try R.map(try await json("GET", "/recalls", query: Q.page(cursor, limit)))
        return (try R.maps(d, "items"), try R.str(d, "next_cursor"), try R.bool(d, "has_more"))
    }

    /// `GET /messages/search`：搜消息一页，`items` 每项含 `conversation_id` 与服务端原始 `message`。
    func searchMessages(_ keyword: String, conversationId: Int? = nil, cursor: String? = nil, limit: Int? = nil)
        async throws -> (items: [ImRawMap], nextCursor: String?)
    {
        var q: [(String, String)] = [("keyword", keyword)]
        if let c = conversationId { q.append(("conversation_id", "\(c)")) }
        q += Q.page(cursor, limit)
        let d = try R.map(try await json("GET", "/messages/search", query: q))
        return (try R.maps(d, "items"), try R.cursor(d))
    }

    /// `POST /conversations/{id}/typing`：正在输入。
    func typing(_ conversationId: Int) async throws {
        _ = try await json("POST", "/conversations/\(conversationId)/typing")
    }

    /// `POST /messages`：发消息，返回服务端消息对象（原始对象）。
    ///
    /// 业务失败（`IM_USER_NOT_FOUND` / `IM_BLOCKED` / `IM_RATE_LIMITED` 等）抛 `ImApiError`，
    /// 状态映射交给发送层（spec §3.5）。
    ///
    /// 发群消息时 `to` 传空串、`groupId` 传群号。
    func sendMessage(to: String, type: String, content: [String: JSONValue], clientMsgId: String, groupId: String? = nil)
        async throws -> ImRawMap
    {
        var body: [String: Any] = [
            "type": type,
            "content": JSONValue.anyObject(content),
            "client_msg_id": clientMsgId,
        ]
        if let g = groupId { body["group_id"] = g } else { body["to"] = to }
        return try R.map(try await json("POST", "/messages", body: body))
    }

    /// `POST /upload`：上传图片、语音、文件或视频（multipart 字段 `file`，`kind` 为 `image` / `voice` / `file` / `video`）。
    /// 服务端按内容识别格式，文件另核 `filename` 的扩展名与内容对得上。
    ///
    /// `open` 每次尝试都调一次，抛的错误原样上抛。`onProgress` 报已交给系统的文件字节数与总字节数，换令牌重发时从头计。
    func upload(
        _ open: () async throws -> ImUploadBody,
        filename: String,
        kind: String = "image",
        onProgress: (@Sendable (_ sent: Int, _ total: Int) -> Void)? = nil
    ) async throws -> (attachmentId: Int, url: String, ticket: String) {
        let url = try uri("/upload")
        let raw = try await send({ token in
            let body = try await open()
            let boundary = "guokit-im-boundary-" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
            let fn = Self.headerEscape(filename)
            let head = "--\(boundary)\r\ncontent-disposition: form-data; name=\"kind\"\r\n\r\n\(kind)\r\n"
            let filePart = "--\(boundary)\r\ncontent-type: application/octet-stream\r\n"
            let disp = "content-disposition: form-data; name=\"file\"; filename=\"\(fn)\"\r\n\r\n"
            let pre = Data((head + filePart + disp).utf8)
            let epi = Data("\r\n--\(boundary)--\r\n".utf8)
            var r = self.request("POST", url, token: token)
            r.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            r.setValue("\(pre.count + body.length + epi.count)", forHTTPHeaderField: "Content-Length")
            return ApiRequest(
                urlRequest: r,
                upload: ApiUploadFeed(preamble: pre, body: body, epilogue: epi, onProgress: onProgress))
        }, timeout: kind == "file" || kind == "video" ? mediaUploadTimeout : uploadTimeout)
        let d = try R.map(raw)
        return (try R.int(d, "attachment_id"), try R.str(d, "url"), try R.str(d, "ticket"))
    }

    /// `GET /conversations`：会话列表一页。`nextCursor` 为 nil 表示没有下一页（服务端回的是空串）。
    func conversations(cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImConversation], nextCursor: String?)
    {
        let d = try R.map(try await json("GET", "/conversations", query: Q.page(cursor, limit)))
        return (try R.list(d, "items").map { try ImConversation.fromServer(R.anyObject($0)) }, try R.cursor(d))
    }

    /// `GET /unread`：总未读。
    func unread() async throws -> Int {
        try R.int(try R.map(try await json("GET", "/unread")), "total")
    }

    /// `GET /conversations/{id}/messages`：`afterSeq` 补拉、`beforeSeq` 翻历史、都不传为最新一页，
    /// 只能传一个。`items` 为服务端原始消息对象，按 seq 升序。
    func messages(_ conversationId: Int, afterSeq: Int? = nil, beforeSeq: Int? = nil, limit: Int? = nil)
        async throws -> (items: [ImRawMap], hasMore: Bool)
    {
        if afterSeq != nil && beforeSeq != nil {
            throw ImArgumentError("afterSeq 与 beforeSeq 只能传一个")
        }
        var q: [(String, String)] = []
        if let a = afterSeq { q.append(("after_seq", "\(a)")) }
        if let b = beforeSeq { q.append(("before_seq", "\(b)")) }
        if let l = limit { q.append(("limit", "\(l)")) }
        let d = try R.map(try await json("GET", "/conversations/\(conversationId)/messages", query: q))
        return (try R.maps(d, "items"), try R.bool(d, "has_more"))
    }

    /// `POST /conversations/{id}/read`：标已读到 `seq`（只进不退）。`readCseq` 老服务端为 nil。
    func markRead(_ conversationId: Int, _ seq: Int) async throws -> (readSeq: Int, readCseq: Int?, unread: Int) {
        let d = try R.map(try await json("POST", "/conversations/\(conversationId)/read", body: ["seq": seq]))
        return (try R.int(d, "read_seq"), try R.intOpt(d, "read_cseq"), try R.int(d, "unread"))
    }

    /// `POST /conversations/read-all`：一键清全部未读，返回实际变更的会话数。
    func markAllRead() async throws -> Int {
        try R.int(try R.map(try await json("POST", "/conversations/read-all")), "updated")
    }

    /// `PUT /conversations/{id}/settings`：改置顶 / 免打扰，至少给一个。
    /// 这里与 `clearConversation`、`deleteConversation` 都返回会话设置的原始对象（接入文档 §5.10），由同步层应用。
    func setConversationSettings(_ conversationId: Int, pinned: Bool? = nil, muted: Bool? = nil) async throws -> ImRawMap {
        var body: [String: Any] = [:]
        if let p = pinned { body["pinned"] = p }
        if let m = muted { body["muted"] = m }
        return try R.map(try await json("PUT", "/conversations/\(conversationId)/settings", body: body))
    }

    /// `POST /conversations/{id}/clear`：清空本人这一侧的记录。
    func clearConversation(_ conversationId: Int) async throws -> ImRawMap {
        try R.map(try await json("POST", "/conversations/\(conversationId)/clear"))
    }

    /// `DELETE /conversations/{id}`：删除会话（清空 + 从本人列表隐藏）。
    func deleteConversation(_ conversationId: Int) async throws -> ImRawMap {
        try R.map(try await json("DELETE", "/conversations/\(conversationId)"))
    }

    /// `GET /conversations/changes`：会话设置增量补齐一页，含已删除（`visible: false`）的会话。
    /// 没有新修改时 `nextCursor` 就是传入值；从没改过设置时为空串。
    func conversationChanges(cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImRawMap], nextCursor: String, hasMore: Bool)
    {
        let d = try R.map(try await json("GET", "/conversations/changes", query: Q.page(cursor, limit)))
        return (try R.maps(d, "items"), try R.str(d, "next_cursor"), try R.bool(d, "has_more"))
    }

    /// `PUT /blocks/{target}`：拉黑（幂等）。
    func block(_ target: String) async throws {
        _ = try await json("PUT", "/blocks/\(Self.enc(target))")
    }

    /// `DELETE /blocks/{target}`：解除拉黑（幂等）。
    func unblock(_ target: String) async throws {
        _ = try await json("DELETE", "/blocks/\(Self.enc(target))")
    }

    /// `GET /friends`：好友一页，按 user_id 升序；nextCursor 为 nil 即没有下一页。
    func friends(cursor: String? = nil, limit: Int? = nil) async throws -> (items: [ImFriend], nextCursor: String?) {
        let d = try R.map(try await json("GET", "/friends", query: Q.page(cursor, limit)))
        return (try R.list(d, "items").map { try ImFriend.fromServer(R.anyObject($0)) }, try R.cursor(d))
    }

    /// `POST /friends`：加好友。status 为 friend 或 pending。带 `cardMessageId` 时发 `source: card` 与 `card_message_id`。
    func addFriend(_ target: String, message: String? = nil, cardMessageId: Int? = nil) async throws
        -> (status: String, requestId: Int?)
    {
        var body: [String: Any] = ["target": target]
        if let m = message, !m.isEmpty { body["message"] = m }
        if let c = cardMessageId {
            body["source"] = "card"
            body["card_message_id"] = c
        }
        let d = try R.map(try await json("POST", "/friends", body: body))
        return (try R.str(d, "status"), try R.intOpt(d, "request_id"))
    }

    func deleteFriend(_ target: String) async throws {
        _ = try await json("DELETE", "/friends/\(Self.enc(target))")
    }

    func setFriend(_ target: String, remark: String? = nil, groupIds: [Int]? = nil) async throws -> ImFriend {
        var body: [String: Any] = [:]
        if let r = remark { body["remark"] = r }
        if let g = groupIds { body["group_ids"] = g }
        let d = try R.map(try await json("PUT", "/friends/\(Self.enc(target))", body: body))
        return try ImFriend.fromServer(JSONValue.anyObject(d))
    }

    func friendRequests(_ box: String, cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImFriendRequest], nextCursor: String?)
    {
        let d = try R.map(try await json("GET", "/friend-requests", query: [("box", box)] + Q.page(cursor, limit)))
        return (try R.list(d, "items").map { try ImFriendRequest.fromServer(R.anyObject($0)) }, try R.cursor(d))
    }

    func acceptFriend(_ requestId: Int) async throws -> ImFriend {
        let d = try R.map(try await json("POST", "/friend-requests/\(requestId)/accept"))
        return try ImFriend.fromServer(JSONValue.anyObject(d))
    }

    func rejectFriend(_ requestId: Int) async throws {
        _ = try await json("POST", "/friend-requests/\(requestId)/reject")
    }

    func friendGroups() async throws -> [ImFriendGroup] {
        let d = try R.map(try await json("GET", "/friend-groups"))
        return try R.list(d, "items").map { try ImFriendGroup.fromServer(R.anyObject($0)) }
    }

    func createFriendGroup(_ name: String) async throws -> ImFriendGroup {
        let d = try R.map(try await json("POST", "/friend-groups", body: ["name": name]))
        return try ImFriendGroup.fromServer(JSONValue.anyObject(d))
    }

    func updateFriendGroup(_ id: Int, name: String? = nil, sort: Int? = nil) async throws -> ImFriendGroup {
        var body: [String: Any] = [:]
        if let n = name { body["name"] = n }
        if let s = sort { body["sort"] = s }
        let d = try R.map(try await json("PUT", "/friend-groups/\(id)", body: body))
        return try ImFriendGroup.fromServer(JSONValue.anyObject(d))
    }

    func deleteFriendGroup(_ id: Int) async throws {
        _ = try await json("DELETE", "/friend-groups/\(id)")
    }

    func setFriendAddPolicy(_ policy: Int) async throws {
        _ = try await json("PUT", "/me/friend-settings", body: ["add_policy": policy])
    }

    func setFriendAddByCard(_ allow: Bool) async throws {
        _ = try await json("PUT", "/me/friend-settings", body: ["add_by_card": allow])
    }

    /// `POST /reports`：举报用户。不传的可选项不发。
    func report(_ target: String, _ reason: String, detail: String? = nil, messageIds: [Int]? = nil, block: Bool = false)
        async throws -> (reportId: Int, duplicated: Bool)
    {
        var body: [String: Any] = ["target": target, "reason": reason]
        if let d = detail, !d.isEmpty { body["detail"] = d }
        if let m = messageIds, !m.isEmpty { body["message_ids"] = m }
        if block { body["block"] = true }
        let d = try R.map(try await json("POST", "/reports", body: body))
        return (try R.int(d, "report_id"), try R.bool(d, "duplicated"))
    }

    /// `GET /blocks`：我的黑名单一页，按拉黑时间倒序。
    func blocks(offset: Int? = nil, limit: Int? = nil) async throws -> (items: [ImBlockItem], hasMore: Bool) {
        var q: [(String, String)] = []
        if let o = offset { q.append(("offset", "\(o)")) }
        if let l = limit { q.append(("limit", "\(l)")) }
        let d = try R.map(try await json("GET", "/blocks", query: q))
        return (try R.list(d, "items").map { try ImBlockItem.fromServer(R.anyObject($0)) }, try R.bool(d, "has_more"))
    }

    /// `GET /users/search`：按完整账号或搜索号精确查人，没找到返回 nil（服务端 ≥ v1.30.0）。
    func searchUser(_ q: String) async throws -> ImUserSearchResult? {
        let d = try R.map(try await json("GET", "/users/search", query: [("q", q)]))
        guard case .object(let u)? = d["user"] else { return nil }
        return try ImUserSearchResult.fromServer(JSONValue.anyObject(u))
    }

    // MARK: - 群（服务端 ≥ v1.25.0）

    private func groupPath(_ groupId: String) -> String { "/groups/\(Self.enc(groupId))" }

    private static func skipped(_ v: JSONValue?) throws -> [ImGroupSkipped] {
        guard case .array(let a)? = v else { return [] }
        return try a.map { try ImGroupSkipped.fromServer(R.anyObject($0)) }
    }

    /// `POST /groups`：建群，`members` 不含自己。
    func createGroup(name: String? = nil, avatarUrl: String? = nil, members: [String]) async throws
        -> (group: ImGroup, skipped: [ImGroupSkipped])
    {
        var body: [String: Any] = ["members": members]
        if let n = name { body["name"] = n }
        if let a = avatarUrl { body["avatar_url"] = a }
        let d = try R.map(try await json("POST", "/groups", body: body))
        return (try ImGroup.fromServer(R.anyObject(d["group"] ?? .null)), try Self.skipped(d["skipped"]))
    }

    func group(_ groupId: String) async throws -> ImGroup {
        try ImGroup.fromServer(JSONValue.anyObject(try R.map(try await json("GET", groupPath(groupId)))))
    }

    func updateGroup(_ groupId: String, _ body: [String: JSONValue]) async throws -> ImGroup {
        let d = try R.map(try await json("PUT", groupPath(groupId), body: JSONValue.anyObject(body)))
        return try ImGroup.fromServer(JSONValue.anyObject(d))
    }

    func dismissGroup(_ groupId: String) async throws {
        _ = try await json("DELETE", groupPath(groupId))
    }

    func groupMembers(_ groupId: String, cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImGroupMember], nextCursor: String?)
    {
        let d = try R.map(try await json("GET", "\(groupPath(groupId))/members", query: Q.page(cursor, limit)))
        return (try R.list(d, "items").map { try ImGroupMember.fromServer(R.anyObject($0)) }, try R.cursor(d))
    }

    func addGroupMembers(_ groupId: String, _ userIds: [String]) async throws
        -> (added: [String], skipped: [ImGroupSkipped])
    {
        let d = try R.map(try await json("POST", "\(groupPath(groupId))/members", body: ["user_ids": userIds]))
        let added = try R.listOpt(d, "added").map { v -> String in
            guard case .string(let s) = v else { throw ImParseError("字段 added 应为 string 数组") }
            return s
        }
        return (added, try Self.skipped(d["skipped"]))
    }

    func removeGroupMember(_ groupId: String, _ userId: String) async throws {
        _ = try await json("DELETE", "\(groupPath(groupId))/members/\(Self.enc(userId))")
    }

    func setGroupMember(_ groupId: String, _ userId: String, role: Int? = nil, muteMinutes: Int? = nil) async throws {
        var body: [String: Any] = [:]
        if let r = role { body["role"] = r }
        if let m = muteMinutes { body["mute_minutes"] = m }
        _ = try await json("PUT", "\(groupPath(groupId))/members/\(Self.enc(userId))", body: body)
    }

    func quitGroup(_ groupId: String) async throws {
        _ = try await json("POST", "\(groupPath(groupId))/quit")
    }

    func transferGroup(_ groupId: String, _ userId: String) async throws {
        _ = try await json("POST", "\(groupPath(groupId))/transfer", body: ["user_id": userId])
    }

    // MARK: - 客服

    /// `GET /api/imcs/v1/state`：当前客服接待状态，`serviceId` 不传是平台客服。
    func csState(serviceId: String? = nil) async throws -> ImCsState {
        var q: [(String, String)] = []
        if let s = serviceId, !s.isEmpty { q.append(("service_id", s)) }
        let d = try R.map(try await json("GET", "/state", query: q, prefix: Self.csPrefix))
        return try ImCsState.fromServer(JSONValue.anyObject(d))
    }

    /// `POST /api/imcs/v1/handoff`：转人工，返回转完的接待状态；没有机器人接待时返回当前状态。
    func csHandoff() async throws -> ImCsState {
        let d = try R.map(try await json("POST", "/handoff", prefix: Self.csPrefix))
        return try ImCsState.fromServer(JSONValue.anyObject(d))
    }

    /// `POST /api/imcs/v1/sessions/{id}/rating`：评价一次已结束的接待，`sessionId` 取评价邀请消息的
    /// `content.data.session_id`。重复评价、评别人的或未结束的回 400 `VALIDATION`（「无法评价」）。
    func csRate(_ sessionId: Int, _ rating: Int, comment: String? = nil) async throws {
        var body: [String: Any] = ["rating": rating]
        if let c = comment, !c.isEmpty { body["comment"] = c }
        _ = try await json("POST", "/sessions/\(sessionId)/rating", body: body, prefix: Self.csPrefix)
    }

    /// `POST /api/imcs/v1/leave`：留联系方式，把这次排队转成留言，返回单号。空的项不带。
    func csLeave(name: String? = nil, phone: String? = nil, email: String? = nil) async throws -> String {
        var body: [String: Any] = [:]
        if let n = name, !n.isEmpty { body["contact_name"] = n }
        if let p = phone, !p.isEmpty { body["contact_phone"] = p }
        if let e = email, !e.isEmpty { body["contact_email"] = e }
        let d = try R.map(try await json("POST", "/leave", body: body, prefix: Self.csPrefix))
        return try R.str(d, "ticket_no")
    }

    // MARK: - 推送设备

    /// `POST /devices`：登记离线推送设备（接入文档 §5.20）。
    func registerDevice(platform: String, deviceId: String, appVersion: String? = nil) async throws {
        var body: [String: Any] = ["platform": platform, "device_id": deviceId]
        if let v = appVersion, !v.isEmpty { body["app_version"] = v }
        _ = try await json("POST", "/devices", body: body)
    }

    /// `DELETE /devices/{device_id}`：解绑本人名下的设备。
    func unregisterDevice(_ deviceId: String) async throws {
        _ = try await json("DELETE", "/devices/\(Self.enc(deviceId))")
    }

    /// 用给定令牌解绑，**不换令牌重试**：登出与补发用，这时接入方后端多半已作废登录态，
    /// 再调 provider 会误判成被踢。
    func unregisterDeviceWith(_ token: String, _ deviceId: String, timeout: TimeInterval = 6) async throws {
        let r = request("DELETE", try uri("/devices/\(Self.enc(deviceId))"), token: token)
        _ = try await once(ApiRequest(urlRequest: r, upload: nil), timeout)
    }

    // MARK: - 登出作废

    private let lock = NSLock()
    private var invalid = false

    /// 登出时调：在途请求的结果作废，不再换令牌重试——否则会拿新账号的令牌重发旧账号的请求。
    /// 之后这个实例上的调用都抛 `ImStateError`。
    func invalidate() {
        lock.lock()
        invalid = true
        lock.unlock()
    }

    private func check() throws {
        lock.lock()
        let v = invalid
        lock.unlock()
        if v { throw ImStateError.loggedOut }
    }

    /// 取令牌或等响应，期间登出了的（不论成败）统一抛 `ImStateError`。
    private func alive<T>(_ f: () async throws -> T) async throws -> T {
        try check()
        let r: Result<T, Error>
        do { r = .success(try await f()) } catch { r = .failure(error) }
        try check()
        return try r.get()
    }

    /// 关闭底层会话（只关自己创建的，外部传入的由调用方管理）。
    func close() {
        if ownsSession { session.finishTasksAndInvalidate() }
    }

    // MARK: - 内部

    private func uri(_ path: String, _ query: [(String, String)] = [], prefix: String = ImApi.prefix) throws -> URL {
        var s = base + prefix + path
        if !query.isEmpty {
            s += "?" + query.map { Self.encQuery($0.0) + "=" + Self.encQuery($0.1) }.joined(separator: "&")
        }
        guard let u = URL(string: s) else { throw ImArgumentError("非法地址：\(s)") }
        return u
    }

    private func request(_ method: String, _ url: URL, token: String) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return r
    }

    /// JSON 请求。`body` 为 nil 时不带请求体。
    private func json(
        _ method: String,
        _ path: String,
        query: [(String, String)] = [],
        body: [String: Any]? = nil,
        prefix: String = ImApi.prefix
    ) async throws -> JSONValue {
        let url = try uri(path, query, prefix: prefix)
        let encoded = try body.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await send({ token in
            var r = self.request(method, url, token: token)
            if let e = encoded {
                r.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
                r.httpBody = e
            }
            return ApiRequest(urlRequest: r, upload: nil)
        })
    }

    /// 发请求并返回响应包的 `data`。`build` 每次尝试都重新构造请求（上传流只能读一次）。
    ///
    /// HTTP 401 + `IM_TOKEN_INVALID` 时换令牌后重试一次；再失败照常抛。
    /// 换令牌时 `tokenProvider` 抛的错误（含 `ImKickedOutError`）原样上抛。
    private func send(_ build: (String) async throws -> ApiRequest, timeout: TimeInterval? = nil) async throws -> JSONValue {
        let t = timeout ?? self.timeout
        let tokens = self.tokens
        let token = try await alive { try await tokens.current() }
        do {
            return try await once(try await build(token), t)
        } catch let e as ImApiError where e.httpStatus == 401 && e.isTokenInvalid {
            // 落到下面换令牌重试
        }
        let fresh = try await alive { try await tokens.refresh(stale: token) }
        return try await once(try await build(fresh), t)
    }

    private func once(_ req: ApiRequest, _ timeout: TimeInterval) async throws -> JSONValue {
        try await alive { try await perform(req, timeout) }
    }

    private func perform(_ req: ApiRequest, _ timeout: TimeInterval) async throws -> JSONValue {
        var urlRequest = req.urlRequest
        // 系统的空闲超时放宽一点，让下面的总超时先到，错误信息一致。
        urlRequest.timeoutInterval = timeout + 5
        let session = self.session
        let res: ApiResponse
        do {
            res = try await withThrowingTaskGroup(of: ApiResponse?.self) { g in
                g.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw ApiTimeout()
                }
                if let feed = req.upload {
                    var input: InputStream?
                    var output: OutputStream?
                    Stream.getBoundStreams(withBufferSize: 65536, inputStream: &input, outputStream: &output)
                    urlRequest.httpBodyStream = input
                    let out = ApiStreamBox(output!)
                    g.addTask {
                        try await ApiBodyWriter.pump(out, feed)
                        return nil
                    }
                }
                let finalRequest = urlRequest
                g.addTask {
                    let (data, response) = try await session.data(for: finalRequest)
                    return ApiResponse(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
                }
                defer { g.cancelAll() }
                while let r = try await g.next() {
                    if let r = r { return r }
                }
                throw ApiTimeout() // 走不到：发请求的子任务总会返回或抛错
            }
        } catch is ApiTimeout {
            throw ImApiError("NETWORK", "请求超时（\(Int(timeout)) 秒）", 0)
        } catch let e as ImApiError {
            throw e
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if let u = error as? URLError {
                throw ImApiError("NETWORK", u.localizedDescription, 0)
            }
            // 读上传文件失败等其他传输层错误。
            throw ImApiError("NETWORK", "\(error)", 0)
        }
        return try Self.parse(res)
    }

    private static func parse(_ res: ApiResponse) throws -> JSONValue {
        let decoded = (try? JSONSerialization.jsonObject(with: res.data, options: [.fragmentsAllowed]))
            .map { JSONValue(any: $0) }
        guard case .object(let m)? = decoded, let code = m["code"] else {
            throw ImApiError("BAD_RESPONSE", "响应不是合法的响应包（HTTP \(res.status)）", res.status)
        }
        // 成功时 code 是数字 0；失败时是字符串错误码。不能用 "0" 判断。
        if case .number(let n) = code, n == 0 { return m["data"] ?? .null }
        throw ImApiError(Self.codeString(code), m["message"]?.stringValue ?? "", res.status)
    }

    /// 对应 Dart 的 `code.toString()`。
    private static func codeString(_ v: JSONValue) -> String {
        switch v {
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .number(let d): return d == d.rounded() && abs(d) < 9.0e15 ? "\(Int(d))" : "\(d)"
        default:
            let any = v.toAny()
            if let data = try? JSONSerialization.data(withJSONObject: any), let s = String(data: data, encoding: .utf8) {
                return s
            }
            return "\(any)"
        }
    }

    /// multipart 头里的文件名：与 Dart http 包一致，只转义换行与双引号，其余 UTF-8 原样。
    private static func headerEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "%0D%0A")
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
            .replacingOccurrences(of: "\"", with: "%22")
    }

    /// 对应 Dart `Uri.encodeComponent`：保留 `A-Za-z0-9-_.!~*'()`。
    static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: componentAllowed) ?? s
    }

    /// 对应 Dart `Uri.encodeQueryComponent`：保留 `A-Za-z0-9-._~*`，空格编成 `+`。
    static func encQuery(_ s: String) -> String {
        (s.addingPercentEncoding(withAllowedCharacters: queryAllowed) ?? s).replacingOccurrences(of: "%20", with: "+")
    }

    private static let componentAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
    private static let queryAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~*")
}

// MARK: - 请求与上传的内部类型

/// 一次尝试要发的请求。上传请求另带要边读边写的请求体。
struct ApiRequest: Sendable {
    var urlRequest: URLRequest
    var upload: ApiUploadFeed?
}

struct ApiUploadFeed: Sendable {
    let preamble: Data
    let body: ImUploadBody
    let epilogue: Data
    let onProgress: (@Sendable (Int, Int) -> Void)?
}

private struct ApiResponse: Sendable {
    let data: Data
    let status: Int
}

private struct ApiTimeout: Error {}

private struct ApiUploadError: Error, CustomStringConvertible {
    let description: String
}

/// `OutputStream` 不是 Sendable；只在写请求体的那一个子任务里用。
private final class ApiStreamBox: @unchecked Sendable {
    let stream: OutputStream
    init(_ stream: OutputStream) { self.stream = stream }
}

/// 把 multipart 请求体写进 bound stream 的输出端，`URLSession` 从输入端读。
/// 输出端不挂 run loop，没空间时短暂让出再试，不阻塞协作线程池。
private enum ApiBodyWriter {
    static func pump(_ box: ApiStreamBox, _ feed: ApiUploadFeed) async throws {
        let out = box.stream
        out.open()
        defer { out.close() }
        try await write(out, feed.preamble)
        var sent = 0
        for try await chunk in feed.body.stream {
            try await write(out, chunk)
            sent += chunk.count
            feed.onProgress?(sent, feed.body.length)
        }
        try await write(out, feed.epilogue)
    }

    private static func write(_ out: OutputStream, _ data: Data) async throws {
        var off = 0
        let total = data.count
        while off < total {
            try Task.checkCancellation()
            if out.streamStatus == .error || out.streamStatus == .closed {
                throw out.streamError ?? ApiUploadError(description: "上传流已关闭")
            }
            if !out.hasSpaceAvailable {
                try await Task.sleep(nanoseconds: 1_000_000)
                continue
            }
            let n = data.withUnsafeBytes { raw -> Int in
                guard let p = raw.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return out.write(p.advanced(by: off), maxLength: total - off)
            }
            if n < 0 { throw out.streamError ?? ApiUploadError(description: "写上传流失败") }
            if n == 0 {
                try await Task.sleep(nanoseconds: 1_000_000)
                continue
            }
            off += n
        }
    }
}

// MARK: - 查询参数与响应字段

private enum Q {
    static func page(_ cursor: String?, _ limit: Int?) -> [(String, String)] {
        var q: [(String, String)] = []
        if let c = cursor, !c.isEmpty { q.append(("cursor", c)) }
        if let l = limit { q.append(("limit", "\(l)")) }
        return q
    }
}

/// 读响应 `data` 的字段，对应 Dart 的 `as` 强转：类型不对就抛 `ImParseError`。
private enum R {
    static func fail(_ key: String, _ want: String) -> ImParseError { ImParseError("字段 \(key) 应为 \(want)") }

    /// 对应 Dart `_asMap`：null 给空对象，非对象抛。
    static func map(_ v: JSONValue?) throws -> ImRawMap {
        switch v {
        case nil, .null?: return [:]
        case .object(let o)?: return o
        default: throw ImParseError("响应 data 应为 object")
        }
    }

    /// 对应 Dart `e as Map`：必须是对象，转成模型 `fromServer` 要的 `[String: Any]`。
    static func anyObject(_ v: JSONValue) throws -> [String: Any] {
        guard case .object(let o) = v else { throw ImParseError("列表项应为 object") }
        return JSONValue.anyObject(o)
    }

    static func str(_ d: ImRawMap, _ k: String) throws -> String {
        guard case .string(let s)? = d[k] else { throw fail(k, "string") }
        return s
    }

    static func int(_ d: ImRawMap, _ k: String) throws -> Int {
        guard case .number(let n)? = d[k], n.isFinite else { throw fail(k, "number") }
        return Int(n)
    }

    static func intOpt(_ d: ImRawMap, _ k: String) throws -> Int? {
        switch d[k] {
        case nil, .null?: return nil
        case .number(let n)? where n.isFinite: return Int(n)
        default: throw fail(k, "number")
        }
    }

    static func bool(_ d: ImRawMap, _ k: String) throws -> Bool {
        guard case .bool(let b)? = d[k] else { throw fail(k, "bool") }
        return b
    }

    static func list(_ d: ImRawMap, _ k: String) throws -> [JSONValue] {
        guard case .array(let a)? = d[k] else { throw fail(k, "array") }
        return a
    }

    /// 可缺省的数组：null 给空数组。
    static func listOpt(_ d: ImRawMap, _ k: String) throws -> [JSONValue] {
        switch d[k] {
        case nil, .null?: return []
        case .array(let a)?: return a
        default: throw fail(k, "array")
        }
    }

    /// 每项都是对象的数组（null 项给空对象，对应 Dart `_asMap(e)`）。
    static func maps(_ d: ImRawMap, _ k: String) throws -> [ImRawMap] {
        try list(d, k).map { try map($0) }
    }

    /// `next_cursor`：null 或空串都当没有下一页。
    static func cursor(_ d: ImRawMap) throws -> String? {
        switch d["next_cursor"] {
        case nil, .null?: return nil
        case .string(let s)?: return s.isEmpty ? nil : s
        default: throw fail("next_cursor", "string")
        }
    }
}
