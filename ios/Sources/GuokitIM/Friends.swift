// 对应 Dart：flutter/lib/src/friends.dart
//
// 好友缓存，只放内存（不进 `ImStore`：它是可注入的公开抽象，加方法会破坏接入方实现）。
// 离线冷启动为空，连上后补齐。懒加载：本次登录调用过 `friends()` 之后，才在连上时全量重拉；
// 对账单独排队、失败不影响会话（旧服务端没有 `/friends`）。
//
// 与 Dart 的不可直译处（对外行为一致）：
// - Dart 的 `_tail` Future 链改成 `Task` 链（同 Sync.swift）：入队在锁内同步完成，`reconcile()` / `apply` 不用 await
//   就已排好顺序；返回的 `Task` 可 `await .value` 等它跑完，任务失败不抛（只有被踢走 `onKickedOut`）。
// - Dart 单线程直接读写 `_map` / `used` / `_closed`；这里门面同步读快照、对账任务在别的线程写，用锁保护。
// - 回调改成 `async`：门面是 actor，要进 actor 才能核会话、发事件。
// - 快照按 userId 的 UTF-16 码元升序（Dart `String.compareTo` 的口径）。
import Foundation

final class FriendBook: @unchecked Sendable {
    init(
        api: ImApi,
        store: SessionStore,
        onFriends: @escaping @Sendable ([ImFriend]) async -> Void,
        onConversations: @escaping @Sendable () async -> Void,
        onKickedOut: @escaping @Sendable () async -> Void
    ) {
        self.api = api
        self.store = store
        self.onFriends = onFriends
        self.onConversations = onConversations
        self.onKickedOut = onKickedOut
    }

    let api: ImApi
    let store: SessionStore

    /// 好友快照变了（按 userId 升序）。
    let onFriends: @Sendable ([ImFriend]) async -> Void

    /// 会话的 peer.remark 被回写了。
    let onConversations: @Sendable () async -> Void
    let onKickedOut: @Sendable () async -> Void

    /// 对账每页条数：3000 人上限，最多 6 个请求。
    static let pageSize = 500

    private static let done = Task<Void, Never> {}

    private let lock = NSLock()
    private var map: [String: ImFriend] = [:]
    private var _used = false
    private var closed = false
    private var tail: Task<Void, Never> = FriendBook.done
    private var pending: Task<Void, Never>?

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return f()
    }

    /// 本次登录调用过 `friends()`。
    var used: Bool {
        get { locked { _used } }
        set { locked { _used = newValue } }
    }

    private var isClosed: Bool { locked { closed } }

    /// 等队列排空（测试用）。
    func idle() async {
        await locked { tail }.value
    }

    func close() { locked { closed = true } }

    func snapshot() -> [ImFriend] {
        locked { Self.sorted(map) }
    }

    func get(_ userId: String) -> ImFriend? {
        locked { map[userId] }
    }

    private static func sorted(_ m: [String: ImFriend]) -> [ImFriend] {
        m.values.sorted { $0.userId.utf16.lexicographicallyPrecedes($1.userId.utf16) }
    }

    /// 全量重拉并整份覆盖；队列里已有一次还没开始的就复用。
    @discardableResult
    func reconcile() -> Task<Void, Never> {
        locked {
            if let p = pending { return p }
            // 任务开头要拿锁清 pending，拿到锁时下面这行已经赋值，不会清早。
            let t = enqueueLocked { [self] in
                locked { pending = nil }
                var next: [String: ImFriend] = [:]
                var cursor: String?
                repeat {
                    let page = try await api.friends(cursor: cursor, limit: Self.pageSize)
                    for f in page.items { next[f.userId] = f }
                    cursor = page.nextCursor
                } while cursor != nil
                let r: (snap: [ImFriend], remarks: [String: String])? = locked {
                    if closed { return nil }
                    var remarks: [String: String] = [:]
                    for id in map.keys { remarks[id] = "" }
                    for f in next.values { remarks[f.userId] = f.remark }
                    map = next
                    return (Self.sorted(next), remarks)
                }
                guard let r else { return }
                await onFriends(r.snap)
                if try await setRemarks(r.remarks) { await onConversations() }
            }
            pending = t
            return t
        }
    }

    /// friend_changed 推送，或本设备写接口的结果。进同一队列，不与对账交错。
    @discardableResult
    func apply(_ action: String, _ f: ImFriend) -> Task<Void, Never> {
        locked {
            enqueueLocked { [self] in
                let snap: [ImFriend]? = locked {
                    if closed { return nil }
                    if action == "removed" {
                        map[f.userId] = nil
                    } else {
                        map[f.userId] = f
                    }
                    return Self.sorted(map)
                }
                guard let snap else { return }
                await onFriends(snap)
                if try await setRemarks([f.userId: action == "removed" ? "" : f.remark]) { await onConversations() }
            }
        }
    }

    /// 按对方回写会话备注（userId → 备注）：会话对账翻完首轮后不再重拉后面的页，不回写就会过期。
    /// 只用 ImStore 已有的方法（列出会话 + 写回），不给接入方的存储实现加接口。
    private func setRemarks(_ remarks: [String: String]) async throws -> Bool {
        if remarks.isEmpty { return false }
        var changed: [ImConversation] = []
        for c in try await store.listConversations() {
            if let r = remarks[c.peer.userId], c.peer.remark != r {
                changed.append(c.copyWith(peer: c.peer.copyWith(remark: r)))
            }
        }
        if changed.isEmpty { return false }
        try await store.upsertConversations(changed)
        return true
    }

    /// 调用方须持锁。
    private func enqueueLocked(_ job: @escaping @Sendable () async throws -> Void) -> Task<Void, Never> {
        let prev = tail
        let t = Task { [self] in
            await prev.value
            if isClosed { return }
            do {
                try await job()
            } catch {
                if !isClosed && error is ImKickedOutError { await onKickedOut() }
            }
        }
        tail = t
        return t
    }
}
