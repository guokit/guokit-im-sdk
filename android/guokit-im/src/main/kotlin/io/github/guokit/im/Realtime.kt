// 对应 Dart：flutter/lib/src/realtime.dart；iOS：Realtime.swift
//
// 长连接：抽一层 `ImRealtime` 接口，默认实现 `CentrifugeRealtime` 包装 centrifuge-java 0.8.1，测试注入假实现。
//
// centrifuge-java 0.8.1 的几个事实（按源码核实）：
// - 固定 Protobuf 子协议（`centrifuge-protobuf`），握手只加子协议头与 `Options.setHeaders`，不带 Origin；
//   服务端订阅的消息走 `EventListener.onPublication(ServerPublicationEvent)`，data 是字节，内容是 UTF-8 JSON。
// - 断开码分两条通道（`Client.java`：`reconnect = code < 3500 || code >= 5000 || (4000 <= code < 4500)`）：
//   要重连的只进 `onConnecting`，不重连的（含 3500 令牌无效、3503 被踢）只进 `onDisconnected`。
//   所以 `Disconnected` 恰好等于 Dart 的「已断开且不会自动重连」。关闭码 < 3000 时库不透传原码：
//   1009 变成不重连的 code 3，其余变成要重连的 code 1「transport closed」。
// - 3500 不触发 tokenGetter、也不清旧令牌，要手动 `setToken(new)` + `connect()`（与 Dart 相同）。
//   setToken 与 connect 都排进库的同一个单线程 executor，先后顺序有保证。
// - 回调跑在库内部的单线程 executor 上（不能阻塞）；回调里抛异常会让库以 bad protocol 断开且不重连。
//   所以回调里只把事件拷成我们自己的数据类、投进无界 Channel，整段 try/catch。
// - tokenGetter 由库在 executor 上同步调用，没有超时；这里在自己的协程里跑上层 getter 并加 15 秒超时，
//   getter 调用本身立即返回，不卡库的线程。
//
// 与 Dart 的不可直译处：
// - Dart 的 sealed class 四个子类照搬成 Kotlin sealed interface（Connecting / Connected 是 object）；
// - Dart 的 broadcast Stream 改成冷 Flow：每次收集登记一个新的订阅，只收到登记之后发出的事件，`close()` 时结束。
//   要保证收得到紧接着 `connect()` 的事件，用 `CoroutineStart.UNDISPATCHED` 启动收集（登记在第一个挂起点之前完成）；
// - Publication 的 `Map<String, dynamic>` 改用 `Map<String, Any?>`（整数是 Long）；
// - Dart 没接 getToken；这里与 iOS 一样额外留了可选的 `tokenGetter`，默认不传，行为与 Dart 一致。
package io.github.guokit.im

import io.github.centrifugal.centrifuge.Client
import io.github.centrifugal.centrifuge.ConnectedEvent
import io.github.centrifugal.centrifuge.ConnectingEvent
import io.github.centrifugal.centrifuge.ConnectionTokenEvent
import io.github.centrifugal.centrifuge.ConnectionTokenGetter
import io.github.centrifugal.centrifuge.DisconnectedEvent
import io.github.centrifugal.centrifuge.EventListener
import io.github.centrifugal.centrifuge.Options
import io.github.centrifugal.centrifuge.ServerPublicationEvent
import io.github.centrifugal.centrifuge.TokenCallback
import io.github.centrifugal.centrifuge.UnauthorizedException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.OkHttpClient
import java.net.URI

// MARK: - 事件与接口

/** 长连接事件。 */
public sealed interface ImRealtimeEvent {
    /** 正在连接 / 正在自动重连。 */
    public data object Connecting : ImRealtimeEvent

    /** 已连上（首连与每次重连成功）。 */
    public data object Connected : ImRealtimeEvent

    /** 已断开且不会自动重连。[code]：3500 令牌无效、3503 被封或被踢、0 主动断开，其余见 centrifuge。 */
    public data class Disconnected(val code: Int, val reason: String) : ImRealtimeEvent

    /** 一条推送，[data] 已解码（`{"event": "message" | "read" | "read_all", …}`），整数是 Long。 */
    public data class Publication(val data: Map<String, Any?>) : ImRealtimeEvent
}

/** 长连接抽象。一个实例对应一次登录，[close] 后不再使用。 */
public interface ImRealtime {
    /**
     * 事件流。每次收集互不影响，只收到开始收集之后发出的事件；[close] 时结束。
     * 要接住紧接着 [connect] 的事件，用 `CoroutineStart.UNDISPATCHED` 启动收集。
     */
    public val events: Flow<ImRealtimeEvent>

    /** 替换连接令牌，下次 [connect] 生效。 */
    public fun setToken(token: String)

    public suspend fun connect()

    public suspend fun disconnect()

    /** 断开并释放资源。 */
    public suspend fun close()
}

/** 由长连接地址与初始令牌创建 [ImRealtime]。 */
public typealias ImRealtimeFactory = (url: String, token: String) -> ImRealtime

