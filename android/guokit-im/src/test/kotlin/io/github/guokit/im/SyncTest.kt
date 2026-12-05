// 对应 Dart：flutter/test/facade_test.dart、switch_test.dart 里的对账用例（Flutter 没有单独的 sync_test）；iOS：SyncTests.swift
// 直接测 ImSync：MemoryImStore + OkHttp Interceptor 拦 HTTP。辅助函数都带 sync 前缀，避免与别的测试文件撞名。
// org.json 在 JVM 单测里只有桩，跑在 Robolectric 上。
package io.github.guokit.im

import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.Collections
import java.util.Date

private fun syncOk(data: Any?): Pair<Int, Map<String, Any?>> = 200 to mapOf("code" to 0, "message" to "ok", "data" to data)

private fun syncNotFound(k: String): Pair<Int, Map<String, Any?>> =
    404 to mapOf("code" to "IM_NOT_FOUND", "message" to k, "data" to null)

private fun syncMsg(seq: Long, conv: Long = 1, type: String = "text"): Map<String, Any?> = mapOf(
    "id" to 10 + seq,
    "client_msg_id" to "c$seq",
    "conversation_id" to conv,
    "seq" to seq,
    "from" to "u2",
    "type" to type,
    "content" to if (type == "text") mapOf("text" to "m$seq") else mapOf("by" to "u2"),
    "created_at" to "2026-12-05 10:00:0$seq",
)

private fun syncConv(id: Long, peer: String, maxSeq: Long): Map<String, Any?> = mapOf(
    "conversation_id" to id,
    "type" to "c2c",
    "peer" to mapOf("user_id" to peer),
    "max_seq" to maxSeq,
    "read_seq" to 0L,
    "last_msg_at" to "2026-12-05 10:00:00",
    "last_message" to mapOf(
        "seq" to maxSeq,
        "from" to peer,
        "type" to "text",
        "preview" to "m",
        "created_at" to "2026-12-05 10:00:00",
    ),
)

