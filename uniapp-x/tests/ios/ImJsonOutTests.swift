import Foundation
import XCTest
import GuokitIM
@testable import GuokitImBridge

/// 模型 JSON 出口的字段名必须与 JS SDK `models.ts` 一致：页面侧按这些名字 parseObject，写错不报错只会变 null。
final class ImJsonOutTests: XCTestCase {
	let t0 = Date(timeIntervalSince1970: 1_700_000_000)
	let t0ms = 1_700_000_000_000

	func keys(_ d: [String: Any]) -> Set<String> { Set(d.keys) }

	func voice() -> ImMessage {
		ImMessage(
			id: 7, clientMsgId: "c7", conversationId: 3, seq: 9, cseq: nil, from: "u1", to: "u2", isSelf: true,
			type: "voice", content: ["url": "https://x/v.m4a", "duration": 5], status: .sent, createdAt: t0,
			localPath: "/tmp/v.m4a", urlFetchedAt: t0, senderRole: nil, groupId: nil)
	}

	func testMessage() {
		let d = ImJsonOut.message(voice())
		XCTAssertEqual(keys(d), [
			"id", "clientMsgId", "conversationId", "seq", "cseq", "from", "to", "groupId", "isSelf", "type", "content",
			"status", "errorCode", "errorMessage", "createdAt", "localPath", "urlFetchedAt", "senderRole", "isBot",
			"isRecalled", "recalledBy", "duration", "fileName", "fileSize",
		])
		XCTAssertEqual(d["createdAt"] as? Int, t0ms)
		XCTAssertEqual(d["status"] as? String, "sent")
		XCTAssertEqual(d["duration"] as? Double, 5)
		XCTAssertTrue(d["groupId"] is NSNull)
		XCTAssertEqual((d["content"] as? [String: Any])?["url"] as? String, "https://x/v.m4a")
	}

