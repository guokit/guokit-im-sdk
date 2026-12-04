// 对应 Dart：flutter/lib/src/sync.dart
//
// 对账、推送处理、补拉（spec §3.4）。
//
// 对账与推送处理都进同一个串行队列，避免并发补拉交错；单个任务失败只交给 `onError`，不影响后续任务。
// 一个实例对应一次登录，登出时 `close()`，队列里剩下的任务直接跳过。
//
// 与 Dart 的不可直译处（对外行为一致）：
// - Dart 的 `_tail` Future 链改成 `Task` 链：每个任务先等前一个结束再跑。入队在锁内同步完成，
//   所以 `reconcile()` / `applyRecall` / `applySettings` 不用 await 就已排好顺序；返回的 `Task` 可 `await .value`
//   等它跑完（对应 Dart 返回的 Future），任务失败不抛（与 Dart 一样只走 `onError`）。
// - Dart 单线程直接读写 `_closed` / `_pendingReconcile` / `_deletedSeq`；这里 `ingest` / `pullAfter`
//   还会被门面与发送层在队列外并发调用，这些状态用锁保护，`close()` 保持同步。
// - 回调全部改成 `async`：门面是 actor，回调要进 actor 才能改状态、发事件；在这里 await 回调，
//   事件顺序与 Dart 同步回调一致。
// - `handlePush` 改成 `async`：`typing` 与好友推送不进队列，直接 await 回调后返回；其余推送入队后立即返回
//   （不等任务跑完）。门面按收到的顺序逐条 await 调它，入队顺序即推送顺序。
//   `typing` 推送字段缺失时 Dart 会同步抛给门面、由门面吞掉，这里直接忽略。
// - Dart 的 `as num` / `as Map` 强转失败抛 TypeError；这里抛 `ImParseError`，同样只走 `onError`。
// - Dart 的 `Duration ttl` 改成秒（`TimeInterval`），与 Models.swift 约定一致。
import Foundation

final class ImSync: @unchecked Sendable {
    init(
        api: ImApi,
        store: any ImStore,
        me: String,
        onNewMessage: @escaping @Sendable (ImMessage) async -> Void,
        onMessageUpdated: @escaping @Sendable (ImMessage) async -> Void,
        onChanged: @escaping @Sendable () async -> Void,
        onError: @escaping @Sendable (Error) async -> Void,
        onTyping: @escaping @Sendable (_ conversationId: Int, _ from: String, _ ttl: TimeInterval) async -> Void,
        onFriendPush: (@Sendable ([String: JSONValue]) async -> Void)? = nil,
        onGroupTip: (@Sendable (ImMessage) async -> Void)? = nil
    ) {
        self.api = api
        self.store = store
        self.me = me
        self.onNewMessage = onNewMessage
        self.onMessageUpdated = onMessageUpdated
        self.onChanged = onChanged
        self.onError = onError
        self.onTyping = onTyping
        self.onFriendPush = onFriendPush
        self.onGroupTip = onGroupTip
    }

    let api: ImApi
    let store: any ImStore

    /// 当前登录用户。
    let me: String

    /// 新入库的消息（推送、对账补拉、跳号补拉入库的；翻历史、已撤回的不算）。
    let onNewMessage: @Sendable (ImMessage) async -> Void

    /// 本设备未确认（sending / failed）的消息被服务端版本合并成 sent；消息变成已撤回（不分本人与对方）。
    let onMessageUpdated: @Sendable (ImMessage) async -> Void

    /// 会话或未读有变化，门面据此推快照与总未读。
    let onChanged: @Sendable () async -> Void

    /// 队列任务失败（门面只关心 `ImKickedOutError`，其余忽略）。
    let onError: @Sendable (Error) async -> Void

    /// 收到「正在输入」。不进队列：对账在跑时也要立刻显示。ttl 单位秒。
    let onTyping: @Sendable (Int, String, TimeInterval) async -> Void

    /// friend_request / friend_changed / friend_groups_changed，由门面交给好友缓存。与会话无关，不进队列。
    let onFriendPush: (@Sendable ([String: JSONValue]) async -> Void)?

    /// 新入库的群变动消息（`group_tip`），已按它更新过本地会话的群信息。
    let onGroupTip: (@Sendable (ImMessage) async -> Void)?

    private static let friendEvents: Set<String> = ["friend_request", "friend_changed", "friend_groups_changed"]

