import Foundation
import GuokitIM

/// 页面侧 tokenProvider 交回的错误（非 ImKickedOutError）。
struct ImTokenProviderError: Error, CustomStringConvertible {
	let message: String
	var description: String { message }
}

/// iOS 原生层：持有 GuokitIM，把 async 方法转成「完成回调交回 JSON 信封」，12 个事件流汇到一个事件回调，
/// 令牌按 reqId 向页面侧握手取。形状见 ../interface.uts。回调一律在主线程交回。
public class GuokitImBridge {
	private var im: GuokitIM!
	private var eventListener: ((String, String) -> Void)?
	private var tokenListener: ((String) -> Void)?
	private let lock = NSLock()
	private var pending: [String: CheckedContinuation<ImToken, Error>] = [:]
	private var seq = 0
	private var tasks: [Task<Void, Never>] = []

	public init(_ configJson: String) {
		let args = (try? ImArgs(configJson)) ?? ImArgs(raw: [:])
		let base = URL(string: args.strOpt("baseUrl") ?? "") ?? URL(string: "http://invalid")!
		let cache = args.boolOpt("cache") ?? true
		let config = ImConfig(
			baseURL: base,
			tokenProvider: { [weak self] in
				guard let self = self else { throw ImStateError.loggedOut }
				return try await self.requestToken()
			},
			store: cache ? nil : MemoryImStore())
		im = GuokitIM(config: config)
		watch()
	}

	public func setEventListener(_ fn: @escaping (String, String) -> Void) {
		eventListener = fn
	}

	public func setTokenListener(_ fn: @escaping (String) -> Void) {
		tokenListener = fn
	}

	// MARK: - 令牌握手

	private func requestToken() async throws -> ImToken {
		try await withCheckedThrowingContinuation { (c: CheckedContinuation<ImToken, Error>) in
			lock.lock()
			seq += 1
			let id = String(seq)
			pending[id] = c
			lock.unlock()
			DispatchQueue.main.async { [weak self] in
				guard let self = self, let l = self.tokenListener else {
					self?.takePending(id)?.resume(throwing: ImTokenProviderError(message: "guokit-im：没有令牌来源"))
					return
				}
				l(id)
			}
		}
	}

	private func takePending(_ id: String) -> CheckedContinuation<ImToken, Error>? {
		lock.lock()
		defer { lock.unlock() }
		return pending.removeValue(forKey: id)
	}

	public func provideToken(_ reqId: String, _ tokenJson: String?, _ errorJson: String?) {
		guard let c = takePending(reqId) else { return }
		if let t = tokenJson {
			do {
				let obj = try JSONSerialization.jsonObject(with: Data(t.utf8), options: [])
				guard let d = obj as? [String: Any] else { throw ImTokenProviderError(message: "tokenProvider 返回的不是对象") }
				c.resume(returning: try ImToken.fromServer(d))
			} catch {
				c.resume(throwing: error)
			}
			return
		}
		var name = "Error"
		var message = "获取令牌失败"
		if let e = errorJson, let d = (try? JSONSerialization.jsonObject(with: Data(e.utf8), options: [])) as? [String: Any] {
			name = d["name"] as? String ?? name
			message = d["message"] as? String ?? message
		}
		c.resume(throwing: name == "ImKickedOutError" ? ImKickedOutError(message) as Error : ImTokenProviderError(message: message))
	}

	// MARK: - 事件

	private func emit(_ type: String, _ data: Any) {
		let json = Self.encode(data)
		DispatchQueue.main.async { [weak self] in
			self?.eventListener?(type, json)
		}
	}

	private func on<T>(_ stream: AsyncStream<T>, _ type: String, _ out: @escaping (T) -> Any) {
		tasks.append(Task { [weak self] in
			for await v in stream {
				self?.emit(type, out(v))
			}
		})
	}

