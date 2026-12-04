// 对应 Dart：flutter/test/switch_test.dart
//
// 换号：同一个 GuokitIM 里 A 登出、B 登录，A 的在途请求与回调不能落到 B 身上。
// 内存与 SQLite 两种存储都跑（SQLite 用临时目录）。替身带 Switch 前缀；通用的 FacadeBox / FacadeGate / facadeCollect 见 FacadeTests.swift。
//
// 与 Dart 的不可直译处：
// - Dart 的 `pumpEventQueue()` 改成睡 50ms（`pump()`）：不等同步队列排空，A 的对账可能正卡在闸门上。
// - Dart 的 `unawaited(im.login(..))` / `unawaited(im.logout())` 改成 `startLogin` / `startLogout`：只做同步前缀并返回任务，
//   与 Dart「调用当下就执行到第一个 await」一致；`Task { await im.login(..) }` 做不到这一点（何时上 actor 不确定）。
// - Dart 断言 `await im.login(...)` 一返回就已连上；这里长连接事件由另一个任务投递，先 `pump()` 再断言。
// - 「没登录时拉黑抛 StateError」：拉黑属片 9，换成同样走 `_call` 的 `features()`。
// - Dart 断网用 `http.ClientException`，这里抛 `URLError`。
import XCTest
@testable import GuokitIM

