// 对应 Dart：flutter/lib/src/realtime.dart
//
// 长连接：抽一层 `ImRealtime` 协议，默认实现 `CentrifugeRealtime` 包装 centrifuge-swift 0.11.0，测试注入假实现。
//
// centrifuge-swift 0.11.0 的几个事实（按源码核实）：
// - 固定 Protobuf 子协议（`centrifuge-protobuf`），服务端订阅的消息走 `CentrifugeClientDelegate.onPublication`，
//   data 是字节，内容是 UTF-8 JSON；重连时库自带 offset 恢复。
// - 断开码分两条通道：要重连的码（3000–3499、4000–4499、≥5000、传输层断开）只出现在 `onConnecting`；
//   不重连的码（含 3500 令牌无效、3503 被踢）只出现在 `onDisconnected`。所以 `.disconnected` 恰好等于
//   Dart 的「已断开且不会自动重连」。
// - 3500 不触发 tokenGetter、也不清旧令牌，要手动 `setToken(new)` + `connect()`（与 Dart 相同）。
// - tokenGetter 没有超时，completion 不回会永远挂住，所以这里自己加 15 秒超时。
// - delegate 回调在库内部串行队列上内联执行（不能阻塞），事件结构体不是 Sendable：
//   回调里先拷成我们自己的 Sendable 值，再经 `AsyncStream` 投递出去。
//
// 与 Dart 的不可直译处：
// - Dart 的 sealed class 四个子类（ImRealtimeConnecting / Connected / Disconnected / Publication）
//   改成 `enum ImRealtimeEvent` 的四个 case；
// - Dart 的 broadcast Stream 改成「每次访问 `events` 返回一个新的 AsyncStream」，订阅之前发出的事件收不到（与 broadcast 相同）；
// - Publication 的 `Map<String, dynamic>` 改用 `[String: JSONValue]`；
// - Dart 没接 getToken（令牌全靠工厂入参与 setToken）；这里额外留了可选的 `tokenGetter`，默认不传，行为与 Dart 一致。
@preconcurrency import SwiftCentrifuge
import Foundation

// MARK: - 事件与协议

/// 长连接事件。
public enum ImRealtimeEvent: Sendable, Equatable {
    /// 正在连接 / 正在自动重连。
    case connecting
    /// 已连上（首连与每次重连成功）。
    case connected
    /// 已断开且不会自动重连。`code`：3500 令牌无效、3503 被封或被踢、0 主动断开，其余见 centrifuge。
    case disconnected(code: Int, reason: String)
    /// 一条推送，已解码（`{"event": "message" | "read" | "read_all", …}`）。
    case publication([String: JSONValue])
}

/// 长连接抽象。一个实例对应一次登录，`close()` 后不再使用。
public protocol ImRealtime: AnyObject, Sendable {
    /// 事件流。每次访问返回一个新的流（多处订阅互不影响），只收到访问之后发出的事件；`close()` 时结束。
    var events: AsyncStream<ImRealtimeEvent> { get }

    /// 替换连接令牌，下次 `connect()` 生效。
    func setToken(_ token: String)

    func connect() async throws

    func disconnect() async

    /// 断开并释放资源。
    func close() async
}

/// 由长连接地址与初始令牌创建 `ImRealtime`。
public typealias ImRealtimeFactory = @Sendable (_ url: String, _ token: String) -> any ImRealtime

/// 可选的连接令牌回调（库在令牌过期 109 或状态失效 3014 时调用）。抛 `ImKickedOutError` 视为不再重连。
public typealias ImRealtimeTokenGetter = @Sendable () async throws -> String

/// 由 HTTP 地址推导长连接地址：https → wss、http → ws，路径接 `/api/im/v1/connect/websocket`。
public func imWebSocketURL(_ baseURL: URL) -> String {
    guard var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
        return baseURL.absoluteString
    }
    var path = c.path
    if path.hasSuffix("/") { path.removeLast() }
    c.scheme = c.scheme == "http" ? "ws" : "wss"
    c.path = path + "/api/im/v1/connect/websocket"
    return c.string ?? baseURL.absoluteString
}

// MARK: - centrifuge 实现

