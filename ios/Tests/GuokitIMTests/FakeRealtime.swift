// 对应 Dart：flutter/test/fakes.dart 的 FakeRealtime
// 假长连接：connect 立即发 connected；当前令牌在 badTokens 里则发 3500。门面测试复用。
import Foundation
@testable import GuokitIM

final class FakeRealtime: ImRealtime, @unchecked Sendable {
    private let lock = NSLock()
    private let broadcaster = ImBroadcaster<ImRealtimeEvent>()
    private var _tokens: [String]
    private var _badTokens: Set<String> = []
    private var _connects = 0
    private var _disconnects = 0
    private var _closed = false
    private var _closeDelay: TimeInterval = 0

    init(_ token: String) { _tokens = [token] }

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return f()
    }

    var tokens: [String] { locked { _tokens } }
    var badTokens: Set<String> {
        get { locked { _badTokens } }
        set { locked { _badTokens = newValue } }
    }
    var connects: Int { locked { _connects } }
    var disconnects: Int { locked { _disconnects } }
    var closed: Bool { locked { _closed } }
    /// close 时额外等待的秒数。
    var closeDelay: TimeInterval {
        get { locked { _closeDelay } }
        set { locked { _closeDelay = newValue } }
    }

    func emit(_ e: ImRealtimeEvent) { broadcaster.emit(e) }

    var events: AsyncStream<ImRealtimeEvent> { broadcaster.stream() }

    func setToken(_ token: String) { locked { _tokens.append(token) } }

    func connect() async throws {
        let bad: Bool = locked {
            _connects += 1
            return _badTokens.contains(_tokens.last ?? "")
        }
        emit(bad ? .disconnected(code: 3500, reason: "token") : .connected)
    }

    func disconnect() async {
        locked { _disconnects += 1 }
        emit(.disconnected(code: 0, reason: "disconnect"))
    }

    func close() async {
        let delay: TimeInterval = locked {
            _closed = true
            return _closeDelay
        }
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
    }
}
