// 对应 Dart：flutter/test/api_test.dart
// Dart 用 MockClient 拦 HTTP，这里用 URLProtocol 子类拦截（注入 URLSessionConfiguration.protocolClasses）。
// 末尾三条（上传、超时、按路径读文件）是 Dart 没有的补充：上传与读文件的实现方式在 Swift 里不同，单独验一次。
import XCTest
@testable import GuokitIM

// MARK: - 替身

/// 拦截请求：处理函数拿到请求与请求体，返回状态码与响应体。
final class ApiTestURLProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest, Data) throws -> (Int, Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var _handler: Handler?

    static var handler: Handler? {
        get { lock.lock(); defer { lock.unlock() }; return _handler }
        set { lock.lock(); _handler = newValue; lock.unlock() }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.readBody(request)
        guard let h = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (status, data) = try h(request, body)
            let resp = HTTPURLResponse(
                url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json; charset=utf-8"])!
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}

    /// URLProtocol 里请求体一律在 httpBodyStream 上（httpBody 为 nil）。
    private static func readBody(_ r: URLRequest) -> Data {
        if let b = r.httpBody { return b }
        guard let s = r.httpBodyStream else { return Data() }
        if s.streamStatus == .notOpen { s.open() }
        defer { s.close() }
        var out = Data()
        var buf = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = s.read(&buf, maxLength: buf.count)
            if n <= 0 { break }
            out.append(buf, count: n)
        }
        return out
    }
}

/// 测试里跨线程改的状态。
final class ApiTestBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var v: T
    init(_ v: T) { self.v = v }
    var value: T {
        get { lock.lock(); defer { lock.unlock() }; return v }
        set { lock.lock(); v = newValue; lock.unlock() }
    }
    func update(_ f: (inout T) -> Void) { lock.lock(); f(&v); lock.unlock() }
}

private func apiRes(_ body: [String: Any], _ status: Int = 200) -> (Int, Data) {
    (status, try! JSONSerialization.data(withJSONObject: body))
}

private func apiJSON(_ d: Data) -> NSDictionary {
    (try? JSONSerialization.jsonObject(with: d)) as? NSDictionary ?? [:]
}

private let apiWeek = Date().addingTimeInterval(7 * 86400)

final class ApiTests: XCTestCase {
    private var session: URLSession!

