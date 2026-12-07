// 对应 Dart：flutter/test/facade_test.dart；iOS：FacadeTests.swift
//
// 门面 GuokitIM：MemoryImStore + FakeRealtime + OkHttp Interceptor 拦 HTTP。替身与辅助都带 Facade / facade 前缀。
//
// 与 Dart 的不可直译处（同 iOS）：
// - 客服（rateCs / leaveCs）两条：先 settle 再记请求数——Dart 在断言之间没有 await，
//   这里有，登录触发的对账请求可能正好落在中间（同 iOS）。
// - Dart 的 `settle()`（pumpEventQueue ×3 + idle）改成「睡 20ms + 等门面内部协程与同步队列排空」×3：
//   OkHttp 与事件投递都是真并发，没有可泵的事件队列。
// - Dart 的 `listen` 改成在测试作用域里以 UNDISPATCHED 收集 `xxxFlow`（`facadeCollect`）；断言前都先 settle，收集追上。
// - Dart 的 `gate` Completer 改成 `CompletableDeferred`；拦截器在 OkHttp 线程上阻塞等它。
// - Dart 的 `expect(() => ..., throwsArgumentError)` 改成断言抛 `ImArgumentError`。
// - 另加一条（iOS 片 7 留下的建议）：同一条消息发送成功后推送再到，本地只存一条，走真 ImSync。
// org.json 与 Context 在 JVM 单测里只有桩，跑在 Robolectric 上。
package io.github.guokit.im

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.IOException
import java.net.URLDecoder
import java.util.Calendar
import java.util.Collections
import java.util.Date
import java.util.TimeZone
import java.util.concurrent.atomic.AtomicInteger

// MARK: - 通用辅助（SwitchTest 也用）

/** 拦截请求：处理函数拿到请求与请求体，返回状态码与响应体（可在 OkHttp 线程上阻塞）；抛 IOException = 断网。 */
internal fun facadeClient(handle: (Request, ByteArray) -> Pair<Int, String>): OkHttpClient = OkHttpClient.Builder()
    .addInterceptor { chain ->
        val req = chain.request()
        val buf = Buffer()
        req.body?.writeTo(buf)
        val (status, text) = try {
            handle(req, buf.readByteArray())
        } catch (e: IOException) {
            throw e
        } catch (t: Throwable) {
            throw IOException("handler 失败：$t", t)
        }
        Response.Builder()
            .request(req)
            .protocol(Protocol.HTTP_1_1)
            .code(status)
            .message("")
            .body(text.toResponseBody("application/json; charset=utf-8".toMediaType()))
            .build()
    }
    .build()

/** 订阅一个事件流，收到的都记下来。UNDISPATCHED：返回时已登记订阅。 */
internal fun <T> CoroutineScope.facadeCollect(flow: SharedFlow<T>): MutableList<T> {
    val box = Collections.synchronizedList(mutableListOf<T>())
    launch(start = CoroutineStart.UNDISPATCHED) { flow.collect { box += it } }
    return box
}

/** 等条件成立（最多 2 秒）。 */
internal suspend fun facadeWaitUntil(cond: suspend () -> Boolean) {
    repeat(200) {
        if (cond()) return
        delay(10)
    }
}

/** 断言抛出某类错误。 */
internal suspend inline fun <reified E : Throwable> facadeThrows(f: suspend () -> Any?) {
    try {
        f()
    } catch (e: Throwable) {
        assertTrue("应抛 ${E::class.simpleName}，实际 $e", e is E)
        return
    }
    fail("应抛 ${E::class.simpleName}")
}

/** 阻塞等闸门（在 OkHttp 线程上调）。 */
internal fun CompletableDeferred<Unit>.block() {
    runBlocking { await() }
}

// MARK: - 本文件的辅助

private fun facadeJson(v: Map<String, Any?>): String = ImJson.stringify(v)

private fun facadeMsg(conv: Long, seq: Long): Map<String, Any?> = linkedMapOf(
    "id" to conv * 100 + seq,
    "conversation_id" to conv,
    "seq" to seq,
    "from" to "u9",
    "type" to "text",
    "content" to mapOf("text" to "s$seq"),
    "client_msg_id" to "c$conv-$seq",
    "created_at" to "2026-11-20 10:00:00",
)

