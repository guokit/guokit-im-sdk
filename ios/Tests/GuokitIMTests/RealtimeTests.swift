// 对应 Dart：flutter/lib/src/realtime.dart（Dart 侧无单独测试，这里测映射、getter 超时与回调拷贝）。
import XCTest
@preconcurrency import SwiftCentrifuge
@testable import GuokitIM

/// 从流里取前 n 个事件，最多等 2 秒。
private func take(_ n: Int, from s: AsyncStream<ImRealtimeEvent>) async throws -> [ImRealtimeEvent] {
    try await withTimeout(seconds: 2, timeoutError: ImApiError("TIMEOUT", "等事件超时", 0)) {
        var out: [ImRealtimeEvent] = []
        for await e in s {
            out.append(e)
            if out.count == n { break }
        }
        return out
    }
}

final class RealtimeTests: XCTestCase {
    // MARK: 断开码映射

    func testMapConnectingHidesCode() {
        // 要重连的码只在 onConnecting 出现，一律成 connecting。
        for code: UInt32 in [0, 1, 2, 3000, 3499, 4000, 5000] {
            XCTAssertEqual(mapRealtimeEvent(.connecting(code: code, reason: "x")), .connecting)
        }
        XCTAssertEqual(mapRealtimeEvent(.connected), .connected)
    }

    func testMapDisconnectedKeepsCodeAndReason() {
        XCTAssertEqual(mapRealtimeEvent(.disconnected(code: 3500, reason: "invalid token")),
                       .disconnected(code: 3500, reason: "invalid token"))
        XCTAssertEqual(mapRealtimeEvent(.disconnected(code: 3503, reason: "force disconnect")),
                       .disconnected(code: 3503, reason: "force disconnect"))
        XCTAssertEqual(mapRealtimeEvent(.disconnected(code: 0, reason: "disconnect called")),
                       .disconnected(code: 0, reason: "disconnect called"))
    }