/** 离线期间：会话 1 来了 seq 4、5；会话 2 被别的设备删了；seq 3 被撤回。 */
private fun syncOfflineServer(k: String): Pair<Int, Map<String, Any?>> = when (k) {
    "/conversations?limit=50" ->
        syncOk(mapOf("items" to listOf(syncConv(1, "u2", 5)), "next_cursor" to ""))
    "/conversations/changes?limit=200" -> syncOk(
        mapOf(
            "items" to listOf(mapOf("conversation_id" to 2L, "clear_seq" to 2L, "visible" to false, "muted" to false)),
            "next_cursor" to "c1",
            "has_more" to false,
        ),
    )
    "/recalls?limit=200" -> syncOk(
        mapOf(
            "items" to listOf(
                mapOf("conversation_id" to 1L, "message_id" to 13L, "seq" to 3L, "message" to syncMsg(3, type = "recalled")),
            ),
            "next_cursor" to "r1",
            "has_more" to false,
        ),
    )
    "/conversations/changes?cursor=c1&limit=200" ->
        syncOk(mapOf("items" to emptyList<Any?>(), "next_cursor" to "c1", "has_more" to false))
    "/recalls?cursor=r1&limit=200" ->
        syncOk(mapOf("items" to emptyList<Any?>(), "next_cursor" to "r1", "has_more" to false))
    // 补拉分两页，第二页从上一页最后一条的 seq 接着拉。
    "/conversations/1/messages?after_seq=3&limit=100" ->
        syncOk(mapOf("items" to listOf(syncMsg(4)), "has_more" to true))
    "/conversations/1/messages?after_seq=4&limit=100" ->
        syncOk(mapOf("items" to listOf(syncMsg(5)), "has_more" to false))
    else -> syncNotFound(k)
}

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SyncTest {
    private lateinit var store: MemoryImStore
    private val requests: MutableList<String> = Collections.synchronizedList(mutableListOf())
    private val events: MutableList<String> = Collections.synchronizedList(mutableListOf())

    @Before
    fun setUp() = runBlocking {
        store = MemoryImStore()
        store.open("u1")
        // 本地：会话 1 已拉到 seq 3；会话 2 待被别的设备删除。
        store.upsertConversations(
            listOf(
                ImConversation.fromServer(syncConv(1, "u2", 3)),
                ImConversation.fromServer(syncConv(2, "u3", 2)),
            ),
        )
        store.upsertMessages((1L..3L).map { ImMessage.fromServer(syncMsg(it), me = "u1", peerId = "u2") })
        store.setSyncedSeq(1, 3)
        Unit
    }

    /** 请求记成「路径?查询」，路径去掉 /api/im/v1 前缀。 */
    private fun makeSync(
        provider: ImTokenProvider = { ImToken("t", Date(System.currentTimeMillis() + 86_400_000L)) },
        handler: (String) -> Pair<Int, Map<String, Any?>>,
    ): ImSync {
        val client = OkHttpClient.Builder()
            .addInterceptor { chain ->
                val req = chain.request()
                val path = req.url.encodedPath.removePrefix(ImApi.PREFIX)
                val k = req.url.encodedQuery?.let { "$path?$it" } ?: path
                requests += k
                val (status, body) = handler(k)
                Response.Builder()
                    .request(req)
                    .protocol(Protocol.HTTP_1_1)
                    .code(status)
                    .message("")
                    .body(ImJson.stringify(body).toResponseBody("application/json; charset=utf-8".toMediaType()))
                    .build()
            }
            .build()
        val api = ImApi("https://im.example.com", TokenManager(provider), client)
        return ImSync(
            api = api,
            store = store,
            me = "u1",
            onNewMessage = { events += "new:${it.seq}" },
            onMessageUpdated = { events += "updated:${it.seq}:${it.type}" },
            onChanged = { events += "changed" },
            onError = { events += "error:$it" },
            onTyping = { id, from, _ -> events += "typing:$id:$from" },
        )
    }

    @Test
    fun `对账四步按顺序走并推进游标`() = runBlocking {
        val sync = makeSync(handler = ::syncOfflineServer)
        sync.reconcile().join()

        assertEquals(
            listOf(
                "/conversations?limit=50",
                "/conversations/changes?limit=200",
                "/recalls?limit=200",
                "/conversations/1/messages?after_seq=3&limit=100",
                "/conversations/1/messages?after_seq=4&limit=100",
            ),
            requests.toList(),
        )
        assertEquals(listOf("updated:3:recalled", "new:4", "new:5", "changed"), events.toList())
        assertEquals("c1", store.changesCursor())
        assertEquals("r1", store.recallsCursor())
        assertEquals(5L, store.syncedSeq(1))
        assertEquals(true, store.getMessageById(13)?.isRecalled)
        assertNull(store.getConversation(2))
        // 删除前发出、删除后才回来的旧消息不能把会话建回来。
        sync.ingest(2, listOf(syncMsg(2, conv = 2)), notify = true)
        assertNull(store.getConversation(2))

        // 第二次对账：增量从存下的游标接着拉；会话列表没有前进，不再补拉。
        sync.reconcile().join()
        assertEquals(
            listOf(
                "/conversations?limit=50",
                "/conversations/changes?cursor=c1&limit=200",
                "/recalls?cursor=r1&limit=200",
            ),
            requests.drop(5),
        )
    }

    @Test
    fun `推送跳号时先补拉中间段`() = runBlocking {
        val sync = makeSync { k ->
            if (k == "/conversations/1/messages?after_seq=3&limit=100") {
                syncOk(mapOf("items" to listOf(syncMsg(4), syncMsg(5)), "has_more" to false))
            } else {
                syncNotFound(k)
            }
        }
        sync.handlePush(mapOf("event" to "message", "conversation_id" to 1L, "seq" to 6L, "message" to syncMsg(6))).join()

        assertEquals(listOf("/conversations/1/messages?after_seq=3&limit=100"), requests.toList())
        assertEquals(listOf("new:4", "new:5", "new:6", "changed"), events.toList())
        assertEquals(6L, store.syncedSeq(1))
    }

    @Test
    fun `老服务端没有增量接口照常补拉，被踢交给 onError`() = runBlocking {
        // 增量接口 404 被容错，补拉照常。
        val sync = makeSync { k ->
            if (k.startsWith("/conversations/changes") || k.startsWith("/recalls")) syncNotFound(k) else syncOfflineServer(k)
        }
        sync.reconcile().join()
        assertEquals(listOf("new:4", "new:5", "changed"), events.toList())
        assertNull(store.changesCursor())

        // 令牌回调判定被踢：任务失败只交给 onError。
        val kicked = makeSync(provider = { throw ImKickedOutError() }) { syncOk(emptyMap<String, Any?>()) }
        kicked.reconcile().join()
        assertEquals("error:${ImKickedOutError()}", events.last())
    }
}
