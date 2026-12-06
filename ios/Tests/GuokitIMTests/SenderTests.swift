// 对应 Dart：flutter/test/sender_test.dart
//
// 与 Dart 的不可直译处：
// - Dart 经门面 `GuokitIm` 调发送；门面是片 8，现在还没有，这里直接测 `ImSender`，门面的几处读法换成等价的存储调用：
//   `pendingToGroup` / `pendingTo` → `unconfirmedGroupMessages` / `unconfirmedMessages`，`conversationWith` → `conversationByPeer`，
//   `onSendProgress` → 注入的 `onProgress`。
// - 「同条推送再到」Dart 经假长连接发推送、走同步层入库；同步层是片 6，这里用 `senderIngest`（照 `sync.ingest` 的入库与
//   「新消息」判定）直接喂同一条服务端消息。附件链接重拉注入的也是它。
// - 「杀进程再进来」Dart 是 logout + login；这里关库再开库（遗留 sending 改 failed 的逻辑在存储层）并新建一个 `ImSender`（内存字节丢失）。
// - Dart 用 MockClient 拦 HTTP，这里用 `SenderTestURLProtocol`；断网用抛 `URLError`。
// - Dart 断言「没有封面」时 content 的键顺序；Swift 字典无序，改成比较键集合。
import XCTest
@testable import GuokitIM

// MARK: - 替身

/// 拦截请求：处理函数拿到请求与请求体，返回状态码与响应体。
final class SenderTestURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Data) throws -> (Int, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: Handler?

    static var handler: Handler? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(request)
        guard let h = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, data) = try h(request, body)
            let resp = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json; charset=utf-8"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    private static func readBody(_ r: URLRequest) -> Data {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return Data() }
        if s.streamStatus == .notOpen { s.open() }
        defer { s.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }
}

/// 测试里跨任务改的状态。
final class SenderTestBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

private struct SenderUpload: Equatable {
    let kind: String
    let name: String
    let size: Int
}

private let senderPng = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==")!

private func senderRes(_ body: [String: Any], _ status: Int = 200) -> (Int, Data) {
    (status, try! JSONSerialization.data(withJSONObject: body))
}

private func senderOk(_ data: Any) -> (Int, Data) {
    senderRes(["code": 0, "message": "ok", "data": data])
}

private func senderError(_ code: String, _ status: Int) -> (Int, Data) {
    senderRes(["code": code, "message": "不行", "data": [String: Any]()], status)
}

private func senderNetworkDown() -> URLError { URLError(.notConnectedToInternet) }

/// 解析 multipart 上传：类型、文件名、请求体里的文件字节数。
private func senderParseUpload(_ req: URLRequest, _ body: Data) -> SenderUpload {
    let ct = req.value(forHTTPHeaderField: "Content-Type") ?? ""
    let boundary = String(ct.split(separator: "=", maxSplits: 1).last ?? "")
    let s = String(decoding: body, as: UTF8.self)
    let kind = s.components(separatedBy: "name=\"kind\"\r\n\r\n")[1].components(separatedBy: "\r\n")[0]
    let name = s.components(separatedBy: "filename=\"")[1].components(separatedBy: "\"")[0]
    let head = Data("\"\r\n\r\n".utf8)
    let tail = Data("\r\n--\(boundary)--\r\n".utf8)
    let fileHeader = body.range(of: Data("filename=".utf8))!
    let start = body.range(of: head, in: fileHeader.upperBound..<body.endIndex)!.upperBound
    return SenderUpload(kind: kind, name: name, size: body.count - tail.count - start)
}

/// 照 Dart `ImSync.ingest` 的入库与「新消息」判定（不含撤回与群变动的分支，发送测试用不到）。
private func senderIngest(
    _ store: any ImStore, _ conversationId: Int, _ raw: [ImRawMap], notify: Bool, _ news: SenderTestBox<[ImMessage]>
) async throws {
    let conv = try await store.getConversation(conversationId)
    let msgs = try raw.map { try ImMessage.fromServer(JSONValue.anyObject($0), me: "u1", peerId: conv?.peer.userId) }
    let results = try await store.upsertMessages(msgs)
    for r in results where r.inserted && notify {
        news.update { $0.append(r.message) }
    }
}

