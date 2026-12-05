// 对应 iOS：IntegrationTests.swift（同一套 6 项，一比一翻译）
//
// 真服务器集成测试：默认 SQLite 存储 + 默认 CentrifugeRealtime，连一台真的 IM 服务。
//
// 没设环境变量 GUOKIT_IM_E2E_BASE 时整组跳过（Assume），默认 `./gradlew :guokit-im:testDebugUnitTest` 不受影响。跑法：
//
//   GUOKIT_IM_E2E_BASE=http://127.0.0.1:8080 \
//   GUOKIT_IM_E2E_USER_A=u1 GUOKIT_IM_E2E_TOKEN_A=... \
//   GUOKIT_IM_E2E_USER_B=u2 GUOKIT_IM_E2E_TOKEN_B=... \
//   ./gradlew :guokit-im:testDebugUnitTest --tests '*IntegrationTest*' --rerun-tasks
//
// 令牌由接入方后端签发（服务端 `POST /api/im/v1/server/users/{user_id}/token`），这里直接拿现成的。
// 撤回、对方已读两项看站点「IM 设置」：没开时对应断言跳过（用 `features()` 判断）。
//
// 与 iOS 的不可直译处：
// - 用到 SQLite 与 Context，跑在 Robolectric 上；网络是真的（OkHttp 在 JVM 上直连）。
// - 用 `runBlocking` 而非 `runTest`：要真实时间的超时，虚拟时间会让等待立刻超时。
// - iOS「流要在触发动作之前取好」在这里是 [E2EStream]：先以 `CoroutineStart.UNDISPATCHED` 启动收集并缓存，再做动作、再按条件取。
// - iOS 在 tearDown 里对每个实例都 `dispose`；这里测试中途已 `dispose` 的实例从列表里移掉，不重复 `dispose`。
package io.github.guokit.im

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File
import java.nio.file.Files
import java.util.Base64
import java.util.Date
import java.util.UUID
import java.util.concurrent.TimeUnit

private class E2EEnv(
    val base: String,
    val userA: String,
    val tokenA: String,
    val userB: String,
    val tokenB: String,
)

private fun e2eEnv(): E2EEnv {
    val raw = System.getenv("GUOKIT_IM_E2E_BASE")
    assumeTrue("没设 GUOKIT_IM_E2E_BASE，跳过真服务器集成测试", !raw.isNullOrEmpty())
    fun need(k: String): String {
        val v = System.getenv(k)
        assumeTrue("没设 $k", !v.isNullOrEmpty())
        return v!!
    }
    return E2EEnv(
        base = raw!!,
        userA = need("GUOKIT_IM_E2E_USER_A"), tokenA = need("GUOKIT_IM_E2E_TOKEN_A"),
        userB = need("GUOKIT_IM_E2E_USER_B"), tokenB = need("GUOKIT_IM_E2E_TOKEN_B"),
    )
}

private class E2ETimeout(what: String) : AssertionError("等待超时：$what")

/**
 * 对应 iOS 的「先取流」：构造时即开始收集 [flow]（UNDISPATCHED：返回时已登记），收到的全部缓存起来，
 * [wait] 再从缓存里按条件取，所以动作返回前就到的事件也不会漏。收集跑在 [scope] 里，tearDown 时一并取消。
 */
private class E2EStream<T>(scope: CoroutineScope, flow: Flow<T>) {
    private val ch = Channel<T>(Channel.UNLIMITED)

    init {
        scope.launch(start = CoroutineStart.UNDISPATCHED) { flow.collect { ch.send(it) } }
    }

    /** 在 [timeoutMs] 内等到第一个满足条件的元素。 */
    suspend fun wait(what: String, timeoutMs: Long = 10_000, pred: (T) -> Boolean = { true }): T =
        withTimeoutOrNull(timeoutMs) {
            var hit: T? = null
            for (v in ch) {
                if (pred(v)) {
                    hit = v
                    break
                }
            }
            hit
        } ?: throw E2ETimeout(what)
}

