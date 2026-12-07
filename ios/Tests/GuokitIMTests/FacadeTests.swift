// 对应 Dart：flutter/test/facade_test.dart
//
// 门面 GuokitIM：MemoryImStore + FakeRealtime + URLProtocol 拦 HTTP。替身与辅助都带 Facade / facade 前缀。
//
// 与 Dart 的不可直译处：
// - 客服（rateCs / leaveCs）、举报（report）、好友这四条用例片 9 补上：登录后先 settle 再记请求数——Dart 在断言之间没有 await，
//   这里有，登录触发的对账请求可能正好落在中间。
// - Dart 的 `settle()`（pumpEventQueue ×3 + idle）改成「睡 20ms + 等门面内部任务与同步队列排空」×3：
//   URLProtocol 与事件流投递都是真并发，没有可泵的事件队列。
// - Dart 的 `listen` 改成订阅 `xxxStream` 的收集任务（`facadeCollect`）；断言前都先 settle，收集任务追上。
// - Dart 的 `gate` Completer 改成 `FacadeGate`；拦截器的处理函数是 async，等闸门时不占 URL 加载线程。
// - Dart 的 `expect(() => ..., throwsArgumentError)` 改成断言抛 `ImArgumentError`。
// - 另加一条（片 7 留下的建议）：同一条消息发送成功后推送再到，本地只存一条，走真 ImSync。
import XCTest
@testable import GuokitIM

// MARK: - 替身

