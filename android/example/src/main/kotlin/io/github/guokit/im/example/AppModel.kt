package io.github.guokit.im.example

import android.app.Application
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import io.github.guokit.im.GuokitIM
import io.github.guokit.im.ImConfig
import io.github.guokit.im.ImConnectionState
import io.github.guokit.im.ImConversation
import io.github.guokit.im.ImFeatures
import io.github.guokit.im.ImToken
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import java.util.Date

/** 全局状态：持有一个 [GuokitIM]，把事件流转成界面能直接用的 Compose 状态。放在 ViewModel 里，转屏不丢。 */
class AppModel(app: Application) : AndroidViewModel(app) {
    var im: GuokitIM? by mutableStateOf(null)
        private set
    var me: String? by mutableStateOf(null)
        private set
    var connection: ImConnectionState by mutableStateOf(ImConnectionState.DISCONNECTED)
        private set
    var conversations: List<ImConversation> by mutableStateOf(emptyList())
        private set
    var totalUnread: Long by mutableLongStateOf(0)
        private set
    var features: ImFeatures? by mutableStateOf(null)
        private set
    var error: String? by mutableStateOf(null)

    var busy: Boolean by mutableStateOf(false)
        private set

    private var watchers: List<Job> = emptyList()

    /** 界面调用：在 viewModelScope 里登录，页面切走也不会被取消。 */
    fun startLogin(baseUrl: String, userId: String, token: String) {
        if (busy) return
        busy = true
        viewModelScope.launch {
            try {
                login(baseUrl, userId, token)
            } finally {
                busy = false
            }
        }
    }

    fun startLogout() {
        viewModelScope.launch { logout() }
    }

    /** 登录：令牌由接入方后端签发，示例里手填。正式 App 在 tokenProvider 里调自家后端。 */
    private suspend fun login(baseUrl: String, userId: String, token: String) {
        logout()
        val im = GuokitIM(
            ImConfig(
                context = getApplication(),
                baseUrl = baseUrl,
                // 示例没有后端可调，手填的令牌一直用到它过期；过期后服务端断开（3500），回登录页换一个即可。
                tokenProvider = { ImToken(token, Date(System.currentTimeMillis() + 7L * 24 * 3600_000)) },
            ),
        )
        this.im = im
        watch(im)
        try {
            im.login(userId)
            me = userId
            conversations = im.conversations()
            features = try {
                im.features()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                null
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = "登录失败：$e"
            logout()
        }
    }

    private suspend fun logout() {
        watchers.forEach { it.cancel() }
        watchers = emptyList()
        im?.let {
            try {
                it.logout()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
            }
            it.dispose()
        }
        im = null
        me = null
        conversations = emptyList()
        totalUnread = 0
        connection = ImConnectionState.DISCONNECTED
        features = null
    }

    /** 发送、撤回、重发跑在 viewModelScope 里：离开聊天页不取消进行中的发送（同 iOS 的 Task）。 */
    fun launch(block: suspend CoroutineScope.() -> Unit): Job = viewModelScope.launch(block = block)

    fun conversation(id: Long?): ImConversation? = id?.let { cid -> conversations.firstOrNull { it.id == cid } }

    private fun watch(im: GuokitIM) {
        // 在登录前开始收集，UNDISPATCHED 保证 launch 返回时已登记：连上、首个快照都不会漏（SharedFlow 不回放历史）。
        fun go(block: suspend () -> Unit) = viewModelScope.launch(start = CoroutineStart.UNDISPATCHED) { block() }
        watchers = listOf(
            go { im.connectionFlow.collect { connection = it } },
            go { im.conversationsChangedFlow.collect { conversations = it } },
            go { im.totalUnreadFlow.collect { totalUnread = it } },
            go {
                im.kickedOutFlow.collect {
                    error = "账号已在别处登录或被封禁"
                    startLogout() // 另起协程：logout 会取消包括本协程在内的全部收集
                }
            },
        )
    }

    override fun onCleared() {
        // Activity 真正结束（不是转屏）时释放；viewModelScope 已取消，另起一个协程收尾。
        val im = im ?: return
        MainScope().launch {
            im.dispose()
        }
    }
}

val ImConnectionState.label: String
    get() = when (this) {
        ImConnectionState.CONNECTED -> "已连接"
        ImConnectionState.CONNECTING -> "连接中…"
        ImConnectionState.DISCONNECTED -> "未连接"
    }

val ImConversation.title: String
    get() {
        group?.let { g -> return g.name.ifEmpty { "群聊 ${g.groupId}" } }
        if (peer.remark.isNotEmpty()) return peer.remark
        return peer.nickname.ifEmpty { peer.userId }
    }
