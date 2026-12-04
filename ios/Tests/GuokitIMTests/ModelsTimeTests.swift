// 对应 Dart：flutter/test/models_time_test.dart
// 其中「文件预览合计 50 字」一段断言的是 store.dart 的 previewOf，随存储层切片翻译；这里保留其余断言。
import XCTest
@testable import GuokitIM

final class ModelsTimeTests: XCTestCase {
    private func utc(_ y: Int, _ mo: Int, _ d: Int, _ h: Int = 0) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c.date(from: DateComponents(year: y, month: mo, day: d, hour: h))!
    }

    func testCstParsedToUtcWithDayBorrow() {
        XCTAssertEqual(try parseCst("2026-11-20 10:00:00"), utc(2026, 11, 20, 2))
        XCTAssertEqual(try parseCst("2026-11-20 03:00:00"), utc(2026, 11, 19, 19))
        XCTAssertEqual(formatCst(utc(2026, 11, 19, 19)), "2026-11-20 03:00:00")
        XCTAssertThrowsError(try parseCst("2026-11-20T10:00:00Z")) { XCTAssertTrue($0 is ImFormatError) }
    }

    private func msg(_ from: String) -> [String: Any] {
        [
            "id": 1024, "conversation_id": 12, "seq": 37, "from": from, "type": "text",
            "content": ["text": "你好"], "client_msg_id": "c1", "created_at": "2026-11-20 10:00:00",
        ]
    }

    func testFromServerDerivesToAndIsSelf() throws {
        let inbound = try ImMessage.fromServer(msg("u2"), me: "u1", peerId: "u2")
        XCTAssertEqual(inbound.to, "u1")
        XCTAssertFalse(inbound.isSelf)
        XCTAssertEqual(inbound.status, .sent)

        XCTAssertNil(inbound.senderRole)
        var bot = msg("@cs")
        bot["sender_role"] = "bot"
        XCTAssertTrue(try ImMessage.fromServer(bot, me: "u1").isBot)

        let outbound = try ImMessage.fromServer(msg("u1"), me: "u1", peerId: "u2")
        XCTAssertEqual(outbound.to, "u2")
        XCTAssertTrue(outbound.isSelf)
        XCTAssertEqual(outbound.createdAt, utc(2026, 11, 20, 2))

        // 存储格式往返
        let back = try ImMessage(json: outbound.toJson())
        XCTAssertEqual(back.to, "u2")
        XCTAssertEqual(back.seq, 37)
        XCTAssertEqual(back.content["text"], "你好")
        XCTAssertEqual(back.createdAt, outbound.createdAt)
        XCTAssertEqual(back, outbound)
    }

    func testFileVideoAccessorsAndFeatures() throws {
        let text = ImMessage(
            clientMsgId: "c1", from: "u1", to: "u2", isSelf: true, type: "text",
            content: ["text": "x", "size": 1, "name": "n"], status: .sending, createdAt: utc(2026, 1, 1))
        XCTAssertNil(text.fileName)
        XCTAssertNil(text.fileSize)
        XCTAssertNil(text.videoDuration)

        // 旧版服务端没有 features，或没有这两项
        let old = try ImFeatures.fromServer(["features": ["recall_minutes": 2, "read_receipt": true]])
        XCTAssertEqual([old.recallMinutes, old.fileMaxMb, old.videoMaxMb], [2, 0, 0])
        let built = ImFeatures(recallMinutes: 0, readReceipt: false)
        XCTAssertEqual([built.fileMaxMb, built.videoMaxMb], [0, 0])
        let on = try ImFeatures.fromServer(["features": ["file_max_mb": 20, "video_max_mb": 45]])
        XCTAssertEqual([on.fileMaxMb, on.videoMaxMb], [20, 45])
    }

    func testCopyWithClearsNullableAndConversationUnread() throws {
        let failed = ImMessage(
            clientMsgId: "c", from: "a", to: "b", isSelf: true, type: "text", content: [:],
            status: .failed, errorCode: "NETWORK", createdAt: utc(2026, 1, 1))
        XCTAssertEqual(failed.copyWith(status: .sending).errorCode, "NETWORK")
        XCTAssertNil(failed.copyWith(status: .sending, errorCode: .some(nil)).errorCode)

        let conv = try ImConversation.fromServer([
            "conversation_id": 5, "type": "c2c", "peer": ["user_id": "u2"], "max_seq": 9, "read_seq": 4,
            "last_msg_at": "2026-11-20 10:00:00",
        ])
        XCTAssertEqual(conv.unread, 5)
        XCTAssertEqual(conv.copyWith(maxCseq: 8, readCseq: 7).unread, 1)
        XCTAssertFalse(conv.isGroup)
        XCTAssertEqual(try ImConversation(json: conv.toJson()), conv)
    }

    func testCsStatusFallsBackToNone() throws {
        let s = try ImCsState.fromServer(["status": "weird", "session_id": 0, "queue_position": 0])
        XCTAssertEqual(s.status, .none)
        XCTAssertTrue(s.agentsOnline)
    }
}
