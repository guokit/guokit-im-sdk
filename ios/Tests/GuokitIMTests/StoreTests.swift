// 对应 Dart：flutter/test/store_test.dart（另含 models_time_test.dart 里断言 previewOf 的那段）
//
// 内存与 SQLite 两种实现跑同一组用例：`StoreTestsBase` 放用例，两个子类各给一种存储；基类自身不跑。
// 辅助类型与函数都带 `st` 前缀，避免和别的测试文件撞名。
import XCTest
@testable import GuokitIM

private let stT0: Date = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 0)!
    return c.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 2))!
}()

private func stConv(_ id: Int, _ peer: String, maxSeq: Int = 0, readSeq: Int = 0) -> ImConversation {
    ImConversation(
        id: id, type: "c2c", peer: ImPeer(userId: peer, nickname: peer, avatarUrl: ""),
        maxSeq: maxSeq, readSeq: readSeq, lastMsgAt: stT0.addingTimeInterval(Double(id) * 60))
}

private func stMsg(id: Int? = nil, seq: Int? = nil, from: String = "u2", cid: String = "c", conv: Int? = 1) -> ImMessage {
    ImMessage(
        id: id, clientMsgId: cid, conversationId: conv, seq: seq, from: from,
        to: from == "u1" ? "u2" : "u1", isSelf: from == "u1", type: "text",
        content: ["text": .string("hi \(cid)")], status: id == nil ? .sending : .sent, createdAt: stT0)
}

