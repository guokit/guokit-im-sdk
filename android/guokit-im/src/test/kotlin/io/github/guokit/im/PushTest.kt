// 对应 Dart：flutter/test/push_test.dart；iOS：PushTests.swift
//
// 离线推送：设备登记与解绑、登出补发、切后台断开、通知参数解析。
// 拦 HTTP 复用 FacadeTest.kt 的 facadeClient / facadeThrows / facadeWaitUntil；FakeRealtime 见 FakeRealtime.kt。
//
// 与 Dart 的不可直译处（同 iOS）：
// - Dart 的 `pumpEventQueue()` 改成「睡 20ms + 等门面内部协程、在途解绑与同步队列排空」×3（`settle()`）；
//   解绑被闸门挡住的那条用例不能等排空，改成等到状态连上后再睡 50ms。
// - 「未解绑记录」文件放进每条用例自己的临时目录：Dart 测试里取不到应用目录、读写失败被吞掉，
//   每个实例都从空记录开始，这里与之等同。
// - Dart 断网用 `http.ClientException`，这里抛 `IOException`。
// - Dart 的 `throwsArgumentError` 改成断言抛 `ImArgumentError`；`AppLifecycleState` 改成内部的 `ImLifecycleState`。
package io.github.guokit.im

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.Request
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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
import java.util.concurrent.atomic.AtomicInteger

