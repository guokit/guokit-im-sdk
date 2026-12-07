// 对应 Dart：flutter/lib/src/store_memory.dart
//
// 内存存储：进程退出即丢，登录后从服务端重拉。Flutter 里给 Web 用；iOS 上默认用 SQLite，
// 这个实现留给接入方注入（不想落盘、或测试）。
//
// 同一个实例内按用户分开保存，切换账号再切回来数据仍在；`deleteAll` 删掉该用户那份。
//
// 与 Dart 的不可直译处：
// - Dart 是普通类，这里是 actor（ImStore 要求 Sendable）；方法都是同步的 actor 方法，满足协议的 async 要求。
// - Dart 的 Map 保持插入顺序、Swift 的 Dictionary 不保持；用到顺序的地方（未确认消息按 local_id、
//   列表排序）都显式排序，其余按 id / 群号查找唯一命中，不受影响。
import Foundation

/// 一个用户的数据。引用类型，与 Dart 的 `_Data` 一样被原地修改；只在 MemoryImStore 内使用。
private final class MemData {
    var conversations: [Int: ImConversation] = [:]
    var synced: [Int: Int] = [:]
    var changesCursor: String?
    var recallsCursor: String?

    /// local_id → 消息，local_id 自增，即插入顺序。
    var messages: [Int: ImMessage] = [:]
    var byId: [Int: Int] = [:]
    var byCid: [String: Int] = [:]
    var nextLocalId = 1

    func removeMessages(_ test: (ImMessage) -> Bool) {
        let ids = messages.filter { test($0.value) }.map(\.key)
        for l in ids {
            let m = messages.removeValue(forKey: l)!
            if let id = m.id { byId.removeValue(forKey: id) }
            byCid.removeValue(forKey: cidKey(m.from, m.clientMsgId))
        }
    }
}

private func cidKey(_ from: String, _ cid: String) -> String { "\(from)\u{0}\(cid)" }

