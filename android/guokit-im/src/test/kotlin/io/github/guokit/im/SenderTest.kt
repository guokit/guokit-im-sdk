// 对应 Dart：flutter/test/sender_test.dart；iOS：SenderTests.swift
//
// 与 Dart 的不可直译处（同 iOS）：
// - Dart 经门面 `GuokitIm` 调发送；门面是片 8，现在还没有，这里直接测 `ImSender`，门面的几处读法换成等价的存储调用：
//   `pendingToGroup` / `pendingTo` → `unconfirmedGroupMessages` / `unconfirmedMessages`，`conversationWith` → `conversationByPeer`，
//   `onSendProgress` → 注入的 `onProgress`。
// - 「同条推送再到」Dart 经假长连接发推送、走同步层入库；同步层是片 6，这里用 `senderIngest`（照 `sync.ingest` 的入库与
//   「新消息」判定）直接喂同一条服务端消息。附件链接重拉注入的也是它。
// - 「杀进程再进来」Dart 是 logout + login；这里关库再开库（遗留 sending 改 failed 的逻辑在存储层）并新建一个 `ImSender`（内存字节丢失）。
// - Dart 用 MockClient 拦 HTTP，这里给 OkHttpClient 挂 Interceptor；断网用抛 `IOException`。
// org.json 与 BitmapFactory 在 JVM 单测里只有桩，跑在 Robolectric 上。
package io.github.guokit.im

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
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Base64
import java.util.Collections
import java.util.Date

private data class SenderUpload(val kind: String, val name: String, val size: Int)

private val senderPng: ByteArray = Base64.getDecoder().decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==",
)

private fun senderRes(body: Map<String, Any?>, status: Int = 200): Pair<Int, String> =
    status to ImJson.toOrg(body).toString()

private fun senderOk(data: Any?): Pair<Int, String> = senderRes(mapOf("code" to 0, "message" to "ok", "data" to data))

private fun senderError(code: String, status: Int): Pair<Int, String> =
    senderRes(mapOf("code" to code, "message" to "不行", "data" to emptyMap<String, Any?>()), status)

private fun senderNetworkDown(): IOException = IOException("断网")

/** 解析 multipart 上传：类型、文件名、请求体里的文件字节数。 */
private fun senderParseUpload(body: ByteArray): SenderUpload {
    val s = String(body, Charsets.ISO_8859_1)
    val kind = Regex("name=\"kind\"\r\n\r\n(\\w+)\r\n").find(s)!!.groupValues[1]
    val file = Regex("name=\"file\"; filename=\"([^\"]*)\"\r\n\r\n").find(s)!!
    val name = String(file.groupValues[1].toByteArray(Charsets.ISO_8859_1), Charsets.UTF_8)
    return SenderUpload(kind, name, s.lastIndexOf("\r\n--") - (file.range.last + 1))
}

/** 照 Dart `ImSync.ingest` 的入库与「新消息」判定（不含撤回与群变动的分支，发送测试用不到）。 */
private suspend fun senderIngest(
    store: ImStore,
    conversationId: Long,
    raw: List<ImRawMap>,
    notify: Boolean,
    news: MutableList<ImMessage>,
) {
    val conv = store.getConversation(conversationId)
    val msgs = raw.map { ImMessage.fromServer(it, me = "u1", peerId = conv?.peer?.userId) }
    for (r in store.upsertMessages(msgs)) {
        if (r.inserted && notify) news += r.message
    }
}

private suspend fun senderThrowsArgument(f: suspend () -> Any?) {
    try {
        f()
    } catch (e: ImArgumentError) {
        return
    } catch (e: Exception) {
        fail("应抛 ImArgumentError，实际 $e")
    }
    fail("应抛 ImArgumentError")
}

private val senderWeek: Date get() = Date(System.currentTimeMillis() + 7 * 86_400_000L)

