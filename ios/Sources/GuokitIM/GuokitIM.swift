// 对应 Dart：flutter/lib/src/guokit_im.dart
//
// 门面 `GuokitIM`：组装 HTTP、令牌、存储、长连接与同步，对外只暴露 `async throws` 与 `AsyncStream`。
//
// 与 Dart 的不可直译处（对外行为一致）：
// - Dart 的类改成 `public actor`。Dart 单线程事件循环里「同步执行到第一个 await」的那一段，在这里就是 actor 方法里
//   第一个 await 之前的那一段：登录 / 登出的同步前缀（`_gen` 自增、整套作废、排进开库关库队列）照样在调用当下完成。
//   内部的 `startLogin` / `startLogout` 只做同步前缀并返回 `Task`，`login` / `logout` 等它；测试用它们模拟 Dart 的 `unawaited(...)`。
// - Dart 的 `StreamController.broadcast()` 改成 `ImBroadcaster`：每次访问 `xxxStream` 返回一个新的 `AsyncStream`，
//   只收到访问之后发出的事件；跨登录复用，`logout` 不关，只在 `dispose` 时 finish。流属性是 `nonisolated`，不用 await。
// - Dart 的 `onXxx` 改名 `xxxStream`（spec §3），`onKickedOut` / `onFriendGroupsChanged` 的元素是 `Void`。
// - Dart 的 `_serial` Future 链改成 `Task` 链；队列里的任务以 `isolated GuokitIM` 参数回到 actor 上改状态。
// - Dart 的 `Timer`（正在输入自动收起）改成 sleep 的 `Task`，每个计时器带序号，到点时核一次没被换掉。
// - Dart 的 `unawaited(...)` 改成登记在门面上的 `Task`（`spawn`），测试用 `idle()` 等它们与同步队列一起排空。
// - 长连接事件：Dart `listen` 回调逐条同步处理、推送 `unawaited(handlePush)`；这里一个任务 `for await` 逐条 await 处理，
//   推送按序 `await sync.handlePush`（它只入队就返回），入队顺序即推送顺序。3500 换令牌照 Dart 另起任务、不挡后续事件。
// - 上传进度回调是同步的，直接 yield 不进 actor；会话存活检查改用会话自带的线程安全标记（与 `_live` 等价）。
// - 回调闭包对门面与会话都弱引用：Dart 有 GC，Swift 里会话 ↔ 同步层 ↔ 回调会成环。
// - Dart `close` 里同步清令牌；`TokenManager` 是 actor，这里另起任务清（旧会话的接口层已同步作废，读不到它）。
// - 前后台：Dart 的 `WidgetsBindingObserver` 改成监听 UIKit 的 didEnterBackground（= paused）/ willEnterForeground（= resumed）
//   通知，经一条 AsyncStream 按序处理。登录时不读当前前后台状态（`UIApplication.shared` 在 App Extension 里不可用），
//   在后台登录会照常连接，直到下一次切后台才断开。
// - Dart `login` 只有开库失败会抛、`logout` 收尾失败会抛；这里两者都是 `async throws`，口径相同。
//   `dispose` 不抛：登出收尾失败也照样关掉全部事件流（Dart 收尾失败会让 dispose 抛出且不关流）。
// - Dart 的 `StateError` / `ArgumentError` 改成 `ImStateError` / `ImArgumentError`。
// - 带文件的发送：Dart 的路径版收 `String`，这里收 `URL`（须是本地文件地址），内部取 `path` 交给发送层。
//   Dart 的 `Duration` 改成 `TimeInterval`（秒）、`Uint8List` 改成 `Data`、`Map<String, dynamic>` 改成 `[String: JSONValue]`。
// - Dart 返回 record 的方法（`friendRequests`、`addFriend`、`createGroup`、`blocks`、`report` 等）这里返回带标签的元组，标签同 Dart 字段名。
// - Dart 同步的 `friends()` / `friend()` / `setFriendAddPolicy` / `setGroupMember` / `rateCs` / `leaveCs` 的参数校验：
//   这里都是 actor 方法（外部要 await），校验仍在发请求、核登录之前，抛 `ImArgumentError`。
// - 登出解绑推送：Dart 同步读 `tokens.cached`；`TokenManager` 是 actor，这里读它的同步副本 `cachedNow`，
//   照样在登出的同步前缀里取到令牌、另起任务解绑，不插 await。
// - 推送登记：Dart `_registerPush` 同步执行到第一个 await（先置 `pushRegistered`）；这里拆成同步前缀 + 返回的任务，口径相同。
// - 「未解绑记录」文件的目录可注入（内部 init，测试用），默认 `Application Support`，见 Push.swift。
import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// SDK 配置。
public struct ImConfig: Sendable {
    /// IM 服务地址，如 `https://im.example.com`。长连接地址由它推导（https → wss）。
    public var baseURL: URL

    /// 向自家后端取 IM 令牌。用户已封禁 / 已登出时抛 `ImKickedOutError`（spec §3.6）。
    public var tokenProvider: ImTokenProvider

    /// 本地存储；默认用 SQLite（`Application Support/guokit_im_<userId>.db`）。
    public var store: (any ImStore)?

    /// App 切到后台时断开长连接、回前台重连并对账。默认开：连接还活着时服务端按在线算，
    /// 既不发离线推送、用户也看不到消息（接入文档 §5.20）。只对 iOS 生效。
    public var disconnectInBackground: Bool

    /// HTTP 会话（测试注入），默认新建，`dispose` 时关闭；注入的由调用方管理。
    public var httpClient: URLSession?

    /// 长连接实现（测试注入），默认 centrifuge（`CentrifugeRealtime.factory`）。
    public var realtimeFactory: ImRealtimeFactory?

    public init(
        baseURL: URL,
        tokenProvider: @escaping ImTokenProvider,
        store: (any ImStore)? = nil,
        disconnectInBackground: Bool = true,
        httpClient: URLSession? = nil,
        realtimeFactory: ImRealtimeFactory? = nil
    ) {
        self.baseURL = baseURL
        self.tokenProvider = tokenProvider
        self.store = store
        self.disconnectInBackground = disconnectInBackground
        self.httpClient = httpClient
        self.realtimeFactory = realtimeFactory
    }
}

/// 前后台状态，只认这两个（对应 Dart 的 `AppLifecycleState.paused` / `resumed`）。
enum ImLifecycleState: Sendable {
    case paused, resumed
}

/// 一次登录的全部状态，登出整套作废：换号后旧账号的在途请求、回调都落不到新账号上。
///
/// 可变字段只在 `GuokitIM` 的隔离域里读写；`closed` 例外，用锁保护，给不进 actor 的上传进度回调用。
final class ImSession: @unchecked Sendable {
    init(me: String, store: SessionStore, tokens: TokenManager, api: ImApi) {
        self.me = me
        self.store = store
        self.tokens = tokens
        self.api = api
    }

    let me: String
    let store: SessionStore
    let tokens: TokenManager
    let api: ImApi
    var sync: ImSync!
    var sender: ImSender!
    var rt: (any ImRealtime)?
    var rtTask: Task<Void, Never>?
    var rtToken: String?
    var kicked = false

    var friends: FriendBook!

    /// 本次登录已登记过推送设备（每次登录连上后登记一次，失败下次连上再试）。
    var pushRegistered = false

    /// App 在后台：在途的连接、换令牌回来后都不再连。
    var background = false
    var lifecycleTask: Task<Void, Never>?
    var lifecycleObservers: [NSObjectProtocol] = []

    /// 连续 3500 换令牌重连的次数，连上后清零；到上限就停（防止 provider 一直给坏令牌时死循环）。
    var authRetries = 0

    /// 正在输入的会话 → 到期计时器（带序号，到点时核一次没被换掉）。
    var typingTimers: [Int: (id: UInt64, task: Task<Void, Never>)] = [:]

    /// 会话 → 上次告诉对方「正在输入」的时间，按 3 秒节流。
    var typingSent: [Int: Date] = [:]

    /// 本次登录已用标已读上报到的 seq。不能只看 readSeq：一键清未读会把它推满，
    /// 之后打开聊天若不再上报，对方就永远看不到「已读」。
    var reportedRead: [Int: Int] = [:]

    private let lock = NSLock()
    private var _closed = false

    /// 已登出（整套作废）。门面的 `current === s` 与 `!s.isClosed` 等价。
    var isClosed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _closed
    }

    func markClosed() {
        lock.lock()
        _closed = true
        lock.unlock()
    }
}

