import Foundation
import GuokitIM

/// 原生模型 ↔ JS SDK 形状（驼峰、时间毫秒、duration 秒、群会话 peer 为 null）。
/// 原生模型的 toJson 是内部存储格式，不能直接用，所以这里逐字段手写。
enum ImJsonOut {
	static func n(_ v: Any?) -> Any { v ?? NSNull() }

	static func ms(_ d: Date) -> Int { Int((d.timeIntervalSince1970 * 1000).rounded()) }

	static func msOpt(_ d: Date?) -> Any { d.map { ms($0) } ?? NSNull() }

	static func state(_ s: ImConnectionState) -> String {
		switch s {
		case .connecting: return "connecting"
		case .connected: return "connected"
		case .disconnected: return "disconnected"
		}
	}

	static func message(_ m: ImMessage) -> [String: Any] {
		[
			"id": n(m.id), "clientMsgId": m.clientMsgId, "conversationId": n(m.conversationId),
			"seq": n(m.seq), "cseq": n(m.cseq), "from": m.from, "to": m.to, "groupId": n(m.groupId),
			"isSelf": m.isSelf, "type": m.type, "content": JSONValue.anyObject(m.content),
			"status": m.status.rawValue, "errorCode": n(m.errorCode), "errorMessage": n(m.errorMessage),
			"createdAt": ms(m.createdAt), "localPath": n(m.localPath), "urlFetchedAt": msOpt(m.urlFetchedAt),
			"senderRole": n(m.senderRole), "isBot": m.isBot, "isRecalled": m.isRecalled, "recalledBy": n(m.recalledBy),
			"duration": n(m.voiceDuration ?? m.videoDuration), "fileName": n(m.fileName), "fileSize": n(m.fileSize),
		]
	}

	static func messages(_ list: [ImMessage]) -> [Any] { list.map { message($0) } }

	static func conversation(_ c: ImConversation) -> [String: Any] {
		var peer: Any = NSNull()
		if c.group == nil {
			peer = ["userId": c.peer.userId, "nickname": c.peer.nickname, "avatarUrl": c.peer.avatarUrl, "remark": c.peer.remark]
		}
		var group: Any = NSNull()
		if let g = c.group {
			group = [
				"groupId": g.groupId, "name": g.name, "avatarUrl": g.avatarUrl, "memberCount": g.memberCount,
				"role": g.role, "quit": g.quit,
			]
		}
		var last: Any = NSNull()
		if let p = c.lastMessage {
			last = ["seq": p.seq, "from": p.from, "type": p.type, "preview": p.preview, "createdAt": ms(p.createdAt)]
		}
		return [
			"id": c.id, "type": c.type, "peer": peer, "group": group, "atMe": c.atMe, "serviceId": n(c.serviceId),
			"lastMessage": last, "maxSeq": c.maxSeq, "readSeq": c.readSeq, "maxCseq": n(c.maxCseq), "readCseq": n(c.readCseq),
			"unread": c.unread, "lastMsgAt": ms(c.lastMsgAt), "pinnedAt": msOpt(c.pinnedAt), "pinned": c.pinned,
			"muted": c.muted, "clearSeq": c.clearSeq, "peerReadSeq": n(c.peerReadSeq), "isService": c.isService,
		]
	}

	static func conversations(_ list: [ImConversation]) -> [Any] { list.map { conversation($0) } }

	static func features(_ f: ImFeatures) -> [String: Any] {
		[
			"recallMinutes": f.recallMinutes, "readReceipt": f.readReceipt, "fileMaxMb": f.fileMaxMb,
			"videoMaxMb": f.videoMaxMb, "friendOnly": f.friendOnly, "addPolicy": f.addPolicy, "addByCard": f.addByCard,
		]
	}

	static func friend(_ f: ImFriend) -> [String: Any] {
		[
			"userId": f.userId, "nickname": f.nickname, "avatarUrl": f.avatarUrl, "remark": f.remark,
			"groupIds": f.groupIds, "mutual": f.mutual, "createdAt": f.createdAt.map { ms($0) } ?? 0,
		]
	}

	static func friends(_ list: [ImFriend]) -> [Any] { list.map { friend($0) } }

	static func friendRequest(_ r: ImFriendRequest) -> [String: Any] {
		[
			"requestId": r.requestId, "userId": r.userId, "nickname": r.nickname, "avatarUrl": r.avatarUrl,
			"message": r.message, "status": r.status, "createdAt": ms(r.createdAt), "updatedAt": ms(r.updatedAt),
			"source": r.source, "referrer": n(r.referrer.map { ["userId": $0.userId, "nickname": $0.nickname] }),
		]
	}

	static func friendGroup(_ g: ImFriendGroup) -> [String: Any] { ["id": g.id, "name": g.name, "sort": g.sort] }

	static func group(_ g: ImGroup) -> [String: Any] {
		[
			"groupId": g.groupId, "conversationId": g.conversationId, "name": g.name, "avatarUrl": g.avatarUrl,
			"ownerId": g.ownerId, "notice": g.notice, "noticeBy": g.noticeBy, "noticeAt": msOpt(g.noticeAt),
			"muteAll": g.muteAll, "inviteAdminOnly": g.inviteAdminOnly, "memberCount": g.memberCount,
			"dismissed": g.dismissed, "createdAt": ms(g.createdAt), "role": g.role, "quit": g.quit,
			"muteUntil": msOpt(g.muteUntil),
		]
	}

	static func member(_ m: ImGroupMember) -> [String: Any] {
		[
			"userId": m.userId, "nickname": m.nickname, "avatarUrl": m.avatarUrl, "role": m.role,
			"muteUntil": msOpt(m.muteUntil), "joinedAt": ms(m.joinedAt),
		]
	}