private fun pushRes(data: Any?, status: Int = 200, code: Any = 0L): Pair<Int, String> =
    status to ImJson.stringify(mapOf("code" to code, "message" to "ok", "data" to data))

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PushTest {
    private lateinit var im: GuokitIM
    private lateinit var dir: File
    private val gates = mutableListOf<CompletableDeferred<Unit>>()
    private val rts = Collections.synchronizedList(mutableListOf<FakeRealtime>())

    /** "方法 路径 令牌" */
    private val calls = Collections.synchronizedList(mutableListOf<String>())

    /** 返回非 null 即以它作 /devices 的响应；抛 IOException 即断网。 */
    @Volatile
    private var devices: (Request) -> Pair<Int, String>? = { null }

    @Volatile
    private var user = "A"
    private val providerCalls = AtomicInteger(0)

    @Before
    fun setUp() {
        dir = Files.createTempDirectory("guokit-push").toFile()
        val pendingDir = dir
        im = GuokitIM(
            ImConfig(
                context = RuntimeEnvironment.getApplication(),
                baseUrl = "https://x",
                tokenProvider = {
                    providerCalls.incrementAndGet()
                    ImToken("tok-$user", Date(4_070_908_800_000L))
                },
                store = MemoryImStore(),
                httpClient = facadeClient { r, _ ->
                    val path = r.url.encodedPath
                    if (path.contains("/devices")) {
                        val tok = (r.header("Authorization") ?: "").drop(7)
                        calls += "${r.method} ${path.split("/v1").last()} $tok"
                        devices(r) ?: pushRes(emptyMap<String, Any?>())
                    } else {
                        pushRes(mapOf("items" to emptyList<Any?>(), "next_cursor" to "", "has_more" to false))
                    }
                },
                realtimeFactory = { _, t -> FakeRealtime(t).also { rts += it } },
            ),
            pushPendingDirectory = { pendingDir },
        )
    }

    @After
    fun tearDown() {
        for (g in gates) g.complete(Unit)
        runBlocking { im.dispose() }
        dir.deleteRecursively()
    }

    private suspend fun settle() {
        repeat(3) {
            delay(20)
            im.idle()
        }
    }

    private suspend fun login(u: String) {
        user = u
        im.login(u)
        settle()
    }

    @Test
    fun pushPayloadParsesMapAndJsonStringNonImReturnsNull() {
        val p = ImPushPayload.tryParse(mapOf("im" to "1", "conversation_id" to "12", "conv_type" to "group", "group_id" to "g1"))!!
        assertEquals(12L, p.conversationId)
        assertEquals("group", p.type)
        assertEquals("g1", p.groupId)
        assertNull(p.peer)
        val q = ImPushPayload.tryParse("""{"im":"1","conversation_id":"7","conv_type":"service","peer":"@cs"}""")!!
        assertEquals(7L, q.conversationId)
        assertEquals("service", q.type)
        assertEquals("@cs", q.peer)
        val r = ImPushPayload.tryParse(
            mapOf(
                "title" to "张三",
                "extras" to """{"im":"1","conversation_id":"9","conv_type":"c2c","peer":"u2"}""",
            ),
        )!!
        assertEquals(9L, r.conversationId)
        assertEquals("u2", r.peer)
        assertNull(ImPushPayload.tryParse(mapOf("conversation_id" to "7")))
        assertNull(ImPushPayload.tryParse(mapOf("im" to "1")))
        assertNull(ImPushPayload.tryParse("不是 JSON"))
    }

    @Test
    fun registerBeforeLoginAutoRegistersOnConnectLogoutUnbindsWithCachedTokenNoProvider() = runBlocking<Unit> {
        facadeThrows<ImArgumentError> { im.registerPushDevice(deviceId = "d1", platform = "web") }
        im.registerPushDevice(deviceId = "d1", platform = "android")
        assertTrue("没登录只记不发", calls.isEmpty())
        login("A")
        assertEquals(listOf("POST /devices tok-A"), calls.toList())
        val before = providerCalls.get()
        im.logout()
        settle()
        assertEquals("DELETE /devices/d1 tok-A", calls.last())
        assertEquals(before, providerCalls.get())
    }

    @Test
    fun aUnbindInFlightDoesNotAffectBLoginBRegistersAfter() = runBlocking<Unit> {
        im.registerPushDevice(deviceId = "d1", platform = "ios")
        login("A")
        val gate = CompletableDeferred<Unit>().also { gates += it }
        devices = { r ->
            if (r.method == "DELETE") gate.block()
            null
        }
        im.logout()
        user = "B"
        im.login("B")
        facadeWaitUntil { im.connectionState == ImConnectionState.CONNECTED }
        delay(50)
        assertEquals("B", im.currentUserId)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
        assertEquals("B 的登记要等 A 的解绑回来", 1, calls.count { it.startsWith("POST") })
        gate.complete(Unit)
        settle()
        assertEquals(listOf("DELETE /devices/d1 tok-A", "POST /devices tok-B"), calls.drop(1))
    }

    @Test
    fun unbindNotSentRetriedWithOldTokenBeforeNextRegisterOld401Dropped() = runBlocking<Unit> {
        im.registerPushDevice(deviceId = "d1", platform = "android")
        login("A")
        devices = { r ->
            if (r.method == "DELETE") throw IOException("断网")
            null
        }
        im.logout()
        settle()
        devices = { r ->
            if (r.method == "DELETE") pushRes(emptyMap<String, Any?>(), status = 401, code = "IM_TOKEN_INVALID") else null
        }
        calls.clear()
        login("A")
        assertEquals(listOf("DELETE /devices/d1 tok-A", "POST /devices tok-A"), calls.toList())
        // 401 已丢弃：再登出、登入不会重复补发同一条
        devices = { null }
        im.logout()
        settle()
        calls.clear()
        login("A")
        assertEquals(listOf("POST /devices tok-A"), calls.toList())
    }

    @Test
    fun kickedSessionLogoutDoesNotUnbindUnregisterStopsAutoRegister() = runBlocking<Unit> {
        im.registerPushDevice(deviceId = "d1", platform = "android")
        login("A")
        rts.last().emit(ImRealtimeEvent.Disconnected(3503, "kicked"))
        settle()
        im.logout()
        settle()
        assertEquals(listOf("POST /devices tok-A"), calls.toList())

        login("A")
        im.unregisterPushDevice()
        assertEquals("DELETE /devices/d1 tok-A", calls.last())
        calls.clear()
        im.logout()
        login("A")
        assertTrue(calls.isEmpty())
    }

    @Test
    fun backgroundDisconnectsForegroundReconnectsLoginInBackgroundDoesNotConnect() = runBlocking<Unit> {
        login("A")
        assertEquals(1, rts.size)
        val rt = rts[0]
        val connects = rt.connects
        im.debugLifecycle(ImLifecycleState.PAUSED)
        settle()
        assertEquals(1, rt.disconnects)
        assertEquals(ImConnectionState.DISCONNECTED, im.connectionState)
        im.login("A")
        assertEquals("在后台不重连", connects, rt.connects)
        im.debugLifecycle(ImLifecycleState.RESUMED)
        settle()
        assertEquals(connects + 1, rt.connects)
        assertEquals(ImConnectionState.CONNECTED, im.connectionState)
    }
}