    /// 补拉一页的条数（服务端上限 100）。
    static let pullLimit = 100

    private static let done = Task<Void, Never> {}

    private let lock = NSLock()
    private var closed = false
    private var tail: Task<Void, Never> = ImSync.done
    private var pendingReconcile: Task<Void, Never>?

    /// 本次登录期间删除过的会话 → 删除时的 clearSeq。会话行已经没了，
    /// 靠它挡住删除前发出、删除后才返回的拉消息结果，否则旧消息会把会话又建出来。
    private var deletedSeq: [Int: Int] = [:]

    private func locked<T>(_ f: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return f()
    }

    private var isClosed: Bool { locked { closed } }

    /// 等队列排空（测试用）：等调用这一刻排在最后的任务。
    func idle() async {
        await locked { tail }.value
    }

    func close() { locked { closed = true } }

    /// 调用方须持锁。
    private func enqueueLocked(_ job: @escaping @Sendable () async throws -> Void) -> Task<Void, Never> {
        let prev = tail
        let t = Task { [self] in
            await prev.value
            if isClosed { return }
            do {
                try await job()
            } catch {
                if !isClosed { await onError(error) }
            }
        }
        tail = t
        return t
    }

    @discardableResult
    private func enqueue(_ job: @escaping @Sendable () async throws -> Void) -> Task<Void, Never> {
        locked { enqueueLocked(job) }
    }

    /// 排一次对账。队列里已有一次还没开始的对账时复用它，不重复排。
    @discardableResult
    func reconcile() -> Task<Void, Never> {
        locked {
            if let p = pendingReconcile { return p }
            // 任务开头要拿锁清 pendingReconcile，拿到锁时下面这行已经赋值，不会清早。
            let t = enqueueLocked { [self] in
                locked { pendingReconcile = nil }
                try await doReconcile()
            }
            pendingReconcile = t
            return t
        }
    }

    /// 排一条推送（长连接 publication 解码后的对象）。`typing` 与好友推送直接回调，其余入队后立即返回。
    @discardableResult
    func handlePush(_ ev: [String: JSONValue]) async -> Task<Void, Never> {
        let event = ev["event"]?.stringValue
        if event == "typing" {
            if !isClosed, let id = ev["conversation_id"]?.intValue, let from = ev["from"]?.stringValue {
                await onTyping(id, from, TimeInterval(ev["expires_in"]?.intValue ?? 6))
            }
            return Self.done
        }
        if let e = event, Self.friendEvents.contains(e) {
            if !isClosed { await onFriendPush?(ev) }
            return Self.done
        }
        return enqueue { [self] in try await push(ev) }
    }

    /// 排一次撤回应用（本设备撤回接口返回后调）。进队列，不与在途的对账交错。
    @discardableResult
    func applyRecall(_ message: ImRawMap) -> Task<Void, Never> {
        enqueue { [self] in
            try await ingest(try SJ.int(message, "conversation_id"), [message], notify: false)
            await onChanged()
        }
    }

    /// 排一次会话设置应用（本设备的置顶 / 免打扰 / 清空 / 删除接口返回后调）。进队列，不与补拉交错。
    @discardableResult
    func applySettings(_ settings: ImRawMap) -> Task<Void, Never> {
        enqueue { [self] in
            try await applySettingsNow(settings)
            await onChanged()
        }
    }

    private func doReconcile() async throws {
        // 1. 翻会话列表；一整页的 maxSeq 都不超过本地记录时停止翻页。
        var cursor: String?
        repeat {
            let page = try await api.conversations(cursor: cursor, limit: 50)
            var advanced = false
            for c in page.items {
                let local = try await store.getConversation(c.id)
                if local == nil || c.maxSeq > local!.maxSeq { advanced = true }
            }
            try await upsertPage(page.items)
            if !advanced { break }
            cursor = page.nextCursor
        } while cursor != nil

        // 2. 补齐离线期间别的设备改的会话设置。会话列表只含可见会话，且不一定翻到底，
        // 「已删除」只能从这里知道。旧版服务端没有这个接口，失败不影响下面的补拉，下次对账再补。
        try await tolerate { try await self.pullChanges() }

        // 3. 补齐离线期间的撤回。撤回不产生新 seq，补拉拿不到。旧版服务端没有这个接口，同样容错。
        try await tolerate { try await self.pullRecalls() }

        // 4. 只补拉拉过消息（syncedSeq > 0）且落后的会话；从没拉过的等打开时由 messages() 拉最新一页。
        for c in try await store.listConversations() {
            let synced = try await store.syncedSeq(c.id)
            if synced > 0 && synced < c.maxSeq {
                try await pullAfter(c.id, synced, notify: true)
            }
        }
        await onChanged()
    }

