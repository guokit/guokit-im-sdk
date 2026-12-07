// 对应 Dart：flutter/lib/src/api.dart；iOS：Api.swift
// IM 客户端 HTTP 接口（接入文档 §5）。
//
// 只做传输：拼前缀、带令牌、解析响应包、401 换令牌重试一次。
// 返回值约定：
// - 不依赖当前用户就能解析的，直接转模型：`me` → `ImPeer`、`conversations` → `ImConversation`、`blocks` → `ImBlockItem`；
// - 消息相关（`sendMessage`、`messages`）返回服务端原始对象（[ImRawMap]），
//   因为推导 `to` 需要当前用户与会话对方，由上层调 `ImMessage.fromServer(m, me)`。
//
// 与 Dart 的不可直译处：
// - Dart 的 record 返回值改成内部 data class（`ApiPage` 等，见文件末尾）；原始 Map 改成 [ImRawMap]（整数是 Long）。
// - Dart 的 `http.Client` 注入点改成注入 `OkHttpClient`（测试用 `Interceptor` 拦截，对应 Dart 的 `MockClient`）。
// - 超时：Dart 是「不再等、底层请求不中断」；这里超时会取消底层请求（同 iOS）。对调用方都是抛 `NETWORK`。
//   另把这次请求的读写空闲超时放宽到「总超时 + 5 秒」，让总超时先到，错误信息一致（同 iOS 的 timeoutInterval）。
// - 上传：Dart 的 `Stream<List<int>>` 改成 `InputStream`；multipart 请求体自己拼（格式同 Dart http 包与 iOS），
//   包成一次性的 `RequestBody` 在 OkHttp 线程上边读边写，进度按「文件字节已写给 OkHttp」报
//   （与 Dart 一样只算文件部分，换令牌重发时从头计）。`onProgress` 在 OkHttp 的线程上调用。
// - Dart 的 `StateError('已登出')` 改成 `ImStateError.loggedOut`，`ArgumentError` 改成 `ImArgumentError`（都在 Errors.kt）。
package io.github.guokit.im

import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okio.BufferedSink
import org.json.JSONTokener
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds

/** 服务端原始对象。 */
internal typealias ImRawMap = Map<String, Any?>

/** 要上传的内容：字节数与输入流。每次尝试（含换令牌重发）都重新取，流只能读一次；读完由上传层关闭。 */
internal class ImUploadBody(val length: Long, val stream: InputStream) {
    companion object {
        /** 内存里的字节（对应 Dart sender 的 `_bytesBody`）。上传层按 64KB 一块读，进度看得出变化。 */
        fun bytes(data: ByteArray): ImUploadBody = ImUploadBody(data.size.toLong(), data.inputStream())
    }
}

