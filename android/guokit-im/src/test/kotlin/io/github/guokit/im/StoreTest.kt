// 对应 Dart：flutter/test/store_test.dart（另含 models_time_test.dart 里断言 previewOf 的那段）；iOS：StoreTests.swift
//
// 内存与 SQLite 两种实现跑同一组用例：`StoreTestBase` 放用例，两个子类各给一种存储；基类是抽象类不单独跑。
// SQLite、org.json 要 Android 运行时，整组跑在 Robolectric 上。
package io.github.guokit.im

import android.database.sqlite.SQLiteDatabase
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File
import java.nio.file.Files
import java.util.Date
import java.util.GregorianCalendar
import java.util.TimeZone

private val t0: Date = GregorianCalendar(TimeZone.getTimeZone("UTC")).run {
    clear()
    set(2026, 10, 20, 2, 0, 0)
    time
}

private fun plusMinutes(d: Date, m: Long): Date = Date(d.time + m * 60_000)

private fun stConv(id: Long, peer: String, maxSeq: Long = 0, readSeq: Long = 0): ImConversation = ImConversation(
    id = id,
    type = "c2c",
    peer = ImPeer(userId = peer, nickname = peer, avatarUrl = ""),
    maxSeq = maxSeq,
    readSeq = readSeq,
    lastMsgAt = plusMinutes(t0, id),
)

private fun stMsg(
    id: Long? = null,
    seq: Long? = null,
    from: String = "u2",
    cid: String = "c",
    conv: Long? = 1,
): ImMessage = ImMessage(
    id = id,
    clientMsgId = cid,
    conversationId = conv,
    seq = seq,
    from = from,
    to = if (from == "u1") "u2" else "u1",
    isSelf = from == "u1",
    type = "text",
    content = mapOf("text" to "hi $cid"),
    status = if (id == null) ImMessageStatus.SENDING else ImMessageStatus.SENT,
    createdAt = t0,
)

private fun tempDir(): File = Files.createTempDirectory("guokit_im_test").toFile()

private fun sqliteStore(dir: File): SqliteImStore =
    SqliteImStore(RuntimeEnvironment.getApplication()) { File(dir, sqliteFileName(it)) }

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
abstract class StoreTestBase {
    protected lateinit var s: ImStore
    protected val tempDirs = ArrayList<File>()

    /** 子类给一种存储（未打开）。 */
    abstract fun makeStore(): ImStore

    @Before
    fun setUp(): Unit = runBlocking {
        s = makeStore()
        s.open("u1")
        s.upsertConversations(listOf(stConv(1, "u2", maxSeq = 5, readSeq = 2)))
    }

    @After
    fun tearDown(): Unit = runBlocking {
        s.close()
        for (d in tempDirs) d.deleteRecursively()
        tempDirs.clear()
    }

    @Test
    fun `发送中按 clientMsgId 插入，服务端版本合并后只有一条、为 sent、保留 localPath`(): Unit = runBlocking {
        val local = stMsg(from = "u1", cid = "a", conv = null).copy(
            localPath = "/tmp/a.png",
            status = ImMessageStatus.FAILED,
            errorCode = "NETWORK",
        )
        assertTrue(s.upsertMessage(local).inserted)
        assertEquals(1, s.unconfirmedMessages("u2").size)

        val r = s.upsertMessage(stMsg(id = 9, seq = 6, from = "u1", cid = "a"))
        assertFalse(r.inserted)
        assertEquals(
            Triple(ImMessageStatus.SENT, "/tmp/a.png", null),
            Triple(r.message.status, r.message.localPath, r.message.errorCode),
        )
        assertTrue(s.unconfirmedMessages("u2").isEmpty())
        assertEquals(9L, s.messages(1).single().id)

        // 推送再到一次不新增；本地版本不能把已确认的降级
        assertFalse(s.upsertMessage(stMsg(id = 9, seq = 6, from = "u1", cid = "a")).inserted)
        s.upsertMessage(local)
        assertEquals(ImMessageStatus.SENT, s.getMessageById(9)!!.status)
        // 本人发的消息推进 maxSeq 并把 readSeq 推到该条
        val c = s.getConversation(1)!!
        assertEquals(Triple(6L, 6L, "hi a"), Triple(c.maxSeq, c.readSeq, c.lastMessage!!.preview))
    }