/** 轮询直到条件成立（用于没有对应事件、只能查状态的场合）。 */
private suspend fun eventually(what: String, timeoutMs: Long = 10_000, check: suspend () -> Boolean) {
    val deadline = System.currentTimeMillis() + timeoutMs
    while (System.currentTimeMillis() < deadline) {
        if (check()) return
        delay(200)
    }
    throw E2ETimeout(what)
}

/** 包一层默认的 [CentrifugeRealtime]，记下每次收到的断开码，用来核实 3500。 */
private class RecordingRealtime(url: String, token: String) : ImRealtime {
    val inner = CentrifugeRealtime(url, token)
    private val watchScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val recorded = ArrayList<Int>()

    init {
        // UNDISPATCHED：构造返回时已登记，紧接着的 connect 产生的事件不漏。
        watchScope.launch(start = CoroutineStart.UNDISPATCHED) {
            inner.events.collect { e ->
                if (e is ImRealtimeEvent.Disconnected) synchronized(recorded) { recorded.add(e.code) }
            }
        }
    }

    val codes: List<Int> get() = synchronized(recorded) { recorded.toList() }

    override val events: Flow<ImRealtimeEvent> get() = inner.events
    override fun setToken(token: String) = inner.setToken(token)
    override suspend fun connect() = inner.connect()
    override suspend fun disconnect() = inner.disconnect()
    override suspend fun close() {
        inner.close()
        watchScope.cancel()
    }
}

private class RealtimeBox {
    private val list = ArrayList<RecordingRealtime>()
    fun add(r: RecordingRealtime) = synchronized(list) { list.add(r) }
    val codes: List<Int> get() = synchronized(list) { list.flatMap { it.codes } }
}

/** 1×1 的 PNG（红点）。 */
private val tinyPNG: ByteArray = Base64.getDecoder().decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==",
)