/// guokit IM 客户端门面。方法名与 Flutter `GuokitIm` 一一对应。
public actor GuokitIM {
    public init(config: ImConfig) {
        self.init(config: config, pushPending: PushPendingFile())
    }

    /// 测试用：「未解绑记录」放到指定目录。
    init(config: ImConfig, pushPendingDirectory: @escaping @Sendable () throws -> URL) {
        self.init(config: config, pushPending: PushPendingFile(directory: pushPendingDirectory))
    }

    private init(config: ImConfig, pushPending: PushPendingFile) {
        self.config = config
        store = config.store ?? createDefaultStore()
        let client = config.httpClient ?? URLSession(configuration: .ephemeral)
        self.client = client
        self.pushPending = pushPending
        detachedApi = ImApi(
            baseURL: config.baseURL,
            tokens: TokenManager({ throw ImStateError("补发解绑不换令牌") }),
            session: client)
    }

    public nonisolated let config: ImConfig
    private let store: any ImStore

    /// 各次登录的接口层共用。
    private let client: URLSession

    private nonisolated let newMessage = ImBroadcaster<ImMessage>()
    private nonisolated let messageUpdated = ImBroadcaster<ImMessage>()
    private nonisolated let conversationsChanged = ImBroadcaster<[ImConversation]>()
    private nonisolated let totalUnreadChanged = ImBroadcaster<Int>()
    private nonisolated let connection = ImBroadcaster<ImConnectionState>()
    private nonisolated let kickedOut = ImBroadcaster<Void>()
    private nonisolated let typing = ImBroadcaster<ImTyping>()
    private nonisolated let sendProgress = ImBroadcaster<ImSendProgress>()
    private nonisolated let friendRequest = ImBroadcaster<ImFriendRequest>()
    private nonisolated let friendsChanged = ImBroadcaster<[ImFriend]>()
    private nonisolated let friendGroupsChanged = ImBroadcaster<Void>()
    private nonisolated let groupChanged = ImBroadcaster<ImGroupChange>()

    private var current: ImSession?
    private var totalUnreadValue = 0
    private var state: ImConnectionState = .disconnected

    /// 同一用户的登录还没完成时，再调 login 共用它。
    private var loggingIn: (id: UInt64, task: Task<Void, Error>)?
    private var loggingUser: String?
    private var loginSeq: UInt64 = 0

    /// 每次登录、登出自增，用来认出「我已被更新的一次取代」。
    private var gen = 0

    /// 开库、关库的串行队列，见 `serial`。
    private var storeOps: Task<Void, Never>?

    /// 正在登出（或登出收尾失败）的用户。
    private var closing: String?

    private static let maxAuthRetries = 2

    /// 不等结果的内部任务（对应 Dart 的 `unawaited`），`idle()` 等它们排空。
    private var spawned: [UInt64: Task<Void, Never>] = [:]
    private var spawnSeq: UInt64 = 0
    private var typingSeq: UInt64 = 0

    /// 推送设备，登出后仍保留：下次登录连上后自动登记。
    private var pushDevice: ImPushDevice?

    /// 登出时没解绑掉的设备（内存一份，另落盘一份）。
    private var pending: PendingUnbind?
    private var pendingLoaded = false
    private let pushPending: PushPendingFile

    /// 登出时发出的解绑还没回来：下次登记前要等它，否则同一账号重登时它晚到会删掉刚登记的设备。
    private var unbinding: (id: UInt64, task: Task<Void, Never>)?
    private var unbindSeq: UInt64 = 0

    /// 补发解绑用的接口层：不挂在任何一次登录上，登出时不作废。
    private let detachedApi: ImApi

    // MARK: - 状态与事件

    /// 当前登录用户，未登录为 nil。
    public var currentUserId: String? { current?.me }

    /// 当前总未读（各非免打扰会话 `unread` 之和，群变动消息不计）。
    public var totalUnread: Int { totalUnreadValue }

    public var connectionState: ImConnectionState { state }

    /// 新入库的消息：别人发来的，以及本人在其他设备发出的。本设备发出的、已撤回的不走这里。
    public nonisolated var newMessageStream: AsyncStream<ImMessage> { newMessage.stream() }

    /// 本地消息变化：发送中 → 成功 / 失败 / 被拒收；图片、语音、文件、视频换新链接；
    /// 变成已撤回（`isRecalled`，不分本人与对方，App 在这里清掉已下载的附件）。
    public nonisolated var messageUpdatedStream: AsyncStream<ImMessage> { messageUpdated.stream() }

    /// 会话列表快照：置顶会话在前（按置顶时间倒序），其余按最后消息时间倒序。
    public nonisolated var conversationsChangedStream: AsyncStream<[ImConversation]> { conversationsChanged.stream() }

    /// 总未读；登录时先推一次初始值，之后变化才推。
    public nonisolated var totalUnreadStream: AsyncStream<Int> { totalUnreadChanged.stream() }

    public nonisolated var connectionStream: AsyncStream<ImConnectionState> { connection.stream() }

    /// 被封禁或踢下线。SDK 已停止重连，App 应走登出。
    public nonisolated var kickedOutStream: AsyncStream<Void> { kickedOut.stream() }

    /// 对方「正在输入」的变化；约 6 秒没有新的、或收到他的消息时自动收起。
    public nonisolated var typingStream: AsyncStream<ImTyping> { typing.stream() }

    /// 图片、语音、文件、视频的上传进度（不含视频封面），只报正在传的；结果看 `messageUpdatedStream`。换令牌重传时从头计。
    public nonisolated var sendProgressStream: AsyncStream<ImSendProgress> { sendProgress.stream() }

    /// 有人向我发了好友申请。
    public nonisolated var friendRequestStream: AsyncStream<ImFriendRequest> { friendRequest.stream() }

    /// 好友快照（按 userId 升序）：推送、本设备操作、对账后都会发。
    public nonisolated var friendsChangedStream: AsyncStream<[ImFriend]> { friendsChanged.stream() }

    /// 分组有增删改，请重拉好友分组。
    public nonisolated var friendGroupsChangedStream: AsyncStream<Void> { friendGroupsChanged.stream() }

    /// 收到群变动消息（`group_tip`）：本地会话的群信息已就地更新，群资料、成员页按需重拉。
    public nonisolated var groupChangedStream: AsyncStream<ImGroupChange> { groupChanged.stream() }

    /// 内部任务、在途解绑、同步队列与好友队列都排空时返回（测试用，对应 Dart 的 `idle`）。
    func idle() async {
        while true {
            for t in Array(spawned.values) { await t.value }
            await unbinding?.task.value
            await current?.sync.idle()
            await current?.friends.idle()
            if spawned.isEmpty && unbinding == nil { return }
        }
    }

    // MARK: - 登录 / 登出

    /// 打开该用户本地库 → 推一次本地快照与总未读初始值 → 取令牌 → 连接；连上后自动对账。
    ///
    /// 不等对账完成就返回。取令牌失败不抛：provider 抛 `ImKickedOutError` 走 `kickedOutStream`，
    /// 抛其他错误报 `disconnected`；本地数据照常可读。只有开库失败会抛，状态保持未登录。
    /// 已登录同一用户且已断开时再调一次即重连。同一用户的登录还没完成时再调，共用同一次。
    public func login(_ userId: String) async throws {
        try await startLogin(userId).value
    }

    /// `login` 的同步前缀：调用当下就核会话、自增 gen、作废旧会话，其余放进返回的任务。
    func startLogin(_ userId: String) -> Task<Void, Error> {
        if let p = loggingIn, loggingUser == userId { return p.task }
        loginSeq += 1
        let id = loginSeq
        let body = beginLogin(userId)
        let t = Task<Void, Error> { [self] in
            do {
                try await body.value
                finishLogin(id)
            } catch {
                finishLogin(id)
                throw error
            }
        }
        loggingUser = userId
        loggingIn = (id, t)
        return t
    }

    private func finishLogin(_ id: UInt64) {
        if loggingIn?.id == id { loggingIn = nil }
    }

    private func beginLogin(_ userId: String) -> Task<Void, Error> {
        let cur = current
        if let cur, cur.me == userId, !cur.kicked {
            if state == .disconnected {
                cur.authRetries = 0  // App 主动重连，3500 重试次数重新算
                return Task { [self] in await connect(cur) }
            }
            return Task {}
        }
        gen += 1
        let g = gen
        let closed = cur.map { close($0, clearCache: false) }
        return Task { [self] in
            if let closed { try await closed.value }
            // 打开失败直接抛，状态保持未登录。开库前后各核一次：被更新的登录 / 登出取代的不再继续。
            let s = try await serial { im -> ImSession? in
                if g != im.gen { return nil }
                try await im.store.open(userId)
                if g != im.gen {
                    try await im.store.close()
                    return nil
                }
                let s = im.newSession(userId)
                im.current = s
                return s
            }.value
            guard let s else { return }
            await emitSnapshot(s, forceTotal: true)
            await connect(s)
        }
    }

    private func newSession(_ me: String) -> ImSession {
        let tokens = TokenManager(config.tokenProvider)
        let s = ImSession(
            me: me,
            store: SessionStore(store),
            tokens: tokens,
            api: ImApi(baseURL: config.baseURL, tokens: tokens, session: client)
        )
        // 下面的回调都先核会话：登出后不再发事件。
        s.sync = ImSync(
            api: s.api,
            store: s.store,
            me: me,
            onNewMessage: { [weak self, weak s] m in
                guard let self, let s else { return }
                await self.syncNewMessage(s, m)
            },
            onMessageUpdated: { [weak self, weak s] m in
                guard let self, let s else { return }
                await self.updated(s, m)
            },
            onChanged: { [weak self, weak s] in
                guard let self, let s else { return }
                await self.emitSnapshot(s)
            },
            onError: { [weak self, weak s] e in
                guard let self, let s else { return }
                if e is ImKickedOutError { await self.kick(s) }
            },
            onTyping: { [weak self, weak s] id, from, ttl in
                guard let self, let s else { return }
                await self.showTyping(s, id, from, ttl)
            },
            onFriendPush: { [weak self, weak s] ev in
                guard let self, let s else { return }
                await self.onFriendPush(s, ev)
            },
            onGroupTip: { [weak self, weak s] m in
                guard let self, let s else { return }
                await self.groupTip(s, m)
            }
        )
        let sync = s.sync!
        s.friends = FriendBook(
            api: s.api,
            store: s.store,
            onFriends: { [weak self, weak s] list in
                guard let self, let s else { return }
                await self.friendsSnapshot(s, list)
            },
            onConversations: { [weak self, weak s] in
                guard let self, let s else { return }
                await self.emitSnapshot(s)
            },
            onKickedOut: { [weak self, weak s] in
                guard let self, let s else { return }
                await self.kick(s)
            }
        )
        s.sender = ImSender(
            api: s.api,
            store: s.store,
            ingest: { id, raw in try await sync.ingest(id, raw, notify: false) },
            me: me,
            onUpdated: { [weak self, weak s] m in
                guard let self, let s else { return }
                await self.updated(s, m)
            },
            onSnapshot: { [weak self, weak s] in
                guard let self, let s else { return }
                await self.emitSnapshot(s)
            },
            onKickedOut: { [weak self, weak s] in
                guard let self, let s else { return }
                await self.kick(s)
            },
            onProgress: { [weak s, sendProgress] p in
                if let s, !s.isClosed { sendProgress.emit(p) }
            }
        )
        watchLifecycle(s)
        return s
    }

    /// 断开、清令牌、关闭本地库。`clearCache` 为 true 时删除该用户本地库。
    /// 还没返回的调用抛 `ImStateError`，还在发的消息以 failed / `UNKNOWN` 完成、不发事件。
    ///
    /// 还没完成的 `login` 一并取消，那次调用正常返回但不会登录上。
    public func logout(clearCache: Bool = false) async throws {
        try await startLogout(clearCache: clearCache).value
    }

    /// `logout` 的同步前缀，其余放进返回的任务。
    func startLogout(clearCache: Bool = false) -> Task<Void, Error> {
        doLogout(clearCache: clearCache, unbindPush: true)
    }

    private func doLogout(clearCache: Bool, unbindPush: Bool) -> Task<Void, Error> {
        gen += 1
        loggingIn = nil
        if let s = current {
            if unbindPush { unbindOnLogout(s) }
            return close(s, clearCache: clearCache)
        }
        // 上一次登出还在收尾（或收尾失败）：等它，要清缓存的接着清。
        guard clearCache, let left = closing else { return serial { _ in } }
        return serial { im in
            try await im.store.deleteAll(left)
            if im.closing == left { im.closing = nil }
        }
    }

    /// 先整套作废（同步），再排队断连接、关库。
    private func close(_ s: ImSession, clearCache: Bool) -> Task<Void, Error> {
        current = nil
        s.markClosed()
        closing = s.me
        unwatchLifecycle(s)
        s.sync.close()
        s.friends.close()
        s.api.invalidate()
        s.store.invalidate()
        let tokens = s.tokens
        Task { await tokens.clear() }
        for t in s.typingTimers.values { t.task.cancel() }
        return serial { im in
            var failure: Error?
            do {
                await Self.closeRealtime(s)
                if clearCache {
                    try await im.store.deleteAll(s.me)
                } else {
                    try await im.store.close()
                }
                if im.closing == s.me { im.closing = nil }
            } catch {
                failure = error
            }
            if im.totalUnreadValue != 0 {
                im.totalUnreadValue = 0
                im.totalUnreadChanged.emit(0)
            }
            im.setState(.disconnected)
            if let failure { throw failure }
        }
    }

    /// 开库、关库、删库一个接一个：并发会把别的账号刚打开的库关掉或换掉。
    private func serial<T: Sendable>(_ f: @escaping @Sendable (isolated GuokitIM) async throws -> T) -> Task<T, Error> {
        let prev = storeOps
        let t = Task<T, Error> { [self] in
            await prev?.value
            return try await f(self)
        }
        storeOps = Task { _ = try? await t.value }
        return t
    }

    private static func closeRealtime(_ s: ImSession) async {
        let rt = s.rt
        s.rt = nil
        s.rtTask?.cancel()
        s.rtTask = nil
        await rt?.close()
    }

    /// 登出并关闭全部事件流与 HTTP 会话，之后不能再用。不解绑推送设备：销毁实例不等于用户登出。
    public func dispose() async {
        _ = try? await doLogout(clearCache: false, unbindPush: false).value
        if config.httpClient == nil { client.finishTasksAndInvalidate() }
        newMessage.finish()
        messageUpdated.finish()
        conversationsChanged.finish()
        totalUnreadChanged.finish()
        connection.finish()
        kickedOut.finish()
        typing.finish()
        sendProgress.finish()
        friendRequest.finish()
        friendsChanged.finish()
        friendGroupsChanged.finish()
        groupChanged.finish()
    }

    // MARK: - 离线推送

    /// 把阿里云推送的 deviceId 交给 SDK（接入文档 §5.20）。SDK 记住它，在每次登录连上后自动登记、
    /// `logout` 时自动解绑；没登录时只记不发。`platform` 为 `android` 或 `ios`。
    ///
    /// 已登录且已连上时立刻登记，接口失败照常抛出（下次连上会自动重试）。
    public func registerPushDevice(deviceId: String, platform: String, appVersion: String? = nil) async throws {
        let id = deviceId.trimmingCharacters(in: .whitespacesAndNewlines)
        if id.isEmpty || id.utf16.count > 128 {
            throw ImArgumentError("deviceId 必填，最长 128：\(deviceId)")
        }
        if platform != "android" && platform != "ios" {
            throw ImArgumentError("platform 只能是 android 或 ios：\(platform)")
        }
        pushDevice = ImPushDevice(deviceId: id, platform: platform, appVersion: appVersion)
        guard let s = current, !s.kicked, state == .connected else { return }
        try await registerPush(s, rethrowErrors: true)?.value
    }

    /// 解绑并忘掉推送设备（用户在 App 里关掉通知时用）。登出不用调，`logout` 会自动解绑。
    public func unregisterPushDevice() async throws {
        let dev = pushDevice
        pushDevice = nil
        guard let dev, let s = current, !s.kicked else { return }
        s.pushRegistered = false
        try await call { s in try await s.api.unregisterDevice(dev.deviceId) }
    }

    /// 同步前缀（核设备与会话、置 `pushRegistered`）在调用当下完成，其余放进返回的任务；没得登记返回 nil。
    private func registerPush(_ s: ImSession, rethrowErrors: Bool = false) -> Task<Void, Error>? {
        guard let dev = pushDevice, live(s), !s.kicked else { return nil }
        s.pushRegistered = true
        return Task { [self] in
            do {
                // 先补上次登出没解绑掉的：顺序不能反，同一账号重登后再拿旧令牌去删会删掉刚登记的设备。
                await flushPendingUnbind()
                guard live(s), !s.kicked, pushDevice === dev else { return }
                try await s.api.registerDevice(platform: dev.platform, deviceId: dev.deviceId, appVersion: dev.appVersion)
            } catch {
                if live(s) { s.pushRegistered = false }
                if error is ImKickedOutError { kick(s) }
                if rethrowErrors { throw error }
            }
        }
    }

    /// 登出时解绑：同步取缓存的令牌另发一个请求，**不等待**——中间插 await，A 登出途中 B 登入
    /// 会把 B 的会话一起关掉。被踢的跳过（服务端已删设备），没取到过令牌的发不了。
    private func unbindOnLogout(_ s: ImSession) {
        guard let dev = pushDevice, !s.kicked, let token = s.tokens.cachedNow?.token, !token.isEmpty else { return }
        let p = PendingUnbind(deviceId: dev.deviceId, token: token)
        pending = p
        pendingLoaded = true
        let prev = unbinding?.task
        unbindSeq += 1
        let id = unbindSeq
        let t = Task { [self] in
            await prev?.value
            pushPending.write(p)
            await sendPendingUnbind(p)
            if unbinding?.id == id { unbinding = nil }
        }
        unbinding = (id, t)
    }

    /// 等在途的登出解绑，再补发还记着的那条。
    private func flushPendingUnbind() async {
        if let inflight = unbinding?.task { await inflight.value }
        if !pendingLoaded {
            pendingLoaded = true
            if pending == nil { pending = pushPending.read() }
        }
        if let p = pending { await sendPendingUnbind(p) }
    }

    /// 发一次解绑。成功或旧令牌已失效（401）就删记录；断网、超时、服务端出错留着下次再补。
    private func sendPendingUnbind(_ p: PendingUnbind) async {
        var done = false
        do {
            try await detachedApi.unregisterDeviceWith(p.token, p.deviceId)
            done = true
        } catch let e as ImApiError {
            done = e.httpStatus == 401
        } catch {}
        if done && pending === p {
            pending = nil
            pushPending.write(nil)
        }
    }

    // MARK: - 前后台

    private func watchLifecycle(_ s: ImSession) {
        if !config.disconnectInBackground { return }
        #if canImport(UIKit)
        let (stream, cont) = AsyncStream<ImLifecycleState>.makeStream()
        let nc = NotificationCenter.default
        s.lifecycleObservers = [
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in
                cont.yield(.paused)
            },
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
                cont.yield(.resumed)
            },
        ]
        s.lifecycleTask = Task { [weak self, weak s] in
            for await st in stream {
                guard let self, let s else { return }
                await self.onLifecycle(s, st)
            }
        }
        #endif
    }

    private func unwatchLifecycle(_ s: ImSession) {
        for o in s.lifecycleObservers { NotificationCenter.default.removeObserver(o) }
        s.lifecycleObservers = []
        s.lifecycleTask?.cancel()
        s.lifecycleTask = nil
    }

    /// 只认 paused / resumed。
    private func onLifecycle(_ s: ImSession, _ st: ImLifecycleState) {
        if !live(s) { return }
        switch st {
        case .paused:
            if s.background { return }
            s.background = true
            if let rt = s.rt { spawn { await rt.disconnect() } }
            setState(.disconnected)
        case .resumed:
            guard s.background else { return }
            s.background = false
            if s.kicked { return }  // 被踢的不再连，否则状态卡在 connecting
            s.authRetries = 0
            spawn { [self] in await connect(s) }
        }
    }

    /// 测试用：模拟前后台切换（对应 Dart 的 `debugLifecycle`）。不看 `disconnectInBackground`，与 Dart 一致。
    func debugLifecycle(_ st: ImLifecycleState) {
        if let s = current { onLifecycle(s, st) }
    }

    // MARK: - 会话与消息

    /// 先返回本地快照，同时在后台排一次对账（结果经 `conversationsChangedStream` 推出）。
    public func conversations() async throws -> [ImConversation] {
        let s = try session()
        let list = try await s.store.listConversations()
        s.sync.reconcile()
        return list
    }

    /// 只查本地。nil 可能是还没会话，也可能是还没同步到；聊天页照样可以直接发消息。
    public func conversationWith(_ peerId: String) async throws -> ImConversation? {
        try await session().store.conversationByPeer(peerId)
    }

    /// 只查本地的群会话（群号大小写不敏感）。
    public func conversationWithGroup(_ groupId: String) async throws -> ImConversation? {
        try await session().store.conversationByGroup(groupId)
    }

    /// 发到群 `groupId` 的未确认消息，按 `createdAt` 升序，只查本地。
    public func pendingToGroup(_ groupId: String) async throws -> [ImMessage] {
        try await session().store.unconfirmedGroupMessages(groupId).sorted { $0.createdAt < $1.createdAt }
    }

    /// 发给 `peerId` 的未确认消息（发送中 / 失败 / 被拒收），按 `createdAt` 升序，只查本地。
    ///
    /// 会话建立前第一条消息就发失败时，`conversationWith` 为 nil、`messages` 也取不到它；
    /// 聊天页这时调本方法显示这些消息，并可对 failed 的调 `resend`（rejected 不能重发）。已有会话时 `messages` 的最新一页已经附带它们。
    public func pendingTo(_ peerId: String) async throws -> [ImMessage] {
        try await session().store.unconfirmedMessages(peerId).sorted { $0.createdAt < $1.createdAt }
    }

    /// 按关键词搜本人能看到的消息：文字、文件名、位置的地点名与地址、custom 的 desc（接入文档 §5.19），新的在前。
    ///
    /// 传 `conversationId` 只搜这个会话；翻页把上次的 `nextCursor` 传回 `cursor`。撤回的、清空前的不会出现。
    /// **结果不写进本地消息库**（中间缺着的消息会打乱补拉起点）；点结果跳上下文用 `messages` 的 `before`。
    public func searchMessages(
        _ keyword: String, conversationId: Int? = nil, cursor: String? = nil, limit: Int = 20
    ) async throws -> ImSearchResult {
        try await call { s in
            let r = try await s.api.searchMessages(keyword, conversationId: conversationId, cursor: cursor, limit: limit)
            var items: [ImSearchHit] = []
            for it in r.items {
                guard let convId = it["conversation_id"]?.intValue, case .object(let raw)? = it["message"] else {
                    throw ImParseError("搜索结果缺 conversation_id 或 message")
                }
                let conv = try await s.store.getConversation(convId)
                let m = try ImMessage.fromServer(JSONValue.anyObject(raw), me: s.me, peerId: conv?.peer.userId)
                items.append(ImSearchHit(conversation: conv, message: m))
            }
            return ImSearchResult(items: items, nextCursor: r.nextCursor)
        }
    }

    /// 按 seq 升序返回一页消息，本地优先，本地不连续或不足时从服务端补齐。
    ///
    /// - `before` 为 nil（或是未确认消息）：最新一页，末尾按 `createdAt` 追加发给该会话对方的未确认消息；
    ///   从没拉过的会话拉服务端最新一页并记下 `syncedSeq`；拉过但落后的先补拉追平。
    /// - `before` 非 nil：`seq < before.seq` 的 `limit` 条，不含未确认消息。
    /// - `after` 非 nil：`seq > after.seq` 的最早 `limit` 条（往后翻，如从 `searchMessages` 的命中定位后往下滑），
    ///   不含未确认消息；返回空即已到最新。本地不连续或不满一页时向服务端拉 `after_seq`，拉到的写进本地库。
    ///
    /// `before` 与 `after` 只能传一个；`after` 必须是已确认消息（有 seq）。不满足抛 `ImArgumentError`。
    public func messages(
        _ conversationId: Int, before: ImMessage? = nil, after: ImMessage? = nil, limit: Int = 30
    ) async throws -> [ImMessage] {
        if let after {
            if before != nil { throw ImArgumentError("before 与 after 只能传一个") }
            guard let afterSeq = after.seq else { throw ImArgumentError("after 须为已确认消息（有 seq）") }
            return try await messagesAfter(conversationId, afterSeq, limit)
        }
        return try await call { s in
            let sync = s.sync!
            let store = s.store
            let beforeSeq = before?.seq
            // 清空记录后，能看到的第一条是 clearSeq + 1。
            let conv = try await store.getConversation(conversationId)
            let firstSeq = (conv?.clearSeq ?? 0) + 1

            if let beforeSeq {
                if beforeSeq <= firstSeq { return [] }
                var local = try await store.messages(conversationId, beforeSeq: beforeSeq, limit: limit)
                if !Self.complete(local, limit, firstSeq, beforeSeq: beforeSeq) {
                    let r = try await s.api.messages(conversationId, beforeSeq: beforeSeq, limit: limit)
                    try await sync.ingest(conversationId, r.items, notify: false)
                    local = try await store.messages(conversationId, beforeSeq: beforeSeq, limit: limit)
                }
                return local
            }

            var fetched = false
            func fetchLatest() async throws {
                fetched = true
                let r = try await s.api.messages(conversationId, limit: limit)
                try await sync.ingest(conversationId, r.items, notify: false)
                if let last = r.items.last, try await store.syncedSeq(conversationId) == 0 {
                    _ = try await store.setSyncedSeq(conversationId, seq: last["seq"]?.intValue ?? 0)
                }
            }

            let synced = try await store.syncedSeq(conversationId)
            if synced == 0 {
                try await fetchLatest()
            } else if let conv, synced < conv.maxSeq {
                try await sync.pullAfter(conversationId, synced, notify: false)
            }
            var local = try await store.messages(conversationId, beforeSeq: nil, limit: limit)
            if !fetched && !Self.complete(local, limit, firstSeq) {
                try await fetchLatest()
                local = try await store.messages(conversationId, beforeSeq: nil, limit: limit)
            }

            var pending: [ImMessage] = []
            if let now = try await store.getConversation(conversationId) {
                let unconfirmed = if let g = now.group {
                    try await store.unconfirmedGroupMessages(g.groupId)
                } else {
                    try await store.unconfirmedMessages(now.peer.userId)
                }
                pending = unconfirmed.sorted { $0.createdAt < $1.createdAt }
            }
            if fetched || !pending.isEmpty { await emitSnapshot(s) }
            return local + pending
        }
    }

    private func messagesAfter(_ conversationId: Int, _ afterSeq: Int, _ limit: Int) async throws -> [ImMessage] {
        try await call { s in
            let store = s.store
            // 清空记录后能看到的从 clearSeq + 1 起，与服务端口径一致。
            let clearSeq = try await store.getConversation(conversationId)?.clearSeq ?? 0
            let start = max(afterSeq, clearSeq)
            let local = try await store.messagesAfter(conversationId, afterSeq: start, limit: limit)
            // 本地满一页且从 start + 1 起连续才直接用；不满一页一律问服务端——本地 maxSeq 可能是旧的，以服务端返回空为「到最新」。
            if local.count >= limit, local.first?.seq == start + 1, Self.complete(local, limit, start + 1) {
                return local
            }
            let r = try await s.api.messages(conversationId, afterSeq: start, limit: limit)
            try await s.sync!.ingest(conversationId, r.items, notify: false)
            return try await store.messagesAfter(conversationId, afterSeq: start, limit: limit)
        }
    }

    /// 本地这一页是否可直接用：seq 连续，条数够或已到能看到的第一条 `firstSeq`，翻历史时还要紧接 `beforeSeq`。
    private static func complete(_ l: [ImMessage], _ limit: Int, _ firstSeq: Int, beforeSeq: Int? = nil) -> Bool {
        guard let first = l.first, let last = l.last else { return false }
        for i in l.indices.dropFirst() where l[i].seq != l[i - 1].seq! + 1 {
            return false
        }
        if let beforeSeq, last.seq != beforeSeq - 1 { return false }
        return l.count >= limit || first.seq! <= firstSeq
    }

    /// 标已读到该会话当前最大 seq，更新服务端并即时更新本地未读。
    /// 打开会话、会话打开着时收到新消息都要调：对方的「已读」只由它推进。
    public func markRead(_ conversationId: Int) async throws {
        try await call { s in
            guard let conv = try await s.store.getConversation(conversationId) else { return }
            if conv.readSeq >= conv.maxSeq && (s.reportedRead[conversationId] ?? 0) >= conv.maxSeq { return }
            let r = try await s.api.markRead(conversationId, conv.maxSeq)
            s.reportedRead[conversationId] = conv.maxSeq
            _ = try await s.store.setReadSeq(conversationId, readSeq: r.readSeq, readCseq: r.readCseq)
            await emitSnapshot(s)
        }
    }

    /// 站点开关：能不能撤回、是否显示对方已读、能发多大的文件与视频。登录后取一次即可。
    public func features() async throws -> ImFeatures {
        try await call { s in try await s.api.features() }
    }

    /// 撤回自己发的一条消息，双方都变成「已撤回」，经 `messageUpdatedStream` 发出。需要 IM 服务端 v1.17.0 及以上。
    ///
    /// 未确认（发送中 / 失败）或别人发的抛 `ImArgumentError`；没开启、超过时限抛 `ImApiError`
    /// （`IM_RECALL_NOT_ALLOWED`，直接显示 `message`）。与 `send*` 不同，失败会抛。
    public func recall(_ message: ImMessage) async throws {
        guard let id = message.id, message.isSelf else {
            throw ImArgumentError("只能撤回自己已发送的消息")
        }
        try await call { s in
            await s.sync.applyRecall(try await s.api.recall(id)).value
        }
    }

    /// 告诉对方自己正在输入，输入框内容变化时调即可，SDK 按会话 3 秒节流。失败静默（旧服务端、断网、超频）。
    public func sendTyping(_ conversationId: Int) async throws {
        let s = try session()
        let now = Date()
        if let last = s.typingSent[conversationId], now.timeIntervalSince(last) < 3 { return }
        s.typingSent[conversationId] = now
        do {
            try await s.api.typing(conversationId)
        } catch is ImKickedOutError {
            kick(s)
        } catch {
            // 提示性的，失败不打扰。
        }
    }

    /// 一键清全部未读。
    public func markAllRead() async throws {
        try await call { s in
            _ = try await s.api.markAllRead()
            try await s.store.markAllRead()
            await emitSnapshot(s)
        }
    }

    /// 置顶 / 取消置顶。超过 50 个、或会话不在列表里（已删除）时抛 `ImApiError`。多端同步。
    public func setPinned(_ conversationId: Int, _ pinned: Bool) async throws {
        try await change { try await $0.setConversationSettings(conversationId, pinned: pinned) }
    }

    /// 开 / 关免打扰：会话自己的 `unread` 照常计数，但不计入总未读。多端同步。
    public func setMuted(_ conversationId: Int, _ muted: Bool) async throws {
        try await change { try await $0.setConversationSettings(conversationId, muted: muted) }
    }

    /// 清空本人这一侧的记录：会话留在列表原位，预览为 nil、未读为 0。对方与服务端的记录不受影响。
    /// 本设备还没发成功的消息（发送中 / 失败）不清。
    public func clearConversation(_ conversationId: Int) async throws {
        try await change { try await $0.clearConversation(conversationId) }
    }

    /// 删除会话：从列表消失，并清空本人这一侧的记录（含本设备没发成功的消息）。之后有新消息时会话会重新出现，
    /// 只能看到新消息；客服会话在坐席回复、欢迎语、转接提示、接待超时提示、评价邀请时也会这样重新出现。免打扰设置保留。
    public func deleteConversation(_ conversationId: Int) async throws {
        try await change { try await $0.deleteConversation(conversationId) }
    }

    /// 调会话设置写接口，返回的设置进同步队列应用到本地（顺带推快照）。
    private func change(_ request: (ImApi) async throws -> ImRawMap) async throws {
        try await call { s in
            await s.sync.applySettings(try await request(s.api)).value
        }
    }

    public func block(_ userId: String) async throws {
        try await call { s in try await s.api.block(userId) }
    }

    public func unblock(_ userId: String) async throws {
        try await call { s in try await s.api.unblock(userId) }
    }

    public func blocks(offset: Int? = nil, limit: Int? = nil) async throws -> (items: [ImBlockItem], hasMore: Bool) {
        try await call { s in try await s.api.blocks(offset: offset, limit: limit) }
    }

    /// 「添加朋友」查人：`q` 是对方完整的账号（user_id）或搜索号，大小写不敏感，先去掉首尾空白，不做昵称模糊搜索。
    /// 没找到返回 nil；封禁、已注销的用户与网页访客也当搜不到。
    /// 每人每分钟 20 次、每天 300 次，超出抛 `IM_RATE_LIMITED` 的 `ImApiError`。服务端 ≥ v1.30.0。
    public func searchUser(_ q: String) async throws -> ImUserSearchResult? {
        try await call { s in try await s.api.searchUser(q.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// 举报用户（接入文档 §5.16）。`reason` 取 `reportReasons` 之一；`messageIds` 是对方发的消息 id
    /// （最多 10 条，同一会话），作证据存快照；`block` 为 true 时同时拉黑。
    /// 对同一个人已有待处理的举报时返回原单（duplicated 为 true）。每人每天最多新建 20 张，超出是 IM_RATE_LIMITED。
    public func report(
        _ target: String, _ reason: String, detail: String? = nil, messageIds: [Int]? = nil, block: Bool = false
    ) async throws -> (reportId: Int, duplicated: Bool) {
        try await call { s in
            try await s.api.report(target, reason, detail: detail, messageIds: messageIds, block: block)
        }
    }

    // MARK: - 好友

    //
    // 好友只缓存在内存：冷启动为空，调过 friends() 后每次连上全量重拉一次（最多 6 个请求）。

    /// 先返回内存快照（按 userId 升序），同时在后台全量对账（结果经 `friendsChangedStream` 推出）。
    public func friends() throws -> [ImFriend] {
        let s = try session()
        s.friends.used = true
        s.friends.reconcile()
        return s.friends.snapshot()
    }

    /// 只查内存缓存。
    public func friend(_ userId: String) throws -> ImFriend? {
        try session().friends.get(userId)
    }

    /// `box`：`in` 收到的（默认）、`out` 发出的；按最近更新时间倒序。待处理超过 30 天为 expired。
    public func friendRequests(box: String = "in", cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImFriendRequest], nextCursor: String?)
    {
        try await call { s in try await s.api.friendRequests(box, cursor: cursor, limit: limit) }
    }

    /// 加好友。status 为 `friend`（已经是或直接成为好友）或 `pending`（已发申请）。
    /// 被对方拉黑 IM_BLOCKED、对方不允许加 IM_FRIEND_ADD_DENIED、每天 50 条超出 IM_RATE_LIMITED，都抛 `ImApiError`。
    ///
    /// 从个人名片点进来加好友时，把那条名片消息的 `id` 传给 `cardMessageId`（服务端 v1.32.0 起），对方的申请里会显示推荐人；
    /// 名片无效（已撤回、不是这个人的名片、不在我能看到的范围）回 `VALIDATION`，对方关了「允许通过名片添加我」回 IM_FRIEND_ADD_DENIED。
    public func addFriend(_ target: String, message: String? = nil, cardMessageId: Int? = nil) async throws
        -> (status: String, requestId: Int?)
    {
        try await call { s in
            let r = try await s.api.addFriend(target, message: message, cardMessageId: cardMessageId)
            if r.status == "friend" && s.friends.used {
                s.friends.reconcile()  // 推送会到，这里兜底
            }
            return r
        }
    }

    /// 同意申请，返回新好友。
    public func acceptFriend(_ requestId: Int) async throws -> ImFriend {
        try await call { s in
            let f = try await s.api.acceptFriend(requestId)
            await s.friends.apply("added", f).value
            return f
        }
    }

    /// 拒绝申请，不通知对方。
    public func rejectFriend(_ requestId: Int) async throws {
        try await call { s in try await s.api.rejectFriend(requestId) }
    }

    /// 删除好友，只删我这一侧（对方列表里我还在）。
    public func deleteFriend(_ target: String) async throws {
        try await call { s in
            try await s.api.deleteFriend(target)
            await s.friends.apply("removed", s.friends.get(target) ?? ImFriend(userId: target)).value
        }
    }

    /// 改备注与分组：不传不改，`remark` 传空串清空，`groupIds` 传空数组移出全部分组。
    public func setFriend(_ target: String, remark: String? = nil, groupIds: [Int]? = nil) async throws -> ImFriend {
        try await call { s in
            let f = try await s.api.setFriend(target, remark: remark, groupIds: groupIds)
            await s.friends.apply("updated", f).value
            return f
        }
    }

    public func friendGroups() async throws -> [ImFriendGroup] {
        try await call { s in try await s.api.friendGroups() }
    }

    public func createFriendGroup(_ name: String) async throws -> ImFriendGroup {
        try await call { s in try await s.api.createFriendGroup(name) }
    }

    public func updateFriendGroup(_ id: Int, name: String? = nil, sort: Int? = nil) async throws -> ImFriendGroup {
        try await call { s in try await s.api.updateFriendGroup(id, name: name, sort: sort) }
    }

    /// 删分组，好友不删；好友项里残留的这个 id 下次对账时去掉。
    public func deleteFriendGroup(_ id: Int) async throws {
        try await call { s in
            try await s.api.deleteFriendGroup(id)
            if s.friends.used { s.friends.reconcile() }
        }
    }

    /// 加好友方式：0 需要验证、1 任何人直接加、2 不允许任何人加。
    public func setFriendAddPolicy(_ policy: Int) async throws {
        if policy < 0 || policy > 2 {
            throw ImArgumentError("policy 只能是 0、1、2：\(policy)")
        }
        try await call { s in try await s.api.setFriendAddPolicy(policy) }
    }

    /// 是否允许别人通过个人名片加我（服务端 v1.32.0 起，默认允许）。当前值看 `features().addByCard`。
    public func setFriendAddByCard(_ allow: Bool) async throws {
        try await call { s in try await s.api.setFriendAddByCard(allow) }
    }

    private func onFriendPush(_ s: ImSession, _ ev: [String: JSONValue]) {
        guard live(s) else { return }
        // 推送处理不能抛出去：字段类型不对的直接忽略。
        switch ev["event"]?.stringValue {
        case "friend_request":
            if case .object(let r)? = ev["request"], let req = try? ImFriendRequest.fromServer(JSONValue.anyObject(r)) {
                friendRequest.emit(req)
            }
        case "friend_changed":
            let action: String
            switch ev["action"] {
            case nil, .null?: action = ""
            case .string(let a)?: action = a
            default: return
            }
            if case .object(let f)? = ev["friend"], let fr = try? ImFriend.fromServer(JSONValue.anyObject(f)) {
                s.friends.apply(action, fr)
            }
        case "friend_groups_changed":
            friendGroupsChanged.emit(())
        default:
            break
        }
    }

    private func friendsSnapshot(_ s: ImSession, _ list: [ImFriend]) {
        if live(s) { friendsChanged.emit(list) }
    }

    // MARK: - 群

    //
    // 群资料与成员不缓存，每次调接口。群变动走 `groupChangedStream`（本地会话的群信息已就地更新）。需要 IM 服务端 v1.25.0 及以上。

    /// 建群：`members` 不含自己，≤50。跳过的人在 skipped 里（not_found / disabled / blocked / not_friend）。
    public func createGroup(name: String? = nil, avatarUrl: String? = nil, members: [String]) async throws
        -> (group: ImGroup, skipped: [ImGroupSkipped])
    {
        try await call { s in
            let r = try await s.api.createGroup(name: name, avatarUrl: avatarUrl, members: members)
            s.sync.reconcile()
            return r
        }
    }

    /// 群资料与我的角色；已退群也能看。
    public func group(_ groupId: String) async throws -> ImGroup {
        try await call { s in try await s.api.group(groupId) }
    }

    /// 改群资料与公告（群主、管理员），只改传了的。
    public func updateGroup(
        _ groupId: String, name: String? = nil, avatarUrl: String? = nil, notice: String? = nil,
        muteAll: Bool? = nil, inviteAdminOnly: Bool? = nil
    ) async throws -> ImGroup {
        var body: [String: JSONValue] = [:]
        if let name { body["name"] = .string(name) }
        if let avatarUrl { body["avatar_url"] = .string(avatarUrl) }
        if let notice { body["notice"] = .string(notice) }
        if let muteAll { body["mute_all"] = .bool(muteAll) }
        if let inviteAdminOnly { body["invite_admin_only"] = .bool(inviteAdminOnly) }
        return try await call { s in try await s.api.updateGroup(groupId, body) }
    }

    /// 解散（群主）。
    public func dismissGroup(_ groupId: String) async throws {
        try await call { s in try await s.api.dismissGroup(groupId) }
    }

    /// 在群成员，按进群先后翻页。
    public func groupMembers(_ groupId: String, cursor: String? = nil, limit: Int? = nil) async throws
        -> (items: [ImGroupMember], nextCursor: String?)
    {
        try await call { s in try await s.api.groupMembers(groupId, cursor: cursor, limit: limit) }
    }

    /// 拉人，≤50，直接进群。超人数上限抛 `ImApiError`（`IM_GROUP_FULL`）。
    public func addGroupMembers(_ groupId: String, _ userIds: [String]) async throws
        -> (added: [String], skipped: [ImGroupSkipped])
    {
        try await call { s in try await s.api.addGroupMembers(groupId, userIds) }
    }

    /// 移出：群主能移出任何人，管理员只能移出成员。
    public func removeGroupMember(_ groupId: String, _ userId: String) async throws {
        try await call { s in try await s.api.removeGroupMember(groupId, userId) }
    }

    /// 设管理员（`role` 0 / 1，只有群主）或禁言（`muteMinutes` 0 解除，最多 43200）。
    public func setGroupMember(_ groupId: String, _ userId: String, role: Int? = nil, muteMinutes: Int? = nil)
        async throws
    {
        if let role, role != 0 && role != 1 {
            throw ImArgumentError("role 只能是 0 或 1，转让群主用 transferGroup：\(role)")
        }
        try await call { s in try await s.api.setGroupMember(groupId, userId, role: role, muteMinutes: muteMinutes) }
    }

    /// 退群；群主要先转让（只剩自己时等于解散）。
    public func quitGroup(_ groupId: String) async throws {
        try await call { s in try await s.api.quitGroup(groupId) }
    }

    /// 转让群主，原群主变成员。
    public func transferGroup(_ groupId: String, _ userId: String) async throws {
        try await call { s in try await s.api.transferGroup(groupId, userId) }
    }

    private func groupTip(_ s: ImSession, _ m: ImMessage) {
        guard live(s) else { return }
        let t = m.content
        func text(_ v: JSONValue?) -> String {
            guard let v, !v.isNull else { return "" }
            return SJ.dartString(v)
        }
        groupChanged.emit(ImGroupChange(
            conversationId: m.conversationId!,
            groupId: m.groupId ?? "",
            action: text(t["action"]),
            operator: text(t["operator"]),
            targets: (t["targets"]?.arrayValue ?? []).map(SJ.dartString),
            message: m))
    }

    // MARK: - 客服

    /// 当前客服接待状态，用于客服会话页顶部的「排队中，前面还有 N 位」状态条。
    /// 服务端不推送，建议进入客服会话、收到客服新消息时各刷新一次。站点没装客服时抛 `ImApiError`。
    ///
    /// `serviceId` 是客服主体标识（`conversation.serviceId`），不传或空串是平台客服；
    /// 其他主体需要 IM 服务端 v1.20.0，旧服务端会忽略它、给平台客服的状态。
    public func csState(serviceId: String? = nil) async throws -> ImCsState {
        try await call { s in try await s.api.csState(serviceId: serviceId) }
    }

    /// 转人工（只有平台客服支持），返回转完的状态（排队中或坐席接待中）；当前没有机器人接待时什么都不做，返回当前状态。
    /// 需要 IM 服务端 v1.12.0 及以上，旧服务端上抛 `ImApiError`。
    public func handoffCs() async throws -> ImCsState {
        try await call { s in try await s.api.csHandoff() }
    }

    /// 评价一次已结束的接待。`sessionId` 取评价邀请消息（`custom`，`content["data"]["kind"] == "imcs_rating"`）
    /// 里的 `content["data"]["session_id"]`；`rating` 为 1–5、`comment` 去首尾空白后 ≤200 字，不满足抛 `ImArgumentError`。
    /// 重复评价、评别人的或未结束的接待抛 `ImApiError`（`VALIDATION`「无法评价」），可把卡片置为已评价。
    /// 评语长度在这里先拦：服务端超长同样回 `VALIDATION`，不拦的话接入方会把没存上的评价当成已评价。
    public func rateCs(_ sessionId: Int, _ rating: Int, comment: String? = nil) async throws {
        if rating < 1 || rating > 5 {
            throw ImArgumentError("评分须为 1–5：\(rating)")
        }
        if let comment, comment.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count > 200 {
            throw ImArgumentError("评语不能超过 200 字")
        }
        try await call { s in try await s.api.csRate(sessionId, rating, comment: comment) }
    }

    /// 没有坐席在时留联系方式（只有平台客服支持），把这次排队立刻转成留言，返回单号。`ImCsState.canLeave` 为 true 时再给用户表单；
    /// 留言内容不用另填，就是用户这次在会话里说的话。
    ///
    /// `phone` 与 `email` 至少填一项，都去首尾空白：称呼 ≤50 字，电话为 5–30 位数字、`+`、`-`、空格，
    /// 邮箱 ≤120 字节；不满足抛 `ImArgumentError`，邮箱格式由服务端校验。
    ///
    /// 成功后这次排队结束（状态变 `.none`），会收到一条带单号的系统消息，请再取一次 `csState`。
    /// 已经转成留言的再调，只更新那张单的联系方式。
    ///
    /// 抛 `ImApiError`：`VALIDATION`（有坐席在、还没说过话、留言已处理完、格式不对；没装工单或没开留言时
    /// `httpStatus` 为 404），直接显示 `message`；`IM_RATE_LIMITED` 是每小时 5 次，**不要按
    /// `isTemporary` 自动重试**；其余的提示稍后再试。需要 IM 服务端 v1.13.0 及以上。
    public func leaveCs(name: String? = nil, phone: String? = nil, email: String? = nil) async throws -> String {
        let ws = CharacterSet.whitespacesAndNewlines
        let n = name?.trimmingCharacters(in: ws) ?? ""
        let p = phone?.trimmingCharacters(in: ws) ?? ""
        let e = email?.trimmingCharacters(in: ws) ?? ""
        if p.isEmpty && e.isEmpty {
            throw ImArgumentError("电话与邮箱至少填一项")
        }
        if n.unicodeScalars.count > 50 {
            throw ImArgumentError("称呼不能超过 50 字")
        }
        if !p.isEmpty && !Self.isLeavePhone(p) {
            throw ImArgumentError("电话须为 5–30 位数字、+、-、空格")
        }
        if e.utf8.count > 120 {
            throw ImArgumentError("邮箱不能超过 120 字节")
        }
        return try await call { s in try await s.api.csLeave(name: n, phone: p, email: e) }
    }

    /// `^[0-9+\- ]{5,30}$`
    private static func isLeavePhone(_ p: String) -> Bool {
        let chars = Array(p.unicodeScalars)
        guard (5...30).contains(chars.count) else { return false }
        return chars.allSatisfy { ("0"..."9").contains($0) || $0 == "+" || $0 == "-" || $0 == " " }
    }

    // MARK: - 发送
    //
    // 都在终态（sent / failed / rejected）返回，本地「发送中」消息立即经 `messageUpdatedStream` 发出。
    // **发送失败不抛**，看 `status` 与 `errorCode`（含义见 Sender.swift）。只有未登录（`ImStateError`）、
    // 参数用错（`ImArgumentError`）这类编程错误会抛。

    /// 发文本。发群消息时 `to` 传空串、`groupId` 传群号；`at` 只在群里有效（`@all` 为 @所有人，群主、管理员才能用）。
    /// 下面所有 send* 都有 `groupId`，规则相同。
    public func sendText(to: String, text: String, groupId: String? = nil, at: [String]? = nil) async throws -> ImMessage {
        try await session().sender.sendText(to, text, groupId: groupId, at: at)
    }

    /// 按本地文件发图。
    public func sendImage(to: String, fileURL: URL, groupId: String? = nil) async throws -> ImMessage {
        try await session().sender.sendImage(to, try Self.path(fileURL), groupId: groupId)
    }

    /// 按字节发图。
    public func sendImage(to: String, data: Data, filename: String = "image.jpg", groupId: String? = nil)
        async throws -> ImMessage
    {
        try await session().sender.sendImageBytes(to, data, filename: filename, groupId: groupId)
    }

    /// 按本地文件发语音，m4a（AAC）或 mp3，60 秒、2MB 以内；`duration` 为秒。录音由 App 自己做。需要 IM 服务端 v1.17.0 及以上。
    public func sendVoice(to: String, fileURL: URL, duration: TimeInterval, groupId: String? = nil)
        async throws -> ImMessage
    {
        try await session().sender.sendVoice(to, try Self.path(fileURL), duration, groupId: groupId)
    }

    /// 按字节发语音。
    public func sendVoice(
        to: String, data: Data, duration: TimeInterval, filename: String = "voice.m4a", groupId: String? = nil
    ) async throws -> ImMessage {
        try await session().sender.sendVoiceBytes(to, data, duration, filename: filename, groupId: groupId)
    }

    /// 按本地文件发文件，边读边传。`name` 缺省取路径里的文件名，扩展名要和内容对得上（可发的类型见接入文档 §5.6）。
    /// 大小上限先看 `features()` 的 `fileMaxMb`，0 = 不能发。需要 IM 服务端 v1.19.0 及以上。
    public func sendFile(to: String, fileURL: URL, name: String? = nil, groupId: String? = nil) async throws -> ImMessage {
        try await session().sender.sendFile(to, try Self.path(fileURL), name: name, groupId: groupId)
    }

    /// 按字节发文件。`name` 要带扩展名。
    public func sendFile(to: String, data: Data, name: String, groupId: String? = nil) async throws -> ImMessage {
        try await session().sender.sendFileBytes(to, data, name: name, groupId: groupId)
    }

    /// 按本地文件发视频，边读边传。只收 mp4 与 mov，发送前请转成 H.264 的 MP4。大小上限先看 `features()` 的 `videoMaxMb`。
    ///
    /// `duration` 1 秒–1 小时，`width` / `height` 1–20000，越界抛 `ImArgumentError`；`coverData` 是封面图片，由 App 自己截。
    /// 封面只在内存里：还没传上去进程就退出的，重发时不带封面。需要 IM 服务端 v1.19.0 及以上。
    public func sendVideo(
        to: String, fileURL: URL, duration: TimeInterval, width: Int, height: Int,
        coverData: Data? = nil, groupId: String? = nil
    ) async throws -> ImMessage {
        try await session().sender.sendVideo(
            to, try Self.path(fileURL), duration: duration, width: width, height: height,
            coverData: coverData, groupId: groupId)
    }

    /// 按字节发视频。
    public func sendVideo(
        to: String, data: Data, duration: TimeInterval, width: Int, height: Int,
        coverData: Data? = nil, filename: String = "video.mp4", groupId: String? = nil
    ) async throws -> ImMessage {
        try await session().sender.sendVideoBytes(
            to, data, duration: duration, width: width, height: height,
            coverData: coverData, filename: filename, groupId: groupId)
    }

    /// 发位置。
    public func sendLocation(
        to: String, lat: Double, lng: Double, name: String? = nil, address: String? = nil, groupId: String? = nil
    ) async throws -> ImMessage {
        try await session().sender.sendLocation(to, lat, lng, name: name, address: address, groupId: groupId)
    }

    /// 发个人名片（服务端 v1.32.0 起）：只能发自己或自己好友的名片，否则消息被拒（`VALIDATION`）；
    /// 名片上的人不存在或已注销为 `IM_USER_NOT_FOUND`；客服会话不支持。昵称头像由服务端补快照。群聊 `to` 传空串（同 `sendText`）。
    public func sendUserCard(to: String, userId: String, groupId: String? = nil) async throws -> ImMessage {
        try await session().sender.sendUserCard(to, userId, groupId: groupId)
    }

    /// 发自定义消息。`data` 是 JSON 对象，`desc` 用于会话预览与离线推送文字。
    public func sendCustom(to: String, data: [String: JSONValue], desc: String, groupId: String? = nil)
        async throws -> ImMessage
    {
        try await session().sender.sendCustom(to, data, desc, groupId: groupId)
    }

    /// 重发 failed 消息，沿用原 clientMsgId。传入非 failed（含 rejected）抛 `ImArgumentError`。
    public func resend(_ failed: ImMessage) async throws -> ImMessage {
        try await session().sender.resend(failed)
    }

    /// 图片可用地址：外链图原样返回；上传图链接过期（取得超过 20 小时或为空）时重拉这条消息，
    /// 更新本地并发 `messageUpdatedStream` 后返回新地址；重拉失败返回旧地址。非图片返回 nil。
    /// 未确认（发送中 / 失败）的上传图返回上传时拿到的临时链接（约 24 小时有效），按路径发的图优先用 `localPath`。
    public func imageUrl(_ message: ImMessage) async throws -> String? {
        try await session().sender.imageUrl(message)
    }

    /// 语音可用地址，规则同 `imageUrl`；非语音返回 nil。播放由 App 自己做。
    public func voiceUrl(_ message: ImMessage) async throws -> String? {
        try await session().sender.voiceUrl(message)
    }

    /// 文件下载地址（强制下载、带原文件名），规则同 `imageUrl`；非文件返回 nil。下载由 App 自己做。
    public func fileUrl(_ message: ImMessage) async throws -> String? {
        try await session().sender.fileUrl(message)
    }

    /// 视频可用地址，规则同 `imageUrl`；非视频返回 nil。播放由 App 自己做。
    public func videoUrl(_ message: ImMessage) async throws -> String? {
        try await session().sender.videoUrl(message)
    }

    /// 视频封面可用地址，规则同 `imageUrl`；非视频、没有封面返回 nil。
    public func videoCoverUrl(_ message: ImMessage) async throws -> String? {
        try await session().sender.videoCoverUrl(message)
    }

    private static func path(_ fileURL: URL) throws -> String {
        guard fileURL.isFileURL else { throw ImArgumentError("fileURL 须是本地文件地址：\(fileURL)") }
        return fileURL.path
    }

    // MARK: - 内部

    private func syncNewMessage(_ s: ImSession, _ m: ImMessage) {
        guard live(s) else { return }
        if !m.isSelf, let id = m.conversationId { stopTyping(s, id, m.from) }
        newMessage.emit(m)
    }

    private func showTyping(_ s: ImSession, _ conversationId: Int, _ from: String, _ ttl: TimeInterval) {
        guard live(s) else { return }
        s.typingTimers.removeValue(forKey: conversationId)?.task.cancel()
        typingSeq += 1
        let id = typingSeq
        let t = Task { [weak self, weak s] in
            try? await Task.sleep(nanoseconds: UInt64(max(0, ttl) * 1_000_000_000))
            if Task.isCancelled { return }
            guard let self, let s else { return }
            await self.typingExpired(s, conversationId, from, id)
        }
        s.typingTimers[conversationId] = (id, t)
        typing.emit(ImTyping(conversationId: conversationId, from: from, active: true))
    }

    private func typingExpired(_ s: ImSession, _ conversationId: Int, _ from: String, _ id: UInt64) {
        guard s.typingTimers[conversationId]?.id == id else { return }
        stopTyping(s, conversationId, from)
    }

    private func stopTyping(_ s: ImSession, _ conversationId: Int, _ from: String) {
        guard let t = s.typingTimers.removeValue(forKey: conversationId) else { return }
        t.task.cancel()
        guard live(s) else { return }
        typing.emit(ImTyping(conversationId: conversationId, from: from, active: false))
    }

    private func live(_ s: ImSession) -> Bool { current === s }

    private func session() throws -> ImSession {
        guard let s = current else { throw ImStateError.notLoggedIn }
        return s
    }

    private func updated(_ s: ImSession, _ m: ImMessage) {
        if live(s) { messageUpdated.emit(m) }
    }

    /// 不等结果的内部任务，登记起来给 `idle()` 等。
    private func spawn(_ op: @escaping @Sendable () async -> Void) {
        spawnSeq += 1
        let id = spawnSeq
        spawned[id] = Task { [self] in
            await op()
            spawned[id] = nil
        }
    }

    /// HTTP 调用统一入口：换令牌时 provider 抛 `ImKickedOutError` 先走 `kickedOutStream` 再上抛。
    private func call<T>(_ f: (ImSession) async throws -> T) async throws -> T {
        let s = try session()
        do {
            return try await f(s)
        } catch let e as ImKickedOutError {
            kick(s)
            throw e
        }
    }

    private func setState(_ st: ImConnectionState) {
        if state == st { return }
        state = st
        connection.emit(st)
    }

    /// 期间登出了就什么都不发。
    private func emitSnapshot(_ s: ImSession, forceTotal: Bool = false) async {
        guard live(s), let list = try? await s.store.listConversations(),
              live(s), let total = try? await s.store.totalUnread(), live(s)
        else { return }
        conversationsChanged.emit(list)
        if forceTotal || total != totalUnreadValue {
            totalUnreadValue = total
            totalUnreadChanged.emit(total)
        }
    }

    private func connect(_ s: ImSession) async {
        guard live(s), !s.background else { return }
        setState(.connecting)
        let token: String
        do {
            token = try await s.tokens.current()
        } catch is ImKickedOutError {
            kick(s)
            return
        } catch {
            if live(s) { setState(.disconnected) }
            return
        }
        guard live(s), !s.kicked else { return }
        if s.background {
            setState(.disconnected)
            return
        }
        let rt: any ImRealtime
        if let existing = s.rt {
            rt = existing
            rt.setToken(token)
        } else {
            let factory = config.realtimeFactory ?? CentrifugeRealtime.factory
            rt = factory(imWebSocketURL(config.baseURL), token)
            s.rt = rt
            // 先取事件流再连，连上的事件不会漏。
            let events = rt.events
            s.rtTask = Task { [weak self, weak s] in
                for await e in events {
                    guard let self, let s else { return }
                    await self.onRealtime(s, e)
                }
            }
        }
        s.rtToken = token
        do {
            try await rt.connect()
        } catch {
            if live(s) { setState(.disconnected) }
        }
    }

    private func onRealtime(_ s: ImSession, _ e: ImRealtimeEvent) async {
        guard live(s), !s.kicked else { return }
        switch e {
        case .connecting:
            setState(.connecting)
        case .connected:
            s.authRetries = 0
            setState(.connected)
            s.sync.reconcile()
            if s.friends.used { s.friends.reconcile() }
            if !s.pushRegistered && pushDevice != nil, let t = registerPush(s) {
                spawn { _ = try? await t.value }
            }
        case .disconnected(let code, _):
            if code == 3503 {
                kick(s)
            } else if code == 3500 {
                spawn { [self] in await reauth(s) }
            } else {
                setState(.disconnected)
            }
        case .publication(let data):
            await s.sync.handlePush(data)
        }
    }

    /// 3500：换令牌（单次）后 setToken + connect。3500 不触发 centrifuge 的 tokenGetter，要手动做。
    private func reauth(_ s: ImSession) async {
        if s.authRetries >= Self.maxAuthRetries {
            // 缓存里还是刚被拒的令牌，丢掉它：否则再调 login 时 connect 会拿它连、又收 3500，
            // 永远不再调 provider。别的请求已换过新令牌时缓存不等于 rtToken，保留。
            if let rtToken = s.rtToken, await s.tokens.cached?.token == rtToken {
                await s.tokens.clear()
            }
            setState(.disconnected)
            return
        }
        s.authRetries += 1
        setState(.connecting)
        do {
            let t = try await s.tokens.refresh(stale: s.rtToken)
            guard live(s), !s.kicked, let rt = s.rt else { return }
            if s.background {
                setState(.disconnected)
                return
            }
            s.rtToken = t
            rt.setToken(t)
            try await rt.connect()
        } catch is ImKickedOutError {
            kick(s)
        } catch {
            if live(s) { setState(.disconnected) }
        }
    }

    /// 被封 / 被踢：停止重连，不再调 provider，发 `kickedOutStream`。本地库保持打开，等 App 调 `logout`。
    private func kick(_ s: ImSession) {
        guard live(s), !s.kicked else { return }
        s.kicked = true
        setState(.disconnected)
        kickedOut.emit(())
        if let rt = s.rt { spawn { await rt.disconnect() } }
    }
}

/// guokit IM iOS 客户端 SDK 的版本号，与仓库 tag 一致。
public enum GuokitIMInfo {
    public static let version = "0.31.0"
}
