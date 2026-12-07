// 对应 Dart：flutter/lib/src/store_sqlite.dart；iOS：StoreSQLite.swift
//
// SQLite 存储（Android 默认）：每个用户一个库文件 `guokit_im_<userId>.db`，表结构与 Flutter 完全相同（spec §3.4）。
//
// 时间列一律存 UTC 毫秒时间戳（INTEGER）；`content`、`last_message`、`group_info` 存 JSON 文本；
// `messages` 不存 is_self，读出时按 `from_id == 当前用户` 算。
//
// 与 Dart 的不可直译处：
// - sqflite 的 `openDatabase(version:onCreate:onUpgrade:)` 改成 `SQLiteOpenHelper`：同样靠 `PRAGMA user_version`，
//   新库在 onCreate 里直接建到 v7，老库在 onUpgrade 里按 v1→v7 逐级 ALTER（两者都在 helper 自己开的事务里）；
//   比 7 大（降级）时不动结构，与 sqflite 一致（helper 默认会抛错，这里覆盖成空操作）。
// - 不开 WAL：显式 `setWriteAheadLoggingEnabled(false)`，Android 9 起不调用它系统会默认开「兼容 WAL」。
// - Dart 的 `DatabaseFactory` + `directory` 注入改成注入「userId → 库文件」（测试传临时目录）。
// - 并发：连接只由本对象持有；所有读写在一把 Mutex 里串行，放到 Dispatchers.IO 上跑（对应 Swift 的 actor）。
//   Mutex 不可重入，Dart 里方法互调的地方改调不加锁的内部函数。
// - Android 的查询参数只能是字符串：比较的一侧是 INTEGER 列时，SQLite 按列的亲和性把参数转成数字，结果与按整数绑定相同。
package io.github.guokit.im

import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Date

private val schema = listOf(
    """
    CREATE TABLE conversations (
      id INTEGER PRIMARY KEY,
      type TEXT NOT NULL,
      peer_id TEXT NOT NULL,
      peer_nickname TEXT NOT NULL DEFAULT '',
      peer_avatar TEXT NOT NULL DEFAULT '',
      peer_remark TEXT NOT NULL DEFAULT '',
      last_message TEXT,
      max_seq INTEGER NOT NULL DEFAULT 0,
      read_seq INTEGER NOT NULL DEFAULT 0,
      max_cseq INTEGER,
      read_cseq INTEGER,
      last_msg_at INTEGER NOT NULL,
      synced_seq INTEGER NOT NULL DEFAULT 0,
      pinned_at INTEGER,
      muted INTEGER NOT NULL DEFAULT 0,
      clear_seq INTEGER NOT NULL DEFAULT 0,
      peer_read_seq INTEGER,
      group_id TEXT,
      group_info TEXT,
      at_me INTEGER NOT NULL DEFAULT 0
    )
    """.trimIndent(),
    "CREATE INDEX idx_conversations_peer ON conversations (peer_id)",
    """
    CREATE TABLE messages (
      local_id INTEGER PRIMARY KEY AUTOINCREMENT,
      id INTEGER UNIQUE,
      client_msg_id TEXT NOT NULL,
      conversation_id INTEGER,
      seq INTEGER,
      cseq INTEGER,
      from_id TEXT NOT NULL,
      to_id TEXT NOT NULL,
      type TEXT NOT NULL,
      content TEXT NOT NULL,
      status TEXT NOT NULL,
      error_code TEXT,
      error_message TEXT,
      created_at INTEGER NOT NULL,
      local_path TEXT,
      url_fetched_at INTEGER,
      sender_role TEXT,
      group_id TEXT,
      UNIQUE (from_id, client_msg_id)
    )
    """.trimIndent(),
    "CREATE INDEX idx_messages_conv_seq ON messages (conversation_id, seq)",
    META_SCHEMA,
)

/** 当前库结构版本。 */
private const val SCHEMA_VERSION = 7

