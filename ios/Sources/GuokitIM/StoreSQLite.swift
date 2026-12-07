// 对应 Dart：flutter/lib/src/store_sqlite.dart
//
// SQLite 存储（iOS 默认）：每个用户一个库文件 `guokit_im_<userId>.db`，表结构与 Flutter 完全相同（spec §3.4）。
//
// 时间列一律存 UTC 毫秒时间戳（INTEGER）；`content`、`last_message`、`group_info` 存 JSON 文本；
// `messages` 不存 is_self，读出时按 `from_id == 当前用户` 算。
//
// 与 Dart 的不可直译处：
// - sqflite 的 `openDatabase(version:onCreate:onUpgrade:)` 改成自己读写 `PRAGMA user_version`：
//   新库（0）在事务里直接建到 v7 结构，老库按 v1→v7 逐级 ALTER，最后写回 7；比 7 大（降级）时不动结构，与 sqflite 一致。
// - Dart 的 `DatabaseFactory` + `directory` 注入改成只注入目录（测试传临时目录）。
// - SQLite 连接只在本 actor 内使用；内部全是同步调用，外面看到的是 actor 的 async 方法。
import Foundation

private let schema = [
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
    """,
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
    """,
    "CREATE INDEX idx_messages_conv_seq ON messages (conversation_id, seq)",
    metaSchema,
]

/// 当前库结构版本。
private let schemaVersion = 7

/// 键值表，存会话设置与撤回增量补齐的游标。
private let metaSchema = "CREATE TABLE meta (name TEXT PRIMARY KEY, value TEXT NOT NULL)"
private let changesCursorName = "conversation_changes_cursor"
private let recallsCursorName = "recalls_cursor"

/// 逐级升级：下标 i 是 v(i+2) 的语句，即 `upgrades[0]` 为 v1 → v2。
private let upgrades: [[String]] = [
    // v1 → v2（会话置顶、免打扰、清空）。
    [
        "ALTER TABLE conversations ADD COLUMN pinned_at INTEGER",
        "ALTER TABLE conversations ADD COLUMN muted INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE conversations ADD COLUMN clear_seq INTEGER NOT NULL DEFAULT 0",
        metaSchema,
    ],
    // v2 → v3（客服消息的发送者角色）。
    ["ALTER TABLE messages ADD COLUMN sender_role TEXT"],
    // v3 → v4（对方已读）。可空：nil = 站点没开启 / 旧服务端 / 客服会话。
    ["ALTER TABLE conversations ADD COLUMN peer_read_seq INTEGER"],
    // v4 → v5（好友备注）。
    ["ALTER TABLE conversations ADD COLUMN peer_remark TEXT NOT NULL DEFAULT ''"],
    // v5 → v6（群）。`peer_id` 的 NOT NULL 去不掉，群会话写空串；`group_id` 存小写方便按群查，原样写法在 `group_info` 里。
    [
        "ALTER TABLE conversations ADD COLUMN group_id TEXT",
        "ALTER TABLE conversations ADD COLUMN group_info TEXT",
        "ALTER TABLE conversations ADD COLUMN at_me INTEGER NOT NULL DEFAULT 0",
        "ALTER TABLE messages ADD COLUMN group_id TEXT",
    ],
    // v6 → v7（群变动消息不计未读）。可空、无默认：旧行 NULL 即按 seq 差算未读。
    [
        "ALTER TABLE conversations ADD COLUMN max_cseq INTEGER",
        "ALTER TABLE conversations ADD COLUMN read_cseq INTEGER",
        "ALTER TABLE messages ADD COLUMN cseq INTEGER",
    ],
]

/// 库文件名：userId 里 `[A-Za-z0-9_-]` 以外的字符换成 `_`。
func sqliteFileName(_ userId: String) -> String {
    let safe = String(String.UnicodeScalarView(userId.unicodeScalars.map { u -> Unicode.Scalar in
        switch u {
        case "A"..."Z", "a"..."z", "0"..."9", "_", "-": return u
        default: return "_"
        }
    }))
    return "guokit_im_\(safe).db"
}

// MARK: - 行映射用的小工具

private func ms(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }
private func fromMs(_ v: Int) -> Date { Date(timeIntervalSince1970: Double(v) / 1000) }