internal class ImApi(
    baseUrl: String,
    private val tokens: TokenManager,
    /** 测试注入点；不传则自建一个，[close] 时只关自建的。 */
    client: OkHttpClient? = null,
    /** 单次请求（发出到读完响应体）的超时，超时抛 `ImApiError("NETWORK", …, 0)`。 */
    val timeout: Duration = 15.seconds,
    /** 上传图片、语音的超时：图片最大 8MB，慢网下 15 秒不够。 */
    val uploadTimeout: Duration = 60.seconds,
    /** 上传文件、视频的超时。 */
    val mediaUploadTimeout: Duration = 5.minutes,
) {
    companion object {
        const val PREFIX: String = "/api/im/v1"

        /** 客服接口前缀（接入文档 §10.4、§10.5），鉴权与 IM 客户端接口相同。 */
        const val CS_PREFIX: String = "/api/imcs/v1"

        private val JSON_TYPE: MediaType = "application/json; charset=utf-8".toMediaType()

        /** 对应 Dart `Uri.encodeComponent`：保留 `A-Za-z0-9-_.!~*'()`。 */
        fun enc(s: String): String = percentEncode(s, COMPONENT_SAFE, spaceAsPlus = false)

        /** 对应 Dart `Uri.encodeQueryComponent`：保留 `A-Za-z0-9-._~*`，空格编成 `+`。 */
        fun encQuery(s: String): String = percentEncode(s, QUERY_SAFE, spaceAsPlus = true)

        private const val ALNUM = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
        private const val COMPONENT_SAFE = "$ALNUM-_.!~*'()"
        private const val QUERY_SAFE = "$ALNUM-._~*"
        private const val HEX = "0123456789ABCDEF"

        private fun percentEncode(s: String, safe: String, spaceAsPlus: Boolean): String {
            val sb = StringBuilder()
            for (b in s.toByteArray(Charsets.UTF_8)) {
                val c = b.toInt() and 0xff
                when {
                    c < 0x80 && safe.indexOf(c.toChar()) >= 0 -> sb.append(c.toChar())
                    spaceAsPlus && c == 0x20 -> sb.append('+')
                    else -> sb.append('%').append(HEX[c shr 4]).append(HEX[c and 0xf])
                }
            }
            return sb.toString()
        }

        /** multipart 头里的文件名：与 Dart http 包一致，只转义换行与双引号，其余 UTF-8 原样。 */
        private fun headerEscape(s: String): String =
            s.replace("\r\n", "%0D%0A").replace("\r", "%0D").replace("\n", "%0A").replace("\"", "%22")

        /** 对应 Dart 的 `code.toString()`。 */
        private fun codeString(v: Any?): String = when (v) {
            null -> "null"
            is Map<*, *>, is List<*> -> ImJson.toOrg(v).toString()
            else -> v.toString()
        }
    }

    private val base: String = baseUrl.removeSuffix("/")
    private val client: OkHttpClient = client ?: OkHttpClient()
    private val ownsClient: Boolean = client == null

    /** 按超时派生的客户端（共用连接池与线程池），只改读写空闲超时。 */
    private val derived = ConcurrentHashMap<Duration, OkHttpClient>()

    /** `GET /me`：当前用户，可用作令牌自检。 */
    suspend fun me(): ImPeer = ImPeer.fromServer(F.obj(json("GET", "/me")))

    /** `GET /me` 的站点开关。 */
    suspend fun features(): ImFeatures = ImFeatures.fromServer(F.obj(json("GET", "/me")))

    /** `POST /messages/{id}/recall`：撤回，返回撤回后的消息对象（原始对象）。 */
    suspend fun recall(messageId: Long): ImRawMap = F.map(json("POST", "/messages/$messageId/recall"))

    /** `GET /recalls`：撤回增量一页，`items` 每项含 `conversation_id` / `message_id` / `seq` / `message`。 */
    suspend fun recalls(cursor: String? = null, limit: Int? = null): ApiDelta {
        val d = F.map(json("GET", "/recalls", query = page(cursor, limit)))
        return ApiDelta(F.maps(d, "items"), J.str(d, "next_cursor"), J.bool(d, "has_more"))
    }

    /** `GET /messages/search`：搜消息一页，`items` 每项含 `conversation_id` 与服务端原始 `message`。 */
    suspend fun searchMessages(
        keyword: String,
        conversationId: Long? = null,
        cursor: String? = null,
        limit: Int? = null,
    ): ApiPage<ImRawMap> {
        val q = mutableListOf("keyword" to keyword)
        if (conversationId != null) q += "conversation_id" to "$conversationId"
        q += page(cursor, limit)
        val d = F.map(json("GET", "/messages/search", query = q))
        return ApiPage(F.maps(d, "items"), F.cursor(d))
    }

    /** `POST /conversations/{id}/typing`：正在输入。 */
    suspend fun typing(conversationId: Long) {
        json("POST", "/conversations/$conversationId/typing")
    }

    /**
     * `POST /messages`：发消息，返回服务端消息对象（原始对象）。
     *
     * 业务失败（`IM_USER_NOT_FOUND` / `IM_BLOCKED` / `IM_RATE_LIMITED` 等）抛 [ImApiError]，
     * 状态映射交给发送层（spec §3.5）。
     *
     * 发群消息时 [to] 传空串、[groupId] 传群号。
     */
    suspend fun sendMessage(
        to: String,
        type: String,
        content: Map<String, Any?>,
        clientMsgId: String,
        groupId: String? = null,
    ): ImRawMap {
        val body = LinkedHashMap<String, Any?>()
        if (groupId != null) body["group_id"] = groupId else body["to"] = to
        body["type"] = type
        body["content"] = content
        body["client_msg_id"] = clientMsgId
        return F.map(json("POST", "/messages", body = body))
    }

    /**
     * `POST /upload`：上传图片、语音、文件或视频（multipart 字段 `file`，[kind] 为 `image` / `voice` / `file` / `video`）。
     * 服务端按内容识别格式，文件另核 [filename] 的扩展名与内容对得上。
     *
     * [open] 每次尝试都调一次，抛的异常原样上抛。[onProgress] 报已写出的文件字节数与总字节数，换令牌重发时从头计；
     * 在 OkHttp 的线程上调用。
     */
    suspend fun upload(
        open: suspend () -> ImUploadBody,
        filename: String,
        kind: String = "image",
        onProgress: ((sent: Long, total: Long) -> Unit)? = null,
    ): ApiUploaded {
        val url = uri("/upload")
        val t = if (kind == "file" || kind == "video") mediaUploadTimeout else uploadTimeout
        val raw = send(t) { token ->
            val body = open()
            val boundary = "guokit-im-boundary-" + UUID.randomUUID().toString().replace("-", "")
            val fn = headerEscape(filename)
            val head = "--$boundary\r\ncontent-disposition: form-data; name=\"kind\"\r\n\r\n$kind\r\n"
            val filePart = "--$boundary\r\ncontent-type: application/octet-stream\r\n"
            val disp = "content-disposition: form-data; name=\"file\"; filename=\"$fn\"\r\n\r\n"
            val pre = (head + filePart + disp).toByteArray(Charsets.UTF_8)
            val epi = "\r\n--$boundary--\r\n".toByteArray(Charsets.UTF_8)
            val type = "multipart/form-data; boundary=$boundary".toMediaType()
            request(url, token).post(UploadRequestBody(type, pre, body, epi, onProgress)).build()
        }
        val d = F.map(raw)
        return ApiUploaded(J.long(d, "attachment_id"), J.str(d, "url"), J.str(d, "ticket"))
    }

    /** `GET /conversations`：会话列表一页。`nextCursor` 为 null 表示没有下一页（服务端回的是空串）。 */
    suspend fun conversations(cursor: String? = null, limit: Int? = null): ApiPage<ImConversation> {
        val d = F.map(json("GET", "/conversations", query = page(cursor, limit)))
        return ApiPage(F.list(d, "items").map { ImConversation.fromServer(F.obj(it)) }, F.cursor(d))
    }

    /** `GET /unread`：总未读。 */
    suspend fun unread(): Long = J.long(F.map(json("GET", "/unread")), "total")

    /**
     * `GET /conversations/{id}/messages`：[afterSeq] 补拉、[beforeSeq] 翻历史、都不传为最新一页，
     * 只能传一个。`items` 为服务端原始消息对象，按 seq 升序。
     */
    suspend fun messages(
        conversationId: Long,
        afterSeq: Long? = null,
        beforeSeq: Long? = null,
        limit: Int? = null,
    ): ApiMore<ImRawMap> {
        if (afterSeq != null && beforeSeq != null) {
            throw ImArgumentError("afterSeq 与 beforeSeq 只能传一个")
        }
        val q = mutableListOf<Pair<String, String>>()
        if (afterSeq != null) q += "after_seq" to "$afterSeq"
        if (beforeSeq != null) q += "before_seq" to "$beforeSeq"
        if (limit != null) q += "limit" to "$limit"
        val d = F.map(json("GET", "/conversations/$conversationId/messages", query = q))
        return ApiMore(F.maps(d, "items"), J.bool(d, "has_more"))
    }

    /** `POST /conversations/{id}/read`：标已读到 [seq]（只进不退）。`readCseq` 老服务端为 null。 */
    suspend fun markRead(conversationId: Long, seq: Long): ApiRead {
        val d = F.map(json("POST", "/conversations/$conversationId/read", body = mapOf("seq" to seq)))
        return ApiRead(J.long(d, "read_seq"), J.longOpt(d, "read_cseq"), J.long(d, "unread"))
    }

    /** `POST /conversations/read-all`：一键清全部未读，返回实际变更的会话数。 */
    suspend fun markAllRead(): Long = J.long(F.map(json("POST", "/conversations/read-all")), "updated")

    /**
     * `PUT /conversations/{id}/settings`：改置顶 / 免打扰，至少给一个。
     * 这里与 [clearConversation]、[deleteConversation] 都返回会话设置的原始对象（接入文档 §5.10），由同步层应用。
     */
    suspend fun setConversationSettings(conversationId: Long, pinned: Boolean? = null, muted: Boolean? = null): ImRawMap {
        val body = LinkedHashMap<String, Any?>()
        if (pinned != null) body["pinned"] = pinned
        if (muted != null) body["muted"] = muted
        return F.map(json("PUT", "/conversations/$conversationId/settings", body = body))
    }

    /** `POST /conversations/{id}/clear`：清空本人这一侧的记录。 */
    suspend fun clearConversation(conversationId: Long): ImRawMap =
        F.map(json("POST", "/conversations/$conversationId/clear"))

    /** `DELETE /conversations/{id}`：删除会话（清空 + 从本人列表隐藏）。 */
    suspend fun deleteConversation(conversationId: Long): ImRawMap =
        F.map(json("DELETE", "/conversations/$conversationId"))

    /**
     * `GET /conversations/changes`：会话设置增量补齐一页，含已删除（`visible: false`）的会话。
     * 没有新修改时 `nextCursor` 就是传入值；从没改过设置时为空串。
     */
    suspend fun conversationChanges(cursor: String? = null, limit: Int? = null): ApiDelta {
        val d = F.map(json("GET", "/conversations/changes", query = page(cursor, limit)))
        return ApiDelta(F.maps(d, "items"), J.str(d, "next_cursor"), J.bool(d, "has_more"))
    }

    /** `PUT /blocks/{target}`：拉黑（幂等）。 */
    suspend fun block(target: String) {
        json("PUT", "/blocks/${enc(target)}")
    }

    /** `DELETE /blocks/{target}`：解除拉黑（幂等）。 */
    suspend fun unblock(target: String) {
        json("DELETE", "/blocks/${enc(target)}")
    }

    /** `GET /friends`：好友一页，按 user_id 升序；nextCursor 为 null 即没有下一页。 */
    suspend fun friends(cursor: String? = null, limit: Int? = null): ApiPage<ImFriend> {
        val d = F.map(json("GET", "/friends", query = page(cursor, limit)))
        return ApiPage(F.list(d, "items").map { ImFriend.fromServer(F.obj(it)) }, F.cursor(d))
    }

    /** `POST /friends`：加好友。status 为 friend 或 pending。带 [cardMessageId] 时按通过名片加（`source: card`）。 */
    suspend fun addFriend(target: String, message: String? = null, cardMessageId: Long? = null): ApiAddFriend {
        val body = linkedMapOf<String, Any?>("target" to target)
        if (!message.isNullOrEmpty()) body["message"] = message
        if (cardMessageId != null) {
            body["source"] = "card"
            body["card_message_id"] = cardMessageId
        }
        val d = F.map(json("POST", "/friends", body = body))
        return ApiAddFriend(J.str(d, "status"), J.longOpt(d, "request_id"))
    }

    suspend fun deleteFriend(target: String) {
        json("DELETE", "/friends/${enc(target)}")
    }

    suspend fun setFriend(target: String, remark: String? = null, groupIds: List<Long>? = null): ImFriend {
        val body = LinkedHashMap<String, Any?>()
        if (remark != null) body["remark"] = remark
        if (groupIds != null) body["group_ids"] = groupIds
        return ImFriend.fromServer(F.map(json("PUT", "/friends/${enc(target)}", body = body)))
    }

    suspend fun friendRequests(box: String, cursor: String? = null, limit: Int? = null): ApiPage<ImFriendRequest> {
        val d = F.map(json("GET", "/friend-requests", query = listOf("box" to box) + page(cursor, limit)))
        return ApiPage(F.list(d, "items").map { ImFriendRequest.fromServer(F.obj(it)) }, F.cursor(d))
    }

    suspend fun acceptFriend(requestId: Long): ImFriend =
        ImFriend.fromServer(F.map(json("POST", "/friend-requests/$requestId/accept")))

    suspend fun rejectFriend(requestId: Long) {
        json("POST", "/friend-requests/$requestId/reject")
    }

    suspend fun friendGroups(): List<ImFriendGroup> {
        val d = F.map(json("GET", "/friend-groups"))
        return F.list(d, "items").map { ImFriendGroup.fromServer(F.obj(it)) }
    }

    suspend fun createFriendGroup(name: String): ImFriendGroup =
        ImFriendGroup.fromServer(F.map(json("POST", "/friend-groups", body = mapOf("name" to name))))

    suspend fun updateFriendGroup(id: Long, name: String? = null, sort: Int? = null): ImFriendGroup {
        val body = LinkedHashMap<String, Any?>()
        if (name != null) body["name"] = name
        if (sort != null) body["sort"] = sort
        return ImFriendGroup.fromServer(F.map(json("PUT", "/friend-groups/$id", body = body)))
    }

    suspend fun deleteFriendGroup(id: Long) {
        json("DELETE", "/friend-groups/$id")
    }

    suspend fun setFriendAddPolicy(policy: Int) {
        json("PUT", "/me/friend-settings", body = mapOf("add_policy" to policy))
    }

    suspend fun setFriendAddByCard(allow: Boolean) {
        json("PUT", "/me/friend-settings", body = mapOf("add_by_card" to allow))
    }

    /** `POST /reports`：举报用户。不传的可选项不发。 */
    suspend fun report(
        target: String,
        reason: String,
        detail: String? = null,
        messageIds: List<Long>? = null,
        block: Boolean = false,
    ): ApiReport {
        val body = linkedMapOf<String, Any?>("target" to target, "reason" to reason)
        if (!detail.isNullOrEmpty()) body["detail"] = detail
        if (!messageIds.isNullOrEmpty()) body["message_ids"] = messageIds
        if (block) body["block"] = true
        val d = F.map(json("POST", "/reports", body = body))
        return ApiReport(J.long(d, "report_id"), J.bool(d, "duplicated"))
    }

    /** `GET /blocks`：我的黑名单一页，按拉黑时间倒序。 */
    suspend fun blocks(offset: Int? = null, limit: Int? = null): ApiMore<ImBlockItem> {
        val q = mutableListOf<Pair<String, String>>()
        if (offset != null) q += "offset" to "$offset"
        if (limit != null) q += "limit" to "$limit"
        val d = F.map(json("GET", "/blocks", query = q))
        return ApiMore(F.list(d, "items").map { ImBlockItem.fromServer(F.obj(it)) }, J.bool(d, "has_more"))
    }

    /** `GET /users/search`：按完整账号或搜索号精确查人，没找到返回 null（服务端 ≥ v1.30.0）。 */
    suspend fun searchUser(q: String): ImUserSearchResult? {
        val d = F.map(json("GET", "/users/search", query = listOf("q" to q)))
        val u = d["user"] as? Map<*, *> ?: return null
        return ImUserSearchResult.fromServer(F.obj(u))
    }

    // MARK: - 群（服务端 ≥ v1.25.0）

    private fun groupPath(groupId: String): String = "/groups/${enc(groupId)}"

    private fun skipped(v: Any?): List<ImGroupSkipped> =
        if (v is List<*>) v.map { ImGroupSkipped.fromServer(F.obj(it)) } else emptyList()

    /** `POST /groups`：建群，[members] 不含自己。 */
    suspend fun createGroup(name: String? = null, avatarUrl: String? = null, members: List<String>): ApiCreateGroup {
        val body = LinkedHashMap<String, Any?>()
        if (name != null) body["name"] = name
        if (avatarUrl != null) body["avatar_url"] = avatarUrl
        body["members"] = members
        val d = F.map(json("POST", "/groups", body = body))
        return ApiCreateGroup(ImGroup.fromServer(F.obj(d["group"])), skipped(d["skipped"]))
    }

    suspend fun group(groupId: String): ImGroup = ImGroup.fromServer(F.map(json("GET", groupPath(groupId))))

    suspend fun updateGroup(groupId: String, body: Map<String, Any?>): ImGroup =
        ImGroup.fromServer(F.map(json("PUT", groupPath(groupId), body = body)))

    suspend fun dismissGroup(groupId: String) {
        json("DELETE", groupPath(groupId))
    }

    suspend fun groupMembers(groupId: String, cursor: String? = null, limit: Int? = null): ApiPage<ImGroupMember> {
        val d = F.map(json("GET", "${groupPath(groupId)}/members", query = page(cursor, limit)))
        return ApiPage(F.list(d, "items").map { ImGroupMember.fromServer(F.obj(it)) }, F.cursor(d))
    }

    suspend fun addGroupMembers(groupId: String, userIds: List<String>): ApiAddMembers {
        val d = F.map(json("POST", "${groupPath(groupId)}/members", body = mapOf("user_ids" to userIds)))
        val added = F.listOpt(d, "added").map { it as? String ?: throw ImParseError("字段 added 应为 string 数组") }
        return ApiAddMembers(added, skipped(d["skipped"]))
    }

    suspend fun removeGroupMember(groupId: String, userId: String) {
        json("DELETE", "${groupPath(groupId)}/members/${enc(userId)}")
    }

    suspend fun setGroupMember(groupId: String, userId: String, role: Int? = null, muteMinutes: Int? = null) {
        val body = LinkedHashMap<String, Any?>()
        if (role != null) body["role"] = role
        if (muteMinutes != null) body["mute_minutes"] = muteMinutes
        json("PUT", "${groupPath(groupId)}/members/${enc(userId)}", body = body)
    }

    suspend fun quitGroup(groupId: String) {
        json("POST", "${groupPath(groupId)}/quit")
    }

    suspend fun transferGroup(groupId: String, userId: String) {
        json("POST", "${groupPath(groupId)}/transfer", body = mapOf("user_id" to userId))
    }

    // MARK: - 客服

    /** `GET /api/imcs/v1/state`：当前客服接待状态，[serviceId] 不传是平台客服。 */
    suspend fun csState(serviceId: String? = null): ImCsState {
        val q = if (!serviceId.isNullOrEmpty()) listOf("service_id" to serviceId) else emptyList()
        return ImCsState.fromServer(F.map(json("GET", "/state", query = q, prefix = CS_PREFIX)))
    }

    /** `POST /api/imcs/v1/handoff`：转人工，返回转完的接待状态；没有机器人接待时返回当前状态。 */
    suspend fun csHandoff(): ImCsState = ImCsState.fromServer(F.map(json("POST", "/handoff", prefix = CS_PREFIX)))

    /**
     * `POST /api/imcs/v1/sessions/{id}/rating`：评价一次已结束的接待，[sessionId] 取评价邀请消息的
     * `content.data.session_id`。重复评价、评别人的或未结束的回 400 `VALIDATION`（「无法评价」）。
     */
    suspend fun csRate(sessionId: Long, rating: Int, comment: String? = null) {
        val body = linkedMapOf<String, Any?>("rating" to rating)
        if (!comment.isNullOrEmpty()) body["comment"] = comment
        json("POST", "/sessions/$sessionId/rating", body = body, prefix = CS_PREFIX)
    }

    /** `POST /api/imcs/v1/leave`：留联系方式，把这次排队转成留言，返回单号。空的项不带。 */
    suspend fun csLeave(name: String? = null, phone: String? = null, email: String? = null): String {
        val body = LinkedHashMap<String, Any?>()
        if (!name.isNullOrEmpty()) body["contact_name"] = name
        if (!phone.isNullOrEmpty()) body["contact_phone"] = phone
        if (!email.isNullOrEmpty()) body["contact_email"] = email
        val d = F.map(json("POST", "/leave", body = body, prefix = CS_PREFIX))
        return J.str(d, "ticket_no")
    }

    // MARK: - 推送设备

    /** `POST /devices`：登记离线推送设备（接入文档 §5.20）。 */
    suspend fun registerDevice(platform: String, deviceId: String, appVersion: String? = null) {
        val body = linkedMapOf<String, Any?>("platform" to platform, "device_id" to deviceId)
        if (!appVersion.isNullOrEmpty()) body["app_version"] = appVersion
        json("POST", "/devices", body = body)
    }

    /** `DELETE /devices/{device_id}`：解绑本人名下的设备。 */
    suspend fun unregisterDevice(deviceId: String) {
        json("DELETE", "/devices/${enc(deviceId)}")
    }

    /**
     * 用给定令牌解绑，**不换令牌重试**：登出与补发用，这时接入方后端多半已作废登录态，
     * 再调 provider 会误判成被踢。
     */
    suspend fun unregisterDeviceWith(token: String, deviceId: String, timeout: Duration = 6.seconds) {
        val r = request(uri("/devices/${enc(deviceId)}"), token).delete().build()
        once(r, timeout)
    }

    // MARK: - 登出作废

    @Volatile
    private var invalid = false

    /**
     * 登出时调：在途请求的结果作废，不再换令牌重试——否则会拿新账号的令牌重发旧账号的请求。
     * 之后这个实例上的调用都抛 [ImStateError]。
     */
    fun invalidate() {
        invalid = true
    }

    private fun check() {
        if (invalid) throw ImStateError.loggedOut
    }

    /** 取令牌或等响应，期间登出了的（不论成败）统一抛 [ImStateError]。 */
    private suspend inline fun <T> alive(f: () -> T): T {
        check()
        try {
            return f()
        } finally {
            check()
        }
    }

    /** 关闭底层 HTTP 客户端（只关自己创建的，外部传入的由调用方管理）。 */
    fun close() {
        if (ownsClient) {
            client.dispatcher.executorService.shutdown()
            client.connectionPool.evictAll()
        }
    }

    // MARK: - 内部

    private fun page(cursor: String?, limit: Int?): List<Pair<String, String>> {
        val q = mutableListOf<Pair<String, String>>()
        if (!cursor.isNullOrEmpty()) q += "cursor" to cursor
        if (limit != null) q += "limit" to "$limit"
        return q
    }

    private fun uri(path: String, query: List<Pair<String, String>> = emptyList(), prefix: String = PREFIX): HttpUrl {
        var s = base + prefix + path
        if (query.isNotEmpty()) {
            s += "?" + query.joinToString("&") { encQuery(it.first) + "=" + encQuery(it.second) }
        }
        return s.toHttpUrlOrNull() ?: throw ImArgumentError("非法地址：$s")
    }

    private fun request(url: HttpUrl, token: String): Request.Builder =
        Request.Builder().url(url).header("Authorization", "Bearer $token")

    /** JSON 请求。[body] 为 null 时不带请求体（OkHttp 要求 POST / PUT 带体，给空体）。 */
    private suspend fun json(
        method: String,
        path: String,
        query: List<Pair<String, String>> = emptyList(),
        body: Map<String, Any?>? = null,
        prefix: String = PREFIX,
    ): Any? {
        val url = uri(path, query, prefix)
        val encoded = body?.let { ImJson.toOrg(it).toString().toByteArray(Charsets.UTF_8) }
        return send(timeout) { token ->
            val rb = when {
                encoded != null -> encoded.toRequestBody(JSON_TYPE)
                method == "POST" || method == "PUT" || method == "PATCH" -> ByteArray(0).toRequestBody(null)
                else -> null
            }
            request(url, token).method(method, rb).build()
        }
    }

    /**
     * 发请求并返回响应包的 `data`。[build] 每次尝试都重新构造请求（上传流只能读一次）。
     *
     * HTTP 401 + `IM_TOKEN_INVALID` 时换令牌后重试一次；再失败照常抛。
     * 换令牌时 `tokenProvider` 抛的异常（含 [ImKickedOutError]）原样上抛。
     */
    private suspend fun send(timeout: Duration, build: suspend (String) -> Request): Any? {
        val token = alive { tokens.current() }
        try {
            return once(build(token), timeout)
        } catch (e: ImApiError) {
            if (e.httpStatus != 401 || !e.isTokenInvalid) throw e
        }
        val fresh = alive { tokens.refresh(stale = token) }
        return once(build(fresh), timeout)
    }

    private suspend fun once(req: Request, timeout: Duration): Any? = alive { perform(req, timeout) }

    private suspend fun perform(req: Request, timeout: Duration): Any? {
        val call = clientFor(timeout).newCall(req)
        val timedOut = { ImApiError("NETWORK", "请求超时（${timeout.inWholeSeconds} 秒）", 0) }
        val res = try {
            withTimeoutOrNull(timeout) { call.await() } ?: run {
                call.cancel()
                throw timedOut()
            }
        } catch (e: InterruptedIOException) {
            // OkHttp 自己的超时（读写空闲超时等）。
            throw timedOut()
        } catch (e: IOException) {
            // 连不上、断网、TLS 握手失败、读上传文件失败等传输层异常。
            throw ImApiError("NETWORK", e.message ?: e.toString(), 0)
        }
        return parse(res)
    }

    private fun clientFor(timeout: Duration): OkHttpClient = derived.getOrPut(timeout) {
        val idle = timeout.inWholeMilliseconds + 5_000
        client.newBuilder()
            .readTimeout(idle, TimeUnit.MILLISECONDS)
            .writeTimeout(idle, TimeUnit.MILLISECONDS)
            .build()
    }

    private fun parse(res: ApiResponse): Any? {
        val decoded = try {
            ImJson.toPlain(JSONTokener(String(res.body, Charsets.UTF_8)).nextValue())
        } catch (e: Exception) {
            null
        }
        if (decoded !is Map<*, *> || !decoded.containsKey("code")) {
            throw ImApiError("BAD_RESPONSE", "响应不是合法的响应包（HTTP ${res.status}）", res.status)
        }
        val code = decoded["code"]
        // 成功时 code 是数字 0；失败时是字符串错误码。不能用 "0" 判断。
        if (code is Number && code.toDouble() == 0.0) return decoded["data"]
        throw ImApiError(codeString(code), decoded["message"] as? String ?: "", res.status)
    }
}