	func testMessageRoundTrip() throws {
		let m = voice()
		let json = GuokitImBridge.encode(ImJsonOut.message(m))
		let back = try ImArgs.message(try JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any])
		XCTAssertEqual(back, m)
	}

	func testConversation() {
		let single = ImConversation(
			id: 3, type: "single", peer: ImPeer(userId: "u2", nickname: "B", avatarUrl: "", remark: "老B"),
			lastMessage: ImMessagePreview(seq: 9, from: "u2", type: "text", preview: "hi", createdAt: t0),
			maxSeq: 9, readSeq: 7, lastMsgAt: t0)
		let d = ImJsonOut.conversation(single)
		XCTAssertEqual(keys(d), [
			"id", "type", "peer", "group", "atMe", "serviceId", "lastMessage", "maxSeq", "readSeq", "maxCseq", "readCseq",
			"unread", "lastMsgAt", "pinnedAt", "pinned", "muted", "clearSeq", "peerReadSeq", "isService",
		])
		XCTAssertEqual(d["unread"] as? Int, 2)
		XCTAssertEqual(keys(d["peer"] as! [String: Any]), ["userId", "nickname", "avatarUrl", "remark"])
		XCTAssertEqual(keys(d["lastMessage"] as! [String: Any]), ["seq", "from", "type", "preview", "createdAt"])
		XCTAssertTrue(d["group"] is NSNull)

		let grp = ImConversation(
			id: 4, type: "group", peer: ImPeer(userId: "", nickname: "", avatarUrl: ""), maxSeq: 1, readSeq: 1, lastMsgAt: t0,
			group: ImConversationGroup(groupId: "g1", name: "群", memberCount: 3, role: 2))
		let g = ImJsonOut.conversation(grp)
		XCTAssertTrue(g["peer"] is NSNull)
		XCTAssertEqual(keys(g["group"] as! [String: Any]), ["groupId", "name", "avatarUrl", "memberCount", "role", "quit"])
	}

	func testSmallModels() {
		XCTAssertEqual(keys(ImJsonOut.features(ImFeatures(recallMinutes: 2, readReceipt: true))),
			["recallMinutes", "readReceipt", "fileMaxMb", "videoMaxMb", "friendOnly", "addPolicy", "addByCard"])
		XCTAssertEqual(ImJsonOut.features(ImFeatures(recallMinutes: 2, readReceipt: true))["addByCard"] as? Bool, true)
		XCTAssertEqual(ImJsonOut.features(ImFeatures(recallMinutes: 2, readReceipt: true, addByCard: false))["addByCard"] as? Bool, false)
		let f = ImJsonOut.friend(ImFriend(userId: "u2", groupIds: [1]))
		XCTAssertEqual(keys(f), ["userId", "nickname", "avatarUrl", "remark", "groupIds", "mutual", "createdAt"])
		XCTAssertEqual(f["createdAt"] as? Int, 0)
		let plain = ImJsonOut.friendRequest(ImFriendRequest(
			requestId: 1, userId: "u2", nickname: "", avatarUrl: "", message: "", status: "pending", createdAt: t0, updatedAt: t0))
		XCTAssertEqual(keys(plain),
			["requestId", "userId", "nickname", "avatarUrl", "message", "status", "createdAt", "updatedAt", "source", "referrer"])
		XCTAssertEqual(plain["source"] as? String, "")
		XCTAssertTrue(plain["referrer"] is NSNull)
		let viaCard = ImJsonOut.friendRequest(ImFriendRequest(
			requestId: 2, userId: "u3", nickname: "", avatarUrl: "", message: "", status: "pending", createdAt: t0, updatedAt: t0,
			source: "card", referrer: ImFriendReferrer(userId: "u1", nickname: "张三")))
		XCTAssertEqual(viaCard["source"] as? String, "card")
		XCTAssertEqual(viaCard["referrer"] as? [String: String], ["userId": "u1", "nickname": "张三"])
		XCTAssertEqual(keys(ImJsonOut.friendGroup(ImFriendGroup(id: 1, name: "a", sort: 0))), ["id", "name", "sort"])
		XCTAssertEqual(keys(ImJsonOut.group(ImGroup(
			groupId: "g1", conversationId: 4, name: "", avatarUrl: "", ownerId: "u1", notice: "", noticeBy: "",
			muteAll: false, inviteAdminOnly: false, memberCount: 1, dismissed: false, createdAt: t0, role: 2, quit: false))),
			["groupId", "conversationId", "name", "avatarUrl", "ownerId", "notice", "noticeBy", "noticeAt", "muteAll",
			 "inviteAdminOnly", "memberCount", "dismissed", "createdAt", "role", "quit", "muteUntil"])
		XCTAssertEqual(keys(ImJsonOut.member(ImGroupMember(userId: "u1", nickname: "", avatarUrl: "", role: 0, joinedAt: t0))),
			["userId", "nickname", "avatarUrl", "role", "muteUntil", "joinedAt"])
		XCTAssertEqual(keys(ImJsonOut.csState(ImCsState(status: .queued, sessionId: 1, queuePosition: 2, agentsOnline: false, leaveEnabled: true))),
			["status", "sessionId", "queuePosition", "agentsOnline", "leaveEnabled", "canLeave"])
		XCTAssertEqual(keys(ImJsonOut.typing(ImTyping(conversationId: 1, from: "u2", active: true))), ["conversationId", "from", "active"])
		XCTAssertEqual(keys(ImJsonOut.progress(ImSendProgress(clientMsgId: "c", sent: 1, total: 2))), ["clientMsgId", "sent", "total"])
		XCTAssertEqual(keys(ImJsonOut.block(ImBlockItem(userId: "u2", createdAt: t0))), ["userId", "createdAt", "nickname", "avatarUrl"])
		XCTAssertEqual(
			keys(ImJsonOut.userSearch(ImUserSearchResult(
				userId: "u2", nickname: "", avatarUrl: "", matchedBy: "user_id", isFriend: false, isSelf: false))),
			["userId", "nickname", "avatarUrl", "matchedBy", "isFriend", "isSelf"])
		XCTAssertEqual(ImJsonOut.state(.connected), "connected")
	}

	func testSearchAndGroupChange() {
		let s = ImJsonOut.search(ImSearchResult(items: [ImSearchHit(conversation: nil, message: voice())], nextCursor: nil))
		XCTAssertEqual(keys(s), ["items", "nextCursor"])
		XCTAssertEqual(keys((s["items"] as! [[String: Any]])[0]), ["conversation", "message"])
		let c = ImJsonOut.groupChange(ImGroupChange(conversationId: 4, groupId: "g1", action: "join", operator: "u1", targets: ["u2"], message: voice()))
		XCTAssertEqual(keys(c), ["conversationId", "groupId", "action", "operator", "targets", "message"])
	}

	func testErrorJson() {
		let api = GuokitImBridge.errorJson(ImApiError("IM_TOKEN_INVALID", "过期", 401))
		XCTAssertEqual(api["name"] as? String, "ImApiError")
		XCTAssertEqual(api["httpStatus"] as? Int, 401)
		XCTAssertEqual(GuokitImBridge.errorJson(ImParseError("坏")) ["code"] as? String, "BAD_RESPONSE")
		XCTAssertEqual(GuokitImBridge.errorJson(ImKickedOutError())["name"] as? String, "ImKickedOutError")
		XCTAssertEqual(GuokitImBridge.errorJson(ImStateError.notLoggedIn)["name"] as? String, "Error")
	}

	func testFileURL() throws {
		XCTAssertEqual(try ImArgs.fileURL(["path": "/var/a.jpg"]).path, "/var/a.jpg")
		XCTAssertEqual(try ImArgs.fileURL(["path": "file:///var/a.jpg"]).path, "/var/a.jpg")
		XCTAssertThrowsError(try ImArgs.fileURL(nil))
	}
}