    func testMapPublication() {
        let ok = Data(#"{"event":"message","data":{"id":12,"text":"你好"}}"#.utf8)
        XCTAssertEqual(mapRealtimeEvent(.publication(ok)),
                       .publication(["event": "message", "data": ["id": 12, "text": "你好"]]))
        // 解析不了或不是对象的推送丢弃。
        XCTAssertNil(mapRealtimeEvent(.publication(Data("not json".utf8))))
        XCTAssertNil(mapRealtimeEvent(.publication(Data("[1,2]".utf8))))
    }

    func testWebSocketURL() {
        XCTAssertEqual(imWebSocketURL(URL(string: "https://im.example.com")!),
                       "wss://im.example.com/api/im/v1/connect/websocket")
        XCTAssertEqual(imWebSocketURL(URL(string: "http://127.0.0.1:8080/base/")!),
                       "ws://127.0.0.1:8080/base/api/im/v1/connect/websocket")
    }

    // MARK: 回调拷贝

    func testDelegateCopiesCallbacksIntoStream() async throws {
        let b = ImBroadcaster<ImRealtimeEvent>()
        let proxy = CentrifugeDelegateProxy(sink: b)
        // 不 connect，只拿来当回调参数。
        let client = CentrifugeClient(endpoint: "ws://127.0.0.1:9/x", config: CentrifugeClientConfig())
        let s = b.stream()
        proxy.onConnecting(client, CentrifugeConnectingEvent(code: 1, reason: "transport closed"))
        proxy.onConnected(client, CentrifugeConnectedEvent(client: "c1"))
        proxy.onPublication(client, CentrifugeServerPublicationEvent(
            channel: "im:u1", data: Data("bad".utf8), offset: 1, tags: [:]))
        proxy.onPublication(client, CentrifugeServerPublicationEvent(
            channel: "im:u1", data: Data(#"{"event":"read"}"#.utf8), offset: 2, tags: [:]))
        proxy.onDisconnected(client, CentrifugeDisconnectedEvent(code: 3500, reason: "invalid token"))
        let got = try await take(4, from: s)
        XCTAssertEqual(got, [
            .connecting,
            .connected,
            .publication(["event": "read"]),
            .disconnected(code: 3500, reason: "invalid token"),
        ])
    }

    func testBroadcasterMultiSubscriberAndFinish() async throws {
        let b = ImBroadcaster<ImRealtimeEvent>()
        let s1 = b.stream(), s2 = b.stream()
        b.emit(.connected)
        b.finish()
        b.emit(.connecting) // 结束后丢弃
        var a1: [ImRealtimeEvent] = [], a2: [ImRealtimeEvent] = []
        for await e in s1 { a1.append(e) }
        for await e in s2 { a2.append(e) }
        XCTAssertEqual(a1, [.connected])
        XCTAssertEqual(a2, [.connected])
        var late = 0
        for await _ in b.stream() { late += 1 }
        XCTAssertEqual(late, 0)
    }

    func testCloseFinishesEventsWithoutConnecting() async {
        let rt = CentrifugeRealtime(url: "ws://127.0.0.1:9/x", token: "t")
        let s = rt.events
        await rt.close()
        var n = 0
        for await _ in s { n += 1 }
        XCTAssertEqual(n, 0)
    }

    // MARK: getter 超时

    private func callGetter(_ g: CentrifugeConnectionTokenGetter) async -> Result<String, Error> {
        await withCheckedContinuation { k in
            let once = OnceFlag()
            g(CentrifugeConnectionTokenEvent()) { r in if once.claim() { k.resume(returning: r) } }
        }
    }

    func testGetterSuccess() async {
        let g = makeCentrifugeTokenGetter({ "t2" }, timeout: 1)
        let r = await callGetter(g)
        XCTAssertEqual(try? r.get(), "t2")
    }

    func testGetterTimesOutEvenIfGetterIgnoresCancellation() async {
        // 一个永不返回、也不理会取消的 getter：没有超时的话 completion 永远不回。
        let hang = Hang()
        let g = makeCentrifugeTokenGetter({ await hang.wait(); return "late" }, timeout: 0.1)
        let start = Date()
        let r = await callGetter(g)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
        guard case .failure(let e) = r, let api = e as? ImApiError else {
            return XCTFail("应超时失败，实际 \(r)")
        }
        XCTAssertTrue(api.isNetwork)
        hang.release()
    }

    func testGetterKickedOutMapsToUnauthorized() async {
        let g = makeCentrifugeTokenGetter({ throw ImKickedOutError() }, timeout: 1)
        guard case .failure(let e) = await callGetter(g), case CentrifugeError.unauthorized = e else {
            return XCTFail("应映射为 CentrifugeError.unauthorized")
        }
    }

    func testGetterOtherErrorPassesThrough() async {
        let g = makeCentrifugeTokenGetter({ throw ImApiError("IM_INTERNAL", "x", 500) }, timeout: 1)
        guard case .failure(let e) = await callGetter(g), let api = e as? ImApiError else {
            return XCTFail("应原样上抛")
        }
        XCTAssertEqual(api.code, "IM_INTERNAL")
    }

    // MARK: 假实现

    func testFakeRealtime() async throws {
        let rt = FakeRealtime("t1")
        rt.badTokens = ["t1"]
        let s = rt.events
        try await rt.connect()
        rt.setToken("t2")
        try await rt.connect()
        await rt.disconnect()
        let got = try await take(3, from: s)
        XCTAssertEqual(got, [.disconnected(code: 3500, reason: "token"), .connected, .disconnected(code: 0, reason: "disconnect")])
        XCTAssertEqual(rt.tokens, ["t1", "t2"])
        XCTAssertEqual(rt.connects, 2)
        XCTAssertEqual(rt.disconnects, 1)
        await rt.close()
        XCTAssertTrue(rt.closed)
    }
}

/// 不理会取消的挂起点，测试结束时手动放行，避免泄漏 continuation。
private final class Hang: @unchecked Sendable {
    private let lock = NSLock()
    private var k: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            lock.lock()
            if released { lock.unlock(); c.resume(); return }
            k = c
            lock.unlock()
        }
    }
    func release() {
        lock.lock()
        released = true
        let c = k
        k = nil
        lock.unlock()
        c?.resume()
    }
}