// XCTAssert 的自动闭包不能 await，包一层。
private func senderThrowsArgument<T>(
    _ f: () async throws -> T, file: StaticString = #filePath, line: UInt = #line
) async {
    do {
        _ = try await f()
        XCTFail("应抛 ImArgumentError", file: file, line: line)
    } catch {
        XCTAssertTrue(error is ImArgumentError, "实际 \(error)", file: file, line: line)
    }
}

private let senderWeek = Date().addingTimeInterval(7 * 86400)

final class SenderTests: XCTestCase {
    private var session: URLSession!
    private var store: MemoryImStore!
    private var api: ImApi!
    private var sender: ImSender!

    /// POST /messages 的请求体。
    private let sent = SenderTestBox<[[String: JSONValue]]>([])
    private let lastServerMsg = SenderTestBox<[String: Any]>([:])
    /// POST /upload 的请求。
    private let uploads = SenderTestBox<[SenderUpload]>([])
    /// 返回非 nil 即以它作上传响应；抛错即断网。
    private let onUpload = SenderTestBox<(@Sendable (String) throws -> (Int, Data)?)?>(nil)
    private let mode = SenderTestBox("ok")
    private let seq = SenderTestBox(0)
    private let progress = SenderTestBox<[ImSendProgress]>([])
    private let news = SenderTestBox<[ImMessage]>([])