// MARK: - 返回值（对应 Dart 的 record）

/** 带游标的一页；[nextCursor] 为 null 即没有下一页。 */
internal data class ApiPage<T>(val items: List<T>, val nextCursor: String?)

/** 增量一页：没有新数据时 [nextCursor] 就是传入值。 */
internal data class ApiDelta(val items: List<ImRawMap>, val nextCursor: String, val hasMore: Boolean)

/** 按 has_more 翻页的一页。 */
internal data class ApiMore<T>(val items: List<T>, val hasMore: Boolean)

internal data class ApiUploaded(val attachmentId: Long, val url: String, val ticket: String)

internal data class ApiRead(val readSeq: Long, val readCseq: Long?, val unread: Long)

internal data class ApiAddFriend(val status: String, val requestId: Long?)

internal data class ApiReport(val reportId: Long, val duplicated: Boolean)

internal data class ApiCreateGroup(val group: ImGroup, val skipped: List<ImGroupSkipped>)

internal data class ApiAddMembers(val added: List<String>, val skipped: List<ImGroupSkipped>)

// MARK: - 请求与上传的内部类型

private class ApiResponse(val status: Int, val body: ByteArray)

/** 发请求等响应，读完响应体；协程取消时取消底层请求。 */
private suspend fun Call.await(): ApiResponse = suspendCancellableCoroutine { cont ->
    cont.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            cont.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) {
            val r = try {
                response.use { ApiResponse(it.code, it.body?.bytes() ?: ByteArray(0)) }
            } catch (e: IOException) {
                cont.resumeWithException(e)
                return
            }
            cont.resume(r)
        }
    })
}