// XCTAssert 的自动闭包不能 await，这几个包一层。
func stEq<T: Equatable>(_ a: @autoclosure () async throws -> T, _ b: T, file: StaticString = #filePath, line: UInt = #line) async rethrows {
    let v = try await a()
    XCTAssertEqual(v, b, file: file, line: line)
}
func stTrue(_ a: @autoclosure () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async rethrows {
    let v = try await a()
    XCTAssertTrue(v, file: file, line: line)
}
func stFalse(_ a: @autoclosure () async throws -> Bool, file: StaticString = #filePath, line: UInt = #line) async rethrows {
    let v = try await a()
    XCTAssertFalse(v, file: file, line: line)
}
func stNil<T>(_ a: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async rethrows {
    let v = try await a()
    XCTAssertNil(v, file: file, line: line)
}

/// 每次新建一个临时目录给 SQLite 用，测试结束删掉。
final class STTempDir {
    let url: URL
    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("guokit_im_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    func remove() { try? FileManager.default.removeItem(at: url) }
}

class StoreTestsBase: XCTestCase {
    // 基类只放用例，不单独跑。
    override class var defaultTestSuite: XCTestSuite {
        self == StoreTestsBase.self ? XCTestSuite(name: "StoreTestsBase（基类不跑）") : super.defaultTestSuite
    }

    var s: (any ImStore)!
    var tempDirs: [STTempDir] = []

    /// 子类给一种存储（未打开）。
    func makeStore() throws -> any ImStore { fatalError("子类实现") }

    override func setUp() async throws {
        s = try makeStore()
        try await s.open("u1")
        try await s.upsertConversations([stConv(1, "u2", maxSeq: 5, readSeq: 2)])
    }

    override func tearDown() async throws {
        try await s?.close()
        for d in tempDirs { d.remove() }
        tempDirs = []
    }

    func testSendingInsertedByClientMsgIdThenMergedWithServerVersion() async throws {
        // 发送中按 clientMsgId 插入，服务端版本合并后只有一条、为 sent、保留 localPath
        let local = stMsg(from: "u1", cid: "a", conv: nil).copyWith(
            status: .failed, errorCode: "NETWORK", localPath: "/tmp/a.png")
        try await stTrue(try await s.upsertMessage(local).inserted)
        try await stEq(try await s.unconfirmedMessages("u2").count, 1)

        let r = try await s.upsertMessage(stMsg(id: 9, seq: 6, from: "u1", cid: "a"))
        XCTAssertFalse(r.inserted)
        XCTAssertEqual(r.message.status, .sent)
        XCTAssertEqual(r.message.localPath, "/tmp/a.png")
        XCTAssertNil(r.message.errorCode)
        try await stTrue(try await s.unconfirmedMessages("u2").isEmpty)
        try await stEq(try await s.messages(1).map(\.id), [9])

        // 推送再到一次不新增；本地版本不能把已确认的降级
        try await stFalse(try await s.upsertMessage(stMsg(id: 9, seq: 6, from: "u1", cid: "a")).inserted)
        _ = try await s.upsertMessage(local)
        try await stEq(try await s.getMessageById(9)?.status, .sent)
        // 本人发的消息推进 maxSeq 并把 readSeq 推到该条
        let c = try await s.getConversation(1)!
        XCTAssertEqual(c.maxSeq, 6)
        XCTAssertEqual(c.readSeq, 6)
        XCTAssertEqual(c.lastMessage?.preview, "hi a")
    }

    func testReopenTurnsLeftoverSendingIntoFailed() async throws {
        _ = try await s.upsertMessage(stMsg(from: "u1", cid: "left", conv: nil))
        try await s.close()
        try await s.open("u1")
        let list = try await s.unconfirmedMessages("u2")
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.clientMsgId, "left")
        XCTAssertEqual(list.first?.status, .failed)
        XCTAssertEqual(list.first?.errorCode, interruptedCode)
        XCTAssertEqual(list.first?.errorMessage, interruptedMessage)
    }

    func testDedupById() async throws {
        _ = try await s.upsertMessage(stMsg(id: 1, seq: 1, cid: "x"))
        _ = try await s.upsertMessages([stMsg(id: 1, seq: 1, cid: "x"), stMsg(id: 2, seq: 2, cid: "y")])
        try await stEq(try await s.messages(1).map(\.id), [1, 2])
    }

    func testReadSeqOnlyForwardAndMarkAllRead() async throws {
        try await s.upsertConversations([stConv(2, "u3", maxSeq: 4, readSeq: 1)])
        try await stEq(try await s.totalUnread(), 6)
        try await stEq(try await s.setReadSeq(1, readSeq: 4)?.readSeq, 4)
        try await stEq(try await s.setReadSeq(1, readSeq: 3)?.readSeq, 4)
        try await s.markAllRead()
        try await stEq(try await s.totalUnread(), 0)
        try await stEq(try await s.listConversations().map(\.id), [2, 1])
    }

    func testMessagesPagingAndSyncedSeqAdvance() async throws {
        _ = try await s.upsertMessages((1...5).map { (i: Int) in stMsg(id: i, seq: i, cid: "m\(i)") })
        try await stEq(try await s.messages(1, limit: 2).map(\.seq), [4, 5])
        try await stEq(try await s.messages(1, beforeSeq: 4, limit: 2).map(\.seq), [2, 3])
        try await stEq(try await s.messagesAfter(1, afterSeq: 2, limit: 2).map(\.seq), [3, 4])
        try await stEq(try await s.messagesAfter(1, afterSeq: 5, limit: 2).map(\.seq), [])
        try await stTrue(try await s.isContiguous(1, fromSeq: 1, toSeq: 5))
        try await stEq(try await s.setSyncedSeq(1, seq: 3), 5)
        _ = try await s.upsertMessage(stMsg(id: 7, seq: 7, cid: "m7"))
        try await stEq(try await s.syncedSeq(1), 5)
        try await stFalse(try await s.isContiguous(1, fromSeq: 5, toSeq: 7))
        _ = try await s.upsertMessage(stMsg(id: 6, seq: 6, cid: "m6"))
        try await stEq(try await s.syncedSeq(1), 7)
    }

    func testPeerRemarkRoundTrip() async throws {
        let c = stConv(7, "p7", maxSeq: 1)
        try await s.upsertConversations([c.copyWith(peer: c.peer.copyWith(remark: "老七"))])
        try await stEq(try await s.conversationByPeer("p7")?.peer.remark, "老七")
    }

    func testPinnedFirstMutedNotCountedChangesCursorPersisted() async throws {
        func conv(_ id: Int, pinned: Int? = nil, muted: Bool = false) -> ImConversation {
            stConv(id, "p\(id)", maxSeq: 1).copyWith(
                pinnedAt: .some(pinned.map { stT0.addingTimeInterval(Double($0) * 3600) }), muted: muted)
        }
        try await s.upsertConversations([conv(2, pinned: 1), conv(3, pinned: 2), conv(4, muted: true)])
        try await stEq(try await s.listConversations().map(\.id), [3, 2, 4, 1])
        try await stEq(try await s.totalUnread(), 5) // 会话 1 的 3 条 + 2、3 各 1 条
        try await stNil(try await s.changesCursor())
        try await s.setChangesCursor("a")
        try await s.setChangesCursor("b")
        try await stEq(try await s.changesCursor(), "b")
    }

    func testClearMessages() async throws {
        // clearMessages 清掉旧消息、推进 syncedSeq，之后不再收清空范围内的
        _ = try await s.upsertMessages((1...5).map { (i: Int) in stMsg(id: i, seq: i, cid: "m\(i)") })
        _ = try await s.setSyncedSeq(1, seq: 2)
        try await s.clearMessages(1, clearSeq: 4)
        try await stEq(try await s.messages(1).map(\.seq), [5])
        let r = try await s.upsertMessage(stMsg(id: 3, seq: 3, cid: "m3"))
        XCTAssertFalse(r.inserted)
        try await stNil(try await s.getMessageById(3))
        let c = try await s.getConversation(1)!
        XCTAssertEqual(c.clearSeq, 4)
        XCTAssertEqual(c.readSeq, 4)
        try await stEq(try await s.syncedSeq(1), 5)
        // 服务端 clear_seq 更大且最后消息为 nil：不退回本地旧预览
        _ = try await s.upsertMessage(stMsg(id: 6, seq: 6, cid: "m6"))
        try await s.upsertConversations([stConv(1, "u2", maxSeq: 6, readSeq: 6).copyWith(clearSeq: 6)])
        try await stNil(try await s.getConversation(1)?.lastMessage)
    }

    func testDeleteConversationRemovesMessagesIncludingUnconfirmed() async throws {
        _ = try await s.upsertMessages([
            stMsg(id: 1, seq: 1, cid: "a"),
            stMsg(from: "u1", cid: "b", conv: nil),
            stMsg(id: 9, seq: 1, from: "u3", cid: "c", conv: 2),
        ])
        try await s.deleteConversation(1)
        try await stNil(try await s.getConversation(1))
        try await stTrue(try await s.messages(1).isEmpty)
        try await stTrue(try await s.unconfirmedMessages("u2").isEmpty)
        try await stEq(try await s.messages(2).map(\.id), [9])
    }

    func testRecallIsIrreversible() async throws {
        // 撤回不可逆：内容与预览替换、localPath 清空，旧版本与旧列表不覆盖
        let orig = stMsg(id: 5, seq: 5, from: "u1", cid: "r")
        _ = try await s.upsertMessage(orig.copyWith(localPath: "/a.jpg"))
        try await s.upsertConversations([
            try await s.getConversation(1)!.copyWith(
                lastMessage: ImMessagePreview(seq: 5, from: "u1", type: "text", preview: "hi r", createdAt: stT0)),
        ])
        let stale = try await s.getConversation(1)! // 在途的旧列表
        _ = try await s.upsertMessage(orig.copyWith(type: "recalled", content: ["by": "sender"]))
        _ = try await s.upsertMessage(orig)
        try await s.upsertConversations([stale])
        let m = try await s.getMessageById(5)!
        XCTAssertTrue(m.isRecalled)
        XCTAssertEqual(m.recalledBy, "sender")
        XCTAssertNil(m.content["text"])
        XCTAssertNil(m.localPath)
        let c = try await s.getConversation(1)!
        XCTAssertEqual(c.lastMessage?.preview, "[消息已撤回]")
        XCTAssertEqual(c.maxSeq, 5)
        XCTAssertEqual(c.readSeq, 5)
    }

    func testPeerReadSeqOnlyForwardAndNilWhenServerOmits() async throws {
        try await stNil(try await s.getConversation(1)?.peerReadSeq)
        _ = try await s.setPeerReadSeq(1, peerReadSeq: 4)
        _ = try await s.setPeerReadSeq(1, peerReadSeq: 2)
        try await stEq(try await s.getConversation(1)?.peerReadSeq, 4)
        try await s.upsertConversations([stConv(1, "u2", maxSeq: 5).copyWith(peerReadSeq: 3)])
        try await stEq(try await s.getConversation(1)?.peerReadSeq, 4)
        try await s.upsertConversations([stConv(1, "u2", maxSeq: 5)])
        try await stNil(try await s.getConversation(1)?.peerReadSeq)
    }

    func testGroupConversation() async throws {
        // 群会话：占位 peer、按群号查（大小写不敏感）、未确认按群查且不混进单聊；群消息不建占位会话
        try await s.upsertConversations([
            try ImConversation.fromServer([
                "conversation_id": 7, "type": "group", "peer": NSNull(), "last_message": NSNull(),
                "max_seq": 3, "read_seq": 1, "last_msg_at": "2026-11-20 10:00:00",
                "group": ["group_id": "G1", "name": "群", "member_count": 3, "role": 2, "quit": false],
                "at_me": true,
            ]),
        ])
        let c = try await s.conversationByGroup("g1")!
        XCTAssertEqual(c.id, 7)
        XCTAssertEqual(c.peer.userId, "")
        XCTAssertEqual(c.group?.groupId, "G1")
        XCTAssertEqual(c.group?.role, 2)
        XCTAssertTrue(c.atMe)
        XCTAssertTrue(c.isGroup)
        try await stNil(try await s.conversationByPeer(""))
        _ = try await s.upsertMessage(stMsg(from: "u1", cid: "g", conv: nil).copyWith(to: "", groupId: "G1"))
        try await stEq(try await s.unconfirmedGroupMessages("g1").map(\.groupId), ["G1"])
        try await stTrue(try await s.unconfirmedMessages("").isEmpty)
        // 别人的群消息落到本地没有的群会话：不建占位
        _ = try await s.upsertMessage(stMsg(id: 50, seq: 1, cid: "x", conv: 99).copyWith(to: "", groupId: "G9"))
        try await stNil(try await s.getConversation(99))
        try await s.deleteConversation(7)
        try await stTrue(try await s.unconfirmedGroupMessages("G1").isEmpty)
    }

    private func groupConv(maxCseq: Int? = 1, readCseq: Int? = 1) throws -> ImConversation {
        try ImConversation.fromServer([
            "conversation_id": 7, "type": "group", "peer": NSNull(), "last_message": NSNull(),
            "max_seq": 2, "read_seq": 2,
            "max_cseq": maxCseq.map { $0 as Any } ?? NSNull(),
            "read_cseq": readCseq.map { $0 as Any } ?? NSNull(),
            "last_msg_at": "2026-11-20 10:00:00",
            "group": ["group_id": "G1", "role": 0],
        ])
    }

    private func groupMsg(_ seq: Int, _ cseq: Int?, from: String = "u2", tip: Bool = false) -> ImMessage {
        stMsg(id: 700 + seq, seq: seq, from: from, cid: "g\(seq)", conv: 7).copyWith(
            cseq: .some(cseq), to: "", type: tip ? "group_tip" : "text",
            content: tip ? ["action": "join", "operator": .string(from), "targets": ["u3"]] : ["text": .string("g\(seq)")],
            groupId: "G1")
    }

    func testGroupTipNotCountedAndSelfTipNotAdvancingRead() async throws {
        try await s.upsertConversations([try groupConv()])
        _ = try await s.upsertMessage(groupMsg(3, 1, tip: true))
        var c = try await s.getConversation(7)!
        XCTAssertEqual([c.maxSeq, c.maxCseq, c.unread], [3, 1, 0])
        _ = try await s.upsertMessage(groupMsg(4, 2))
        try await stEq(try await s.getConversation(7)?.unread, 1)
        try await stEq(try await s.totalUnread(), 3 + 1) // 加上 setUp 里单聊的 3 条
        _ = try await s.upsertMessage(groupMsg(5, 2, from: "u1", tip: true))
        c = try await s.getConversation(7)!
        XCTAssertEqual([c.readSeq, c.readCseq, c.unread], [2, 1, 1])
        _ = try await s.upsertMessage(groupMsg(6, 3, from: "u1"))
        c = try await s.getConversation(7)!
        XCTAssertEqual([c.readSeq, c.readCseq, c.unread], [6, 3, 0])
        _ = try await s.upsertMessage(groupMsg(7, 4))
        _ = try await s.setReadSeq(7, readSeq: 7, readCseq: 4)
        try await stEq(try await s.getConversation(7)?.unread, 0)
    }

    func testOldServerWithoutCseqFallsBackToSeq() async throws {
        try await s.upsertConversations([try groupConv(maxCseq: nil, readCseq: nil)])
        _ = try await s.upsertMessage(groupMsg(3, nil, tip: true))
        let c = try await s.getConversation(7)!
        XCTAssertNil(c.maxCseq)
        XCTAssertNil(c.readCseq)
        XCTAssertEqual(c.unread, 1)
        try await stEq(try await s.totalUnread(), 3 + 1)
        try await s.markAllRead()
        try await stNil(try await s.getConversation(7)?.readCseq)
        try await stEq(try await s.totalUnread(), 0)
    }

    func testLateClearDoesNotSwallowNewUnread() async throws {
        // 清空推送晚于新消息推送到达，不吞新消息的未读；清到最新则清零
        try await s.upsertConversations([try groupConv(maxCseq: 2, readCseq: 2)])
        _ = try await s.upsertMessage(groupMsg(1, 1))
        _ = try await s.upsertMessage(groupMsg(2, 2))
        _ = try await s.upsertMessage(groupMsg(3, 3))
        try await s.clearMessages(7, clearSeq: 2)
        var c = try await s.getConversation(7)!
        XCTAssertEqual([c.readSeq, c.readCseq, c.unread], [2, 2, 1])
        try await s.clearMessages(7, clearSeq: 3)
        c = try await s.getConversation(7)!
        XCTAssertEqual([c.readCseq, c.unread], [3, 0])
    }

    func testServiceSenderRoleRoundTrip() async throws {
        // 客服消息的 senderRole 入库读回，重复写入不丢
        let m = stMsg(id: 1, seq: 1, from: "@cs", cid: "b").copyWith(senderRole: "bot")
        _ = try await s.upsertMessage(m)
        _ = try await s.upsertMessage(m.copyWith(senderRole: .some(nil)))
        let got = try await s.getMessageById(1)!
        XCTAssertEqual(got.senderRole, "bot")
        XCTAssertTrue(got.isBot)
        XCTAssertTrue(try ImMessage(json: got.toJson()).isBot)
    }
}

final class MemoryStoreTests: StoreTestsBase {
    override func makeStore() throws -> any ImStore { MemoryImStore() }
}

final class SQLiteStoreTests: StoreTestsBase {
    override func makeStore() throws -> any ImStore {
        let dir = try STTempDir()
        tempDirs.append(dir)
        let url = dir.url
        return SqliteImStore(directory: { url })
    }

    func testFileNameSanitized() {
        XCTAssertEqual(sqliteFileName("a.b@c-d_1"), "guokit_im_a_b_c-d_1.db")
        XCTAssertEqual(sqliteFileName("张三"), "guokit_im___.db")
    }

    func testDeleteAllRemovesFile() async throws {
        let url = tempDirs[0].url.appendingPathComponent(sqliteFileName("u1"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try await s.deleteAll("u1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try await stNil(try await s.userId)
    }

    func testUpgradeFromV1ToLatest() async throws {
        // sqlite 从 v1 升到最新：旧会话与消息保留，新列取默认值
        let dir = try STTempDir()
        tempDirs.append(dir)
        let db = try SQLiteDB(path: dir.url.appendingPathComponent(sqliteFileName("u1")).path)
        try db.execute(
            "CREATE TABLE conversations (id INTEGER PRIMARY KEY, type TEXT NOT NULL, peer_id TEXT NOT NULL, "
                + "peer_nickname TEXT NOT NULL DEFAULT '', peer_avatar TEXT NOT NULL DEFAULT '', last_message TEXT, "
                + "max_seq INTEGER NOT NULL DEFAULT 0, read_seq INTEGER NOT NULL DEFAULT 0, "
                + "last_msg_at INTEGER NOT NULL, synced_seq INTEGER NOT NULL DEFAULT 0)")
        try db.execute(
            "CREATE TABLE messages (local_id INTEGER PRIMARY KEY AUTOINCREMENT, id INTEGER UNIQUE, "
                + "client_msg_id TEXT NOT NULL, conversation_id INTEGER, seq INTEGER, from_id TEXT NOT NULL, "
                + "to_id TEXT NOT NULL, type TEXT NOT NULL, content TEXT NOT NULL, status TEXT NOT NULL, "
                + "error_code TEXT, error_message TEXT, created_at INTEGER NOT NULL, local_path TEXT, "
                + "url_fetched_at INTEGER, UNIQUE (from_id, client_msg_id))")
        try db.setUserVersion(1)
        try db.execute(
            "INSERT INTO conversations (id, type, peer_id, max_seq, last_msg_at, synced_seq) VALUES (1, 'c2c', 'u2', 5, 0, 3)")
        try db.execute(
            "INSERT INTO messages (id, client_msg_id, conversation_id, seq, from_id, to_id, type, content, status, created_at) "
                + "VALUES (9, 'old', 1, 5, 'u2', 'u1', 'text', '{\"text\":\"hi\"}', 'sent', 0)")
        db.close()

        let url = dir.url
        let s = SqliteImStore(directory: { url })
        try await s.open("u1")
        let list = try await s.listConversations()
        XCTAssertEqual(list.count, 1)
        let c = list[0]
        XCTAssertEqual(c.maxSeq, 5)
        XCTAssertNil(c.pinnedAt)
        XCTAssertFalse(c.muted)
        XCTAssertEqual(c.clearSeq, 0)
        XCTAssertEqual(c.peer.remark, "")
        try await stEq(try await s.syncedSeq(1), 3)
        try await stNil(try await s.messages(1).first?.senderRole)
        try await s.setChangesCursor("a")
        try await s.setRecallsCursor("b")
        try await stEq(try await s.changesCursor(), "a")
        try await stEq(try await s.recallsCursor(), "b")
        XCTAssertNil(c.peerReadSeq)
        try await stEq(try await s.setPeerReadSeq(1, peerReadSeq: 2)?.peerReadSeq, 2)
        XCTAssertNil(c.group)
        XCTAssertFalse(c.atMe)
        try await stNil(try await s.messages(1).first?.groupId)
        XCTAssertNil(c.maxCseq)
        XCTAssertNil(c.readCseq)
        XCTAssertEqual(c.unread, 5) // 旧行按 seq 差
        try await stEq(try await s.messages(1).count, 1)
        try await stNil(try await s.messages(1).first?.cseq)
        try await s.clearMessages(1, clearSeq: 5)
        try await stEq(try await s.getConversation(1)?.clearSeq, 5)
        await s.close()

        // 升级后版本号写回当前值
        let check = try SQLiteDB(path: url.appendingPathComponent(sqliteFileName("u1")).path)
        XCTAssertEqual(try check.userVersion(), 7)
        check.close()
    }
}

/// 不依赖具体存储的规则。
final class StoreRulesTests: XCTestCase {
    func testServiceFirstMessageCreatesServiceConversation() {
        // 客服主体的第一条消息：会话类型是 service，取得到主体标识
        let c = bumpConversation(nil, stMsg(id: 1, seq: 1, from: "@cs:shop_1", cid: "b"))!
        XCTAssertEqual(c.type, "service")
        XCTAssertEqual(c.serviceId, "shop_1")
        XCTAssertNil(stConv(1, "u2", maxSeq: 1).serviceId)
    }

    func testSessionStoreRejectsAfterInvalidate() async throws {
        let inner = MemoryImStore()
        await inner.open("u1")
        let ss = SessionStore(inner)
        try await stEq(try await ss.userId, "u1")
        ss.invalidate()
        do {
            _ = try await ss.totalUnread()
            XCTFail("登出后应抛错")
        } catch let e as ImStateError {
            XCTAssertEqual(e, .loggedOut)
        }
    }

    // 对应 models_time_test.dart「文件预览合计 50 字，视频固定文字」里断言 previewOf 的部分。
    func testFilePreviewCappedAt50AndVideoFixedText() {
        func msg(_ type: String, _ content: [String: JSONValue]) -> ImMessage {
            ImMessage(
                clientMsgId: "c1", from: "u1", to: "u2", isSelf: true, type: type, content: content,
                status: .sending, createdAt: stT0)
        }
        let long = String(repeating: "长", count: 60)
        XCTAssertEqual(previewOf(msg("file", ["name": "a.pdf"])), "[文件] a.pdf")
        XCTAssertEqual(previewOf(msg("file", ["name": .string(long)])), "[文件] " + String(repeating: "长", count: 45))
        XCTAssertEqual(previewOf(msg("video", [:])), "[视频]")
        XCTAssertEqual(previewOf(msg("user_card", ["user_id": "u3", "nickname": "王五"])), "[个人名片] 王五")
        XCTAssertEqual(
            previewOf(msg("user_card", ["user_id": "u3", "nickname": .string(long)])),
            "[个人名片] " + String(repeating: "长", count: 43))
        // 群变动预览用昵称快照，没有的退回 user_id
        let tip = msg("group_tip", [
            "action": "join", "operator": "u2", "targets": ["u3", "u4"],
            "names": ["u2": "林晓", "u3": "周婷"],
        ])
        XCTAssertEqual(previewOf(tip), "林晓 邀请 周婷、u4 加入了群聊")
    }
}
