package uts.sdk.modules.guokitIm

import io.github.guokit.im.ImArgumentError
import io.github.guokit.im.ImBlockItem
import io.github.guokit.im.ImUserSearchResult
import io.github.guokit.im.ImConnectionState
import io.github.guokit.im.ImConversation
import io.github.guokit.im.ImCsState
import io.github.guokit.im.ImFeatures
import io.github.guokit.im.ImFriend
import io.github.guokit.im.ImFriendGroup
import io.github.guokit.im.ImFriendRequest
import io.github.guokit.im.ImGroup
import io.github.guokit.im.ImGroupChange
import io.github.guokit.im.ImGroupMember
import io.github.guokit.im.ImGroupSkipped
import io.github.guokit.im.ImMessage
import io.github.guokit.im.ImMessageStatus
import io.github.guokit.im.ImSearchResult
import io.github.guokit.im.ImSendProgress
import io.github.guokit.im.ImTyping
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.Date

/**
 * 原生模型 → JS SDK 形状（驼峰、时间毫秒、duration 秒、群会话 peer 为 null）。
 * 原生模型的 toJson 是内部存储格式，不能直接用，所以这里逐字段手写；值是 Map / List / 基本类型，最后由 [encode] 转字符串。
 */
internal object ImJsonOut {
    fun ms(d: Date?): Long? = d?.time

    fun state(s: ImConnectionState): String = s.name.lowercase()

    fun message(m: ImMessage): Map<String, Any?> = mapOf(
        "id" to m.id, "clientMsgId" to m.clientMsgId, "conversationId" to m.conversationId,
        "seq" to m.seq, "cseq" to m.cseq, "from" to m.from, "to" to m.to, "groupId" to m.groupId,
        "isSelf" to m.isSelf, "type" to m.type, "content" to m.content,
        "status" to m.status.name.lowercase(), "errorCode" to m.errorCode, "errorMessage" to m.errorMessage,
        "createdAt" to m.createdAt.time, "localPath" to m.localPath, "urlFetchedAt" to ms(m.urlFetchedAt),
        "senderRole" to m.senderRole, "isBot" to m.isBot, "isRecalled" to m.isRecalled, "recalledBy" to m.recalledBy,
        "duration" to (m.voiceDuration ?: m.videoDuration), "fileName" to m.fileName, "fileSize" to m.fileSize,
    )

    fun messages(list: List<ImMessage>): List<Any?> = list.map { message(it) }

    fun conversation(c: ImConversation): Map<String, Any?> {
        val g = c.group
        return mapOf(
            "id" to c.id, "type" to c.type,
            "peer" to if (g == null) mapOf(
                "userId" to c.peer.userId, "nickname" to c.peer.nickname,
                "avatarUrl" to c.peer.avatarUrl, "remark" to c.peer.remark,
            ) else null,
            "group" to g?.let {
                mapOf(
                    "groupId" to it.groupId, "name" to it.name, "avatarUrl" to it.avatarUrl,
                    "memberCount" to it.memberCount, "role" to it.role, "quit" to it.quit,
                )
            },
            "atMe" to c.atMe, "serviceId" to c.serviceId,
            "lastMessage" to c.lastMessage?.let {
                mapOf("seq" to it.seq, "from" to it.from, "type" to it.type, "preview" to it.preview, "createdAt" to it.createdAt.time)
            },
            "maxSeq" to c.maxSeq, "readSeq" to c.readSeq, "maxCseq" to c.maxCseq, "readCseq" to c.readCseq,
            "unread" to c.unread, "lastMsgAt" to c.lastMsgAt.time, "pinnedAt" to ms(c.pinnedAt), "pinned" to c.pinned,
            "muted" to c.muted, "clearSeq" to c.clearSeq, "peerReadSeq" to c.peerReadSeq, "isService" to c.isService,
        )
    }

    fun conversations(list: List<ImConversation>): List<Any?> = list.map { conversation(it) }

    fun features(f: ImFeatures): Map<String, Any?> = mapOf(
        "recallMinutes" to f.recallMinutes, "readReceipt" to f.readReceipt, "fileMaxMb" to f.fileMaxMb,
        "videoMaxMb" to f.videoMaxMb, "friendOnly" to f.friendOnly, "addPolicy" to f.addPolicy, "addByCard" to f.addByCard,
    )