private val hours21Ago: Date get() = Date(System.currentTimeMillis() - 21 * 3_600_000L)

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SenderTest {
    private lateinit var store: MemoryImStore
    private lateinit var api: ImApi
    private lateinit var sender: ImSender

    /** POST /messages 的请求体。 */
    private val sent = Collections.synchronizedList(mutableListOf<Map<String, Any?>>())

    @Volatile
    private var lastServerMsg: Map<String, Any?> = emptyMap()

    /** POST /upload 的请求。 */
    private val uploads = Collections.synchronizedList(mutableListOf<SenderUpload>())

    /** 返回非 null 即以它作上传响应；抛错即断网。 */
    @Volatile
    private var onUpload: ((String) -> Pair<Int, String>?)? = null

    @Volatile
    private var mode = "ok"
    private var seq = 0
    private val progress = Collections.synchronizedList(mutableListOf<ImSendProgress>())
    private val news = Collections.synchronizedList(mutableListOf<ImMessage>())
    private var dir: File? = null

    private fun handle(req: Request, body: ByteArray): Pair<Int, String> {
        val path = req.url.encodedPath
        if (path.endsWith("/upload")) {
            val up = senderParseUpload(body)
            uploads += up
            onUpload?.invoke(up.kind)?.let { return it }
            return senderOk(
                mapOf(
                    "attachment_id" to if (up.name == "cover.jpg") 66 else 55,
                    "url" to "https://im/preview",
                    "ticket" to "tk",
                ),
            )
        }
        if (path.endsWith("/messages") && req.method == "POST") {
            val raw = ImJson.parseObject(String(body, Charsets.UTF_8))
            sent += raw
            when (mode) {
                "network" -> throw senderNetworkDown()
                "muted" -> return senderError("IM_GROUP_MUTED", 200)
                "blocked" -> return senderRes(
                    mapOf("code" to "IM_BLOCKED", "message" to "对方已将你拉黑", "data" to emptyMap<String, Any?>()),
                )
            }
            @Suppress("UNCHECKED_CAST")
            val content = LinkedHashMap(raw["content"] as Map<String, Any?>)
            if (content.remove("ticket") != null) content["url"] = "https://im/old"
            val type = raw["type"] as String
            if (type == "file" || type == "video") content["size"] = 2048L
            if (type == "video") {
                content["cover_url"] = if (content.remove("cover_ticket") == null) "" else "https://im/cover-old"
                if (content["cover_attachment_id"] == null) content["cover_attachment_id"] = 0L
            }
            seq++
            val m = linkedMapOf<String, Any?>(
                "id" to 1000L + seq,
                "conversation_id" to 1L,
                "seq" to seq.toLong(),
                "from" to "u1",
                "type" to type,
                "content" to content,
                "client_msg_id" to raw["client_msg_id"],
                "created_at" to "2026-11-20 10:00:00",
            )
            raw["group_id"]?.let { m["group_id"] = it }
            lastServerMsg = m
            return senderOk(m)
        }
        if (path.endsWith("/conversations/1/messages")) {
            val m = LinkedHashMap(lastServerMsg)
            @Suppress("UNCHECKED_CAST")
            m["content"] = LinkedHashMap(m["content"] as Map<String, Any?>).apply { put("url", "https://im/new") }
            return senderOk(mapOf("items" to listOf(m), "has_more" to false))
        }
        return senderOk(mapOf("items" to emptyList<Any?>(), "next_cursor" to ""))
    }

    private fun client(): OkHttpClient = OkHttpClient.Builder()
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

    @Before
    fun setUp() = runBlocking {
        api = ImApi("https://im.example.com", TokenManager({ ImToken("t", senderWeek) }), client())
        store = MemoryImStore()
        store.open("u1")
        sender = makeSender()
    }

    @After
    fun tearDown() {
        dir?.deleteRecursively()
    }

    private fun makeSender(): ImSender = ImSender(
        api = api,
        store = store,
        ingest = { id, raw -> senderIngest(store, id, raw, notify = false, news) },
        me = "u1",
        onUpdated = {},
        onSnapshot = {},
        onKickedOut = {},
        onProgress = { progress += it },
    )

    /** 杀掉进程再进来：本地库还在，内存里的字节没了。 */
    private suspend fun relogin() {
        store.close()
        store.open("u1")
        sender = makeSender()
    }

    @Suppress("UNCHECKED_CAST")
    private val sentContent: Map<String, Any?>? get() = sent.lastOrNull()?.get("content") as Map<String, Any?>?

    @Test
    fun `群消息：带 group_id 与 at、to 为空串；被禁言是 rejected、按群查得到；单聊带 at 抛 ImArgumentError`() = runBlocking {
        val m = sender.sendText("", "@u2 看下", groupId = "G1", at = listOf("u2"))
        assertEquals(1, sent.size)
        assertEquals("G1", sent.single()["group_id"])
        assertTrue(!sent.single().containsKey("to"))
        assertEquals(mapOf("text" to "@u2 看下", "at" to listOf("u2")), sent.single()["content"])
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals("", m.to)
        assertEquals("G1", m.groupId)
        mode = "muted"
        val r = sender.sendText("", "x", groupId = "G1")
        assertEquals(ImMessageStatus.REJECTED, r.status)
        assertEquals("IM_GROUP_MUTED", r.errorCode)
        assertEquals(listOf(r.clientMsgId), store.unconfirmedGroupMessages("g1").map { it.clientMsgId })
        assertTrue(store.unconfirmedMessages("").isEmpty())
        senderThrowsArgument { sender.sendText("u2", "x", at = listOf("u3")) }
    }

    @Test
    fun `sendUserCard 只发 user_id，单聊与群聊都行；回来的快照能读到名片`() = runBlocking {
        val m = sender.sendUserCard("u2", "u3")
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals("user_card", sent.single()["type"])
        assertEquals("u2", sent.single()["to"])
        assertEquals(mapOf("user_id" to "u3"), sentContent)
        assertEquals("u3", m.userCard?.userId)
        sender.sendUserCard("", "u3", groupId = "G1")
        assertEquals("G1", sent.last()["group_id"])
        assertTrue(!sent.last().containsKey("to"))
    }

    @Test
    fun `sendText 成功只存一条，同条推送再到仍一条`() = runBlocking {
        val m = sender.sendText("u2", "hi")
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals(1L, m.seq)
        assertEquals("u2", m.to)
        // 同一条以推送再到
        senderIngest(store, 1, listOf(lastServerMsg), notify = true, news)
        assertEquals(1, store.messages(1).size)
        assertTrue(store.unconfirmedMessages("u2").isEmpty())
        assertTrue(news.isEmpty())
        assertEquals("hi", store.conversationByPeer("u2")?.lastMessage?.preview)
    }

    @Test
    fun `网络失败 → failed → resend 沿用原 clientMsgId 后 sent；IM_BLOCKED → rejected`() = runBlocking {
        mode = "network"
        val failed = sender.sendText("u2", "hi")
        assertEquals(ImMessageStatus.FAILED, failed.status)
        assertEquals("NETWORK", failed.errorCode)
        mode = "ok"
        val ok = sender.resend(failed)
        assertEquals(ImMessageStatus.SENT, ok.status)
        assertEquals(failed.clientMsgId, ok.clientMsgId)
        assertEquals(1, sent.map { it["client_msg_id"] }.toSet().size)

        mode = "blocked"
        val r = sender.sendText("u2", "again")
        assertEquals(ImMessageStatus.REJECTED, r.status)
        assertEquals("IM_BLOCKED", r.errorCode)
        senderThrowsArgument { sender.resend(r) }
    }

    @Test
    fun `sendImage 字节版上传后发送；链接超过 20 小时 imageUrl 重拉`() = runBlocking {
        val m = sender.sendImage("u2", senderPng, filename = "a.png")
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals(mapOf("attachment_id" to 55L, "ticket" to "tk", "width" to 1L, "height" to 1L), sentContent)
        assertEquals("https://im/old", sender.imageUrl(m))

        store.upsertMessage(m.copy(urlFetchedAt = hours21Ago))
        assertEquals("https://im/new", sender.imageUrl(m))
    }

    @Test
    fun `sendVoice 字节版上传后发送带时长；时长越界抛 ImArgumentError`() = runBlocking {
        val m = sender.sendVoice("u2", senderPng, 2.6)
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals(mapOf("attachment_id" to 55L, "ticket" to "tk", "duration" to 3L), sentContent)
        assertEquals(3L, m.voiceDuration)
        assertEquals("https://im/old", sender.voiceUrl(m))
        assertNull(sender.imageUrl(m))
        assertEquals("[语音]", store.conversationByPeer("u2")?.lastMessage?.preview)
        senderThrowsArgument { sender.sendVoice("u2", senderPng, 61.0) }
    }

    @Test
    fun `语音网络失败后重发：不丢时长`() = runBlocking {
        mode = "network"
        val f = sender.sendVoice("u2", senderPng, 5.0)
        assertEquals(ImMessageStatus.FAILED, f.status)
        mode = "ok"
        val ok = sender.resend(f)
        assertEquals(ImMessageStatus.SENT, ok.status)
        assertEquals(5L, sentContent?.get("duration"))
    }

    // MARK: - 文件与视频

    private fun file(name: String, size: Int = 200_000): File =
        File(tempDir(), name).apply { writeBytes(ByteArray(size)) }

    private fun tempDir(): File = dir ?: Files.createTempDirectory("guokit_im").toFile().also { dir = it }

    private suspend fun video(cover: ByteArray? = null): ImMessage =
        sender.sendVideo("u2", file("a.mov"), duration = 12.6, width = 1080, height = 1920, coverBytes = cover)

    @Test
    fun `sendFile 边读边传：报进度，发送只带三个键`() = runBlocking {
        val m = sender.sendFile("u2", file("合同.pdf"))
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals("合同.pdf", m.fileName)
        assertEquals(2048L, m.fileSize)
        assertEquals(listOf(SenderUpload("file", "合同.pdf", 200_000)), uploads.toList())
        assertEquals(mapOf("attachment_id" to 55L, "ticket" to "tk", "name" to "合同.pdf"), sentContent)
        val p = progress.toList()
        assertTrue(p.size > 1)
        assertTrue(p.first().sent < 200_000)
        assertEquals(ImSendProgress(clientMsgId = m.clientMsgId, sent = 200_000, total = 200_000), p.last())
        assertEquals("https://im/old", sender.fileUrl(m))
        assertNull(sender.videoUrl(m))
        assertEquals("[文件] 合同.pdf", store.conversationByPeer("u2")?.lastMessage?.preview)
    }

    @Test
    fun `换令牌重传：重新开流，内容完整`() = runBlocking {
        var n = 0
        onUpload = { if (n++ == 0) senderError("IM_TOKEN_INVALID", 401) else null }
        val m = sender.sendFile("u2", file("a.zip"), name = "资料.zip")
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals(listOf(200_000, 200_000), uploads.map { it.size })
        assertEquals("资料.zip", uploads.last().name)
    }

    @Test
    fun `传完后发送失败：重发不再上传`() = runBlocking {
        mode = "network"
        val f = sender.sendFile("u2", ByteArray(10), name = "a.txt")
        assertEquals(ImMessageStatus.FAILED, f.status)
        assertEquals(10L, f.fileSize)
        mode = "ok"
        assertEquals(ImMessageStatus.SENT, sender.resend(f).status)
        assertEquals(1, uploads.size)
    }

    @Test
    fun `内容已不在：FILE_MISSING VIDEO_MISSING FILE_READ`() = runBlocking {
        onUpload = { throw senderNetworkDown() }
        val f = sender.sendFile("u2", ByteArray(10), name = "a.txt")
        val v = sender.sendVideo("u2", ByteArray(10), duration = 1.0, width = 1, height = 1)
        relogin()
        assertEquals("FILE_MISSING", sender.resend(f).errorCode)
        assertEquals("VIDEO_MISSING", sender.resend(v).errorCode)
        val gone = sender.sendFile("u2", File(tempDir(), "没有.pdf"))
        assertEquals("FILE_READ", gone.errorCode)
    }

    @Test
    fun `视频带封面：封面先传；取封面地址，过期重拉`() = runBlocking {
        val m = video(cover = senderPng)
        assertEquals(ImMessageStatus.SENT, m.status)
        assertEquals(listOf("image", "video"), uploads.map { it.kind })
        assertEquals(
            mapOf(
                "attachment_id" to 55L,
                "ticket" to "tk",
                "duration" to 13L,
                "width" to 1080L,
                "height" to 1920L,
                "cover_attachment_id" to 66L,
                "cover_ticket" to "tk",
            ),
            sentContent,
        )
        assertEquals(13L, m.videoDuration)
        assertEquals("https://im/old", sender.videoUrl(m))
        assertEquals("https://im/cover-old", sender.videoCoverUrl(m))
        store.upsertMessage(m.copy(urlFetchedAt = hours21Ago))
        assertEquals("https://im/new", sender.videoUrl(m))
        assertEquals("[视频]", store.conversationByPeer("u2")?.lastMessage?.preview)
    }

    @Test
    fun `没有封面：不带封面的键，也不去重拉`() = runBlocking {
        val m = video()
        assertEquals(listOf("attachment_id", "ticket", "duration", "width", "height"), sentContent?.keys?.toList())
        assertNull(sender.videoCoverUrl(m))
    }

    @Test
    fun `封面传过了、视频没传完：重发只传视频，进程重启后也带得上`() = runBlocking {
        onUpload = { kind -> if (kind == "video") throw senderNetworkDown() else null }
        val f = video(cover = senderPng)
        assertEquals(ImMessageStatus.FAILED, f.status)
        assertEquals("NETWORK", f.errorCode)
        relogin()
        onUpload = null
        assertEquals(ImMessageStatus.SENT, sender.resend(f).status)
        assertEquals(listOf("image", "video", "video"), uploads.map { it.kind })
        assertEquals(1, sent.size)
        assertEquals(66L, sentContent?.get("cover_attachment_id"))
    }

    @Test
    fun `封面断网：整条失败，重发再传封面；进程重启后不带封面`() = runBlocking {
        onUpload = { throw senderNetworkDown() }
        val a = video(cover = senderPng)
        val b = video(cover = senderPng)
        assertEquals(ImMessageStatus.FAILED, a.status)
        assertEquals("NETWORK", a.errorCode)
        onUpload = null
        assertEquals(ImMessageStatus.SENT, sender.resend(a).status)
        assertEquals(66L, sentContent?.get("cover_attachment_id"))
        relogin()
        assertEquals(ImMessageStatus.SENT, sender.resend(b).status)
        assertTrue(sentContent?.containsKey("cover_attachment_id") == false)
    }

    @Test
    fun `服务端不收封面：不带封面继续发`() = runBlocking {
        onUpload = { kind -> if (kind == "image") senderError("VALIDATION", 400) else null }
        assertEquals(ImMessageStatus.SENT, video(cover = senderPng).status)
        assertTrue(sentContent?.containsKey("cover_attachment_id") == false)
    }

    @Test
    fun `时长、宽高越界抛 ImArgumentError`() = runBlocking {
        suspend fun send(d: Double, w: Int): ImMessage =
            sender.sendVideo("u2", ByteArray(1), duration = d, width = w, height = 10)
        senderThrowsArgument { send(0.0, 10) }
        senderThrowsArgument { send(3601.0, 10) }
        senderThrowsArgument { send(1.0, 0) }
    }
}
