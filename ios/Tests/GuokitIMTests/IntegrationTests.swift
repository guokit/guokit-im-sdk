// 真服务器集成测试：默认 SQLite 存储 + 默认 CentrifugeRealtime，连一台真的 IM 服务。
//
// 没设环境变量 GUOKIT_IM_E2E_BASE 时整组跳过，默认 `swift test` 不受影响。跑法：
//
//   GUOKIT_IM_E2E_BASE=http://127.0.0.1:8080 \
//   GUOKIT_IM_E2E_USER_A=u1 GUOKIT_IM_E2E_TOKEN_A=... \
//   GUOKIT_IM_E2E_USER_B=u2 GUOKIT_IM_E2E_TOKEN_B=... \
//   swift test --filter IntegrationTests
//
// 令牌由接入方后端签发（服务端 `POST /api/im/v1/server/users/{user_id}/token`），这里直接拿现成的。
// 撤回、对方已读两项看站点「IM 设置」：没开时对应断言跳过（用 `features()` 判断）。
import XCTest
@testable import GuokitIM

private struct E2EEnv {
    let base: URL
    let userA: String
    let tokenA: String
    let userB: String
    let tokenB: String
}

private func e2eEnv() throws -> E2EEnv {
    let env = ProcessInfo.processInfo.environment
    guard let raw = env["GUOKIT_IM_E2E_BASE"], !raw.isEmpty else {
        throw XCTSkip("没设 GUOKIT_IM_E2E_BASE，跳过真服务器集成测试")
    }
    func need(_ k: String) throws -> String {
        guard let v = env[k], !v.isEmpty else { throw XCTSkip("没设 \(k)") }
        return v
    }
    guard let base = URL(string: raw) else { throw XCTSkip("GUOKIT_IM_E2E_BASE 不是合法地址") }
    return E2EEnv(
        base: base,
        userA: try need("GUOKIT_IM_E2E_USER_A"), tokenA: try need("GUOKIT_IM_E2E_TOKEN_A"),
        userB: try need("GUOKIT_IM_E2E_USER_B"), tokenB: try need("GUOKIT_IM_E2E_TOKEN_B"))
}

private struct E2ETimeout: Error, CustomStringConvertible {
    let what: String
    var description: String { "等待超时：\(what)" }
}

/// 在 `timeout` 秒内等到流里第一个满足条件的元素。流要在触发动作之前取好（只收到取之后的事件）。
private func e2eWait<T: Sendable>(
    _ stream: AsyncStream<T>, _ what: String, timeout: TimeInterval = 10,
    where pred: @escaping @Sendable (T) -> Bool = { _ in true }
) async throws -> T {
    try await withThrowingTaskGroup(of: T?.self) { g in
        g.addTask {
            for await v in stream where pred(v) { return v }
            return nil
        }
        g.addTask {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            return nil
        }
        defer { g.cancelAll() }
        if let first = try await g.next(), let v = first { return v }
        throw E2ETimeout(what: what)
    }
}

/// 轮询直到条件成立（用于没有对应事件、只能查状态的场合）。
private func e2eEventually(
    _ what: String, timeout: TimeInterval = 10, _ check: @escaping @Sendable () async throws -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if try await check() { return }
        try await Task.sleep(nanoseconds: 200_000_000)
    }
    throw E2ETimeout(what: what)
}

/// 包一层默认的 `CentrifugeRealtime`，记下每次收到的断开码，用来核实 3500。
private final class RecordingRealtime: ImRealtime, @unchecked Sendable {
    let inner: CentrifugeRealtime
    private let lock = NSLock()
    private var _codes: [Int] = []
    private var watcher: Task<Void, Never>?

    init(url: String, token: String) {
        inner = CentrifugeRealtime(url: url, token: token)
        let events = inner.events
        watcher = Task { [weak self] in
            for await e in events {
                if case .disconnected(let code, _) = e { self?.record(code) }
            }
        }
    }

    private func record(_ code: Int) {
        lock.lock()
        _codes.append(code)
        lock.unlock()
    }

    var codes: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return _codes
    }

    var events: AsyncStream<ImRealtimeEvent> { inner.events }
    func setToken(_ token: String) { inner.setToken(token) }
    func connect() async throws { try await inner.connect() }
    func disconnect() async { await inner.disconnect() }
    func close() async { await inner.close() }
}

private final class RealtimeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _list: [RecordingRealtime] = []
    func add(_ r: RecordingRealtime) { lock.lock(); _list.append(r); lock.unlock() }
    var codes: [Int] { lock.lock(); defer { lock.unlock() }; return _list.flatMap(\.codes) }
}

