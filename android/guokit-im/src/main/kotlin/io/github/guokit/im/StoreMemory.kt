// 对应 Dart：flutter/lib/src/store_memory.dart；iOS：StoreMemory.swift
//
// 内存存储：进程退出即丢，登录后从服务端重拉。Flutter 里给 Web 用；Android 上默认用 SQLite，
// 这个实现留给接入方注入（不想落盘、或测试）。
//
// 同一个实例内按用户分开保存，切换账号再切回来数据仍在；`deleteAll` 删掉该用户那份。
//
// 与 Dart 的不可直译处：
// - Dart 单线程；这里所有读写都在一把 Mutex 里（对应 Swift 的 actor）。Mutex 不可重入，
//   所以 Dart 里方法互调（clearMessages → setSyncedSeq、upsertMessages → upsertMessage）改调不加锁的内部函数。
// - Map 用 LinkedHashMap（Kotlin 默认），保持插入顺序，与 Dart 一致。
package io.github.guokit.im

import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

private class MemData {
    val conversations = LinkedHashMap<Long, ImConversation>()
    val synced = HashMap<Long, Long>()
    var changesCursor: String? = null
    var recallsCursor: String? = null

    /** local_id → 消息，local_id 自增，即插入顺序。 */
    val messages = LinkedHashMap<Long, ImMessage>()
    val byId = HashMap<Long, Long>()
    val byCid = HashMap<String, Long>()
    var nextLocalId = 1L

    fun removeMessages(test: (ImMessage) -> Boolean) {
        val ids = messages.entries.filter { test(it.value) }.map { it.key }
        for (l in ids) {
            val m = messages.remove(l)!!
            m.id?.let { byId.remove(it) }
            byCid.remove(cidKey(m.from, m.clientMsgId))
        }
    }
}

private fun cidKey(from: String, cid: String): String = "$from\u0000$cid"

/** 只在内存的 [ImStore]。 */
public class MemoryImStore : ImStore {
    private val users = HashMap<String, MemData>()
    private val mutex = Mutex()

    @Volatile
    private var currentUser: String? = null

    override val userId: String? get() = currentUser

    private fun d(): MemData {
        val u = currentUser ?: throw ImStateError.notOpen
        return users[u]!!
    }

    private suspend fun <T> locked(block: () -> T): T = mutex.withLock { block() }

    override suspend fun open(userId: String): Unit = locked {
        if (currentUser == userId) return@locked
        currentUser = userId
        val d = users.getOrPut(userId) { MemData() }
        // 切走前还在发的（登出后发送结果不再落库）：改成失败才能重发
        for (e in d.messages.entries.toList()) {
            if (e.value.status == ImMessageStatus.SENDING) {
                d.messages[e.key] = e.value.copy(
                    status = ImMessageStatus.FAILED,
                    errorCode = interruptedCode,
                    errorMessage = interruptedMessage,
                )
            }
        }
    }

    override suspend fun close(): Unit = locked { currentUser = null }

    override suspend fun deleteAll(userId: String): Unit = locked {
        if (currentUser == userId) currentUser = null
        users.remove(userId)
    }

    // ---------------- 会话 ----------------

    override suspend fun upsertConversations(list: List<ImConversation>): Unit = locked {
        val d = d()
        for (c in list) {
            d.conversations[c.id] = mergeConversation(d.conversations[c.id], c)
        }
    }

    override suspend fun getConversation(conversationId: Long): ImConversation? = locked {
        d().conversations[conversationId]
    }

    override suspend fun conversationByPeer(peerId: String): ImConversation? = locked {
        if (peerId.isEmpty()) return@locked null
        d().conversations.values.firstOrNull { it.group == null && it.peer.userId == peerId }
    }

    override suspend fun conversationByGroup(groupId: String): ImConversation? = locked {
        val g = groupId.lowercase()
        d().conversations.values.firstOrNull { it.group?.groupId?.lowercase() == g }
    }