    @Test
    fun `重新打开时遗留的发送中改成失败，可以重发`(): Unit = runBlocking {
        s.upsertMessage(stMsg(from = "u1", cid = "left", conv = null))
        s.close()
        s.open("u1")
        val m = s.unconfirmedMessages("u2").single()
        assertEquals(
            Triple("left", ImMessageStatus.FAILED, interruptedCode),
            Triple(m.clientMsgId, m.status, m.errorCode),
        )
    }

    @Test
    fun `按 id 去重`(): Unit = runBlocking {
        s.upsertMessage(stMsg(id = 1, seq = 1, cid = "x"))
        s.upsertMessages(listOf(stMsg(id = 1, seq = 1, cid = "x"), stMsg(id = 2, seq = 2, cid = "y")))
        assertEquals(listOf(1L, 2L), s.messages(1).map { it.id })
    }

    @Test
    fun `setReadSeq 只进不退；markAllRead 后 totalUnread 为 0`(): Unit = runBlocking {
        s.upsertConversations(listOf(stConv(2, "u3", maxSeq = 4, readSeq = 1)))
        assertEquals(6L, s.totalUnread())
        assertEquals(4L, s.setReadSeq(1, 4)!!.readSeq)
        assertEquals(4L, s.setReadSeq(1, 3)!!.readSeq)
        s.markAllRead()
        assertEquals(0L, s.totalUnread())
        assertEquals(listOf(2L, 1L), s.listConversations().map { it.id })
    }

    @Test
    fun `messages 分页按 seq 升序；syncedSeq 沿连续段推进`(): Unit = runBlocking {
        s.upsertMessages((1L..5L).map { stMsg(id = it, seq = it, cid = "m$it") })
        assertEquals(listOf(4L, 5L), s.messages(1, limit = 2).map { it.seq })
        assertEquals(listOf(2L, 3L), s.messages(1, beforeSeq = 4, limit = 2).map { it.seq })
        assertEquals(listOf(3L, 4L), s.messagesAfter(1, afterSeq = 2, limit = 2).map { it.seq })
        assertEquals(emptyList<Long?>(), s.messagesAfter(1, afterSeq = 5, limit = 2).map { it.seq })
        assertTrue(s.isContiguous(1, 1, 5))
        assertEquals(5L, s.setSyncedSeq(1, 3))
        s.upsertMessage(stMsg(id = 7, seq = 7, cid = "m7"))
        assertEquals(5L to false, s.syncedSeq(1) to s.isContiguous(1, 5, 7))
        s.upsertMessage(stMsg(id = 6, seq = 6, cid = "m6"))
        assertEquals(7L, s.syncedSeq(1))
    }

    @Test
    fun `会话 peer remark 入库读回`(): Unit = runBlocking {
        val c = stConv(7, "p7", maxSeq = 1)
        s.upsertConversations(listOf(c.copy(peer = c.peer.copy(remark = "老七"))))
        assertEquals("老七", s.conversationByPeer("p7")?.peer?.remark)
    }

    @Test
    fun `置顶在前；免打扰不计总未读；changes 游标持久化`(): Unit = runBlocking {
        fun conv(id: Long, pinned: Long? = null, muted: Boolean = false): ImConversation =
            stConv(id, "p$id", maxSeq = 1).copy(
                pinnedAt = pinned?.let { plusMinutes(t0, it * 60) },
                muted = muted,
            )
        s.upsertConversations(listOf(conv(2, pinned = 1), conv(3, pinned = 2), conv(4, muted = true)))
        assertEquals(listOf(3L, 2L, 4L, 1L), s.listConversations().map { it.id })
        assertEquals(5L, s.totalUnread()) // 会话 1 的 3 条 + 2、3 各 1 条
        assertNull(s.changesCursor())
        s.setChangesCursor("a")
        s.setChangesCursor("b")
        assertEquals("b", s.changesCursor())
    }

