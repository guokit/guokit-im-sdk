// 对应 Dart：flutter/test/push_test.dart
//
// 离线推送：设备登记与解绑、登出补发、切后台断开、通知参数解析。
// 拦 HTTP 复用 FacadeTests.swift 的 FacadeURLProtocol / FacadeBox / FacadeGate；FakeRealtime 见 FakeRealtime.swift。
//
// 与 Dart 的不可直译处：
// - Dart 的 `pumpEventQueue()` 改成「睡 20ms + 等门面内部任务、在途解绑与同步队列排空」×3（`settle()`）；
//   解绑被闸门挡住的那条用例不能等排空，改成等到状态连上后再睡 50ms。
// - 「未解绑记录」文件放进每条用例自己的临时目录：Dart 测试里取不到应用目录、读写失败被吞掉，
//   每个实例都从空记录开始，这里与之等同，也不写本机真实的 Application Support。
// - Dart 断网用 `http.ClientException`，这里抛 `URLError`。
// - Dart 的 `throwsArgumentError` 改成断言抛 `ImArgumentError`；`AppLifecycleState` 改成内部的 `ImLifecycleState`。
import XCTest
@testable import GuokitIM

private func pushRes(_ data: Any, status: Int = 200, code: Any = 0) -> (Int, Data) {
    (status, try! JSONSerialization.data(withJSONObject: ["code": code, "message": "ok", "data": data]))
}

final class PushTests: XCTestCase {
    typealias Devices = @Sendable (URLRequest) async throws -> (Int, Data)?

    private var im: GuokitIM!
    private var session: URLSession!
    private var dir: STTempDir!
    private var gates: [FacadeGate<Void>] = []
    private let rts = FacadeBox<[FakeRealtime]>([])
    private let calls = FacadeBox<[String]>([])  // "方法 路径 令牌"
    private let devices = FacadeBox<Devices>({ _ in nil })
    private let user = FacadeBox("A")
    private let providerCalls = FacadeBox(0)