/**
 * multipart 请求体：前导（`kind` 字段与文件头）+ 文件流 + 结尾分隔符。
 * 一次性（流只能读一次），OkHttp 不会自行重发；读文件的异常一律转成 IOException，免得冲垮 OkHttp 的线程。
 */
private class UploadRequestBody(
    private val type: MediaType,
    private val preamble: ByteArray,
    private val body: ImUploadBody,
    private val epilogue: ByteArray,
    private val onProgress: ((Long, Long) -> Unit)?,
) : RequestBody() {
    override fun contentType(): MediaType = type

    override fun contentLength(): Long = preamble.size + body.length + epilogue.size

    override fun isOneShot(): Boolean = true

    override fun writeTo(sink: BufferedSink) {
        try {
            sink.write(preamble)
            body.stream.use { input ->
                val buf = ByteArray(ImFileReader.CHUNK_SIZE)
                var sent = 0L
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    if (n == 0) continue
                    sink.write(buf, 0, n)
                    sent += n
                    onProgress?.invoke(sent, body.length)
                }
            }
            sink.write(epilogue)
        } catch (e: IOException) {
            throw e
        } catch (e: Exception) {
            throw IOException(e.message ?: e.toString(), e)
        }
    }
}

// MARK: - 响应字段（不叫 R：会与 Android 生成的 io.github.guokit.im.R 撞名）

