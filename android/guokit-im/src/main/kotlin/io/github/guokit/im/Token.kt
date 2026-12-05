// 对应 Dart：flutter/lib/src/token.dart；iOS：Token.swift
// 用户令牌管理：缓存当前令牌，并发换令牌时只调一次 `tokenProvider`。
//
// 与 Dart 的不可直译处：
// - Dart 的在途 `Future` 改用共享的 `Deferred`，跑在本类自己的作用域里：等待方被取消不会连带取消换新，
//   与 Dart / iOS 一样，其他等待方照常拿到结果。「完成后清空在途标记」用自增序号代替 `identical` 判断（同 iOS）。
// - 写回缓存在 `Deferred` 完成之前，等待方拿到结果时缓存已更新，与 Dart 一致。
// - 状态用一把 JVM 锁保护：临界区内不挂起，所以 [cached]、[clear] 可以同步调用
//   （对应 iOS 的 `cachedNow`：门面登出时同步取缓存令牌另发解绑，中间不能插挂起点）。
package io.github.guokit.im

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async

/**
 * 接入方取令牌的回调：从自家后端拿一个 IM 用户令牌。
 * 用户被封或已登出时抛 [ImKickedOutError]，其他异常视为临时失败。
 */
public typealias ImTokenProvider = suspend () -> ImToken

/** 令牌管理器。HTTP 层（401）与长连接层（断开码 3500）共用一个实例。 */
internal class TokenManager(
    private val provider: ImTokenProvider,
    /** 跑换新的作用域；不传则自建（不随调用方取消）。 */
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.Default),
) {
    companion object {
        /** 距过期不足这么久（毫秒）就视为过期，主动换新，少吃一次 401。 */
        const val EXPIRY_MARGIN_MS: Long = 60_000
    }

    private val lock = Any()
    private var token: ImToken? = null
    private var inflight: Deferred<ImToken>? = null

    /** 在途任务的序号：完成时只清掉自己那一个在途标记（对应 Dart 的 `identical(_inflight, created)`）。 */
    private var inflightSeq = 0

    /** [clear] 时自增，让清理前发出的换新结果不再写回缓存。 */
    private var generation = 0

    /** 当前缓存的令牌（可能已过期），没有为 null。只读，不触发获取。 */
    val cached: ImToken? get() = synchronized(lock) { token }

    /** 取可用令牌：有换新在途就等它；缓存为空或快过期就换新；否则直接返回缓存。 */
    suspend fun current(): String {
        val d = synchronized(lock) {
            val t = token
            if (inflight == null && t != null &&
                t.expiresAt.time > System.currentTimeMillis() + EXPIRY_MARGIN_MS
            ) {
                return t.token
            }
            startLocked()
        }
        return d.await().token
    }

    /**
     * 换新令牌。并发调用共享同一个 `Deferred`，只调一次 provider；完成（成功或失败）后清空在途标记。
     *
     * [stale]：调用方刚用过、被服务端判失效的那个令牌。若缓存里已经是别的令牌
     * （别的请求先一步换过了），直接返回缓存，不再调 provider。
     * 这样「两个请求同时 401」时，不论第二个 401 是在换新途中还是换新之后到达，都只换一次。
     *
     * provider 抛 [ImKickedOutError] 或其他异常时原样上抛，缓存保持为空。
     */
    suspend fun refresh(stale: String? = null): String {
        val d = synchronized(lock) {
            val t = token
            if (inflight == null && stale != null && t != null && t.token != stale) {
                return t.token
            }
            startLocked()
        }
        return d.await().token
    }

    /**
     * 清掉缓存（登出时调）。在途的换新不会被取消，已在等它的调用方照常拿到结果，
     * 但结果不再写回缓存。
     */
    fun clear() {
        synchronized(lock) {
            generation++
            token = null
            inflight = null
        }
    }

    /** 有在途就复用，没有就发起一次换新。调用方持锁。 */
    private fun startLocked(): Deferred<ImToken> {
        inflight?.let { return it }
        token = null
        val gen = generation
        val seq = ++inflightSeq
        // 任务体里的 finish 要拿锁，本方法返回、调用方放锁之后才写得进去，届时 inflight 已赋值。
        val d = scope.async {
            val nt = try {
                provider()
            } catch (e: Throwable) {
                finish(seq, gen, null)
                throw e
            }
            finish(seq, gen, nt)
            nt
        }
        inflight = d
        return d
    }

    private fun finish(seq: Int, gen: Int, nt: ImToken?) {
        synchronized(lock) {
            if (nt != null && gen == generation) token = nt
            if (seq == inflightSeq) inflight = null
        }
    }
}