/** 可选的连接令牌回调（库在令牌过期 109 或状态失效 3014 时调用）。抛 [ImKickedOutError] 视为不再重连。 */
public typealias ImRealtimeTokenGetter = suspend () -> String

/** 由 HTTP 地址推导长连接地址：https → wss、http → ws，路径接 `/api/im/v1/connect/websocket`。 */
public fun imWebSocketUrl(baseUrl: String): String {
    val u = try {
        URI(baseUrl)
    } catch (_: Exception) {
        return baseUrl
    }
    val path = (u.rawPath ?: "").removeSuffix("/")
    val scheme = if (u.scheme == "http") "ws" else "wss"
    val sb = StringBuilder(scheme).append("://")
    u.rawAuthority?.let { sb.append(it) }
    sb.append(path).append("/api/im/v1/connect/websocket")
    u.rawQuery?.let { sb.append('?').append(it) }
    return sb.toString()
}

// MARK: - centrifuge 实现

/**
 * centrifuge-java 实现。传输固定 Protobuf。
 *
 * @param url 长连接地址（见 [imWebSocketUrl]）。
 * @param token 初始连接令牌。
 * @param okHttpClient 可选；传了则长连接与 REST 共用（库从它 `newBuilder()` 派生，不关它的线程池与连接池）。
 * @param tokenGetter 可选；不传时与 Dart 一致，令牌只经 [setToken] 更新。传了加 15 秒超时。
 */
public class CentrifugeRealtime(
    url: String,
    token: String,
    okHttpClient: OkHttpClient? = null,
    tokenGetter: ImRealtimeTokenGetter? = null,
) : ImRealtime {
    private val broadcaster = ImBroadcaster<ImRealtimeEvent>()
    private val getterScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val client: Client

    init {
        val opts = Options()
        opts.token = token
        if (okHttpClient != null) opts.okHttpClient = okHttpClient
        if (tokenGetter != null) {
            opts.tokenGetter = makeCentrifugeTokenGetter(tokenGetter, REALTIME_TOKEN_TIMEOUT_MS, getterScope)
        }
        client = Client(url, opts, CentrifugeListenerProxy(broadcaster))
    }

    override val events: Flow<ImRealtimeEvent> get() = broadcaster.flow()

    override fun setToken(token: String) {
        client.setToken(token)
    }

    override suspend fun connect() {
        client.connect()
    }

    override suspend fun disconnect() {
        client.disconnect()
    }

    override suspend fun close() {
        // close 把断开与关线程池排进库的 executor；等它执行完（最多 2 秒）再结束事件流，
        // 这样断开产生的事件仍能投出去。awaitTermination 是阻塞调用，放到 IO 线程。
        try {
            withContext(Dispatchers.IO) { client.close(2000) }
        } catch (_: InterruptedException) {
        } finally {
            getterScope.cancel()
            broadcaster.finish()
        }
    }

    public companion object {
        /** 默认工厂（不共用 OkHttpClient），对应 Dart 的 `CentrifugeRealtime.new`。 */
        public val factory: ImRealtimeFactory = { url, token -> CentrifugeRealtime(url, token) }

        /** 共用 [okHttpClient] 的工厂。 */
        public fun factory(okHttpClient: OkHttpClient): ImRealtimeFactory =
            { url, token -> CentrifugeRealtime(url, token, okHttpClient) }
    }
}

/** 库调 tokenGetter 时最多等多久（照 api 普通请求 15 秒）。 */
internal const val REALTIME_TOKEN_TIMEOUT_MS: Long = 15_000

/**
 * 把上层的 suspend 取令牌回调接成 centrifuge 的回调：库在 executor 上同步调用，这里立即返回，
 * 在 [scope] 里跑 getter 并加超时；[ImKickedOutError] 映射成 `UnauthorizedException`（库据此以 code 1 断开、不再重连），
 * 其余错误原样交给库（库会退避重试）。库自己保证回调只生效一次。
 */
internal fun makeCentrifugeTokenGetter(
    getter: ImRealtimeTokenGetter,
    timeoutMs: Long,
    scope: CoroutineScope,
): ConnectionTokenGetter = object : ConnectionTokenGetter() {
    override fun getConnectionToken(event: ConnectionTokenEvent?, cb: TokenCallback) {
        scope.launch {
            try {
                val t = withHardTimeout(timeoutMs, { ImApiError("NETWORK", "获取长连接令牌超时", 0) }) { getter() }
                cb.Done(null, t)
            } catch (_: ImKickedOutError) {
                cb.Done(UnauthorizedException(), null)
            } catch (e: Throwable) {
                cb.Done(e, null)
            }
        }
    }
}

// MARK: - 回调拷贝与映射

/** 库回调的拷贝：只留下我们用到的字段，不持有库的对象。 */
internal sealed interface CentrifugeRawEvent {
    data class Connecting(val code: Int, val reason: String) : CentrifugeRawEvent
    data object Connected : CentrifugeRawEvent
    data class Disconnected(val code: Int, val reason: String) : CentrifugeRawEvent
    class Publication(val data: ByteArray) : CentrifugeRawEvent
}