private fun shortId(): String = UUID.randomUUID().toString().take(8)

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class IntegrationTest {
    private val dirs = ArrayList<File>()
    private val instances = ArrayList<GuokitIM>()
    private val streams = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @After
    fun tearDown() {
        streams.cancel()
        runBlocking { for (im in instances) im.dispose() }
        instances.clear()
        for (d in dirs) d.deleteRecursively()
        dirs.clear()
    }

    /** 开始收集 [flow]，之后到的事件都能 `wait` 到。 */
    private fun <T> stream(flow: Flow<T>): E2EStream<T> = E2EStream(streams, flow)

    private fun tempDir(): File = Files.createTempDirectory("guokit-im-e2e-").toFile().also { dirs.add(it) }

    /** 默认 SQLite 存储（落在给定目录）+ 默认长连接；`disconnectInBackground` 关掉，测试进程没有前后台。 */
    private fun makeIM(env: E2EEnv, token: String, dir: File, realtimeFactory: ImRealtimeFactory? = null): GuokitIM {
        val ctx = RuntimeEnvironment.getApplication()
        val im = GuokitIM(
            ImConfig(
                context = ctx,
                baseUrl = env.base,
                tokenProvider = { ImToken(token, Date(System.currentTimeMillis() + 48 * 3600_000L)) },
                store = SqliteImStore(ctx) { File(dir, sqliteFileName(it)) },
                disconnectInBackground = false,
                realtimeFactory = realtimeFactory,
            ),
        )
        instances.add(im)
        return im
    }

    /** 测试中途 `dispose` 的实例，tearDown 不再重复（第二次 `dispose` 会因门面作用域已取消而抛 CancellationException）。 */
    private suspend fun disposeNow(im: GuokitIM) {
        im.dispose()
        instances.remove(im)
    }

    /** 登录并等到 connected。 */
    private suspend fun loginConnected(im: GuokitIM, user: String) {
        val conn = stream(im.connectionFlow)
        im.login(user)
        if (im.connectionState == ImConnectionState.CONNECTED) return
        conn.wait("$user 连上") { it == ImConnectionState.CONNECTED }
    }

    private suspend fun pair(): Triple<E2EEnv, GuokitIM, GuokitIM> {
        val env = e2eEnv()
        val a = makeIM(env, env.tokenA, tempDir())
        val b = makeIM(env, env.tokenB, tempDir())
        loginConnected(a, env.userA)
        loginConnected(b, env.userB)
        return Triple(env, a, b)
    }

    // 1. Protobuf 握手真能连上 Go centrifuge。
    @Test
    fun bothConnect() = runBlocking<Unit> {
        val (env, a, b) = pair()
        assertEquals(ImConnectionState.CONNECTED, a.connectionState)
        assertEquals(ImConnectionState.CONNECTED, b.connectionState)
        assertEquals(env.userA, a.currentUserId)
    }

    // 2. 文字：B 实时收到；会话与未读正确；B 标已读后 A 看到对方已读。
    @Test
    fun textUnreadAndRead() = runBlocking<Unit> {
        val (env, a, b) = pair()
        val text = "e2e 文字 ${shortId()}"
        val gotB = stream(b.newMessageFlow)
        val sent = a.sendText(to = env.userB, text = text)
        assertEquals(ImMessageStatus.SENT, sent.status)
        assertNotNull(sent.seq)
        val got = gotB.wait("B 收到文字") { it.content["text"] == text }
        assertEquals(env.userA, got.from)
        assertFalse(got.isSelf)
        assertEquals(sent.seq, got.seq)

        val convId = got.conversationId!!
        eventually("B 的会话列表出现 A 且有未读") {
            val c = b.conversations().firstOrNull { it.id == convId } ?: return@eventually false
            c.peer.userId == env.userA && c.unread >= 1 && c.lastMessage?.seq == sent.seq
        }
        assertTrue(b.totalUnread >= 1)

        val features = a.features()
        val changedA = stream(a.conversationsChangedFlow)
        b.markRead(convId)
        val convB = b.conversations().firstOrNull { it.id == convId }
        assertEquals(0L, convB?.unread)
        if (features.readReceipt) {
            val seq = sent.seq!!
            changedA.wait("A 收到对方已读") { list ->
                list.firstOrNull { it.id == convId }?.peerReadSeq?.let { it >= seq } ?: false
            }
            println("[e2e] A 已看到对方已读")
        } else {
            println("[e2e] 站点没开对方已读，跳过已读断言")
        }
    }

    // 3. 图片：B 收到，imageUrl 取到的地址能访问（200）。
    @Test
    fun image() = runBlocking<Unit> {
        val (env, a, b) = pair()
        val gotB = stream(b.newMessageFlow)
        val sent = a.sendImage(to = env.userB, bytes = tinyPNG, filename = "e2e.png")
        assertEquals("图片发送失败：${sent.errorCode ?: ""} ${sent.errorMessage ?: ""}", ImMessageStatus.SENT, sent.status)
        val got = gotB.wait("B 收到图片") { it.type == "image" && it.id == sent.id }
        val raw = b.imageUrl(got)
        assertNotNull("imageUrl 为空", raw)
        val url = env.base.toHttpUrl().resolve(raw!!)
        assertNotNull("图片地址 $raw 解析不了", url)
        val client = OkHttpClient.Builder().callTimeout(15, TimeUnit.SECONDS).build()
        val (status, size) = withContext(Dispatchers.IO) {
            client.newCall(Request.Builder().url(url!!).build()).execute().use { it.code to (it.body?.bytes()?.size ?: 0) }
        }
        assertEquals("图片地址 $url 不可访问", 200, status)
        assertTrue(size > 0)
    }

    // 4. 撤回：B 收到 messageUpdated。
    @Test
    fun recall() = runBlocking<Unit> {
        val (env, a, b) = pair()
        assumeTrue("站点没开撤回", a.features().recallMinutes > 0)
        val gotB = stream(b.newMessageFlow)
        val sent = a.sendText(to = env.userB, text = "e2e 待撤回 ${shortId()}")
        gotB.wait("B 收到待撤回消息") { it.id == sent.id }
        val updatedB = stream(b.messageUpdatedFlow)
        a.recall(sent)
        val up = updatedB.wait("B 收到撤回") { it.id == sent.id }
        assertTrue(up.isRecalled)
        assertEquals("sender", up.recalledBy) // 撤回者角色，不是用户号
    }

    // 5. 坏令牌：最终 disconnected，断开码是 3500（换令牌重连到上限后停）。
    @Test
    fun badToken() = runBlocking<Unit> {
        val env = e2eEnv()
        val box = RealtimeBox()
        val im = makeIM(env, "bad.token", tempDir()) { url, token ->
            RecordingRealtime(url, token).also { box.add(it) }
        }
        im.login(env.userA)
        // 3500 → 换令牌重连（provider 还给坏令牌）→ 3500 …… 到上限（门面 MAX_AUTH_RETRIES = 2，首连 + 2 次重试共 3 个 3500）后停在 disconnected。
        eventually("收到 3500 且停在 disconnected", timeoutMs = 20_000) {
            box.codes.count { it == 3500 } > 2 && im.connectionState == ImConnectionState.DISCONNECTED
        }
        // 停稳了：再等一会儿不再重连。
        delay(1500)
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)
        println("[e2e] 坏令牌收到的断开码：${box.codes}")
        assertTrue("断开码：${box.codes}", box.codes.all { it == 3500 })
    }

    // 6. 退出再登录（新实例、同一个库），补拉到登出期间的消息。
    @Test
    fun coldStartCatchUp() = runBlocking<Unit> {
        val env = e2eEnv()
        val dirB = tempDir()
        val a = makeIM(env, env.tokenA, tempDir())
        val b1 = makeIM(env, env.tokenB, dirB)
        loginConnected(a, env.userA)
        loginConnected(b1, env.userB)
        // 先让 B 本地有这个会话，确认是「补拉」而不是首次拉取。
        val gotB = stream(b1.newMessageFlow)
        val first = a.sendText(to = env.userB, text = "e2e 冷启动前 ${shortId()}")
        val got = gotB.wait("B 收到冷启动前的消息") { it.id == first.id }
        val convId = got.conversationId!!
        // 打开过聊天页（记下 syncedSeq）：对账只补拉拉过消息的会话，没打开过的等打开时拉最新一页（照 Flutter）。
        b1.messages(convId)
        b1.logout()
        disposeNow(b1)

        val t1 = "e2e 离线 1 ${shortId()}"
        val t2 = "e2e 离线 2 ${shortId()}"
        val m1 = a.sendText(to = env.userB, text = t1)
        val m2 = a.sendText(to = env.userB, text = t2)
        assertEquals(ImMessageStatus.SENT, m1.status)
        assertEquals(ImMessageStatus.SENT, m2.status)

        val b2 = makeIM(env, env.tokenB, dirB)
        val newB = stream(b2.newMessageFlow)
        loginConnected(b2, env.userB)
        // 对账把补拉到的推成新消息。
        newB.wait("B 补拉到离线第 2 条") { it.id == m2.id }
        val texts = b2.messages(convId).mapNotNull { it.content["text"] as? String }
        assertTrue("补拉缺第 1 条：$texts", texts.contains(t1))
        assertTrue("补拉缺第 2 条：$texts", texts.contains(t2))
        val conv = b2.conversations().firstOrNull { it.id == convId }
        assertEquals(m2.seq, conv?.lastMessage?.seq)
        assertTrue((conv?.unread ?: 0) >= 2)
    }
}