/// 拦截请求：async 处理函数拿到请求与请求体，返回状态码与响应体；抛错 = 没拿到响应（断网）。
final class FacadeURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Data) async throws -> (Int, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: Handler?
    static var handler: Handler? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let me = UncheckedBox(self)
        let req = request
        let body = Self.readBody(req)
        let h = Self.handler
        Task {
            let p = me.value
            guard let h else {
                p.client?.urlProtocol(p, didFailWithError: URLError(.badServerResponse))
                return
            }
            do {
                let (status, data) = try await h(req, body)
                let resp = HTTPURLResponse(
                    url: req.url!, statusCode: status, httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json; charset=utf-8"])!
                p.client?.urlProtocol(p, didReceive: resp, cacheStoragePolicy: .notAllowed)
                p.client?.urlProtocol(p, didLoad: data)
                p.client?.urlProtocolDidFinishLoading(p)
            } catch {
                p.client?.urlProtocol(p, didFailWithError: error)
            }
        }
    }

    static func readBody(_ r: URLRequest) -> Data {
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

/// 跨任务读写的值。
final class FacadeBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

/// 对应 Dart 的 `Completer`：`value()` 等到 `resolve` / `reject`。
final class FacadeGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<T, Error>?
    private var waiters: [CheckedContinuation<T, Error>] = []

    func value() async throws -> T {
        try await withCheckedThrowingContinuation { k in
            lock.lock()
            if let r = result {
                lock.unlock()
                k.resume(with: r)
                return
            }
            waiters.append(k)
            lock.unlock()
        }
    }

    func resolve(_ v: T) { finish(.success(v)) }
    func reject(_ e: Error) { finish(.failure(e)) }

    private func finish(_ r: Result<T, Error>) {
        lock.lock()
        if result != nil { lock.unlock(); return }
        result = r
        let ws = waiters
        waiters = []
        lock.unlock()
        for w in ws { w.resume(with: r) }
    }
}

extension FacadeGate where T == Void {
    func wait() async { _ = try? await value() }
    func open() { resolve(()) }
}

/// 订阅一个事件流，收到的都记下来。
func facadeCollect<T: Sendable>(_ stream: AsyncStream<T>) -> FacadeBox<[T]> {
    let box = FacadeBox<[T]>([])
    Task { for await e in stream { box.update { $0.append(e) } } }
    return box
}

/// 等条件成立（最多 2 秒）。
func facadeWaitUntil(_ cond: @Sendable () async -> Bool) async {
    for _ in 0..<200 {
        if await cond() { return }
        try? await Task.sleep(nanoseconds: 10_000_000)
    }
}

/// 断言抛出某类错误。
func facadeThrows<E: Error>(
    _ type: E.Type, file: StaticString = #filePath, line: UInt = #line, _ f: () async throws -> some Any
) async {
    do {
        _ = try await f()
        XCTFail("应抛 \(E.self)", file: file, line: line)
    } catch {
        XCTAssertTrue(error is E, "实际 \(error)", file: file, line: line)
    }
}

private func facadeJSON(_ v: Any) -> Data { try! JSONSerialization.data(withJSONObject: v) }

/// 请求体按 JSON 对象解出来比较。
private func facadeObject(_ d: Data) -> NSDictionary? {
    (try? JSONSerialization.jsonObject(with: d)) as? NSDictionary
}

private func facadeMsg(_ conv: Int, _ seq: Int) -> [String: Any] {
    ["id": conv * 100 + seq, "conversation_id": conv, "seq": seq, "from": "u9", "type": "text",
     "content": ["text": "s\(seq)"], "client_msg_id": "c\(conv)-\(seq)", "created_at": "2026-11-20 10:00:00"]
}

private func facadeConv(_ id: Int, _ maxSeq: Int, clearSeq: Int = 0, settings: [String: Any]? = nil) -> [String: Any] {
    let pinnedAt = settings?["pinned_at"].flatMap { $0 is NSNull ? nil : $0 }
    return [
        "conversation_id": id, "type": "c2c", "peer": ["user_id": "u9", "nickname": "", "avatar_url": ""],
        "last_message": maxSeq <= clearSeq
            ? NSNull()
            : ["seq": maxSeq, "from": "u9", "type": "text", "preview": "s\(maxSeq)", "created_at": "2026-11-20 10:00:00"],
        "unread": maxSeq - clearSeq, "max_seq": maxSeq, "read_seq": clearSeq, "last_msg_at": "2026-11-20 10:00:00",
        "clear_seq": clearSeq, "pinned": pinnedAt != nil, "pinned_at": pinnedAt ?? NSNull(),
        "muted": settings?["muted"] as? Bool ?? false,
    ]
}

private func facadeRecalled(_ conv: Int, _ seq: Int) -> [String: Any] {
    var m = facadeMsg(conv, seq)
    m["type"] = "recalled"
    m["content"] = ["by": "sender"]
    return m
}

private func facadePub(_ d: [String: Any]) -> ImRealtimeEvent { .publication(JSONValue.object(from: d)) }

/// 假服务端的状态（对应 Dart setUp 里的局部变量）。
private final class FacadeServer: @unchecked Sendable {
    private let lock = NSLock()
    private func locked<T>(_ f: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return f() }

    private var _requests: [String] = []
    private var _serverMax: [Int: Int] = [1: 5, 2: 4]
    private var _changed: [Int: [String: Any]] = [:]
    private var _recalled: [[String: Any]] = []
    private var _gate: FacadeGate<Void>?
    private var _friendsServer = true
    private var _leaveBody = Data()
    private var _reportBody = Data()

    var requests: [String] { locked { _requests } }
    var recalled: [[String: Any]] {
        get { locked { _recalled } }
        set { locked { _recalled = newValue } }
    }
    var gate: FacadeGate<Void>? {
        get { locked { _gate } }
        set { locked { _gate = newValue } }
    }
    func setMax(_ conv: Int, _ seq: Int) { locked { _serverMax[conv] = seq } }
    var friendsServer: Bool {
        get { locked { _friendsServer } }
        set { locked { _friendsServer = newValue } }
    }
    var leaveBody: Data { locked { _leaveBody } }
    var reportBody: Data { locked { _reportBody } }

    private func settingsOfLocked(_ id: Int) -> [String: Any] {
        if let s = _changed[id] { return s }
        let s: [String: Any] = ["conversation_id": id, "peer_user_id": "u9", "pinned": false, "pinned_at": NSNull(),
                                "muted": false, "clear_seq": 0, "unread": 0, "visible": true]
        _changed[id] = s
        return s
    }
    func settingsOf(_ id: Int) -> [String: Any] { locked { settingsOfLocked(id) } }
    private func clearOfLocked(_ id: Int) -> Int { _changed[id]?["clear_seq"] as? Int ?? 0 }

    func serverClear(_ id: Int, del: Bool = false) {
        locked {
            var s = settingsOfLocked(id)
            s["clear_seq"] = _serverMax[id]
            if del {
                s["visible"] = false
                s["pinned_at"] = NSNull()
            }
            _changed[id] = s
        }
    }

    /// 别人发来一条（服务端先记下最大 seq，会话重新可见）。
    func pushMessage(_ conv: Int, _ seq: Int) -> ImRealtimeEvent {
        locked {
            _serverMax[conv] = seq
            _changed[conv]?["visible"] = true
        }
        return facadePub(["event": "message", "conversation_id": conv, "seq": seq, "message": facadeMsg(conv, seq)])
    }

    func handle(_ req: URLRequest, _ body: Data) async -> (Int, Data) {
        let url = req.url!
        let path = url.path
        let method = req.httpMethod ?? "GET"
        locked { _requests.append("\(path)?\(url.query ?? "")") }
        let q = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                ($0.name, ($0.value ?? "").replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "")
            }, uniquingKeysWith: { a, _ in a })
        let parts = path.split(separator: "/").map(String.init)
        let convIndex = parts.firstIndex(of: "conversations")
        let pathConv = convIndex.flatMap { $0 + 1 < parts.count ? Int(parts[$0 + 1]) : nil }

        let data: Any
        if path.hasSuffix("/friends") {
            if !friendsServer { return (404, Data("not found".utf8)) }
            data = ["items": [["user_id": "u9", "nickname": "九", "remark": "老九", "group_ids": [3], "mutual": true,
                               "created_at": "2026-11-27 10:00:00"]],
                    "next_cursor": ""]
        } else if path.hasSuffix("/leave") {
            locked { _leaveBody = body }
            data = ["ticket_no": "T1"]
        } else if path.hasSuffix("/messages/search") {
            if (q["keyword"] ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                return (400, facadeJSON(["code": "VALIDATION", "message": "keyword 必填", "data": [String: Any]()]))
            }
            var mine = facadeMsg(1, 9)
            mine["from"] = "u1"
            data = ["items": [["conversation_id": 1, "message": mine], ["conversation_id": 7, "message": facadeMsg(7, 3)]],
                    "next_cursor": "aToxMQ"]
        } else if path.hasSuffix("/reports") {
            locked { _reportBody = body }
            data = ["report_id": 9, "duplicated": false]
        } else if let conv = pathConv, path.hasSuffix("/conversations/\(conv)/messages") {
            let (floor, end): (Int, Int) = locked {
                let f = max(clearOfLocked(conv), Int(q["after_seq"] ?? "0") ?? 0)
                let e = q["before_seq"].flatMap { Int($0) }.map { $0 - 1 } ?? _serverMax[conv]!
                return (f, e)
            }
            data = ["items": floor + 1 <= end ? (floor + 1...end).map { facadeMsg(conv, $0) } : [], "has_more": false]
            await gate?.wait()
        } else if path.hasSuffix("/recalls") {
            let r = recalled
            data = ["items": r.map { ["conversation_id": $0["conversation_id"]!, "message_id": $0["id"]!,
                                      "seq": $0["seq"]!, "message": $0] },
                    "next_cursor": r.isEmpty ? "" : "r1", "has_more": false]
        } else if path.hasSuffix("/recall") {
            var m = facadeRecalled(1, 5)
            m["from"] = "u1"
            data = m
        } else if path.hasSuffix("/typing") {
            data = [String: Any]()
        } else if path.hasSuffix("/read") {
            data = ["read_seq": locked { _serverMax[1]! }, "unread": 0]
        } else if path.hasSuffix("/changes") {
            let c = locked { Array(_changed.values) }
            data = ["items": c, "next_cursor": c.isEmpty ? "" : "k1", "has_more": false]
        } else if method == "POST" && path.hasSuffix("/api/im/v1/messages") {
            // 片 7 补的用例：发送成功，服务端给会话 1 的下一条。
            let sent = try! JSONSerialization.jsonObject(with: body) as! [String: Any]
            let seq: Int = locked {
                let s = _serverMax[1]! + 1
                _serverMax[1] = s
                return s
            }
            data = ["id": 100 + seq, "conversation_id": 1, "seq": seq, "from": "u1", "type": "text",
                    "content": sent["content"]!, "client_msg_id": sent["client_msg_id"]!, "created_at": "2026-11-20 10:00:00"]
        } else if method != "GET" {
            let id = pathConv!
            if method == "PUT" {
                let b = try! JSONSerialization.jsonObject(with: body) as! [String: Any]
                locked {
                    var s = settingsOfLocked(id)
                    if let m = b["muted"] { s["muted"] = m }
                    if let p = b["pinned"] { s["pinned_at"] = (p as? Bool) == true ? "2026-11-24 10:00:00" : NSNull() }
                    _changed[id] = s
                }
            } else {
                serverClear(id, del: method == "DELETE")
            }
            data = settingsOf(id)
        } else {
            data = locked {
                ["items": _serverMax.keys.sorted().compactMap { k -> [String: Any]? in
                    if _changed[k]?["visible"] as? Bool == false { return nil }
                    return facadeConv(k, _serverMax[k]!, clearSeq: clearOfLocked(k), settings: _changed[k])
                }, "next_cursor": ""] as [String: Any]
            }
        }
        return (200, facadeJSON(["code": 0, "message": "ok", "data": data]))
    }
}

