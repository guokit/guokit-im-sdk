// 对应 Dart：flutter/lib/src/session_store.dart
//
// 一次登录看到的存储：登出后任何读写都抛 `ImStateError.loggedOut`，换号后旧账号的迟到结果写不进新账号的库。
//
// 只包一层，不改 `ImStore` 接口：底层存储跨登录共用，各实现都在调用那一刻就取定当前用户的库，
// 所以调用前核一次就够。
//
// 与 Dart 的不可直译处：Dart 的 `bool _closed` 在单线程里直接读写；这里用锁保护，`invalidate()` 保持同步，
// 门面登出时可以不 await 就作废。
import Foundation

final class SessionStore: ImStore, @unchecked Sendable {
    private let inner: any ImStore
    private let lock = NSLock()
    private var closed = false

    init(_ inner: any ImStore) {
        self.inner = inner
    }

    /// 登出时调，只作废这一层，底层由门面关。
    func invalidate() {
        lock.lock()
        closed = true
        lock.unlock()
    }

    private func s() throws -> any ImStore {
        lock.lock()
        defer { lock.unlock() }
        if closed { throw ImStateError.loggedOut }
        return inner
    }

    var userId: String? {
        get async throws { try await s().userId }
    }

    // 打开、关闭、删库归门面管。
    func open(_ userId: String) async throws { throw ImStateError("SessionStore 不支持 open") }
    func close() async throws { throw ImStateError("SessionStore 不支持 close") }
    func deleteAll(_ userId: String) async throws { throw ImStateError("SessionStore 不支持 deleteAll") }

    func upsertConversations(_ list: [ImConversation]) async throws {
        try await s().upsertConversations(list)
    }
    func getConversation(_ conversationId: Int) async throws -> ImConversation? {
        try await s().getConversation(conversationId)
    }
    func conversationByPeer(_ peerId: String) async throws -> ImConversation? {
        try await s().conversationByPeer(peerId)
    }
    func conversationByGroup(_ groupId: String) async throws -> ImConversation? {
        try await s().conversationByGroup(groupId)
    }
    func listConversations() async throws -> [ImConversation] {
        try await s().listConversations()
    }
    func setReadSeq(_ conversationId: Int, readSeq: Int, readCseq: Int?) async throws -> ImConversation? {
        try await s().setReadSeq(conversationId, readSeq: readSeq, readCseq: readCseq)
    }
    func markAllRead() async throws { try await s().markAllRead() }
    func totalUnread() async throws -> Int { try await s().totalUnread() }
    func clearMessages(_ conversationId: Int, clearSeq: Int) async throws {
        try await s().clearMessages(conversationId, clearSeq: clearSeq)
    }
    func deleteConversation(_ conversationId: Int) async throws {
        try await s().deleteConversation(conversationId)
    }
    func changesCursor() async throws -> String? { try await s().changesCursor() }
    func setChangesCursor(_ cursor: String) async throws { try await s().setChangesCursor(cursor) }
    func recallsCursor() async throws -> String? { try await s().recallsCursor() }
    func setRecallsCursor(_ cursor: String) async throws { try await s().setRecallsCursor(cursor) }
    func setPeerReadSeq(_ conversationId: Int, peerReadSeq: Int) async throws -> ImConversation? {
        try await s().setPeerReadSeq(conversationId, peerReadSeq: peerReadSeq)
    }
    func syncedSeq(_ conversationId: Int) async throws -> Int { try await s().syncedSeq(conversationId) }
    func setSyncedSeq(_ conversationId: Int, seq: Int) async throws -> Int {
        try await s().setSyncedSeq(conversationId, seq: seq)
    }

    func upsertMessage(_ message: ImMessage) async throws -> ImUpsertResult {
        try await s().upsertMessage(message)
    }
    func upsertMessages(_ messages: [ImMessage]) async throws -> [ImUpsertResult] {
        try await s().upsertMessages(messages)
    }
    func getMessageById(_ id: Int) async throws -> ImMessage? { try await s().getMessageById(id) }
    func getMessageByClientMsgId(_ from: String, clientMsgId: String) async throws -> ImMessage? {
        try await s().getMessageByClientMsgId(from, clientMsgId: clientMsgId)
    }
    func messages(_ conversationId: Int, beforeSeq: Int?, limit: Int) async throws -> [ImMessage] {
        try await s().messages(conversationId, beforeSeq: beforeSeq, limit: limit)
    }
    func messagesAfter(_ conversationId: Int, afterSeq: Int, limit: Int) async throws -> [ImMessage] {
        try await s().messagesAfter(conversationId, afterSeq: afterSeq, limit: limit)
    }
    func maxLocalSeq(_ conversationId: Int) async throws -> Int { try await s().maxLocalSeq(conversationId) }
    func isContiguous(_ conversationId: Int, fromSeq: Int, toSeq: Int) async throws -> Bool {
        try await s().isContiguous(conversationId, fromSeq: fromSeq, toSeq: toSeq)
    }
    func unconfirmedMessages(_ peerId: String) async throws -> [ImMessage] {
        try await s().unconfirmedMessages(peerId)
    }
    func unconfirmedGroupMessages(_ groupId: String) async throws -> [ImMessage] {
        try await s().unconfirmedGroupMessages(groupId)
    }
}
