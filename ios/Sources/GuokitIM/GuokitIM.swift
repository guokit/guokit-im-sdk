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

    // TODO(片 9)：好友簿 `friends`、推送登记标记 `pushRegistered`。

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
        self.config = config
        store = config.store ?? createDefaultStore()
        client = config.httpClient ?? URLSession(configuration: .ephemeral)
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

    // TODO(片 9)：推送设备 `_pushDevice`、未解绑记录 `_pending` / `_pendingLoaded`、在途解绑 `_unbinding`、
    // 补发解绑用的 `_detachedApi`（不挂在任何一次登录上）。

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

    /// 内部任务与同步队列都排空时返回（测试用，对应 Dart 的 `idle`）。
    func idle() async {
        while true {
            for t in Array(spawned.values) { await t.value }
            await current?.sync.idle()
            if spawned.isEmpty { return }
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
            }
            // TODO(片 9)：onFriendPush 交给好友簿与 friendRequest / friendGroupsChanged；
            // onGroupTip 发 groupChanged（ImGroupChange：action / operator / targets 取自 content）。
        )
        let sync = s.sync!
        // TODO(片 9)：好友簿 FriendBook（onFriends → friendsChanged、onConversations → 快照、onKickedOut → kick）。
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
            // TODO(片 9)：unbindPush 为 true 时 `_unbindOnLogout(s)`（同步取缓存令牌另发解绑、不等待）。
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
        // TODO(片 9)：s.friends.close()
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

    // TODO(片 9)：registerPushDevice(deviceId:platform:appVersion:)、unregisterPushDevice()、
    // _registerPush / _unbindOnLogout / _flushPendingUnbind / _sendPendingUnbind。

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
    public func messages(_ conversationId: Int, before: ImMessage? = nil, limit: Int = 30) async throws -> [ImMessage] {
        try await call { s in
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

    // TODO(片 9)：block / unblock / blocks、report / reportReasons。

    // MARK: - 好友

    // TODO(片 9)：friends() / friend(_:) / friendRequests / addFriend / acceptFriend / rejectFriend / deleteFriend /
    // setFriend / friendGroups / createFriendGroup / updateFriendGroup / deleteFriendGroup / setFriendAddPolicy、_onFriendPush。

    // MARK: - 群

    // TODO(片 9)：createGroup / group / updateGroup / dismissGroup / groupMembers / addGroupMembers / removeGroupMember /
    // setGroupMember / quitGroup / transferGroup。

    // MARK: - 客服

    // TODO(片 9)：csState / handoffCs / rateCs / leaveCs。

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
            // TODO(片 9)：好友簿用过时对账；有推送设备且本次登录还没登记时登记。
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
    public static let version = "0.21.0"
}