	private func watch() {
		on(im.newMessageStream, "newMessage") { ImJsonOut.message($0) }
		on(im.messageUpdatedStream, "messageUpdated") { ImJsonOut.message($0) }
		on(im.conversationsChangedStream, "conversations") { ImJsonOut.conversations($0) }
		on(im.totalUnreadStream, "totalUnread") { $0 }
		on(im.connectionStream, "connection") { ImJsonOut.state($0) }
		on(im.kickedOutStream, "kickedOut") { _ in NSNull() }
		on(im.typingStream, "typing") { ImJsonOut.typing($0) }
		on(im.sendProgressStream, "sendProgress") { ImJsonOut.progress($0) }
		on(im.friendRequestStream, "friendRequest") { ImJsonOut.friendRequest($0) }
		on(im.friendsChangedStream, "friendsChanged") { ImJsonOut.friends($0) }
		on(im.friendGroupsChangedStream, "friendGroupsChanged") { _ in NSNull() }
		on(im.groupChangedStream, "groupChanged") { ImJsonOut.groupChange($0) }
	}

	// MARK: - 方法

	public func call(_ method: String, _ argsJson: String, _ done: @escaping (String) -> Void) {
		Task { [weak self] in
			var envelope: String
			do {
				guard let self = self else { throw ImStateError.loggedOut }
				let data = try await self.dispatch(method, try ImArgs(argsJson))
				envelope = Self.encode(["ok": true, "data": data])
			} catch {
				envelope = Self.encode(["ok": false, "error": Self.errorJson(error)])
			}
			DispatchQueue.main.async { done(envelope) }
		}
	}