/**
 * 回调拷贝 → 对外事件。纯函数。
 * - `onConnecting` 的码（要重连的码）一律成 [ImRealtimeEvent.Connecting]，码不外露（与 Dart 一致）；
 * - `onDisconnected` 的码（不重连的码，含 3500 / 3503 / 0）原样带出；
 * - 推送 data 不是 JSON 对象的直接丢弃（返回 null）。
 */
internal fun mapRealtimeEvent(raw: CentrifugeRawEvent): ImRealtimeEvent? = when (raw) {
    is CentrifugeRawEvent.Connecting -> ImRealtimeEvent.Connecting
    CentrifugeRawEvent.Connected -> ImRealtimeEvent.Connected
    is CentrifugeRawEvent.Disconnected -> ImRealtimeEvent.Disconnected(raw.code, raw.reason)
    is CentrifugeRawEvent.Publication -> decodePublication(raw.data)?.let { ImRealtimeEvent.Publication(it) }
}

/** UTF-8 JSON 字节 → 对象；不是 JSON 对象返回 null。 */
internal fun decodePublication(data: ByteArray): Map<String, Any?>? = try {
    val text = String(data, Charsets.UTF_8).trim()
    if (text.startsWith("{")) ImJson.parseObject(text) else null
} catch (_: Exception) {
    null
}

/** centrifuge 监听器：在库的单线程 executor 上被调用，只做拷贝与投递，不阻塞、不抛。 */
internal class CentrifugeListenerProxy(private val sink: ImBroadcaster<ImRealtimeEvent>) : EventListener() {
    fun forward(raw: CentrifugeRawEvent) {
        try {
            mapRealtimeEvent(raw)?.let { sink.emit(it) }
        } catch (_: Throwable) {
            // 异常逃出回调会让库以 bad protocol 断开，这里一律吞掉。
        }
    }

    override fun onConnecting(client: Client?, event: ConnectingEvent) {
        forward(CentrifugeRawEvent.Connecting(event.code, event.reason ?: ""))
    }

    override fun onConnected(client: Client?, event: ConnectedEvent?) {
        forward(CentrifugeRawEvent.Connected)
    }

    override fun onDisconnected(client: Client?, event: DisconnectedEvent) {
        forward(CentrifugeRawEvent.Disconnected(event.code, event.reason ?: ""))
    }

    override fun onPublication(client: Client?, event: ServerPublicationEvent) {
        val d = event.data ?: return
        forward(CentrifugeRawEvent.Publication(d))
    }
}

// MARK: - 并发小工具

/**
 * 多订阅者广播（对应 iOS 的 ImBroadcaster）：每次收集 [flow] 登记一个无界 Channel（emit 不阻塞、不丢、保序）；
 * 向下游投递时不持锁；[finish] 后正在收集的流结束、新的收集立即结束、emit 丢弃。
 */
internal class ImBroadcaster<T> {
    private val lock = Any()
    private val channels = LinkedHashSet<Channel<T>>()
    private var finished = false

    fun flow(): Flow<T> = flow {
        val ch = Channel<T>(Channel.UNLIMITED)
        val registered = synchronized(lock) { if (finished) false else channels.add(ch) }
        if (!registered) return@flow
        try {
            for (e in ch) emit(e)
        } finally {
            synchronized(lock) { channels.remove(ch) }
            ch.cancel()
        }
    }

    fun emit(e: T) {
        val cs = synchronized(lock) { if (finished) emptyList() else channels.toList() }
        for (c in cs) c.trySend(e)
    }

    fun finish() {
        val cs = synchronized(lock) {
            finished = true
            val l = channels.toList()
            channels.clear()
            l
        }
        for (c in cs) c.close()
    }

    /** 当前登记的订阅数（测试用）。 */
    val subscriberCount: Int get() = synchronized(lock) { channels.size }
}

/** [withHardTimeout] 的结果盒子，区分「超时」与「结果本身是 null」。 */
private class TimeoutBox<T>(val value: T)

// 用 IO：操作可能是阻塞的网络调用。
private val hardTimeoutScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

/**
 * 给不一定响应取消的操作加超时：先到先得，超时后不等操作结束（`withTimeout` 包住操作本身做不到这一点，
 * 它要等操作响应取消才返回）。超时或调用方被取消时取消操作，但操作不理会取消也不影响返回。
 */
internal suspend fun <T> withHardTimeout(
    timeoutMs: Long,
    timeoutError: () -> Throwable,
    operation: suspend () -> T,
): T {
    val work = hardTimeoutScope.async { operation() }
    try {
        val box = withTimeoutOrNull(timeoutMs) { TimeoutBox(work.await()) }
        if (box == null) throw timeoutError()
        return box.value
    } finally {
        work.cancel()
    }
}