/// centrifuge-swift 实现。传输固定 Protobuf，`useNativeWebSocket` 保持默认 false（Starscream 分支，握手不带 Origin）。
public final class CentrifugeRealtime: ImRealtime {
    private let client: CentrifugeClient
    private let proxy: CentrifugeDelegateProxy
    private let broadcaster: ImBroadcaster<ImRealtimeEvent>

    /// - Parameters:
    ///   - url: 长连接地址（见 `imWebSocketURL`），必须是合法 URL。
    ///   - token: 初始连接令牌。
    ///   - tokenGetter: 可选；不传时与 Dart 一致，令牌只经 `setToken` 更新。
    public init(url: String, token: String, tokenGetter: ImRealtimeTokenGetter? = nil) {
        let b = ImBroadcaster<ImRealtimeEvent>()
        broadcaster = b
        proxy = CentrifugeDelegateProxy(sink: b)
        let config = CentrifugeClientConfig(
            token: token,
            tokenGetter: tokenGetter.map { makeCentrifugeTokenGetter($0, timeout: realtimeTokenTimeout) }
        )
        client = CentrifugeClient(endpoint: url, config: config, delegate: proxy)
    }

    /// 默认工厂，对应 Dart 的 `CentrifugeRealtime.new`。
    public static let factory: ImRealtimeFactory = { url, token in CentrifugeRealtime(url: url, token: token) }

    public var events: AsyncStream<ImRealtimeEvent> { broadcaster.stream() }

    public func setToken(_ token: String) { client.setToken(token: token) }

    public func connect() async throws { client.connect() }

    public func disconnect() async { client.disconnect() }

    public func close() async {
        client.disconnect()
        // disconnect 只是入队；等它在库的串行队列上执行完再放手，否则 client 先被释放、
        // 入队的断开块拿不到 self，连接不会正常关闭。send 的回调排在断开块之后，断开后立即以
        // clientDisconnected 回调，借它当队列屏障；最多等 2 秒。
        let c = client
        _ = try? await withTimeout(seconds: 2, timeoutError: CancellationError()) {
            await withCheckedContinuation { (k: CheckedContinuation<Void, Never>) in
                let once = OnceFlag()
                c.send(data: Data()) { _ in if once.claim() { k.resume() } }
            }
        }
        broadcaster.finish()
    }
}

/// 库调 tokenGetter 时最多等多久（照 api 普通请求 15 秒）。
let realtimeTokenTimeout: TimeInterval = 15

/// 把上层的 async 取令牌回调接成 centrifuge 的 completion 回调：加超时，`ImKickedOutError` 映射成
/// `CentrifugeError.unauthorized`（库据此以 code 1 断开、不再重连），其余错误原样交给库（库会退避重试）。
func makeCentrifugeTokenGetter(_ getter: @escaping ImRealtimeTokenGetter, timeout: TimeInterval) -> CentrifugeConnectionTokenGetter {
    return { _, completion in
        let done = UncheckedBox(completion)
        Task {
            do {
                let t = try await withTimeout(
                    seconds: timeout,
                    timeoutError: ImApiError("NETWORK", "获取长连接令牌超时", 0),
                    getter
                )
                done.value(.success(t))
            } catch is ImKickedOutError {
                done.value(.failure(CentrifugeError.unauthorized))
            } catch {
                done.value(.failure(error))
            }
        }
    }
}

// MARK: - 回调拷贝与映射

/// delegate 回调的 Sendable 拷贝：只留下我们用到的字段。
enum CentrifugeRawEvent: Sendable, Equatable {
    case connecting(code: UInt32, reason: String)
    case connected
    case disconnected(code: UInt32, reason: String)
    case publication(Data)
}

/// 回调拷贝 → 对外事件。纯函数。
/// - `onConnecting` 的码（要重连的码）一律成 `.connecting`，码不外露（与 Dart 一致）；
/// - `onDisconnected` 的码（不重连的码，含 3500 / 3503 / 0）原样带出；
/// - 推送 data 不是 JSON 对象的直接丢弃（返回 nil）。
func mapRealtimeEvent(_ raw: CentrifugeRawEvent) -> ImRealtimeEvent? {
    switch raw {
    case .connecting: return .connecting
    case .connected: return .connected
    case .disconnected(let code, let reason): return .disconnected(code: Int(code), reason: reason)
    case .publication(let data):
        return decodePublication(data).map { .publication($0) }
    }
}