	private func dispatch(_ method: String, _ a: ImArgs) async throws -> Any {
		let im = self.im!
		let n = ImJsonOut.n
		switch method {
		case "login": try await im.login(try a.str("userId"))
		case "logout": try await im.logout(clearCache: a.boolOpt("clearCache") ?? false)
		case "dispose":
			await im.dispose()
			tasks.forEach { $0.cancel() }
			tasks = []
		case "foreground": break  // 原生 SDK 自己监听前后台
		case "registerPushDevice":
			try await im.registerPushDevice(deviceId: try a.str("deviceId"), platform: try a.str("platform"), appVersion: a.strOpt("appVersion"))
		case "unregisterPushDevice": try await im.unregisterPushDevice()

		case "conversations": return ImJsonOut.conversations(try await im.conversations())
		case "conversationWith": return n(try await im.conversationWith(try a.str("peerId")).map { ImJsonOut.conversation($0) })
		case "conversationWithGroup": return n(try await im.conversationWithGroup(try a.str("groupId")).map { ImJsonOut.conversation($0) })
		case "pendingTo": return ImJsonOut.messages(try await im.pendingTo(try a.str("peerId")))
		case "pendingToGroup": return ImJsonOut.messages(try await im.pendingToGroup(try a.str("groupId")))
		case "messages":
			return ImJsonOut.messages(try await im.messages(
				try a.int("conversationId"), before: try a.messageOpt("before"), after: try a.messageOpt("after"),
				limit: a.intOpt("limit") ?? 30))
		case "searchMessages":
			return ImJsonOut.search(try await im.searchMessages(
				try a.str("keyword"), conversationId: a.intOpt("conversationId"), cursor: a.strOpt("cursor"), limit: a.intOpt("limit") ?? 20))
		case "markRead": try await im.markRead(try a.int("conversationId"))
		case "markAllRead": try await im.markAllRead()
		case "setPinned": try await im.setPinned(try a.int("conversationId"), a.boolOpt("pinned") ?? false)
		case "setMuted": try await im.setMuted(try a.int("conversationId"), a.boolOpt("muted") ?? false)
		case "clearConversation": try await im.clearConversation(try a.int("conversationId"))
		case "deleteConversation": try await im.deleteConversation(try a.int("conversationId"))
		case "recall": try await im.recall(try a.message("message"))
		case "sendTyping": try await im.sendTyping(try a.int("conversationId"))
		case "features": return ImJsonOut.features(try await im.features())

		case "block": try await im.block(try a.str("userId"))
		case "unblock": try await im.unblock(try a.str("userId"))
		case "blocks":
			let r = try await im.blocks(offset: a.intOpt("offset"), limit: a.intOpt("limit"))
			return ["items": r.items.map { ImJsonOut.block($0) }, "hasMore": r.hasMore]
		case "searchUser": return n(try await im.searchUser(try a.str("q")).map { ImJsonOut.userSearch($0) })
		case "report":
			let r = try await im.report(
				try a.str("target"), try a.str("reason"), detail: a.strOpt("detail"), messageIds: a.ints("messageIds"),
				block: a.boolOpt("block") ?? false)
			return ["reportId": r.reportId, "duplicated": r.duplicated]

		case "friends": return ImJsonOut.friends(try await im.friends())
		case "friend": return n(try await im.friend(try a.str("userId")).map { ImJsonOut.friend($0) })
		case "friendRequests":
			let r = try await im.friendRequests(box: a.strOpt("box") ?? "in", cursor: a.strOpt("cursor"), limit: a.intOpt("limit"))
			return ["items": r.items.map { ImJsonOut.friendRequest($0) }, "nextCursor": n(r.nextCursor)]
		case "addFriend":
			let r = try await im.addFriend(try a.str("target"), message: a.strOpt("message"), cardMessageId: a.intOpt("cardMessageId"))
			return ["status": r.status, "requestId": n(r.requestId)]
		case "acceptFriend": return ImJsonOut.friend(try await im.acceptFriend(try a.int("requestId")))
		case "rejectFriend": try await im.rejectFriend(try a.int("requestId"))
		case "deleteFriend": try await im.deleteFriend(try a.str("target"))
		case "setFriend":
			return ImJsonOut.friend(try await im.setFriend(try a.str("target"), remark: a.strOpt("remark"), groupIds: a.ints("groupIds")))
		case "friendGroups": return try await im.friendGroups().map { ImJsonOut.friendGroup($0) }
		case "createFriendGroup": return ImJsonOut.friendGroup(try await im.createFriendGroup(try a.str("name")))
		case "updateFriendGroup":
			return ImJsonOut.friendGroup(try await im.updateFriendGroup(try a.int("id"), name: a.strOpt("name"), sort: a.intOpt("sort")))
		case "deleteFriendGroup": try await im.deleteFriendGroup(try a.int("id"))
		case "setFriendAddPolicy": try await im.setFriendAddPolicy(try a.int("policy"))
		case "setFriendAddByCard":
			guard let allow = a.boolOpt("allow") else { throw ImArgumentError("缺少参数 allow") }
			try await im.setFriendAddByCard(allow)

		case "createGroup":
			let r = try await im.createGroup(name: a.strOpt("name"), avatarUrl: a.strOpt("avatarUrl"), members: a.strs("members") ?? [])
			return ["group": ImJsonOut.group(r.group), "skipped": ImJsonOut.skipped(r.skipped)]
		case "group": return ImJsonOut.group(try await im.group(try a.str("groupId")))
		case "updateGroup":
			return ImJsonOut.group(try await im.updateGroup(
				try a.str("groupId"), name: a.strOpt("name"), avatarUrl: a.strOpt("avatarUrl"), notice: a.strOpt("notice"),
				muteAll: a.boolOpt("muteAll"), inviteAdminOnly: a.boolOpt("inviteAdminOnly")))
		case "dismissGroup": try await im.dismissGroup(try a.str("groupId"))
		case "groupMembers":
			let r = try await im.groupMembers(try a.str("groupId"), cursor: a.strOpt("cursor"), limit: a.intOpt("limit"))
			return ["items": r.items.map { ImJsonOut.member($0) }, "nextCursor": n(r.nextCursor)]
		case "addGroupMembers":
			let r = try await im.addGroupMembers(try a.str("groupId"), a.strs("userIds") ?? [])
			return ["added": r.added, "skipped": ImJsonOut.skipped(r.skipped)]
		case "removeGroupMember": try await im.removeGroupMember(try a.str("groupId"), try a.str("userId"))
		case "setGroupMember":
			try await im.setGroupMember(try a.str("groupId"), try a.str("userId"), role: a.intOpt("role"), muteMinutes: a.intOpt("muteMinutes"))
		case "quitGroup": try await im.quitGroup(try a.str("groupId"))
		case "transferGroup": try await im.transferGroup(try a.str("groupId"), try a.str("userId"))

		case "csState": return ImJsonOut.csState(try await im.csState(serviceId: a.strOpt("serviceId")))
		case "handoffCs": return ImJsonOut.csState(try await im.handoffCs())
		case "rateCs": try await im.rateCs(try a.int("sessionId"), try a.int("rating"), comment: a.strOpt("comment"))
		case "leaveCs": return try await im.leaveCs(name: a.strOpt("name"), phone: a.strOpt("phone"), email: a.strOpt("email"))

		case "sendText":
			return ImJsonOut.message(try await im.sendText(to: try a.str("to"), text: try a.str("text"), groupId: a.strOpt("groupId"), at: a.strs("at")))
		case "sendImage":
			// width / height 原生没有该参数，忽略
			return ImJsonOut.message(try await im.sendImage(to: try a.str("to"), fileURL: try ImArgs.fileURL(a.object("file")), groupId: a.strOpt("groupId")))
		case "sendVoice":
			return ImJsonOut.message(try await im.sendVoice(
				to: try a.str("to"), fileURL: try ImArgs.fileURL(a.object("file")), duration: try a.double("durationMs") / 1000,
				groupId: a.strOpt("groupId")))
		case "sendFile":
			let name = a.strOpt("name") ?? (a.object("file")?["name"] as? String)
			return ImJsonOut.message(try await im.sendFile(
				to: try a.str("to"), fileURL: try ImArgs.fileURL(a.object("file")), name: name, groupId: a.strOpt("groupId")))
		case "sendVideo":
			var cover: Data? = nil
			if let c = a.object("cover") {
				cover = try Data(contentsOf: try ImArgs.fileURL(c))
			}
			return ImJsonOut.message(try await im.sendVideo(
				to: try a.str("to"), fileURL: try ImArgs.fileURL(a.object("file")), duration: try a.double("durationMs") / 1000,
				width: try a.int("width"), height: try a.int("height"), coverData: cover, groupId: a.strOpt("groupId")))
		case "sendLocation":
			return ImJsonOut.message(try await im.sendLocation(
				to: try a.str("to"), lat: try a.double("lat"), lng: try a.double("lng"), name: a.strOpt("name"),
				address: a.strOpt("address"), groupId: a.strOpt("groupId")))
		case "sendUserCard":
			return ImJsonOut.message(try await im.sendUserCard(to: try a.str("to"), userId: try a.str("userId"), groupId: a.strOpt("groupId")))
		case "sendCustom":
			let data = JSONValue(any: a.object("data") ?? [:]).objectValue ?? [:]
			return ImJsonOut.message(try await im.sendCustom(to: try a.str("to"), data: data, desc: try a.str("desc"), groupId: a.strOpt("groupId")))
		case "resend": return ImJsonOut.message(try await im.resend(try a.message("message")))
		case "imageUrl": return n(try await im.imageUrl(try a.message("message")))
		case "voiceUrl": return n(try await im.voiceUrl(try a.message("message")))
		case "fileUrl": return n(try await im.fileUrl(try a.message("message")))
		case "videoUrl": return n(try await im.videoUrl(try a.message("message")))
		case "videoCoverUrl": return n(try await im.videoCoverUrl(try a.message("message")))
		default: throw ImArgumentError("guokit-im：未知方法 \(method)")
		}
		return NSNull()
	}

	// MARK: - 编码

	static func errorJson(_ e: Error) -> [String: Any] {
		func plain(_ m: String) -> [String: Any] { ["name": "Error", "code": NSNull(), "message": m, "httpStatus": NSNull()] }
		switch e {
		case let x as ImApiError: return ["name": "ImApiError", "code": x.code, "message": x.message, "httpStatus": x.httpStatus]
		case let x as ImParseError: return ["name": "ImApiError", "code": "BAD_RESPONSE", "message": x.message, "httpStatus": 0]
		case let x as ImFormatError: return ["name": "ImApiError", "code": "BAD_RESPONSE", "message": x.message, "httpStatus": 0]
		case let x as ImKickedOutError: return ["name": "ImKickedOutError", "code": NSNull(), "message": x.message, "httpStatus": NSNull()]
		case let x as ImStateError: return plain(x.message)
		case let x as ImArgumentError: return plain(x.message)
		case let x as ImTokenProviderError: return plain(x.message)
		default: return plain(String(describing: e))
		}
	}

	static func encode(_ v: Any) -> String {
		guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]),
			let s = String(data: d, encoding: .utf8)
		else { return "null" }
		return s
	}
}