/// 只在内存里的 `ImStore`，进程退出即丢。
public actor MemoryImStore: ImStore {
    private var users: [String: MemData] = [:]
    private var currentUser: String?

    public init() {}

    public var userId: String? { currentUser }

    private func data() throws -> MemData {
        guard let u = currentUser else { throw ImStateError.notOpen }
        return users[u]!
    }

    public func open(_ userId: String) {
        if currentUser == userId { return }
        currentUser = userId
        let d: MemData
        if let existing = users[userId] {
            d = existing
        } else {
            d = MemData()
            users[userId] = d
        }
        // 切走前还在发的（登出后发送结果不再落库）：改成失败才能重发
        for (k, m) in d.messages where m.status == .sending {
            d.messages[k] = m.copyWith(
                status: .failed, errorCode: .some(interruptedCode), errorMessage: .some(interruptedMessage))
        }
    }

    public func close() { currentUser = nil }

    public func deleteAll(_ userId: String) {
        if currentUser == userId { currentUser = nil }
        users.removeValue(forKey: userId)
    }

    // MARK: 会话

    public func upsertConversations(_ list: [ImConversation]) throws {
        let d = try data()
        for c in list {
            d.conversations[c.id] = mergeConversation(d.conversations[c.id], c)
        }
    }

    public func getConversation(_ conversationId: Int) throws -> ImConversation? {
        try data().conversations[conversationId]
    }

    public func conversationByPeer(_ peerId: String) throws -> ImConversation? {
        if peerId.isEmpty { return nil }
        return try data().conversations.values.first { $0.group == nil && $0.peer.userId == peerId }
    }

    public func conversationByGroup(_ groupId: String) throws -> ImConversation? {
        let g = groupId.lowercased()
        return try data().conversations.values.first { $0.group?.groupId.lowercased() == g }
    }

    public func listConversations() throws -> [ImConversation] {
        try data().conversations.values.sorted { a, b in
            let pa = a.pinnedAt, pb = b.pinnedAt
            if (pa == nil) != (pb == nil) { return pa != nil }
            if let pa, let pb, pa != pb { return pa > pb }
            if a.lastMsgAt != b.lastMsgAt { return a.lastMsgAt > b.lastMsgAt }
            return a.id > b.id
        }
    }

    public func setReadSeq(_ conversationId: Int, readSeq: Int, readCseq: Int?) throws -> ImConversation? {
        let d = try data()
        guard let c = d.conversations[conversationId] else { return nil }
        let cur = c.readCseq
        let n = c.copyWith(
            readSeq: max(c.readSeq, readSeq),
            readCseq: .some(readCseq.map { max(cur ?? $0, $0) } ?? cur))
        d.conversations[conversationId] = n
        return n
    }

    public func markAllRead() throws {
        let d = try data()
        for (k, c) in d.conversations {
            d.conversations[k] = c.copyWith(
                readSeq: max(c.readSeq, c.maxSeq),
                readCseq: .some(c.maxCseq.map { max(c.readCseq ?? $0, $0) } ?? c.readCseq))
        }
    }

    public func totalUnread() throws -> Int {
        try data().conversations.values.reduce(0) { s, c in c.muted ? s : s + c.unread }
    }

    public func clearMessages(_ conversationId: Int, clearSeq: Int) throws {
        let d = try data()
        guard let c = d.conversations[conversationId], clearSeq > c.clearSeq else { return }
        var at: ImMessage?
        for m in d.messages.values {
            if m.conversationId == conversationId, let s = m.seq, s <= clearSeq, m.cseq != nil,
               at == nil || s > at!.seq! {
                at = m
            }
        }
        d.conversations[conversationId] = clearedConversation(c, clearSeq, cseqAtClear: at?.cseq)
        d.removeMessages { m in
            m.conversationId == conversationId && m.seq != nil && m.seq! <= clearSeq
        }
        let synced = d.synced[conversationId] ?? 0
        _ = try setSyncedSeq(conversationId, seq: max(synced, clearSeq))
    }

    public func deleteConversation(_ conversationId: Int) throws {
        let d = try data()
        let c = d.conversations.removeValue(forKey: conversationId)
        let group = c?.group?.groupId.lowercased()
        let peer = c?.peer.userId
        d.synced.removeValue(forKey: conversationId)
        d.removeMessages { m in
            if m.conversationId == conversationId { return true }
            guard m.seq == nil && m.isSelf else { return false }
            if let group { return m.groupId?.lowercased() == group }
            return m.groupId == nil && peer != nil && !peer!.isEmpty && m.to == peer
        }
    }

    public func changesCursor() throws -> String? { try data().changesCursor }

    public func setChangesCursor(_ cursor: String) throws { try data().changesCursor = cursor }

    public func recallsCursor() throws -> String? { try data().recallsCursor }

    public func setRecallsCursor(_ cursor: String) throws { try data().recallsCursor = cursor }

    public func setPeerReadSeq(_ conversationId: Int, peerReadSeq: Int) throws -> ImConversation? {
        let d = try data()
        guard let c = d.conversations[conversationId], peerReadSeq > (c.peerReadSeq ?? -1) else {
            return d.conversations[conversationId]
        }
        let n = c.copyWith(peerReadSeq: peerReadSeq)
        d.conversations[conversationId] = n
        return n
    }

    public func syncedSeq(_ conversationId: Int) throws -> Int {
        try data().synced[conversationId] ?? 0
    }

    public func setSyncedSeq(_ conversationId: Int, seq: Int) throws -> Int {
        let d = try data()
        if d.conversations[conversationId] == nil { return 0 }
        let seqs = d.messages.values
            .compactMap { m -> Int? in m.conversationId == conversationId && m.seq != nil && m.seq! > seq ? m.seq : nil }
            .sorted()
        let s = advanceSynced(seq, seqs)
        d.synced[conversationId] = s
        return s
    }

    // MARK: 消息

    public func upsertMessage(_ message: ImMessage) throws -> ImUpsertResult {
        let d = try data()
        var localId = message.id.flatMap { d.byId[$0] }
        localId = localId ?? d.byCid[cidKey(message.from, message.clientMsgId)]
        let inserted = localId == nil
        let merged = inserted ? message : mergeMessage(d.messages[localId!]!, message)
        if isConfirmed(merged), merged.seq! <= (d.conversations[merged.conversationId!]?.clearSeq ?? 0) {
            d.removeMessages { $0.from == merged.from && $0.clientMsgId == merged.clientMsgId }
            return ImUpsertResult(message: merged, inserted: false)
        }
        let lid: Int
        if let localId {
            lid = localId
        } else {
            lid = d.nextLocalId
            d.nextLocalId += 1
        }

        d.messages[lid] = merged
        d.byCid[cidKey(merged.from, merged.clientMsgId)] = lid
        if let id = merged.id { d.byId[id] = lid }

        if isConfirmed(merged) {
            let convId = merged.conversationId!
            if let bumped = bumpConversation(d.conversations[convId], merged) {
                d.conversations[convId] = bumped
            }
            let synced = d.synced[convId] ?? 0
            if synced > 0 && merged.seq == synced + 1 {
                _ = try setSyncedSeq(convId, seq: synced)
            }
        }
        return ImUpsertResult(message: merged, inserted: inserted)
    }

    public func upsertMessages(_ messages: [ImMessage]) throws -> [ImUpsertResult] {
        try messages.map { try upsertMessage($0) }
    }

    public func getMessageById(_ id: Int) throws -> ImMessage? {
        let d = try data()
        return d.byId[id].flatMap { d.messages[$0] }
    }

    public func getMessageByClientMsgId(_ from: String, clientMsgId: String) throws -> ImMessage? {
        let d = try data()
        return d.byCid[cidKey(from, clientMsgId)].flatMap { d.messages[$0] }
    }

    private func confirmedIn(_ conversationId: Int) throws -> [ImMessage] {
        try data().messages.values.filter { $0.conversationId == conversationId && $0.seq != nil }
    }

    public func messages(_ conversationId: Int, beforeSeq: Int?, limit: Int) throws -> [ImMessage] {
        let list = try confirmedIn(conversationId)
            .filter { beforeSeq == nil || $0.seq! < beforeSeq! }
            .sorted { $0.seq! < $1.seq! }
        return list.count <= limit ? list : Array(list.suffix(limit))
    }

    public func messagesAfter(_ conversationId: Int, afterSeq: Int, limit: Int) throws -> [ImMessage] {
        Array(try confirmedIn(conversationId)
            .filter { $0.seq! > afterSeq }
            .sorted { $0.seq! < $1.seq! }
            .prefix(limit))
    }

    public func maxLocalSeq(_ conversationId: Int) throws -> Int {
        try confirmedIn(conversationId).reduce(0) { max($0, $1.seq!) }
    }

    public func isContiguous(_ conversationId: Int, fromSeq: Int, toSeq: Int) throws -> Bool {
        if fromSeq > toSeq { return true }
        let have = Set(try confirmedIn(conversationId).compactMap { m -> Int? in
            m.seq! >= fromSeq && m.seq! <= toSeq ? m.seq! : nil
        })
        return have.count == toSeq - fromSeq + 1
    }

    public func unconfirmedMessages(_ peerId: String) throws -> [ImMessage] {
        let d = try data()
        return d.messages.keys.sorted().compactMap { k in
            let m = d.messages[k]!
            return m.seq == nil && m.isSelf && m.groupId == nil && m.to == peerId ? m : nil
        }
    }

    public func unconfirmedGroupMessages(_ groupId: String) throws -> [ImMessage] {
        let d = try data()
        let g = groupId.lowercased()
        return d.messages.keys.sorted().compactMap { k in
            let m = d.messages[k]!
            return m.seq == nil && m.isSelf && m.groupId?.lowercased() == g ? m : nil
        }
    }
}