    override func setUp() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ApiTestURLProtocol.self]
        session = URLSession(configuration: cfg)
    }

    override func tearDown() {
        ApiTestURLProtocol.handler = nil
        session.invalidateAndCancel()
    }

    private func makeApi(
        _ base: String = "https://im.example.com",
        tokens: TokenManager = TokenManager({ ImToken(token: "t", expiresAt: apiWeek) }),
        timeout: TimeInterval = 15,
        handler: @escaping ApiTestURLProtocol.Handler
    ) -> ImApi {
        ApiTestURLProtocol.handler = handler
        return ImApi(baseURL: URL(string: base)!, tokens: tokens, session: session, timeout: timeout)
    }

    private func assertApiError(
        _ f: () async throws -> some Any, code: String, status: Int? = nil,
        file: StaticString = #filePath, line: UInt = #line
    ) async -> ImApiError? {
        do {
            _ = try await f()
            XCTFail("应抛 ImApiError(\(code))", file: file, line: line)
            return nil
        } catch let e as ImApiError {
            XCTAssertEqual(e.code, code, file: file, line: line)
            if let s = status { XCTAssertEqual(e.httpStatus, s, file: file, line: line) }
            return e
        } catch {
            XCTFail("应抛 ImApiError，实际 \(error)", file: file, line: line)
            return nil
        }
    }

    func testConcurrent401RefreshesOnceAndBothSucceed() async throws {
        let calls = ApiTestBox(0)
        // 第一次给出 old（服务端已判失效），之后给 fresh。
        let tokens = TokenManager({
            calls.update { $0 += 1 }
            let n = calls.value
            try await Task.sleep(nanoseconds: 10_000_000)
            return ImToken(token: n == 1 ? "old" : "fresh", expiresAt: apiWeek)
        })
        _ = try await tokens.current()

        let api = makeApi("https://im.example.com/", tokens: tokens) { req, _ in
            XCTAssertEqual(req.url?.absoluteString, "https://im.example.com/api/im/v1/unread")
            if req.value(forHTTPHeaderField: "Authorization") == "Bearer fresh" {
                return apiRes(["code": 0, "message": "ok", "data": ["total": 5]])
            }
            return apiRes(["code": "IM_TOKEN_INVALID", "message": "令牌无效", "data": [:]], 401)
        }

        async let a = api.unread()
        async let b = api.unread()
        let r = try await [a, b]
        XCTAssertEqual(r, [5, 5])
        XCTAssertEqual(calls.value, 2) // 1 次初取 + 并发 401 共享的 1 次换新
    }

    func testBusinessFailureThrowsApiErrorWithCode() async {
        let api = makeApi { _, body in
            XCTAssertEqual(apiJSON(body)["client_msg_id"] as? String, "c1")
            return apiRes(["code": "IM_BLOCKED", "message": "对方已将你拉黑", "data": [:]])
        }
        let e = await assertApiError({
            try await api.sendMessage(to: "u2", type: "text", content: ["text": "hi"], clientMsgId: "c1")
        }, code: "IM_BLOCKED", status: 200)
        XCTAssertEqual(e?.isTemporary, false)
    }

    func testCsUserIdAndStateQuery() async throws {
        XCTAssertEqual(csUserId(), "@cs")
        XCTAssertEqual(csUserId("shop_1"), "@cs:shop_1")
        XCTAssertEqual(csServiceId("@cs"), "")
        XCTAssertEqual(csServiceId("@cs:shop_1"), "shop_1")
        XCTAssertNil(csServiceId("u1"))
        let seen = ApiTestBox<[String]>([])
        let api = makeApi { req, _ in
            seen.update { $0.append(req.url!.absoluteString) }
            return apiRes(["code": 0, "message": "ok", "data": ["status": "active", "session_id": 1, "queue_position": 0]])
        }
        _ = try await api.csState()
        _ = try await api.csState(serviceId: "shop_1")
        XCTAssertEqual(seen.value, [
            "https://im.example.com/api/imcs/v1/state",
            "https://im.example.com/api/imcs/v1/state?service_id=shop_1",
        ])
    }

    func testHandoffPathAndUnknownStatusIsNone() async throws {
        let status = ApiTestBox("bot")
        let seen = ApiTestBox<[String]>([])
        let api = makeApi { req, _ in
            seen.update { $0.append("\(req.httpMethod!) \(req.url!.path)") }
            if req.httpMethod == "POST" { status.value = "queued" }
            return apiRes(["code": 0, "message": "ok", "data": ["status": status.value, "session_id": 1, "queue_position": 0]])
        }
        let s1 = try await api.csState()
        XCTAssertEqual(s1.status, .bot)
        let s2 = try await api.csHandoff()
        XCTAssertEqual(s2.status, .queued)
        status.value = "someday"
        let s3 = try await api.csState()
        XCTAssertEqual(s3.status, ImCsStatus.none)
        XCTAssertEqual(seen.value[1], "POST /api/imcs/v1/handoff")
    }

    func testCsLeaveFieldsBodyTicketAndErrors() async throws {
        let data = ApiTestBox<[String: Any]>(["status": "queued", "session_id": 1, "queue_position": 1])
        let bodies = ApiTestBox<[Data]>([])
        let mode = ApiTestBox("ok")
        let api = makeApi { req, body in
            if req.httpMethod == "GET" {
                return apiRes(["code": 0, "message": "ok", "data": data.value])
            }
            XCTAssertEqual(req.url?.path, "/api/imcs/v1/leave")
            bodies.update { $0.append(body) }
            switch mode.value {
            case "ok": return apiRes(["code": 0, "message": "ok", "data": ["ticket_no": "T20261124123456"]])
            case "off": return apiRes(["code": "VALIDATION", "message": "没有开启留言", "data": [:]], 404)
            default: return apiRes(["code": "IM_RATE_LIMITED", "message": "太频繁了", "data": [:]])
            }
        }
        // 旧服务端不给这两个字段
        var st = try await api.csState()
        XCTAssertEqual([st.agentsOnline, st.leaveEnabled, st.canLeave], [true, false, false])
        data.update { $0["agents_online"] = false; $0["leave_enabled"] = true }
        st = try await api.csState()
        XCTAssertEqual([st.agentsOnline, st.leaveEnabled, st.canLeave], [false, true, true])
        data.update { $0["status"] = "none" }
        let st3 = try await api.csState()
        XCTAssertFalse(st3.canLeave)

        let ticket = try await api.csLeave(name: "张三", phone: "13800000000", email: "")
        XCTAssertEqual(ticket, "T20261124123456")
        XCTAssertEqual(bodies.value.count, 1)
        XCTAssertEqual(apiJSON(bodies.value[0]), ["contact_name": "张三", "contact_phone": "13800000000"])
        mode.value = "off"
        _ = await assertApiError({ try await api.csLeave(email: "a@b.cn") }, code: "VALIDATION", status: 404)
        mode.value = "limit"
        _ = await assertApiError({ try await api.csLeave(email: "a@b.cn") }, code: "IM_RATE_LIMITED")
    }

    func testCsStateAndRatingUnderImcsPrefix() async throws {
        let seen = ApiTestBox<[String]>([])
        let api = makeApi { req, body in
            seen.update { $0.append("\(req.httpMethod!) \(req.url!.absoluteString)") }
            if req.httpMethod == "GET" {
                return apiRes(["code": 0, "message": "ok", "data": ["status": "queued", "session_id": 305, "queue_position": 2]])
            }
            let b = apiJSON(body)
            if b["rating"] as? Int == 5 {
                XCTAssertEqual(b, ["rating": 5, "comment": "很及时"])
                return apiRes(["code": 0, "message": "ok", "data": ["id": 305]])
            }
            return apiRes(["code": "VALIDATION", "message": "无法评价", "data": [:]], 400)
        }
        let st = try await api.csState()
        XCTAssertEqual(st.status, .queued)
        XCTAssertEqual(st.sessionId, 305)
        XCTAssertEqual(st.queuePosition, 2)
        try await api.csRate(305, 5, comment: "很及时")
        _ = await assertApiError({ try await api.csRate(305, 4) }, code: "VALIDATION")
        XCTAssertEqual(seen.value, [
            "GET https://im.example.com/api/imcs/v1/state",
            "POST https://im.example.com/api/imcs/v1/sessions/305/rating",
            "POST https://im.example.com/api/imcs/v1/sessions/305/rating",
        ])
    }

    // MARK: - 补充（Dart 没有）

    func testUploadMultipartProgressAndReopenAfter401() async throws {
        let uploads = ApiTestBox<[(kind: String, name: String, size: Int)]>([])
        let api = makeApi { req, body in
            let ct = req.value(forHTTPHeaderField: "Content-Type") ?? ""
            let boundary = String(ct.split(separator: "=", maxSplits: 1).last ?? "")
            let s = String(decoding: body, as: UTF8.self)
            let kind = s.components(separatedBy: "name=\"kind\"\r\n\r\n")[1].components(separatedBy: "\r\n")[0]
            let name = s.components(separatedBy: "filename=\"")[1].components(separatedBy: "\"")[0]
            // 文件字节：文件头之后到结尾分隔符之前
            let head = Data("\"\r\n\r\n".utf8)
            let tail = Data("\r\n--\(boundary)--\r\n".utf8)
            let fileHeader = body.range(of: Data("filename=".utf8))!
            let start = body.range(of: head, in: fileHeader.upperBound..<body.endIndex)!.upperBound
            XCTAssertTrue(body.suffix(tail.count) == tail)
            let size = body.count - tail.count - start
            XCTAssertEqual(req.value(forHTTPHeaderField: "Content-Length"), "\(body.count)")
            uploads.update { $0.append((kind, name, size)) }
            if uploads.value.count == 1 {
                return apiRes(["code": "IM_TOKEN_INVALID", "message": "令牌无效", "data": [:]], 401)
            }
            return apiRes(["code": 0, "message": "ok", "data": ["attachment_id": 55, "url": "https://im/preview", "ticket": "tk"]])
        }
        let opens = ApiTestBox(0)
        let progress = ApiTestBox<[(Int, Int)]>([])
        let up = try await api.upload({
            opens.update { $0 += 1 }
            return ImUploadBody.bytes(Data(repeating: 7, count: 200_000))
        }, filename: "合同.pdf", kind: "file", onProgress: { s, t in progress.update { $0.append((s, t)) } })
        XCTAssertEqual(up.attachmentId, 55)
        XCTAssertEqual(up.url, "https://im/preview")
        XCTAssertEqual(up.ticket, "tk")
        XCTAssertEqual(opens.value, 2)
        XCTAssertEqual(uploads.value.map(\.kind), ["file", "file"])
        XCTAssertEqual(uploads.value.map(\.name), ["合同.pdf", "合同.pdf"])
        XCTAssertEqual(uploads.value.map(\.size), [200_000, 200_000])
        let p = progress.value
        XCTAssertGreaterThan(p.count, 2)
        XCTAssertLessThan(p.first!.0, 200_000)
        XCTAssertEqual(p.last!.0, 200_000)
        XCTAssertEqual(p.last!.1, 200_000)
    }

    func testTimeoutThrowsNetwork() async {
        let api = makeApi(timeout: 0.2) { _, _ in
            Thread.sleep(forTimeInterval: 0.5)
            return apiRes(["code": 0, "message": "ok", "data": ["total": 1]])
        }
        let e = await assertApiError({ try await api.unread() }, code: "NETWORK", status: 0)
        XCTAssertEqual(e?.isNetwork, true)
        XCTAssertTrue(e?.message.contains("超时") ?? false)
    }

    func testBadResponseAndInvalidate() async {
        let api = makeApi { _, _ in (502, Data("<html>bad gateway</html>".utf8)) }
        _ = await assertApiError({ try await api.unread() }, code: "BAD_RESPONSE", status: 502)
        api.invalidate()
        do {
            _ = try await api.unread()
            XCTFail("登出后应抛 ImStateError")
        } catch {
            XCTAssertTrue(error is ImStateError)
        }
    }

    func testFileReaderStreamsWholeFileInChunks() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("api-test-\(UUID().uuidString).bin")
        try Data(repeating: 1, count: 150_000).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let len = try await ImFileReader.fileLength(url.path)
        XCTAssertEqual(len, 150_000)
        var sizes: [Int] = []
        for try await chunk in ImFileReader.openFile(url.path) { sizes.append(chunk.count) }
        XCTAssertEqual(sizes, [65536, 65536, 150_000 - 131_072])
        do {
            for try await _ in ImFileReader.openFile(url.path + ".missing") {}
            XCTFail("不存在的文件应在取块时抛错")
        } catch {}
    }

    // 个人名片：加好友带来源、名片开关、/me 的 add_by_card、申请项的 source 与 referrer。
    func testSearchUserHitAndMissBlocksCarryProfile() async throws {
        let api = makeApi { req, _ in
            let path = req.url!.path
            if path.hasSuffix("/blocks") {
                return apiRes(["code": 0, "message": "ok", "data": ["items": [
                    ["user_id": "u3", "created_at": "2026-12-06 10:00:00", "nickname": "张三", "avatar_url": "https://a/3.png"],
                    ["user_id": "u4", "created_at": "2026-12-06 10:00:00"],
                ], "has_more": false]])
            }
            let q = req.url!.query ?? ""
            let user: Any = q == "q=zs" ? ["user_id": "u3", "nickname": "张三", "matched_by": "search_key", "is_friend": true] : NSNull()
            return apiRes(["code": 0, "message": "ok", "data": ["user": user]])
        }
        let hit = try await api.searchUser("zs")
        XCTAssertEqual(hit, ImUserSearchResult(userId: "u3", nickname: "张三", avatarUrl: "", matchedBy: "search_key",
                                               isFriend: true, isSelf: false))
        let miss = try await api.searchUser("nobody")
        XCTAssertNil(miss)
        let b = try await api.blocks()
        XCTAssertEqual(b.items.map(\.nickname), ["张三", ""])
        XCTAssertEqual(b.items.map(\.avatarUrl), ["https://a/3.png", ""])
    }

    func testAddFriendByCardAndAddByCardSetting() async throws {
        let bodies = ApiTestBox<[NSDictionary]>([])
        let api = makeApi { req, body in
            bodies.update { $0.append(apiJSON(body)) }
            if req.url!.path.hasSuffix("/me") {
                return apiRes(["code": 0, "message": "ok", "data": ["user_id": "u1", "add_policy": 0, "add_by_card": false]])
            }
            return apiRes(["code": 0, "message": "ok", "data": ["status": "pending", "request_id": 7, "add_by_card": false]])
        }
        let r = try await api.addFriend("u3", message: "你好", cardMessageId: 9001)
        XCTAssertEqual(r.status, "pending")
        XCTAssertEqual(r.requestId, 7)
        _ = try await api.addFriend("u3")
        try await api.setFriendAddByCard(false)
        XCTAssertEqual(bodies.value, [
            ["target": "u3", "message": "你好", "source": "card", "card_message_id": 9001],
            ["target": "u3"],
            ["add_by_card": false],
        ])
        let f = try await api.features()
        XCTAssertFalse(f.addByCard)
        // 旧版服务端没有 add_by_card：按允许
        XCTAssertTrue(try ImFeatures.fromServer(["add_policy": 1]).addByCard)

        let req = try ImFriendRequest.fromServer([
            "request_id": 1, "user_id": "u3", "status": "pending", "source": "card",
            "referrer": ["user_id": "u2", "nickname": "李四"],
            "created_at": "2026-12-06 10:00:00", "updated_at": "2026-12-06 10:00:00",
        ])
        XCTAssertEqual(req.source, "card")
        XCTAssertEqual(req.referrer, ImFriendReferrer(userId: "u2", nickname: "李四"))
        let plain = try ImFriendRequest.fromServer([
            "request_id": 2, "user_id": "u4", "status": "pending",
            "created_at": "2026-12-06 10:00:00", "updated_at": "2026-12-06 10:00:00",
        ])
        XCTAssertEqual(plain.source, "")
        XCTAssertNil(plain.referrer)
        XCTAssertThrowsError(try ImFriendRequest.fromServer([
            "request_id": 3, "user_id": "u5", "status": "pending", "referrer": "u2",
            "created_at": "2026-12-06 10:00:00", "updated_at": "2026-12-06 10:00:00",
        ]))
    }
}