/** 键值表，存会话设置与撤回增量补齐的游标。 */
private const val META_SCHEMA = "CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL)"
private const val CHANGES_CURSOR_NAME = "conversation_changes_cursor"
private const val RECALLS_CURSOR_NAME = "recalls_cursor"

/** 逐级升级：下标 i 是 v(i+2) 的语句，即 `upgrades[0]` 为 v1 → v2。 */
private val upgrades: List<List<String>> = listOf(
    // v1 → v2（会话置顶、免打扰、清空）。
    listOf(
        "ALTER TABLE conversations ADD COLUMN pinned_at INTEGER",
        "ALTER TABLE conversations ADD COLUMN muted INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE conversations ADD COLUMN clear_seq INTEGER NOT NULL DEFAULT 0",
        META_SCHEMA,
    ),
    // v2 → v3（客服消息的发送者角色）。
    listOf("ALTER TABLE messages ADD COLUMN sender_role TEXT"),
    // v3 → v4（对方已读）。可空：null = 站点没开启 / 旧服务端 / 客服会话。
    listOf("ALTER TABLE conversations ADD COLUMN peer_read_seq INTEGER"),
    // v4 → v5（好友备注）。
    listOf("ALTER TABLE conversations ADD COLUMN peer_remark TEXT NOT NULL DEFAULT ''"),
    // v5 → v6（群）。`peer_id` 的 NOT NULL 去不掉，群会话写空串；`group_id` 存小写方便按群查，原样写法在 `group_info` 里。
    listOf(
        "ALTER TABLE conversations ADD COLUMN group_id TEXT",
        "ALTER TABLE conversations ADD COLUMN group_info TEXT",
        "ALTER TABLE conversations ADD COLUMN at_me INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE messages ADD COLUMN group_id TEXT",
    ),
    // v6 → v7（群变动消息不计未读）。可空、无默认：旧行 NULL 即按 seq 差算未读。
    listOf(
        "ALTER TABLE conversations ADD COLUMN max_cseq INTEGER",
        "ALTER TABLE conversations ADD COLUMN read_cseq INTEGER",
        "ALTER TABLE messages ADD COLUMN cseq INTEGER",
    ),
)

private val unsafeFileChars = Regex("[^A-Za-z0-9_-]")

/** 库文件名：userId 里 `[A-Za-z0-9_-]` 以外的字符换成 `_`（按 UTF-16 单元替换，与 Dart 一致）。 */
internal fun sqliteFileName(userId: String): String = "guokit_im_${userId.replace(unsafeFileChars, "_")}.db"

private class ImDbHelper(context: Context, path: String) :
    SQLiteOpenHelper(context, path, null, SCHEMA_VERSION) {
    init {
        setWriteAheadLoggingEnabled(false)
    }

    override fun onCreate(db: SQLiteDatabase) {
        for (sql in schema) db.execSQL(sql)
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        for (v in oldVersion until SCHEMA_VERSION) {
            for (sql in upgrades[v - 1]) db.execSQL(sql)
        }
    }

    // 降级（库是更新版 SDK 建的）不动结构，与 sqflite 一致。
    override fun onDowngrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}
}

// ---------------- 行映射用的小工具 ----------------

private fun Cursor.idx(col: String): Int = getColumnIndexOrThrow(col)

private fun Cursor.long(col: String): Long {
    val i = idx(col)
    if (isNull(i)) throw ImParseError("列 $col 为空")
    return getLong(i)
}

private fun Cursor.longOpt(col: String): Long? {
    val i = idx(col)
    return if (isNull(i)) null else getLong(i)
}

private fun Cursor.str(col: String): String = getString(idx(col)) ?: throw ImParseError("列 $col 为空")

private fun Cursor.strOpt(col: String): String? = getString(idx(col))

private fun <T> SQLiteDatabase.rows(sql: String, args: Array<String>, map: (Cursor) -> T): List<T> =
    rawQuery(sql, args).use { c ->
        val out = ArrayList<T>()
        while (c.moveToNext()) out.add(map(c))
        out
    }