private fun facadeConv(id: Long, maxSeq: Long, clearSeq: Long = 0, settings: Map<String, Any?>? = null): Map<String, Any?> {
    val pinnedAt = settings?.get("pinned_at")
    return linkedMapOf(
        "conversation_id" to id,
        "type" to "c2c",
        "peer" to mapOf("user_id" to "u9", "nickname" to "", "avatar_url" to ""),
        "last_message" to if (maxSeq <= clearSeq) {
            null
        } else {
            mapOf(
                "seq" to maxSeq,
                "from" to "u9",
                "type" to "text",
                "preview" to "s$maxSeq",
                "created_at" to "2026-11-20 10:00:00",
            )
        },
        "unread" to maxSeq - clearSeq,
        "max_seq" to maxSeq,
        "read_seq" to clearSeq,
        "last_msg_at" to "2026-11-20 10:00:00",
        "clear_seq" to clearSeq,
        "pinned" to (pinnedAt != null),
        "pinned_at" to pinnedAt,
        "muted" to (settings?.get("muted") as? Boolean ?: false),
    )
}

private fun facadeRecalled(conv: Long, seq: Long): Map<String, Any?> =
    facadeMsg(conv, seq) + mapOf("type" to "recalled", "content" to mapOf("by" to "sender"))

private fun facadePub(d: Map<String, Any?>): ImRealtimeEvent = ImRealtimeEvent.Publication(d)

private fun facadeQuery(encoded: String?): Map<String, String> {
    if (encoded.isNullOrEmpty()) return emptyMap()
    val out = LinkedHashMap<String, String>()
    for (kv in encoded.split("&")) {
        val i = kv.indexOf('=')
        val k = URLDecoder.decode(if (i < 0) kv else kv.substring(0, i), "UTF-8")
        val v = if (i < 0) "" else URLDecoder.decode(kv.substring(i + 1), "UTF-8")
        out.putIfAbsent(k, v)
    }
    return out
}

/** 假服务端的状态（对应 Dart setUp 里的局部变量）。 */
private class FacadeServer {
    private val lock = Any()
    private fun <T> locked(f: () -> T): T = synchronized(lock, f)

    private val _requests = mutableListOf<String>()
    private val serverMax = mutableMapOf(1L to 5L, 2L to 4L)
    private val changed = mutableMapOf<Long, MutableMap<String, Any?>>()
    private var _recalled: List<Map<String, Any?>> = emptyList()
    private var _gate: CompletableDeferred<Unit>? = null
    private var _reportBody = ""
    private var _friendsServer = true
    private var _leaveBody = ""

    val requests: List<String> get() = locked { _requests.toList() }
    var recalled: List<Map<String, Any?>>
        get() = locked { _recalled }
        set(v) = locked { _recalled = v }
    var gate: CompletableDeferred<Unit>?
        get() = locked { _gate }
        set(v) = locked { _gate = v }
    val reportBody: String get() = locked { _reportBody }
    var friendsServer: Boolean
        get() = locked { _friendsServer }
        set(v) = locked { _friendsServer = v }
    val leaveBody: String get() = locked { _leaveBody }

    fun setMax(conv: Long, seq: Long) = locked { serverMax[conv] = seq }

    private fun settingsOfLocked(id: Long): MutableMap<String, Any?> = changed.getOrPut(id) {
        linkedMapOf(
            "conversation_id" to id,
            "peer_user_id" to "u9",
            "pinned" to false,
            "pinned_at" to null,
            "muted" to false,
            "clear_seq" to 0L,
            "unread" to 0L,
            "visible" to true,
        )
    }

    fun settingsOf(id: Long): Map<String, Any?> = locked { LinkedHashMap(settingsOfLocked(id)) }

    private fun clearOfLocked(id: Long): Long = (changed[id]?.get("clear_seq") as? Number)?.toLong() ?: 0

    fun serverClear(id: Long, del: Boolean = false) = locked {
        val s = settingsOfLocked(id)
        s["clear_seq"] = serverMax[id]
        if (del) {
            s["visible"] = false
            s["pinned_at"] = null
        }
    }