/** 读响应 `data` 的字段，对应 Dart 的 `as` 强转：类型不对就抛 [ImParseError]。标量字段用 [J]。 */
private object F {
    /** 对应 Dart `_asMap`：null 给空对象，非对象抛。 */
    fun map(v: Any?): ImRawMap = when (v) {
        null -> emptyMap()
        is Map<*, *> -> {
            @Suppress("UNCHECKED_CAST")
            v as ImRawMap
        }
        else -> throw ImParseError("响应 data 应为 object")
    }

    /** 对应 Dart `e as Map`：必须是对象。 */
    fun obj(v: Any?): ImRawMap {
        if (v !is Map<*, *>) throw ImParseError("应为 object")
        @Suppress("UNCHECKED_CAST")
        return v as ImRawMap
    }

    fun list(d: ImRawMap, k: String): List<Any?> = d[k] as? List<*> ?: throw J.fail(k, "array")

    /** 可缺省的数组：null 给空数组。 */
    fun listOpt(d: ImRawMap, k: String): List<Any?> = when (val v = d[k]) {
        null -> emptyList()
        is List<*> -> v
        else -> throw J.fail(k, "array")
    }

    /** 每项都是对象的数组（null 项给空对象，对应 Dart `_asMap(e)`）。 */
    fun maps(d: ImRawMap, k: String): List<ImRawMap> = list(d, k).map { map(it) }

    /** `next_cursor`：null 或空串都当没有下一页。 */
    fun cursor(d: ImRawMap): String? = when (val v = d["next_cursor"]) {
        null -> null
        is String -> v.ifEmpty { null }
        else -> throw J.fail("next_cursor", "string")
    }
}