    @Test
    fun `clearMessages 清掉旧消息、推进 syncedSeq，之后不再收清空范围内的`(): Unit = runBlocking {
        s.upsertMessages((1L..5L).map { stMsg(id = it, seq = it, cid = "m$it") })
        s.setSyncedSeq(1, 2)
        s.clearMessages(1, 4)
        assertEquals(listOf(5L), s.messages(1).map { it.seq })
        val r = s.upsertMessage(stMsg(id = 3, seq = 3, cid = "m3"))
        assertEquals(false to null, r.inserted to s.getMessageById(3))
        val c = s.getConversation(1)!!
        assertEquals(Triple(4L, 4L, 5L), Triple(c.clearSeq, c.readSeq, s.syncedSeq(1)))
        // 服务端 clear_seq 更大且最后消息为 null：不退回本地旧预览
        s.upsertMessage(stMsg(id = 6, seq = 6, cid = "m6"))
        s.upsertConversations(listOf(stConv(1, "u2", maxSeq = 6, readSeq = 6).copy(clearSeq = 6)))
        assertNull(s.getConversation(1)!!.lastMessage)
    }

    @Test
    fun `deleteConversation 连消息一起删（含未确认的），不碰别的会话`(): Unit = runBlocking {
        s.upsertMessages(
            listOf(
                stMsg(id = 1, seq = 1, cid = "a"),
                stMsg(from = "u1", cid = "b", conv = null),
                stMsg(id = 9, seq = 1, cid = "c", from = "u3", conv = 2),
            ),
        )
        s.deleteConversation(1)
        assertNull(s.getConversation(1))
        assertTrue(s.messages(1).isEmpty())
        assertTrue(s.unconfirmedMessages("u2").isEmpty())
        assertEquals(9L, s.messages(2).single().id)
    }

    @Test
    fun `撤回不可逆：内容与预览替换、localPath 清空，旧版本与旧列表不覆盖`(): Unit = runBlocking {
        val orig = stMsg(id = 5, seq = 5, from = "u1", cid = "r")
        s.upsertMessage(orig.copy(localPath = "/a.jpg"))
        s.upsertConversations(
            listOf(
                s.getConversation(1)!!.copy(
                    lastMessage = ImMessagePreview(seq = 5, from = "u1", type = "text", preview = "hi r", createdAt = t0),
                ),
            ),
        )
        val stale = s.getConversation(1)!! // 在途的旧列表
        s.upsertMessage(orig.copy(type = "recalled", content = mapOf("by" to "sender")))
        s.upsertMessage(orig)
        s.upsertConversations(listOf(stale))
        val m = s.getMessageById(5)!!
        assertEquals(listOf(true, "sender", null, null), listOf(m.isRecalled, m.recalledBy, m.content["text"], m.localPath))
        val c = s.getConversation(1)!!
        assertEquals(Triple("[消息已撤回]", 5L, 5L), Triple(c.lastMessage!!.preview, c.maxSeq, c.readSeq))
    }

    @Test
    fun `对方已读只进不退；服务端不给时置 null`(): Unit = runBlocking {
        assertNull(s.getConversation(1)!!.peerReadSeq)
        s.setPeerReadSeq(1, 4)
        s.setPeerReadSeq(1, 2)
        assertEquals(4L, s.getConversation(1)!!.peerReadSeq)
        s.upsertConversations(listOf(stConv(1, "u2", maxSeq = 5).copy(peerReadSeq = 3)))
        assertEquals(4L, s.getConversation(1)!!.peerReadSeq)
        s.upsertConversations(listOf(stConv(1, "u2", maxSeq = 5)))
        assertNull(s.getConversation(1)!!.peerReadSeq)
    }