    override func setUp() async throws {
        dir = try STTempDir()
        let calls = calls, devices = devices, user = user, providerCalls = providerCalls, rts = rts
        FacadeURLProtocol.handler = { r, _ in
            let path = r.url!.path
            if path.contains("/devices") {
                let tok = String((r.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst(7))
                let sub = path.components(separatedBy: "/v1").last!
                calls.update { $0.append("\(r.httpMethod ?? "GET") \(sub) \(tok)") }
                return try await devices.value(r) ?? pushRes([String: Any]())
            }
            return pushRes(["items": [Any](), "next_cursor": "", "has_more": false])
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [FacadeURLProtocol.self]
        session = URLSession(configuration: cfg)
        let url = dir.url
        im = GuokitIM(
            config: ImConfig(
                baseURL: URL(string: "https://x")!,
                tokenProvider: {
                    providerCalls.update { $0 += 1 }
                    return ImToken(token: "tok-\(user.value)", expiresAt: Date(timeIntervalSince1970: 4_070_908_800))
                },
                store: MemoryImStore(),
                httpClient: session,
                realtimeFactory: { _, t in
                    let rt = FakeRealtime(t)
                    rts.update { $0.append(rt) }
                    return rt
                }
            ),
            pushPendingDirectory: { url })
    }

    override func tearDown() async throws {
        for g in gates { g.open() }
        await im.dispose()
        FacadeURLProtocol.handler = nil
        session.invalidateAndCancel()
        dir.remove()
    }

    private func settle() async {
        for _ in 0..<3 {
            try? await Task.sleep(nanoseconds: 20_000_000)
            await im.idle()
        }
    }

    private func login(_ u: String) async throws {
        user.value = u
        try await im.login(u)
        await settle()
    }

    func testPushPayloadParsesMapAndJSONStringNonImReturnsNil() {
        let p = ImPushPayload.tryParse(["im": "1", "conversation_id": "12", "conv_type": "group", "group_id": "g1"])!
        XCTAssertEqual(p.conversationId, 12)
        XCTAssertEqual(p.type, "group")
        XCTAssertEqual(p.groupId, "g1")
        XCTAssertNil(p.peer)
        let q = ImPushPayload.tryParse(#"{"im":"1","conversation_id":"7","conv_type":"service","peer":"@cs"}"#)!
        XCTAssertEqual(q.conversationId, 7)
        XCTAssertEqual(q.type, "service")
        XCTAssertEqual(q.peer, "@cs")
        let r = ImPushPayload.tryParse([
            "title": "张三",
            "extras": #"{"im":"1","conversation_id":"9","conv_type":"c2c","peer":"u2"}"#,
        ])!
        XCTAssertEqual(r.conversationId, 9)
        XCTAssertEqual(r.peer, "u2")
        XCTAssertNil(ImPushPayload.tryParse(["conversation_id": "7"]))
        XCTAssertNil(ImPushPayload.tryParse(["im": "1"]))
        XCTAssertNil(ImPushPayload.tryParse("不是 JSON"))
    }

    func testRegisterBeforeLoginAutoRegistersOnConnectLogoutUnbindsWithCachedTokenNoProvider() async throws {
        await facadeThrows(ImArgumentError.self) {
            try await self.im.registerPushDevice(deviceId: "d1", platform: "web")
        }
        try await im.registerPushDevice(deviceId: "d1", platform: "android")
        XCTAssertTrue(calls.value.isEmpty, "没登录只记不发")
        try await login("A")
        XCTAssertEqual(calls.value, ["POST /devices tok-A"])
        let before = providerCalls.value
        try await im.logout()
        await settle()
        XCTAssertEqual(calls.value.last, "DELETE /devices/d1 tok-A")
        XCTAssertEqual(providerCalls.value, before)
    }

    func testAUnbindInFlightDoesNotAffectBLoginBRegistersAfter() async throws {
        try await im.registerPushDevice(deviceId: "d1", platform: "ios")
        try await login("A")
        let gate = FacadeGate<Void>()
        gates.append(gate)
        devices.value = { r in
            if r.httpMethod == "DELETE" { await gate.wait() }
            return nil
        }
        try await im.logout()
        user.value = "B"
        try await im.login("B")
        await facadeWaitUntil { await self.im.connectionState == .connected }
        try? await Task.sleep(nanoseconds: 50_000_000)
        let uid = await im.currentUserId
        let state = await im.connectionState
        XCTAssertEqual(uid, "B")
        XCTAssertEqual(state, .connected)
        XCTAssertEqual(calls.value.filter { $0.hasPrefix("POST") }.count, 1, "B 的登记要等 A 的解绑回来")
        gate.open()
        await settle()
        XCTAssertEqual(Array(calls.value.dropFirst()), ["DELETE /devices/d1 tok-A", "POST /devices tok-B"])
    }

    func testUnbindNotSentRetriedWithOldTokenBeforeNextRegisterOld401Dropped() async throws {
        try await im.registerPushDevice(deviceId: "d1", platform: "android")
        try await login("A")
        devices.value = { r in
            if r.httpMethod == "DELETE" { throw URLError(.notConnectedToInternet) }
            return nil
        }
        try await im.logout()
        await settle()
        devices.value = { r in
            r.httpMethod == "DELETE" ? pushRes([String: Any](), status: 401, code: "IM_TOKEN_INVALID") : nil
        }
        calls.value = []
        try await login("A")
        XCTAssertEqual(calls.value, ["DELETE /devices/d1 tok-A", "POST /devices tok-A"])
        // 401 已丢弃：再登出、登入不会重复补发同一条
        devices.value = { _ in nil }
        try await im.logout()
        await settle()
        calls.value = []
        try await login("A")
        XCTAssertEqual(calls.value, ["POST /devices tok-A"])
    }

    func testKickedSessionLogoutDoesNotUnbindUnregisterStopsAutoRegister() async throws {
        try await im.registerPushDevice(deviceId: "d1", platform: "android")
        try await login("A")
        rts.value.last!.emit(.disconnected(code: 3503, reason: "kicked"))
        await settle()
        try await im.logout()
        await settle()
        XCTAssertEqual(calls.value, ["POST /devices tok-A"])

        try await login("A")
        try await im.unregisterPushDevice()
        XCTAssertEqual(calls.value.last, "DELETE /devices/d1 tok-A")
        calls.value = []
        try await im.logout()
        try await login("A")
        XCTAssertTrue(calls.value.isEmpty)
    }

    func testBackgroundDisconnectsForegroundReconnectsLoginInBackgroundDoesNotConnect() async throws {
        try await login("A")
        XCTAssertEqual(rts.value.count, 1)
        let rt = rts.value[0]
        let connects = rt.connects
        await im.debugLifecycle(.paused)
        await settle()
        XCTAssertEqual(rt.disconnects, 1)
        var state = await im.connectionState
        XCTAssertEqual(state, .disconnected)
        try await im.login("A")
        XCTAssertEqual(rt.connects, connects, "在后台不重连")
        await im.debugLifecycle(.resumed)
        await settle()
        XCTAssertEqual(rt.connects, connects + 1)
        state = await im.connectionState
        XCTAssertEqual(state, .connected)
    }
}
