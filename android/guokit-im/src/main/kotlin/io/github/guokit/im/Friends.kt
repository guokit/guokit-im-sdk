// 对应 Dart：flutter/lib/src/friends.dart；iOS：Friends.swift
//
// 好友缓存，只放内存（不进 `ImStore`：它是可注入的公开抽象，加方法会破坏接入方实现）。
// 离线冷启动为空，连上后补齐。懒加载：本次登录调用过 `friends()` 之后，才在连上时全量重拉；
// 对账单独排队、失败不影响会话（旧服务端没有 `/friends`）。
//
// 与 Dart 的不可直译处（对外行为一致，做法同 Sync.kt）：
// - Dart 的 `_tail` Future 链改成 `Job` 链：入队在锁内同步完成，`reconcile()` / `apply` 不用挂起就已排好顺序；
//   返回的 `Job` 可 `join()` 等它跑完，任务失败不抛（只有被踢走 `onKickedOut`）。任务以 LAZY 建、出锁后再 `start()`。
// - Dart 单线程直接读写 `_map` / `used` / `_closed`；这里门面在任意线程读快照、对账任务在门面调度器上写，用锁保护（临界区内不挂起）。
// - 回调是 `suspend`：门面要切进自己的串行调度器才能核会话、发事件。
// - 快照按 userId 升序，Kotlin `String.compareTo` 与 Dart 同为 UTF-16 码元序。
// - 协程取消原样上抛。
package io.github.guokit.im

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

internal class FriendBook(
    val api: ImApi,
    val store: ImStore,
    /** 好友快照变了（按 userId 升序）。 */
    private val onFriends: suspend (List<ImFriend>) -> Unit,
    /** 会话的 peer.remark 被回写了。 */
    private val onConversations: suspend () -> Unit,
    private val onKickedOut: suspend () -> Unit,
    /** 队列任务跑在这里（门面传自己的作用域）。 */
    private val scope: CoroutineScope,
) {
    companion object {
        /** 对账每页条数：3000 人上限，最多 6 个请求。 */
        const val PAGE_SIZE: Int = 500

        private val done: Job = Job().apply { complete() }

        private fun sorted(m: Map<String, ImFriend>): List<ImFriend> = m.values.sortedBy { it.userId }
    }

    private val lock = Any()
    private var map: Map<String, ImFriend> = emptyMap()
    private var _used = false
    private var closed = false
    private var tail: Job = done
    private var pending: Job? = null

    /** 本次登录调用过 `friends()`。 */
    var used: Boolean
        get() = synchronized(lock) { _used }
        set(v) = synchronized(lock) { _used = v }

    private val isClosed: Boolean get() = synchronized(lock) { closed }

    /** 等队列排空（测试用）。 */
    suspend fun idle() {
        synchronized(lock) { tail }.join()
    }

    fun close() {
        synchronized(lock) { closed = true }
    }

    fun snapshot(): List<ImFriend> = synchronized(lock) { sorted(map) }

    fun get(userId: String): ImFriend? = synchronized(lock) { map[userId] }

    /** 全量重拉并整份覆盖；队列里已有一次还没开始的就复用。 */
    fun reconcile(): Job {
        val t = synchronized(lock) {
            pending?.let { return it }
            val t = enqueueLocked {
                synchronized(lock) { pending = null }
                val next = LinkedHashMap<String, ImFriend>()
                var cursor: String? = null
                do {
                    val page = api.friends(cursor = cursor, limit = PAGE_SIZE)
                    for (f in page.items) next[f.userId] = f
                    cursor = page.nextCursor
                } while (cursor != null)
                val r = synchronized(lock) {
                    if (closed) return@synchronized null
                    val remarks = HashMap<String, String>()
                    for (id in map.keys) remarks[id] = ""
                    for (f in next.values) remarks[f.userId] = f.remark
                    map = next
                    sorted(next) to remarks
                } ?: return@enqueueLocked
                onFriends(r.first)
                if (setRemarks(r.second)) onConversations()
            }
            pending = t
            t
        }
        t.start()
        return t
    }

    /** friend_changed 推送，或本设备写接口的结果。进同一队列，不与对账交错。 */
    fun apply(action: String, f: ImFriend): Job {
        val t = synchronized(lock) {
            enqueueLocked {
                val snap = synchronized(lock) {
                    if (closed) return@synchronized null
                    map = if (action == "removed") map - f.userId else map + (f.userId to f)
                    sorted(map)
                } ?: return@enqueueLocked
                onFriends(snap)
                if (setRemarks(mapOf(f.userId to if (action == "removed") "" else f.remark))) onConversations()
            }
        }
        t.start()
        return t
    }

    /**
     * 按对方回写会话备注（userId → 备注）：会话对账翻完首轮后不再重拉后面的页，不回写就会过期。
     * 只用 ImStore 已有的方法（列出会话 + 写回），不给接入方的存储实现加接口。
     */
    private suspend fun setRemarks(remarks: Map<String, String>): Boolean {
        if (remarks.isEmpty()) return false
        val changed = ArrayList<ImConversation>()
        for (c in store.listConversations()) {
            val r = remarks[c.peer.userId]
            if (r != null && c.peer.remark != r) changed += c.copy(peer = c.peer.copy(remark = r))
        }
        if (changed.isEmpty()) return false
        store.upsertConversations(changed)
        return true
    }

    /** 调用方须持锁；返回的任务还没启动，出锁后再 `start()`。 */
    private fun enqueueLocked(job: suspend () -> Unit): Job {
        val prev = tail
        val t = scope.launch(start = CoroutineStart.LAZY) {
            prev.join()
            if (isClosed) return@launch
            try {
                job()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (!isClosed && e is ImKickedOutError) onKickedOut()
            }
        }
        tail = t
        return t
    }
}