    @Test
    fun `群会话：占位 peer、按群号查（大小写不敏感）、未确认按群查且不混进单聊；群消息不建占位会话`(): Unit = runBlocking {
        s.upsertConversations(
            listOf(
                ImConversation.fromServer(
                    mapOf(
                        "conversation_id" to 7L,
                        "type" to "group",
                        "peer" to null,
                        "last_message" to null,
                        "max_seq" to 3L,
                        "read_seq" to 1L,
                        "last_msg_at" to "2026-11-20 10:00:00",
                        "group" to mapOf(
                            "group_id" to "G1",
                            "name" to "群",
                            "member_count" to 3L,
                            "role" to 2L,
                            "quit" to false,
                        ),
                        "at_me" to true,
                    ),
                ),
            ),
        )
        val c = s.conversationByGroup("g1")!!
        assertEquals(
            listOf<Any?>(7L, "", "G1", 2, true, true),
            listOf(c.id, c.peer.userId, c.group!!.groupId, c.group!!.role, c.atMe, c.isGroup),
        )
        assertNull(s.conversationByPeer(""))
        s.upsertMessage(stMsg(from = "u1", cid = "g", conv = null).copy(to = "", groupId = "G1"))
        assertEquals("G1", s.unconfirmedGroupMessages("g1").single().groupId)
        assertTrue(s.unconfirmedMessages("").isEmpty())
        // 别人的群消息落到本地没有的群会话：不建占位
        s.upsertMessage(stMsg(id = 50, seq = 1, cid = "x", conv = 99).copy(to = "", groupId = "G9"))
        assertNull(s.getConversation(99))
        s.deleteConversation(7)
        assertTrue(s.unconfirmedGroupMessages("G1").isEmpty())
    }

    private fun groupConv(maxCseq: Long? = 1, readCseq: Long? = 1): ImConversation = ImConversation.fromServer(
        mapOf(
            "conversation_id" to 7L,
            "type" to "group",
            "peer" to null,
            "last_message" to null,
            "max_seq" to 2L,
            "read_seq" to 2L,
            "max_cseq" to maxCseq,
            "read_cseq" to readCseq,
            "last_msg_at" to "2026-11-20 10:00:00",
            "group" to mapOf("group_id" to "G1", "role" to 0L),
        ),
    )

    private fun groupMsg(seq: Long, cseq: Long?, from: String = "u2", tip: Boolean = false): ImMessage =
        stMsg(id = 700 + seq, seq = seq, from = from, cid = "g$seq", conv = 7).copy(
            to = "",
            groupId = "G1",
            cseq = cseq,
            type = if (tip) "group_tip" else "text",
            content = if (tip) {
                mapOf("action" to "join", "operator" to from, "targets" to listOf("u3"))
            } else {
                mapOf("text" to "g$seq")
            },
        )

    @Test
    fun `群变动消息不涨未读，本人发的群变动消息不推进已读`(): Unit = runBlocking {
        s.upsertConversations(listOf(groupConv()))
        s.upsertMessage(groupMsg(3, 1, tip = true))
        var c = s.getConversation(7)!!
        assertEquals(Triple(3L, 1L, 0L), Triple(c.maxSeq, c.maxCseq, c.unread))
        s.upsertMessage(groupMsg(4, 2))
        assertEquals(1L, s.getConversation(7)!!.unread)
        assertEquals(3L + 1, s.totalUnread()) // 加上 setUp 里单聊的 3 条
        s.upsertMessage(groupMsg(5, 2, from = "u1", tip = true))
        c = s.getConversation(7)!!
        assertEquals(Triple(2L, 1L, 1L), Triple(c.readSeq, c.readCseq, c.unread))
        s.upsertMessage(groupMsg(6, 3, from = "u1"))
        c = s.getConversation(7)!!
        assertEquals(Triple(6L, 3L, 0L), Triple(c.readSeq, c.readCseq, c.unread))
        s.upsertMessage(groupMsg(7, 4))
        s.setReadSeq(7, 7, readCseq = 4)
        assertEquals(0L, s.getConversation(7)!!.unread)
    }

    @Test
    fun `老服务端没有 cseq：退回 seq 差，群变动消息照旧计入`(): Unit = runBlocking {
        s.upsertConversations(listOf(groupConv(maxCseq = null, readCseq = null)))
        s.upsertMessage(groupMsg(3, null, tip = true))
        val c = s.getConversation(7)!!
        assertEquals(Triple(null, null, 1L), Triple(c.maxCseq, c.readCseq, c.unread))
        assertEquals(3L + 1, s.totalUnread())
        s.markAllRead()
        assertEquals(null to 0L, s.getConversation(7)!!.readCseq to s.totalUnread())
    }