private fun SQLiteDatabase.scalarLong(sql: String, args: Array<String>): Long =
    rawQuery(sql, args).use { c -> if (c.moveToFirst()) c.getLong(0) else 0L }

private fun values(vararg pairs: Pair<String, Any?>): ContentValues {
    val cv = ContentValues(pairs.size)
    for ((k, v) in pairs) {
        when (v) {
            null -> cv.putNull(k)
            is Long -> cv.put(k, v)
            is Int -> cv.put(k, v)
            is String -> cv.put(k, v)
            else -> throw IllegalArgumentException("不支持的列值类型 $k")
        }
    }
    return cv
}

private fun Long.arg(): String = toString()

/** SDK 默认的本地存储（Android）。不对外导出，接入方要换存储请实现 [ImStore]。 */
internal class SqliteImStore(
    private val context: Context,
    /** userId → 库文件，默认 `context.getDatabasePath("guokit_im_<userId>.db")`（测试传临时目录）。 */
    private val pathOf: (String) -> File = { context.getDatabasePath(sqliteFileName(it)) },
) : ImStore {
    private val mutex = Mutex()
    private var helper: ImDbHelper? = null
    private var db: SQLiteDatabase? = null

    @Volatile
    private var currentUser: String? = null

    override val userId: String? get() = currentUser

    private fun conn(): SQLiteDatabase = db ?: throw ImStateError.notOpen

    /** 串行、在 IO 线程上执行。 */
    private suspend fun <T> serial(block: () -> T): T =
        mutex.withLock { withContext(Dispatchers.IO) { block() } }

    private suspend fun <T> withDb(block: (SQLiteDatabase) -> T): T = serial { block(conn()) }

    private suspend fun <T> tx(block: (SQLiteDatabase) -> T): T = withDb { db ->
        db.beginTransaction()
        try {
            val r = block(db)
            db.setTransactionSuccessful()
            r
        } finally {
            db.endTransaction()
        }
    }

    override suspend fun open(userId: String): Unit = serial {
        if (db != null && currentUser == userId) return@serial
        closeLocked()
        val file = pathOf(userId)
        file.parentFile?.mkdirs()
        val h = ImDbHelper(context, file.absolutePath)
        try {
            val conn = h.writableDatabase
            // 先改再记已打开：改失败时 open 抛错，下次登录不会被开头的「已打开」跳过
            conn.update(
                "messages",
                values(
                    "status" to ImMessageStatus.FAILED.wire,
                    "error_code" to interruptedCode,
                    "error_message" to interruptedMessage,
                ),
                "status = ?",
                arrayOf(ImMessageStatus.SENDING.wire),
            )
            helper = h
            db = conn
            currentUser = userId
        } catch (e: Throwable) {
            h.close()
            throw e
        }
    }

    private fun closeLocked() {
        val h = helper
        helper = null
        db = null
        currentUser = null
        h?.close()
    }

    override suspend fun close(): Unit = serial { closeLocked() }

    override suspend fun deleteAll(userId: String): Unit = serial {
        if (currentUser == userId) closeLocked()
        // 连同 -journal / -wal / -shm 一起删
        SQLiteDatabase.deleteDatabase(pathOf(userId))
    }

    // ---------------- 行映射 ----------------

    private fun convRow(c: ImConversation): ContentValues = values(
        "id" to c.id,
        "type" to c.type,
        "peer_id" to c.peer.userId,
        "peer_nickname" to c.peer.nickname,
        "peer_avatar" to c.peer.avatarUrl,
        "peer_remark" to c.peer.remark,
        "last_message" to c.lastMessage?.let { ImJson.stringify(it.toJson()) },
        "max_seq" to c.maxSeq,
        "read_seq" to c.readSeq,
        "max_cseq" to c.maxCseq,
        "read_cseq" to c.readCseq,
        "last_msg_at" to c.lastMsgAt.time,
        "pinned_at" to c.pinnedAt?.time,
        "muted" to if (c.muted) 1L else 0L,
        "clear_seq" to c.clearSeq,
        "peer_read_seq" to c.peerReadSeq,
        "group_id" to c.group?.groupId?.lowercase(),
        "group_info" to c.group?.let { ImJson.stringify(it.toJson()) },
        "at_me" to if (c.atMe) 1L else 0L,
    )

    private fun conv(r: Cursor): ImConversation {
        val last = r.strOpt("last_message")
        val group = r.strOpt("group_info")
        return ImConversation(
            id = r.long("id"),
            type = r.str("type"),
            peer = ImPeer(
                userId = r.str("peer_id"),
                nickname = r.str("peer_nickname"),
                avatarUrl = r.str("peer_avatar"),
                remark = r.strOpt("peer_remark") ?: "",
            ),
            lastMessage = last?.let { ImMessagePreview.fromJson(ImJson.parseObject(it)) },
            maxSeq = r.long("max_seq"),
            readSeq = r.long("read_seq"),
            maxCseq = r.longOpt("max_cseq"),
            readCseq = r.longOpt("read_cseq"),
            lastMsgAt = Date(r.long("last_msg_at")),
            pinnedAt = r.longOpt("pinned_at")?.let { Date(it) },
            muted = r.longOpt("muted") == 1L,
            clearSeq = r.long("clear_seq"),
            peerReadSeq = r.longOpt("peer_read_seq"),
            group = group?.let { ImConversationGroup.fromJson(ImJson.parseObject(it)) },
            atMe = r.longOpt("at_me") == 1L,
        )
    }

    private fun msgRow(m: ImMessage): ContentValues = values(
        "id" to m.id,
        "client_msg_id" to m.clientMsgId,
        "conversation_id" to m.conversationId,
        "seq" to m.seq,
        "cseq" to m.cseq,
        "from_id" to m.from,
        "to_id" to m.to,
        "type" to m.type,
        "content" to ImJson.stringify(m.content),
        "status" to m.status.wire,
        "error_code" to m.errorCode,
        "error_message" to m.errorMessage,
        "created_at" to m.createdAt.time,
        "local_path" to m.localPath,
        "url_fetched_at" to m.urlFetchedAt?.time,
        "sender_role" to m.senderRole,
        "group_id" to m.groupId,
    )

    private fun msg(r: Cursor): ImMessage {
        val statusName = r.str("status")
        val status = ImMessageStatus.entries.firstOrNull { it.wire == statusName }
            ?: throw ImParseError("未知的消息状态 $statusName")
        val from = r.str("from_id")
        return ImMessage(
            id = r.longOpt("id"),
            clientMsgId = r.str("client_msg_id"),
            conversationId = r.longOpt("conversation_id"),
            seq = r.longOpt("seq"),
            cseq = r.longOpt("cseq"),
            from = from,
            to = r.str("to_id"),
            isSelf = from == currentUser,
            type = r.str("type"),
            content = ImJson.parseObject(r.str("content")),
            status = status,
            errorCode = r.strOpt("error_code"),
            errorMessage = r.strOpt("error_message"),
            createdAt = Date(r.long("created_at")),
            localPath = r.strOpt("local_path"),
            urlFetchedAt = r.longOpt("url_fetched_at")?.let { Date(it) },
            senderRole = r.strOpt("sender_role"),
            groupId = r.strOpt("group_id"),
        )
    }

    private fun getConv(db: SQLiteDatabase, id: Long): ImConversation? =
        db.rows("SELECT * FROM conversations WHERE id = ?", arrayOf(id.arg())) { conv(it) }.firstOrNull()

    /** 写会话元数据（不碰 synced_seq；新行 synced_seq 取默认 0）。 */
    private fun putConv(db: SQLiteDatabase, c: ImConversation) {
        val row = convRow(c)
        val n = db.update("conversations", row, "id = ?", arrayOf(c.id.arg()))
        if (n == 0) db.insertOrThrow("conversations", null, row)
    }

    // ---------------- 会话 ----------------

    override suspend fun upsertConversations(list: List<ImConversation>): Unit = tx { db ->
        for (c in list) {
            putConv(db, mergeConversation(getConv(db, c.id), c))
        }
    }

    override suspend fun getConversation(conversationId: Long): ImConversation? =
        withDb { getConv(it, conversationId) }

    override suspend fun conversationByPeer(peerId: String): ImConversation? {
        if (peerId.isEmpty()) return null
        return withDb { db ->
            db.rows("SELECT * FROM conversations WHERE peer_id = ? LIMIT 1", arrayOf(peerId)) { conv(it) }.firstOrNull()
        }
    }

    override suspend fun conversationByGroup(groupId: String): ImConversation? = withDb { db ->
        db.rows("SELECT * FROM conversations WHERE group_id = ? LIMIT 1", arrayOf(groupId.lowercase())) { conv(it) }
            .firstOrNull()
    }

    override suspend fun listConversations(): List<ImConversation> = withDb { db ->
        // SQLite 里 NULL 小于任何值，DESC 时未置顶的自然排最后。
        db.rows("SELECT * FROM conversations ORDER BY pinned_at DESC, last_msg_at DESC, id DESC", arrayOf()) {
            conv(it)
        }
    }

    override suspend fun setReadSeq(conversationId: Long, readSeq: Long, readCseq: Long?): ImConversation? =
        withDb { db ->
            db.update(
                "conversations",
                values("read_seq" to readSeq),
                "id = ? AND read_seq < ?",
                arrayOf(conversationId.arg(), readSeq.arg()),
            )
            if (readCseq != null) {
                db.update(
                    "conversations",
                    values("read_cseq" to readCseq),
                    "id = ? AND (read_cseq IS NULL OR read_cseq < ?)",
                    arrayOf(conversationId.arg(), readCseq.arg()),
                )
            }
            getConv(db, conversationId)
        }

    override suspend fun markAllRead(): Unit = withDb { db ->
        db.execSQL(
            "UPDATE conversations SET read_seq = MAX(read_seq, max_seq), " +
                "read_cseq = COALESCE(MAX(max_cseq, COALESCE(read_cseq, max_cseq)), read_cseq)",
        )
    }

    /** 口径同 [ImConversation.unread]：两个 cseq 都有按 cseq 差，否则按 seq 差。 */
    override suspend fun totalUnread(): Long = withDb { db ->
        db.scalarLong(
            "SELECT COALESCE(SUM(CASE WHEN max_cseq IS NOT NULL AND read_cseq IS NOT NULL " +
                "THEN MAX(max_cseq - read_cseq, 0) ELSE MAX(max_seq - read_seq, 0) END), 0) AS n " +
                "FROM conversations WHERE muted = 0",
            arrayOf(),
        )
    }

    override suspend fun clearMessages(conversationId: Long, clearSeq: Long): Unit = tx { db ->
        val c = getConv(db, conversationId)
        if (c == null || clearSeq <= c.clearSeq) return@tx
        val at = db.rows(
            "SELECT cseq FROM messages WHERE conversation_id = ? AND seq <= ? AND cseq IS NOT NULL " +
                "ORDER BY seq DESC LIMIT 1",
            arrayOf(conversationId.arg(), clearSeq.arg()),
        ) { it.long("cseq") }.firstOrNull()
        putConv(db, clearedConversation(c, clearSeq, cseqAtClear = at))
        db.delete(
            "messages",
            "conversation_id = ? AND seq <= ?",
            arrayOf(conversationId.arg(), clearSeq.arg()),
        )
        val synced = getSynced(db, conversationId)
        setSynced(db, conversationId, maxOf(synced, clearSeq))
    }

    override suspend fun deleteConversation(conversationId: Long): Unit = tx { db ->
        val c = getConv(db, conversationId)
        val group = c?.group
        val me = currentUser ?: ""
        if (group == null) {
            db.delete(
                "messages",
                "conversation_id = ? OR (seq IS NULL AND from_id = ? AND to_id = ? AND to_id <> '' AND group_id IS NULL)",
                arrayOf(conversationId.arg(), me, c?.peer?.userId ?: ""),
            )
        } else {
            db.delete(
                "messages",
                "conversation_id = ? OR (seq IS NULL AND from_id = ? AND lower(group_id) = ?)",
                arrayOf(conversationId.arg(), me, group.groupId.lowercase()),
            )
        }
        db.delete("conversations", "id = ?", arrayOf(conversationId.arg()))
    }

    private suspend fun meta(name: String): String? = withDb { db ->
        db.rows("SELECT value FROM meta WHERE name = ?", arrayOf(name)) { it.str("value") }.firstOrNull()
    }

    private suspend fun setMeta(name: String, value: String): Unit = withDb { db ->
        db.insertWithOnConflict("meta", null, values("name" to name, "value" to value), SQLiteDatabase.CONFLICT_REPLACE)
    }

    override suspend fun changesCursor(): String? = meta(CHANGES_CURSOR_NAME)

    override suspend fun setChangesCursor(cursor: String): Unit = setMeta(CHANGES_CURSOR_NAME, cursor)

    override suspend fun recallsCursor(): String? = meta(RECALLS_CURSOR_NAME)

    override suspend fun setRecallsCursor(cursor: String): Unit = setMeta(RECALLS_CURSOR_NAME, cursor)

    override suspend fun setPeerReadSeq(conversationId: Long, peerReadSeq: Long): ImConversation? = tx { db ->
        db.execSQL(
            "UPDATE conversations SET peer_read_seq = ? WHERE id = ? " +
                "AND (peer_read_seq IS NULL OR peer_read_seq < ?)",
            arrayOf<Any>(peerReadSeq, conversationId, peerReadSeq),
        )
        getConv(db, conversationId)
    }

    override suspend fun syncedSeq(conversationId: Long): Long = withDb { getSynced(it, conversationId) }

    private fun getSynced(db: SQLiteDatabase, conversationId: Long): Long =
        db.rows("SELECT synced_seq FROM conversations WHERE id = ?", arrayOf(conversationId.arg())) {
            it.long("synced_seq")
        }.firstOrNull() ?: 0L

    override suspend fun setSyncedSeq(conversationId: Long, seq: Long): Long =
        withDb { setSynced(it, conversationId, seq) }

    private fun setSynced(db: SQLiteDatabase, conversationId: Long, seq: Long): Long {
        val seqs = db.rows(
            "SELECT seq FROM messages WHERE conversation_id = ? AND seq > ? ORDER BY seq",
            arrayOf(conversationId.arg(), seq.arg()),
        ) { it.long("seq") }
        val s = advanceSynced(seq, seqs)
        val n = db.update(
            "conversations",
            values("synced_seq" to s),
            "id = ?",
            arrayOf(conversationId.arg()),
        )
        return if (n == 0) 0 else s
    }

    // ---------------- 消息 ----------------

    /** 按条件取第一条消息，连同 local_id。 */
    private fun firstMsg(db: SQLiteDatabase, where: String, args: Array<String>): Pair<Long, ImMessage>? =
        db.rows("SELECT * FROM messages WHERE $where", args) { it.long("local_id") to msg(it) }.firstOrNull()

    private fun upsert(db: SQLiteDatabase, message: ImMessage): ImUpsertResult {
        var row = message.id?.let { firstMsg(db, "id = ?", arrayOf(it.arg())) }
        if (row == null) {
            row = firstMsg(db, "from_id = ? AND client_msg_id = ?", arrayOf(message.from, message.clientMsgId))
        }
        val inserted = row == null
        val merged = if (row == null) message else mergeMessage(row.second, message)
        val conv = if (isConfirmed(merged)) getConv(db, merged.conversationId!!) else null
        if (conv != null && merged.seq!! <= conv.clearSeq) {
            if (row != null) {
                db.delete("messages", "local_id = ?", arrayOf(row.first.arg()))
            }
            return ImUpsertResult(merged, false)
        }
        if (row == null) {
            db.insertOrThrow("messages", null, msgRow(merged))
        } else {
            db.update("messages", msgRow(merged), "local_id = ?", arrayOf(row.first.arg()))
        }

        if (isConfirmed(merged)) {
            val convId = merged.conversationId!!
            val bumped = bumpConversation(conv, merged)
            if (bumped != null && bumped !== conv) {
                putConv(db, bumped)
            }
            val s = getSynced(db, convId)
            if (s > 0 && merged.seq == s + 1) setSynced(db, convId, s)
        }
        return ImUpsertResult(merged, inserted)
    }

    override suspend fun upsertMessage(message: ImMessage): ImUpsertResult = tx { upsert(it, message) }

    override suspend fun upsertMessages(messages: List<ImMessage>): List<ImUpsertResult> =
        tx { db -> messages.map { upsert(db, it) } }

    override suspend fun getMessageById(id: Long): ImMessage? = withDb { db ->
        firstMsg(db, "id = ?", arrayOf(id.arg()))?.second
    }

    override suspend fun getMessageByClientMsgId(from: String, clientMsgId: String): ImMessage? = withDb { db ->
        firstMsg(db, "from_id = ? AND client_msg_id = ?", arrayOf(from, clientMsgId))?.second
    }

    override suspend fun messages(conversationId: Long, beforeSeq: Long?, limit: Int): List<ImMessage> =
        withDb { db ->
            val rows = if (beforeSeq == null) {
                db.rows(
                    "SELECT * FROM messages WHERE conversation_id = ? AND seq IS NOT NULL ORDER BY seq DESC LIMIT $limit",
                    arrayOf(conversationId.arg()),
                ) { msg(it) }
            } else {
                db.rows(
                    "SELECT * FROM messages WHERE conversation_id = ? AND seq IS NOT NULL AND seq < ? " +
                        "ORDER BY seq DESC LIMIT $limit",
                    arrayOf(conversationId.arg(), beforeSeq.arg()),
                ) { msg(it) }
            }
            rows.reversed()
        }

    override suspend fun messagesAfter(conversationId: Long, afterSeq: Long, limit: Int): List<ImMessage> =
        withDb { db ->
            db.rows(
                "SELECT * FROM messages WHERE conversation_id = ? AND seq IS NOT NULL AND seq > ? " +
                    "ORDER BY seq ASC LIMIT $limit",
                arrayOf(conversationId.arg(), afterSeq.arg()),
            ) { msg(it) }
        }

    override suspend fun maxLocalSeq(conversationId: Long): Long = withDb { db ->
        db.scalarLong(
            "SELECT COALESCE(MAX(seq), 0) AS n FROM messages WHERE conversation_id = ?",
            arrayOf(conversationId.arg()),
        )
    }

    override suspend fun isContiguous(conversationId: Long, fromSeq: Long, toSeq: Long): Boolean {
        if (fromSeq > toSeq) return true
        return withDb { db ->
            db.scalarLong(
                "SELECT COUNT(DISTINCT seq) AS n FROM messages WHERE conversation_id = ? AND seq BETWEEN ? AND ?",
                arrayOf(conversationId.arg(), fromSeq.arg(), toSeq.arg()),
            ) == toSeq - fromSeq + 1
        }
    }

    override suspend fun unconfirmedMessages(peerId: String): List<ImMessage> = withDb { db ->
        db.rows(
            "SELECT * FROM messages WHERE seq IS NULL AND from_id = ? AND to_id = ? AND group_id IS NULL ORDER BY local_id",
            arrayOf(currentUser ?: "", peerId),
        ) { msg(it) }
    }

    override suspend fun unconfirmedGroupMessages(groupId: String): List<ImMessage> = withDb { db ->
        db.rows(
            "SELECT * FROM messages WHERE seq IS NULL AND from_id = ? AND lower(group_id) = ? ORDER BY local_id",
            arrayOf(currentUser ?: "", groupId.lowercase()),
        ) { msg(it) }
    }
}
