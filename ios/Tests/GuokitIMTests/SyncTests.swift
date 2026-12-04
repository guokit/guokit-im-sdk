// 对应 Dart：flutter/test/facade_test.dart、switch_test.dart 里的对账用例（Flutter 没有单独的 sync_test）。
// 直接测 ImSync：MemoryImStore + URLProtocol 拦 HTTP。替身与辅助都带 Sync / sync 前缀，避免与别的测试文件撞名。
import XCTest
@testable import GuokitIM

final class SyncTestURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) -> (Int, [String: Any])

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
        let (status, body) = Self.handler?(request) ?? (500, [:])
        let resp = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// 跨线程记录。
final class SyncLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String] = []
    func add(_ s: String) { lock.lock(); items.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return items }
}

private func syncOk(_ data: Any) -> (Int, [String: Any]) { (200, ["code": 0, "message": "ok", "data": data]) }

private func syncMsg(_ seq: Int, conv: Int = 1, type: String = "text") -> [String: Any] {
    ["id": 10 + seq, "client_msg_id": "c\(seq)", "conversation_id": conv, "seq": seq, "from": "u2",
     "type": type, "content": type == "text" ? ["text": "m\(seq)"] : ["by": "u2"],
     "created_at": "2026-12-05 10:00:0\(seq)"]
}

private func syncConv(_ id: Int, peer: String, maxSeq: Int) -> [String: Any] {
    ["conversation_id": id, "type": "c2c", "peer": ["user_id": peer], "max_seq": maxSeq, "read_seq": 0,
     "last_msg_at": "2026-12-05 10:00:00",
     "last_message": ["seq": maxSeq, "from": peer, "type": "text", "preview": "m", "created_at": "2026-12-05 10:00:00"]]
}

/// 请求记成「路径?查询」，路径去掉 /api/im/v1 前缀。
private func syncKey(_ r: URLRequest) -> String {
    let c = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)!
    let path = c.path.replacingOccurrences(of: ImApi.prefix, with: "")
    return c.query.map { "\(path)?\($0)" } ?? path
}

final class SyncTests: XCTestCase {
    private var session: URLSession!
    private var store: MemoryImStore!
    private let requests = SyncLog()
    private let events = SyncLog()