    @Test
    fun `清空推送晚于新消息推送到达，不吞新消息的未读；清到最新则清零`(): Unit = runBlocking {
        s.upsertConversations(listOf(groupConv(maxCseq = 2, readCseq = 2)))
        s.upsertMessage(groupMsg(1, 1))
        s.upsertMessage(groupMsg(2, 2))
        s.upsertMessage(groupMsg(3, 3))
        s.clearMessages(7, 2)
        var c = s.getConversation(7)!!
        assertEquals(Triple(2L, 2L, 1L), Triple(c.readSeq, c.readCseq, c.unread))
        s.clearMessages(7, 3)
        c = s.getConversation(7)!!
        assertEquals(3L to 0L, c.readCseq to c.unread)
    }

    @Test
    fun `客服消息的 senderRole 入库读回，重复写入不丢`(): Unit = runBlocking {
        val m = stMsg(id = 1, seq = 1, from = "@cs", cid = "b").copy(senderRole = "bot")
        s.upsertMessage(m)
        s.upsertMessage(m.copy(senderRole = null))
        val got = s.getMessageById(1)!!
        assertEquals("bot" to true, got.senderRole to got.isBot)
        assertTrue(ImMessage.fromJson(got.toJson()).isBot)
    }
}

class MemoryStoreTest : StoreTestBase() {
    override fun makeStore(): ImStore = MemoryImStore()
}

class SqliteStoreTest : StoreTestBase() {
    override fun makeStore(): ImStore {
        val dir = tempDir()
        tempDirs.add(dir)
        return sqliteStore(dir)
    }

    @Test
    fun `库文件名把非法字符换成下划线`() {
        assertEquals("guokit_im_a_b_c-d_1.db", sqliteFileName("a.b@c-d_1"))
        assertEquals("guokit_im___.db", sqliteFileName("张三"))
    }

    @Test
    fun `deleteAll 删掉库文件并关闭`(): Unit = runBlocking {
        val f = File(tempDirs[0], sqliteFileName("u1"))
        assertTrue(f.exists())
        s.deleteAll("u1")
        assertFalse(f.exists())
        assertNull(s.userId)
    }

    @Test
    fun `sqlite 从 v1 升到最新：旧会话与消息保留，新列取默认值`(): Unit = runBlocking {
        val dir = tempDir()
        tempDirs.add(dir)
        val file = File(dir, sqliteFileName("u1"))
        val db = SQLiteDatabase.openOrCreateDatabase(file, null)
        db.execSQL(
            "CREATE TABLE conversations (id INTEGER PRIMARY KEY, type TEXT NOT NULL, peer_id TEXT NOT NULL, " +
                "peer_nickname TEXT NOT NULL DEFAULT '', peer_avatar TEXT NOT NULL DEFAULT '', last_message TEXT, " +
                "max_seq INTEGER NOT NULL DEFAULT 0, read_seq INTEGER NOT NULL DEFAULT 0, " +
                "last_msg_at INTEGER NOT NULL, synced_seq INTEGER NOT NULL DEFAULT 0)",
        )
        db.execSQL(
            "CREATE TABLE messages (local_id INTEGER PRIMARY KEY AUTOINCREMENT, id INTEGER UNIQUE, " +
                "client_msg_id TEXT NOT NULL, conversation_id INTEGER, seq INTEGER, from_id TEXT NOT NULL, " +
                "to_id TEXT NOT NULL, type TEXT NOT NULL, content TEXT NOT NULL, status TEXT NOT NULL, " +
                "error_code TEXT, error_message TEXT, created_at INTEGER NOT NULL, local_path TEXT, " +
                "url_fetched_at INTEGER, UNIQUE (from_id, client_msg_id))",
        )
        db.version = 1
        db.execSQL(
            "INSERT INTO conversations (id, type, peer_id, max_seq, last_msg_at, synced_seq) VALUES (1, 'c2c', 'u2', 5, 0, 3)",
        )
        db.execSQL(
            "INSERT INTO messages (id, client_msg_id, conversation_id, seq, from_id, to_id, type, content, status, created_at) " +
                "VALUES (9, 'old', 1, 5, 'u2', 'u1', 'text', '{\"text\":\"hi\"}', 'sent', 0)",
        )
        db.close()

        val s = sqliteStore(dir)
        s.open("u1")
        try {
            val c = s.listConversations().single()
            assertEquals(listOf<Any?>(5L, null, false, 0L), listOf(c.maxSeq, c.pinnedAt, c.muted, c.clearSeq))
            assertEquals("", c.peer.remark)
            assertEquals(3L, s.syncedSeq(1))
            assertNull(s.messages(1).single().senderRole)
            s.setChangesCursor("a")
            s.setRecallsCursor("b")
            assertEquals("a" to "b", s.changesCursor() to s.recallsCursor())
            assertNull(c.peerReadSeq)
            assertEquals(2L, s.setPeerReadSeq(1, 2)!!.peerReadSeq)
            assertEquals(null to false, c.group to c.atMe)
            assertNull(s.messages(1).single().groupId)
            assertEquals(Triple(null, null, 5L), Triple(c.maxCseq, c.readCseq, c.unread)) // 旧行按 seq 差
            assertNull(s.messages(1).single().cseq)
            s.clearMessages(1, 5)
            assertEquals(5L, s.getConversation(1)!!.clearSeq)
        } finally {
            s.close()
        }

        // 升级后版本号写回当前值
        val check = SQLiteDatabase.openDatabase(file.path, null, SQLiteDatabase.OPEN_READONLY)
        assertEquals(7, check.version)
        check.close()
    }
}