    /** 别人发来一条（服务端先记下最大 seq，会话重新可见）。 */
    fun pushMessage(conv: Long, seq: Long): ImRealtimeEvent {
        locked {
            serverMax[conv] = seq
            changed[conv]?.set("visible", true)
        }
        return facadePub(mapOf("event" to "message", "conversation_id" to conv, "seq" to seq, "message" to facadeMsg(conv, seq)))
    }

    fun handle(req: Request, body: ByteArray): Pair<Int, String> {
        val url = req.url
        val path = url.encodedPath
        val method = req.method
        locked { _requests += "$path?${url.encodedQuery ?: ""}" }
        val q = facadeQuery(url.encodedQuery)
        val parts = path.split("/").filter { it.isNotEmpty() }
        val ci = parts.indexOf("conversations")
        val pathConv = if (ci >= 0 && ci + 1 < parts.size) parts[ci + 1].toLongOrNull() else null

        val data: Any?
        if (path.endsWith("/friends")) {
            if (!friendsServer) return 404 to "not found"
            data = mapOf(
                "items" to listOf(
                    mapOf(
                        "user_id" to "u9",
                        "nickname" to "九",
                        "remark" to "老九",
                        "group_ids" to listOf(3L),
                        "mutual" to true,
                        "created_at" to "2026-11-27 10:00:00",
                    ),
                ),
                "next_cursor" to "",
            )
        } else if (path.endsWith("/leave")) {
            locked { _leaveBody = String(body, Charsets.UTF_8) }
            data = mapOf("ticket_no" to "T1")
        } else if (path.endsWith("/messages/search")) {
            if ((q["keyword"] ?: "").isBlank()) {
                return 400 to facadeJson(mapOf("code" to "VALIDATION", "message" to "keyword 必填", "data" to emptyMap<String, Any?>()))
            }
            val mine = facadeMsg(1, 9) + mapOf("from" to "u1")
            data = mapOf(
                "items" to listOf(
                    mapOf("conversation_id" to 1L, "message" to mine),
                    mapOf("conversation_id" to 7L, "message" to facadeMsg(7, 3)),
                ),
                "next_cursor" to "aToxMQ",
            )
        } else if (path.endsWith("/reports")) {
            locked { _reportBody = String(body, Charsets.UTF_8) }
            data = mapOf("report_id" to 9L, "duplicated" to false)
        } else if (pathConv != null && path.endsWith("/conversations/$pathConv/messages")) {
            val (floor, end) = locked {
                val f = maxOf(clearOfLocked(pathConv), q["after_seq"]?.toLongOrNull() ?: 0)
                val e = q["before_seq"]?.toLongOrNull()?.let { it - 1 } ?: serverMax[pathConv]!!
                f to e
            }
            data = mapOf("items" to (floor + 1..end).map { facadeMsg(pathConv, it) }, "has_more" to false)
            gate?.block()
        } else if (path.endsWith("/recalls")) {
            val r = recalled
            data = mapOf(
                "items" to r.map {
                    mapOf("conversation_id" to it["conversation_id"], "message_id" to it["id"], "seq" to it["seq"], "message" to it)
                },
                "next_cursor" to if (r.isEmpty()) "" else "r1",
                "has_more" to false,
            )
        } else if (path.endsWith("/recall")) {
            data = facadeRecalled(1, 5) + mapOf("from" to "u1")
        } else if (path.endsWith("/typing")) {
            data = emptyMap<String, Any?>()
        } else if (path.endsWith("/read")) {
            data = mapOf("read_seq" to locked { serverMax[1L]!! }, "unread" to 0L)
        } else if (path.endsWith("/changes")) {
            val c = locked { changed.values.map { LinkedHashMap(it) } }
            data = mapOf("items" to c, "next_cursor" to if (c.isEmpty()) "" else "k1", "has_more" to false)
        } else if (method == "POST" && path.endsWith("/api/im/v1/messages")) {
            // 发送成功，服务端给会话 1 的下一条。
            val sent = ImJson.parseObject(String(body, Charsets.UTF_8))
            val seq = locked {
                val s = serverMax[1L]!! + 1
                serverMax[1L] = s
                s
            }
            data = mapOf(
                "id" to 100 + seq,
                "conversation_id" to 1L,
                "seq" to seq,
                "from" to "u1",
                "type" to "text",
                "content" to sent["content"],
                "client_msg_id" to sent["client_msg_id"],
                "created_at" to "2026-11-20 10:00:00",
            )
        } else if (method != "GET") {
            val id = pathConv!!
            if (method == "PUT") {
                val b = ImJson.parseObject(String(body, Charsets.UTF_8))
                locked {
                    val s = settingsOfLocked(id)
                    if (b.containsKey("muted")) s["muted"] = b["muted"]
                    if (b.containsKey("pinned")) s["pinned_at"] = if (b["pinned"] == true) "2026-11-24 10:00:00" else null
                }
            } else {
                serverClear(id, del = method == "DELETE")
            }
            data = settingsOf(id)
        } else {
            data = locked {
                mapOf(
                    "items" to serverMax.keys.sorted().mapNotNull { k ->
                        if (changed[k]?.get("visible") == false) {
                            null
                        } else {
                            facadeConv(k, serverMax[k]!!, clearSeq = clearOfLocked(k), settings = changed[k])
                        }
                    },
                    "next_cursor" to "",
                )
            }
        }
        return 200 to facadeJson(mapOf("code" to 0L, "message" to "ok", "data" to data))
    }
}