final class SwitchURLProtocol: URLProtocol {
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
        let body = FacadeURLProtocol.readBody(req)
        let h = Self.handler
        Task {
            let p = me.value
            do {
                guard let h else { throw URLError(.badServerResponse) }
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
}

private func switchRes(_ data: Any, status: Int = 200, code: Any = 0) -> (Int, Data) {
    (status, try! JSONSerialization.data(withJSONObject: ["code": code, "message": "ok", "data": data]))
}

private func switchConv(_ id: Int, _ peer: String) -> [String: Any] {
    ["conversation_id": id, "type": "c2c", "peer": ["user_id": peer, "nickname": "", "avatar_url": ""],
     "last_message": NSNull(), "unread": 1, "max_seq": 1, "read_seq": 0, "last_msg_at": "2026-11-20 10:00:00"]
}

private func switchBase(_ r: URLRequest) -> (Int, Data) {
    switchRes(["items": [Any](), "next_cursor": "", "has_more": false])
}

private func switchAuth(_ r: URLRequest) -> String { r.value(forHTTPHeaderField: "Authorization") ?? "" }

final class SwitchTests: XCTestCase {
    private var im: GuokitIM!
    private var store: (any ImStore)!
    private var session: URLSession!
    private let handler = FacadeBox<SwitchURLProtocol.Handler>({ r, _ in switchBase(r) })
    private let provider = FacadeBox<ImTokenProvider>({ ImToken(token: "", expiresAt: .distantFuture) })
    private let rts = FacadeBox<[FakeRealtime]>([])
    private let user = FacadeBox("A")
    private var gates: [FacadeGate<Void>] = []
    private var dirs: [STTempDir] = []

    private func create(_ s: any ImStore) {
        store = s
        user.value = "A"
        rts.value = []
        handler.value = { r, _ in switchBase(r) }
        let user = user
        provider.value = { ImToken(token: "tok-\(user.value)", expiresAt: Date(timeIntervalSince1970: 4_070_908_800)) }
        let provider = provider
        let rts = rts
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [SwitchURLProtocol.self]
        session = URLSession(configuration: cfg)
        im = GuokitIM(config: ImConfig(
            baseURL: URL(string: "https://x")!,
            tokenProvider: { try await provider.value() },
            store: s,
            httpClient: session,
            realtimeFactory: { _, t in
                let rt = FakeRealtime(t)
                rts.update { $0.append(rt) }
                return rt
            }
        ))
    }

    override func setUp() async throws {
        let h = handler
        SwitchURLProtocol.handler = { r, b in try await h.value(r, b) }
        create(MemoryImStore())
    }

    override func tearDown() async throws {
        for g in gates { g.open() }
        await im.dispose()
        SwitchURLProtocol.handler = nil
        session.invalidateAndCancel()
        for d in dirs { d.remove() }
    }

    private func gate() -> FacadeGate<Void> {
        let g = FacadeGate<Void>()
        gates.append(g)
        return g
    }

    private func sqlite(_ dir: STTempDir) -> any ImStore {
        let u = dir.url
        return SqliteImStore(directory: { u })
    }

    private func tempDir() throws -> STTempDir {
        let d = try STTempDir()
        dirs.append(d)
        return d
    }

    private func pump() async { try? await Task.sleep(nanoseconds: 50_000_000) }

    private func switchToB() async throws {
        try await im.logout()
        user.value = "B"
        try await im.login("B")
        await pump()
    }

    func testAInflightSend401NoRetryReturnsFailedNoEvents() async throws {
        let g = gate()
        let posts = FacadeBox<[String]>([])
        handler.value = { r, _ in
            if r.httpMethod != "POST" || !r.url!.path.hasSuffix("/messages") { return switchBase(r) }
            posts.update { $0.append(switchAuth(r)) }
            await g.wait()
            return switchRes([String: Any](), status: 401, code: "IM_TOKEN_INVALID")
        }
        try await im.login("A")
        await pump()
        let im = self.im!
        let sending = Task { try await im.sendText(to: "peer", text: "A 写的") }
        await pump()
        try await switchToB()
        let updated = facadeCollect(im.messageUpdatedStream)
        g.open()
        let m = try await sending.value
        await pump()
        XCTAssertEqual(posts.value, ["Bearer tok-A"])
        XCTAssertEqual(m.status, .failed)
        XCTAssertEqual(m.errorCode, "UNKNOWN")
        XCTAssertTrue(updated.value.isEmpty)
        try await stTrue(try await im.pendingTo("peer").isEmpty)
    }

    func testALateConversationsAndMessagesNotIntoBMemory() async throws {
        try await lateConversationsAndMessages(sqlite: false)
    }

    func testALateConversationsAndMessagesNotIntoBSQLite() async throws {
        try await lateConversationsAndMessages(sqlite: true)
    }

    private func lateConversationsAndMessages(sqlite useSqlite: Bool) async throws {
        if useSqlite {
            await im.dispose()
            session.invalidateAndCancel()
            create(sqlite(try tempDir()))
        }
        let g = gate()
        handler.value = { r, _ in
            let mine = switchAuth(r) == "Bearer tok-A"
            let path = r.url!.path
            if mine && path.hasSuffix("/conversations") {
                await g.wait()
                return switchRes(["items": [switchConv(1, "friend-of-A")], "next_cursor": ""])
            }
            if mine && path.hasSuffix("/conversations/1/messages") {
                await g.wait()
                return switchRes(["items": [Any](), "has_more": false])
            }
            return switchBase(r)
        }
        try await im.login("A")
        await pump()
        let im = self.im!
        let loading = Task { await facadeThrows(ImStateError.self) { try await im.messages(1) } }
        await pump()
        try await switchToB()
        g.open()
        await loading.value
        await pump()
        try await stEq(try await store.userId, "B")
        try await stTrue(try await im.conversations().isEmpty)
        let total = await im.totalUnread
        XCTAssertEqual(total, 0)
    }

    func testALateKickDoesNotAffectBAndBOwnKickWorks() async throws {
        handler.value = { r, _ in
            r.url!.path.hasSuffix("/me") ? switchRes([String: Any](), status: 401, code: "IM_TOKEN_INVALID") : switchBase(r)
        }
        let kicked = facadeCollect(im.kickedOutStream)
        try await im.login("A")
        await pump()
        let late = FacadeGate<ImToken>()
        provider.value = { try await late.value() }
        let im = self.im!
        let waiting = Task { await facadeThrows(ImStateError.self) { try await im.features() } }
        await pump()
        let user = user
        provider.value = { ImToken(token: "tok-\(user.value)", expiresAt: Date(timeIntervalSince1970: 4_070_908_800)) }
        try await switchToB()
        late.reject(ImKickedOutError())
        await waiting.value
        rts.value.first!.emit(.disconnected(code: 3503, reason: "kicked"))
        await pump()
        let uid = await im.currentUserId
        var state = await im.connectionState
        XCTAssertEqual(kicked.value.count, 0)
        XCTAssertEqual(uid, "B")
        XCTAssertEqual(state, .connected)
        rts.value.last!.emit(.disconnected(code: 3503, reason: "kicked"))
        await pump()
        state = await im.connectionState
        XCTAssertEqual(kicked.value.count, 1)
        XCTAssertEqual(state, .disconnected)
    }

    func testLoginBeforeLogoutFinishesNewStoreNotClosedByOldLogout() async throws {
        try await im.login("A")
        await pump()
        _ = await im.startLogout()
        user.value = "B"
        try await im.login("B")
        await pump()
        try await stEq(try await store.userId, "B")
        let uid = await im.currentUserId
        let state = await im.connectionState
        XCTAssertEqual(uid, "B")
        XCTAssertEqual(state, .connected)
        try await stTrue(try await im.conversations().isEmpty)
    }

    func testHungTokenThenLogoutAndLoginSameUserDoesNotWaitOnOld() async throws {
        let hung = gate()
        provider.value = {
            await hung.wait()
            throw ImApiError("NETWORK", "放行", 0)
        }
        _ = await im.startLogin("A")
        await pump()
        try await im.logout()
        provider.value = { ImToken(token: "tok-2", expiresAt: Date(timeIntervalSince1970: 4_070_908_800)) }
        try await im.login("A")
        await pump()
        let state = await im.connectionState
        XCTAssertEqual(state, .connected)
    }

    func testOverlappingLoginsOfDifferentUsersLastWins0ms() async throws { try await overlapping(delayMs: 0) }
    func testOverlappingLoginsOfDifferentUsersLastWins20ms() async throws { try await overlapping(delayMs: 20) }
    func testOverlappingLoginsOfDifferentUsersLastWins60ms() async throws { try await overlapping(delayMs: 60) }

    private func overlapping(delayMs: UInt64) async throws {
        let dir = try tempDir()
        let old = sqlite(dir)  // B 在本机登录过，开库比新建的 A 快
        try await old.open("B")
        try await old.close()
        await im.dispose()
        session.invalidateAndCancel()
        create(sqlite(dir))
        handler.value = { r, _ in
            r.url!.path.hasSuffix("/conversations")
                ? switchRes(["items": [switchConv(1, "friend-of-\(switchAuth(r))")], "next_cursor": ""])
                : switchBase(r)
        }
        user.value = "X"
        try await im.login("X")
        await pump()
        rts.value.first!.closeDelay = 0.04
        user.value = "A"
        let a = await im.startLogin("A")
        try await Task.sleep(nanoseconds: delayMs * 1_000_000)
        user.value = "B"
        let b = await im.startLogin("B")
        try await a.value
        try await b.value
        await pump()
        await im.idle()
        let uid = await im.currentUserId
        let state = await im.connectionState
        XCTAssertEqual(uid, "B")
        try await stEq(try await store.userId, "B")
        XCTAssertEqual(state, .connected)
        try await stEq(try await im.conversations().map(\.peer.userId), ["friend-of-Bearer tok-B"])
        let all = rts.value
        XCTAssertEqual(all.filter { !$0.closed }.map(ObjectIdentifier.init), [ObjectIdentifier(all.last!)])
        try await im.logout()
        let check = sqlite(dir)
        try await check.open("A")
        try await stFalse(try await check.listConversations().map(\.peer.userId).contains("friend-of-Bearer tok-B"))
        try await check.close()
    }

    func testLogoutBeforeLoginFinishesStaysLoggedOut() async throws {
        let l = await im.startLogin("A")
        try await im.logout()
        try await l.value
        await pump()
        let uid = await im.currentUserId
        let state = await im.connectionState
        XCTAssertNil(uid)
        try await stNil(try await store.userId)
        XCTAssertEqual(state, .disconnected)
    }

    func testLogoutUnfinishedThenClearCacheStillClears() async throws {
        handler.value = { r, _ in
            r.url!.path.hasSuffix("/conversations")
                ? switchRes(["items": [switchConv(1, "p")], "next_cursor": ""])
                : switchBase(r)
        }
        try await im.login("A")
        await pump()
        _ = await im.startLogout()
        try await im.logout(clearCache: true)
        try await store.open("A")
        try await stTrue(try await store.listConversations().isEmpty)
    }

    func testAFailedMessageCannotBeResentInB() async throws {
        handler.value = { r, _ in
            if r.url!.path.hasSuffix("/messages") { throw URLError(.notConnectedToInternet) }
            return switchBase(r)
        }
        try await im.login("A")
        await pump()
        let m = try await im.sendText(to: "peer", text: "A 写的")
        XCTAssertEqual(m.status, .failed)
        try await switchToB()
        await facadeThrows(ImArgumentError.self) { try await self.im.resend(m) }
    }

    func testConcurrentLoginSameUserOneConnectionNotLoggedInThrowsState() async throws {
        await facadeThrows(ImStateError.self) { try await self.im.features() }
        async let x: Void = im.login("A")
        async let y: Void = im.login("A")
        _ = try await (x, y)
        await pump()
        let state = await im.connectionState
        XCTAssertEqual(rts.value.count, 1)
        XCTAssertEqual(state, .connected)
    }
}