    /// 写入会话列表的一页。`clearSeq` 变大的会话先清掉旧消息再写会话行。
    private func upsertPage(_ items: [ImConversation]) async throws {
        for c in items where c.clearSeq > 0 {
            try await store.clearMessages(c.id, clearSeq: c.clearSeq)
        }
        try await store.upsertConversations(items)
    }

    private func pullChanges() async throws {
        var cursor = try await store.changesCursor()
        while true {
            let r = try await api.conversationChanges(cursor: cursor, limit: 200)
            if isClosed { return } // 已登出，库可能已换成别的用户的，游标不能写进去
            for s in r.items {
                try await applySettingsNow(s)
            }
            cursor = r.nextCursor
            if r.nextCursor.isEmpty { return }
            try await store.setChangesCursor(r.nextCursor)
            if !r.hasMore { return }
        }
    }

    /// 只更新本地已有的消息与会话预览，不插入：新装机第一次会拿到全部历史撤回，
    /// 本地没有的拉到时自然是撤回后的形态。
    private func pullRecalls() async throws {
        var cursor = try await store.recallsCursor()
        while true {
            let r = try await api.recalls(cursor: cursor, limit: 200)
            if isClosed { return }
            for it in r.items {
                let id = try SJ.int(it, "conversation_id")
                let message = try SJ.map(it, "message")
                if try await store.getMessageById(try SJ.int(it, "message_id")) != nil {
                    try await ingest(id, [message], notify: false)
                    continue
                }
                guard let conv = try await store.getConversation(id),
                    let last = conv.lastMessage, last.type != "recalled"
                else { continue }
                if try last.seq == SJ.int(it, "seq") {
                    let m = try ImMessage.fromServer(JSONValue.anyObject(message), me: me)
                    try await store.upsertConversations([
                        conv.copyWith(
                            lastMessage: .some(
                                ImMessagePreview(
                                    seq: last.seq, from: last.from, type: m.type,
                                    preview: previewOf(m), createdAt: last.createdAt)))
                    ])
                }
            }
            cursor = r.nextCursor
            if r.nextCursor.isEmpty { return }
            try await store.setRecallsCursor(r.nextCursor)
            if !r.hasMore { return }
        }
    }

    /// 用一份会话设置（写接口返回、`conversation_changed` 推送、增量补齐）覆盖本地，可重复应用。
    private func applySettingsNow(_ s: ImRawMap) async throws {
        let id = try SJ.int(s, "conversation_id")
        let clearSeq = try SJ.int(s, "clear_seq")
        let local = try await store.getConversation(id)
        // 删除时 clearSeq 就是当时的最大 seq。本地已有更新的消息，说明会话在删除后又因新消息出现、
        // 这份设置是旧的（如接口返回晚于新消息推送），只清空、不删会话。
        if s["visible"] == .bool(false) && (local == nil || local!.maxSeq <= clearSeq) {
            locked { deletedSeq[id] = max(deletedSeq[id] ?? 0, clearSeq) }
            try await store.deleteConversation(id)
            return
        }
        // 本地还没有的会话由会话列表带出来（列表项自带这些字段）。
        if local == nil { return }
        try await store.clearMessages(id, clearSeq: clearSeq)
        let pinnedAt = try SJ.strOpt(s, "pinned_at")
        let muted = try SJ.bool(s, "muted")
        guard let cur = try await store.getConversation(id) else {
            throw ImParseError("会话 \(id) 已不存在")
        }
        try await store.upsertConversations([
            cur.copyWith(pinnedAt: .some(try pinnedAt.map(parseCst)), muted: muted)
        ])
    }