private func jsonText(_ obj: [String: Any]) throws -> String {
    let data = try JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed])
    return String(decoding: data, as: UTF8.self)
}

private func jsonObject(_ text: String) throws -> [String: Any] {
    guard let m = try JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed]) as? [String: Any] else {
        throw ImParseError("存储的 JSON 不是对象")
    }
    return m
}

/// 一行的列名与值，保持顺序，拼 INSERT / UPDATE 用。
private typealias Row = [(String, SQLValue)]

/// SDK 默认的本地存储（iOS / macOS）。不对外导出，接入方要换存储请实现 `ImStore`。
actor SqliteImStore: ImStore {
    private let directory: @Sendable () async throws -> URL
    private var db: SQLiteDB?
    private var currentUser: String?

    /// `directory` 默认 `Application Support`（测试传临时目录）。
    init(directory: (@Sendable () async throws -> URL)? = nil) {
        self.directory = directory ?? SqliteImStore.defaultDirectory
    }

    @Sendable private static func defaultDirectory() async throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    var userId: String? { currentUser }

    private func conn() throws -> SQLiteDB {
        guard let db else { throw ImStateError.notOpen }
        return db
    }

    private func pathOf(_ userId: String) async throws -> URL {
        try await directory().appendingPathComponent(sqliteFileName(userId))
    }

    func open(_ userId: String) async throws {
        if db != nil && currentUser == userId { return }
        close()
        let url = try await pathOf(userId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let conn = try SQLiteDB(path: url.path)
        do {
            try migrate(conn)
            // 先改再记已打开：改失败时 open 抛错，下次登录不会被开头的「已打开」跳过
            try conn.execute(
                "UPDATE messages SET status = ?, error_code = ?, error_message = ? WHERE status = ?",
                [.text(ImMessageStatus.failed.rawValue), .text(interruptedCode), .text(interruptedMessage),
                 .text(ImMessageStatus.sending.rawValue)])
        } catch {
            conn.close()
            throw error
        }
        // await 期间可能有别的 open 抢先完成：以本次为准，关掉它（与 Dart 一样，后到的覆盖）。
        db?.close()
        db = conn
        currentUser = userId
    }

    /// 新库直接建到当前结构；老库逐级升级；都在一个事务里，最后写回版本号。
    private func migrate(_ conn: SQLiteDB) throws {
        let from = try conn.userVersion()
        if from == schemaVersion { return }
        try conn.transaction {
            if from == 0 {
                for sql in schema { try conn.execute(sql) }
            } else if from < schemaVersion {
                for v in from..<schemaVersion {
                    for sql in upgrades[v - 1] { try conn.execute(sql) }
                }
            }
            try conn.setUserVersion(schemaVersion)
        }
    }

    func close() {
        let d = db
        db = nil
        currentUser = nil
        d?.close()
    }

    func deleteAll(_ userId: String) async throws {
        if currentUser == userId { close() }
        let path = try await pathOf(userId).path
        let fm = FileManager.default
        for p in [path, path + "-journal", path + "-wal", path + "-shm"] where fm.fileExists(atPath: p) {
            try fm.removeItem(atPath: p)
        }
    }

    // MARK: 行映射

    private static func convRow(_ c: ImConversation) throws -> Row {
        [
            ("id", .int(Int64(c.id))),
            ("type", .text(c.type)),
            ("peer_id", .text(c.peer.userId)),
            ("peer_nickname", .text(c.peer.nickname)),
            ("peer_avatar", .text(c.peer.avatarUrl)),
            ("peer_remark", .text(c.peer.remark)),
            ("last_message", SQLValue(try c.lastMessage.map { try jsonText($0.toJson()) })),
            ("max_seq", .int(Int64(c.maxSeq))),
            ("read_seq", .int(Int64(c.readSeq))),
            ("max_cseq", SQLValue(c.maxCseq)),
            ("read_cseq", SQLValue(c.readCseq)),
            ("last_msg_at", .int(Int64(ms(c.lastMsgAt)))),
            ("pinned_at", SQLValue(c.pinnedAt.map(ms))),
            ("muted", .int(c.muted ? 1 : 0)),
            ("clear_seq", .int(Int64(c.clearSeq))),
            ("peer_read_seq", SQLValue(c.peerReadSeq)),
            ("group_id", SQLValue(c.group?.groupId.lowercased())),
            ("group_info", SQLValue(try c.group.map { try jsonText($0.toJson()) })),
            ("at_me", .int(c.atMe ? 1 : 0)),
        ]
    }

    private static func conv(_ r: SQLRow) throws -> ImConversation {
        let last = try r.stringOpt("last_message")
        let group = try r.stringOpt("group_info")
        return ImConversation(
            id: try r.int("id"),
            type: try r.string("type"),
            peer: ImPeer(
                userId: try r.string("peer_id"),
                nickname: try r.string("peer_nickname"),
                avatarUrl: try r.string("peer_avatar"),
                remark: try r.stringOpt("peer_remark") ?? ""),
            lastMessage: try last.map { try ImMessagePreview(json: try jsonObject($0)) },
            maxSeq: try r.int("max_seq"),
            readSeq: try r.int("read_seq"),
            maxCseq: try r.intOpt("max_cseq"),
            readCseq: try r.intOpt("read_cseq"),
            lastMsgAt: fromMs(try r.int("last_msg_at")),
            pinnedAt: try r.intOpt("pinned_at").map(fromMs),
            muted: r["muted"] == .int(1),
            clearSeq: try r.int("clear_seq"),
            peerReadSeq: try r.intOpt("peer_read_seq"),
            group: try group.map { try ImConversationGroup(json: try jsonObject($0)) },
            atMe: r["at_me"] == .int(1))
    }

    private static func msgRow(_ m: ImMessage) throws -> Row {
        [
            ("id", SQLValue(m.id)),
            ("client_msg_id", .text(m.clientMsgId)),
            ("conversation_id", SQLValue(m.conversationId)),
            ("seq", SQLValue(m.seq)),
            ("cseq", SQLValue(m.cseq)),
            ("from_id", .text(m.from)),
            ("to_id", .text(m.to)),
            ("type", .text(m.type)),
            ("content", .text(try jsonText(JSONValue.anyObject(m.content)))),
            ("status", .text(m.status.rawValue)),
            ("error_code", SQLValue(m.errorCode)),
            ("error_message", SQLValue(m.errorMessage)),
            ("created_at", .int(Int64(ms(m.createdAt)))),
            ("local_path", SQLValue(m.localPath)),
            ("url_fetched_at", SQLValue(m.urlFetchedAt.map(ms))),
            ("sender_role", SQLValue(m.senderRole)),
            ("group_id", SQLValue(m.groupId)),
        ]
    }

    private func msg(_ r: SQLRow) throws -> ImMessage {
        let statusName = try r.string("status")
        guard let status = ImMessageStatus(rawValue: statusName) else {
            throw ImParseError("未知的消息状态 \(statusName)")
        }
        let from = try r.string("from_id")
        return ImMessage(
            id: try r.intOpt("id"),
            clientMsgId: try r.string("client_msg_id"),
            conversationId: try r.intOpt("conversation_id"),
            seq: try r.intOpt("seq"),
            cseq: try r.intOpt("cseq"),
            from: from,
            to: try r.string("to_id"),
            isSelf: from == currentUser,
            type: try r.string("type"),
            content: JSONValue.object(from: try jsonObject(try r.string("content"))),
            status: status,
            errorCode: try r.stringOpt("error_code"),
            errorMessage: try r.stringOpt("error_message"),
            createdAt: fromMs(try r.int("created_at")),
            localPath: try r.stringOpt("local_path"),
            urlFetchedAt: try r.intOpt("url_fetched_at").map(fromMs),
            senderRole: try r.stringOpt("sender_role"),
            groupId: try r.stringOpt("group_id"))
    }

    private static func insert(_ db: SQLiteDB, _ table: String, _ row: Row, orReplace: Bool = false) throws {
        let cols = row.map(\.0).joined(separator: ", ")
        let marks = Array(repeating: "?", count: row.count).joined(separator: ", ")
        try db.execute("INSERT \(orReplace ? "OR REPLACE " : "")INTO \(table) (\(cols)) VALUES (\(marks))", row.map(\.1))
    }

    @discardableResult
    private static func update(_ db: SQLiteDB, _ table: String, _ row: Row, where w: String, _ args: [SQLValue]) throws -> Int {
        let sets = row.map { "\($0.0) = ?" }.joined(separator: ", ")
        return try db.execute("UPDATE \(table) SET \(sets) WHERE \(w)", row.map(\.1) + args)
    }

    private static func getConv(_ db: SQLiteDB, _ id: Int) throws -> ImConversation? {
        try db.query("SELECT * FROM conversations WHERE id = ?", [.int(Int64(id))]).first.map(conv)
    }

    /// 写会话元数据（不碰 synced_seq；新行 synced_seq 取默认 0）。
    private static func putConv(_ db: SQLiteDB, _ c: ImConversation) throws {
        let row = try convRow(c)
        let n = try update(db, "conversations", row, where: "id = ?", [.int(Int64(c.id))])
        if n == 0 { try insert(db, "conversations", row) }
    }

    // MARK: 会话

    func upsertConversations(_ list: [ImConversation]) throws {
        let db = try conn()
        try db.transaction {
            for c in list {
                try Self.putConv(db, mergeConversation(try Self.getConv(db, c.id), c))
            }
        }
    }

    func getConversation(_ conversationId: Int) throws -> ImConversation? {
        try Self.getConv(conn(), conversationId)
    }

    func conversationByPeer(_ peerId: String) throws -> ImConversation? {
        if peerId.isEmpty { return nil }
        return try conn().query("SELECT * FROM conversations WHERE peer_id = ? LIMIT 1", [.text(peerId)]).first.map(Self.conv)
    }

    func conversationByGroup(_ groupId: String) throws -> ImConversation? {
        try conn().query("SELECT * FROM conversations WHERE group_id = ? LIMIT 1", [.text(groupId.lowercased())])
            .first.map(Self.conv)
    }

    func listConversations() throws -> [ImConversation] {
        // SQLite 里 NULL 小于任何值，DESC 时未置顶的自然排最后。
        try conn().query("SELECT * FROM conversations ORDER BY pinned_at DESC, last_msg_at DESC, id DESC").map(Self.conv)
    }

    func setReadSeq(_ conversationId: Int, readSeq: Int, readCseq: Int?) throws -> ImConversation? {
        let db = try conn()
        let id = SQLValue.int(Int64(conversationId))
        try db.execute("UPDATE conversations SET read_seq = ? WHERE id = ? AND read_seq < ?",
                       [.int(Int64(readSeq)), id, .int(Int64(readSeq))])
        if let readCseq {
            try db.execute(
                "UPDATE conversations SET read_cseq = ? WHERE id = ? AND (read_cseq IS NULL OR read_cseq < ?)",
                [.int(Int64(readCseq)), id, .int(Int64(readCseq))])
        }
        return try Self.getConv(db, conversationId)
    }

    func markAllRead() throws {
        try conn().execute(
            "UPDATE conversations SET read_seq = MAX(read_seq, max_seq), "
                + "read_cseq = COALESCE(MAX(max_cseq, COALESCE(read_cseq, max_cseq)), read_cseq)")
    }

    /// 口径同 `ImConversation.unread`：两个 cseq 都有按 cseq 差，否则按 seq 差。
    func totalUnread() throws -> Int {
        let rows = try conn().query(
            "SELECT COALESCE(SUM(CASE WHEN max_cseq IS NOT NULL AND read_cseq IS NOT NULL "
                + "THEN MAX(max_cseq - read_cseq, 0) ELSE MAX(max_seq - read_seq, 0) END), 0) AS n "
                + "FROM conversations WHERE muted = 0")
        return try rows[0].int("n")
    }

    func clearMessages(_ conversationId: Int, clearSeq: Int) throws {
        let db = try conn()
        let id = SQLValue.int(Int64(conversationId)), cs = SQLValue.int(Int64(clearSeq))
        try db.transaction {
            guard let c = try Self.getConv(db, conversationId), clearSeq > c.clearSeq else { return }
            let at = try db.query(
                "SELECT cseq FROM messages WHERE conversation_id = ? AND seq <= ? AND cseq IS NOT NULL "
                    + "ORDER BY seq DESC LIMIT 1", [id, cs])
            try Self.putConv(db, clearedConversation(c, clearSeq, cseqAtClear: try at.first?.int("cseq")))
            try db.execute("DELETE FROM messages WHERE conversation_id = ? AND seq <= ?", [id, cs])
            let synced = try Self.getSynced(db, conversationId)
            _ = try Self.setSynced(db, conversationId, max(synced, clearSeq))
        }
    }

    func deleteConversation(_ conversationId: Int) throws {
        let db = try conn()
        let me = SQLValue(currentUser)
        try db.transaction {
            let c = try Self.getConv(db, conversationId)
            let id = SQLValue.int(Int64(conversationId))
            if let group = c?.group {
                try db.execute(
                    "DELETE FROM messages WHERE conversation_id = ? OR (seq IS NULL AND from_id = ? AND lower(group_id) = ?)",
                    [id, me, .text(group.groupId.lowercased())])
            } else {
                try db.execute(
                    "DELETE FROM messages WHERE conversation_id = ? OR (seq IS NULL AND from_id = ? AND to_id = ? "
                        + "AND to_id <> '' AND group_id IS NULL)",
                    [id, me, .text(c?.peer.userId ?? "")])
            }
            try db.execute("DELETE FROM conversations WHERE id = ?", [id])
        }
    }

    private func meta(_ name: String) throws -> String? {
        try conn().query("SELECT value FROM meta WHERE name = ?", [.text(name)]).first?.string("value")
    }

    private func setMeta(_ name: String, _ value: String) throws {
        try Self.insert(conn(), "meta", [("name", .text(name)), ("value", .text(value))], orReplace: true)
    }

    func changesCursor() throws -> String? { try meta(changesCursorName) }

    func setChangesCursor(_ cursor: String) throws { try setMeta(changesCursorName, cursor) }

    func recallsCursor() throws -> String? { try meta(recallsCursorName) }

    func setRecallsCursor(_ cursor: String) throws { try setMeta(recallsCursorName, cursor) }

    func setPeerReadSeq(_ conversationId: Int, peerReadSeq: Int) throws -> ImConversation? {
        let db = try conn()
        return try db.transaction {
            let p = SQLValue.int(Int64(peerReadSeq))
            try db.execute(
                "UPDATE conversations SET peer_read_seq = ? WHERE id = ? AND (peer_read_seq IS NULL OR peer_read_seq < ?)",
                [p, .int(Int64(conversationId)), p])
            return try Self.getConv(db, conversationId)
        }
    }

    func syncedSeq(_ conversationId: Int) throws -> Int {
        try Self.getSynced(conn(), conversationId)
    }

    private static func getSynced(_ db: SQLiteDB, _ conversationId: Int) throws -> Int {
        try db.query("SELECT synced_seq FROM conversations WHERE id = ?", [.int(Int64(conversationId))])
            .first?.int("synced_seq") ?? 0
    }

    func setSyncedSeq(_ conversationId: Int, seq: Int) throws -> Int {
        try Self.setSynced(conn(), conversationId, seq)
    }

    private static func setSynced(_ db: SQLiteDB, _ conversationId: Int, _ seq: Int) throws -> Int {
        let rows = try db.query(
            "SELECT seq FROM messages WHERE conversation_id = ? AND seq > ? ORDER BY seq",
            [.int(Int64(conversationId)), .int(Int64(seq))])
        let s = advanceSynced(seq, try rows.map { try $0.int("seq") })
        let n = try db.execute("UPDATE conversations SET synced_seq = ? WHERE id = ?",
                               [.int(Int64(s)), .int(Int64(conversationId))])
        return n == 0 ? 0 : s
    }

    // MARK: 消息

    private func upsert(_ db: SQLiteDB, _ message: ImMessage) throws -> ImUpsertResult {
        var rows: [SQLRow] = []
        if let id = message.id {
            rows = try db.query("SELECT * FROM messages WHERE id = ?", [.int(Int64(id))])
        }
        if rows.isEmpty {
            rows = try db.query("SELECT * FROM messages WHERE from_id = ? AND client_msg_id = ?",
                                [.text(message.from), .text(message.clientMsgId)])
        }
        let inserted = rows.isEmpty
        let merged = inserted ? message : mergeMessage(try msg(rows[0]), message)
        let conv = isConfirmed(merged) ? try Self.getConv(db, merged.conversationId!) : nil
        let localId = rows.first?["local_id"] ?? .null
        if let conv, merged.seq! <= conv.clearSeq {
            if !inserted {
                try db.execute("DELETE FROM messages WHERE local_id = ?", [localId])
            }
            return ImUpsertResult(message: merged, inserted: false)
        }
        if inserted {
            try Self.insert(db, "messages", try Self.msgRow(merged))
        } else {
            try Self.update(db, "messages", try Self.msgRow(merged), where: "local_id = ?", [localId])
        }

        if isConfirmed(merged) {
            let convId = merged.conversationId!
            // Dart 用 identical 判断「没变」；值类型这里用相等判断，结果一致（bump 的每处改动都有严格条件）。
            if let bumped = bumpConversation(conv, merged), bumped != conv {
                try Self.putConv(db, bumped)
            }
            let s = try Self.getSynced(db, convId)
            if s > 0 && merged.seq == s + 1 { _ = try Self.setSynced(db, convId, s) }
        }
        return ImUpsertResult(message: merged, inserted: inserted)
    }

    func upsertMessage(_ message: ImMessage) throws -> ImUpsertResult {
        let db = try conn()
        return try db.transaction { try upsert(db, message) }
    }

    func upsertMessages(_ messages: [ImMessage]) throws -> [ImUpsertResult] {
        let db = try conn()
        return try db.transaction { try messages.map { try upsert(db, $0) } }
    }

    func getMessageById(_ id: Int) throws -> ImMessage? {
        try conn().query("SELECT * FROM messages WHERE id = ?", [.int(Int64(id))]).first.map { try msg($0) }
    }

    func getMessageByClientMsgId(_ from: String, clientMsgId: String) throws -> ImMessage? {
        try conn().query("SELECT * FROM messages WHERE from_id = ? AND client_msg_id = ?", [.text(from), .text(clientMsgId)])
            .first.map { try msg($0) }
    }

    func messages(_ conversationId: Int, beforeSeq: Int?, limit: Int) throws -> [ImMessage] {
        var args: [SQLValue] = [.int(Int64(conversationId))]
        var w = "conversation_id = ? AND seq IS NOT NULL"
        if let beforeSeq {
            w += " AND seq < ?"
            args.append(.int(Int64(beforeSeq)))
        }
        args.append(.int(Int64(limit)))
        let rows = try conn().query("SELECT * FROM messages WHERE \(w) ORDER BY seq DESC LIMIT ?", args)
        return try rows.reversed().map { try msg($0) }
    }

    func messagesAfter(_ conversationId: Int, afterSeq: Int, limit: Int) throws -> [ImMessage] {
        try conn().query(
            "SELECT * FROM messages WHERE conversation_id = ? AND seq IS NOT NULL AND seq > ? ORDER BY seq ASC LIMIT ?",
            [.int(Int64(conversationId)), .int(Int64(afterSeq)), .int(Int64(limit))]
        ).map { try msg($0) }
    }

    func maxLocalSeq(_ conversationId: Int) throws -> Int {
        try conn().query("SELECT COALESCE(MAX(seq), 0) AS n FROM messages WHERE conversation_id = ?",
                         [.int(Int64(conversationId))])[0].int("n")
    }

    func isContiguous(_ conversationId: Int, fromSeq: Int, toSeq: Int) throws -> Bool {
        if fromSeq > toSeq { return true }
        let n = try conn().query(
            "SELECT COUNT(DISTINCT seq) AS n FROM messages WHERE conversation_id = ? AND seq BETWEEN ? AND ?",
            [.int(Int64(conversationId)), .int(Int64(fromSeq)), .int(Int64(toSeq))])[0].int("n")
        return n == toSeq - fromSeq + 1
    }

    func unconfirmedMessages(_ peerId: String) throws -> [ImMessage] {
        try conn().query(
            "SELECT * FROM messages WHERE seq IS NULL AND from_id = ? AND to_id = ? AND group_id IS NULL ORDER BY local_id",
            [SQLValue(currentUser), .text(peerId)]).map { try msg($0) }
    }

    func unconfirmedGroupMessages(_ groupId: String) throws -> [ImMessage] {
        try conn().query(
            "SELECT * FROM messages WHERE seq IS NULL AND from_id = ? AND lower(group_id) = ? ORDER BY local_id",
            [SQLValue(currentUser), .text(groupId.lowercased())]).map { try msg($0) }
    }
}
