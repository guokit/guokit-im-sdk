package uts.sdk.modules.guokitIm

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.guokit.im.GuokitIM
import io.github.guokit.im.ImApiError
import io.github.guokit.im.ImArgumentError
import io.github.guokit.im.ImConfig
import io.github.guokit.im.ImFormatError
import io.github.guokit.im.ImKickedOutError
import io.github.guokit.im.ImParseError
import io.github.guokit.im.ImStateError
import io.github.guokit.im.ImToken
import io.github.guokit.im.MemoryImStore
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicLong
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

/** 页面侧 tokenProvider 交回的错误（非 ImKickedOutError）。 */
internal class ImTokenProviderError(message: String) : Exception(message)

/**
 * Android 原生层：持有 GuokitIM，把 suspend 方法转成「完成回调交回 JSON 信封」，12 个 SharedFlow 汇到一个事件回调，
 * 令牌按 reqId 向页面侧握手取。形状见 ../interface.uts。回调一律在主线程交回。
 */
class GuokitImBridge(context: Context, configJson: String) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val main = Handler(Looper.getMainLooper())
    private val im: GuokitIM
    private var eventListener: ((String, String) -> Unit)? = null
    private var tokenListener: ((String) -> Unit)? = null
    private val pending = ConcurrentHashMap<String, CancellableContinuation<ImToken>>()
    private val seq = AtomicLong(0)

    init {
        val args = runCatching { ImArgs(configJson) }.getOrElse { ImArgs(emptyMap()) }
        im = GuokitIM(
            ImConfig(
                context = context,
                baseUrl = args.strOpt("baseUrl") ?: "",
                tokenProvider = { requestToken() },
                store = if (args.boolOpt("cache") == false) MemoryImStore() else null,
            ),
        )
        watch()
    }

    fun setEventListener(fn: (String, String) -> Unit) {
        eventListener = fn
    }

    fun setTokenListener(fn: (String) -> Unit) {
        tokenListener = fn
    }

    // MARK: - 令牌握手

    private suspend fun requestToken(): ImToken = suspendCancellableCoroutine { c ->
        val id = seq.incrementAndGet().toString()
        pending[id] = c
        c.invokeOnCancellation { pending.remove(id) }
        main.post {
            val l = tokenListener
            if (l == null) {
                pending.remove(id)?.resumeWithException(ImTokenProviderError("guokit-im：没有令牌来源"))
            } else {
                l(id)
            }
        }
    }

    fun provideToken(reqId: String, tokenJson: String?, errorJson: String?) {
        val c = pending.remove(reqId) ?: return
        if (tokenJson != null) {
            try {
                c.resume(ImToken.fromServer(ImArgs.unwrapObject(JSONObject(tokenJson))))
            } catch (e: Exception) {
                c.resumeWithException(e)
            }
            return
        }
        var name = "Error"
        var message = "获取令牌失败"
        if (errorJson != null) {
            runCatching {
                val o = JSONObject(errorJson)
                name = o.optString("name", name)
                message = o.optString("message", message)
            }
        }
        c.resumeWithException(if (name == "ImKickedOutError") ImKickedOutError(message) else ImTokenProviderError(message))
    }

    // MARK: - 事件

    private fun <T> on(flow: Flow<T>, type: String, out: (T) -> Any?) {
        scope.launch {
            flow.collect { v ->
                val json = ImJsonOut.encode(out(v))
                eventListener?.invoke(type, json)
            }
        }
    }

    private fun watch() {
        on(im.newMessageFlow, "newMessage") { ImJsonOut.message(it) }
        on(im.messageUpdatedFlow, "messageUpdated") { ImJsonOut.message(it) }
        on(im.conversationsChangedFlow, "conversations") { ImJsonOut.conversations(it) }
        on(im.totalUnreadFlow, "totalUnread") { it }
        on(im.connectionFlow, "connection") { ImJsonOut.state(it) }
        on(im.kickedOutFlow, "kickedOut") { null }
        on(im.typingFlow, "typing") { ImJsonOut.typing(it) }
        on(im.sendProgressFlow, "sendProgress") { ImJsonOut.progress(it) }
        on(im.friendRequestFlow, "friendRequest") { ImJsonOut.friendRequest(it) }
        on(im.friendsChangedFlow, "friendsChanged") { ImJsonOut.friends(it) }
        on(im.friendGroupsChangedFlow, "friendGroupsChanged") { null }
        on(im.groupChangedFlow, "groupChanged") { ImJsonOut.groupChange(it) }
    }

    // MARK: - 方法

    fun call(method: String, argsJson: String, done: (String) -> Unit) {
        scope.launch {
            val envelope = try {
                ImJsonOut.encode(mapOf("ok" to true, "data" to dispatch(method, ImArgs(argsJson))))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                ImJsonOut.encode(mapOf("ok" to false, "error" to errorJson(e)))
            }
            done(envelope)
        }
    }

    private suspend fun dispatch(method: String, a: ImArgs): Any? {
        when (method) {
            "login" -> im.login(a.str("userId"))
            "logout" -> im.logout(clearCache = a.boolOpt("clearCache") ?: false)
            "dispose" -> {
                im.dispose()
                scope.cancel()
            }
            "foreground" -> Unit // 原生 SDK 自己监听前后台
            "registerPushDevice" -> im.registerPushDevice(a.str("deviceId"), a.str("platform"), a.strOpt("appVersion"))
            "unregisterPushDevice" -> im.unregisterPushDevice()

            "conversations" -> return ImJsonOut.conversations(im.conversations())
            "conversationWith" -> return im.conversationWith(a.str("peerId"))?.let { ImJsonOut.conversation(it) }
            "conversationWithGroup" -> return im.conversationWithGroup(a.str("groupId"))?.let { ImJsonOut.conversation(it) }
            "pendingTo" -> return ImJsonOut.messages(im.pendingTo(a.str("peerId")))
            "pendingToGroup" -> return ImJsonOut.messages(im.pendingToGroup(a.str("groupId")))
            "messages" -> return ImJsonOut.messages(
                im.messages(a.long("conversationId"), a.messageOpt("before"), a.intOpt("limit") ?: 30, a.messageOpt("after")),
            )
            "searchMessages" -> return ImJsonOut.search(
                im.searchMessages(a.str("keyword"), conversationId = a.longOpt("conversationId"), cursor = a.strOpt("cursor"), limit = a.intOpt("limit") ?: 20),
            )
            "markRead" -> im.markRead(a.long("conversationId"))
            "markAllRead" -> im.markAllRead()
            "setPinned" -> im.setPinned(a.long("conversationId"), a.boolOpt("pinned") ?: false)
            "setMuted" -> im.setMuted(a.long("conversationId"), a.boolOpt("muted") ?: false)
            "clearConversation" -> im.clearConversation(a.long("conversationId"))
            "deleteConversation" -> im.deleteConversation(a.long("conversationId"))
            "recall" -> im.recall(a.message("message"))
            "sendTyping" -> im.sendTyping(a.long("conversationId"))
            "features" -> return ImJsonOut.features(im.features())

            "block" -> im.block(a.str("userId"))
            "unblock" -> im.unblock(a.str("userId"))
            "blocks" -> {
                val r = im.blocks(a.intOpt("offset"), a.intOpt("limit"))
                return mapOf("items" to r.items.map { ImJsonOut.block(it) }, "hasMore" to r.hasMore)
            }
            "searchUser" -> return im.searchUser(a.str("q"))?.let { ImJsonOut.userSearch(it) }
            "report" -> {
                val r = im.report(a.str("target"), a.str("reason"), a.strOpt("detail"), a.longs("messageIds"), a.boolOpt("block") ?: false)
                return mapOf("reportId" to r.reportId, "duplicated" to r.duplicated)
            }

            "friends" -> return ImJsonOut.friends(im.friends())
            "friend" -> return im.friend(a.str("userId"))?.let { ImJsonOut.friend(it) }
            "friendRequests" -> {
                val r = im.friendRequests(a.strOpt("box") ?: "in", a.strOpt("cursor"), a.intOpt("limit"))
                return mapOf("items" to r.items.map { ImJsonOut.friendRequest(it) }, "nextCursor" to r.nextCursor)
            }
            "addFriend" -> {
                val r = im.addFriend(a.str("target"), a.strOpt("message"), a.longOpt("cardMessageId"))
                return mapOf("status" to r.status, "requestId" to r.requestId)
            }
            "acceptFriend" -> return ImJsonOut.friend(im.acceptFriend(a.long("requestId")))
            "rejectFriend" -> im.rejectFriend(a.long("requestId"))
            "deleteFriend" -> im.deleteFriend(a.str("target"))
            "setFriend" -> return ImJsonOut.friend(im.setFriend(a.str("target"), a.strOpt("remark"), a.longs("groupIds")))
            "friendGroups" -> return im.friendGroups().map { ImJsonOut.friendGroup(it) }
            "createFriendGroup" -> return ImJsonOut.friendGroup(im.createFriendGroup(a.str("name")))
            "updateFriendGroup" -> return ImJsonOut.friendGroup(im.updateFriendGroup(a.long("id"), a.strOpt("name"), a.intOpt("sort")))
            "deleteFriendGroup" -> im.deleteFriendGroup(a.long("id"))
            "setFriendAddPolicy" -> im.setFriendAddPolicy(a.int("policy"))
            "setFriendAddByCard" -> im.setFriendAddByCard(a.boolOpt("allow") ?: throw ImArgumentError("缺少参数 allow"))

            "createGroup" -> {
                val r = im.createGroup(a.strOpt("name"), a.strOpt("avatarUrl"), a.strs("members") ?: emptyList())
                return mapOf("group" to ImJsonOut.group(r.group), "skipped" to ImJsonOut.skipped(r.skipped))
            }
            "group" -> return ImJsonOut.group(im.group(a.str("groupId")))
            "updateGroup" -> return ImJsonOut.group(
                im.updateGroup(
                    a.str("groupId"), name = a.strOpt("name"), avatarUrl = a.strOpt("avatarUrl"), notice = a.strOpt("notice"),
                    muteAll = a.boolOpt("muteAll"), inviteAdminOnly = a.boolOpt("inviteAdminOnly"),
                ),
            )
            "dismissGroup" -> im.dismissGroup(a.str("groupId"))
            "groupMembers" -> {
                val r = im.groupMembers(a.str("groupId"), a.strOpt("cursor"), a.intOpt("limit"))
                return mapOf("items" to r.items.map { ImJsonOut.member(it) }, "nextCursor" to r.nextCursor)
            }
            "addGroupMembers" -> {
                val r = im.addGroupMembers(a.str("groupId"), a.strs("userIds") ?: emptyList())
                return mapOf("added" to r.added, "skipped" to ImJsonOut.skipped(r.skipped))
            }
            "removeGroupMember" -> im.removeGroupMember(a.str("groupId"), a.str("userId"))
            "setGroupMember" -> im.setGroupMember(a.str("groupId"), a.str("userId"), a.intOpt("role"), a.intOpt("muteMinutes"))
            "quitGroup" -> im.quitGroup(a.str("groupId"))
            "transferGroup" -> im.transferGroup(a.str("groupId"), a.str("userId"))

            "csState" -> return ImJsonOut.csState(im.csState(a.strOpt("serviceId")))
            "handoffCs" -> return ImJsonOut.csState(im.handoffCs())
            "rateCs" -> im.rateCs(a.long("sessionId"), a.int("rating"), a.strOpt("comment"))
            "leaveCs" -> return im.leaveCs(a.strOpt("name"), a.strOpt("phone"), a.strOpt("email"))

            "sendText" -> return ImJsonOut.message(im.sendText(a.str("to"), a.str("text"), a.strOpt("groupId"), a.strs("at")))
            // width / height 原生没有该参数，忽略
            "sendImage" -> return ImJsonOut.message(im.sendImage(a.str("to"), ImArgs.file(a.obj("file")), a.strOpt("groupId")))
            "sendVoice" -> return ImJsonOut.message(
                im.sendVoice(a.str("to"), ImArgs.file(a.obj("file")), a.double("durationMs") / 1000, a.strOpt("groupId")),
            )
            "sendFile" -> {
                val name = a.strOpt("name") ?: (a.obj("file")?.get("name") as? String)
                return ImJsonOut.message(im.sendFile(a.str("to"), ImArgs.file(a.obj("file")), name, a.strOpt("groupId")))
            }
            "sendVideo" -> {
                val cover = a.obj("cover")?.let { ImArgs.file(it).readBytes() }
                return ImJsonOut.message(
                    im.sendVideo(
                        a.str("to"), ImArgs.file(a.obj("file")), a.double("durationMs") / 1000, a.int("width"), a.int("height"),
                        coverBytes = cover, groupId = a.strOpt("groupId"),
                    ),
                )
            }
            "sendLocation" -> return ImJsonOut.message(
                im.sendLocation(a.str("to"), a.double("lat"), a.double("lng"), a.strOpt("name"), a.strOpt("address"), a.strOpt("groupId")),
            )
            "sendUserCard" -> return ImJsonOut.message(im.sendUserCard(a.str("to"), a.str("userId"), a.strOpt("groupId")))
            "sendCustom" -> return ImJsonOut.message(im.sendCustom(a.str("to"), a.obj("data") ?: emptyMap(), a.str("desc"), a.strOpt("groupId")))
            "resend" -> return ImJsonOut.message(im.resend(a.message("message")))
            "imageUrl" -> return im.imageUrl(a.message("message"))
            "voiceUrl" -> return im.voiceUrl(a.message("message"))
            "fileUrl" -> return im.fileUrl(a.message("message"))
            "videoUrl" -> return im.videoUrl(a.message("message"))
            "videoCoverUrl" -> return im.videoCoverUrl(a.message("message"))
            else -> throw ImArgumentError("guokit-im：未知方法 $method")
        }
        return null
    }

    companion object {
        internal fun errorJson(e: Throwable): Map<String, Any?> {
            fun plain(m: String?) = mapOf("name" to "Error", "code" to null, "message" to (m ?: e.toString()), "httpStatus" to null)
            return when (e) {
                is ImApiError -> mapOf("name" to "ImApiError", "code" to e.code, "message" to e.message, "httpStatus" to e.httpStatus)
                is ImParseError -> mapOf("name" to "ImApiError", "code" to "BAD_RESPONSE", "message" to e.message, "httpStatus" to 0)
                is ImFormatError -> mapOf("name" to "ImApiError", "code" to "BAD_RESPONSE", "message" to e.message, "httpStatus" to 0)
                is ImKickedOutError -> mapOf("name" to "ImKickedOutError", "code" to null, "message" to e.message, "httpStatus" to null)
                is ImStateError, is ImArgumentError, is ImTokenProviderError -> plain(e.message)
                else -> plain(e.message)
            }
        }
    }
}
