// 对应 Dart：flutter/lib/src/token.dart
// 用户令牌管理：缓存当前令牌，并发换令牌时只调一次 `tokenProvider`。
//
// 与 Dart 的不可直译处：
// - Dart 的在途 `Future` 改用 `Task`；「完成后清空在途标记」用自增序号代替 `identical` 判断。
// - Dart 的 `whenComplete` 回写缓存改成任务体里回到 actor 写：写回发生在等待方拿到结果之前，与 Dart 一致。
// - Dart 门面登出时同步读 `cached`；actor 属性要 await，另给一个锁保护的同步副本 `cachedNow`（门面登出解绑推送用）。
import Foundation

/// 接入方取令牌的回调：从自家后端拿一个 IM 用户令牌。
/// 用户被封或已登出时抛 `ImKickedOutError`，其他错误视为临时失败。
public typealias ImTokenProvider = @Sendable () async throws -> ImToken

/// 令牌管理器。HTTP 层（401）与长连接层（断开码 3500）共用一个实例。
actor TokenManager {
    init(_ provider: @escaping ImTokenProvider) {
        self.provider = provider
    }

    private let provider: ImTokenProvider

    /// 距过期不足这么久就视为过期，主动换新，少吃一次 401。
    static let expiryMargin: TimeInterval = 60

    private var token: ImToken? {
        didSet { mirror.set(token) }
    }

    /// `token` 的同步副本，给不能 await 的地方读。
    private let mirror = TokenMirror()
    private var inflight: Task<ImToken, Error>?
    /// 在途任务的序号：完成时只清掉自己那一个在途标记（对应 Dart 的 `identical(_inflight, created)`）。
    private var inflightSeq = 0

    /// `clear` 时自增，让清理前发出的换新结果不再写回缓存。
    private var generation = 0

    /// 当前缓存的令牌（可能已过期），没有为 nil。只读，不触发获取。
    var cached: ImToken? { token }

    /// 同 `cached`，不用 await（门面登出时同步取缓存令牌另发解绑，中间不能插 await）。
    nonisolated var cachedNow: ImToken? { mirror.get() }

    /// 取可用令牌：有换新在途就等它；缓存为空或快过期就换新；否则直接返回缓存。
    func current() async throws -> String {
        if inflight == nil, let t = token,
           t.expiresAt > Date().addingTimeInterval(Self.expiryMargin) {
            return t.token
        }
        return try await refresh()
    }

    /// 换新令牌。并发调用共享同一个任务，只调一次 provider；完成（成功或失败）后清空在途标记。
    ///
    /// `stale`：调用方刚用过、被服务端判失效的那个令牌。若缓存里已经是别的令牌
    /// （别的请求先一步换过了），直接返回缓存，不再调 provider。
    /// 这样「两个请求同时 401」时，不论第二个 401 是在换新途中还是换新之后到达，都只换一次。
    ///
    /// provider 抛 `ImKickedOutError` 或其他错误时原样上抛，缓存保持为空。
    func refresh(stale: String? = nil) async throws -> String {
        if inflight == nil, let stale = stale, let t = token, t.token != stale {
            return t.token
        }
        let task: Task<ImToken, Error>
        if let f = inflight {
            task = f
        } else {
            token = nil
            let gen = generation
            inflightSeq += 1
            let seq = inflightSeq
            let provider = self.provider
            // 任务继承本 actor 的隔离：任务体要等本方法挂起（await task.value）后才开始跑，届时 inflight 已赋值；
            // 写回缓存在返回结果之前，等待方拿到结果时缓存已更新。
            task = Task {
                do {
                    let nt = try await provider()
                    self.finish(seq: seq, gen: gen, token: nt)
                    return nt
                } catch {
                    self.finish(seq: seq, gen: gen, token: nil)
                    throw error
                }
            }
            inflight = task
        }
        return try await task.value.token
    }

    /// 清掉缓存（登出时调）。在途的换新不会被取消，已在等它的调用方照常拿到结果，
    /// 但结果不再写回缓存。
    func clear() {
        generation += 1
        token = nil
        inflight = nil
    }

    private func finish(seq: Int, gen: Int, token nt: ImToken?) {
        if let nt = nt, gen == generation { token = nt }
        if seq == inflightSeq { inflight = nil }
    }
}

/// 令牌缓存的同步副本。
private final class TokenMirror: @unchecked Sendable {
    private let lock = NSLock()
    private var token: ImToken?

    func set(_ t: ImToken?) {
        lock.lock()
        token = t
        lock.unlock()
    }

    func get() -> ImToken? {
        lock.lock()
        defer { lock.unlock() }
        return token
    }
}