	static func skipped(_ list: [ImGroupSkipped]) -> [Any] { list.map { ["userId": $0.userId, "reason": $0.reason] } }

	static func search(_ r: ImSearchResult) -> [String: Any] {
		[
			"items": r.items.map { h -> Any in
				["conversation": h.conversation.map { conversation($0) } ?? NSNull(), "message": message(h.message)]
			},
			"nextCursor": n(r.nextCursor),
		]
	}

	static func groupChange(_ c: ImGroupChange) -> [String: Any] {
		[
			"conversationId": c.conversationId, "groupId": c.groupId, "action": c.action, "operator": c.operator,
			"targets": c.targets, "message": message(c.message),
		]
	}

	static func csState(_ s: ImCsState) -> [String: Any] {
		[
			"status": s.status.rawValue, "sessionId": s.sessionId, "queuePosition": s.queuePosition,
			"agentsOnline": s.agentsOnline, "leaveEnabled": s.leaveEnabled, "canLeave": s.canLeave,
		]
	}

	static func typing(_ t: ImTyping) -> [String: Any] {
		["conversationId": t.conversationId, "from": t.from, "active": t.active]
	}

	static func progress(_ p: ImSendProgress) -> [String: Any] {
		["clientMsgId": p.clientMsgId, "sent": p.sent, "total": p.total]
	}

	static func block(_ b: ImBlockItem) -> [String: Any] {
		["userId": b.userId, "createdAt": ms(b.createdAt), "nickname": b.nickname, "avatarUrl": b.avatarUrl]
	}

	static func userSearch(_ u: ImUserSearchResult) -> [String: Any] {
		["userId": u.userId, "nickname": u.nickname, "avatarUrl": u.avatarUrl,
		 "matchedBy": u.matchedBy, "isFriend": u.isFriend, "isSelf": u.isSelf]
	}
}

/// 页面侧传来的参数（JSONSerialization 解出的字典）。null 与缺省同义。
struct ImArgs {
	let raw: [String: Any]

	init(_ json: String) throws {
		let obj = try JSONSerialization.jsonObject(with: Data(json.utf8), options: [])
		guard let d = obj as? [String: Any] else { throw ImArgumentError("参数不是对象") }
		raw = d
	}

	func value(_ k: String) -> Any? {
		let v = raw[k]
		return v is NSNull ? nil : v
	}

	func str(_ k: String) throws -> String {
		guard let s = value(k) as? String else { throw ImArgumentError("缺少参数 \(k)") }
		return s
	}

	func strOpt(_ k: String) -> String? { value(k) as? String }

	func int(_ k: String) throws -> Int {
		guard let i = intOpt(k) else { throw ImArgumentError("缺少参数 \(k)") }
		return i
	}

	func intOpt(_ k: String) -> Int? { (value(k) as? NSNumber)?.intValue }

	func double(_ k: String) throws -> Double {
		guard let d = (value(k) as? NSNumber)?.doubleValue else { throw ImArgumentError("缺少参数 \(k)") }
		return d
	}

	func boolOpt(_ k: String) -> Bool? { (value(k) as? NSNumber)?.boolValue }

	func strs(_ k: String) -> [String]? { value(k) as? [String] }

	func ints(_ k: String) -> [Int]? { (value(k) as? [NSNumber])?.map { $0.intValue } }

	func object(_ k: String) -> [String: Any]? { value(k) as? [String: Any] }

	/// 页面侧的 ImMessage（JS 形状）还原成原生模型。
	func message(_ k: String) throws -> ImMessage {
		guard let m = object(k) else { throw ImArgumentError("缺少参数 \(k)") }
		return try ImArgs.message(m)
	}

	func messageOpt(_ k: String) throws -> ImMessage? {
		guard let m = object(k) else { return nil }
		return try ImArgs.message(m)
	}

	static func message(_ d: [String: Any]) throws -> ImMessage {
		let a = ImArgs(raw: d)
		guard let status = ImMessageStatus(rawValue: try a.str("status")) else { throw ImArgumentError("消息状态不对") }
		let content = JSONValue(any: a.value("content")).objectValue ?? [:]
		return ImMessage(
			id: a.intOpt("id"), clientMsgId: try a.str("clientMsgId"), conversationId: a.intOpt("conversationId"),
			seq: a.intOpt("seq"), cseq: a.intOpt("cseq"), from: try a.str("from"), to: a.strOpt("to") ?? "",
			isSelf: a.boolOpt("isSelf") ?? false, type: try a.str("type"), content: content, status: status,
			errorCode: a.strOpt("errorCode"), errorMessage: a.strOpt("errorMessage"),
			createdAt: Date(timeIntervalSince1970: Double(a.intOpt("createdAt") ?? 0) / 1000),
			localPath: a.strOpt("localPath"),
			urlFetchedAt: a.intOpt("urlFetchedAt").map { Date(timeIntervalSince1970: Double($0) / 1000) },
			senderRole: a.strOpt("senderRole"), groupId: a.strOpt("groupId"))
	}

	init(raw: [String: Any]) { self.raw = raw }

	/// `{ path }` → 文件 URL。uni 的临时路径可能带 file:// 也可能是裸路径。
	static func fileURL(_ f: [String: Any]?) throws -> URL {
		guard let p = f?["path"] as? String, !p.isEmpty else { throw ImArgumentError("缺少文件路径") }
		if p.hasPrefix("file://"), let u = URL(string: p) { return u }
		return URL(fileURLWithPath: p)
	}
}
