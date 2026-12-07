// 对应 Dart：flutter/lib/src/guokit_im.dart；iOS：GuokitIM.swift
//
// 门面 `GuokitIM`：组装 HTTP、令牌、存储、长连接与同步，对外只暴露 `suspend` 与 `SharedFlow`。
//
// 与 Dart 的不可直译处（对外行为一致，做法同 iOS 处不再逐条重复）：
// - Dart 单线程事件循环 / Swift actor 改成一个串行调度器 `Dispatchers.Default.limitedParallelism(1)`：
//   门面状态只在它上面读写，各公开方法先 `withContext(serial)` 再动状态，挂起点之间不会被别的调用插进来（与 actor 的可重入语义相同）。
//   Dart「同步执行到第一个 await」的那一段，就是 `withContext(serial)` 块里第一个挂起点之前的那一段：
//   登录 / 登出的同步前缀（`gen` 自增、整套作废、排进开库关库队列）照样在调用当下完成。
//   内部的 `startLogin` / `startLogout` 只做同步前缀并返回 `Deferred`，`login` / `logout` 等它；测试用它们模拟 Dart 的 `unawaited(...)`。
// - Dart 的 `StreamController.broadcast()` 改成 `MutableSharedFlow(replay = 0, extraBufferCapacity = Int.MAX_VALUE)`，对外只暴露 `SharedFlow`：
//   多处收集互不影响、不回放历史；跨登录复用，`logout` 不关。**SharedFlow 不能结束**：`dispose` 之后不再发任何事件，
//   收集方应随自身作用域（`lifecycleScope`、`viewModelScope` 等）取消。
//   与 Dart / iOS 一样是无界缓冲：发事件处一律 `tryEmit`，从不挂起、不丢事件，门面不会被慢收集方卡住（也就不会与之互等死锁）；
//   代价是慢收集方积压的事件占内存。上传进度在 OkHttp 线程上回调，同样直接 `tryEmit`。
// - Dart 的 `onXxx` 改名 `xxxFlow`（spec §3），`onKickedOut` / `onFriendGroupsChanged` 的元素是 `Unit`。
// - Dart 的 `_serial` Future 链改成 `Deferred` 链（`serialOp`），任务跑在门面作用域里（即串行调度器上）。
// - Dart 的 `Timer`（正在输入自动收起）改成 `delay` 的协程，每个计时器带序号，到点时核一次没被换掉。
// - Dart 的 `unawaited(...)` 改成登记在门面上的协程（`spawn`），测试用 `idle()` 等它们与同步队列一起排空。
// - 长连接事件：一个协程 `collect` 逐条处理（以 `CoroutineStart.UNDISPATCHED` 启动，先登记再 `connect()`，连上的事件不漏），
//   推送按序 `sync.handlePush`（它只入队就返回），入队顺序即推送顺序。3500 换令牌照 Dart 另起协程、不挡后续事件。
// - 上传进度回调不进串行调度器；会话存活检查改用会话自带的 `@Volatile closed`（与 `_live` 等价）。
// - 前后台：Dart 的 `WidgetsBindingObserver` 改成 `Application.registerActivityLifecycleCallbacks` 数已 start 的 Activity
//   （见 [ImForegroundTracker]）：全部 stop 视为 `paused`，从无到有视为 `resumed`；转屏（`isChangingConfigurations`）不算。
//   登录时照 Dart 读一次当前前后台（`ActivityManager.getMyMemoryState`，读不到按前台），在后台登录不连接，等回前台再连。
// - Dart `login` 只有开库失败会抛、`logout` 收尾失败会抛；这里口径相同。`dispose` 不抛（同 iOS）。
// - Dart 的 `StateError` / `ArgumentError` 改成 `ImStateError` / `ImArgumentError`。
// - 带文件的发送：路径版收 `java.io.File`，字节版收 `ByteArray`（同名重载，Dart 是 `xxx` / `xxxBytes`）；时长 `Double` 秒（同 iOS）。
// - Dart 返回 record 的方法改成公开的 data class（`ImBlockPage`、`ImFriendRequestPage` 等，见 Models.kt 末尾），字段名同 Dart。
// - Dart 同步的 `friends()` / `friend()` 这里也是普通函数（好友缓存自带锁）；`setFriendAddPolicy` / `setGroupMember` / `rateCs` / `leaveCs`
//   的参数校验在发请求、核登录之前，抛 `ImArgumentError`。
// - 登出解绑推送：在登出的同步前缀里同步读 `tokens.cached` 取令牌、另起协程解绑，不插挂起点（同 Dart）。
// - 「未解绑记录」文件的目录可注入（内部构造，测试用），默认 `context.filesDir`，见 Push.kt。
// - 协程取消（`CancellationException`）一律原样上抛，不当作业务失败。
package io.github.guokit.im

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Context
import android.os.Bundle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineExceptionHandler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.OkHttpClient
import java.io.File
import java.util.Collections
import java.util.IdentityHashMap
import java.util.concurrent.ConcurrentHashMap

/** SDK 版本号，与仓库 tag 一致。 */
public object GuokitIMInfo {
    public const val VERSION: String = "0.31.0"
}

/**
 * SDK 配置。
 *
 * @param context 任意 Context，内部只留 `applicationContext`（默认库路径、前后台监听要用）。
 * @param baseUrl IM 服务地址，如 `https://im.example.com`。长连接地址由它推导（https → wss）。
 * @param tokenProvider 向自家后端取 IM 令牌。用户已封禁 / 已登出时抛 [ImKickedOutError]（spec §3.6）。
 * @param store 本地存储；默认用 SQLite（`context.getDatabasePath("guokit_im_<userId>.db")`）。
 * @param disconnectInBackground App 切到后台时断开长连接、回前台重连并对账。默认开：连接还活着时服务端按在线算，
 *   既不发离线推送、用户也看不到消息（接入文档 §5.20）。
 * @param httpClient HTTP 客户端（测试注入），默认新建，`dispose` 时关闭；注入的由调用方管理。长连接默认也共用它。
 * @param realtimeFactory 长连接实现（测试注入），默认 centrifuge（与 REST 共用 [httpClient]）。
 */
public class ImConfig(
    context: Context,
    public val baseUrl: String,
    public val tokenProvider: ImTokenProvider,
    public val store: ImStore? = null,
    public val disconnectInBackground: Boolean = true,
    public val httpClient: OkHttpClient? = null,
    public val realtimeFactory: ImRealtimeFactory? = null,
) {
    /** 构造时传入的 Context 的 `applicationContext`。 */
    public val context: Context = context.applicationContext ?: context
}

/** 前后台状态，只认这两个（对应 Dart 的 `AppLifecycleState.paused` / `resumed`）。 */
internal enum class ImLifecycleState { PAUSED, RESUMED }

/**
 * 数已 start 的 Activity：从无到有报 `true`（回前台），全部 stop 报 `false`（进后台）。
 *
 * 用集合而不是计数：登录时已经 start 的 Activity 没登记过，它 stop 时集合若为空照样算进后台，
 * 不为空（已切到别的 Activity）就不算。转屏重建时旧实例 stop 带 `isChangingConfigurations`，不算进后台。
 * 回调在主线程上，`onChange` 只做投递。
 */
internal class ImForegroundTracker(private val onChange: (Boolean) -> Unit) : Application.ActivityLifecycleCallbacks {
    private val started: MutableSet<Activity> = Collections.newSetFromMap(IdentityHashMap())

    override fun onActivityStarted(activity: Activity) {
        val became = synchronized(started) { started.add(activity) && started.size == 1 }
        if (became) onChange(true)
    }

    override fun onActivityStopped(activity: Activity) {
        val empty = synchronized(started) {
            started.remove(activity)
            started.isEmpty()
        }
        if (empty && !activity.isChangingConfigurations) onChange(false)
    }

    override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
    override fun onActivityResumed(activity: Activity) {}
    override fun onActivityPaused(activity: Activity) {}
    override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
    override fun onActivityDestroyed(activity: Activity) {}
}

/**
 * 一次登录的全部状态，登出整套作废：换号后旧账号的在途请求、回调都落不到新账号上。
 *
 * 可变字段只在门面的串行调度器上读写；[closed] 例外（@Volatile），给不进串行调度器的上传进度回调用。
 */
internal class ImSession(
    val me: String,
    val store: SessionStore,
    val tokens: TokenManager,
    val api: ImApi,
) {
    lateinit var sync: ImSync
    lateinit var sender: ImSender
    lateinit var friends: FriendBook
    var rt: ImRealtime? = null
    var rtJob: Job? = null
    var rtToken: String? = null
    var kicked = false

    /** 本次登录已登记过推送设备（每次登录连上后登记一次，失败下次连上再试）。 */
    var pushRegistered = false

    /** App 在后台：在途的连接、换令牌回来后都不再连。 */
    var background = false
    var lifecycleCallbacks: ImForegroundTracker? = null
    var lifecycleJob: Job? = null

    /** 连续 3500 换令牌重连的次数，连上后清零；到上限就停（防止 provider 一直给坏令牌时死循环）。 */
    var authRetries = 0

    /** 正在输入的会话 → 到期计时器（带序号，到点时核一次没被换掉）。 */
    val typingTimers = HashMap<Long, Pair<Long, Job>>()

    /** 会话 → 上次告诉对方「正在输入」的时刻（`System.nanoTime()`），按 3 秒节流。 */
    val typingSent = HashMap<Long, Long>()

    /** 本次登录已用标已读上报到的 seq。不能只看 readSeq：一键清未读会把它推满，之后打开聊天若不再上报，对方就永远看不到「已读」。 */
    val reportedRead = HashMap<Long, Long>()

    /** 已登出（整套作废）。门面的 `current === s` 与 `!s.closed` 等价。 */
    @Volatile
    var closed = false
}

