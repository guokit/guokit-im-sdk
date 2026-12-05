// 对应 Dart：flutter/test/switch_test.dart；iOS：SwitchTests.swift
//
// 换号：同一个 GuokitIM 里 A 登出、B 登录，A 的在途请求与回调不能落到 B 身上。
// 「迟到的会话列表与消息」内存与 SQLite 两种存储都跑（SQLite 用临时目录），重叠登录用 SQLite（同 Dart）。
// 通用的 facadeClient / facadeCollect / facadeThrows 见 FacadeTest.kt。
//
// 与 Dart 的不可直译处（同 iOS）：
// - Dart 的 `pumpEventQueue()` 改成睡 50ms（`pump()`）：不等同步队列排空，A 的对账可能正卡在闸门上。
// - Dart 的 `unawaited(im.login(..))` / `unawaited(im.logout())` 改成内部的 `startLogin` / `startLogout`：只做同步前缀并返回 `Deferred`，
//   与 Dart「调用当下就执行到第一个 await」一致。
// - Dart 断言 `await im.login(...)` 一返回就已连上；这里长连接事件由另一个协程投递，先 `pump()` 再断言。
// - Dart 断网用 `http.ClientException`，这里抛 `IOException`。
// - 「登出没完又要清缓存」：Dart 两次调用之间没有挂起点；这里给假长连接加 40ms 关闭延迟，保证第一次登出还在途。
package io.github.guokit.im

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.Collections
import java.util.Date

private typealias SwitchHandler = (Request, ByteArray) -> Pair<Int, String>

private fun switchRes(data: Any?, status: Int = 200, code: Any = 0L): Pair<Int, String> =
    status to ImJson.stringify(mapOf("code" to code, "message" to "ok", "data" to data))

private fun switchConv(id: Long, peer: String): Map<String, Any?> = mapOf(
    "conversation_id" to id,
    "type" to "c2c",
    "peer" to mapOf("user_id" to peer, "nickname" to "", "avatar_url" to ""),
    "last_message" to null,
    "unread" to 1L,
    "max_seq" to 1L,
    "read_seq" to 0L,
    "last_msg_at" to "2026-11-20 10:00:00",
)

private fun switchBase(): Pair<Int, String> =
    switchRes(mapOf("items" to emptyList<Any?>(), "next_cursor" to "", "has_more" to false))

private fun switchAuth(r: Request): String = r.header("Authorization") ?: ""