    override func setUp() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SenderTestURLProtocol.self]
        session = URLSession(configuration: cfg)
        SenderTestURLProtocol.handler = { [sent = sent, lastServerMsg = lastServerMsg, uploads = uploads, onUpload = onUpload, mode = mode, seq = seq] req, body in
            let path = req.url!.path
            if path.hasSuffix("/upload") {
                let up = senderParseUpload(req, body)
                uploads.update { $0.append(up) }
                if let early = try onUpload.value?(up.kind) { return early }
                return senderOk([
                    "attachment_id": up.name == "cover.jpg" ? 66 : 55,
                    "url": "https://im/preview",
                    "ticket": "tk",
                ])
            }
            if path.hasSuffix("/messages") && req.httpMethod == "POST" {
                let raw = try JSONSerialization.jsonObject(with: body) as! [String: Any]
                sent.update { $0.append(JSONValue.object(from: raw)) }
                switch mode.value {
                case "network": throw senderNetworkDown()
                case "muted": return senderError("IM_GROUP_MUTED", 200)
                case "blocked":
                    return senderRes(["code": "IM_BLOCKED", "message": "对方已将你拉黑", "data": [String: Any]()])
                default: break
                }
                var content = raw["content"] as! [String: Any]
                if content.removeValue(forKey: "ticket") != nil { content["url"] = "https://im/old" }
                let type = raw["type"] as! String
                if type == "file" || type == "video" { content["size"] = 2048 }
                if type == "video" {
                    content["cover_url"] = content.removeValue(forKey: "cover_ticket") == nil ? "" : "https://im/cover-old"
                    if content["cover_attachment_id"] == nil { content["cover_attachment_id"] = 0 }
                }
                seq.update { $0 += 1 }
                let n = seq.value
                var m: [String: Any] = [
                    "id": 1000 + n,
                    "conversation_id": 1,
                    "seq": n,
                    "from": "u1",
                    "type": type,
                    "content": content,
                    "client_msg_id": raw["client_msg_id"]!,
                    "created_at": "2026-11-20 10:00:00",
                ]
                if let g = raw["group_id"] { m["group_id"] = g }
                lastServerMsg.value = m
                return senderOk(m)
            }
            if path.hasSuffix("/conversations/1/messages") {
                var m = lastServerMsg.value
                var c = m["content"] as! [String: Any]
                c["url"] = "https://im/new"
                m["content"] = c
                return senderOk(["items": [m], "has_more": false])
            }
            return senderOk(["items": [Any](), "next_cursor": ""])
        }
        api = ImApi(
            baseURL: URL(string: "https://im.example.com")!,
            tokens: TokenManager({ ImToken(token: "t", expiresAt: senderWeek) }),
            session: session)
        store = MemoryImStore()
        await store.open("u1")
        sender = makeSender()
    }

    override func tearDown() {
        SenderTestURLProtocol.handler = nil
        session.invalidateAndCancel()
    }

    private func makeSender() -> ImSender {
        let store = self.store!
        let news = self.news
        let progress = self.progress
        return ImSender(
            api: api,
            store: store,
            ingest: { try await senderIngest(store, $0, $1, notify: false, news) },
            me: "u1",
            onUpdated: { _ in },
            onSnapshot: {},
            onKickedOut: {},
            onProgress: { p in progress.update { $0.append(p) } }
        )
    }

    /// 杀掉进程再进来：本地库还在，内存里的字节没了。
    private func relogin() async {
        await store.close()
        await store.open("u1")
        sender = makeSender()
    }

    private var sentContent: [String: JSONValue]? { sent.value.last?["content"]?.objectValue }

    func testGroupMessageAtMutedAndC2cAtThrows() async throws {
        let m = try await sender.sendText("", "@u2 看下", groupId: "G1", at: ["u2"])
        XCTAssertEqual(sent.value.count, 1)
        XCTAssertEqual(sent.value.first?["group_id"], "G1")
        XCTAssertNil(sent.value.first?["to"])
        XCTAssertEqual(sent.value.first?["content"], ["text": "@u2 看下", "at": ["u2"]])
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(m.to, "")
        XCTAssertEqual(m.groupId, "G1")
        mode.value = "muted"
        let r = try await sender.sendText("", "x", groupId: "G1")
        XCTAssertEqual(r.status, .rejected)
        XCTAssertEqual(r.errorCode, "IM_GROUP_MUTED")
        let pendingGroup = try await store.unconfirmedGroupMessages("g1")
        XCTAssertEqual(pendingGroup.map(\.clientMsgId), [r.clientMsgId])
        let pending = try await store.unconfirmedMessages("")
        XCTAssertTrue(pending.isEmpty)
        await senderThrowsArgument { try await self.sender.sendText("u2", "x", at: ["u3"]) }
    }

    func testSendUserCardSendsOnlyUserId() async throws {
        let m = try await sender.sendUserCard("u2", "u3")
        XCTAssertEqual(sent.value.last?["type"], "user_card")
        XCTAssertEqual(sentContent, ["user_id": "u3"])
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(m.userCard, ImUserCard(userId: "u3"))
    }

    func testSendTextStoresOnceEvenWhenPushArrivesAgain() async throws {
        let m = try await sender.sendText("u2", "hi")
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(m.seq, 1)
        XCTAssertEqual(m.to, "u2")
        // 同一条以推送再到
        let pushed = JSONValue.object(from: lastServerMsg.value)
        try await senderIngest(store, 1, [pushed], notify: true, news)
        let list = try await store.messages(1)
        XCTAssertEqual(list.count, 1)
        let unconfirmed = try await store.unconfirmedMessages("u2")
        XCTAssertTrue(unconfirmed.isEmpty)
        XCTAssertTrue(news.value.isEmpty)
        let conv = try await store.conversationByPeer("u2")
        XCTAssertEqual(conv?.lastMessage?.preview, "hi")
    }

    func testNetworkFailedResendKeepsClientMsgIdAndBlockedIsRejected() async throws {
        mode.value = "network"
        let failed = try await sender.sendText("u2", "hi")
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.errorCode, "NETWORK")
        mode.value = "ok"
        let ok = try await sender.resend(failed)
        XCTAssertEqual(ok.status, .sent)
        XCTAssertEqual(ok.clientMsgId, failed.clientMsgId)
        XCTAssertEqual(Set(sent.value.compactMap { $0["client_msg_id"]?.stringValue }).count, 1)

        mode.value = "blocked"
        let r = try await sender.sendText("u2", "again")
        XCTAssertEqual(r.status, .rejected)
        XCTAssertEqual(r.errorCode, "IM_BLOCKED")
        await senderThrowsArgument { try await self.sender.resend(r) }
    }

    func testSendImageBytesUploadsThenSendsAndRefetchesUrlAfter20Hours() async throws {
        let m = try await sender.sendImageBytes("u2", senderPng, filename: "a.png")
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(sentContent, ["attachment_id": 55, "ticket": "tk", "width": 1, "height": 1])
        let url1 = try await sender.imageUrl(m)
        XCTAssertEqual(url1, "https://im/old")

        _ = try await store.upsertMessage(m.copyWith(urlFetchedAt: Date().addingTimeInterval(-21 * 3600)))
        let url2 = try await sender.imageUrl(m)
        XCTAssertEqual(url2, "https://im/new")
    }

    func testSendVoiceBytesWithDurationAndOutOfRangeThrows() async throws {
        let m = try await sender.sendVoiceBytes("u2", senderPng, 2.6)
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(sentContent, ["attachment_id": 55, "ticket": "tk", "duration": 3])
        XCTAssertEqual(m.voiceDuration, 3)
        let voice = try await sender.voiceUrl(m)
        XCTAssertEqual(voice, "https://im/old")
        let image = try await sender.imageUrl(m)
        XCTAssertNil(image)
        let conv = try await store.conversationByPeer("u2")
        XCTAssertEqual(conv?.lastMessage?.preview, "[语音]")
        await senderThrowsArgument { try await self.sender.sendVoiceBytes("u2", senderPng, 61) }
    }

    func testVoiceResendAfterNetworkFailureKeepsDuration() async throws {
        mode.value = "network"
        let f = try await sender.sendVoiceBytes("u2", senderPng, 5)
        XCTAssertEqual(f.status, .failed)
        mode.value = "ok"
        let ok = try await sender.resend(f)
        XCTAssertEqual(ok.status, .sent)
        XCTAssertEqual(sentContent?["duration"], 5)
    }

    // MARK: - 文件与视频

    private var dir: URL!

    private func makeDir() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("guokit_im-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { [dir] in try? FileManager.default.removeItem(at: dir!) }
    }

    private func file(_ name: String, _ size: Int = 200_000) throws -> String {
        let url = dir.appendingPathComponent(name)
        try Data(count: size).write(to: url)
        return url.path
    }

    private func video(cover: Data? = nil) async throws -> ImMessage {
        try await sender.sendVideo("u2", try file("a.mov"), duration: 12.6, width: 1080, height: 1920, coverData: cover)
    }

    func testSendFileStreamsWithProgressAndSendsThreeKeys() async throws {
        try makeDir()
        let m = try await sender.sendFile("u2", try file("合同.pdf"))
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(m.fileName, "合同.pdf")
        XCTAssertEqual(m.fileSize, 2048)
        XCTAssertEqual(uploads.value, [SenderUpload(kind: "file", name: "合同.pdf", size: 200_000)])
        XCTAssertEqual(sentContent, ["attachment_id": 55, "ticket": "tk", "name": "合同.pdf"])
        let p = progress.value
        XCTAssertGreaterThan(p.count, 1)
        XCTAssertLessThan(p.first!.sent, 200_000)
        XCTAssertEqual(p.last, ImSendProgress(clientMsgId: m.clientMsgId, sent: 200_000, total: 200_000))
        let fileUrl = try await sender.fileUrl(m)
        XCTAssertEqual(fileUrl, "https://im/old")
        let videoUrl = try await sender.videoUrl(m)
        XCTAssertNil(videoUrl)
        let conv = try await store.conversationByPeer("u2")
        XCTAssertEqual(conv?.lastMessage?.preview, "[文件] 合同.pdf")
    }

    func testTokenRefreshReuploadReopensStream() async throws {
        try makeDir()
        let n = SenderTestBox(0)
        onUpload.value = { _ in
            n.update { $0 += 1 }
            return n.value == 1 ? senderError("IM_TOKEN_INVALID", 401) : nil
        }
        let m = try await sender.sendFile("u2", try file("a.zip"), name: "资料.zip")
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(uploads.value.map(\.size), [200_000, 200_000])
        XCTAssertEqual(uploads.value.last?.name, "资料.zip")
    }

    func testSendFailsAfterUploadResendDoesNotReupload() async throws {
        try makeDir()
        mode.value = "network"
        let f = try await sender.sendFileBytes("u2", Data(count: 10), name: "a.txt")
        XCTAssertEqual(f.status, .failed)
        XCTAssertEqual(f.fileSize, 10)
        mode.value = "ok"
        let ok = try await sender.resend(f)
        XCTAssertEqual(ok.status, .sent)
        XCTAssertEqual(uploads.value.count, 1)
    }

    func testContentGoneFileMissingVideoMissingFileRead() async throws {
        try makeDir()
        onUpload.value = { _ in throw senderNetworkDown() }
        let f = try await sender.sendFileBytes("u2", Data(count: 10), name: "a.txt")
        let v = try await sender.sendVideoBytes("u2", Data(count: 10), duration: 1, width: 1, height: 1)
        await relogin()
        let rf = try await sender.resend(f)
        XCTAssertEqual(rf.errorCode, "FILE_MISSING")
        let rv = try await sender.resend(v)
        XCTAssertEqual(rv.errorCode, "VIDEO_MISSING")
        let gone = try await sender.sendFile("u2", dir.appendingPathComponent("没有.pdf").path)
        XCTAssertEqual(gone.errorCode, "FILE_READ")
    }

    func testVideoWithCoverUploadsCoverFirstAndRefetchesExpiredUrl() async throws {
        try makeDir()
        let m = try await video(cover: senderPng)
        XCTAssertEqual(m.status, .sent)
        XCTAssertEqual(uploads.value.map(\.kind), ["image", "video"])
        XCTAssertEqual(sentContent, [
            "attachment_id": 55,
            "ticket": "tk",
            "duration": 13,
            "width": 1080,
            "height": 1920,
            "cover_attachment_id": 66,
            "cover_ticket": "tk",
        ])
        XCTAssertEqual(m.videoDuration, 13)
        let videoUrl = try await sender.videoUrl(m)
        XCTAssertEqual(videoUrl, "https://im/old")
        let coverUrl = try await sender.videoCoverUrl(m)
        XCTAssertEqual(coverUrl, "https://im/cover-old")
        _ = try await store.upsertMessage(m.copyWith(urlFetchedAt: Date().addingTimeInterval(-21 * 3600)))
        let refreshed = try await sender.videoUrl(m)
        XCTAssertEqual(refreshed, "https://im/new")
        let conv = try await store.conversationByPeer("u2")
        XCTAssertEqual(conv?.lastMessage?.preview, "[视频]")
    }

    func testVideoWithoutCoverSendsNoCoverKeysAndDoesNotRefetch() async throws {
        try makeDir()
        let m = try await video()
        XCTAssertEqual(sentContent.map { Set($0.keys) }, ["attachment_id", "ticket", "duration", "width", "height"])
        let coverUrl = try await sender.videoCoverUrl(m)
        XCTAssertNil(coverUrl)
    }

    func testCoverUploadedVideoFailedResendOnlyUploadsVideoEvenAfterRestart() async throws {
        try makeDir()
        onUpload.value = { kind in
            if kind == "video" { throw senderNetworkDown() }
            return nil
        }
        let f = try await video(cover: senderPng)
        XCTAssertEqual(f.status, .failed)
        XCTAssertEqual(f.errorCode, "NETWORK")
        await relogin()
        onUpload.value = nil
        let ok = try await sender.resend(f)
        XCTAssertEqual(ok.status, .sent)
        XCTAssertEqual(uploads.value.map(\.kind), ["image", "video", "video"])
        XCTAssertEqual(sent.value.count, 1)
        XCTAssertEqual(sentContent?["cover_attachment_id"], 66)
    }

    func testCoverNetworkFailureResendReuploadsCoverButNotAfterRestart() async throws {
        try makeDir()
        onUpload.value = { _ in throw senderNetworkDown() }
        let a = try await video(cover: senderPng)
        let b = try await video(cover: senderPng)
        XCTAssertEqual(a.status, .failed)
        XCTAssertEqual(a.errorCode, "NETWORK")
        onUpload.value = nil
        let ra = try await sender.resend(a)
        XCTAssertEqual(ra.status, .sent)
        XCTAssertEqual(sentContent?["cover_attachment_id"], 66)
        await relogin()
        let rb = try await sender.resend(b)
        XCTAssertEqual(rb.status, .sent)
        XCTAssertNil(sentContent?["cover_attachment_id"])
    }

    func testServerRejectsCoverSendsWithoutCover() async throws {
        try makeDir()
        onUpload.value = { kind in kind == "image" ? senderError("VALIDATION", 400) : nil }
        let m = try await video(cover: senderPng)
        XCTAssertEqual(m.status, .sent)
        XCTAssertNil(sentContent?["cover_attachment_id"])
    }

    func testVideoDurationAndSizeOutOfRangeThrows() async {
        func send(_ d: TimeInterval, _ w: Int) async throws -> ImMessage {
            try await sender.sendVideoBytes("u2", Data(count: 1), duration: d, width: w, height: 10)
        }
        await senderThrowsArgument { try await send(0, 10) }
        await senderThrowsArgument { try await send(3601, 10) }
        await senderThrowsArgument { try await send(1, 0) }
    }
}