/** 不依赖具体存储的规则。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class StoreRulesTest {
    @Test
    fun `客服主体的第一条消息：会话类型是 service，取得到主体标识`() {
        val c = bumpConversation(null, stMsg(id = 1, seq = 1, from = "@cs:shop_1", cid = "b"))!!
        assertEquals("service" to "shop_1", c.type to c.serviceId)
        assertNull(stConv(1, "u2", maxSeq = 1).serviceId)
    }

    @Test
    fun `登出后 SessionStore 拒绝读写`(): Unit = runBlocking {
        val inner = MemoryImStore()
        inner.open("u1")
        val ss = SessionStore(inner)
        assertEquals("u1", ss.userId)
        ss.invalidate()
        try {
            ss.totalUnread()
            fail("登出后应抛错")
        } catch (e: ImStateError) {
            assertEquals(ImStateError.loggedOut.message, e.message)
        }
    }

    // 对应 models_time_test.dart「文件预览合计 50 字，视频固定文字」里断言 previewOf 的部分。
    @Test
    fun `文件预览合计 50 字，视频固定文字`() {
        fun msg(type: String, content: Map<String, Any?>) = ImMessage(
            clientMsgId = "c1",
            from = "u1",
            to = "u2",
            isSelf = true,
            type = type,
            content = content,
            status = ImMessageStatus.SENDING,
            createdAt = t0,
        )
        val long = "长".repeat(60)
        assertEquals("[文件] a.pdf", previewOf(msg("file", mapOf("name" to "a.pdf"))))
        assertEquals("[文件] " + "长".repeat(45), previewOf(msg("file", mapOf("name" to long))))
        assertEquals("[视频]", previewOf(msg("video", emptyMap())))
        assertEquals("[个人名片] 李四", previewOf(msg("user_card", mapOf("user_id" to "u3", "nickname" to "李四"))))
        assertEquals("[个人名片] " + "长".repeat(43), previewOf(msg("user_card", mapOf("user_id" to "u3", "nickname" to long))))
        // 群变动预览用昵称快照，没有的退回 user_id
        val tip = msg(
            "group_tip",
            mapOf(
                "action" to "join", "operator" to "u2", "targets" to listOf("u3", "u4"),
                "names" to mapOf("u2" to "林晓", "u3" to "周婷"),
            ),
        )
        assertEquals("林晓 邀请 周婷、u4 加入了群聊", previewOf(tip))
    }
}