    fun friend(f: ImFriend): Map<String, Any?> = mapOf(
        "userId" to f.userId, "nickname" to f.nickname, "avatarUrl" to f.avatarUrl, "remark" to f.remark,
        "groupIds" to f.groupIds, "mutual" to f.mutual, "createdAt" to (f.createdAt?.time ?: 0L),
    )

    fun friends(list: List<ImFriend>): List<Any?> = list.map { friend(it) }

    fun friendRequest(r: ImFriendRequest): Map<String, Any?> = mapOf(
        "requestId" to r.requestId, "userId" to r.userId, "nickname" to r.nickname, "avatarUrl" to r.avatarUrl,
        "message" to r.message, "status" to r.status, "createdAt" to r.createdAt.time, "updatedAt" to r.updatedAt.time,
        "source" to r.source, "referrer" to r.referrer?.let { mapOf("userId" to it.userId, "nickname" to it.nickname) },
    )

    fun friendGroup(g: ImFriendGroup): Map<String, Any?> = mapOf("id" to g.id, "name" to g.name, "sort" to g.sort)

    fun group(g: ImGroup): Map<String, Any?> = mapOf(
        "groupId" to g.groupId, "conversationId" to g.conversationId, "name" to g.name, "avatarUrl" to g.avatarUrl,
        "ownerId" to g.ownerId, "notice" to g.notice, "noticeBy" to g.noticeBy, "noticeAt" to ms(g.noticeAt),
        "muteAll" to g.muteAll, "inviteAdminOnly" to g.inviteAdminOnly, "memberCount" to g.memberCount,
        "dismissed" to g.dismissed, "createdAt" to g.createdAt.time, "role" to g.role, "quit" to g.quit,
        "muteUntil" to ms(g.muteUntil),
    )

    fun member(m: ImGroupMember): Map<String, Any?> = mapOf(
        "userId" to m.userId, "nickname" to m.nickname, "avatarUrl" to m.avatarUrl, "role" to m.role,
        "muteUntil" to ms(m.muteUntil), "joinedAt" to m.joinedAt.time,
    )

    fun skipped(list: List<ImGroupSkipped>): List<Any?> = list.map { mapOf("userId" to it.userId, "reason" to it.reason) }

    fun search(r: ImSearchResult): Map<String, Any?> = mapOf(
        "items" to r.items.map { mapOf("conversation" to it.conversation?.let { c -> conversation(c) }, "message" to message(it.message)) },
        "nextCursor" to r.nextCursor,
    )

    fun groupChange(c: ImGroupChange): Map<String, Any?> = mapOf(
        "conversationId" to c.conversationId, "groupId" to c.groupId, "action" to c.action, "operator" to c.operator,
        "targets" to c.targets, "message" to message(c.message),
    )

    fun csState(s: ImCsState): Map<String, Any?> = mapOf(
        "status" to s.status.name.lowercase(), "sessionId" to s.sessionId, "queuePosition" to s.queuePosition,
        "agentsOnline" to s.agentsOnline, "leaveEnabled" to s.leaveEnabled, "canLeave" to s.canLeave,
    )

    fun typing(t: ImTyping): Map<String, Any?> = mapOf("conversationId" to t.conversationId, "from" to t.from, "active" to t.active)

    fun progress(p: ImSendProgress): Map<String, Any?> = mapOf("clientMsgId" to p.clientMsgId, "sent" to p.sent, "total" to p.total)

    fun block(b: ImBlockItem): Map<String, Any?> = mapOf(
        "userId" to b.userId, "createdAt" to b.createdAt.time, "nickname" to b.nickname, "avatarUrl" to b.avatarUrl,
    )

    fun userSearch(u: ImUserSearchResult): Map<String, Any?> = mapOf(
        "userId" to u.userId, "nickname" to u.nickname, "avatarUrl" to u.avatarUrl,
        "matchedBy" to u.matchedBy, "isFriend" to u.isFriend, "isSelf" to u.isSelf,
    )

    /** Map / List / 基本类型 → org.json，null 写成 JSONObject.NULL（org.json 的 put(null) 会删键）。 */
    fun wrap(v: Any?): Any = when (v) {
        null -> JSONObject.NULL
        is Map<*, *> -> JSONObject().also { o -> v.forEach { (k, x) -> o.put(k.toString(), wrap(x)) } }
        is Iterable<*> -> JSONArray().also { a -> v.forEach { a.put(wrap(it)) } }
        is Array<*> -> JSONArray().also { a -> v.forEach { a.put(wrap(it)) } }
        is Date -> v.time
        else -> v
    }

