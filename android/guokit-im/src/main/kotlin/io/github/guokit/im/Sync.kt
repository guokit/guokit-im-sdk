// 对应 Dart：flutter/lib/src/sync.dart；iOS：Sync.swift
//
// 对账、推送处理、补拉（spec §3.4）。
//
// 对账与推送处理都进同一个串行队列，避免并发补拉交错；单个任务失败只交给 `onError`，不影响后续任务。
// 一个实例对应一次登录，登出时 `close()`，队列里剩下的任务直接跳过。
//
// 与 Dart 的不可直译处（对外行为一致，做法同 iOS）：
// - Dart 的 `_tail` Future 链改成 `Job` 链：每个任务先 `join` 前一个再跑。入队在锁内同步完成，
//   所以 `reconcile()` / `applyRecall` / `applySettings` 不用挂起就已排好顺序；返回的 `Job` 可 `join()`
//   等它跑完（对应 Dart 返回的 Future），任务失败不抛（与 Dart 一样只走 `onError`）。
//   任务以 `CoroutineStart.LAZY` 建、出锁后再 `start()`：即使调度器是 Unconfined，任务也不会在锁内抢先跑、
//   把 `pendingReconcile` 清早。
// - Dart 单线程直接读写 `_closed` / `_pendingReconcile` / `_deletedSeq`；这里 `ingest` / `pullAfter`
//   还会被门面与发送层在队列外并发调用，这些状态用锁保护（临界区内不挂起），`close()` 保持同步。
// - `close()` 只立标记、不取消在跑的任务（同 Dart：在途请求照常返回，写库时被 SessionStore 挡下、错误不再上报）。
//   任务跑在构造时给的作用域里，门面 `dispose` 时取消该作用域即可全部结束。
// - 回调全部是 `suspend`：门面要切到自己的串行调度器才能改状态、发事件；在这里挂起等回调，事件顺序与 Dart 同步回调一致。
// - `handlePush` 是 `suspend`：`typing` 与好友推送不进队列，直接等回调后返回；其余推送入队后立即返回（不等任务跑完）。
//   门面按收到的顺序逐条调它，入队顺序即推送顺序。`typing` 推送字段缺失时 Dart 会同步抛给门面、由门面吞掉，这里直接忽略（同 iOS）。
// - Dart 的 `as num` / `as Map` 强转失败抛 TypeError；这里抛 [ImParseError]（经 `J`），同样只走 `onError`。
// - Dart 的 `Duration ttl` 改成秒（Long），与「时长一律秒」的约定一致。
// - 协程取消（`CancellationException`）一律原样上抛：不交给 `onError`，`tolerate` 也不吞。
package io.github.guokit.im

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

