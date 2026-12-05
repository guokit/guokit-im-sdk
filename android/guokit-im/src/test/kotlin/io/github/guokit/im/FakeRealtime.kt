// 对应 Dart：flutter/test/fakes.dart 的 FakeRealtime；iOS：FakeRealtime.swift
// 假长连接：connect 立即发 Connected；当前令牌在 badTokens 里则发 3500。门面测试复用。
package io.github.guokit.im

import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow

class FakeRealtime(token: String) : ImRealtime {
    private val lock = Any()
    private val broadcaster = ImBroadcaster<ImRealtimeEvent>()
    private val _tokens = mutableListOf(token)
    private var _badTokens: Set<String> = emptySet()
    private var _connects = 0
    private var _disconnects = 0
    private var _closed = false
    private var _closeDelayMs = 0L

    val tokens: List<String> get() = synchronized(lock) { _tokens.toList() }
    var badTokens: Set<String>
        get() = synchronized(lock) { _badTokens }
        set(v) = synchronized(lock) { _badTokens = v }
    val connects: Int get() = synchronized(lock) { _connects }
    val disconnects: Int get() = synchronized(lock) { _disconnects }
    val closed: Boolean get() = synchronized(lock) { _closed }

    /** close 时额外等待的毫秒数。 */
    var closeDelayMs: Long
        get() = synchronized(lock) { _closeDelayMs }
        set(v) = synchronized(lock) { _closeDelayMs = v }

    /** 当前正在收集 events 的订阅数（测试据此等收集登记完成）。 */
    val subscriberCount: Int get() = broadcaster.subscriberCount

    fun emit(e: ImRealtimeEvent) = broadcaster.emit(e)

    override val events: Flow<ImRealtimeEvent> get() = broadcaster.flow()

    override fun setToken(token: String) {
        synchronized(lock) { _tokens.add(token) }
    }

    override suspend fun connect() {
        val bad = synchronized(lock) {
            _connects++
            _badTokens.contains(_tokens.lastOrNull() ?: "")
        }
        emit(if (bad) ImRealtimeEvent.Disconnected(3500, "token") else ImRealtimeEvent.Connected)
    }

    override suspend fun disconnect() {
        synchronized(lock) { _disconnects++ }
        emit(ImRealtimeEvent.Disconnected(0, "disconnect"))
    }

    override suspend fun close() {
        val d = synchronized(lock) {
            _closed = true
            _closeDelayMs
        }
        if (d > 0) delay(d)
    }
}