    private func push(_ ev: [String: JSONValue]) async throws {
        switch ev["event"]?.stringValue {
        case "message":
            let convId = try SJ.int(ev, "conversation_id")
            let seq = try SJ.int(ev, "seq")
            if try await store.getConversation(convId) == nil {
                // 本地没有：新会话，或删除后又来新消息的会话。列表首页是「全部置顶 + 最新一页非置顶」，
                // 刚有消息的会话必在其中，拉一次拿 peer。请求失败时退回占位会话：
                // 昵称头像为空、免打扰未知，下次对账补全。
                try await tolerate {
                    let page = try await self.api.conversations()
                    try await self.upsertPage(page.items)
                }
            }
            let synced = try await store.syncedSeq(convId)
            if synced > 0 && seq > synced + 1 {
                // 跳号：先补中间段。失败也照样入库这条，断档留给下次对账。
                try await tolerate { try await self.pullAfter(convId, synced, notify: true) }
            }
            try await ingest(convId, [try SJ.map(ev, "message")], notify: true)
        case "read":
            _ = try await store.setReadSeq(
                try SJ.int(ev, "conversation_id"),
                readSeq: try SJ.int(ev, "read_seq"),
                readCseq: try SJ.intOpt(ev, "read_cseq")) // 老服务端没有
        case "read_all":
            try await store.markAllRead()
        case "message_recalled":
            let convId = try SJ.int(ev, "conversation_id")
            // 本地没有这个会话（从没聊过，或已删除）就忽略：入库会建占位会话，让已删的会话复活。
            if try await store.getConversation(convId) == nil { return }
            try await ingest(convId, [try SJ.map(ev, "message")], notify: false)
        case "peer_read":
            _ = try await store.setPeerReadSeq(
                try SJ.int(ev, "conversation_id"), peerReadSeq: try SJ.int(ev, "peer_read_seq"))
        case "conversation_changed":
            // 每次都带完整设置，不必按 action 推算：清空看 clear_seq，删除看 visible。
            try await applySettingsNow(try SJ.map(ev, "conversation"))
        default:
            return
        }
        await onChanged()
    }

    /// 吞掉除 `ImKickedOutError` 以外的异常。
    private func tolerate(_ f: () async throws -> Void) async throws {
        do {
            try await f()
        } catch let e as ImKickedOutError {
            throw e
        } catch {}
    }

    /// 按 `after_seq` 补拉到追平（has_more 循环）。不进队列，门面 `messages()` 也直接调。
    func pullAfter(_ conversationId: Int, _ afterSeq: Int, notify: Bool) async throws {
        var cursor = afterSeq
        while true {
            let r = try await api.messages(conversationId, afterSeq: cursor, limit: Self.pullLimit)
            if r.items.isEmpty { return }
            try await ingest(conversationId, r.items, notify: notify)
            if !r.hasMore { return }
            cursor = try SJ.int(r.items[r.items.count - 1], "seq")
        }
    }

    /// 把服务端消息对象转模型并入库。`notify` 为 true 时新插入的发 `onNewMessage`；
    /// 不论 `notify`，本设备未确认的消息被合并成 sent、本地消息变成已撤回时发 `onMessageUpdated`。
    /// 离线期间「发了又撤」的新插入不发 `onNewMessage`（App 不该弹新消息提醒），改发 `onMessageUpdated`。
    /// 清空 / 删除范围内的消息丢弃（清空的由存储层按 `clearSeq` 挡，删除的会话行已没了，在这里挡）。
    func ingest(_ conversationId: Int, _ raw: [ImRawMap], notify: Bool) async throws {
        let conv = try await store.getConversation(conversationId)
        let floor = locked { deletedSeq[conversationId] ?? 0 }
        var msgs: [ImMessage] = []
        for j in raw {
            if try SJ.int(j, "seq") > floor {
                msgs.append(try ImMessage.fromServer(JSONValue.anyObject(j), me: me, peerId: conv?.peer.userId))
            }
        }
        var prev: [Int: ImMessageStatus] = [:]
        var unchanged = Set<Int>()
        for i in msgs.indices {
            if msgs[i].isRecalled, let id = msgs[i].id {
                var p = try await store.getMessageById(id)
                if p == nil { p = try await store.getMessageByClientMsgId(msgs[i].from, clientMsgId: msgs[i].clientMsgId) }
                // 本地没有（含已被清空、入不了库的）也不算变化，否则清空后的聊天页会冒出一条「已撤回」。
                if p == nil || p!.isRecalled { unchanged.insert(i) }
            }
            if !msgs[i].isSelf { continue }
            if let p = try await store.getMessageByClientMsgId(me, clientMsgId: msgs[i].clientMsgId) {
                prev[i] = p.status
            }
        }
        let results = try await store.upsertMessages(msgs)
        if isClosed { return }
        for (i, r) in results.enumerated() {
            if msgs[i].isRecalled {
                // 增量与推送会重复给，只在真的变成撤回时发。
                let changed = r.inserted ? notify : !unchanged.contains(i)
                if changed && r.message.isRecalled { await onMessageUpdated(r.message) }
            } else if r.inserted {
                // 翻历史拉到的旧变动不算：会话列表里的群信息已是最新，再套一遍会把状态改回去
                if notify && r.message.type == "group_tip" {
                    try await applyGroupTip(conversationId, r.message)
                }
                if notify { await onNewMessage(r.message) }
            } else if let p = prev[i], p != .sent {
                await onMessageUpdated(r.message)
            }
        }
    }