internal class ImSync(
    val api: ImApi,
    val store: ImStore,
    /** 当前登录用户。 */
    val me: String,
    /** 新入库的消息（推送、对账补拉、跳号补拉入库的；翻历史、已撤回的不算）。 */
    private val onNewMessage: suspend (ImMessage) -> Unit,
    /** 本设备未确认（sending / failed）的消息被服务端版本合并成 sent；消息变成已撤回（不分本人与对方）。 */
    private val onMessageUpdated: suspend (ImMessage) -> Unit,
    /** 会话或未读有变化，门面据此推快照与总未读。 */
    private val onChanged: suspend () -> Unit,
    /** 队列任务失败（门面只关心 [ImKickedOutError]，其余忽略）。 */
    private val onError: suspend (Exception) -> Unit,
    /** 收到「正在输入」：会话 id、谁、多少秒后过期。不进队列：对账在跑时也要立刻显示。 */
    private val onTyping: suspend (conversationId: Long, from: String, ttlSeconds: Long) -> Unit,
    /** friend_request / friend_changed / friend_groups_changed，由门面交给好友缓存。与会话无关，不进队列。 */
    private val onFriendPush: (suspend (ImRawMap) -> Unit)? = null,
    /** 新入库的群变动消息（`group_tip`），已按它更新过本地会话的群信息。 */
    private val onGroupTip: (suspend (ImMessage) -> Unit)? = null,
    /** 队列任务跑在这里；门面传自己的作用域，`dispose` 时一并取消。不传则自建。 */
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    companion object {
        private val friendEvents = setOf("friend_request", "friend_changed", "friend_groups_changed")

        /** 补拉一页的条数（服务端上限 100）。 */
        const val PULL_LIMIT: Int = 100

        private val done: Job = Job().apply { complete() }
    }

    private val lock = Any()
    private var closed = false
    private var tail: Job = done
    private var pendingReconcile: Job? = null

    /**
     * 本次登录期间删除过的会话 → 删除时的 clearSeq。会话行已经没了，
     * 靠它挡住删除前发出、删除后才返回的拉消息结果，否则旧消息会把会话又建出来。
     */
    private val deletedSeq = HashMap<Long, Long>()

    private val isClosed: Boolean get() = synchronized(lock) { closed }

    /** 等队列排空（测试用）：等调用这一刻排在最后的任务。 */
    suspend fun idle() {
        synchronized(lock) { tail }.join()
    }

    fun close() {
        synchronized(lock) { closed = true }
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
                if (!isClosed) onError(e)
            }
        }
        tail = t
        return t
    }

    private fun enqueue(job: suspend () -> Unit): Job {
        val t = synchronized(lock) { enqueueLocked(job) }
        t.start()
        return t
    }

    /** 排一次对账。队列里已有一次还没开始的对账时复用它，不重复排。 */
    fun reconcile(): Job {
        val t = synchronized(lock) {
            pendingReconcile?.let { return it }
            // 任务开头拿锁清 pendingReconcile；任务出锁后才启动，不会清早。
            val t = enqueueLocked {
                synchronized(lock) { pendingReconcile = null }
                doReconcile()
            }
            pendingReconcile = t
            t
        }
        t.start()
        return t
    }

    /** 排一条推送（长连接 publication 解码后的对象）。`typing` 与好友推送直接回调，其余入队后立即返回。 */
    suspend fun handlePush(ev: ImRawMap): Job {
        val event = ev["event"] as? String
        if (event == "typing") {
            val id = (ev["conversation_id"] as? Number)?.toLong()
            val from = ev["from"] as? String
            if (!isClosed && id != null && from != null) {
                onTyping(id, from, (ev["expires_in"] as? Number)?.toLong() ?: 6)
            }
            return done
        }
        if (event != null && event in friendEvents) {
            if (!isClosed) onFriendPush?.invoke(ev)
            return done
        }
        return enqueue { push(ev) }
    }

    /** 排一次撤回应用（本设备撤回接口返回后调）。进队列，不与在途的对账交错。 */
    fun applyRecall(message: ImRawMap): Job = enqueue {
        ingest(J.long(message, "conversation_id"), listOf(message), notify = false)
        onChanged()
    }

    /** 排一次会话设置应用（本设备的置顶 / 免打扰 / 清空 / 删除接口返回后调）。进队列，不与补拉交错。 */
    fun applySettings(settings: ImRawMap): Job = enqueue {
        applySettingsNow(settings)
        onChanged()
    }

    private suspend fun doReconcile() {
        // 1. 翻会话列表；一整页的 maxSeq 都不超过本地记录时停止翻页。
        var cursor: String? = null
        do {
            val page = api.conversations(cursor = cursor, limit = 50)
            var advanced = false
            for (c in page.items) {
                val local = store.getConversation(c.id)
                if (local == null || c.maxSeq > local.maxSeq) advanced = true
            }
            upsertPage(page.items)
            if (!advanced) break
            cursor = page.nextCursor
        } while (cursor != null)

        // 2. 补齐离线期间别的设备改的会话设置。会话列表只含可见会话，且不一定翻到底，
        // 「已删除」只能从这里知道。旧版服务端没有这个接口，失败不影响下面的补拉，下次对账再补。
        tolerate { pullChanges() }

        // 3. 补齐离线期间的撤回。撤回不产生新 seq，补拉拿不到。旧版服务端没有这个接口，同样容错。
        tolerate { pullRecalls() }

        // 4. 只补拉拉过消息（syncedSeq > 0）且落后的会话；从没拉过的等打开时由 messages() 拉最新一页。
        for (c in store.listConversations()) {
            val synced = store.syncedSeq(c.id)
            if (synced > 0 && synced < c.maxSeq) {
                pullAfter(c.id, synced, notify = true)
            }
        }
        onChanged()
    }

    /** 写入会话列表的一页。`clearSeq` 变大的会话先清掉旧消息再写会话行。 */
    private suspend fun upsertPage(items: List<ImConversation>) {
        for (c in items) {
            if (c.clearSeq > 0) store.clearMessages(c.id, c.clearSeq)
        }
        store.upsertConversations(items)
    }

    private suspend fun pullChanges() {
        var cursor = store.changesCursor()
        while (true) {
            val r = api.conversationChanges(cursor = cursor, limit = 200)
            if (isClosed) return // 已登出，库可能已换成别的用户的，游标不能写进去
            for (s in r.items) {
                applySettingsNow(s)
            }
            cursor = r.nextCursor
            if (r.nextCursor.isEmpty()) return
            store.setChangesCursor(r.nextCursor)
            if (!r.hasMore) return
        }
    }

    /**
     * 只更新本地已有的消息与会话预览，不插入：新装机第一次会拿到全部历史撤回，
     * 本地没有的拉到时自然是撤回后的形态。
     */
    private suspend fun pullRecalls() {
        var cursor = store.recallsCursor()
        while (true) {
            val r = api.recalls(cursor = cursor, limit = 200)
            if (isClosed) return
            for (it in r.items) {
                val id = J.long(it, "conversation_id")
                val message = J.mapOpt(it, "message") ?: throw J.fail("message", "object")
                if (store.getMessageById(J.long(it, "message_id")) != null) {
                    ingest(id, listOf(message), notify = false)
                    continue
                }
                val conv = store.getConversation(id)
                val last = conv?.lastMessage
                if (conv != null && last != null && last.type != "recalled" && last.seq == J.long(it, "seq")) {
                    val m = ImMessage.fromServer(message, me = me)
                    store.upsertConversations(
                        listOf(
                            conv.copy(
                                lastMessage = ImMessagePreview(
                                    seq = last.seq,
                                    from = last.from,
                                    type = m.type,
                                    preview = previewOf(m),
                                    createdAt = last.createdAt,
                                ),
                            ),
                        ),
                    )
                }
            }
            cursor = r.nextCursor
            if (r.nextCursor.isEmpty()) return
            store.setRecallsCursor(r.nextCursor)
            if (!r.hasMore) return
        }
    }

    /** 用一份会话设置（写接口返回、`conversation_changed` 推送、增量补齐）覆盖本地，可重复应用。 */
    private suspend fun applySettingsNow(s: ImRawMap) {
        val id = J.long(s, "conversation_id")
        val clearSeq = J.long(s, "clear_seq")
        val local = store.getConversation(id)
        // 删除时 clearSeq 就是当时的最大 seq。本地已有更新的消息，说明会话在删除后又因新消息出现、
        // 这份设置是旧的（如接口返回晚于新消息推送），只清空、不删会话。
        if (s["visible"] == false && (local == null || local.maxSeq <= clearSeq)) {
            synchronized(lock) { deletedSeq[id] = maxOf(deletedSeq[id] ?: 0, clearSeq) }
            store.deleteConversation(id)
            return
        }
        // 本地还没有的会话由会话列表带出来（列表项自带这些字段）。
        if (local == null) return
        store.clearMessages(id, clearSeq)
        val pinnedAt = J.strOpt(s, "pinned_at")
        val muted = J.bool(s, "muted")
        val cur = store.getConversation(id) ?: throw ImParseError("会话 $id 已不存在")
        store.upsertConversations(
            listOf(cur.copy(pinnedAt = pinnedAt?.let { parseCst(it) }, muted = muted)),
        )
    }

    private suspend fun push(ev: ImRawMap) {
        when (ev["event"]) {
            "message" -> {
                val convId = J.long(ev, "conversation_id")
                val seq = J.long(ev, "seq")
                if (store.getConversation(convId) == null) {
                    // 本地没有：新会话，或删除后又来新消息的会话。列表首页是「全部置顶 + 最新一页非置顶」，
                    // 刚有消息的会话必在其中，拉一次拿 peer。请求失败时退回占位会话：
                    // 昵称头像为空、免打扰未知，下次对账补全。
                    tolerate {
                        val page = api.conversations()
                        upsertPage(page.items)
                    }
                }
                val synced = store.syncedSeq(convId)
                if (synced > 0 && seq > synced + 1) {
                    // 跳号：先补中间段。失败也照样入库这条，断档留给下次对账。
                    tolerate { pullAfter(convId, synced, notify = true) }
                }
                ingest(convId, listOf(requireMap(ev, "message")), notify = true)
            }
            "read" -> store.setReadSeq(
                J.long(ev, "conversation_id"),
                J.long(ev, "read_seq"),
                readCseq = J.longOpt(ev, "read_cseq"), // 老服务端没有
            )
            "read_all" -> store.markAllRead()
            "message_recalled" -> {
                val convId = J.long(ev, "conversation_id")
                // 本地没有这个会话（从没聊过，或已删除）就忽略：入库会建占位会话，让已删的会话复活。
                if (store.getConversation(convId) == null) return
                ingest(convId, listOf(requireMap(ev, "message")), notify = false)
            }
            "peer_read" -> store.setPeerReadSeq(J.long(ev, "conversation_id"), J.long(ev, "peer_read_seq"))
            // 每次都带完整设置，不必按 action 推算：清空看 clear_seq，删除看 visible。
            "conversation_changed" -> applySettingsNow(requireMap(ev, "conversation"))
            else -> return
        }
        onChanged()
    }

    /** `m[k] as Map`。 */
    private fun requireMap(m: ImRawMap, k: String): ImRawMap = J.mapOpt(m, k) ?: throw J.fail(k, "object")

    /** 吞掉除 [ImKickedOutError] 与协程取消以外的异常。 */
    private suspend fun tolerate(f: suspend () -> Unit) {
        try {
            f()
        } catch (e: ImKickedOutError) {
            throw e
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
        }
    }

    /** 按 `after_seq` 补拉到追平（has_more 循环）。不进队列，门面 `messages()` 也直接调。 */
    suspend fun pullAfter(conversationId: Long, afterSeq: Long, notify: Boolean) {
        var cursor = afterSeq
        while (true) {
            val r = api.messages(conversationId, afterSeq = cursor, limit = PULL_LIMIT)
            if (r.items.isEmpty()) return
            ingest(conversationId, r.items, notify = notify)
            if (!r.hasMore) return
            cursor = J.long(r.items.last(), "seq")
        }
    }

    /**
     * 把服务端消息对象转模型并入库。[notify] 为 true 时新插入的发 `onNewMessage`；
     * 不论 [notify]，本设备未确认的消息被合并成 sent、本地消息变成已撤回时发 `onMessageUpdated`。
     * 离线期间「发了又撤」的新插入不发 `onNewMessage`（App 不该弹新消息提醒），改发 `onMessageUpdated`。
     * 清空 / 删除范围内的消息丢弃（清空的由存储层按 `clearSeq` 挡，删除的会话行已没了，在这里挡）。
     */
    suspend fun ingest(conversationId: Long, raw: List<ImRawMap>, notify: Boolean) {
        val conv = store.getConversation(conversationId)
        val floor = synchronized(lock) { deletedSeq[conversationId] ?: 0 }
        val msgs = raw.filter { J.long(it, "seq") > floor }
            .map { ImMessage.fromServer(it, me = me, peerId = conv?.peer?.userId) }
        val prev = HashMap<Int, ImMessageStatus>()
        val unchanged = HashSet<Int>()
        for (i in msgs.indices) {
            val id = msgs[i].id
            if (msgs[i].isRecalled && id != null) {
                val p = store.getMessageById(id)
                    ?: store.getMessageByClientMsgId(msgs[i].from, msgs[i].clientMsgId)
                // 本地没有（含已被清空、入不了库的）也不算变化，否则清空后的聊天页会冒出一条「已撤回」。
                if (p == null || p.isRecalled) unchanged += i
            }
            if (!msgs[i].isSelf) continue
            val p = store.getMessageByClientMsgId(me, msgs[i].clientMsgId)
            if (p != null) prev[i] = p.status
        }
        val results = store.upsertMessages(msgs)
        if (isClosed) return
        for ((i, r) in results.withIndex()) {
            if (msgs[i].isRecalled) {
                // 增量与推送会重复给，只在真的变成撤回时发。
                val changed = if (r.inserted) notify else i !in unchanged
                if (changed && r.message.isRecalled) onMessageUpdated(r.message)
            } else if (r.inserted) {
                // 翻历史拉到的旧变动不算：会话列表里的群信息已是最新，再套一遍会把状态改回去
                if (notify && r.message.type == "group_tip") {
                    applyGroupTip(conversationId, r.message)
                }
                if (notify) onNewMessage(r.message)
            } else {
                val p = prev[i]
                if (p != null && p != ImMessageStatus.SENT) onMessageUpdated(r.message)
            }
        }
    }

    /**
     * 按新到的群变动消息就地更新本地会话的群信息，再通知门面。只改按顺序重放也不会错的字段（我的角色、是否已退、群名头像）；
     * 人数不在本地加减（补拉的变动可能早于列表快照，会重复算），等下次会话列表同步，要精确值调 `group()`。
     */
    private suspend fun applyGroupTip(conversationId: Long, m: ImMessage) {
        val c = store.getConversation(conversationId)
        val g = c?.group
        if (c != null && g != null) {
            val t = m.content
            // Dart `'$u'`：targets 里是用户 id，实际只会是字符串或整数。不是数组时当空（同 iOS）。
            val targets = (t["targets"] as? List<*>).orEmpty().map { it?.toString() ?: "null" }
            val me_ = me.lowercase()
            val mine = targets.any { it.lowercase() == me_ }
            var next = g
            when (t["action"]) {
                "join" -> if (mine) next = g.copy(quit = false)
                "quit", "kick" -> if (mine) next = g.copy(quit = true, role = 0)
                "dismiss" -> next = g.copy(quit = true, role = 0, memberCount = 0)
                // Dart 的 `== 1` 对 1 与 1.0 都成立
                "role" -> if (mine) next = g.copy(role = if ((t["role"] as? Number)?.toDouble() == 1.0) 1 else 0)
                "transfer" -> next = g.copy(role = if (mine) 2 else (if (g.role == 2) 0 else g.role))
                "update" -> {
                    val f = t["fields"]
                    if (f is Map<*, *>) {
                        next = g.copy(
                            name = f["name"] as? String ?: g.name,
                            avatarUrl = f["avatar_url"] as? String ?: g.avatarUrl,
                        )
                    }
                }
            }
            store.upsertConversations(listOf(c.copy(group = next)))
        }
        onGroupTip?.invoke(m)
    }
}