    fun encode(v: Any?): String = when (val w = wrap(v)) {
        is JSONObject -> w.toString()
        is JSONArray -> w.toString()
        // 顶层字符串要带引号（connection 事件发的就是一个裸字符串），JSONObject.wrap 不加
        is String -> JSONObject.quote(w)
        else -> JSONObject.wrap(w)?.toString() ?: "null"
    }
}

/** 页面侧传来的参数。null 与缺省同义。 */
internal class ImArgs(val raw: Map<String, Any?>) {
    constructor(json: String) : this(unwrapObject(JSONObject(json)))

    fun value(k: String): Any? = raw[k]

    fun str(k: String): String = value(k) as? String ?: throw ImArgumentError("缺少参数 $k")

    fun strOpt(k: String): String? = value(k) as? String

    fun long(k: String): Long = longOpt(k) ?: throw ImArgumentError("缺少参数 $k")

    fun longOpt(k: String): Long? = (value(k) as? Number)?.toLong()

    fun int(k: String): Int = intOpt(k) ?: throw ImArgumentError("缺少参数 $k")

    fun intOpt(k: String): Int? = (value(k) as? Number)?.toInt()

    fun double(k: String): Double = (value(k) as? Number)?.toDouble() ?: throw ImArgumentError("缺少参数 $k")

    fun boolOpt(k: String): Boolean? = value(k) as? Boolean

    fun strs(k: String): List<String>? = (value(k) as? List<*>)?.map { it.toString() }

    fun longs(k: String): List<Long>? = (value(k) as? List<*>)?.mapNotNull { (it as? Number)?.toLong() }

    @Suppress("UNCHECKED_CAST")
    fun obj(k: String): Map<String, Any?>? = value(k) as? Map<String, Any?>

    fun message(k: String): ImMessage = message(obj(k) ?: throw ImArgumentError("缺少参数 $k"))

    fun messageOpt(k: String): ImMessage? = obj(k)?.let { message(it) }

    companion object {
        fun unwrap(v: Any?): Any? = when (v) {
            null, JSONObject.NULL -> null
            is JSONObject -> unwrapObject(v)
            is JSONArray -> (0 until v.length()).map { unwrap(v.opt(it)) }
            else -> v
        }

        fun unwrapObject(o: JSONObject): Map<String, Any?> {
            val m = LinkedHashMap<String, Any?>()
            o.keys().forEach { k -> m[k] = unwrap(o.opt(k)) }
            return m
        }

        /** 页面侧的 ImMessage（JS 形状）还原成原生模型。 */
        fun message(d: Map<String, Any?>): ImMessage {
            val a = ImArgs(d)
            val status = runCatching { ImMessageStatus.valueOf(a.str("status").uppercase()) }
                .getOrElse { throw ImArgumentError("消息状态不对") }
            return ImMessage(
                id = a.longOpt("id"), clientMsgId = a.str("clientMsgId"), conversationId = a.longOpt("conversationId"),
                seq = a.longOpt("seq"), cseq = a.longOpt("cseq"), from = a.str("from"), to = a.strOpt("to") ?: "",
                isSelf = a.boolOpt("isSelf") ?: false, type = a.str("type"), content = a.obj("content") ?: emptyMap(),
                status = status, errorCode = a.strOpt("errorCode"), errorMessage = a.strOpt("errorMessage"),
                createdAt = Date(a.longOpt("createdAt") ?: 0L), localPath = a.strOpt("localPath"),
                urlFetchedAt = a.longOpt("urlFetchedAt")?.let { Date(it) }, senderRole = a.strOpt("senderRole"),
                groupId = a.strOpt("groupId"),
            )
        }

        /** `{ path }` → File。uni 的临时路径可能带 file:// 也可能是裸路径。 */
        fun file(f: Map<String, Any?>?): File {
            val p = f?.get("path") as? String
            if (p.isNullOrEmpty()) throw ImArgumentError("缺少文件路径")
            return File(if (p.startsWith("file://")) p.removePrefix("file://") else p)
        }
    }
}
