// 对应 Dart：flutter/lib/src/sender.dart
// 发送（spec §3.5）：文本、图片、语音、文件与视频（路径 / 字节）、位置、自定义、重发，以及上传的附件链接重拉。
//
// 由门面在登录时构造，一次登录一个实例。所有 `send*` / `resend` 都在终态（sent / failed / rejected）
// 完成，**发送失败不抛错误**，看返回消息的 `status` 与 `errorCode`。只有参数用错才抛（`ImArgumentError`）。
//
// 除服务端错误码外，SDK 自己会写的 `errorCode`：
// - `NETWORK`：超时、断网（可重发）；`BAD_RESPONSE`：响应不是合法响应包；
// - `IMAGE_DECODE`：图片解不出宽高；`FILE_READ`：按路径读文件失败；`IMAGE_MISSING` / `VOICE_MISSING` / `FILE_MISSING` / `VIDEO_MISSING`：重发时内容的字节已不在；
// - `KICKED_OUT`：换令牌时接入方 `tokenProvider` 抛了 `ImKickedOutError`（同时已走 `onKickedOut`）；
// - `UNKNOWN`：其他意外错误（`errorMessage` 为错误文本）。
//
// 与 Dart 的不可直译处：
// - Dart 的普通类改成 actor（内存里的字节表跨任务读写）；Dart 单线程事件循环的交错点在 Swift 里就是 actor 的 await 点，行为一致。
// - Dart 依赖 `ImSync` 只为调一次 `sync.ingest(convId, items, notify: false)`；这里改成注入闭包 `ingest`，
//   门面传 `{ try await sync.ingest($0, $1, notify: false) }`，免得发送层与同步层（片 6）互相绑定签名。
// - 回调：`onUpdated` / `onSnapshot` / `onKickedOut` 改成 `async`（门面是 actor，要 await 才能进它的隔离域；
//   发送器逐个 await，事件顺序与 Dart 一致）。`onProgress` 保持同步，因为它在上传任务里被调（对应 Dart 的同步回调）。
// - Dart 的 `ArgumentError` 用 `ImArgumentError`；Dart 在 Web 上抛的 `UnsupportedError` 在 iOS 上不会发生（恒能按路径读文件），不翻。
// - 时长参数 Dart 是 `Duration`，这里是 `TimeInterval`（秒，与 `ImMessage.voiceDuration` 一致）；取整口径照 Dart（先截到毫秒再四舍五入到秒）。
// - 默认取图片宽高：Dart 用 `dart:ui` 解第一帧，这里用 ImageIO 读第一帧的像素宽高，EXIF 方向为 5–8（旋转 90°）时宽高互换，
//   与 Flutter 解码后应用方向的结果一致。
// - `client_msg_id`：Dart 用 `uuid` 包的 v4（小写），这里用 `UUID()`（也是 v4）转小写。
// - `content` 取字符串（`as String?`）：Dart 类型不对会抛 TypeError，这里按 nil 处理。
import Foundation
import ImageIO

/// 取图片宽高。
typealias ImImageSizeReader = @Sendable (Data) async throws -> (width: Int, height: Int)

/// 图片解不出宽高（默认取宽高实现抛）。
struct ImImageDecodeError: Error, CustomStringConvertible {
    let description: String
}

/// 默认用 ImageIO 读第一帧取宽高。
func decodeImageSize(_ data: Data) async throws -> (width: Int, height: Int) {
    guard let src = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(src) > 0,
          let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
          let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
          let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
    else {
        throw ImImageDecodeError(description: "不是可识别的图片格式")
    }
    let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
    return (5...8).contains(orientation) ? (h, w) : (w, h)
}

/// 本地失败（不经服务端）。
private struct SenderLocalFailure: Error {
    let code: String
    let message: String
    init(_ code: String, _ message: String) {
        self.code = code
        self.message = message
    }
}

/// 上传进度回调里跨任务读写的开关（对应 Dart `_upload` 里的局部变量 `active`）。
private final class SenderFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var v: Bool
    init(_ v: Bool) { self.v = v }
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
}