// MARK: - 用例

final class FacadeTests: XCTestCase {
    private var im: GuokitIM!
    private var store: MemoryImStore!
    private var session: URLSession!
    private var server: FacadeServer!
    private let rtBox = FacadeBox<FakeRealtime?>(nil)
    private let providerCalls = FacadeBox(0)
    private let providerError = FacadeBox<Error?>(nil)

    private var rt: FakeRealtime { rtBox.value! }
    private var requests: [String] { server.requests }

    override func setUp() async throws {
        server = FacadeServer()
        // 本地：会话 1 拉过消息（syncedSeq = 2），会话 2 从没拉过。
        store = MemoryImStore()
        await store.open("u1")
        try await store.upsertConversations([
            try ImConversation.fromServer(facadeConv(1, 2)),
            try ImConversation.fromServer(facadeConv(2, 1)),
        ])
        _ = try await store.upsertMessages([1, 2].map { try! ImMessage.fromServer(facadeMsg(1, $0), me: "u1") })
        _ = try await store.setSyncedSeq(1, seq: 2)
        await store.close()

        let srv = server!
        FacadeURLProtocol.handler = { req, body in await srv.handle(req, body) }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FacadeURLProtocol.self]
        session = URLSession(configuration: cfg)

        let calls = providerCalls
        let perr = providerError
        let rtBox = rtBox
        im = GuokitIM(config: ImConfig(
            baseURL: URL(string: "https://im.example.com")!,
            tokenProvider: {
                calls.update { $0 += 1 }
                if let e = perr.value { throw e }
                return ImToken(token: "t\(calls.value)", expiresAt: Date().addingTimeInterval(7 * 86400))
            },
            store: store,
            httpClient: session,
            realtimeFactory: { url, token in
                XCTAssertEqual(url, "wss://im.example.com/api/im/v1/connect/websocket")
                let r = FakeRealtime(token)
                rtBox.value = r
                return r
            }
        ))
    }

    override func tearDown() async throws {
        server.gate?.open()
        await im.dispose()
        FacadeURLProtocol.handler = nil
        session.invalidateAndCancel()
    }

    private func settle() async {
        for _ in 0..<3 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            await im.idle()
        }
    }

    func testReconcilePullsOnlySyncedConversationsAndPushGapPullsFirst() async throws {
        let news = facadeCollect(im.newMessageStream)
        try await im.login("u1")
        await settle()
        XCTAssertEqual(requests.filter { $0.contains("/messages") }, [
            "/api/im/v1/conversations/1/messages?after_seq=2&limit=100",
        ])
        try await stEq(try await store.syncedSeq(1), 5)
        let total = await im.totalUnread
        XCTAssertEqual(total, 9)

        server.setMax(1, 8)
        news.value = []
        rt.emit(facadePub(["event": "message", "conversation_id": 1, "seq": 8, "message": facadeMsg(1, 8)]))
        await settle()
        XCTAssertEqual(requests.last, "/api/im/v1/conversations/1/messages?after_seq=5&limit=100")
        XCTAssertEqual(news.value.map { $0.seq! }, [6, 7, 8])
        try await stEq(try await store.syncedSeq(1), 8)
    }

    func testLaggingDeviceMeetsClearOldGoneNoRepullOnlyNewSeen() async throws {
        server.serverClear(1)
        let news = facadeCollect(im.newMessageStream)
        try await im.login("u1")
        await settle()
        _ = try await im.conversations()
        await settle()
        XCTAssertTrue(requests.filter { $0.contains("/messages") }.isEmpty)
        XCTAssertTrue(requests.last { $0.contains("/changes") }!.contains("cursor=k1"))
        let c = try await store.getConversation(1)!
        XCTAssertEqual(c.clearSeq, 5)
        XCTAssertEqual(c.unread, 0)
        XCTAssertNil(c.lastMessage)
        try await stTrue(try await store.messages(1).isEmpty)
        try await stEq(try await store.syncedSeq(1), 5)

        // 清空前发出、清空后才到的推送丢弃
        rt.emit(facadePub(["event": "message", "conversation_id": 1, "seq": 4, "message": facadeMsg(1, 4)]))
        rt.emit(server.pushMessage(1, 6))
        await settle()
        XCTAssertEqual(news.value.map { $0.seq! }, [6])
        let page = try await im.messages(1)
        XCTAssertEqual(page.map { $0.seq! }, [6])
        let before = requests.count
        let older = try await im.messages(1, before: page.first)
        XCTAssertTrue(older.isEmpty)
        XCTAssertEqual(requests.count, before)
    }

    func testRecallOfflineOnlyLocalPushReplacesNoDuplicateEvents() async throws {
        let updated = facadeCollect(im.messageUpdatedStream)
        let news = facadeCollect(im.newMessageStream)
        // 1/2 本地有；2/4 本地没有消息行、但它是会话 2 的预览
        server.recalled = [facadeRecalled(1, 2), facadeRecalled(2, 4), facadeRecalled(9, 1)]
        try await im.login("u1")
        await settle()
        XCTAssertEqual(updated.value.map { $0.seq! }, [2])
        try await stEq(try await store.getMessageById(102)!.isRecalled, true)
        try await stNil(try await store.getMessageById(204))
        try await stEq(try await store.getConversation(2)!.lastMessage!.preview, "[消息已撤回]")
        try await stNil(try await store.getConversation(9))
        try await stEq(try await store.recallsCursor(), "r1")

        rt.emit(.connected)  // 重连再对一次账
        await settle()
        XCTAssertEqual(updated.value.map { $0.seq! }, [2])

        updated.value = []
        news.value = []
        let push = facadePub(["event": "message_recalled", "conversation_id": 1, "seq": 5, "message": facadeRecalled(1, 5)])
        rt.emit(push)
        rt.emit(push)
        rt.emit(facadePub(["event": "message_recalled", "conversation_id": 77, "seq": 1,
                           "message": facadeRecalled(77, 1)]))
        await settle()
        XCTAssertEqual(updated.value.map { $0.seq! }, [5])
        XCTAssertTrue(news.value.isEmpty)
        try await stEq(try await store.getConversation(1)!.lastMessage!.preview, "[消息已撤回]")
        try await stNil(try await store.getConversation(77))  // 本地没有的会话不因撤回建出来

        // 已被本人清空的消息之后被撤回：不入库、不发事件
        try await im.clearConversation(1)
        await settle()
        updated.value = []
        rt.emit(facadePub(["event": "message_recalled", "conversation_id": 1, "seq": 4, "message": facadeRecalled(1, 4)]))
        await settle()
        XCTAssertTrue(updated.value.isEmpty)
    }

    func testRecallGoesThroughSyncQueueOthersOrUnsentThrowArgument() async throws {
        try await im.login("u1")
        await settle()
        var mineRaw = facadeMsg(1, 5)
        mineRaw["from"] = "u1"
        _ = try await store.upsertMessage(try ImMessage.fromServer(mineRaw, me: "u1"))
        let mine = try await store.getMessageById(105)!
        try await im.recall(mine)
        XCTAssertTrue(requests.last!.contains("/messages/105/recall"))
        try await stEq(try await store.getMessageById(105)!.isRecalled, true)
        let others = try ImMessage.fromServer(facadeMsg(1, 4), me: "u1")
        await facadeThrows(ImArgumentError.self) { try await self.im.recall(others) }
    }

    func testMessagesAfterLocalFirstThenPullsAfterSeqBothThrows() async throws {
        try await im.login("u1")
        await settle()
        server.setMax(1, 9)
        let n = requests.count
        // 本地 3...5 连续满一页：不发请求
        let a = try await im.messages(1, after: try ImMessage.fromServer(facadeMsg(1, 2), me: "u1"), limit: 3)
        XCTAssertEqual(a.map { $0.seq! }, [3, 4, 5])
        XCTAssertEqual(requests.count, n)
        // 本地没有 5 之后的：按 after_seq 拉，入库后取最早一页
        let b = try await im.messages(1, after: a.last!, limit: 3)
        XCTAssertEqual(b.map { $0.seq! }, [6, 7, 8])
        XCTAssertEqual(requests.last, "/api/im/v1/conversations/1/messages?after_seq=5&limit=3")
        await facadeThrows(ImArgumentError.self) { _ = try await self.im.messages(1, before: a[0], after: a[1]) }
    }

    func testSearchMessagesInfersToNotStoredServerRejectThrows() async throws {
        try await im.login("u1")
        await settle()
        let r = try await im.searchMessages("hello 你", conversationId: 1, limit: 2)
        XCTAssertEqual(r.nextCursor, "aToxMQ")
        XCTAssertEqual(r.items.map { $0.conversation?.id }, [1, nil])
        XCTAssertEqual(r.items.map { $0.message.id }, [109, 703])
        XCTAssertEqual(r.items.map { $0.message.to }, ["u9", "u1"])
        XCTAssertTrue(requests.last!.contains("/messages/search?keyword=hello+%E4%BD%A0&conversation_id=1&limit=2"))
        try await stNil(try await store.getMessageById(109))
        do {
            _ = try await im.searchMessages(" ")
            XCTFail("应抛 ImApiError")
        } catch let e as ImApiError {
            XCTAssertEqual(e.code, "VALIDATION")
        }
    }

    func testPeerReadPushAndMarkReadAfterMarkAllRead() async throws {
        try await im.login("u1")
        await settle()
        rt.emit(facadePub(["event": "peer_read", "conversation_id": 1, "peer_read_seq": 3]))
        await settle()
        try await stEq(try await store.getConversation(1)!.peerReadSeq, 3)

        try await store.markAllRead()
        for _ in 0..<2 { try await im.markRead(1) }
        XCTAssertEqual(requests.filter { $0.contains("/conversations/1/read") }.count, 1)
    }

    func testTypingShownAndHiddenOnMessageSendThrottled() async throws {
        let got = facadeCollect(im.typingStream)
        try await im.login("u1")
        await settle()
        rt.emit(facadePub(["event": "typing", "conversation_id": 1, "from": "u9", "expires_in": 6]))
        await settle()
        rt.emit(server.pushMessage(1, 6))
        await settle()
        XCTAssertEqual(got.value.map { "\($0.conversationId):\($0.active)" }, ["1:true", "1:false"])

        try await im.sendTyping(1)
        try await im.sendTyping(1)
        try await im.sendTyping(2)
        XCTAssertEqual(requests.filter { $0.contains("/typing") }.count, 2)
        try await im.logout()
    }

    func testDeleteConversationGoneNewMessageRevivesOldStaysGone() async throws {
        try await im.login("u1")
        await settle()
        // 删除前发出、删除后才返回的拉消息结果不把会话又建出来
        let gate = FacadeGate<Void>()
        server.gate = gate
        let im = self.im!
        let stale = Task { try await im.messages(2) }
        let srv = server!
        await facadeWaitUntil { srv.requests.contains { $0.contains("/conversations/2/messages") } }
        try await im.deleteConversation(2)
        gate.open()
        let staleResult = try await stale.value
        XCTAssertTrue(staleResult.isEmpty)
        try await stEq(try await store.listConversations().map(\.id), [1])

        // 别的设备离线期间删的，靠 changes 补上
        server.serverClear(1, del: true)
        _ = try await im.conversations()
        await settle()
        try await stTrue(try await store.listConversations().isEmpty)
        try await stTrue(try await store.messages(1).isEmpty)

        rt.emit(server.pushMessage(1, 6))
        await settle()
        try await stEq(try await store.getConversation(1)!.clearSeq, 5)
        try await stEq(try await im.messages(1).map { $0.seq! }, [6])

        // 晚到的删除结果不把重新出现的会话又删掉
        var conv = server.settingsOf(1)
        conv["visible"] = false
        rt.emit(facadePub(["event": "conversation_changed", "action": "delete", "conversation": conv]))
        await settle()
        try await stEq(try await store.messages(1).map { $0.seq! }, [6])
    }

    func testSetPinnedMutedChangeOrderAndTotalOtherDevicePushOverrides() async throws {
        try await im.login("u1")
        await settle()
        try await stEq(try await store.listConversations().map(\.id), [2, 1])
        try await im.setPinned(1, true)
        try await im.setMuted(2, true)
        try await stEq(try await store.listConversations().map(\.id), [1, 2])
        var total = await im.totalUnread
        XCTAssertEqual(total, 5)
        var conv = server.settingsOf(2)
        conv["muted"] = false
        rt.emit(facadePub(["event": "conversation_changed", "action": "settings", "conversation": conv]))
        await settle()
        total = await im.totalUnread
        XCTAssertEqual(total, 9)
    }

    func test3503KickedOutThenNoReconnectNoProvider() async throws {
        let kicked = facadeCollect(im.kickedOutStream)
        try await im.login("u1")
        await settle()
        rt.emit(.disconnected(code: 3503, reason: "kicked"))
        rt.emit(.disconnected(code: 3500, reason: "token"))
        await settle()
        let state = await im.connectionState
        XCTAssertEqual(kicked.value.count, 1)
        XCTAssertEqual(rt.connects, 1)
        XCTAssertEqual(providerCalls.value, 1)
        XCTAssertEqual(state, .disconnected)
    }

    func test3500RefreshesTokenOnceAndReconnectsProviderKickedOutGoesKicked() async throws {
        let kicked = facadeCollect(im.kickedOutStream)
        try await im.login("u1")
        await settle()
        rt.emit(.disconnected(code: 3500, reason: "token"))
        await settle()
        XCTAssertEqual(rt.tokens, ["t1", "t2"])
        XCTAssertEqual(providerCalls.value, 2)
        XCTAssertEqual(rt.connects, 2)
        let state = await im.connectionState
        XCTAssertEqual(state, .connected)

        providerError.value = ImKickedOutError()
        rt.emit(.disconnected(code: 3500, reason: "token"))
        await settle()
        XCTAssertEqual(kicked.value.count, 1)
        XCTAssertEqual(rt.connects, 2)
    }

    func testPendingToWithoutConversationSortedByTime() async throws {
        try await im.login("u1")
        func local(_ c: String, _ sec: Int) -> ImMessage {
            ImMessage(clientMsgId: c, from: "u1", to: "u7", isSelf: true, type: "text", content: ["text": .string(c)],
                      status: .failed,
                      createdAt: DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(identifier: "UTC"),
                                                year: 2026, month: 11, day: 23, hour: 10, minute: 0, second: sec).date!)
        }
        _ = try await store.upsertMessage(local("b", 2))
        _ = try await store.upsertMessage(local("a", 1))
        let conv = try await im.conversationWith("u7")
        XCTAssertNil(conv)
        try await stEq(try await im.pendingTo("u7").map(\.clientMsgId), ["a", "b"])
        try await stTrue(try await im.pendingTo("u9").isEmpty)
    }

    func test3500RetriesExhaustedThenLoginSameUserRefetchesAndConnects() async throws {
        try await im.login("u1")
        await settle()
        rt.badTokens.formUnion(["t1", "t2", "t3"])
        rt.emit(.disconnected(code: 3500, reason: "token"))
        await settle()
        var state = await im.connectionState
        XCTAssertEqual(providerCalls.value, 3)
        XCTAssertEqual(state, .disconnected)

        try await im.login("u1")
        await settle()
        XCTAssertEqual(rt.tokens.last, "t4")
        state = await im.connectionState
        XCTAssertEqual(providerCalls.value, 4)
        XCTAssertEqual(state, .connected)
    }

    func testRateCsOutOfRangeOrLongCommentThrowsArgumentNoRequest() async throws {
        try await im.login("u1")
        await settle()
        let before = requests.count
        await facadeThrows(ImArgumentError.self) { try await self.im.rateCs(1, 6) }
        await facadeThrows(ImArgumentError.self) {
            try await self.im.rateCs(1, 5, comment: String(repeating: "字", count: 201))
        }
        XCTAssertEqual(requests.count, before)
    }

    func testReportSubmitsAndReturnsIdOmittedOptionalsNotSent() async throws {
        try await im.login("u1")
        let r = try await im.report("u2", "harass", detail: "骚扰", messageIds: [11, 12], block: true)
        XCTAssertEqual(r.reportId, 9)
        XCTAssertEqual(r.duplicated, false)
        XCTAssertEqual(facadeObject(server.reportBody), [
            "target": "u2", "reason": "harass", "detail": "骚扰", "message_ids": [11, 12], "block": true,
        ] as NSDictionary)
        _ = try await im.report("u3", "ad")
        XCTAssertEqual(facadeObject(server.reportBody), ["target": "u3", "reason": "ad"] as NSDictionary)
    }

    func testLeaveCsTrimsSubmitsReturnsTicketInvalidThrowsArgumentNoRequest() async throws {
        try await im.login("u1")
        let ticket = try await im.leaveCs(name: " 张三 ", phone: " 138 0000 0000 ")
        XCTAssertEqual(ticket, "T1")
        XCTAssertEqual(facadeObject(server.leaveBody), [
            "contact_name": "张三", "contact_phone": "138 0000 0000",
        ] as NSDictionary)
        await settle()
        let before = requests.count
        await facadeThrows(ImArgumentError.self) { try await self.im.leaveCs(name: "张三", phone: " ") }
        await facadeThrows(ImArgumentError.self) { try await self.im.leaveCs(phone: "12a45") }
        await facadeThrows(ImArgumentError.self) { try await self.im.leaveCs(phone: "1234") }
        await facadeThrows(ImArgumentError.self) {
            try await self.im.leaveCs(name: String(repeating: "字", count: 51), phone: "13800000000")
        }
        await facadeThrows(ImArgumentError.self) {
            try await self.im.leaveCs(email: String(repeating: "a", count: 120) + "@b.cn")
        }
        XCTAssertEqual(requests.count, before)
    }

    func testFriendsReconcileOnlyAfterFriendsCalledRemovedClearsRemarkOldServerNoFriendsOk() async throws {
        let snaps = facadeCollect(im.friendsChangedStream)
        try await im.login("u1")
        await settle()
        XCTAssertTrue(requests.filter { $0.contains("/friends") }.isEmpty)
        let first = try await im.friends()
        XCTAssertTrue(first.isEmpty)
        await settle()
        let f = try await im.friend("u9")
        XCTAssertEqual(f?.remark, "老九")
        let c1 = try await im.conversations()
        XCTAssertEqual(c1.first?.peer.remark, "老九")
        XCTAssertEqual(snaps.value.last?.map(\.userId), ["u9"])

        rt.emit(facadePub(["event": "friend_changed", "action": "removed", "friend": ["user_id": "u9"]]))
        await settle()
        let gone = try await im.friend("u9")
        XCTAssertNil(gone)
        let c2 = try await im.conversations()
        XCTAssertEqual(c2.first?.peer.remark, "")

        server.friendsServer = false
        rt.emit(.connected)
        await settle()
        let c3 = try await im.conversations()
        XCTAssertFalse(c3.isEmpty)
    }

    // 片 7 留下的建议：同一条消息发送成功后推送再到，本地只存一条（走真 ImSync）。
    func testSentMessageThenSamePushStoresOnce() async throws {
        try await im.login("u1")
        await settle()
        let news = facadeCollect(im.newMessageStream)
        let sent = try await im.sendText(to: "u9", text: "hi")
        XCTAssertEqual(sent.status, .sent)
        XCTAssertEqual(sent.seq, 6)
        var raw = facadeMsg(1, 6)
        raw["id"] = sent.id!
        raw["from"] = "u1"
        raw["content"] = ["text": "hi"]
        raw["client_msg_id"] = sent.clientMsgId
        rt.emit(facadePub(["event": "message", "conversation_id": 1, "seq": 6, "message": raw]))
        await settle()
        try await stEq(try await store.messages(1).filter { $0.clientMsgId == sent.clientMsgId }.count, 1)
        try await stTrue(try await store.unconfirmedMessages("u9").isEmpty)
        XCTAssertTrue(news.value.isEmpty)
        try await stEq(try await store.getConversation(1)!.lastMessage!.preview, "hi")
    }
}