/**
 * guokit IM 客户端门面。方法名与 Flutter `GuokitIm`、iOS `GuokitIM` 一一对应。
 *
 * 所有 `suspend` 方法可在任意线程调用，内部自己切调度器。事件流见各 `xxxFlow`：
 * 类型是 `SharedFlow`（多处收集互不影响，不回放历史），跨登录复用；`dispose` 之后不再发，但 `SharedFlow` 不会结束，
 * 收集方应随自身作用域（`lifecycleScope`、`viewModelScope` 等）取消。
 * 缓冲无界（与 Flutter / iOS 一致）：发事件从不等收集方、也不丢，收集方处理得慢时积压的事件会占内存，收集里别做耗时操作。
 */
public class GuokitIM internal constructor(
    public val config: ImConfig,
    /** 「未解绑记录」放在哪个目录（测试注入临时目录）。 */
    pushPendingDirectory: () -> File,
) {
    public constructor(config: ImConfig) : this(config, { config.context.filesDir })

    private companion object {
        const val MAX_AUTH_RETRIES = 2
        const val TYPING_THROTTLE_NS = 3_000_000_000L

        /** `^[0-9+\- ]{5,30}$` */
        val LEAVE_PHONE = Regex("^[0-9+\\- ]{5,30}$")
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    private val serial = Dispatchers.Default.limitedParallelism(1)

    /** 门面自己的作用域：内部协程都跑在串行调度器上，`dispose` 时取消。内部协程不该抛，兜底吞掉免得崩进程。 */
    private val scope = CoroutineScope(SupervisorJob() + serial + CoroutineExceptionHandler { _, _ -> })

    private val store: ImStore = config.store ?: createDefaultStore(config.context)

    /** 各次登录的接口层与长连接共用。 */
    private val client: OkHttpClient = config.httpClient ?: OkHttpClient()

    private val newMessage = MutableSharedFlow<ImMessage>(extraBufferCapacity = Int.MAX_VALUE)
    private val messageUpdated = MutableSharedFlow<ImMessage>(extraBufferCapacity = Int.MAX_VALUE)
    private val conversationsChanged = MutableSharedFlow<List<ImConversation>>(extraBufferCapacity = Int.MAX_VALUE)
    private val totalUnreadChanged = MutableSharedFlow<Long>(extraBufferCapacity = Int.MAX_VALUE)
    private val connection = MutableSharedFlow<ImConnectionState>(extraBufferCapacity = Int.MAX_VALUE)
    private val kickedOut = MutableSharedFlow<Unit>(extraBufferCapacity = Int.MAX_VALUE)
    private val typing = MutableSharedFlow<ImTyping>(extraBufferCapacity = Int.MAX_VALUE)
    private val sendProgress = MutableSharedFlow<ImSendProgress>(extraBufferCapacity = Int.MAX_VALUE)
    private val friendRequest = MutableSharedFlow<ImFriendRequest>(extraBufferCapacity = Int.MAX_VALUE)
    private val friendsChanged = MutableSharedFlow<List<ImFriend>>(extraBufferCapacity = Int.MAX_VALUE)
    private val friendGroupsChanged = MutableSharedFlow<Unit>(extraBufferCapacity = Int.MAX_VALUE)
    private val groupChanged = MutableSharedFlow<ImGroupChange>(extraBufferCapacity = Int.MAX_VALUE)

    @Volatile
    private var current: ImSession? = null

    @Volatile
    private var totalUnreadValue = 0L

    @Volatile
    private var state = ImConnectionState.DISCONNECTED

    /** `dispose` 之后为 true：不再发任何事件、不能再登录。 */
    @Volatile
    private var disposed = false
    private val disposeStarted = java.util.concurrent.atomic.AtomicBoolean(false)

    /** 同一用户的登录还没完成时，再调 login 共用它。 */
    private var loggingIn: Pair<Long, Deferred<Unit>>? = null
    private var loggingUser: String? = null
    private var loginSeq = 0L

    /** 每次登录、登出自增，用来认出「我已被更新的一次取代」。 */
    private var gen = 0

    /** 开库、关库的串行队列，见 [serialOp]。 */
    private var storeOps: Job? = null

    /** 正在登出（或登出收尾失败）的用户。 */
    private var closing: String? = null

    /** 不等结果的内部协程（对应 Dart 的 `unawaited`），[idle] 等它们排空。完成时在任意线程移除，所以用并发表。 */
    private val spawned = ConcurrentHashMap<Long, Job>()
    private var spawnSeq = 0L
    private var typingSeq = 0L

    /** 推送设备，登出后仍保留：下次登录连上后自动登记。 */
    private var pushDevice: ImPushDevice? = null

    /** 登出时没解绑掉的设备（内存一份，另落盘一份）。 */
    private var pending: PendingUnbind? = null
    private var pendingLoaded = false
    private val pushPending = PushPendingFile(pushPendingDirectory)

    /** 登出时发出的解绑还没回来：下次登记前要等它，否则同一账号重登时它晚到会删掉刚登记的设备。 */
    private var unbinding: Pair<Long, Job>? = null
    private var unbindSeq = 0L

    /** 补发解绑用的接口层：不挂在任何一次登录上，登出时不作废。 */
    private val detachedApi = ImApi(config.baseUrl, TokenManager({ throw ImStateError("补发解绑不换令牌") }), client)

    // MARK: - 状态与事件

    /** 当前登录用户，未登录为 null。 */
    public val currentUserId: String? get() = current?.me

    /** 当前总未读（各非免打扰会话 `unread` 之和，群变动消息不计）。 */
    public val totalUnread: Long get() = totalUnreadValue

    public val connectionState: ImConnectionState get() = state

    /** 新入库的消息：别人发来的，以及本人在其他设备发出的。本设备发出的、已撤回的不走这里。 */
    public val newMessageFlow: SharedFlow<ImMessage> = newMessage.asSharedFlow()

    /**
     * 本地消息变化：发送中 → 成功 / 失败 / 被拒收；图片、语音、文件、视频换新链接；
     * 变成已撤回（`isRecalled`，不分本人与对方，App 在这里清掉已下载的附件）。
     */
    public val messageUpdatedFlow: SharedFlow<ImMessage> = messageUpdated.asSharedFlow()

    /** 会话列表快照：置顶会话在前（按置顶时间倒序），其余按最后消息时间倒序。 */
    public val conversationsChangedFlow: SharedFlow<List<ImConversation>> = conversationsChanged.asSharedFlow()

    /** 总未读；登录时先推一次初始值，之后变化才推。 */
    public val totalUnreadFlow: SharedFlow<Long> = totalUnreadChanged.asSharedFlow()

    public val connectionFlow: SharedFlow<ImConnectionState> = connection.asSharedFlow()

    /** 被封禁或踢下线。SDK 已停止重连，App 应走登出。 */
    public val kickedOutFlow: SharedFlow<Unit> = kickedOut.asSharedFlow()

    /** 对方「正在输入」的变化；约 6 秒没有新的、或收到他的消息时自动收起。 */
    public val typingFlow: SharedFlow<ImTyping> = typing.asSharedFlow()

    /**
     * 图片、语音、文件、视频的上传进度（不含视频封面），只报正在传的；结果看 [messageUpdatedFlow]。换令牌重传时从头计。
     */
    public val sendProgressFlow: SharedFlow<ImSendProgress> = sendProgress.asSharedFlow()

    /** 有人向我发了好友申请。 */
    public val friendRequestFlow: SharedFlow<ImFriendRequest> = friendRequest.asSharedFlow()

    /** 好友快照（按 userId 升序）：推送、本设备操作、对账后都会发。 */
    public val friendsChangedFlow: SharedFlow<List<ImFriend>> = friendsChanged.asSharedFlow()

    /** 分组有增删改，请重拉好友分组。 */
    public val friendGroupsChangedFlow: SharedFlow<Unit> = friendGroupsChanged.asSharedFlow()

    /** 收到群变动消息（`group_tip`）：本地会话的群信息已就地更新，群资料、成员页按需重拉。 */
    public val groupChangedFlow: SharedFlow<ImGroupChange> = groupChanged.asSharedFlow()

    /** 内部协程、在途解绑、同步队列与好友队列都排空时返回（测试用，对应 Dart 的 `idle`）。 */
    internal suspend fun idle() {
        while (true) {
            spawned.values.toList().joinAll()
            val (unb, s) = withContext(serial) { unbinding?.second to current }
            unb?.join()
            s?.sync?.idle()
            s?.friends?.idle()
            if (spawned.isEmpty() && withContext(serial) { unbinding } == null) return
        }
    }

    // MARK: - 登录 / 登出

    /**
     * 打开该用户本地库 → 推一次本地快照与总未读初始值 → 取令牌 → 连接；连上后自动对账。
     *
     * 不等对账完成就返回。取令牌失败不抛：provider 抛 [ImKickedOutError] 走 [kickedOutFlow]，
     * 抛其他错误报 `DISCONNECTED`；本地数据照常可读。只有开库失败会抛，状态保持未登录。
     * 已登录同一用户且已断开时再调一次即重连。同一用户的登录还没完成时再调，共用同一次。
     */
    public suspend fun login(userId: String) {
        startLogin(userId).await()
    }

    /** `login` 的同步前缀：进串行调度器当下就核会话、自增 gen、作废旧会话，其余放进返回的 `Deferred`。 */
    internal suspend fun startLogin(userId: String): Deferred<Unit> = withContext(serial) {
        if (disposed) throw ImStateError("GuokitIM 已 dispose")
        loggingIn?.let { if (loggingUser == userId) return@withContext it.second }
        val id = ++loginSeq
        val body = beginLogin(userId)
        val t = scope.async {
            try {
                body.await()
            } finally {
                if (loggingIn?.first == id) loggingIn = null
            }
        }
        loggingUser = userId
        loggingIn = id to t
        t
    }

    private fun beginLogin(userId: String): Deferred<Unit> {
        val cur = current
        if (cur != null && cur.me == userId && !cur.kicked) {
            if (state == ImConnectionState.DISCONNECTED) {
                cur.authRetries = 0 // App 主动重连，3500 重试次数重新算
                return scope.async { connect(cur) }
            }
            return CompletableDeferred(Unit)
        }
        val g = ++gen
        val closed = cur?.let { close(it, clearCache = false) }
        return scope.async {
            closed?.await()
            // 打开失败直接抛，状态保持未登录。开库前后各核一次：被更新的登录 / 登出取代的不再继续。
            val s = serialOp<ImSession?> {
                if (g != gen) return@serialOp null
                store.open(userId)
                if (g != gen) {
                    store.close()
                    return@serialOp null
                }
                val s = newSession(userId)
                current = s
                s
            }.await() ?: return@async
            emitSnapshot(s, forceTotal = true)
            connect(s)
        }
    }

    private fun newSession(me: String): ImSession {
        val tokens = TokenManager(config.tokenProvider)
        val s = ImSession(
            me = me,
            store = SessionStore(store),
            tokens = tokens,
            api = ImApi(config.baseUrl, tokens, client),
        )
        // 下面的回调都先核会话：登出后不再发事件。
        val sync = ImSync(
            api = s.api,
            store = s.store,
            me = me,
            onNewMessage = { m -> withContext(serial) { syncNewMessage(s, m) } },
            onMessageUpdated = { m -> withContext(serial) { updated(s, m) } },
            onChanged = { withContext(serial) { emitSnapshot(s) } },
            onError = { e -> if (e is ImKickedOutError) withContext(serial) { kick(s) } },
            onTyping = { id, from, ttl -> withContext(serial) { showTyping(s, id, from, ttl) } },
            onFriendPush = { ev -> withContext(serial) { onFriendPush(s, ev) } },
            onGroupTip = { m -> withContext(serial) { groupTip(s, m) } },
            scope = scope,
        )
        s.sync = sync
        s.friends = FriendBook(
            api = s.api,
            store = s.store,
            onFriends = { list -> withContext(serial) { if (live(s)) publish(friendsChanged, list) } },
            onConversations = { withContext(serial) { emitSnapshot(s) } },
            onKickedOut = { withContext(serial) { kick(s) } },
            scope = scope,
        )
        s.sender = ImSender(
            api = s.api,
            store = s.store,
            ingest = { id, raw -> sync.ingest(id, raw, notify = false) },
            me = me,
            onUpdated = { m -> withContext(serial) { updated(s, m) } },
            onSnapshot = { withContext(serial) { emitSnapshot(s) } },
            onKickedOut = { withContext(serial) { kick(s) } },
            onProgress = { p -> if (!s.closed && !disposed) sendProgress.tryEmit(p) },
        )
        watchLifecycle(s)
        return s
    }

    /**
     * 断开、清令牌、关闭本地库。[clearCache] 为 true 时删除该用户本地库。
     * 还没返回的调用抛 [ImStateError]，还在发的消息以 failed / `UNKNOWN` 完成、不发事件。
     *
     * 还没完成的 `login` 一并取消，那次调用正常返回但不会登录上。
     */
    public suspend fun logout(clearCache: Boolean = false) {
        startLogout(clearCache).await()
    }

    /** `logout` 的同步前缀，其余放进返回的 `Deferred`。 */
    internal suspend fun startLogout(clearCache: Boolean = false): Deferred<Unit> =
        withContext(serial) { doLogout(clearCache, unbindPush = true) }

    private fun doLogout(clearCache: Boolean, unbindPush: Boolean): Deferred<Unit> {
        gen++
        loggingIn = null
        current?.let {
            if (unbindPush) unbindOnLogout(it)
            return close(it, clearCache)
        }
        // 上一次登出还在收尾（或收尾失败）：等它，要清缓存的接着清。
        val left = closing
        if (!clearCache || left == null) return serialOp {}
        return serialOp {
            store.deleteAll(left)
            if (closing == left) closing = null
        }
    }

    /** 先整套作废（同步），再排队断连接、关库。 */
    private fun close(s: ImSession, clearCache: Boolean): Deferred<Unit> {
        current = null
        s.closed = true
        closing = s.me
        unwatchLifecycle(s)
        s.sync.close()
        s.friends.close()
        s.api.invalidate()
        s.store.invalidate()
        s.tokens.clear()
        for (t in s.typingTimers.values) t.second.cancel()
        s.typingTimers.clear()
        return serialOp {
            var failure: Exception? = null
            try {
                closeRealtime(s)
                if (clearCache) store.deleteAll(s.me) else store.close()
                if (closing == s.me) closing = null
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                failure = e
            }
            if (totalUnreadValue != 0L) {
                totalUnreadValue = 0
                publish(totalUnreadChanged, 0L)
            }
            setState(ImConnectionState.DISCONNECTED)
            if (failure != null) throw failure
        }
    }

    /** 开库、关库、删库一个接一个：并发会把别的账号刚打开的库关掉或换掉。调用方在串行调度器上。 */
    private fun <T> serialOp(f: suspend () -> T): Deferred<T> {
        val prev = storeOps
        val t = scope.async {
            prev?.join() // 前一个失败也照样往下走（join 不抛）
            f()
        }
        storeOps = t
        return t
    }

    private suspend fun closeRealtime(s: ImSession) {
        val rt = s.rt
        s.rt = null
        s.rtJob?.cancel()
        s.rtJob = null
        rt?.close()
    }

    /** 登出并关闭 HTTP 客户端，之后不能再用，各事件流不再发。不解绑推送设备：销毁实例不等于用户登出。 */
    public suspend fun dispose() {
        // 重复调用直接返回（同 iOS）：门面作用域已取消，再走一遍会抛 CancellationException。
        if (!disposeStarted.compareAndSet(false, true)) return
        try {
            withContext(serial) { doLogout(clearCache = false, unbindPush = false) }.await()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // 收尾失败也照样销毁（同 iOS）。
        }
        withContext(serial) { disposed = true }
        if (config.httpClient == null) {
            client.dispatcher.executorService.shutdown()
            client.connectionPool.evictAll()
        }
        scope.cancel()
    }

    // MARK: - 离线推送

    /**
     * 把阿里云推送的 deviceId 交给 SDK（接入文档 §5.20）。SDK 记住它，在每次登录连上后自动登记、
     * `logout` 时自动解绑；没登录时只记不发。[platform] 为 `android` 或 `ios`。
     *
     * 已登录且已连上时立刻登记，接口失败照常抛出（下次连上会自动重试）。
     */
    public suspend fun registerPushDevice(deviceId: String, platform: String, appVersion: String? = null) {
        val id = deviceId.trim()
        if (id.isEmpty() || id.length > 128) throw ImArgumentError("deviceId 必填，最长 128：$deviceId")
        if (platform != "android" && platform != "ios") throw ImArgumentError("platform 只能是 android 或 ios：$platform")
        val t = withContext(serial) {
            pushDevice = ImPushDevice(id, platform, appVersion)
            val s = current
            if (s == null || s.kicked || state != ImConnectionState.CONNECTED) null else registerPush(s, rethrowErrors = true)
        }
        t?.await()
    }

    /** 解绑并忘掉推送设备（用户在 App 里关掉通知时用）。登出不用调，`logout` 会自动解绑。 */
    public suspend fun unregisterPushDevice(): Unit = withContext(serial) {
        val dev = pushDevice
        pushDevice = null
        val s = current
        if (dev == null || s == null || s.kicked) return@withContext
        s.pushRegistered = false
        call { it.api.unregisterDevice(dev.deviceId) }
    }

    /** 同步前缀（核设备与会话、置 `pushRegistered`）在调用当下完成，其余放进返回的 `Deferred`；没得登记返回 null。 */
    private fun registerPush(s: ImSession, rethrowErrors: Boolean = false): Deferred<Unit>? {
        val dev = pushDevice ?: return null
        if (!live(s) || s.kicked) return null
        s.pushRegistered = true
        return scope.async {
            try {
                // 先补上次登出没解绑掉的：顺序不能反，同一账号重登后再拿旧令牌去删会删掉刚登记的设备。
                flushPendingUnbind()
                if (!live(s) || s.kicked || pushDevice !== dev) return@async
                s.api.registerDevice(dev.platform, dev.deviceId, dev.appVersion)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (live(s)) s.pushRegistered = false
                if (e is ImKickedOutError) kick(s)
                if (rethrowErrors) throw e
            }
        }
    }

    /**
     * 登出时解绑：同步取缓存的令牌另发一个请求，**不等待**——中间插挂起点，A 登出途中 B 登入
     * 会把 B 的会话一起关掉。被踢的跳过（服务端已删设备），没取到过令牌的发不了。
     */
    private fun unbindOnLogout(s: ImSession) {
        val dev = pushDevice ?: return
        if (s.kicked) return
        val token = s.tokens.cached?.token
        if (token.isNullOrEmpty()) return
        val p = PendingUnbind(dev.deviceId, token)
        pending = p
        pendingLoaded = true
        val prev = unbinding?.second
        val id = ++unbindSeq
        val t = scope.launch {
            prev?.join()
            pushPending.write(p)
            sendPendingUnbind(p)
            if (unbinding?.first == id) unbinding = null
        }
        unbinding = id to t
    }

    /** 等在途的登出解绑，再补发还记着的那条。 */
    private suspend fun flushPendingUnbind() {
        unbinding?.second?.join()
        if (!pendingLoaded) {
            pendingLoaded = true
            if (pending == null) pending = pushPending.read()
        }
        pending?.let { sendPendingUnbind(it) }
    }

    /** 发一次解绑。成功或旧令牌已失效（401）就删记录；断网、超时、服务端出错留着下次再补。 */
    private suspend fun sendPendingUnbind(p: PendingUnbind) {
        var done = false
        try {
            detachedApi.unregisterDeviceWith(p.token, p.deviceId)
            done = true
        } catch (e: ImApiError) {
            done = e.httpStatus == 401
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
        }
        if (done && pending === p) {
            pending = null
            pushPending.write(null)
        }
    }

    // MARK: - 前后台

    private fun watchLifecycle(s: ImSession) {
        if (!config.disconnectInBackground) return
        val app = config.context as? Application ?: return
        s.background = !appInForeground()
        val ch = Channel<Boolean>(Channel.UNLIMITED)
        val tracker = ImForegroundTracker { foreground -> ch.trySend(foreground) }
        app.registerActivityLifecycleCallbacks(tracker)
        s.lifecycleCallbacks = tracker
        s.lifecycleJob = scope.launch {
            for (fg in ch) onLifecycle(s, if (fg) ImLifecycleState.RESUMED else ImLifecycleState.PAUSED)
        }
    }

    private fun unwatchLifecycle(s: ImSession) {
        s.lifecycleCallbacks?.let { (config.context as? Application)?.unregisterActivityLifecycleCallbacks(it) }
        s.lifecycleCallbacks = null
        s.lifecycleJob?.cancel()
        s.lifecycleJob = null
    }

    /** 本进程当前是否有界面可见（对应 Dart 登录时读 `lifecycleState`）。读不到按前台。 */
    private fun appInForeground(): Boolean = try {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        // 只认有界面：前台服务（FOREGROUND_SERVICE=125）没有可见界面，算后台，否则后台登录会常驻在线、收不到离线推送。
        info.importance == 0 ||
            info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND ||
            info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
    } catch (_: Exception) {
        true
    }

    /** 只认 paused / resumed。 */
    private suspend fun onLifecycle(s: ImSession, st: ImLifecycleState) {
        if (!live(s)) return
        when (st) {
            ImLifecycleState.PAUSED -> {
                if (s.background) return
                s.background = true
                s.rt?.let { rt -> spawn { rt.disconnect() } }
                setState(ImConnectionState.DISCONNECTED)
            }
            ImLifecycleState.RESUMED -> {
                if (!s.background) return
                s.background = false
                if (s.kicked) return // 被踢的不再连，否则状态卡在 connecting
                s.authRetries = 0
                spawn { connect(s) }
            }
        }
    }

    /** 测试用：模拟前后台切换（对应 Dart 的 `debugLifecycle`）。不看 `disconnectInBackground`，与 Dart 一致。 */
    internal suspend fun debugLifecycle(st: ImLifecycleState) {
        withContext(serial) { current?.let { onLifecycle(it, st) } }
    }

    // MARK: - 会话与消息

    /** 先返回本地快照，同时在后台排一次对账（结果经 [conversationsChangedFlow] 推出）。 */
    public suspend fun conversations(): List<ImConversation> = withContext(serial) {
        val s = session()
        val list = s.store.listConversations()
        s.sync.reconcile()
        list
    }

    /** 只查本地。null 可能是还没会话，也可能是还没同步到；聊天页照样可以直接发消息。 */
    public suspend fun conversationWith(peerId: String): ImConversation? =
        withContext(serial) { session() }.store.conversationByPeer(peerId)

    /** 只查本地的群会话（群号大小写不敏感）。 */
    public suspend fun conversationWithGroup(groupId: String): ImConversation? =
        withContext(serial) { session() }.store.conversationByGroup(groupId)

    /** 发到群 [groupId] 的未确认消息，按 `createdAt` 升序，只查本地。 */
    public suspend fun pendingToGroup(groupId: String): List<ImMessage> =
        withContext(serial) { session() }.store.unconfirmedGroupMessages(groupId).sortedBy { it.createdAt }

    /**
     * 发给 [peerId] 的未确认消息（发送中 / 失败 / 被拒收），按 `createdAt` 升序，只查本地。
     *
     * 会话建立前第一条消息就发失败时，`conversationWith` 为 null、`messages` 也取不到它；
     * 聊天页这时调本方法显示这些消息，并可对 failed 的调 `resend`（rejected 不能重发）。已有会话时 `messages` 的最新一页已经附带它们。
     */
    public suspend fun pendingTo(peerId: String): List<ImMessage> =
        withContext(serial) { session() }.store.unconfirmedMessages(peerId).sortedBy { it.createdAt }

    /**
     * 按关键词搜本人能看到的消息：文字、文件名、位置的地点名与地址、custom 的 desc（接入文档 §5.19），新的在前。
     *
     * 传 [conversationId] 只搜这个会话；翻页把上次的 `nextCursor` 传回 [cursor]。撤回的、清空前的不会出现。
     * **结果不写进本地消息库**（中间缺着的消息会打乱补拉起点）；点结果跳上下文用 `messages` 的 `before`。
     */
    public suspend fun searchMessages(
        keyword: String,
        conversationId: Long? = null,
        cursor: String? = null,
        limit: Int = 20,
    ): ImSearchResult = call { s ->
        val r = s.api.searchMessages(keyword, conversationId = conversationId, cursor = cursor, limit = limit)
        val items = ArrayList<ImSearchHit>()
        for (it in r.items) {
            val convId = (it["conversation_id"] as? Number)?.toLong()
            @Suppress("UNCHECKED_CAST")
            val raw = it["message"] as? Map<String, Any?>
            if (convId == null || raw == null) throw ImParseError("搜索结果缺 conversation_id 或 message")
            val conv = s.store.getConversation(convId)
            items += ImSearchHit(conv, ImMessage.fromServer(raw, me = s.me, peerId = conv?.peer?.userId))
        }
        ImSearchResult(items, r.nextCursor)
    }

    /**
     * 按 seq 升序返回一页消息，本地优先，本地不连续或不足时从服务端补齐。
     *
     * - [before] 为 null（或是未确认消息）：最新一页，末尾按 `createdAt` 追加发给该会话对方的未确认消息；
     *   从没拉过的会话拉服务端最新一页并记下 `syncedSeq`；拉过但落后的先补拉追平。
     * - [before] 非 null：`seq < before.seq` 的 [limit] 条，不含未确认消息。
     * - [after] 非 null：`seq > after.seq` 的最早 [limit] 条（往后翻，如从 [searchMessages] 的命中定位后往下滑），
     *   不含未确认消息；返回空即已到最新。本地不连续或不满一页时向服务端拉 `after_seq`，拉到的写进本地库。
     *
     * [before] 与 [after] 只能传一个；[after] 必须是已确认消息（有 seq）。不满足抛 [ImArgumentError]。
     * [after] 放在最后，按位置传 `(id, before, limit)` 的老调用不受影响。
     */
    public suspend fun messages(
        conversationId: Long,
        before: ImMessage? = null,
        limit: Int = 30,
        after: ImMessage? = null,
    ): List<ImMessage> {
        if (after != null) {
            if (before != null) throw ImArgumentError("before 与 after 只能传一个")
            val afterSeq = after.seq ?: throw ImArgumentError("after 须为已确认消息（有 seq）")
            return messagesAfter(conversationId, afterSeq, limit)
        }
        return messagesBefore(conversationId, before, limit)
    }

    private suspend fun messagesAfter(conversationId: Long, afterSeq: Long, limit: Int): List<ImMessage> =
        call { s ->
            val store = s.store
            // 清空记录后能看到的从 clearSeq + 1 起，与服务端口径一致。
            val start = maxOf(afterSeq, store.getConversation(conversationId)?.clearSeq ?: 0)
            val local = store.messagesAfter(conversationId, start, limit)
            // 本地满一页且从 start + 1 起连续才直接用；不满一页一律问服务端——本地 maxSeq 可能是旧的，以服务端返回空为「到最新」。
            if (local.size >= limit && local.first().seq == start + 1 && complete(local, limit, start + 1)) {
                return@call local
            }
            val r = s.api.messages(conversationId, afterSeq = start, limit = limit)
            s.sync.ingest(conversationId, r.items, notify = false)
            store.messagesAfter(conversationId, start, limit)
        }

    private suspend fun messagesBefore(conversationId: Long, before: ImMessage?, limit: Int): List<ImMessage> =
        call { s ->
            val sync = s.sync
            val store = s.store
            val beforeSeq = before?.seq
            // 清空记录后，能看到的第一条是 clearSeq + 1。
            val conv = store.getConversation(conversationId)
            val firstSeq = (conv?.clearSeq ?: 0) + 1

            if (beforeSeq != null) {
                if (beforeSeq <= firstSeq) return@call emptyList()
                var local = store.messages(conversationId, beforeSeq = beforeSeq, limit = limit)
                if (!complete(local, limit, firstSeq, beforeSeq)) {
                    val r = s.api.messages(conversationId, beforeSeq = beforeSeq, limit = limit)
                    sync.ingest(conversationId, r.items, notify = false)
                    local = store.messages(conversationId, beforeSeq = beforeSeq, limit = limit)
                }
                return@call local
            }

            var fetched = false
            suspend fun fetchLatest() {
                fetched = true
                val r = s.api.messages(conversationId, limit = limit)
                sync.ingest(conversationId, r.items, notify = false)
                val last = r.items.lastOrNull()
                if (last != null && store.syncedSeq(conversationId) == 0L) {
                    store.setSyncedSeq(conversationId, (last["seq"] as? Number)?.toLong() ?: 0)
                }
            }

            val synced = store.syncedSeq(conversationId)
            if (synced == 0L) {
                fetchLatest()
            } else if (conv != null && synced < conv.maxSeq) {
                sync.pullAfter(conversationId, synced, notify = false)
            }
            var local = store.messages(conversationId, beforeSeq = null, limit = limit)
            if (!fetched && !complete(local, limit, firstSeq)) {
                fetchLatest()
                local = store.messages(conversationId, beforeSeq = null, limit = limit)
            }

            var pending: List<ImMessage> = emptyList()
            val now = store.getConversation(conversationId)
            if (now != null) {
                val g = now.group
                val unconfirmed = if (g != null) {
                    store.unconfirmedGroupMessages(g.groupId)
                } else {
                    store.unconfirmedMessages(now.peer.userId)
                }
                pending = unconfirmed.sortedBy { it.createdAt }
            }
            if (fetched || pending.isNotEmpty()) emitSnapshot(s)
            local + pending
        }

    /** 本地这一页是否可直接用：seq 连续，条数够或已到能看到的第一条 [firstSeq]，翻历史时还要紧接 [beforeSeq]。 */
    private fun complete(l: List<ImMessage>, limit: Int, firstSeq: Long, beforeSeq: Long? = null): Boolean {
        if (l.isEmpty()) return false
        for (i in 1 until l.size) {
            if (l[i].seq != l[i - 1].seq!! + 1) return false
        }
        if (beforeSeq != null && l.last().seq != beforeSeq - 1) return false
        return l.size >= limit || l.first().seq!! <= firstSeq
    }

    /**
     * 标已读到该会话当前最大 seq，更新服务端并即时更新本地未读。
     * 打开会话、会话打开着时收到新消息都要调：对方的「已读」只由它推进。
     */
    public suspend fun markRead(conversationId: Long): Unit = call { s ->
        val conv = s.store.getConversation(conversationId) ?: return@call
        if (conv.readSeq >= conv.maxSeq && (s.reportedRead[conversationId] ?: 0) >= conv.maxSeq) return@call
        val r = s.api.markRead(conversationId, conv.maxSeq)
        s.reportedRead[conversationId] = conv.maxSeq
        s.store.setReadSeq(conversationId, r.readSeq, readCseq = r.readCseq)
        emitSnapshot(s)
    }

    /** 站点开关：能不能撤回、是否显示对方已读、能发多大的文件与视频。登录后取一次即可。 */
    public suspend fun features(): ImFeatures = call { s -> s.api.features() }

    /**
     * 撤回自己发的一条消息，双方都变成「已撤回」，经 [messageUpdatedFlow] 发出。需要 IM 服务端 v1.17.0 及以上。
     *
     * 未确认（发送中 / 失败）或别人发的抛 [ImArgumentError]；没开启、超过时限抛 [ImApiError]
     * （`IM_RECALL_NOT_ALLOWED`，直接显示 `message`）。与 `send*` 不同，失败会抛。
     */
    public suspend fun recall(message: ImMessage) {
        val id = message.id
        if (id == null || !message.isSelf) throw ImArgumentError("只能撤回自己已发送的消息")
        call { s -> s.sync.applyRecall(s.api.recall(id)).join() }
    }

    /** 告诉对方自己正在输入，输入框内容变化时调即可，SDK 按会话 3 秒节流。失败静默（旧服务端、断网、超频）。 */
    public suspend fun sendTyping(conversationId: Long): Unit = withContext(serial) {
        val s = session()
        val now = System.nanoTime()
        val last = s.typingSent[conversationId]
        if (last != null && now - last < TYPING_THROTTLE_NS) return@withContext
        s.typingSent[conversationId] = now
        try {
            s.api.typing(conversationId)
        } catch (e: ImKickedOutError) {
            kick(s)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            // 提示性的，失败不打扰。
        }
    }

    /** 一键清全部未读。 */
    public suspend fun markAllRead(): Unit = call { s ->
        s.api.markAllRead()
        s.store.markAllRead()
        emitSnapshot(s)
    }

    /** 置顶 / 取消置顶。超过 50 个、或会话不在列表里（已删除）时抛 [ImApiError]。多端同步。 */
    public suspend fun setPinned(conversationId: Long, pinned: Boolean): Unit =
        change { it.setConversationSettings(conversationId, pinned = pinned) }

    /** 开 / 关免打扰：会话自己的 `unread` 照常计数，但不计入总未读。多端同步。 */
    public suspend fun setMuted(conversationId: Long, muted: Boolean): Unit =
        change { it.setConversationSettings(conversationId, muted = muted) }

    /**
     * 清空本人这一侧的记录：会话留在列表原位，预览为 null、未读为 0。对方与服务端的记录不受影响。
     * 本设备还没发成功的消息（发送中 / 失败）不清。
     */
    public suspend fun clearConversation(conversationId: Long): Unit = change { it.clearConversation(conversationId) }

    /**
     * 删除会话：从列表消失，并清空本人这一侧的记录（含本设备没发成功的消息）。之后有新消息时会话会重新出现，
     * 只能看到新消息；客服会话在坐席回复、欢迎语、转接提示、接待超时提示、评价邀请时也会这样重新出现。免打扰设置保留。
     */
    public suspend fun deleteConversation(conversationId: Long): Unit = change { it.deleteConversation(conversationId) }

    /** 调会话设置写接口，返回的设置进同步队列应用到本地（顺带推快照）。 */
    private suspend fun change(request: suspend (ImApi) -> ImRawMap) {
        call { s -> s.sync.applySettings(request(s.api)).join() }
    }

    public suspend fun block(userId: String): Unit = call { s -> s.api.block(userId) }

    public suspend fun unblock(userId: String): Unit = call { s -> s.api.unblock(userId) }

    /** 我的黑名单一页，按拉黑时间倒序。 */
    public suspend fun blocks(offset: Int? = null, limit: Int? = null): ImBlockPage = call { s ->
        val r = s.api.blocks(offset = offset, limit = limit)
        ImBlockPage(r.items, r.hasMore)
    }

    /**
     * 「添加朋友」查人：[q] 是对方完整的账号（user_id）或搜索号，大小写不敏感，先去掉首尾空白，不做昵称模糊搜索。
     * 没找到返回 null；封禁、已注销的用户与网页访客也当搜不到。
     * 每人每分钟 20 次、每天 300 次，超出抛 `IM_RATE_LIMITED` 的 [ImApiError]。服务端 ≥ v1.30.0。
     */
    public suspend fun searchUser(q: String): ImUserSearchResult? = call { s -> s.api.searchUser(q.trim()) }

    /**
     * 举报用户（接入文档 §5.16）。[reason] 取 [reportReasons] 之一；[messageIds] 是对方发的消息 id
     * （最多 10 条，同一会话），作证据存快照；[block] 为 true 时同时拉黑。
     * 对同一个人已有待处理的举报时返回原单（duplicated 为 true）。每人每天最多新建 20 张，超出是 IM_RATE_LIMITED。
     */
    public suspend fun report(
        target: String,
        reason: String,
        detail: String? = null,
        messageIds: List<Long>? = null,
        block: Boolean = false,
    ): ImReportResult = call { s ->
        val r = s.api.report(target, reason, detail = detail, messageIds = messageIds, block = block)
        ImReportResult(r.reportId, r.duplicated)
    }

    // MARK: - 好友
    //
    // 好友只缓存在内存：冷启动为空，调过 friends() 后每次连上全量重拉一次（最多 6 个请求）。

    /** 先返回内存快照（按 userId 升序），同时在后台全量对账（结果经 [friendsChangedFlow] 推出）。 */
    public fun friends(): List<ImFriend> {
        val s = session()
        s.friends.used = true
        s.friends.reconcile()
        return s.friends.snapshot()
    }

    /** 只查内存缓存。 */
    public fun friend(userId: String): ImFriend? = session().friends.get(userId)

    /** [box]：`in` 收到的（默认）、`out` 发出的；按最近更新时间倒序。待处理超过 30 天为 expired。 */
    public suspend fun friendRequests(box: String = "in", cursor: String? = null, limit: Int? = null): ImFriendRequestPage =
        call { s ->
            val r = s.api.friendRequests(box, cursor = cursor, limit = limit)
            ImFriendRequestPage(r.items, r.nextCursor)
        }

    /**
     * 加好友。status 为 `friend`（已经是或直接成为好友）或 `pending`（已发申请）。
     * 被对方拉黑 IM_BLOCKED、对方不允许加 IM_FRIEND_ADD_DENIED、每天 50 条超出 IM_RATE_LIMITED，都抛 [ImApiError]。
     *
     * 从聊天里的个人名片点开加好友时，[cardMessageId] 传那条名片消息的 id：申请会记下推荐人（名片发送者），
     * 对方关了「允许通过名片添加我」时抛 IM_FRIEND_ADD_DENIED，名片无效（已撤回、不是 [target]、看不到这条）抛 VALIDATION。
     * 需要 IM 服务端 v1.32.0 及以上。
     */
    public suspend fun addFriend(target: String, message: String? = null, cardMessageId: Long? = null): ImAddFriendResult = call { s ->
        val r = s.api.addFriend(target, message = message, cardMessageId = cardMessageId)
        if (r.status == "friend" && s.friends.used) {
            s.friends.reconcile() // 推送会到，这里兜底
        }
        ImAddFriendResult(r.status, r.requestId)
    }

    /** 同意申请，返回新好友。 */
    public suspend fun acceptFriend(requestId: Long): ImFriend = call { s ->
        val f = s.api.acceptFriend(requestId)
        s.friends.apply("added", f).join()
        f
    }

    /** 拒绝申请，不通知对方。 */
    public suspend fun rejectFriend(requestId: Long): Unit = call { s -> s.api.rejectFriend(requestId) }

    /** 删除好友，只删我这一侧（对方列表里我还在）。 */
    public suspend fun deleteFriend(target: String): Unit = call { s ->
        s.api.deleteFriend(target)
        s.friends.apply("removed", s.friends.get(target) ?: ImFriend(userId = target)).join()
    }

    /** 改备注与分组：不传不改，[remark] 传空串清空，[groupIds] 传空列表移出全部分组。 */
    public suspend fun setFriend(target: String, remark: String? = null, groupIds: List<Long>? = null): ImFriend =
        call { s ->
            val f = s.api.setFriend(target, remark = remark, groupIds = groupIds)
            s.friends.apply("updated", f).join()
            f
        }

    public suspend fun friendGroups(): List<ImFriendGroup> = call { s -> s.api.friendGroups() }

    public suspend fun createFriendGroup(name: String): ImFriendGroup = call { s -> s.api.createFriendGroup(name) }

    public suspend fun updateFriendGroup(id: Long, name: String? = null, sort: Int? = null): ImFriendGroup =
        call { s -> s.api.updateFriendGroup(id, name = name, sort = sort) }

    /** 删分组，好友不删；好友项里残留的这个 id 下次对账时去掉。 */
    public suspend fun deleteFriendGroup(id: Long): Unit = call { s ->
        s.api.deleteFriendGroup(id)
        if (s.friends.used) s.friends.reconcile()
    }

    /** 加好友方式：0 需要验证、1 任何人直接加、2 不允许任何人加。 */
    public suspend fun setFriendAddPolicy(policy: Int) {
        if (policy < 0 || policy > 2) throw ImArgumentError("policy 只能是 0、1、2：$policy")
        call { s -> s.api.setFriendAddPolicy(policy) }
    }

    /** 是否允许别人凭我的个人名片加我（默认允许）。当前值看 `features()` 的 `addByCard`。需要 IM 服务端 v1.32.0 及以上。 */
    public suspend fun setFriendAddByCard(allow: Boolean): Unit = call { s -> s.api.setFriendAddByCard(allow) }

    // MARK: - 群
    //
    // 群资料与成员不缓存，每次调接口。群变动走 `groupChangedFlow`（本地会话的群信息已就地更新）。需要 IM 服务端 v1.25.0 及以上。

    /** 建群：[members] 不含自己，≤50。跳过的人在 skipped 里（not_found / disabled / blocked / not_friend）。 */
    public suspend fun createGroup(name: String? = null, avatarUrl: String? = null, members: List<String>): ImCreateGroupResult =
        call { s ->
            val r = s.api.createGroup(name = name, avatarUrl = avatarUrl, members = members)
            s.sync.reconcile()
            ImCreateGroupResult(r.group, r.skipped)
        }

    /** 群资料与我的角色；已退群也能看。 */
    public suspend fun group(groupId: String): ImGroup = call { s -> s.api.group(groupId) }

    /** 改群资料与公告（群主、管理员），只改传了的。 */
    public suspend fun updateGroup(
        groupId: String,
        name: String? = null,
        avatarUrl: String? = null,
        notice: String? = null,
        muteAll: Boolean? = null,
        inviteAdminOnly: Boolean? = null,
    ): ImGroup {
        val body = LinkedHashMap<String, Any?>()
        if (name != null) body["name"] = name
        if (avatarUrl != null) body["avatar_url"] = avatarUrl
        if (notice != null) body["notice"] = notice
        if (muteAll != null) body["mute_all"] = muteAll
        if (inviteAdminOnly != null) body["invite_admin_only"] = inviteAdminOnly
        return call { s -> s.api.updateGroup(groupId, body) }
    }

    /** 解散（群主）。 */
    public suspend fun dismissGroup(groupId: String): Unit = call { s -> s.api.dismissGroup(groupId) }

    /** 在群成员，按进群先后翻页。 */
    public suspend fun groupMembers(groupId: String, cursor: String? = null, limit: Int? = null): ImGroupMemberPage =
        call { s ->
            val r = s.api.groupMembers(groupId, cursor = cursor, limit = limit)
            ImGroupMemberPage(r.items, r.nextCursor)
        }

    /** 拉人，≤50，直接进群。超人数上限抛 [ImApiError]（`IM_GROUP_FULL`）。 */
    public suspend fun addGroupMembers(groupId: String, userIds: List<String>): ImAddGroupMembersResult = call { s ->
        val r = s.api.addGroupMembers(groupId, userIds)
        ImAddGroupMembersResult(r.added, r.skipped)
    }

    /** 移出：群主能移出任何人，管理员只能移出成员。 */
    public suspend fun removeGroupMember(groupId: String, userId: String): Unit =
        call { s -> s.api.removeGroupMember(groupId, userId) }

    /** 设管理员（[role] 0 / 1，只有群主）或禁言（[muteMinutes] 0 解除，最多 43200）。 */
    public suspend fun setGroupMember(groupId: String, userId: String, role: Int? = null, muteMinutes: Int? = null) {
        if (role != null && role != 0 && role != 1) {
            throw ImArgumentError("role 只能是 0 或 1，转让群主用 transferGroup：$role")
        }
        call { s -> s.api.setGroupMember(groupId, userId, role = role, muteMinutes = muteMinutes) }
    }

    /** 退群；群主要先转让（只剩自己时等于解散）。 */
    public suspend fun quitGroup(groupId: String): Unit = call { s -> s.api.quitGroup(groupId) }

    /** 转让群主，原群主变成员。 */
    public suspend fun transferGroup(groupId: String, userId: String): Unit =
        call { s -> s.api.transferGroup(groupId, userId) }

    // MARK: - 客服

    /**
     * 当前客服接待状态，用于客服会话页顶部的「排队中，前面还有 N 位」状态条。
     * 服务端不推送，建议进入客服会话、收到客服新消息时各刷新一次。站点没装客服时抛 [ImApiError]。
     *
     * [serviceId] 是客服主体标识（`conversation.serviceId`），不传或空串是平台客服；
     * 其他主体需要 IM 服务端 v1.20.0，旧服务端会忽略它、给平台客服的状态。
     */
    public suspend fun csState(serviceId: String? = null): ImCsState = call { s -> s.api.csState(serviceId = serviceId) }

    /**
     * 转人工（只有平台客服支持），返回转完的状态（排队中或坐席接待中）；当前没有机器人接待时什么都不做，返回当前状态。
     * 需要 IM 服务端 v1.12.0 及以上，旧服务端上抛 [ImApiError]。
     */
    public suspend fun handoffCs(): ImCsState = call { s -> s.api.csHandoff() }

    /**
     * 评价一次已结束的接待。[sessionId] 取评价邀请消息（`custom`，`content["data"]["kind"] == "imcs_rating"`）
     * 里的 `content["data"]["session_id"]`；[rating] 为 1–5、[comment] 去首尾空白后 ≤200 字，不满足抛 [ImArgumentError]。
     * 重复评价、评别人的或未结束的接待抛 [ImApiError]（`VALIDATION`「无法评价」），可把卡片置为已评价。
     * 评语长度在这里先拦：服务端超长同样回 `VALIDATION`，不拦的话接入方会把没存上的评价当成已评价。
     */
    public suspend fun rateCs(sessionId: Long, rating: Int, comment: String? = null) {
        if (rating < 1 || rating > 5) throw ImArgumentError("评分须为 1–5：$rating")
        if (comment != null && comment.trim().let { it.codePointCount(0, it.length) } > 200) {
            throw ImArgumentError("评语不能超过 200 字")
        }
        call { s -> s.api.csRate(sessionId, rating, comment = comment) }
    }

    /**
     * 没有坐席在时留联系方式（只有平台客服支持），把这次排队立刻转成留言，返回单号。`ImCsState.canLeave` 为 true 时再给用户表单；
     * 留言内容不用另填，就是用户这次在会话里说的话。
     *
     * [phone] 与 [email] 至少填一项，都去首尾空白：称呼 ≤50 字，电话为 5–30 位数字、`+`、`-`、空格，
     * 邮箱 ≤120 字节；不满足抛 [ImArgumentError]，邮箱格式由服务端校验。
     *
     * 成功后这次排队结束（状态变 `NONE`），会收到一条带单号的系统消息，请再取一次 `csState`。
     * 已经转成留言的再调，只更新那张单的联系方式。
     *
     * 抛 [ImApiError]：`VALIDATION`（有坐席在、还没说过话、留言已处理完、格式不对；没装工单或没开留言时
     * `httpStatus` 为 404），直接显示 `message`；`IM_RATE_LIMITED` 是每小时 5 次，**不要按
     * `isTemporary` 自动重试**；其余的提示稍后再试。需要 IM 服务端 v1.13.0 及以上。
     */
    public suspend fun leaveCs(name: String? = null, phone: String? = null, email: String? = null): String {
        val n = name?.trim() ?: ""
        val p = phone?.trim() ?: ""
        val e = email?.trim() ?: ""
        if (p.isEmpty() && e.isEmpty()) throw ImArgumentError("电话与邮箱至少填一项")
        if (n.codePointCount(0, n.length) > 50) throw ImArgumentError("称呼不能超过 50 字")
        if (p.isNotEmpty() && !LEAVE_PHONE.matches(p)) throw ImArgumentError("电话须为 5–30 位数字、+、-、空格")
        if (e.toByteArray(Charsets.UTF_8).size > 120) throw ImArgumentError("邮箱不能超过 120 字节")
        return call { s -> s.api.csLeave(name = n, phone = p, email = e) }
    }

    // MARK: - 发送
    //
    // 都在终态（sent / failed / rejected）返回，本地「发送中」消息立即经 `messageUpdatedFlow` 发出。
    // **发送失败不抛**，看 `status` 与 `errorCode`（含义见 Sender.kt）。只有未登录（`ImStateError`）、
    // 参数用错（`ImArgumentError`）这类编程错误会抛。发送本身不占门面的串行调度器，多条可同时发。

    /**
     * 发文本。发群消息时 [to] 传空串、[groupId] 传群号；[at] 只在群里有效（`@all` 为 @所有人，群主、管理员才能用）。
     * 下面所有 send* 都有 `groupId`，规则相同。
     */
    public suspend fun sendText(to: String, text: String, groupId: String? = null, at: List<String>? = null): ImMessage =
        sender().sendText(to, text, groupId = groupId, at = at)

    /** 按本地文件发图。 */
    public suspend fun sendImage(to: String, file: File, groupId: String? = null): ImMessage =
        sender().sendImage(to, file, groupId = groupId)

    /** 按字节发图。 */
    public suspend fun sendImage(
        to: String,
        bytes: ByteArray,
        filename: String = "image.jpg",
        groupId: String? = null,
    ): ImMessage = sender().sendImage(to, bytes, filename = filename, groupId = groupId)

    /** 按本地文件发语音，m4a（AAC）或 mp3，60 秒、2MB 以内；[duration] 为秒。录音由 App 自己做。需要 IM 服务端 v1.17.0 及以上。 */
    public suspend fun sendVoice(to: String, file: File, duration: Double, groupId: String? = null): ImMessage =
        sender().sendVoice(to, file, duration, groupId = groupId)

    /** 按字节发语音。 */
    public suspend fun sendVoice(
        to: String,
        bytes: ByteArray,
        duration: Double,
        filename: String = "voice.m4a",
        groupId: String? = null,
    ): ImMessage = sender().sendVoice(to, bytes, duration, filename = filename, groupId = groupId)

    /**
     * 按本地文件发文件，边读边传。[name] 缺省取文件名，扩展名要和内容对得上（可发的类型见接入文档 §5.6）。
     * 大小上限先看 `features()` 的 `fileMaxMb`，0 = 不能发。需要 IM 服务端 v1.19.0 及以上。
     */
    public suspend fun sendFile(to: String, file: File, name: String? = null, groupId: String? = null): ImMessage =
        sender().sendFile(to, file, name = name, groupId = groupId)

    /** 按字节发文件。[name] 要带扩展名。 */
    public suspend fun sendFile(to: String, bytes: ByteArray, name: String, groupId: String? = null): ImMessage =
        sender().sendFile(to, bytes, name, groupId = groupId)

    /**
     * 按本地文件发视频，边读边传。只收 mp4 与 mov，发送前请转成 H.264 的 MP4。大小上限先看 `features()` 的 `videoMaxMb`。
     *
     * [duration] 1 秒–1 小时，[width] / [height] 1–20000，越界抛 [ImArgumentError]；[coverBytes] 是封面图片，由 App 自己截。
     * 封面只在内存里：还没传上去进程就退出的，重发时不带封面。需要 IM 服务端 v1.19.0 及以上。
     */
    public suspend fun sendVideo(
        to: String,
        file: File,
        duration: Double,
        width: Int,
        height: Int,
        coverBytes: ByteArray? = null,
        groupId: String? = null,
    ): ImMessage = sender().sendVideo(to, file, duration, width, height, coverBytes = coverBytes, groupId = groupId)

    /** 按字节发视频。 */
    public suspend fun sendVideo(
        to: String,
        bytes: ByteArray,
        duration: Double,
        width: Int,
        height: Int,
        coverBytes: ByteArray? = null,
        filename: String = "video.mp4",
        groupId: String? = null,
    ): ImMessage = sender().sendVideo(
        to,
        bytes,
        duration,
        width,
        height,
        coverBytes = coverBytes,
        filename = filename,
        groupId = groupId,
    )

    /** 发位置。 */
    public suspend fun sendLocation(
        to: String,
        lat: Double,
        lng: Double,
        name: String? = null,
        address: String? = null,
        groupId: String? = null,
    ): ImMessage = sender().sendLocation(to, lat, lng, name = name, address = address, groupId = groupId)

    /**
     * 发个人名片：[userId] 是名片上的人，只能是自己或自己的好友（否则 400 `VALIDATION`）；群里发时 [to] 传空串、带 [groupId]。
     * 客服会话不支持。昵称头像由服务端补发送那一刻的快照，收到后读 [ImMessage.userCard]。需要 IM 服务端 v1.32.0 及以上。
     */
    public suspend fun sendUserCard(to: String, userId: String, groupId: String? = null): ImMessage =
        sender().sendUserCard(to, userId, groupId = groupId)

    /** 发自定义消息。[data] 是 JSON 对象，[desc] 用于会话预览与离线推送文字。 */
    public suspend fun sendCustom(to: String, data: Map<String, Any?>, desc: String, groupId: String? = null): ImMessage =
        sender().sendCustom(to, data, desc, groupId = groupId)

    /** 重发 failed 消息，沿用原 clientMsgId。传入非 failed（含 rejected）抛 [ImArgumentError]。 */
    public suspend fun resend(failed: ImMessage): ImMessage = sender().resend(failed)

    /**
     * 图片可用地址：外链图原样返回；上传图链接过期（取得超过 20 小时或为空）时重拉这条消息，
     * 更新本地并发 [messageUpdatedFlow] 后返回新地址；重拉失败返回旧地址。非图片返回 null。
     * 未确认（发送中 / 失败）的上传图返回上传时拿到的临时链接（约 24 小时有效），按路径发的图优先用 `localPath`。
     */
    public suspend fun imageUrl(message: ImMessage): String? = sender().imageUrl(message)

    /** 语音可用地址，规则同 [imageUrl]；非语音返回 null。播放由 App 自己做。 */
    public suspend fun voiceUrl(message: ImMessage): String? = sender().voiceUrl(message)

    /** 文件下载地址（强制下载、带原文件名），规则同 [imageUrl]；非文件返回 null。下载由 App 自己做。 */
    public suspend fun fileUrl(message: ImMessage): String? = sender().fileUrl(message)

    /** 视频可用地址，规则同 [imageUrl]；非视频返回 null。播放由 App 自己做。 */
    public suspend fun videoUrl(message: ImMessage): String? = sender().videoUrl(message)

    /** 视频封面可用地址，规则同 [imageUrl]；非视频、没有封面返回 null。 */
    public suspend fun videoCoverUrl(message: ImMessage): String? = sender().videoCoverUrl(message)

    private suspend fun sender(): ImSender = withContext(serial) { session() }.sender

    // MARK: - 内部（以下都在串行调度器上调用）

    /** 推送处理不能抛出去：字段类型不对的直接忽略。 */
    private fun onFriendPush(s: ImSession, ev: ImRawMap) {
        if (!live(s)) return
        try {
            when (ev["event"]) {
                "friend_request" -> {
                    @Suppress("UNCHECKED_CAST")
                    val r = ev["request"] as? Map<String, Any?>
                    if (r != null) publish(friendRequest, ImFriendRequest.fromServer(r))
                }
                "friend_changed" -> {
                    val action = when (val a = ev["action"]) {
                        null -> ""
                        is String -> a
                        else -> return
                    }
                    @Suppress("UNCHECKED_CAST")
                    val f = ev["friend"] as? Map<String, Any?>
                    if (f != null) s.friends.apply(action, ImFriend.fromServer(f))
                }
                "friend_groups_changed" -> publish(friendGroupsChanged, Unit)
            }
        } catch (_: Exception) {
            // 推送处理不能抛出去。
        }
    }

    private fun groupTip(s: ImSession, m: ImMessage) {
        if (!live(s)) return
        val t = m.content
        // Dart 的 `'${v ?? ''}'` 与 `'$u'`。
        fun text(v: Any?): String = v?.toString() ?: ""
        publish(
            groupChanged,
            ImGroupChange(
                conversationId = m.conversationId!!,
                groupId = m.groupId ?: "",
                action = text(t["action"]),
                operator = text(t["operator"]),
                targets = (t["targets"] as? List<*>).orEmpty().map { it?.toString() ?: "null" },
                message = m,
            ),
        )
    }

    private suspend fun syncNewMessage(s: ImSession, m: ImMessage) {
        if (!live(s)) return
        val id = m.conversationId
        if (!m.isSelf && id != null) stopTyping(s, id, m.from)
        publish(newMessage, m)
    }

    private suspend fun showTyping(s: ImSession, conversationId: Long, from: String, ttlSeconds: Long) {
        if (!live(s)) return
        s.typingTimers.remove(conversationId)?.second?.cancel()
        val id = ++typingSeq
        val t = scope.launch {
            delay(maxOf(0L, ttlSeconds) * 1000)
            typingExpired(s, conversationId, from, id)
        }
        s.typingTimers[conversationId] = id to t
        publish(typing, ImTyping(conversationId, from, active = true))
    }

    /** 在计时器自己的协程里调：只移除、不取消它自己。 */
    private suspend fun typingExpired(s: ImSession, conversationId: Long, from: String, id: Long) {
        if (s.typingTimers[conversationId]?.first != id) return
        s.typingTimers.remove(conversationId)
        if (!live(s)) return
        publish(typing, ImTyping(conversationId, from, active = false))
    }

    private suspend fun stopTyping(s: ImSession, conversationId: Long, from: String) {
        val t = s.typingTimers.remove(conversationId) ?: return
        t.second.cancel()
        if (!live(s)) return
        publish(typing, ImTyping(conversationId, from, active = false))
    }

    private fun live(s: ImSession): Boolean = current === s

    private fun session(): ImSession = current ?: throw ImStateError.notLoggedIn

    private suspend fun updated(s: ImSession, m: ImMessage) {
        if (live(s)) publish(messageUpdated, m)
    }

    /** 不等结果的内部协程，登记起来给 [idle] 等。调用方在串行调度器上。 */
    private fun spawn(op: suspend () -> Unit) {
        val id = ++spawnSeq
        val job = scope.launch(start = CoroutineStart.LAZY) { op() }
        spawned[id] = job
        job.invokeOnCompletion { spawned.remove(id) }
        job.start()
    }

    /** HTTP 调用统一入口：在串行调度器上跑；换令牌时 provider 抛 [ImKickedOutError] 先走 [kickedOutFlow] 再上抛。 */
    private suspend fun <T> call(f: suspend (ImSession) -> T): T = withContext(serial) {
        val s = session()
        try {
            f(s)
        } catch (e: ImKickedOutError) {
            kick(s)
            throw e
        }
    }

    /** 发事件：`dispose` 之后不发。缓冲无界，`tryEmit` 恒成功，不挂起。 */
    private fun <T> publish(flow: MutableSharedFlow<T>, value: T) {
        if (!disposed) flow.tryEmit(value)
    }

    private suspend fun setState(st: ImConnectionState) {
        if (state == st) return
        state = st
        publish(connection, st)
    }

    /** 期间登出了就什么都不发。 */
    private suspend fun emitSnapshot(s: ImSession, forceTotal: Boolean = false) {
        if (!live(s)) return
        val list: List<ImConversation>
        val total: Long
        try {
            list = s.store.listConversations()
            if (!live(s)) return
            total = s.store.totalUnread()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            return
        }
        if (!live(s)) return
        val totalChanged = forceTotal || total != totalUnreadValue
        if (totalChanged) totalUnreadValue = total
        publish(conversationsChanged, list)
        if (totalChanged) publish(totalUnreadChanged, total)
    }

    private suspend fun connect(s: ImSession) {
        if (!live(s) || s.background) return
        setState(ImConnectionState.CONNECTING)
        val token = try {
            s.tokens.current()
        } catch (e: ImKickedOutError) {
            kick(s)
            return
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (live(s)) setState(ImConnectionState.DISCONNECTED)
            return
        }
        if (!live(s) || s.kicked) return
        if (s.background) {
            setState(ImConnectionState.DISCONNECTED)
            return
        }
        val existing = s.rt
        val rt: ImRealtime
        if (existing != null) {
            rt = existing
            rt.setToken(token)
        } else {
            val factory = config.realtimeFactory ?: CentrifugeRealtime.factory(client)
            rt = factory(imWebSocketUrl(config.baseUrl), token)
            s.rt = rt
            // UNDISPATCHED：在第一个挂起点之前登记订阅，紧接着的 connect() 产生的事件不会漏。
            s.rtJob = scope.launch(start = CoroutineStart.UNDISPATCHED) {
                rt.events.collect { e ->
                    // 同 Dart _onRealtime：单个事件处理出错不能让收集协程结束，否则这次登录之后的推送全部静默丢掉。
                    try {
                        onRealtime(s, e)
                    } catch (ce: CancellationException) {
                        throw ce
                    } catch (_: Exception) {
                    }
                }
            }
        }
        s.rtToken = token
        try {
            rt.connect()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (live(s)) setState(ImConnectionState.DISCONNECTED)
        }
    }

    private suspend fun onRealtime(s: ImSession, e: ImRealtimeEvent) {
        if (!live(s) || s.kicked) return
        when (e) {
            ImRealtimeEvent.Connecting -> setState(ImConnectionState.CONNECTING)
            ImRealtimeEvent.Connected -> {
                s.authRetries = 0
                setState(ImConnectionState.CONNECTED)
                s.sync.reconcile()
                if (s.friends.used) s.friends.reconcile()
                if (!s.pushRegistered && pushDevice != null) registerPush(s)?.let { t -> spawn { t.await() } }
            }
            is ImRealtimeEvent.Disconnected -> when (e.code) {
                3503 -> kick(s)
                3500 -> spawn { reauth(s) }
                else -> setState(ImConnectionState.DISCONNECTED)
            }
            is ImRealtimeEvent.Publication -> s.sync.handlePush(e.data)
        }
    }

    /** 3500：换令牌（单次）后 setToken + connect。3500 不触发 centrifuge 的 tokenGetter，要手动做。 */
    private suspend fun reauth(s: ImSession) {
        if (s.authRetries >= MAX_AUTH_RETRIES) {
            // 缓存里还是刚被拒的令牌，丢掉它：否则再调 login 时 connect 会拿它连、又收 3500，
            // 永远不再调 provider。别的请求已换过新令牌时缓存不等于 rtToken，保留。
            val rtToken = s.rtToken
            if (rtToken != null && s.tokens.cached?.token == rtToken) s.tokens.clear()
            setState(ImConnectionState.DISCONNECTED)
            return
        }
        s.authRetries++
        setState(ImConnectionState.CONNECTING)
        try {
            val t = s.tokens.refresh(stale = s.rtToken)
            val rt = s.rt
            if (!live(s) || s.kicked || rt == null) return
            if (s.background) {
                setState(ImConnectionState.DISCONNECTED)
                return
            }
            s.rtToken = t
            rt.setToken(t)
            rt.connect()
        } catch (e: ImKickedOutError) {
            kick(s)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            if (live(s)) setState(ImConnectionState.DISCONNECTED)
        }
    }

    /** 被封 / 被踢：停止重连，不再调 provider，发 [kickedOutFlow]。本地库保持打开，等 App 调 `logout`。 */
    private suspend fun kick(s: ImSession) {
        if (!live(s) || s.kicked) return
        s.kicked = true
        setState(ImConnectionState.DISCONNECTED)
        publish(kickedOut, Unit)
        s.rt?.let { rt -> spawn { rt.disconnect() } }
    }
}
