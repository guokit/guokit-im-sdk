// 对应 Dart：flutter/test/api_test.dart；iOS：ApiTests.swift
// Dart 用 MockClient 拦 HTTP，这里给 OkHttpClient 挂一个 Interceptor 直接回响应（不出网）。
// 末尾四条（上传、超时、坏响应与登出作废、按路径读文件）照 iOS 的补充：上传与读文件的实现方式与 Dart 不同，单独验一次。
// org.json 在 JVM 单测里只有桩，跑在 Robolectric 上。
package io.github.guokit.im

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.util.Collections
import java.util.Date
import java.util.concurrent.atomic.AtomicInteger
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** 处理函数拿到请求与请求体，返回状态码与响应体。 */
private typealias Handler = (Request, ByteArray) -> Pair<Int, String>

private fun res(body: Map<String, Any?>, status: Int = 200): Pair<Int, String> =
    status to ImJson.toOrg(body).toString()

private fun bodyJson(b: ByteArray): Map<String, Any?> = ImJson.parseObject(String(b, Charsets.UTF_8))

private val week: Date get() = Date(System.currentTimeMillis() + 7 * 86_400_000L)

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ApiTest {
    private fun client(handler: Handler): OkHttpClient = OkHttpClient.Builder()
        .addInterceptor { chain ->
            val req = chain.request()
            val buf = Buffer()
            req.body?.writeTo(buf)
            // 断言失败等异常包成 IOException，测试里表现为 NETWORK 错误（信息里带原因），不冲垮 OkHttp 线程。
            val (status, text) = try {
                handler(req, buf.readByteArray())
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

    private fun makeApi(
        base: String = "https://im.example.com",
        tokens: TokenManager = TokenManager({ ImToken("t", week) }),
        timeout: Duration = 15.seconds,
        handler: Handler,
    ): ImApi = ImApi(base, tokens, client(handler), timeout = timeout)

    private suspend fun assertApiError(code: String, status: Int? = null, f: suspend () -> Any?): ImApiError {
        try {
            f()
        } catch (e: ImApiError) {
            assertEquals(code, e.code)
            if (status != null) assertEquals(status, e.httpStatus)
            return e
        }
        fail("应抛 ImApiError($code)")
        throw AssertionError()
    }

    @Test
    fun `两个请求同时 401 只调一次 provider，且都在重试后成功`() = runBlocking {
        val calls = AtomicInteger(0)
        // 第一次给出 old（服务端已判失效），之后给 fresh。
        val tokens = TokenManager({
            val n = calls.incrementAndGet()
            delay(10)
            ImToken(if (n == 1) "old" else "fresh", week)
        })
        tokens.current()

        val api = makeApi("https://im.example.com/", tokens = tokens) { req, _ ->
            assertEquals("https://im.example.com/api/im/v1/unread", req.url.toString())
            if (req.header("Authorization") == "Bearer fresh") {
                res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("total" to 5)))
            } else {
                res(mapOf("code" to "IM_TOKEN_INVALID", "message" to "令牌无效", "data" to emptyMap<String, Any?>()), 401)
            }
        }

        val r = listOf(async { api.unread() }, async { api.unread() }).awaitAll()
        assertEquals(listOf(5L, 5L), r)
        assertEquals(2, calls.get()) // 1 次初取 + 并发 401 共享的 1 次换新
    }

    @Test
    fun `加好友带名片发 source 与 card_message_id，不带不发；名片开关只发 add_by_card`() = runBlocking {
        val bodies = Collections.synchronizedList(mutableListOf<Map<String, Any?>>())
        val api = makeApi { req, body ->
            bodies += bodyJson(body)
            val data = if (req.method == "POST") mapOf("status" to "pending", "request_id" to 7L) else emptyMap<String, Any?>()
            res(mapOf("code" to 0, "message" to "ok", "data" to data))
        }
        val r = api.addFriend("u1003", message = "我是张三", cardMessageId = 9001L)
        assertEquals(7L, r.requestId)
        assertEquals("card", bodies[0]["source"])
        assertEquals(9001L, (bodies[0]["card_message_id"] as Number).toLong())
        api.addFriend("u1003")
        assertEquals(mapOf("target" to "u1003"), bodies[1])
        api.setFriendAddByCard(false)
        assertEquals(mapOf("add_by_card" to false), bodies[2])
    }

    @Test
    fun `查人命中与没找到，黑名单带昵称头像`() = runBlocking<Unit> {
        val api = makeApi { req, _ ->
            if (req.url.encodedPath.endsWith("/blocks")) {
                return@makeApi res(mapOf("code" to 0, "message" to "ok", "data" to mapOf(
                    "items" to listOf(
                        mapOf("user_id" to "u3", "created_at" to "2026-12-06 10:00:00", "nickname" to "张三", "avatar_url" to "https://a/3.png"),
                        mapOf("user_id" to "u4", "created_at" to "2026-12-06 10:00:00"),
                    ),
                    "has_more" to false,
                )))
            }
            val user = if (req.url.queryParameter("q") == "zs") {
                mapOf("user_id" to "u3", "nickname" to "张三", "matched_by" to "search_key", "is_friend" to true)
            } else null
            res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("user" to user)))
        }
        assertEquals(ImUserSearchResult("u3", "张三", "", "search_key", isFriend = true, isSelf = false), api.searchUser("zs"))
        assertNull(api.searchUser("nobody"))
        val b = api.blocks()
        assertEquals(listOf("张三", ""), b.items.map { it.nickname })
        assertEquals(listOf("https://a/3.png", ""), b.items.map { it.avatarUrl })
    }

    @Test
    fun `业务失败抛带 code 的 ImApiError`() = runBlocking {
        val api = makeApi { _, body ->
            assertEquals("c1", bodyJson(body)["client_msg_id"])
            res(mapOf("code" to "IM_BLOCKED", "message" to "对方已将你拉黑", "data" to emptyMap<String, Any?>()))
        }
        val e = assertApiError("IM_BLOCKED", 200) {
            api.sendMessage(to = "u2", type = "text", content = mapOf("text" to "hi"), clientMsgId = "c1")
        }
        assertFalse(e.isTemporary)
    }

    @Test
    fun `客服主体：客服号换算；接待状态带 service_id，默认不带`() = runBlocking {
        assertEquals("@cs", csUserId())
        assertEquals("@cs:shop_1", csUserId("shop_1"))
        assertEquals("", csServiceId("@cs"))
        assertEquals("shop_1", csServiceId("@cs:shop_1"))
        assertNull(csServiceId("u1"))
        val seen = Collections.synchronizedList(mutableListOf<String>())
        val api = makeApi { req, _ ->
            seen += req.url.toString()
            res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("status" to "active", "session_id" to 1, "queue_position" to 0)))
        }
        api.csState()
        api.csState(serviceId = "shop_1")
        assertEquals(
            listOf(
                "https://im.example.com/api/imcs/v1/state",
                "https://im.example.com/api/imcs/v1/state?service_id=shop_1",
            ),
            seen.toList(),
        )
    }

    @Test
    fun `转人工走 imcs 的 handoff；不认识的状态按 none`() = runBlocking {
        var status = "bot"
        val seen = Collections.synchronizedList(mutableListOf<String>())
        val api = makeApi { req, _ ->
            seen += "${req.method} ${req.url.encodedPath}"
            if (req.method == "POST") status = "queued"
            res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("status" to status, "session_id" to 1, "queue_position" to 0)))
        }
        assertEquals(ImCsStatus.BOT, api.csState().status)
        assertEquals(ImCsStatus.QUEUED, api.csHandoff().status)
        status = "someday"
        assertEquals(ImCsStatus.NONE, api.csState().status)
        assertEquals("POST /api/imcs/v1/handoff", seen[1])
    }

    @Test
    fun `没有坐席在时留联系方式：状态字段、请求体、单号与错误`() = runBlocking {
        var data: Map<String, Any?> = mapOf("status" to "queued", "session_id" to 1, "queue_position" to 1)
        val bodies = Collections.synchronizedList(mutableListOf<ByteArray>())
        var mode = "ok"
        val api = makeApi { req, body ->
            if (req.method == "GET") {
                return@makeApi res(mapOf("code" to 0, "message" to "ok", "data" to data))
            }
            assertEquals("/api/imcs/v1/leave", req.url.encodedPath)
            bodies += body
            when (mode) {
                "ok" -> res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("ticket_no" to "T20261124123456")))
                "off" -> res(mapOf("code" to "VALIDATION", "message" to "没有开启留言", "data" to emptyMap<String, Any?>()), 404)
                else -> res(mapOf("code" to "IM_RATE_LIMITED", "message" to "太频繁了", "data" to emptyMap<String, Any?>()))
            }
        }
        // 旧服务端不给这两个字段
        var st = api.csState()
        assertEquals(listOf(true, false, false), listOf(st.agentsOnline, st.leaveEnabled, st.canLeave))
        data = data + mapOf("agents_online" to false, "leave_enabled" to true)
        st = api.csState()
        assertEquals(listOf(false, true, true), listOf(st.agentsOnline, st.leaveEnabled, st.canLeave))
        data = data + mapOf("status" to "none")
        assertFalse(api.csState().canLeave)

        assertEquals("T20261124123456", api.csLeave(name = "张三", phone = "13800000000", email = ""))
        assertEquals(1, bodies.size)
        assertEquals(mapOf("contact_name" to "张三", "contact_phone" to "13800000000"), bodyJson(bodies[0]))
        mode = "off"
        assertApiError("VALIDATION", 404) { api.csLeave(email = "a@b.cn") }
        mode = "limit"
        assertApiError("IM_RATE_LIMITED") { api.csLeave(email = "a@b.cn") }
        Unit
    }

    @Test
    fun `客服接口走 imcs 前缀：取状态、评价，「无法评价」抛 VALIDATION`() = runBlocking {
        val seen = Collections.synchronizedList(mutableListOf<String>())
        val api = makeApi { req, body ->
            seen += "${req.method} ${req.url}"
            if (req.method == "GET") {
                return@makeApi res(
                    mapOf("code" to 0, "message" to "ok", "data" to mapOf("status" to "queued", "session_id" to 305, "queue_position" to 2)),
                )
            }
            val b = bodyJson(body)
            if (b["rating"] == 5L) {
                assertEquals(mapOf("rating" to 5L, "comment" to "很及时"), b)
                return@makeApi res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("id" to 305)))
            }
            res(mapOf("code" to "VALIDATION", "message" to "无法评价", "data" to emptyMap<String, Any?>()), 400)
        }

        val st = api.csState()
        assertEquals(ImCsStatus.QUEUED, st.status)
        assertEquals(305L, st.sessionId)
        assertEquals(2, st.queuePosition)
        api.csRate(305, 5, comment = "很及时")
        assertApiError("VALIDATION") { api.csRate(305, 4) }
        assertEquals(
            listOf(
                "GET https://im.example.com/api/imcs/v1/state",
                "POST https://im.example.com/api/imcs/v1/sessions/305/rating",
                "POST https://im.example.com/api/imcs/v1/sessions/305/rating",
            ),
            seen.toList(),
        )
    }

    // MARK: - 补充（Dart 没有，照 iOS）

    @Test
    fun `上传：multipart 格式、进度，401 后重新取流重发`() = runBlocking {
        data class Seen(val kind: String, val name: String, val size: Int)
        val uploads = Collections.synchronizedList(mutableListOf<Seen>())
        val api = makeApi { req, body ->
            val ct = req.body!!.contentType().toString()
            val boundary = ct.substringAfter("boundary=")
            val s = String(body, Charsets.UTF_8)
            val kind = s.substringAfter("name=\"kind\"\r\n\r\n").substringBefore("\r\n")
            val name = s.substringAfter("filename=\"").substringBefore("\"")
            // 文件字节：文件头之后到结尾分隔符之前（前导是 ASCII + UTF-8 文件名，按字节算）
            val head = "\"\r\n\r\n".toByteArray()
            val tail = "\r\n--$boundary--\r\n".toByteArray()
            val fnAt = indexOf(body, "filename=".toByteArray(), 0)
            val start = indexOf(body, head, fnAt) + head.size
            assertTrue(body.copyOfRange(body.size - tail.size, body.size).contentEquals(tail))
            assertEquals(body.size.toLong(), req.body!!.contentLength())
            uploads += Seen(kind, name, body.size - tail.size - start)
            if (uploads.size == 1) {
                res(mapOf("code" to "IM_TOKEN_INVALID", "message" to "令牌无效", "data" to emptyMap<String, Any?>()), 401)
            } else {
                res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("attachment_id" to 55, "url" to "https://im/preview", "ticket" to "tk")))
            }
        }
        val opens = AtomicInteger(0)
        val progress = Collections.synchronizedList(mutableListOf<Pair<Long, Long>>())
        val up = api.upload(
            { opens.incrementAndGet(); ImUploadBody.bytes(ByteArray(200_000) { 7 }) },
            filename = "合同.pdf",
            kind = "file",
            onProgress = { s, t -> progress += s to t },
        )
        assertEquals(55L, up.attachmentId)
        assertEquals("https://im/preview", up.url)
        assertEquals("tk", up.ticket)
        assertEquals(2, opens.get())
        assertEquals(listOf("file", "file"), uploads.map { it.kind })
        assertEquals(listOf("合同.pdf", "合同.pdf"), uploads.map { it.name })
        assertEquals(listOf(200_000, 200_000), uploads.map { it.size })
        val p = progress.toList()
        assertTrue(p.size > 2)
        assertTrue(p.first().first < 200_000)
        assertEquals(200_000L, p.last().first)
        assertEquals(200_000L, p.last().second)
    }

    @Test
    fun `超时抛 NETWORK`() = runBlocking {
        val api = makeApi(timeout = 200.milliseconds) { _, _ ->
            Thread.sleep(500)
            res(mapOf("code" to 0, "message" to "ok", "data" to mapOf("total" to 1)))
        }
        val e = assertApiError("NETWORK", 0) { api.unread() }
        assertTrue(e.isNetwork)
        assertTrue(e.message.contains("超时"))
    }

    @Test
    fun `坏响应抛 BAD_RESPONSE，登出作废后抛 ImStateError`() = runBlocking {
        val api = makeApi { _, _ -> 502 to "<html>bad gateway</html>" }
        assertApiError("BAD_RESPONSE", 502) { api.unread() }
        api.invalidate()
        try {
            api.unread()
            fail("登出后应抛 ImStateError")
        } catch (e: ImStateError) {
            // 预期
        }
        Unit
    }

    @Test
    fun `按路径读文件：整文件分块流出，不存在的文件在读时抛`() = runBlocking {
        val f = File.createTempFile("api-test-", ".bin")
        try {
            f.writeBytes(ByteArray(150_000) { 1 })
            assertEquals(150_000L, ImFileReader.fileLength(f.path))
            val sizes = mutableListOf<Int>()
            ImFileReader.openFile(f.path).use { input ->
                val buf = ByteArray(ImFileReader.CHUNK_SIZE)
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    sizes += n
                }
            }
            assertEquals(listOf(65536, 65536, 150_000 - 131_072), sizes)
            val missing = ImFileReader.openFile(f.path + ".missing") // 惰性：打开不抛
            try {
                missing.read(ByteArray(16))
                fail("不存在的文件应在读时抛错")
            } catch (e: IOException) {
                // 预期
            }
        } finally {
            f.delete()
        }
        Unit
    }

    private fun indexOf(hay: ByteArray, needle: ByteArray, from: Int): Int {
        outer@ for (i in from..hay.size - needle.size) {
            for (j in needle.indices) if (hay[i + j] != needle[j]) continue@outer
            return i
        }
        return -1
    }
}