/// 1×1 的 PNG（红点）。
private let tinyPNG = Data(base64Encoded:
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==")!

final class IntegrationTests: XCTestCase {
    private var dirs: [URL] = []
    private var instances: [GuokitIM] = []

    override func tearDown() async throws {
        for im in instances { await im.dispose() }
        instances = []
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    private func tempDir() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("guokit-im-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dirs.append(d)
        return d
    }

    /// 默认 SQLite 存储（落在给定目录）+ 默认长连接；`disconnectInBackground` 关掉，测试进程没有前后台。
    private func makeIM(
        _ env: E2EEnv, token: String, dir: URL, realtimeFactory: ImRealtimeFactory? = nil
    ) -> GuokitIM {
        let im = GuokitIM(config: ImConfig(
            baseURL: env.base,
            tokenProvider: { ImToken(token: token, expiresAt: Date().addingTimeInterval(48 * 3600)) },
            store: SqliteImStore(directory: { dir }),
            disconnectInBackground: false,
            realtimeFactory: realtimeFactory))
        instances.append(im)
        return im
    }

    /// 登录并等到 connected。
    private func loginConnected(_ im: GuokitIM, _ user: String) async throws {
        let conn = im.connectionStream
        try await im.login(user)
        if await im.connectionState == .connected { return }
        _ = try await e2eWait(conn, "\(user) 连上") { $0 == .connected }
    }

    private func pair() async throws -> (E2EEnv, GuokitIM, GuokitIM) {
        let env = try e2eEnv()
        let a = makeIM(env, token: env.tokenA, dir: try tempDir())
        let b = makeIM(env, token: env.tokenB, dir: try tempDir())
        try await loginConnected(a, env.userA)
        try await loginConnected(b, env.userB)
        return (env, a, b)
    }

    // 1. Protobuf 握手真能连上 Go centrifuge。
    func testBothConnect() async throws {
        let (env, a, b) = try await pair()
        let stateA = await a.connectionState
        let stateB = await b.connectionState
        XCTAssertEqual(stateA, .connected)
        XCTAssertEqual(stateB, .connected)
        let userA = await a.currentUserId
        XCTAssertEqual(userA, env.userA)
    }

    // 2. 文字：B 实时收到；会话与未读正确；B 标已读后 A 看到对方已读。
    func testTextUnreadAndRead() async throws {
        let (env, a, b) = try await pair()
        let text = "e2e 文字 \(UUID().uuidString.prefix(8))"
        let gotB = b.newMessageStream
        let sent = try await a.sendText(to: env.userB, text: text)
        XCTAssertEqual(sent.status, .sent)
        XCTAssertNotNil(sent.seq)
        let got = try await e2eWait(gotB, "B 收到文字") { $0.content["text"]?.stringValue == text }
        XCTAssertEqual(got.from, env.userA)
        XCTAssertFalse(got.isSelf)
        XCTAssertEqual(got.seq, sent.seq)

        let convId = try XCTUnwrap(got.conversationId)
        try await e2eEventually("B 的会话列表出现 A 且有未读") {
            let list = try await b.conversations()
            guard let c = list.first(where: { $0.id == convId }) else { return false }
            return c.peer.userId == env.userA && c.unread >= 1 && c.lastMessage?.seq == sent.seq
        }
        let totalB = await b.totalUnread
        XCTAssertGreaterThanOrEqual(totalB, 1)

        let features = try await a.features()
        let changedA = a.conversationsChangedStream
        try await b.markRead(convId)
        let convB = try await b.conversations().first { $0.id == convId }
        XCTAssertEqual(convB?.unread, 0)
        if features.readReceipt {
            let seq = sent.seq!
            _ = try await e2eWait(changedA, "A 收到对方已读") { list in
                list.first { $0.id == convId }.flatMap(\.peerReadSeq).map { $0 >= seq } ?? false
            }
            print("[e2e] A 已看到对方已读")
        } else {
            print("[e2e] 站点没开对方已读，跳过已读断言")
        }
    }

    // 3. 图片：B 收到，imageUrl 取到的地址能访问（200）。
    func testImage() async throws {
        let (env, a, b) = try await pair()
        let gotB = b.newMessageStream
        let sent = try await a.sendImage(to: env.userB, data: tinyPNG, filename: "e2e.png")
        XCTAssertEqual(sent.status, .sent, "图片发送失败：\(sent.errorCode ?? "") \(sent.errorMessage ?? "")")
        let got = try await e2eWait(gotB, "B 收到图片") { $0.type == "image" && $0.id == sent.id }
        let raw = try await b.imageUrl(got)
        let url = try XCTUnwrap(raw.flatMap { URL(string: $0, relativeTo: env.base)?.absoluteURL }, "imageUrl 为空")
        let (data, resp) = try await URLSession.shared.data(from: url)
        XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200, "图片地址 \(url) 不可访问")
        XCTAssertFalse(data.isEmpty)
    }

    // 4. 撤回：B 收到 messageUpdated。
    func testRecall() async throws {
        let (env, a, b) = try await pair()
        guard try await a.features().recallMinutes > 0 else {
            throw XCTSkip("站点没开撤回")
        }
        let gotB = b.newMessageStream
        let sent = try await a.sendText(to: env.userB, text: "e2e 待撤回 \(UUID().uuidString.prefix(8))")
        _ = try await e2eWait(gotB, "B 收到待撤回消息") { $0.id == sent.id }
        let updatedB = b.messageUpdatedStream
        try await a.recall(sent)
        let up = try await e2eWait(updatedB, "B 收到撤回") { $0.id == sent.id }
        XCTAssertTrue(up.isRecalled)
        XCTAssertEqual(up.recalledBy, "sender")  // 撤回者角色，不是用户号
    }

    // 5. 坏令牌：最终 disconnected，断开码是 3500（换令牌重连到上限后停）。
    func testBadToken() async throws {
        let env = try e2eEnv()
        let box = RealtimeBox()
        let im = makeIM(env, token: "bad.token", dir: try tempDir()) { url, token in
            let r = RecordingRealtime(url: url, token: token)
            box.add(r)
            return r
        }
        try await im.login(env.userA)
        // 3500 → 换令牌重连（provider 还给坏令牌）→ 3500 …… 到上限（门面 maxAuthRetries = 2，首连 + 2 次重试共 3 个 3500）后停在 disconnected。
        try await e2eEventually("收到 3500 且停在 disconnected", timeout: 20) {
            let codes = box.codes
            let state = await im.connectionState
            return codes.filter { $0 == 3500 }.count > 2 && state == .disconnected
        }
        // 停稳了：再等一会儿不再重连。
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let state = await im.connectionState
        XCTAssertEqual(state, .disconnected)
        print("[e2e] 坏令牌收到的断开码：\(box.codes)")
        XCTAssertTrue(box.codes.allSatisfy { $0 == 3500 }, "断开码：\(box.codes)")
    }

    // 6. 退出再登录（新实例、同一个库），补拉到登出期间的消息。
    func testColdStartCatchUp() async throws {
        let env = try e2eEnv()
        let dirB = try tempDir()
        let a = makeIM(env, token: env.tokenA, dir: try tempDir())
        let b1 = makeIM(env, token: env.tokenB, dir: dirB)
        try await loginConnected(a, env.userA)
        try await loginConnected(b1, env.userB)
        // 先让 B 本地有这个会话，确认是「补拉」而不是首次拉取。
        let gotB = b1.newMessageStream
        let first = try await a.sendText(to: env.userB, text: "e2e 冷启动前 \(UUID().uuidString.prefix(8))")
        let got = try await e2eWait(gotB, "B 收到冷启动前的消息") { $0.id == first.id }
        let convId = try XCTUnwrap(got.conversationId)
        // 打开过聊天页（记下 syncedSeq）：对账只补拉拉过消息的会话，没打开过的等打开时拉最新一页（照 Flutter）。
        _ = try await b1.messages(convId)
        try await b1.logout()
        await b1.dispose()

        let t1 = "e2e 离线 1 \(UUID().uuidString.prefix(8))"
        let t2 = "e2e 离线 2 \(UUID().uuidString.prefix(8))"
        let m1 = try await a.sendText(to: env.userB, text: t1)
        let m2 = try await a.sendText(to: env.userB, text: t2)
        XCTAssertEqual(m1.status, .sent)
        XCTAssertEqual(m2.status, .sent)

        let b2 = makeIM(env, token: env.tokenB, dir: dirB)
        let newB = b2.newMessageStream
        try await loginConnected(b2, env.userB)
        // 对账把补拉到的推成新消息。
        _ = try await e2eWait(newB, "B 补拉到离线第 2 条") { $0.id == m2.id }
        let page = try await b2.messages(convId)
        let texts = page.compactMap { $0.content["text"]?.stringValue }
        XCTAssertTrue(texts.contains(t1), "补拉缺第 1 条：\(texts)")
        XCTAssertTrue(texts.contains(t2), "补拉缺第 2 条：\(texts)")
        let conv = try await b2.conversations().first { $0.id == convId }
        XCTAssertEqual(conv?.lastMessage?.seq, m2.seq)
        XCTAssertGreaterThanOrEqual(conv?.unread ?? 0, 2)
    }
}