    /// 按新到的群变动消息就地更新本地会话的群信息，再通知门面。只改按顺序重放也不会错的字段（我的角色、是否已退、群名头像）；
    /// 人数不在本地加减（补拉的变动可能早于列表快照，会重复算），等下次会话列表同步，要精确值调 `group()`。
    private func applyGroupTip(_ conversationId: Int, _ m: ImMessage) async throws {
        if let c = try await store.getConversation(conversationId), let g = c.group {
            let t = m.content
            let targets = (t["targets"]?.arrayValue ?? []).map(SJ.dartString)
            let me_ = me.lowercased()
            let mine = targets.contains { $0.lowercased() == me_ }
            var next = g
            switch t["action"]?.stringValue {
            case "join":
                if mine { next = g.copyWith(quit: false) }
            case "quit", "kick":
                if mine { next = g.copyWith(role: 0, quit: true) }
            case "dismiss":
                next = g.copyWith(memberCount: 0, role: 0, quit: true)
            case "role":
                if mine { next = g.copyWith(role: t["role"] == .number(1) ? 1 : 0) }
            case "transfer":
                next = g.copyWith(role: mine ? 2 : (g.role == 2 ? 0 : g.role))
            case "update":
                if let f = t["fields"]?.objectValue {
                    next = g.copyWith(name: f["name"]?.stringValue, avatarUrl: f["avatar_url"]?.stringValue)
                }
            default:
                break
            }
            try await store.upsertConversations([c.copyWith(group: .some(next))])
        }
        await onGroupTip?(m)
    }
}

/// 读推送 / 接口原始对象的字段，对应 Dart 的 `as` 强转：类型不对就抛 `ImParseError`。
private enum SJ {
    static func fail(_ key: String, _ want: String) -> ImParseError { ImParseError("字段 \(key) 应为 \(want)") }

    /// `(m[k] as num).toInt()`
    static func int(_ m: ImRawMap, _ k: String) throws -> Int {
        guard let n = m[k]?.intValue else { throw fail(k, "number") }
        return n
    }

    /// `(m[k] as num?)?.toInt()`
    static func intOpt(_ m: ImRawMap, _ k: String) throws -> Int? {
        switch m[k] {
        case nil, .null?: return nil
        case let v?:
            guard let n = v.intValue else { throw fail(k, "number") }
            return n
        }
    }

    /// `m[k] as String?`
    static func strOpt(_ m: ImRawMap, _ k: String) throws -> String? {
        switch m[k] {
        case nil, .null?: return nil
        case .string(let s)?: return s
        default: throw fail(k, "string")
        }
    }

    /// `m[k] as bool`
    static func bool(_ m: ImRawMap, _ k: String) throws -> Bool {
        guard case .bool(let b)? = m[k] else { throw fail(k, "bool") }
        return b
    }

    /// `m[k] as Map`
    static func map(_ m: ImRawMap, _ k: String) throws -> ImRawMap {
        guard case .object(let o)? = m[k] else { throw fail(k, "object") }
        return o
    }

    /// Dart 字符串插值 `'$u'`：群变动 targets 里是用户 id，实际只会是字符串或整数。
    static func dartString(_ v: JSONValue) -> String {
        switch v {
        case .null: return "null"
        case .string(let s): return s
        case .bool(let b): return b ? "true" : "false"
        case .number(let d):
            if d == d.rounded(), abs(d) < 9.0e15 { return String(Int(d)) }
            return String(d)
        case .array, .object: return "\(v.toAny())"
        }
    }
}