/** 2099-01-01（UTC）。 */
private val switchFar = Date(4_070_908_800_000L)

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SwitchTest {
    private lateinit var im: GuokitIM
    private lateinit var store: ImStore
    private lateinit var collectScope: CoroutineScope

    @Volatile
    private var handler: SwitchHandler = { _, _ -> switchBase() }

    @Volatile
    private var provider: ImTokenProvider = { ImToken("", switchFar) }

    private val rts = Collections.synchronizedList(mutableListOf<FakeRealtime>())

    @Volatile
    private var user = "A"
    private val gates = mutableListOf<CompletableDeferred<Unit>>()
    private val dirs = mutableListOf<File>()

    private fun create(s: ImStore) {
        store = s
        user = "A"
        rts.clear()
        handler = { _, _ -> switchBase() }
        provider = { ImToken("tok-$user", switchFar) }
        im = GuokitIM(
            ImConfig(
                context = RuntimeEnvironment.getApplication(),
                baseUrl = "https://x",
                tokenProvider = { provider() },
                store = s,
                httpClient = facadeClient { r, b -> handler(r, b) },
                realtimeFactory = { _, t -> FakeRealtime(t).also { rts += it } },
            ),
        )
    }

    @Before
    fun setUp() {
        collectScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        create(MemoryImStore())
    }

    @After
    fun tearDown() {
        for (g in gates) g.complete(Unit)
        runBlocking { im.dispose() }
        collectScope.cancel()
        for (d in dirs) d.deleteRecursively()
    }

    private fun gate(): CompletableDeferred<Unit> = CompletableDeferred<Unit>().also { gates += it }

    private fun sqlite(dir: File): ImStore =
        SqliteImStore(RuntimeEnvironment.getApplication()) { File(dir, sqliteFileName(it)) }

    private fun tempDir(): File = Files.createTempDirectory("guokit-switch").toFile().also { dirs += it }

    private suspend fun pump() = delay(50)

    private suspend fun switchToB() {
        im.logout()
        user = "B"
        im.login("B")
        pump()
    }

    @Test
    fun aInflightSend401NoRetryReturnsFailedNoEvents() = runBlocking<Unit> {
        val g = gate()
        val posts = Collections.synchronizedList(mutableListOf<String>())
        handler = { r, _ ->
            if (r.method != "POST" || !r.url.encodedPath.endsWith("/messages")) {
                switchBase()
            } else {
                posts += switchAuth(r)
                g.block()
                switchRes(emptyMap<String, Any?>(), status = 401, code = "IM_TOKEN_INVALID")
            }
        }
        im.login("A")
        pump()
        val sending = async(Dispatchers.Default) { im.sendText(to = "peer", text = "A 写的") }
        pump()
        switchToB()
        val updated = collectScope.facadeCollect(im.messageUpdatedFlow)
        g.complete(Unit)
        val m = sending.await()
        pump()
        assertEquals(listOf("Bearer tok-A"), posts.toList())
        assertEquals(ImMessageStatus.FAILED, m.status)
        assertEquals("UNKNOWN", m.errorCode)
        assertTrue(updated.isEmpty())
        assertTrue(im.pendingTo("peer").isEmpty())
    }

    @Test
    fun aLateConversationsAndMessagesNotIntoBMemory() = runBlocking<Unit> {
        lateConversationsAndMessages(useSqlite = false)
    }

    @Test
    fun aLateConversationsAndMessagesNotIntoBSqlite() = runBlocking<Unit> {
        lateConversationsAndMessages(useSqlite = true)
    }

    private suspend fun lateConversationsAndMessages(useSqlite: Boolean): Unit = coroutineScope {
        if (useSqlite) {
            im.dispose()
            create(sqlite(tempDir()))
        }
        val g = gate()
        handler = { r, _ ->
            val mine = switchAuth(r) == "Bearer tok-A"
            val path = r.url.encodedPath
            if (mine && path.endsWith("/conversations")) {
                g.block()
                switchRes(mapOf("items" to listOf(switchConv(1, "friend-of-A")), "next_cursor" to ""))
            } else if (mine && path.endsWith("/conversations/1/messages")) {
                g.block()
                switchRes(mapOf("items" to emptyList<Any?>(), "has_more" to false))
            } else {
                switchBase()
            }
        }
        im.login("A")
        pump()
        val loading = async(Dispatchers.Default) { facadeThrows<ImStateError> { im.messages(1) } }
        pump()
        switchToB()
        g.complete(Unit)
        loading.await()
        pump()
        assertEquals("B", store.userId)
        assertTrue(im.conversations().isEmpty())
        assertEquals(0L, im.totalUnread)
    }

    @Test
    fun aLateKickDoesNotAffectBAndBOwnKickWorks() = runBlocking<Unit> {
        handler = { r, _ ->
            if (r.url.encodedPath.endsWith("/me")) {
                switchRes(emptyMap<String, Any?>(), status = 401, code = "IM_TOKEN_INVALID")
            } else {
                switchBase()
            }
        }
        val kicked = collectScope.facadeCollect(im.kickedOutFlow)
        im.login("A")
        pump()
        val late = CompletableDeferred<ImToken>()
        provider = { late.await() }
        val waiting = async(Dispatchers.Default) { facadeThrows<ImStateError> { im.features() } }
        pump()
        provider = { ImToken("tok-$user", switchFar) }
        switchToB()
        late.completeExceptionally(ImKickedOutError())
        waiting.await()
        rts.first().emit(ImRealtimeEvent.Disconnected(3503, "kicked"))
        pump()
        assertEquals(0, kicked.size)
        assertEquals("B", im.currentUserId)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
        rts.last().emit(ImRealtimeEvent.Disconnected(3503, "kicked"))
        pump()
        assertEquals(1, kicked.size)
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)
    }

    @Test
    fun loginBeforeLogoutFinishesNewStoreNotClosedByOldLogout() = runBlocking<Unit> {
        im.login("A")
        pump()
        im.startLogout()
        user = "B"
        im.login("B")
        pump()
        assertEquals("B", store.userId)
        assertEquals("B", im.currentUserId)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
        assertTrue(im.conversations().isEmpty())
    }

    @Test
    fun hungTokenThenLogoutAndLoginSameUserDoesNotWaitOnOld() = runBlocking<Unit> {
        val hung = gate()
        provider = {
            hung.await()
            throw ImApiError("NETWORK", "放行", 0)
        }
        im.startLogin("A")
        pump()
        im.logout()
        provider = { ImToken("tok-2", switchFar) }
        im.login("A")
        pump()
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
    }

    @Test
    fun overlappingLoginsOfDifferentUsersLastWins0ms() = runBlocking<Unit> { overlapping(0) }

    @Test
    fun overlappingLoginsOfDifferentUsersLastWins20ms() = runBlocking<Unit> { overlapping(20) }

    @Test
    fun overlappingLoginsOfDifferentUsersLastWins60ms() = runBlocking<Unit> { overlapping(60) }

    private suspend fun overlapping(delayMs: Long) {
        val dir = tempDir()
        val old = sqlite(dir) // B 在本机登录过，开库比新建的 A 快
        old.open("B")
        old.close()
        im.dispose()
        create(sqlite(dir))
        handler = { r, _ ->
            if (r.url.encodedPath.endsWith("/conversations")) {
                switchRes(mapOf("items" to listOf(switchConv(1, "friend-of-${switchAuth(r)}")), "next_cursor" to ""))
            } else {
                switchBase()
            }
        }
        user = "X"
        im.login("X")
        pump()
        rts.first().closeDelayMs = 40
        user = "A"
        val a = im.startLogin("A")
        delay(delayMs)
        user = "B"
        val b = im.startLogin("B")
        a.await()
        b.await()
        pump()
        im.idle()
        assertEquals("B", im.currentUserId)
        assertEquals("B", store.userId)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
        assertEquals(listOf("friend-of-Bearer tok-B"), im.conversations().map { it.peer.userId })
        val all = rts.toList()
        val open = all.filter { !it.closed }
        assertEquals(1, open.size)
        assertSame(all.last(), open[0])
        im.logout()
        val check = sqlite(dir)
        check.open("A")
        assertFalse(check.listConversations().map { it.peer.userId }.contains("friend-of-Bearer tok-B"))
        check.close()
    }

    @Test
    fun logoutBeforeLoginFinishesStaysLoggedOut() = runBlocking<Unit> {
        val l = im.startLogin("A")
        im.logout()
        l.await()
        pump()
        assertNull(im.currentUserId)
        assertNull(store.userId)
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)
    }

    @Test
    fun logoutUnfinishedThenClearCacheStillClears() = runBlocking<Unit> {
        handler = { r, _ ->
            if (r.url.encodedPath.endsWith("/conversations")) {
                switchRes(mapOf("items" to listOf(switchConv(1, "p")), "next_cursor" to ""))
            } else {
                switchBase()
            }
        }
        im.login("A")
        pump()
        // Dart 两次调用之间没有挂起点，旧登出必然还在途；这里两次进串行调度器之间它可能已收尾，让关连接慢一点保证在途。
        rts.first().closeDelayMs = 40
        im.startLogout()
        im.logout(clearCache = true)
        store.open("A")
        assertTrue(store.listConversations().isEmpty())
    }

    @Test
    fun aFailedMessageCannotBeResentInB() = runBlocking<Unit> {
        handler = { r, _ ->
            if (r.url.encodedPath.endsWith("/messages")) throw IOException("断网")
            switchBase()
        }
        im.login("A")
        pump()
        val m = im.sendText(to = "peer", text = "A 写的")
        assertEquals(ImMessageStatus.FAILED, m.status)
        switchToB()
        facadeThrows<ImArgumentError> { im.resend(m) }
    }

    @Test
    fun concurrentLoginSameUserOneConnectionNotLoggedInThrowsState() = runBlocking<Unit> {
        facadeThrows<ImStateError> { im.block("u2") }
        listOf(
            async(Dispatchers.Default) { im.login("A") },
            async(Dispatchers.Default) { im.login("A") },
        ).awaitAll()
        pump()
        assertEquals(1, rts.size)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
    }
}