    override suspend fun listConversations(): List<ImConversation> = locked {
        d().conversations.values.sortedWith { a, b ->
            val pa = a.pinnedAt
            val pb = b.pinnedAt
            if ((pa == null) != (pb == null)) return@sortedWith if (pa == null) 1 else -1
            val p = if (pa == null) 0 else pb!!.compareTo(pa)
            if (p != 0) return@sortedWith p
            val t = b.lastMsgAt.compareTo(a.lastMsgAt)
            if (t != 0) t else b.id.compareTo(a.id)
        }
    }

    override suspend fun setReadSeq(conversationId: Long, readSeq: Long, readCseq: Long?): ImConversation? = locked {
        val d = d()
        val c = d.conversations[conversationId] ?: return@locked null
        val cur = c.readCseq
        val n = c.copy(
            readSeq = maxOf(c.readSeq, readSeq),
            readCseq = if (readCseq == null) cur else maxOf(cur ?: readCseq, readCseq),
        )
        d.conversations[conversationId] = n
        n
    }

    override suspend fun markAllRead(): Unit = locked {
        val d = d()
        for (e in d.conversations.entries) {
            val c = e.value
            val mc = c.maxCseq
            e.setValue(
                c.copy(
                    readSeq = maxOf(c.readSeq, c.maxSeq),
                    readCseq = if (mc == null) c.readCseq else maxOf(c.readCseq ?: mc, mc),
                ),
            )
        }
    }

    override suspend fun totalUnread(): Long = locked {
        d().conversations.values.fold(0L) { s, c -> if (c.muted) s else s + c.unread }
    }

    override suspend fun clearMessages(conversationId: Long, clearSeq: Long): Unit = locked {
        val d = d()
        val c = d.conversations[conversationId]
        if (c == null || clearSeq <= c.clearSeq) return@locked
        var at: ImMessage? = null
        for (m in d.messages.values) {
            val seq = m.seq
            if (m.conversationId == conversationId && seq != null && seq <= clearSeq && m.cseq != null &&
                (at == null || seq > at.seq!!)
            ) {
                at = m
            }
        }
        d.conversations[conversationId] = clearedConversation(c, clearSeq, cseqAtClear = at?.cseq)
        d.removeMessages { m ->
            val seq = m.seq
            m.conversationId == conversationId && seq != null && seq <= clearSeq
        }
        val synced = d.synced[conversationId] ?: 0L
        setSynced(d, conversationId, maxOf(synced, clearSeq))
    }

    override suspend fun deleteConversation(conversationId: Long): Unit = locked {
        val d = d()
        val c = d.conversations.remove(conversationId)
        val group = c?.group?.groupId?.lowercase()
        val peer = c?.peer?.userId
        d.synced.remove(conversationId)
        d.removeMessages { m ->
            m.conversationId == conversationId ||
                (
                    m.seq == null && m.isSelf &&
                        if (group != null) {
                            m.groupId?.lowercase() == group
                        } else {
                            m.groupId == null && !peer.isNullOrEmpty() && m.to == peer
                        }
                    )
        }
    }

    override suspend fun changesCursor(): String? = locked { d().changesCursor }

    override suspend fun setChangesCursor(cursor: String): Unit = locked { d().changesCursor = cursor }

    override suspend fun recallsCursor(): String? = locked { d().recallsCursor }

    override suspend fun setRecallsCursor(cursor: String): Unit = locked { d().recallsCursor = cursor }

    override suspend fun setPeerReadSeq(conversationId: Long, peerReadSeq: Long): ImConversation? = locked {
        val d = d()
        val c = d.conversations[conversationId]
        if (c == null || peerReadSeq <= (c.peerReadSeq ?: -1)) return@locked c
        val n = c.copy(peerReadSeq = peerReadSeq)
        d.conversations[conversationId] = n
        n
    }

    override suspend fun syncedSeq(conversationId: Long): Long = locked { d().synced[conversationId] ?: 0L }

    override suspend fun setSyncedSeq(conversationId: Long, seq: Long): Long = locked {
        setSynced(d(), conversationId, seq)
    }

    private fun setSynced(d: MemData, conversationId: Long, seq: Long): Long {
        if (!d.conversations.containsKey(conversationId)) return 0
        val seqs = d.messages.values.mapNotNull { m ->
            val q = m.seq
            if (m.conversationId == conversationId && q != null && q > seq) q else null
        }.sorted()
        val s = advanceSynced(seq, seqs)
        d.synced[conversationId] = s
        return s
    }

