// 对应 Dart：flutter/lib/src/realtime.dart（Dart 侧无单独测试）；iOS：RealtimeTests.swift
// 测映射、getter 超时、回调拷贝与假实现。推送解析用到 org.json，跑在 Robolectric 上。
package io.github.guokit.im

import io.github.centrifugal.centrifuge.ConnectingEvent
import io.github.centrifugal.centrifuge.ConnectionTokenEvent
import io.github.centrifugal.centrifuge.ConnectionTokenGetter
import io.github.centrifugal.centrifuge.DisconnectedEvent
import io.github.centrifugal.centrifuge.ServerPublicationEvent
import io.github.centrifugal.centrifuge.UnauthorizedException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RealtimeTest {
    /** 先登记收集（UNDISPATCHED），再执行 [action]，取前 n 个事件，最多等 2 秒。 */
    private suspend fun take(n: Int, from: Flow<ImRealtimeEvent>, action: suspend () -> Unit = {}): List<ImRealtimeEvent> =
        withTimeout(2000) {
            val got = async(start = CoroutineStart.UNDISPATCHED) { from.take(n).toList() }
            action()
            got.await()
        }

    // MARK: 断开码映射

    @Test
    fun `onConnecting 的码一律成 Connecting`() {
        // 要重连的码只在 onConnecting 出现，一律成 Connecting。
        for (code in listOf(0, 1, 2, 3000, 3499, 4000, 5000)) {
            assertEquals(ImRealtimeEvent.Connecting, mapRealtimeEvent(CentrifugeRawEvent.Connecting(code, "x")))
        }
        assertEquals(ImRealtimeEvent.Connected, mapRealtimeEvent(CentrifugeRawEvent.Connected))
    }

    @Test
    fun `onDisconnected 原样带出码与原因`() {
        assertEquals(
            ImRealtimeEvent.Disconnected(3500, "invalid token"),
            mapRealtimeEvent(CentrifugeRawEvent.Disconnected(3500, "invalid token")),
        )
        assertEquals(
            ImRealtimeEvent.Disconnected(3503, "force disconnect"),
            mapRealtimeEvent(CentrifugeRawEvent.Disconnected(3503, "force disconnect")),
        )
        assertEquals(
            ImRealtimeEvent.Disconnected(0, "disconnect called"),
            mapRealtimeEvent(CentrifugeRawEvent.Disconnected(0, "disconnect called")),
        )
    }

    @Test
    fun `推送解码，解析不了或不是对象的丢弃`() {
        val ok = """{"event":"message","data":{"id":12,"text":"你好"}}""".toByteArray()
        assertEquals(
            ImRealtimeEvent.Publication(mapOf("event" to "message", "data" to mapOf("id" to 12L, "text" to "你好"))),
            mapRealtimeEvent(CentrifugeRawEvent.Publication(ok)),
        )
        assertNull(mapRealtimeEvent(CentrifugeRawEvent.Publication("not json".toByteArray())))
        assertNull(mapRealtimeEvent(CentrifugeRawEvent.Publication("[1,2]".toByteArray())))
    }

    @Test
    fun `长连接地址推导`() {
        assertEquals("wss://im.example.com/api/im/v1/connect/websocket", imWebSocketUrl("https://im.example.com"))
        assertEquals(
            "ws://127.0.0.1:8080/base/api/im/v1/connect/websocket",
            imWebSocketUrl("http://127.0.0.1:8080/base/"),
        )
    }

    // MARK: 回调拷贝

    @Test
    fun `监听器把回调拷进事件流`() = runBlocking<Unit> {
        val b = ImBroadcaster<ImRealtimeEvent>()
        val proxy = CentrifugeListenerProxy(b)
        val got = take(4, b.flow()) {
            proxy.onConnecting(null, ConnectingEvent(1, "transport closed"))
            proxy.onConnected(null, null)
            proxy.onPublication(null, publication("bad"))
            proxy.onPublication(null, publication("""{"event":"read"}"""))
            proxy.onDisconnected(null, DisconnectedEvent(3500, "invalid token"))
        }
        assertEquals(
            listOf(
                ImRealtimeEvent.Connecting,
                ImRealtimeEvent.Connected,
                ImRealtimeEvent.Publication(mapOf("event" to "read")),
                ImRealtimeEvent.Disconnected(3500, "invalid token"),
            ),
            got,
        )
    }

    @Test
    fun `广播多订阅与结束`() = runBlocking<Unit> {
        val b = ImBroadcaster<ImRealtimeEvent>()
        val s1 = async(start = CoroutineStart.UNDISPATCHED) { b.flow().toList() }
        val s2 = async(start = CoroutineStart.UNDISPATCHED) { b.flow().toList() }
        assertEquals(2, b.subscriberCount)
        b.emit(ImRealtimeEvent.Connected)
        b.finish()
        b.emit(ImRealtimeEvent.Connecting) // 结束后丢弃
        withTimeout(2000) {
            assertEquals(listOf(ImRealtimeEvent.Connected), s1.await())
            assertEquals(listOf(ImRealtimeEvent.Connected), s2.await())
            assertEquals(0, b.flow().toList().size)
        }
        assertEquals(0, b.subscriberCount)
    }

    @Test
    fun `close 结束事件流，未连接也不卡`() = runBlocking<Unit> {
        val rt = CentrifugeRealtime("ws://127.0.0.1:9/x", "t")
        val s = async(start = CoroutineStart.UNDISPATCHED) { rt.events.toList() }
        withTimeout(3000) {
            rt.close()
            assertEquals(0, s.await().size)
        }
    }

    // MARK: getter 超时

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private suspend fun callGetter(g: ConnectionTokenGetter): Pair<Throwable?, String?> {
        val d = CompletableDeferred<Pair<Throwable?, String?>>()
        g.getConnectionToken(ConnectionTokenEvent()) { e, t -> d.complete(e to t) }
        return withTimeout(3000) { d.await() }
    }

    @Test
    fun `getter 成功`() = runBlocking<Unit> {
        val r = callGetter(makeCentrifugeTokenGetter({ "t2" }, 1000, scope))
        assertNull(r.first)
        assertEquals("t2", r.second)
    }

    @Test
    fun `getter 不理会取消也照样超时`() = runBlocking<Unit> {
        // 一个不理会取消、长时间不返回的 getter：没有硬超时的话回调要等它结束。
        val release = CompletableDeferred<Unit>()
        val g = makeCentrifugeTokenGetter({
            withContext(NonCancellable) { release.await() }
            "late"
        }, 100, scope)
        val start = System.currentTimeMillis()
        val r = callGetter(g)
        assertTrue(System.currentTimeMillis() - start < 1500)
        val e = r.first
        assertTrue("应超时失败，实际 $r", e is ImApiError && e.isNetwork)
        release.complete(Unit)
    }

    @Test
    fun `getter 抛被踢映射成 UnauthorizedException`() = runBlocking<Unit> {
        val r = callGetter(makeCentrifugeTokenGetter({ throw ImKickedOutError() }, 1000, scope))
        assertTrue("应映射为 UnauthorizedException，实际 ${r.first}", r.first is UnauthorizedException)
    }

    @Test
    fun `getter 其他错误原样上抛`() = runBlocking<Unit> {
        val r = callGetter(makeCentrifugeTokenGetter({ throw ImApiError("IM_INTERNAL", "x", 500) }, 1000, scope))
        assertEquals("IM_INTERNAL", (r.first as? ImApiError)?.code)
    }

    // MARK: 假实现

    @Test
    fun `假长连接`() = runBlocking<Unit> {
        val rt = FakeRealtime("t1")
        rt.badTokens = setOf("t1")
        val got = take(3, rt.events) {
            rt.connect()
            rt.setToken("t2")
            rt.connect()
            rt.disconnect()
        }
        assertEquals(
            listOf(
                ImRealtimeEvent.Disconnected(3500, "token"),
                ImRealtimeEvent.Connected,
                ImRealtimeEvent.Disconnected(0, "disconnect"),
            ),
            got,
        )
        assertEquals(listOf("t1", "t2"), rt.tokens)
        assertEquals(2, rt.connects)
        assertEquals(1, rt.disconnects)
        rt.close()
        assertTrue(rt.closed)
    }

    /** ServerPublicationEvent 的 setData 是包内可见，测试经反射构造。 */
    private fun publication(text: String): ServerPublicationEvent {
        val e = ServerPublicationEvent()
        val m = ServerPublicationEvent::class.java.getDeclaredMethod("setData", ByteArray::class.java)
        m.isAccessible = true
        m.invoke(e, text.toByteArray())
        return e
    }
}