    override func setUp() async throws {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SyncTestURLProtocol.self]
        session = URLSession(configuration: cfg)
        store = MemoryImStore()
        await store.open("u1")
        // 本地：会话 1 已拉到 seq 3；会话 2 待被别的设备删除。
        try await store.upsertConversations([
            try ImConversation.fromServer(syncConv(1, peer: "u2", maxSeq: 3)),
            try ImConversation.fromServer(syncConv(2, peer: "u3", maxSeq: 2)),
        ])
        _ = try await store.upsertMessages((1...3).map { try! ImMessage.fromServer(syncMsg($0), me: "u1", peerId: "u2") })
        _ = try await store.setSyncedSeq(1, seq: 3)
    }

    override func tearDown() {
        SyncTestURLProtocol.handler = nil
        session.invalidateAndCancel()
    }

    private func makeSync(
        provider: @escaping ImTokenProvider = { ImToken(token: "t", expiresAt: Date().addingTimeInterval(86400)) },
        _ handler: @escaping @Sendable (String) -> (Int, [String: Any])
    ) -> ImSync {
        let log = requests
        SyncTestURLProtocol.handler = { r in
            let k = syncKey(r)
            log.add(k)
            return handler(k)
        }
        let api = ImApi(baseURL: URL(string: "https://im.example.com")!, tokens: TokenManager(provider), session: session)
        let ev = events
        return ImSync(
            api: api, store: store, me: "u1",
            onNewMessage: { ev.add("new:\($0.seq!)") },
            onMessageUpdated: { ev.add("updated:\($0.seq!):\($0.type)") },
            onChanged: { ev.add("changed") },
            onError: { ev.add("error:\($0)") },
            onTyping: { id, from, _ in ev.add("typing:\(id):\(from)") })
    }

    /// 离线期间：会话 1 来了 seq 4、5；会话 2 被别的设备删了；seq 3 被撤回。
    private static func offlineServer(_ k: String) -> (Int, [String: Any]) {
        switch k {
        case "/conversations?limit=50":
            return syncOk(["items": [syncConv(1, peer: "u2", maxSeq: 5)], "next_cursor": ""])
        case "/conversations/changes?limit=200":
            return syncOk(["items": [["conversation_id": 2, "clear_seq": 2, "visible": false, "muted": false]],
                           "next_cursor": "c1", "has_more": false])
        case "/recalls?limit=200":
            return syncOk(["items": [["conversation_id": 1, "message_id": 13, "seq": 3, "message": syncMsg(3, type: "recalled")]],
                           "next_cursor": "r1", "has_more": false])
        case "/conversations/changes?cursor=c1&limit=200":
            return syncOk(["items": [], "next_cursor": "c1", "has_more": false])
        case "/recalls?cursor=r1&limit=200":
            return syncOk(["items": [], "next_cursor": "r1", "has_more": false])
        // 补拉分两页，第二页从上一页最后一条的 seq 接着拉。
        case "/conversations/1/messages?after_seq=3&limit=100":
            return syncOk(["items": [syncMsg(4)], "has_more": true])
        case "/conversations/1/messages?after_seq=4&limit=100":
            return syncOk(["items": [syncMsg(5)], "has_more": false])
        default:
            return (404, ["code": "IM_NOT_FOUND", "message": k, "data": NSNull()])
        }
    }

    func testReconcileFourStepsInOrderAndAdvancesCursors() async throws {
        let sync = makeSync { Self.offlineServer($0) }
        await sync.reconcile().value

        XCTAssertEqual(requests.all, [
            "/conversations?limit=50",
            "/conversations/changes?limit=200",
            "/recalls?limit=200",
            "/conversations/1/messages?after_seq=3&limit=100",
            "/conversations/1/messages?after_seq=4&limit=100",
        ])
        XCTAssertEqual(events.all, ["updated:3:recalled", "new:4", "new:5", "changed"])
        try await stEq(try await store.changesCursor(), "c1")
        try await stEq(try await store.recallsCursor(), "r1")
        try await stEq(try await store.syncedSeq(1), 5)
        try await stEq(try await store.getMessageById(13)?.isRecalled, true)
        try await stNil(try await store.getConversation(2))
        // 删除前发出、删除后才回来的旧消息不能把会话建回来。
        try await sync.ingest(2, [JSONValue(any: syncMsg(2, conv: 2)).objectValue!], notify: true)
        try await stNil(try await store.getConversation(2))

        // 第二次对账：增量从存下的游标接着拉；会话列表没有前进，不再补拉。
        await sync.reconcile().value
        XCTAssertEqual(Array(requests.all.dropFirst(5)), [
            "/conversations?limit=50",
            "/conversations/changes?cursor=c1&limit=200",
            "/recalls?cursor=r1&limit=200",
        ])
    }

    func testPushWithSeqGapPullsMissingFirst() async throws {
        let sync = makeSync { k in
            k == "/conversations/1/messages?after_seq=3&limit=100"
                ? syncOk(["items": [syncMsg(4), syncMsg(5)], "has_more": false])
                : (404, ["code": "IM_NOT_FOUND", "message": k, "data": NSNull()])
        }
        await sync.handlePush(["event": .string("message"), "conversation_id": .number(1), "seq": .number(6),
                               "message": JSONValue(any: syncMsg(6))]).value

        XCTAssertEqual(requests.all, ["/conversations/1/messages?after_seq=3&limit=100"])
        XCTAssertEqual(events.all, ["new:4", "new:5", "new:6", "changed"])
        try await stEq(try await store.syncedSeq(1), 6)
    }

    func testOldServerWithoutIncrementsStillPullsAndKickedOutReachesOnError() async throws {
        // 增量接口 404 被容错，补拉照常。
        let sync = makeSync { k in
            k.hasPrefix("/conversations/changes") || k.hasPrefix("/recalls")
                ? (404, ["code": "IM_NOT_FOUND", "message": k, "data": NSNull()])
                : Self.offlineServer(k)
        }
        await sync.reconcile().value
        XCTAssertEqual(events.all, ["new:4", "new:5", "changed"])
        try await stEq(try await store.changesCursor(), nil)

        // 令牌回调判定被踢：任务失败只交给 onError。
        let kicked = makeSync(provider: { throw ImKickedOutError() }) { _ in syncOk([:]) }
        await kicked.reconcile().value
        XCTAssertEqual(events.all.last, "error:\(ImKickedOutError())")
    }
}