actor ImSender {
    init(
        api: ImApi,
        store: any ImStore,
        ingest: @escaping @Sendable (_ conversationId: Int, _ raw: [ImRawMap]) async throws -> Void,
        me: String,
        onUpdated: @escaping @Sendable (ImMessage) async -> Void,
        onSnapshot: @escaping @Sendable () async -> Void,
        onKickedOut: @escaping @Sendable () async -> Void,
        onProgress: @escaping @Sendable (ImSendProgress) -> Void,
        imageSize: @escaping ImImageSizeReader = { try await decodeImageSize($0) }
    ) {
        self.api = api
        self.store = store
        self.ingest = ingest
        self.me = me
        self.onUpdated = onUpdated
        self.onSnapshot = onSnapshot
        self.onKickedOut = onKickedOut
        self.onProgress = onProgress
        self.imageSize = imageSize
    }

    let api: ImApi
    let store: any ImStore

    /// 把服务端消息写进本地（对应 Dart `sync.ingest(convId, items, notify: false)`）。
    let ingest: @Sendable (Int, [ImRawMap]) async throws -> Void
    let me: String

    /// 发 `messageUpdatedStream`。
    let onUpdated: @Sendable (ImMessage) async -> Void

    /// 推会话快照与总未读。
    let onSnapshot: @Sendable () async -> Void

    /// 走踢下线流程（发 `kickedOutStream`、停止重连）。
    let onKickedOut: @Sendable () async -> Void

    /// 发 `sendProgressStream`。
    let onProgress: @Sendable (ImSendProgress) -> Void

    let imageSize: ImImageSizeReader

    /// 上传的附件链接超过这么久就重拉（服务端约 24 小时过期）。
    static let urlMaxAge: TimeInterval = 20 * 3600

    /// bytes 版附件的原始字节，按 clientMsgId 保留到 sent / rejected（failed 时留着给重发）。
    private var bytes: [String: Data] = [:]
    private var filenames: [String: String] = [:]

    /// 视频封面的字节，按 clientMsgId 保留到传上去为止；只在内存，进程重启后没有，重发就不带封面。
    private var covers: [String: Data] = [:]

    private static func uuid() -> String { UUID().uuidString.lowercased() }

    /// `at` 只在群里有效：被 @ 的 user_id，`@all` 为 @所有人（群主、管理员才能用）。
    func sendText(_ to: String, _ text: String, groupId: String? = nil, at: [String]? = nil) async throws -> ImMessage {
        if let at, !at.isEmpty, groupId == nil {
            throw ImArgumentError("at 只能用在群消息里")
        }
        var content: [String: JSONValue] = ["text": .string(text)]
        if let at, !at.isEmpty { content["at"] = .array(at.map { .string($0) }) }
        return try await sendNew(to, "text", content, groupId: groupId)
    }

    func sendLocation(
        _ to: String, _ lat: Double, _ lng: Double, name: String? = nil, address: String? = nil, groupId: String? = nil
    ) async throws -> ImMessage {
        var content: [String: JSONValue] = ["lat": .number(lat), "lng": .number(lng)]
        if let name { content["name"] = .string(name) }
        if let address { content["address"] = .string(address) }
        return try await sendNew(to, "location", content, groupId: groupId)
    }

    /// 个人名片：只发 `user_id`，昵称头像由服务端补快照（确认后的消息才有）。
    func sendUserCard(_ to: String, _ userId: String, groupId: String? = nil) async throws -> ImMessage {
        try await sendNew(to, "user_card", ["user_id": .string(userId)], groupId: groupId)
    }

    /// `data` 必须是 JSON 对象（服务端要求），`desc` 用于会话预览与离线推送文字。
    func sendCustom(_ to: String, _ data: [String: JSONValue], _ desc: String, groupId: String? = nil) async throws
        -> ImMessage
    {
        try await sendNew(to, "custom", ["data": .object(data), "desc": .string(desc)], groupId: groupId)
    }

    /// 按路径发图。重发时按 `localPath` 重读。
    func sendImage(_ to: String, _ filePath: String, groupId: String? = nil) async throws -> ImMessage {
        try await sendNew(to, "image", [:], localPath: filePath, groupId: groupId)
    }

    /// 按字节发图。字节在内存里保留到终态，失败后可重发。
    func sendImageBytes(_ to: String, _ data: Data, filename: String = "image.jpg", groupId: String? = nil)
        async throws -> ImMessage
    {
        let cid = Self.uuid()
        bytes[cid] = data
        filenames[cid] = filename
        return try await sendNew(to, "image", [:], clientMsgId: cid, groupId: groupId)
    }

    /// 按路径发语音。`duration` 为录音时长（秒），四舍五入到秒。重发时按 `localPath` 重读。
    func sendVoice(_ to: String, _ filePath: String, _ duration: TimeInterval, groupId: String? = nil) async throws
        -> ImMessage
    {
        try await sendNew(
            to, "voice", ["duration": .number(Double(try Self.seconds(duration, 60, "语音")))],
            localPath: filePath, groupId: groupId)
    }

    /// 按字节发语音。字节在内存里保留到终态，失败后可重发。
    func sendVoiceBytes(
        _ to: String, _ data: Data, _ duration: TimeInterval, filename: String = "voice.m4a", groupId: String? = nil
    ) async throws -> ImMessage {
        let seconds = try Self.seconds(duration, 60, "语音")
        let cid = Self.uuid()
        bytes[cid] = data
        filenames[cid] = filename
        return try await sendNew(
            to, "voice", ["duration": .number(Double(seconds))], clientMsgId: cid, groupId: groupId)
    }

    /// 按路径发文件，边读边传。`name` 缺省取路径里的文件名，扩展名要和内容对得上。重发时按 `localPath` 重读。
    func sendFile(_ to: String, _ filePath: String, name: String? = nil, groupId: String? = nil) async throws
        -> ImMessage
    {
        try await sendNew(
            to, "file", ["name": .string(name ?? Self.basename(filePath))], localPath: filePath, groupId: groupId)
    }

    /// 按字节发文件。字节在内存里保留到终态，失败后可重发。
    func sendFileBytes(_ to: String, _ data: Data, name: String, groupId: String? = nil) async throws -> ImMessage {
        let cid = Self.uuid()
        bytes[cid] = data
        return try await sendNew(to, "file", ["name": .string(name)], clientMsgId: cid, groupId: groupId)
    }

    /// 按路径发视频，边读边传。`duration` 四舍五入到秒；`coverData` 是封面图片。重发时按 `localPath` 重读。
    func sendVideo(
        _ to: String, _ filePath: String, duration: TimeInterval, width: Int, height: Int,
        coverData: Data? = nil, groupId: String? = nil
    ) async throws -> ImMessage {
        let content = try Self.videoContent(duration, width, height)
        let cid = Self.uuid()
        if let coverData { covers[cid] = coverData }
        return try await sendNew(to, "video", content, clientMsgId: cid, localPath: filePath, groupId: groupId)
    }

    /// 按字节发视频。字节在内存里保留到终态，失败后可重发。
    func sendVideoBytes(
        _ to: String, _ data: Data, duration: TimeInterval, width: Int, height: Int,
        coverData: Data? = nil, filename: String = "video.mp4", groupId: String? = nil
    ) async throws -> ImMessage {
        let content = try Self.videoContent(duration, width, height)
        let cid = Self.uuid()
        bytes[cid] = data
        filenames[cid] = filename
        if let coverData { covers[cid] = coverData }
        return try await sendNew(to, "video", content, clientMsgId: cid, groupId: groupId)
    }

    private static func videoContent(_ d: TimeInterval, _ w: Int, _ h: Int) throws -> [String: JSONValue] {
        if w < 1 || w > 20000 || h < 1 || h > 20000 {
            throw ImArgumentError("视频宽高须为 1–20000（当前 \(w)×\(h)）")
        }
        return [
            "duration": .number(Double(try seconds(d, 3600, "视频"))),
            "width": .number(Double(w)),
            "height": .number(Double(h)),
        ]
    }

    /// 时长取整秒；不足 1 秒算 1 秒，超过 `max` 秒抛 `ImArgumentError`。
    private static func seconds(_ d: TimeInterval, _ max: Int, _ what: String) throws -> Int {
        // 对应 Dart `(d.inMilliseconds / 1000).round()`：先截到毫秒，再四舍五入（.5 远离零）
        let ms = d.isFinite ? (d * 1000).rounded(.towardZero) : d
        let s = ms.isFinite ? Int((ms / 1000).rounded()) : Int.max
        if !(d > 0) || s > max {
            throw ImArgumentError("\(what)时长须在 \(max) 秒以内")
        }
        return s < 1 ? 1 : s
    }

    /// 重发一条 failed 消息，沿用原 clientMsgId（服务端幂等）。rejected 不允许重发。
    func resend(_ failed: ImMessage) async throws -> ImMessage {
        // isSelf 是这条消息所属账号的，换号后还要核是不是当前账号的
        if failed.status != .failed || failed.from != me {
            throw ImArgumentError("只能重发本人的 failed 消息（当前 \(failed.status.rawValue)）")
        }
        let current = try await store.getMessageByClientMsgId(me, clientMsgId: failed.clientMsgId) ?? failed
        if current.status == .sent { return current }
        let local = current.copyWith(status: .sending, errorCode: .some(nil), errorMessage: .some(nil))
        _ = try await store.upsertMessage(local)
        await onUpdated(local)
        return await deliver(local)
    }

    /// 图片可用地址：非图片 nil；外链图原样返回；上传图链接为空或取得超过 `urlMaxAge` 时重拉这条消息，
    /// 更新本地并发 `onUpdated` 后返回新地址。重拉失败返回旧地址，不抛。
    /// 未确认（发送中 / 失败）的上传图没有会话可重拉，返回上传时拿到的临时链接（约 24 小时有效）；
    /// 按路径发的图在本机优先用 `localPath` 显示。
    func imageUrl(_ message: ImMessage) async throws -> String? {
        message.type == "image" ? try await mediaUrl(message, "url") : nil
    }

    /// 语音可用地址，规则同 `imageUrl`；非语音 nil。
    func voiceUrl(_ message: ImMessage) async throws -> String? {
        message.type == "voice" ? try await mediaUrl(message, "url") : nil
    }

    /// 文件下载地址（下载下来是原文件名），规则同 `imageUrl`；非文件 nil。
    func fileUrl(_ message: ImMessage) async throws -> String? {
        message.type == "file" ? try await mediaUrl(message, "url") : nil
    }

    /// 视频可用地址，规则同 `imageUrl`；非视频 nil。
    func videoUrl(_ message: ImMessage) async throws -> String? {
        message.type == "video" ? try await mediaUrl(message, "url") : nil
    }

    /// 视频封面可用地址，规则同 `imageUrl`；非视频、没有封面 nil。
    func videoCoverUrl(_ message: ImMessage) async throws -> String? {
        // 没有封面时服务端给的 cover_attachment_id 是 0、cover_url 是空串，不能当成链接过期去重拉。
        let cover = message.type == "video" ? message.content["cover_attachment_id"] : nil
        guard let c = cover, !c.isNull, c != .number(0) else { return nil }
        return try await mediaUrl(message, "cover_url")
    }

    private func mediaUrl(_ message: ImMessage, _ key: String) async throws -> String? {
        let m = try await (message.id == nil ? nil : store.getMessageById(message.id!)) ?? message
        let url = m.content[key]?.stringValue
        if !m.content.keys.contains("attachment_id") { return url }
        guard let convId = m.conversationId, let seq = m.seq else { return url }
        if let url, !url.isEmpty, let fetched = m.urlFetchedAt, Date().timeIntervalSince(fetched) < Self.urlMaxAge {
            return url
        }
        do {
            let r = try await api.messages(convId, afterSeq: seq - 1, limit: 1)
            try await ingest(convId, r.items)
            let latest = m.id == nil
                ? try await store.getMessageByClientMsgId(m.from, clientMsgId: m.clientMsgId)
                : try await store.getMessageById(m.id!)
            if let latest {
                await onUpdated(latest)
                return latest.content[key]?.stringValue
            }
        } catch is ImKickedOutError {
            await onKickedOut()
        } catch {
            // 重拉失败：返回旧地址。
        }
        return url
    }

    // MARK: - 内部

    private func sendNew(
        _ to: String, _ type: String, _ content: [String: JSONValue],
        clientMsgId: String? = nil, localPath: String? = nil, groupId: String? = nil
    ) async throws -> ImMessage {
        // 群消息 to 恒为空串；单聊 to 必填
        if groupId.map({ $0.isEmpty }) ?? to.isEmpty {
            throw ImArgumentError("to 与 groupId 必须且只能给一个（发群消息时 to 传空串）")
        }
        let conversationId: Int?
        if let groupId {
            conversationId = try await store.conversationByGroup(groupId)?.id
        } else {
            conversationId = try await store.conversationByPeer(to)?.id
        }
        let local = ImMessage(
            clientMsgId: clientMsgId ?? Self.uuid(),
            conversationId: conversationId,
            from: me,
            to: groupId != nil ? "" : to,
            isSelf: true,
            type: type,
            content: content,
            status: .sending,
            createdAt: Date(),
            localPath: localPath,
            groupId: groupId
        )
        _ = try await store.upsertMessage(local)
        await onUpdated(local)
        return await deliver(local)
    }

    /// 从 sending 走到终态。任何错误都转成 failed / rejected，不往外抛。
    private func deliver(_ local: ImMessage) async -> ImMessage {
        do {
            return try await deliverInner(local)
        } catch {
            // 兜底（如登出后存储已关闭）：不落库，直接返回失败版本。
            return local.copyWith(status: .failed, errorCode: .some("UNKNOWN"), errorMessage: .some("\(error)"))
        }
    }

    /// 群里被禁言、不在群、群已解散、@all 无权限：重发也不会成功
    private static let rejectedCodes: Set<String> = [
        "IM_BLOCKED",
        "IM_MESSAGE_REJECTED",
        "IM_NOT_FRIEND",
        "IM_GROUP_MUTED",
        "IM_NOT_GROUP_MEMBER",
        "IM_GROUP_NOT_FOUND",
        "IM_GROUP_PERMISSION_DENIED",
    ]

    private func deliverInner(_ local: ImMessage) async throws -> ImMessage {
        var msg = local
        do {
            if Self.media[msg.type] != nil && !msg.content.keys.contains("attachment_id") {
                msg = try await uploadCover(msg) // 分两步各自落库：正文失败时，传好的封面不丢
                msg = try await upload(msg)
            }
            let content: [String: JSONValue]
            if let keys = Self.media[msg.type] {
                var c: [String: JSONValue] = [:]
                for k in keys {
                    if let v = msg.content[k], !v.isNull { c[k] = v }
                }
                content = c
            } else {
                content = msg.content
            }
            let resp = try await api.sendMessage(
                to: msg.to, type: msg.type, content: content, clientMsgId: msg.clientMsgId, groupId: msg.groupId)
            let r = try await store.upsertMessage(
                ImMessage.fromServer(JSONValue.anyObject(resp), me: me, peerId: msg.to))
            forget(msg.clientMsgId)
            await onUpdated(r.message)
            await onSnapshot()
            return r.message
        } catch let e as ImKickedOutError {
            await onKickedOut()
            return try await finish(msg, .failed, "KICKED_OUT", e.message)
        } catch let e as ImApiError {
            let rejected = Self.rejectedCodes.contains(e.code)
            return try await finish(msg, rejected ? .rejected : .failed, e.code, e.message)
        } catch let e as SenderLocalFailure {
            return try await finish(msg, .failed, e.code, e.message)
        } catch {
            // 其余错误（多为 tokenProvider 自家接口断网）按临时失败处理：落库为 failed 并发事件，可重发。
            return try await finish(msg, .failed, "NETWORK", "\(error)")
        }
    }

    /// 要先上传的类型 → 发送时 content 带哪些键。
    private static let media: [String: [String]] = [
        "image": ["attachment_id", "ticket", "width", "height"],
        "voice": ["attachment_id", "ticket", "duration"],
        "file": ["attachment_id", "ticket", "name"],
        "video": [
            "attachment_id",
            "ticket",
            "duration",
            "width",
            "height",
            "cover_attachment_id",
            "cover_ticket",
        ],
    ]

    /// 内容的字节已不在、又没有本地路径可读时的错误。
    private static let missing: [String: (String, String)] = [
        "image": ("IMAGE_MISSING", "原图已不在内存中，无法重发"),
        "voice": ("VOICE_MISSING", "语音已不在内存中，无法重发"),
        "file": ("FILE_MISSING", "文件已不在内存中，无法重发"),
        "video": ("VIDEO_MISSING", "视频已不在内存中，无法重发"),
    ]

    private static let defaultNames: [String: String] = [
        "image": "image.jpg",
        "voice": "voice.m4a",
        "video": "video.mp4",
    ]

    /// 上传视频封面，成功后写回本地，重发时不再传。没有封面、或已传过的原样返回。
    /// 服务端不收这张封面就不带封面继续发（再试也一样）；网络等其他失败照常上抛，重发时再传。
    private func uploadCover(_ msg: ImMessage) async throws -> ImMessage {
        let cid = msg.clientMsgId
        guard let cover = covers[cid] else { return msg }
        do {
            let up = try await api.upload({ ImUploadBody.bytes(cover) }, filename: "cover.jpg")
            var content = msg.content
            content["cover_attachment_id"] = .number(Double(up.attachmentId))
            content["cover_ticket"] = .string(up.ticket)
            content["cover_url"] = .string(up.url)
            let saved = try await store.upsertMessage(msg.copyWith(content: content)).message
            covers.removeValue(forKey: cid)
            return saved
        } catch let e as ImApiError {
            if e.code != "VALIDATION" { throw e }
            covers.removeValue(forKey: cid)
            return msg
        }
    }

    /// 取内容 →（图片解宽高）→ 上传；成功后把附件 id、凭证等写回本地，重发时不再上传。
    /// 按路径发的文件、视频边读边传，其余整个读进内存。
    private func upload(_ msg: ImMessage) async throws -> ImMessage {
        let cid = msg.clientMsgId
        let type = msg.type
        let path = ImFileReader.canReadFiles ? msg.localPath : nil
        let streamed = type == "file" || type == "video"
        var data = bytes[cid]
        if data == nil {
            guard let path else {
                let (code, message) = Self.missing[type]!
                throw SenderLocalFailure(code, message)
            }
            if !streamed { data = try await Self.read { try await ImFileReader.readFileBytes(path) } }
        }
        var size: (width: Int, height: Int)?
        if type == "image" {
            do {
                size = try await imageSize(data!)
            } catch {
                throw SenderLocalFailure("IMAGE_DECODE", "无法识别图片：\(error)")
            }
        }
        let filename = msg.fileName ?? filenames[cid] ?? (path == nil ? Self.defaultNames[type]! : Self.basename(path!))
        var total = 0
        let active = SenderFlag(true) // 超时后底层请求还在传，不再报它的进度
        defer { active.value = false }
        let report = onProgress
        let body = data
        let up = try await api.upload(
            {
                let b: ImUploadBody
                if let body {
                    b = ImUploadBody.bytes(body)
                } else {
                    let length = try await Self.read { try await ImFileReader.fileLength(path!) }
                    b = ImUploadBody(length: length, stream: ImFileReader.openFile(path!))
                }
                total = b.length
                return b
            },
            filename: filename,
            kind: type,
            onProgress: { sent, total in
                if !active.value { return }
                report(ImSendProgress(clientMsgId: cid, sent: sent, total: total))
            }
        )
        var content = msg.content
        content["attachment_id"] = .number(Double(up.attachmentId))
        content["ticket"] = .string(up.ticket)
        if let size {
            content["width"] = .number(Double(size.width))
            content["height"] = .number(Double(size.height))
        }
        if streamed { content["size"] = .number(Double(total)) }
        content["url"] = .string(up.url)
        return try await store.upsertMessage(msg.copyWith(content: content)).message
    }

    private static func read<T>(_ f: () async throws -> T) async throws -> T {
        do {
            return try await f()
        } catch {
            throw SenderLocalFailure("FILE_READ", "\(error)")
        }
    }

    private static func basename(_ path: String) -> String {
        (path as NSString).lastPathComponent
    }

    private func finish(_ msg: ImMessage, _ status: ImMessageStatus, _ code: String, _ message: String) async throws
        -> ImMessage
    {
        let r = try await store.upsertMessage(
            msg.copyWith(status: status, errorCode: .some(code), errorMessage: .some(message)))
        // 推送可能已先把它合并成 sent，store 不会降级，以落库结果为准。
        if r.message.status != .failed { forget(msg.clientMsgId) }
        await onUpdated(r.message)
        return r.message
    }

    private func forget(_ cid: String) {
        bytes.removeValue(forKey: cid)
        filenames.removeValue(forKey: cid)
        covers.removeValue(forKey: cid)
    }
}
