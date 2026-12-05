// 对应 Dart：flutter/test/models_time_test.dart
// 其中「文件预览合计 50 字」一段断言的是 store.dart 的 previewOf，随存储层切片翻译；这里保留其余断言。
package io.github.guokit.im

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Date
import java.util.GregorianCalendar
import java.util.TimeZone

class ModelsTimeTest {
    private fun utc(y: Int, mo: Int, d: Int, h: Int = 0): Date {
        val c = GregorianCalendar(TimeZone.getTimeZone("UTC"))
        c.clear()
        c.set(y, mo - 1, d, h, 0, 0)
        return c.time
    }

    @Test
    fun `东八区时间解析成 UTC，跨日借位正确`() {
        assertEquals(utc(2026, 11, 20, 2), parseCst("2026-11-20 10:00:00"))
        assertEquals(utc(2026, 11, 19, 19), parseCst("2026-11-20 03:00:00"))
        assertEquals("2026-11-20 03:00:00", formatCst(utc(2026, 11, 19, 19)))
        assertThrows(ImFormatError::class.java) { parseCst("2026-11-20T10:00:00Z") }
    }

    private fun msg(from: String): Map<String, Any?> = mapOf(
        "id" to 1024L,
        "conversation_id" to 12L,
        "seq" to 37L,
        "from" to from,
        "type" to "text",
        "content" to mapOf("text" to "你好"),
        "client_msg_id" to "c1",
        "created_at" to "2026-11-20 10:00:00",
    )

    @Test
    fun `ImMessage fromServer 推导 to 与 isSelf`() {
        val inbound = ImMessage.fromServer(msg("u2"), me = "u1", peerId = "u2")
        assertEquals("u1", inbound.to)
        assertFalse(inbound.isSelf)
        assertEquals(ImMessageStatus.SENT, inbound.status)

        assertNull(inbound.senderRole)
        assertTrue(ImMessage.fromServer(msg("@cs") + ("sender_role" to "bot"), me = "u1").isBot)

        val outbound = ImMessage.fromServer(msg("u1"), me = "u1", peerId = "u2")
        assertEquals("u2", outbound.to)
        assertTrue(outbound.isSelf)
        assertEquals(utc(2026, 11, 20, 2), outbound.createdAt)

        // 存储格式往返
        val back = ImMessage.fromJson(outbound.toJson())
        assertEquals("u2", back.to)
        assertEquals(37L, back.seq)
        assertEquals("你好", back.content["text"])
        assertEquals(outbound.createdAt, back.createdAt)
    }

    @Test
    fun `文件视频访问器与站点开关缺省全关`() {
        val text = ImMessage(
            clientMsgId = "c1", from = "u1", to = "u2", isSelf = true, type = "text",
            content = mapOf("text" to "x", "size" to 1L, "name" to "n"),
            status = ImMessageStatus.SENDING, createdAt = utc(2026, 1, 1),
        )
        assertNull(text.fileName)
        assertNull(text.fileSize)
        assertNull(text.videoDuration)

        // 旧版服务端没有 features，或没有这两项
        val old = ImFeatures.fromServer(
            mapOf("features" to mapOf("recall_minutes" to 2L, "read_receipt" to true)),
        )
        assertEquals(listOf(2, 0, 0), listOf(old.recallMinutes, old.fileMaxMb, old.videoMaxMb))
        val built = ImFeatures(recallMinutes = 0, readReceipt = false)
        assertEquals(listOf(0, 0), listOf(built.fileMaxMb, built.videoMaxMb))
        val on = ImFeatures.fromServer(
            mapOf("features" to mapOf("file_max_mb" to 20L, "video_max_mb" to 45L)),
        )
        assertEquals(listOf(20, 45), listOf(on.fileMaxMb, on.videoMaxMb))
    }
}