// MARK: - 用例

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class FacadeTest {
    private lateinit var im: GuokitIM
    private lateinit var store: MemoryImStore
    private lateinit var server: FacadeServer
    private lateinit var collectScope: CoroutineScope

    @Volatile
    private var rtRef: FakeRealtime? = null
    private val providerCalls = AtomicInteger(0)

    @Volatile
    private var providerError: Exception? = null

    private val rt: FakeRealtime get() = rtRef!!
    private val requests: List<String> get() = server.requests

    @Before
    fun setUp() {
        runBlocking {
            server = FacadeServer()
            // 本地：会话 1 拉过消息（syncedSeq = 2），会话 2 从没拉过。
            store = MemoryImStore()
            store.open("u1")
            store.upsertConversations(
                listOf(ImConversation.fromServer(facadeConv(1, 2)), ImConversation.fromServer(facadeConv(2, 1))),
            )
            store.upsertMessages(listOf(1L, 2L).map { ImMessage.fromServer(facadeMsg(1, it), me = "u1") })
            store.setSyncedSeq(1, 2)
            store.close()
        }
        collectScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val srv = server
        im = GuokitIM(
            ImConfig(
                context = RuntimeEnvironment.getApplication(),
                baseUrl = "https://im.example.com",
                tokenProvider = {
                    val n = providerCalls.incrementAndGet()
                    providerError?.let { throw it }
                    ImToken("t$n", Date(System.currentTimeMillis() + 7 * 86_400_000L))
                },
                store = store,
                httpClient = facadeClient { req, body -> srv.handle(req, body) },
                realtimeFactory = { url, token ->
                    assertEquals("wss://im.example.com/api/im/v1/connect/websocket", url)
                    FakeRealtime(token).also { rtRef = it }
                },
            ),
        )
    }

    @After
    fun tearDown() {
        server.gate?.complete(Unit)
        runBlocking { im.dispose() }
        collectScope.cancel()
    }

    private suspend fun settle() {
        repeat(3) {
            delay(20)
            im.idle()
        }
    }

    private fun <T> collect(flow: SharedFlow<T>): MutableList<T> = collectScope.facadeCollect(flow)

    @Test
    fun disposeTwiceDoesNotThrow() = runBlocking<Unit> {
        im.login("u1")
        settle()
        im.dispose()
        im.dispose()
    }

    @Test
    fun reconcilePullsOnlySyncedConversationsAndPushGapPullsFirst() = runBlocking<Unit> {
        val news = collect(im.newMessageFlow)
        im.login("u1")
        settle()
        assertEquals(
            listOf("/api/im/v1/conversations/1/messages?after_seq=2&limit=100"),
            requests.filter { it.contains("/messages") },
        )
        assertEquals(5L, store.syncedSeq(1))
        assertEquals(9L, im.totalUnread)

        server.setMax(1, 8)
        news.clear()
        rt.emit(facadePub(mapOf("event" to "message", "conversation_id" to 1L, "seq" to 8L, "message" to facadeMsg(1, 8))))
        settle()
        assertEquals("/api/im/v1/conversations/1/messages?after_seq=5&limit=100", requests.last())
        assertEquals(listOf(6L, 7L, 8L), news.map { it.seq })
        assertEquals(8L, store.syncedSeq(1))
    }

    @Test
    fun laggingDeviceMeetsClearOldGoneNoRepullOnlyNewSeen() = runBlocking<Unit> {
        server.serverClear(1)
        val news = collect(im.newMessageFlow)
        im.login("u1")
        settle()
        im.conversations()
        settle()
        assertTrue(requests.none { it.contains("/messages") })
        assertTrue(requests.last { it.contains("/changes") }.contains("cursor=k1"))
        val c = store.getConversation(1)!!
        assertEquals(5L, c.clearSeq)
        assertEquals(0L, c.unread)
        assertNull(c.lastMessage)
        assertTrue(store.messages(1).isEmpty())
        assertEquals(5L, store.syncedSeq(1))

        // 清空前发出、清空后才到的推送丢弃
        rt.emit(facadePub(mapOf("event" to "message", "conversation_id" to 1L, "seq" to 4L, "message" to facadeMsg(1, 4))))
        rt.emit(server.pushMessage(1, 6))
        settle()
        assertEquals(listOf(6L), news.map { it.seq })
        val page = im.messages(1)
        assertEquals(listOf(6L), page.map { it.seq })
        val before = requests.size
        val older = im.messages(1, before = page.first())
        assertTrue(older.isEmpty())
        assertEquals(before, requests.size)
    }

    @Test
    fun recallOfflineOnlyLocalPushReplacesNoDuplicateEvents() = runBlocking<Unit> {
        val updated = collect(im.messageUpdatedFlow)
        val news = collect(im.newMessageFlow)
        // 1/2 本地有；2/4 本地没有消息行、但它是会话 2 的预览
        server.recalled = listOf(facadeRecalled(1, 2), facadeRecalled(2, 4), facadeRecalled(9, 1))
        im.login("u1")
        settle()
        assertEquals(listOf(2L), updated.map { it.seq })
        assertTrue(store.getMessageById(102)!!.isRecalled)
        assertNull(store.getMessageById(204))
        assertEquals("[消息已撤回]", store.getConversation(2)!!.lastMessage!!.preview)
        assertNull(store.getConversation(9))
        assertEquals("r1", store.recallsCursor())

        rt.emit(ImRealtimeEvent.Connected) // 重连再对一次账
        settle()
        assertEquals(listOf(2L), updated.map { it.seq })

        updated.clear()
        news.clear()
        val push = facadePub(
            mapOf("event" to "message_recalled", "conversation_id" to 1L, "seq" to 5L, "message" to facadeRecalled(1, 5)),
        )
        rt.emit(push)
        rt.emit(push)
        rt.emit(
            facadePub(
                mapOf("event" to "message_recalled", "conversation_id" to 77L, "seq" to 1L, "message" to facadeRecalled(77, 1)),
            ),
        )
        settle()
        assertEquals(listOf(5L), updated.map { it.seq })
        assertTrue(news.isEmpty())
        assertEquals("[消息已撤回]", store.getConversation(1)!!.lastMessage!!.preview)
        assertNull(store.getConversation(77)) // 本地没有的会话不因撤回建出来

        // 已被本人清空的消息之后被撤回：不入库、不发事件
        im.clearConversation(1)
        settle()
        updated.clear()
        rt.emit(
            facadePub(
                mapOf("event" to "message_recalled", "conversation_id" to 1L, "seq" to 4L, "message" to facadeRecalled(1, 4)),
            ),
        )
        settle()
        assertTrue(updated.isEmpty())
    }

    @Test
    fun recallGoesThroughSyncQueueOthersOrUnsentThrowArgument() = runBlocking<Unit> {
        im.login("u1")
        settle()
        val mineRaw = facadeMsg(1, 5) + mapOf("from" to "u1")
        store.upsertMessage(ImMessage.fromServer(mineRaw, me = "u1"))
        val mine = store.getMessageById(105)!!
        im.recall(mine)
        assertTrue(requests.last().contains("/messages/105/recall"))
        assertTrue(store.getMessageById(105)!!.isRecalled)
        val others = ImMessage.fromServer(facadeMsg(1, 4), me = "u1")
        facadeThrows<ImArgumentError> { im.recall(others) }
    }

    @Test
    fun messagesAfterLocalFirstThenPullsAfterSeqBothThrows() = runBlocking<Unit> {
        im.login("u1")
        settle()
        server.setMax(1, 9)
        val n = requests.size
        // 本地 3..5 连续满一页：不发请求
        val a = im.messages(1, limit = 3, after = ImMessage.fromServer(facadeMsg(1, 2), me = "u1"))
        assertEquals(listOf(3L, 4L, 5L), a.map { it.seq })
        assertEquals(n, requests.size)
        // 本地没有 5 之后的：按 after_seq 拉，入库后取最早一页
        val b = im.messages(1, limit = 3, after = a.last())
        assertEquals(listOf(6L, 7L, 8L), b.map { it.seq })
        assertEquals("/api/im/v1/conversations/1/messages?after_seq=5&limit=3", requests.last())
        try {
            im.messages(1, before = a[0], after = a[1])
            fail("应抛 ImArgumentError")
        } catch (_: ImArgumentError) {
        }
    }

    @Test
    fun searchMessagesInfersToNotStoredServerRejectThrows() = runBlocking<Unit> {
        im.login("u1")
        settle()
        val r = im.searchMessages("hello 你", conversationId = 1, limit = 2)
        assertEquals("aToxMQ", r.nextCursor)
        assertEquals(listOf(1L, null), r.items.map { it.conversation?.id })
        assertEquals(listOf(109L, 703L), r.items.map { it.message.id })
        assertEquals(listOf("u9", "u1"), r.items.map { it.message.to })
        assertTrue(requests.last().contains("/messages/search?keyword=hello+%E4%BD%A0&conversation_id=1&limit=2"))
        assertNull(store.getMessageById(109))
        try {
            im.searchMessages(" ")
            fail("应抛 ImApiError")
        } catch (e: ImApiError) {
            assertEquals("VALIDATION", e.code)
        }
    }

    @Test
    fun peerReadPushAndMarkReadAfterMarkAllRead() = runBlocking<Unit> {
        im.login("u1")
        settle()
        rt.emit(facadePub(mapOf("event" to "peer_read", "conversation_id" to 1L, "peer_read_seq" to 3L)))
        settle()
        assertEquals(3L, store.getConversation(1)!!.peerReadSeq)

        store.markAllRead()
        repeat(2) { im.markRead(1) }
        assertEquals(1, requests.count { it.contains("/conversations/1/read") })
    }

    @Test
    fun typingShownAndHiddenOnMessageSendThrottled() = runBlocking<Unit> {
        val got = collect(im.typingFlow)
        im.login("u1")
        settle()
        rt.emit(facadePub(mapOf("event" to "typing", "conversation_id" to 1L, "from" to "u9", "expires_in" to 6L)))
        settle()
        rt.emit(server.pushMessage(1, 6))
        settle()
        assertEquals(listOf("1:true", "1:false"), got.map { "${it.conversationId}:${it.active}" })

        im.sendTyping(1)
        im.sendTyping(1)
        im.sendTyping(2)
        assertEquals(2, requests.count { it.contains("/typing") })
        im.logout()
    }

    @Test
    fun deleteConversationGoneNewMessageRevivesOldStaysGone() = runBlocking<Unit> {
        im.login("u1")
        settle()
        // 删除前发出、删除后才返回的拉消息结果不把会话又建出来
        val gate = CompletableDeferred<Unit>()
        server.gate = gate
        val stale = async(Dispatchers.Default) { im.messages(2) }
        facadeWaitUntil { server.requests.any { it.contains("/conversations/2/messages") } }
        im.deleteConversation(2)
        gate.complete(Unit)
        assertTrue(stale.await().isEmpty())
        assertEquals(listOf(1L), store.listConversations().map { it.id })

        // 别的设备离线期间删的，靠 changes 补上
        server.serverClear(1, del = true)
        im.conversations()
        settle()
        assertTrue(store.listConversations().isEmpty())
        assertTrue(store.messages(1).isEmpty())

        rt.emit(server.pushMessage(1, 6))
        settle()
        assertEquals(5L, store.getConversation(1)!!.clearSeq)
        assertEquals(listOf(6L), im.messages(1).map { it.seq })

        // 晚到的删除结果不把重新出现的会话又删掉
        val conv = server.settingsOf(1) + mapOf("visible" to false)
        rt.emit(facadePub(mapOf("event" to "conversation_changed", "action" to "delete", "conversation" to conv)))
        settle()
        assertEquals(listOf(6L), store.messages(1).map { it.seq })
    }

    @Test
    fun setPinnedMutedChangeOrderAndTotalOtherDevicePushOverrides() = runBlocking<Unit> {
        im.login("u1")
        settle()
        assertEquals(listOf(2L, 1L), store.listConversations().map { it.id })
        im.setPinned(1, true)
        im.setMuted(2, true)
        assertEquals(listOf(1L, 2L), store.listConversations().map { it.id })
        assertEquals(5L, im.totalUnread)
        val conv = server.settingsOf(2) + mapOf("muted" to false)
        rt.emit(facadePub(mapOf("event" to "conversation_changed", "action" to "settings", "conversation" to conv)))
        settle()
        assertEquals(9L, im.totalUnread)
    }

    @Test
    fun kicked3503ThenNoReconnectNoProvider() = runBlocking<Unit> {
        val kicked = collect(im.kickedOutFlow)
        im.login("u1")
        settle()
        rt.emit(ImRealtimeEvent.Disconnected(3503, "kicked"))
        rt.emit(ImRealtimeEvent.Disconnected(3500, "token"))
        settle()
        assertEquals(1, kicked.size)
        assertEquals(1, rt.connects)
        assertEquals(1, providerCalls.get())
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)
    }

    @Test
    fun refresh3500OnceAndReconnectsProviderKickedOutGoesKicked() = runBlocking<Unit> {
        val kicked = collect(im.kickedOutFlow)
        im.login("u1")
        settle()
        rt.emit(ImRealtimeEvent.Disconnected(3500, "token"))
        settle()
        assertEquals(listOf("t1", "t2"), rt.tokens)
        assertEquals(2, providerCalls.get())
        assertEquals(2, rt.connects)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)

        providerError = ImKickedOutError()
        rt.emit(ImRealtimeEvent.Disconnected(3500, "token"))
        settle()
        assertEquals(1, kicked.size)
        assertEquals(2, rt.connects)
    }

    @Test
    fun pendingToWithoutConversationSortedByTime() = runBlocking<Unit> {
        im.login("u1")
        fun local(c: String, sec: Int): ImMessage {
            val cal = Calendar.getInstance(TimeZone.getTimeZone("UTC"))
            cal.clear()
            cal.set(2026, Calendar.NOVEMBER, 23, 10, 0, sec)
            return ImMessage(
                clientMsgId = c,
                from = "u1",
                to = "u7",
                isSelf = true,
                type = "text",
                content = mapOf("text" to c),
                status = ImMessageStatus.FAILED,
                createdAt = cal.time,
            )
        }
        store.upsertMessage(local("b", 2))
        store.upsertMessage(local("a", 1))
        assertNull(im.conversationWith("u7"))
        assertEquals(listOf("a", "b"), im.pendingTo("u7").map { it.clientMsgId })
        assertTrue(im.pendingTo("u9").isEmpty())
    }

    @Test
    fun retries3500ExhaustedThenLoginSameUserRefetchesAndConnects() = runBlocking<Unit> {
        im.login("u1")
        settle()
        rt.badTokens = rt.badTokens + setOf("t1", "t2", "t3")
        rt.emit(ImRealtimeEvent.Disconnected(3500, "token"))
        settle()
        assertEquals(3, providerCalls.get())
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)

        im.login("u1")
        settle()
        assertEquals("t4", rt.tokens.last())
        assertEquals(4, providerCalls.get())
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
    }

    @Test
    fun rateCsOutOfRangeOrLongCommentThrowsArgumentNoRequest() = runBlocking<Unit> {
        im.login("u1")
        settle()
        val before = requests.size
        facadeThrows<ImArgumentError> { im.rateCs(1, 6) }
        facadeThrows<ImArgumentError> { im.rateCs(1, 5, comment = "字".repeat(201)) }
        assertEquals(before, requests.size)
    }

    @Test
    fun reportSubmitsAndReturnsIdOmittedOptionalsNotSent() = runBlocking<Unit> {
        im.login("u1")
        val r = im.report("u2", "harass", detail = "骚扰", messageIds = listOf(11L, 12L), block = true)
        assertEquals(9L, r.reportId)
        assertEquals(false, r.duplicated)
        assertEquals(
            mapOf("target" to "u2", "reason" to "harass", "detail" to "骚扰", "message_ids" to listOf(11L, 12L), "block" to true),
            ImJson.parseObject(server.reportBody),
        )
        im.report("u3", "ad")
        assertEquals(mapOf("target" to "u3", "reason" to "ad"), ImJson.parseObject(server.reportBody))
    }

    @Test
    fun leaveCsTrimsSubmitsReturnsTicketInvalidThrowsArgumentNoRequest() = runBlocking<Unit> {
        im.login("u1")
        assertEquals("T1", im.leaveCs(name = " 张三 ", phone = " 138 0000 0000 "))
        assertEquals(
            mapOf("contact_name" to "张三", "contact_phone" to "138 0000 0000"),
            ImJson.parseObject(server.leaveBody),
        )
        settle()
        val before = requests.size
        facadeThrows<ImArgumentError> { im.leaveCs(name = "张三", phone = " ") }
        facadeThrows<ImArgumentError> { im.leaveCs(phone = "12a45") }
        facadeThrows<ImArgumentError> { im.leaveCs(phone = "1234") }
        facadeThrows<ImArgumentError> { im.leaveCs(name = "字".repeat(51), phone = "13800000000") }
        facadeThrows<ImArgumentError> { im.leaveCs(email = "a".repeat(120) + "@b.cn") }
        assertEquals(before, requests.size)
    }

    @Test
    fun friendsReconcileOnlyAfterFriendsCalledRemovedClearsRemarkOldServerNoFriendsOk() = runBlocking<Unit> {
        val snaps = collect(im.friendsChangedFlow)
        im.login("u1")
        settle()
        assertTrue(requests.none { it.contains("/friends") })
        assertTrue(im.friends().isEmpty())
        settle()
        assertEquals("老九", im.friend("u9")?.remark)
        assertEquals("老九", im.conversations().first().peer.remark)
        assertEquals(listOf("u9"), snaps.last().map { it.userId })

        rt.emit(facadePub(mapOf("event" to "friend_changed", "action" to "removed", "friend" to mapOf("user_id" to "u9"))))
        settle()
        assertNull(im.friend("u9"))
        assertEquals("", im.conversations().first().peer.remark)

        server.friendsServer = false
        rt.emit(ImRealtimeEvent.Connected)
        settle()
        assertTrue(im.conversations().isNotEmpty())
    }

    // iOS 片 7 留下的建议：同一条消息发送成功后推送再到，本地只存一条（走真 ImSync）。
    @Test
    fun sentMessageThenSamePushStoresOnce() = runBlocking<Unit> {
        im.login("u1")
        settle()
        val news = collect(im.newMessageFlow)
        val sent = im.sendText(to = "u9", text = "hi")
        assertEquals(ImMessageStatus.SENT, sent.status)
        assertEquals(6L, sent.seq)
        val raw = facadeMsg(1, 6) + mapOf(
            "id" to sent.id!!,
            "from" to "u1",
            "content" to mapOf("text" to "hi"),
            "client_msg_id" to sent.clientMsgId,
        )
        rt.emit(facadePub(mapOf("event" to "message", "conversation_id" to 1L, "seq" to 6L, "message" to raw)))
        settle()
        assertEquals(1, store.messages(1).count { it.clientMsgId == sent.clientMsgId })
        assertTrue(store.unconfirmedMessages("u9").isEmpty())
        assertTrue(news.isEmpty())
        assertEquals("hi", store.getConversation(1)!!.lastMessage!!.preview)
    }
}
