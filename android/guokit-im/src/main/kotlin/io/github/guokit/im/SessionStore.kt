// 对应 Dart：flutter/lib/src/session_store.dart；iOS：SessionStore.swift
//
// 一次登录看到的存储：登出后任何读写都抛 [ImStateError.loggedOut]，换号后旧账号的迟到结果写不进新账号的库。
//
// 只包一层，不改 [ImStore] 接口：底层存储跨登录共用，各实现都在调用那一刻就取定当前用户的库，
// 所以调用前核一次就够。
//
// 与 Dart 的不可直译处：Dart 的 `bool _closed` 在单线程里直接读写；这里用 @Volatile，
// `invalidate()` 保持同步，门面登出时不必挂起就能作废。Dart 的 `UnsupportedError` 改成 [ImStateError]。
package io.github.guokit.im

internal class SessionStore(private val inner: ImStore) : ImStore {
    @Volatile
    private var closed = false

    /** 登出时调，只作废这一层，底层由门面关。 */
    fun invalidate() {
        closed = true
    }

    private val s: ImStore
        get() {
            if (closed) throw ImStateError.loggedOut
            return inner
        }

    override val userId: String? get() = s.userId

    // 打开、关闭、删库归门面管。
    override suspend fun open(userId: String): Unit = throw ImStateError("SessionStore 不支持 open")

    override suspend fun close(): Unit = throw ImStateError("SessionStore 不支持 close")

    override suspend fun deleteAll(userId: String): Unit = throw ImStateError("SessionStore 不支持 deleteAll")

    override suspend fun upsertConversations(list: List<ImConversation>): Unit = s.upsertConversations(list)

    override suspend fun getConversation(conversationId: Long): ImConversation? = s.getConversation(conversationId)

    override suspend fun conversationByPeer(peerId: String): ImConversation? = s.conversationByPeer(peerId)

    override suspend fun conversationByGroup(groupId: String): ImConversation? = s.conversationByGroup(groupId)

    override suspend fun listConversations(): List<ImConversation> = s.listConversations()

    override suspend fun setReadSeq(conversationId: Long, readSeq: Long, readCseq: Long?): ImConversation? =
        s.setReadSeq(conversationId, readSeq, readCseq)

    override suspend fun markAllRead(): Unit = s.markAllRead()

    override suspend fun totalUnread(): Long = s.totalUnread()

    override suspend fun clearMessages(conversationId: Long, clearSeq: Long): Unit =
        s.clearMessages(conversationId, clearSeq)

    override suspend fun deleteConversation(conversationId: Long): Unit = s.deleteConversation(conversationId)

    override suspend fun changesCursor(): String? = s.changesCursor()

    override suspend fun setChangesCursor(cursor: String): Unit = s.setChangesCursor(cursor)

    override suspend fun recallsCursor(): String? = s.recallsCursor()

    override suspend fun setRecallsCursor(cursor: String): Unit = s.setRecallsCursor(cursor)

    override suspend fun setPeerReadSeq(conversationId: Long, peerReadSeq: Long): ImConversation? =
        s.setPeerReadSeq(conversationId, peerReadSeq)

    override suspend fun syncedSeq(conversationId: Long): Long = s.syncedSeq(conversationId)

    override suspend fun setSyncedSeq(conversationId: Long, seq: Long): Long = s.setSyncedSeq(conversationId, seq)

    override suspend fun upsertMessage(message: ImMessage): ImUpsertResult = s.upsertMessage(message)

    override suspend fun upsertMessages(messages: List<ImMessage>): List<ImUpsertResult> = s.upsertMessages(messages)

    override suspend fun getMessageById(id: Long): ImMessage? = s.getMessageById(id)

    override suspend fun getMessageByClientMsgId(from: String, clientMsgId: String): ImMessage? =
        s.getMessageByClientMsgId(from, clientMsgId)

    override suspend fun messages(conversationId: Long, beforeSeq: Long?, limit: Int): List<ImMessage> =
        s.messages(conversationId, beforeSeq, limit)

    override suspend fun messagesAfter(conversationId: Long, afterSeq: Long, limit: Int): List<ImMessage> =
        s.messagesAfter(conversationId, afterSeq, limit)

    override suspend fun maxLocalSeq(conversationId: Long): Long = s.maxLocalSeq(conversationId)

    override suspend fun isContiguous(conversationId: Long, fromSeq: Long, toSeq: Long): Boolean =
        s.isContiguous(conversationId, fromSeq, toSeq)

    override suspend fun unconfirmedMessages(peerId: String): List<ImMessage> = s.unconfirmedMessages(peerId)

    override suspend fun unconfirmedGroupMessages(groupId: String): List<ImMessage> =
        s.unconfirmedGroupMessages(groupId)
}