/// UTF-8 JSON 字节 → 对象；不是 JSON 对象返回 nil。
func decodePublication(_ data: Data) -> [String: JSONValue]? {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return JSONValue.object(from: obj)
}

/// centrifuge delegate：在库的串行队列上被调用，只做拷贝与投递，不阻塞。
final class CentrifugeDelegateProxy: CentrifugeClientDelegate, Sendable {
    let sink: ImBroadcaster<ImRealtimeEvent>

    init(sink: ImBroadcaster<ImRealtimeEvent>) { self.sink = sink }

    func forward(_ raw: CentrifugeRawEvent) {
        if let e = mapRealtimeEvent(raw) { sink.emit(e) }
    }

    func onConnecting(_ client: CentrifugeClient, _ event: CentrifugeConnectingEvent) {
        forward(.connecting(code: event.code, reason: event.reason))
    }

    func onConnected(_ client: CentrifugeClient, _ event: CentrifugeConnectedEvent) {
        forward(.connected)
    }

    func onDisconnected(_ client: CentrifugeClient, _ event: CentrifugeDisconnectedEvent) {
        forward(.disconnected(code: event.code, reason: event.reason))
    }

    func onPublication(_ client: CentrifugeClient, _ event: CentrifugeServerPublicationEvent) {
        forward(.publication(event.data))
    }
}

// MARK: - 并发小工具

/// 多订阅者广播：每次 `stream()` 返回一个新的 AsyncStream（无界缓冲，yield 不阻塞）；
/// 向下游 yield 时不持锁；`finish()` 后新订阅立即结束、emit 丢弃。
final class ImBroadcaster<Element: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [UInt64: AsyncStream<Element>.Continuation] = [:]
    private var nextID: UInt64 = 0
    private var finished = false

    func stream() -> AsyncStream<Element> {
        AsyncStream { c in
            lock.lock()
            if finished {
                lock.unlock()
                c.finish()
                return
            }
            let id = nextID
            nextID += 1
            continuations[id] = c
            lock.unlock()
            c.onTermination = { [weak self] _ in self?.remove(id) }
        }
    }

    func emit(_ e: Element) {
        lock.lock()
        let cs = finished ? [] : Array(continuations.values)
        lock.unlock()
        for c in cs { c.yield(e) }
    }

    func finish() {
        lock.lock()
        finished = true
        let cs = Array(continuations.values)
        continuations.removeAll()
        lock.unlock()
        for c in cs { c.finish() }
    }

    private func remove(_ id: UInt64) {
        lock.lock()
        continuations[id] = nil
        lock.unlock()
    }
}

/// 只认第一次 claim。
final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// 把非 Sendable 的值（库的 completion 闭包）带进 Task。库自己用 CallOnce 保证 completion 只生效一次。
struct UncheckedBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

/// 给不一定响应取消的 async 操作加超时：先到先得，超时后不等操作结束（结构化的 task group 会等，这里不能用）。
/// 超时后会取消操作所在的 Task，但操作不理会取消也不影响返回。
func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    timeoutError: @autoclosure @escaping @Sendable () -> Error,
    _ operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    let race = TimeoutRace<T>()
    return try await withCheckedThrowingContinuation { k in
        race.start(k)
        let work = Task {
            do { race.finish(.success(try await operation())) } catch { race.finish(.failure(error)) }
        }
        let timer = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
            race.finish(.failure(timeoutError()))
        }
        race.onFinish { work.cancel(); timer.cancel() }
    }
}

private final class TimeoutRace<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var k: CheckedContinuation<T, Error>?
    private var result: Result<T, Error>?
    private var cleanup: (@Sendable () -> Void)?

    func start(_ k: CheckedContinuation<T, Error>) {
        lock.lock()
        self.k = k
        lock.unlock()
    }

    func finish(_ r: Result<T, Error>) {
        lock.lock()
        guard result == nil, let k = k else { lock.unlock(); return }
        result = r
        self.k = nil
        let c = cleanup
        cleanup = nil
        lock.unlock()
        k.resume(with: r)
        c?()
    }

    func onFinish(_ c: @escaping @Sendable () -> Void) {
        lock.lock()
        if result != nil {
            lock.unlock()
            c()
            return
        }
        cleanup = c
        lock.unlock()
    }
}