    // ---------------- 消息 ----------------

    override suspend fun upsertMessage(message: ImMessage): ImUpsertResult = locked { upsert(d(), message) }

    override suspend fun upsertMessages(messages: List<ImMessage>): List<ImUpsertResult> = locked {
        val d = d()
        messages.map { upsert(d, it) }
    }

    private fun upsert(d: MemData, message: ImMessage): ImUpsertResult {
        var localId: Long? = message.id?.let { d.byId[it] }
        if (localId == null) localId = d.byCid[cidKey(message.from, message.clientMsgId)]
        val inserted = localId == null
        val merged = if (localId == null) message else mergeMessage(d.messages[localId]!!, message)
        if (isConfirmed(merged) && merged.seq!! <= (d.conversations[merged.conversationId]?.clearSeq ?: 0L)) {
            d.removeMessages { it.from == merged.from && it.clientMsgId == merged.clientMsgId }
            return ImUpsertResult(merged, false)
        }
        val lid = localId ?: d.nextLocalId++

        d.messages[lid] = merged
        d.byCid[cidKey(merged.from, merged.clientMsgId)] = lid
        merged.id?.let { d.byId[it] = lid }

        if (isConfirmed(merged)) {
            val convId = merged.conversationId!!
            val bumped = bumpConversation(d.conversations[convId], merged)
            if (bumped != null) d.conversations[convId] = bumped
            val synced = d.synced[convId] ?: 0L
            if (synced > 0 && merged.seq == synced + 1) {
                setSynced(d, convId, synced)
            }
        }
        return ImUpsertResult(merged, inserted)
    }

    override suspend fun getMessageById(id: Long): ImMessage? = locked {
        val d = d()
        d.byId[id]?.let { d.messages[it] }
    }

    override suspend fun getMessageByClientMsgId(from: String, clientMsgId: String): ImMessage? = locked {
        val d = d()
        d.byCid[cidKey(from, clientMsgId)]?.let { d.messages[it] }
    }

    private fun confirmedIn(d: MemData, conversationId: Long): List<ImMessage> =
        d.messages.values.filter { it.conversationId == conversationId && it.seq != null }

    override suspend fun messages(conversationId: Long, beforeSeq: Long?, limit: Int): List<ImMessage> = locked {
        val list = confirmedIn(d(), conversationId)
            .filter { beforeSeq == null || it.seq!! < beforeSeq }
            .sortedBy { it.seq!! }
        if (list.size <= limit) list else list.subList(list.size - limit, list.size).toList()
    }

    override suspend fun messagesAfter(conversationId: Long, afterSeq: Long, limit: Int): List<ImMessage> = locked {
        confirmedIn(d(), conversationId).filter { it.seq!! > afterSeq }.sortedBy { it.seq!! }.take(limit)
    }

    override suspend fun maxLocalSeq(conversationId: Long): Long = locked {
        confirmedIn(d(), conversationId).fold(0L) { s, m -> maxOf(s, m.seq!!) }
    }

    override suspend fun isContiguous(conversationId: Long, fromSeq: Long, toSeq: Long): Boolean = locked {
        if (fromSeq > toSeq) return@locked true
        val have = confirmedIn(d(), conversationId).mapNotNull { m -> m.seq?.takeIf { it in fromSeq..toSeq } }.toSet()
        have.size.toLong() == toSeq - fromSeq + 1
    }

    override suspend fun unconfirmedMessages(peerId: String): List<ImMessage> = locked {
        val d = d()
        d.messages.keys.sorted().map { d.messages[it]!! }
            .filter { it.seq == null && it.isSelf && it.groupId == null && it.to == peerId }
    }

    override suspend fun unconfirmedGroupMessages(groupId: String): List<ImMessage> = locked {
        val d = d()
        val g = groupId.lowercase()
        d.messages.keys.sorted().map { d.messages[it]!! }
            .filter { it.seq == null && it.isSelf && it.groupId?.lowercase() == g }
    }
}
