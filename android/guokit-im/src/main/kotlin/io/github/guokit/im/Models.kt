// 对应 Dart：flutter/lib/src/models.dart；iOS：Models.swift
//
// SDK 对外模型。两套序列化，别混：
// - `fromServer`：解析服务端响应 / 推送（接入文档 §3、§5），时间是东八区字符串。
// - `toJson()` / `fromJson`：SDK 内部格式，给本地存储层用，时间是 UTC 毫秒时间戳。
//
// 与 Dart 的不可直译处：
// - JSON 值统一用 Any?：null / Boolean / Long / Double / String / List<Any?> / Map<String, Any?>。
//   整数一律是 Long，不丢精度；org.json 的 JSONObject / JSONArray 经 ImJson 转换进出。
// - Dart 的 copyWith 用 data class 自带的 copy（可空字段显式传 null 即清空）。
// - Dart 的 Duration 改用秒（Long）。
// - Dart 的 DateTime（UTC）用 java.util.Date。
// - 枚举：成员大写，存储 / 服务端用小写 [wire] 字符串。
package io.github.guokit.im

import org.json.JSONArray
import org.json.JSONObject
import java.util.Date

// MARK: - JSON 辅助

/** org.json 与普通 Kotlin 值（Map / List / Long / Double / String / Boolean / null）互转。 */
internal object ImJson {
    /** 把 org.json 的产物转成普通值：整数统一成 Long，`JSONObject.NULL` 成 null。 */
    public fun toPlain(v: Any?): Any? = when (v) {
        null, JSONObject.NULL -> null
        is JSONObject -> {
            val m = LinkedHashMap<String, Any?>()
            for (k in v.keys()) m[k] = toPlain(v.opt(k))
            m
        }
        is JSONArray -> List(v.length()) { toPlain(v.opt(it)) }
        is Int, is Short, is Byte -> (v as Number).toLong()
        is Float -> v.toDouble()
        is Map<*, *> -> v.entries.associate { (it.key as String) to toPlain(it.value) }
        is List<*> -> v.map { toPlain(it) }
        else -> v
    }

    /** 把普通值转成 org.json 能放的值：null 成 `JSONObject.NULL`。 */
    public fun toOrg(v: Any?): Any = when (v) {
        null -> JSONObject.NULL
        is Map<*, *> -> {
            val o = JSONObject()
            for ((k, x) in v) o.put(k as String, toOrg(x))
            o
        }
        is Collection<*> -> {
            val a = JSONArray()
            for (x in v) a.put(toOrg(x))
            a
        }
        else -> v
    }

    public fun parseObject(text: String): Map<String, Any?> {
        @Suppress("UNCHECKED_CAST")
        return toPlain(JSONObject(text)) as Map<String, Any?>
    }

    public fun stringify(m: Map<String, Any?>): String = toOrg(m).toString()
}

// 解析辅助（对应 Dart 的 `as` 强转：类型不对就抛 ImParseError）。
internal object J {
    public fun fail(key: String, want: String): ImParseError = ImParseError("字段 $key 应为 $want")

    public fun str(j: Map<String, Any?>, k: String): String = j[k] as? String ?: throw fail(k, "string")

    public fun strOpt(j: Map<String, Any?>, k: String): String? {
        val v = j[k] ?: return null
        return v as? String ?: throw fail(k, "string")
    }

    /** 数字（Kotlin 的 Boolean 本来就不是 Number），取整同 Dart `num.toInt()`。 */
    public fun long(j: Map<String, Any?>, k: String): Long =
        (j[k] as? Number)?.toLong() ?: throw fail(k, "number")

    public fun longOpt(j: Map<String, Any?>, k: String): Long? {
        val v = j[k] ?: return null
        return (v as? Number)?.toLong() ?: throw fail(k, "number")
    }

    public fun int(j: Map<String, Any?>, k: String): Int = long(j, k).toInt()

    public fun intOpt(j: Map<String, Any?>, k: String): Int? = longOpt(j, k)?.toInt()

    public fun bool(j: Map<String, Any?>, k: String): Boolean = j[k] as? Boolean ?: throw fail(k, "bool")

    public fun boolOpt(j: Map<String, Any?>, k: String): Boolean? {
        val v = j[k] ?: return null
        return v as? Boolean ?: throw fail(k, "bool")
    }

    /** 可空的子对象；存在但不是对象就抛。 */
    public fun mapOpt(j: Map<String, Any?>, k: String): Map<String, Any?>? {
        val v = j[k] ?: return null
        if (v !is Map<*, *>) throw fail(k, "object")
        @Suppress("UNCHECKED_CAST")
        return v as Map<String, Any?>
    }

    /** 对应 Dart `_map`：null 给空 Map，非 Map 抛。 */
    public fun jsonMap(j: Map<String, Any?>, k: String): Map<String, Any?> = mapOpt(j, k) ?: emptyMap()

    public fun fromMs(j: Map<String, Any?>, k: String): Date = Date(long(j, k))

    public fun fromMsOpt(j: Map<String, Any?>, k: String): Date? = longOpt(j, k)?.let { Date(it) }

    public fun cst(j: Map<String, Any?>, k: String): Date = parseCst(str(j, k))

    public fun cstOpt(j: Map<String, Any?>, k: String): Date? = strOpt(j, k)?.let { parseCst(it) }

    /** 对应 Dart `_cstOrNull`：非字符串或空串都当没有。 */
    public fun cstLenient(j: Map<String, Any?>, k: String): Date? {
        val s = j[k]
        return if (s is String && s.isNotEmpty()) parseCst(s) else null
    }

    /** 对应 Dart `_role`：只认 1、2，其余为 0。 */
    public fun role(j: Map<String, Any?>, k: String): Int {
        val n = j[k] as? Number ?: return 0
        val d = n.toDouble()
        return if (d == 1.0 || d == 2.0) n.toInt() else 0
    }
}

// MARK: - 令牌

/** 用户令牌，由接入方的 `tokenProvider` 返回。 */
public data class ImToken(
    /** 不透明字符串，不要解析它。 */
    val token: String,
    /** 过期时间（UTC）。 */
    val expiresAt: Date,
) {
    public companion object {
        /** 解析接入方后端原样透传的签令牌结果 `{"token", "expires_at"}`（`expires_at` 为东八区字符串）。 */
        public fun fromServer(json: Map<String, Any?>): ImToken =
            ImToken(J.str(json, "token"), J.cst(json, "expires_at"))
    }
}

// MARK: - 状态枚举

/** 本地消息状态。服务端拉来 / 推来的消息一律是 [SENT]。 */
public enum class ImMessageStatus(internal val wire: String) {
    /** 本设备发出、尚未拿到结果。 */
    SENDING("sending"),

    /** 服务端已接收（有 `id` / `seq`）。 */
    SENT("sent"),

    /** 发送失败，可 `resend`（看 `errorCode` 决定是否值得重发）。 */
    FAILED("failed"),

    /** 被对方拉黑（`IM_BLOCKED`）或被发送前回调拒绝（`IM_MESSAGE_REJECTED`），不要重发。 */
    REJECTED("rejected"),
}

/** 长连接状态。 */
public enum class ImConnectionState { CONNECTING, CONNECTED, DISCONNECTED }

// MARK: - 消息

/**
 * 一条消息。
 *
 * 服务端消息对象没有 `to`，[to] 由 SDK 推导（见 [ImMessage.fromServer]）。
 * [isSelf] 是构造时定下的字段（`from == 当前用户`），不是运行时计算——
 * 模型里不持有当前用户，切换账号时各用户的本地库本来就是分开的。
 *
 * 没有稳定的 `id`：本地「发送中 / 失败」时为 null，列表里请用 [clientMsgId] 做标识。
 * 要复制并改字段用 `copy(...)`，可空字段显式传 null 即清空（如重发前清掉 `errorCode`）。
 */
public data class ImMessage(
    /** 服务端消息 id；本地「发送中 / 失败」时为 null。 */
    val id: Long? = null,
    /** 客户端生成的幂等 id（UUID v4），重发时沿用。 */
    val clientMsgId: String,
    /** 会话 id；首条消息发送成功前为 null。 */
    val conversationId: Long? = null,
    /** 会话内序号；未确认时为 null。 */
    val seq: Long? = null,
    /** 计数序号：只数正常消息，群变动消息（`group_tip`）不自增，未读按它算。未确认、老服务端为 null。 */
    val cseq: Long? = null,
    val from: String,
    /** 单聊、客服的对方；群消息恒为空串（看 [groupId]）。 */
    val to: String,
    /** 是否当前用户发出（含本人在其他设备发出的）。 */
    val isSelf: Boolean,
    /**
     * `text` / `image` / `voice` / `file` / `video` / `location` / `user_card` / `custom`，已撤回的为 `recalled`（见 [isRecalled]），
     * 群变动为 `group_tip`。保留字符串，服务端将来加类型时不至于解析失败，App 遇到不认识的类型请兜底显示。
     */
    val type: String,
    /** 按 [type] 的内容，形状见接入文档 §5.1。JSON 值表示见本文件开头。 */
    val content: Map<String, Any?>,
    val status: ImMessageStatus,
    /** 失败 / 拒收时的错误码（服务端码或 `NETWORK`），成功时为 null。 */
    val errorCode: String? = null,
    val errorMessage: String? = null,
    /** 服务端时间（UTC）；本地未确认的消息为本机发送时刻。 */
    val createdAt: Date,
    /** 本设备发出的图片、语音、文件、视频的本地文件路径（重发时重读用），其余为 null；撤回后清空（文件本身不删）。 */
    val localPath: String? = null,
    /**
     * 上传的图片、语音、文件、视频（content 有 `attachment_id`）的临时链接是何时取得的（UTC），用来判断是否该重拉。
     * 其余消息为 null。
     */
    val urlFetchedAt: Date? = null,
    /**
     * 客服消息的发送者：`agent` 坐席 / `bot` 机器人 / `system` 系统提示；普通消息为 null。
     * 旧版服务端、以及升级 SDK 前已缓存在本地的客服消息也是 null，按坐席显示即可。
     * 保留字符串，服务端将来加取值时不至于解析失败，不认识的按 `system` 处理。
     */
    val senderRole: String? = null,
    /** 群消息的群号，单聊、客服为 null。 */
    val groupId: String? = null,
) {
    /** 是否机器人发的。内容由 AI 生成，**界面上要向用户标识**（如「AI 生成」）。 */
    public val isBot: Boolean get() = senderRole == "bot"

    /** 是否已撤回。原文已不在，界面显示「消息已撤回」即可；撤回不可逆。 */
    public val isRecalled: Boolean get() = type == "recalled"

    /** 谁撤回的：`sender` 发送者 / `agent` 坐席 / `server` 接入方 / `admin` 群主或管理员；没撤回为 null。 */
    public val recalledBy: String? get() = if (isRecalled) content["by"] as? String else null

    /** 语音时长（秒）；不是语音为 null。 */
    public val voiceDuration: Long? get() = if (type == "voice") (content["duration"] as? Number)?.toLong() else null

    /** 视频时长（秒），发送端上报；不是视频为 null。 */
    public val videoDuration: Long? get() = if (type == "video") (content["duration"] as? Number)?.toLong() else null

    /** 文件名；不是文件为 null。 */
    public val fileName: String? get() = if (type == "file") content["name"] as? String else null

    /** 文件、视频的字节数；其余类型为 null，本设备发出、还没上传完的也是 null。 */
    public val fileSize: Long?
        get() = if (type == "file" || type == "video") (content["size"] as? Number)?.toLong() else null

    /**
     * 业务卡片（接入文档 §5.9）：custom 消息的 `content["data"]["im_card"]`；
     * 不是 custom、没带卡片或卡片缺 `title` 时为 null，调用方退回显示 `desc`（格式由服务端发送时把关）。
     */
    public val card: ImCard? get() = if (type == "custom") ImCard.tryParse(content["data"]) else null

    /**
     * 个人名片（接入文档 §5.1）：昵称头像是发送那一刻的快照，要最新资料按 `userId` 自己查。
     * 不是 user_card 或缺 `user_id` 时为 null；本设备刚发、服务端还没确认的只有 `userId`，昵称头像为空串。
     */
    public val userCard: ImUserCard?
        get() {
            if (type != "user_card") return null
            val id = content["user_id"] as? String
            if (id.isNullOrEmpty()) return null
            return ImUserCard(id, content["nickname"] as? String ?: "", content["avatar_url"] as? String ?: "")
        }

    /** SDK 内部格式（存储层用）：`content` 仍是 Map，`created_at` 为 UTC 毫秒时间戳，`status` 为小写枚举名。键齐全，空值为 null。 */
    public fun toJson(): Map<String, Any?> = mapOf(
        "id" to id,
        "client_msg_id" to clientMsgId,
        "conversation_id" to conversationId,
        "seq" to seq,
        "cseq" to cseq,
        "from" to from,
        "to" to to,
        "is_self" to isSelf,
        "type" to type,
        "content" to content,
        "status" to status.wire,
        "error_code" to errorCode,
        "error_message" to errorMessage,
        "created_at" to createdAt.time,
        "local_path" to localPath,
        "url_fetched_at" to urlFetchedAt?.time,
        "sender_role" to senderRole,
        "group_id" to groupId,
    )

    override fun toString(): String =
        "ImMessage(id: $id, cmid: $clientMsgId, conv: $conversationId, seq: $seq, " +
            "$from→$to, $type, ${status.wire}${if (errorCode == null) "" else " $errorCode"})"

    public companion object {
        /**
         * 解析服务端消息对象（发消息返回、拉消息列表、推送里的 `message`）。
         *
         * - [me]：当前登录用户 id，用来算 [isSelf] 与 [to]。
         * - [peerId]：会话对方的 user_id。`from == me` 时 `to` 取它；调用方须传入，
         *   缺省时 `to` 为空串（这条消息本人在别的设备发出、而本地还不知道会话对方）。
         * - `from != me` 时 `to = me`，与 [peerId] 无关。
         * - 上传图（content 有 `attachment_id`）的链接是服务端读取时现签的，[urlFetchedAt] 取本机当前时间。
         */
        public fun fromServer(json: Map<String, Any?>, me: String, peerId: String? = null): ImMessage {
            val from = J.str(json, "from")
            val isSelf = from == me
            val content = J.jsonMap(json, "content")
            val gid = J.strOpt(json, "group_id")
            val groupId = if (gid.isNullOrEmpty()) null else gid
            return ImMessage(
                id = J.longOpt(json, "id"),
                clientMsgId = J.str(json, "client_msg_id"),
                conversationId = J.longOpt(json, "conversation_id"),
                seq = J.longOpt(json, "seq"),
                cseq = J.longOpt(json, "cseq"),
                from = from,
                to = if (groupId != null) "" else if (isSelf) (peerId ?: "") else me,
                groupId = groupId,
                isSelf = isSelf,
                type = J.str(json, "type"),
                content = content,
                status = ImMessageStatus.SENT,
                createdAt = J.cst(json, "created_at"),
                urlFetchedAt = if (content.containsKey("attachment_id")) Date() else null,
                senderRole = J.strOpt(json, "sender_role"),
            )
        }

        /** 读取 [toJson] 的产物（存储层用）。`status` 不认识就抛 [ImParseError]。 */
        public fun fromJson(json: Map<String, Any?>): ImMessage {
            val raw = J.str(json, "status")
            val status = ImMessageStatus.entries.firstOrNull { it.wire == raw }
                ?: throw ImParseError("未知的消息状态 $raw")
            return ImMessage(
                id = J.longOpt(json, "id"),
                clientMsgId = J.str(json, "client_msg_id"),
                conversationId = J.longOpt(json, "conversation_id"),
                seq = J.longOpt(json, "seq"),
                cseq = J.longOpt(json, "cseq"),
                from = J.str(json, "from"),
                to = J.str(json, "to"),
                isSelf = J.bool(json, "is_self"),
                type = J.str(json, "type"),
                content = J.jsonMap(json, "content"),
                status = status,
                errorCode = J.strOpt(json, "error_code"),
                errorMessage = J.strOpt(json, "error_message"),
                createdAt = J.fromMs(json, "created_at"),
                localPath = J.strOpt(json, "local_path"),
                urlFetchedAt = J.fromMsOpt(json, "url_fetched_at"),
                senderRole = J.strOpt(json, "sender_role"),
                groupId = J.strOpt(json, "group_id"),
            )
        }
    }
}

// MARK: - 业务卡片

/** 个人名片（`ImMessage.userCard`）：发送那一刻的快照，之后对方改资料或注销都不回写。 */
public data class ImUserCard(val userId: String, val nickname: String = "", val avatarUrl: String = "")

/** 业务卡片 `custom.data.im_card` 的一行关键信息，是发送那一刻的快照。 */
public data class ImCardField(val label: String, val value: String)

/**
 * 业务卡片外壳（接入文档 §5.9）。发送时把同形状的 Map 放进 `sendCustom` 的 `data["im_card"]`，
 * 服务端校验；这里只负责解析，渲染由 App 自己做。
 *
 * 各端取自己能用的链接：网站 / H5 用 [webLink]，原生 App 用 [appLink]，
 * 小程序用 [mpPath]（[mpAppid] 不为空时跳到另一个小程序）。
 */
public data class ImCard(
    val title: String,
    /** 推荐 `order` / `product` / `service` / `article` / `page`，只用来显示类型名和图标。 */
    val kind: String? = null,
    val subtitle: String? = null,
    /** 封面或缩略图（https）。 */
    val image: String? = null,
    /** 关键信息，发送那一刻的快照，最新状态以点开详情为准。 */
    val fields: List<ImCardField> = emptyList(),
    /** 网站、H5、客服工作台用（https）。 */
    val webLink: String? = null,
    /** 原生 App 内跳转用，例如 `example://order/1`。 */
    val appLink: String? = null,
    /** 小程序页面路径，例如 `/pages/order/detail?id=1`。 */
    val mpPath: String? = null,
    /** 为空：跳本小程序内的 [mpPath]；不为空：跳到这个 AppID 的小程序。 */
    val mpAppid: String? = null,
) {
    public companion object {
        /**
         * 解析 custom 消息的 `content["data"]`，取其中的 `im_card`。
         *
         * 没带卡片、`title` 不是非空字符串时返回 null；其余字段类型不对按缺省处理，
         * [fields] 只收 label、value 都是非空字符串的项。不抛错。
         */
        public fun tryParse(data: Any?): ImCard? {
            if (data !is Map<*, *>) return null
            val c = data["im_card"] as? Map<*, *> ?: return null
            val title = c["title"] as? String ?: return null
            if (title.isBlank()) return null
            fun str(key: String): String? = (c[key] as? String)?.takeIf { it.isNotEmpty() }

            val fields = ArrayList<ImCardField>()
            val raw = c["fields"]
            if (raw is List<*>) {
                for (f in raw) {
                    if (f !is Map<*, *>) continue
                    val label = f["label"]
                    val value = f["value"]
                    if (label is String && label.isNotEmpty() && value is String && value.isNotEmpty()) {
                        fields.add(ImCardField(label, value))
                    }
                }
            }
            return ImCard(
                title = title,
                kind = str("kind"),
                subtitle = str("subtitle"),
                image = str("image"),
                fields = fields,
                webLink = str("web_link"),
                appLink = str("app_link"),
                mpPath = str("mp_path"),
                mpAppid = str("mp_appid"),
            )
        }
    }
}

// MARK: - 会话

/** 会话列表里的最后一条消息摘要（不是完整消息，服务端只给这几个字段）。 */
public data class ImMessagePreview(
    val seq: Long,
    val from: String,
    val type: String,
    /**
     * 预览文字：text 前 50 字，image `[图片]`，voice `[语音]`，file `[文件] 名字`（共 50 字以内），video `[视频]`，
     * location `[位置]`，user_card `[个人名片] 昵称`（共 50 字以内），custom 取 `desc`，已撤回 `[消息已撤回]`。
     */
    val preview: String,
    val createdAt: Date,
) {
    public fun toJson(): Map<String, Any?> = mapOf(
        "seq" to seq,
        "from" to from,
        "type" to type,
        "preview" to preview,
        "created_at" to createdAt.time,
    )

    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImMessagePreview = ImMessagePreview(
            seq = J.long(json, "seq"),
            from = J.str(json, "from"),
            type = J.str(json, "type"),
            preview = J.str(json, "preview"),
            createdAt = J.cst(json, "created_at"),
        )

        /** 存储格式，时间为 UTC 毫秒时间戳。 */
        public fun fromJson(json: Map<String, Any?>): ImMessagePreview = ImMessagePreview(
            seq = J.long(json, "seq"),
            from = J.str(json, "from"),
            type = J.str(json, "type"),
            preview = J.str(json, "preview"),
            createdAt = J.fromMs(json, "created_at"),
        )
    }
}

/** 会话对方（服务端 User 形状）。资料以接入方自家用户系统为准，这里只是 IM 里登记的副本。 */
public data class ImPeer(
    /** 客服是 `@cs`（平台客服）或 `@cs:<主体标识>`，见 [ImConversation.serviceId]。 */
    val userId: String,
    /** 可能为空串。 */
    val nickname: String,
    /** 可能为空串。 */
    val avatarUrl: String,
    /** 本人给他设的好友备注，不是好友或没设为空串；有就优先显示。旧服务端恒为空串。 */
    val remark: String = "",
) {
    public fun toJson(): Map<String, Any?> = mapOf(
        "user_id" to userId,
        "nickname" to nickname,
        "avatar_url" to avatarUrl,
        "remark" to remark,
    )

    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImPeer = ImPeer(
            userId = J.str(json, "user_id"),
            nickname = J.strOpt(json, "nickname") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            remark = J.strOpt(json, "remark") ?: "",
        )

        /** 存储格式与 [fromServer] 键名相同。 */
        public fun fromJson(json: Map<String, Any?>): ImPeer = fromServer(json)
    }
}

/** 从客服号取主体标识：平台客服 `@cs` 是空串，`@cs:<主体标识>` 是主体标识，不是客服返回 null。 */
public fun csServiceId(userId: String): String? {
    if (userId == "@cs") return ""
    return if (userId.startsWith("@cs:")) userId.substring(4) else null
}

/** 客服主体的客服号，发消息时当对方 id 用；[serviceId] 不传是平台客服。 */
public fun csUserId(serviceId: String? = null): String =
    if (serviceId.isNullOrEmpty()) "@cs" else "@cs:$serviceId"

/** 会话列表里的群信息（我的视角）。 */
public data class ImConversationGroup(
    val groupId: String,
    /** 可能是空串，请自己拼成员名。 */
    val name: String = "",
    val avatarUrl: String = "",
    val memberCount: Int = 0,
    /** 我的角色：2 群主、1 管理员、0 成员。 */
    val role: Int = 0,
    /** 我已退群、被移出或群已解散：之后的消息看不到，会话停在退群那条。 */
    val quit: Boolean = false,
) {
    public fun toJson(): Map<String, Any?> = mapOf(
        "group_id" to groupId,
        "name" to name,
        "avatar_url" to avatarUrl,
        "member_count" to memberCount,
        "role" to role,
        "quit" to quit,
    )

    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImConversationGroup = ImConversationGroup(
            groupId = J.str(json, "group_id"),
            name = J.strOpt(json, "name") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            memberCount = J.intOpt(json, "member_count") ?: 0,
            role = J.role(json, "role"),
            quit = J.boolOpt(json, "quit") ?: false,
        )

        /** 存储格式与 [fromServer] 键名相同。 */
        public fun fromJson(json: Map<String, Any?>): ImConversationGroup = fromServer(json)
    }
}

/** 群会话的 [ImConversation.peer] 占位：保持非空，老代码 `conv.peer.xxx` 不受影响。判断是不是群用 `group != null`。 */
private val groupPeer = ImPeer(userId = "", nickname = "", avatarUrl = "")

/**
 * 一个会话（单聊、客服或群）。
 *
 * [unread] 是计算属性（服务端口径），不单独存：[maxCseq]、[readCseq] 都非 null 时为 `maxCseq − readCseq`
 * （群变动消息不计），否则为 `maxSeq − readSeq`（老服务端）。收到 `read` / `read_all` 推送只改已读位置，未读自动跟着变。
 * 要复制并改字段用 `copy(...)`，可空字段显式传 null 即清空。
 */
public data class ImConversation(
    val id: Long,
    /** `c2c` 普通单聊 / `service` 客服 / `group` 群。 */
    val type: String,
    /** 会话对方。群会话是 `userId` 为空串的占位（不是 null），判断是不是群用 [group] `!= null`。 */
    val peer: ImPeer,
    /** 本人清空过记录且之后没有新消息时为 null；极少数情况下服务端也会不给。 */
    val lastMessage: ImMessagePreview? = null,
    val maxSeq: Long,
    val readSeq: Long,
    /** 计数序号（群变动消息不计）的上界与已读位置；老服务端、升级前的本地缓存为 null，此时按 seq 算未读。 */
    val maxCseq: Long? = null,
    val readCseq: Long? = null,
    /** 最后消息时间（UTC），会话列表里非置顶会话按它倒序。 */
    val lastMsgAt: Date,
    /** 本人置顶该会话的时间（UTC），未置顶为 null。 */
    val pinnedAt: Date? = null,
    /** 本人对该会话开了免打扰：[unread] 照常计数（可显示成小红点），但不计入总未读。 */
    val muted: Boolean = false,
    /** 本人清空到的序号，`seq <= clearSeq` 的消息看不到；没清空过为 0。 */
    val clearSeq: Long = 0,
    /**
     * 对方读到哪条：自己发的 `seq <= peerReadSeq` 的消息即对方已读。
     * 站点没开启对方已读、旧版服务端、客服会话为 null，不要显示「已读 / 未读」。
     */
    val peerReadSeq: Long? = null,
    /** 群会话的群信息，其余为 null。 */
    val group: ImConversationGroup? = null,
    /** 群会话里有未读的 @ 我的消息；标已读后变 false。 */
    val atMe: Boolean = false,
) {
    public val isGroup: Boolean get() = group != null

    /** 客服会话的主体标识：平台客服是空串，其他主体是它的标识；不是客服会话为 null。 */
    public val serviceId: String? get() = csServiceId(peer.userId)

    /** 按计数序号算未读：[maxCseq]、[readCseq] 都非 null。 */
    public val hasCseq: Boolean get() = maxCseq != null && readCseq != null

    public val isService: Boolean get() = type == "service"

    public val pinned: Boolean get() = pinnedAt != null

    /** 未读数，群变动消息不计（老服务端计入）。 */
    public val unread: Long
        get() {
            val top = if (hasCseq) maxCseq!! else maxSeq
            val read = if (hasCseq) readCseq!! else readSeq
            return if (top > read) top - read else 0
        }

    /** SDK 内部格式（存储层用），时间为 UTC 毫秒时间戳。 */
    public fun toJson(): Map<String, Any?> = mapOf(
        "id" to id,
        "type" to type,
        "peer" to peer.toJson(),
        "last_message" to lastMessage?.toJson(),
        "max_seq" to maxSeq,
        "read_seq" to readSeq,
        "max_cseq" to maxCseq,
        "read_cseq" to readCseq,
        "last_msg_at" to lastMsgAt.time,
        "pinned_at" to pinnedAt?.time,
        "muted" to muted,
        "clear_seq" to clearSeq,
        "peer_read_seq" to peerReadSeq,
        "group" to group?.toJson(),
        "at_me" to atMe,
    )

    public companion object {
        /**
         * 解析会话列表的一项（接入文档 §5.2 / §10.2）。服务端的 `unread` 字段不读，见 [unread]。
         * 旧版服务端没有 `pinned_at` / `muted` / `clear_seq`，按未置顶、未免打扰、没清空过处理。
         */
        public fun fromServer(json: Map<String, Any?>): ImConversation = ImConversation(
            id = J.long(json, "conversation_id"),
            type = J.str(json, "type"),
            peer = J.mapOpt(json, "peer")?.let { ImPeer.fromServer(it) } ?: groupPeer,
            lastMessage = J.mapOpt(json, "last_message")?.let { ImMessagePreview.fromServer(it) },
            maxSeq = J.long(json, "max_seq"),
            readSeq = J.long(json, "read_seq"),
            maxCseq = J.longOpt(json, "max_cseq"),
            readCseq = J.longOpt(json, "read_cseq"),
            lastMsgAt = J.cst(json, "last_msg_at"),
            pinnedAt = J.cstOpt(json, "pinned_at"),
            muted = J.boolOpt(json, "muted") ?: false,
            clearSeq = J.longOpt(json, "clear_seq") ?: 0,
            peerReadSeq = J.longOpt(json, "peer_read_seq"),
            group = J.mapOpt(json, "group")?.let { ImConversationGroup.fromServer(it) },
            atMe = J.boolOpt(json, "at_me") ?: false,
        )

        /** 读取 [toJson] 的产物（存储层用）。 */
        public fun fromJson(json: Map<String, Any?>): ImConversation = ImConversation(
            id = J.long(json, "id"),
            type = J.str(json, "type"),
            peer = J.mapOpt(json, "peer")?.let { ImPeer.fromJson(it) } ?: groupPeer,
            lastMessage = J.mapOpt(json, "last_message")?.let { ImMessagePreview.fromJson(it) },
            maxSeq = J.long(json, "max_seq"),
            readSeq = J.long(json, "read_seq"),
            maxCseq = J.longOpt(json, "max_cseq"),
            readCseq = J.longOpt(json, "read_cseq"),
            lastMsgAt = J.fromMs(json, "last_msg_at"),
            pinnedAt = J.fromMsOpt(json, "pinned_at"),
            muted = J.boolOpt(json, "muted") ?: false,
            clearSeq = J.longOpt(json, "clear_seq") ?: 0,
            peerReadSeq = J.longOpt(json, "peer_read_seq"),
            group = J.mapOpt(json, "group")?.let { ImConversationGroup.fromJson(it) },
            atMe = J.boolOpt(json, "at_me") ?: false,
        )
    }
}

// MARK: - 群

/** 群资料（我的视角，`GuokitIM.group`）。 */
public data class ImGroup(
    val groupId: String,
    val conversationId: Long,
    val name: String,
    val avatarUrl: String,
    val ownerId: String,
    val notice: String,
    /** 公告发布人，接入方后端发布为 `@system`。 */
    val noticeBy: String,
    val noticeAt: Date? = null,
    /** 全员禁言（群主、管理员不受限）。 */
    val muteAll: Boolean,
    /** 只有群主和管理员能拉人。 */
    val inviteAdminOnly: Boolean,
    val memberCount: Int,
    val dismissed: Boolean,
    val createdAt: Date,
    /** 我的角色：2 群主、1 管理员、0 成员。 */
    val role: Int,
    val quit: Boolean,
    /** 我的禁言到期时间（UTC），没禁言为 null。 */
    val muteUntil: Date? = null,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImGroup = ImGroup(
            groupId = J.str(json, "group_id"),
            conversationId = J.long(json, "conversation_id"),
            name = J.strOpt(json, "name") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            ownerId = J.strOpt(json, "owner_id") ?: "",
            notice = J.strOpt(json, "notice") ?: "",
            noticeBy = J.strOpt(json, "notice_by") ?: "",
            noticeAt = J.cstLenient(json, "notice_at"),
            muteAll = J.boolOpt(json, "mute_all") ?: false,
            inviteAdminOnly = J.boolOpt(json, "invite_admin_only") ?: false,
            memberCount = J.intOpt(json, "member_count") ?: 0,
            dismissed = J.boolOpt(json, "dismissed") ?: false,
            createdAt = J.cst(json, "created_at"),
            role = J.role(json, "role"),
            quit = J.boolOpt(json, "quit") ?: false,
            muteUntil = J.cstLenient(json, "mute_until"),
        )
    }
}

/** 群成员（`GuokitIM.groupMembers`）。 */
public data class ImGroupMember(
    val userId: String,
    val nickname: String,
    val avatarUrl: String,
    val role: Int,
    val muteUntil: Date? = null,
    val joinedAt: Date,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImGroupMember = ImGroupMember(
            userId = J.str(json, "user_id"),
            nickname = J.strOpt(json, "nickname") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            role = J.role(json, "role"),
            muteUntil = J.cstLenient(json, "mute_until"),
            joinedAt = J.cst(json, "joined_at"),
        )
    }
}

/**
 * 拉人时被跳过的人：`not_found` 不存在或已注销、`disabled` 封禁、`blocked` 对方拉黑了你、
 * `not_friend` 站点只允许好友互发而不是好友。
 */
public data class ImGroupSkipped(val userId: String, val reason: String) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImGroupSkipped =
            ImGroupSkipped(J.str(json, "user_id"), J.str(json, "reason"))
    }
}

/** 一条搜索结果（`GuokitIM.searchMessages`）：[conversation] 取本地会话，本地还没有的为 null（用 `message.conversationId` 自己取）。 */
public data class ImSearchHit(val conversation: ImConversation?, val message: ImMessage)

/** 搜索一页结果；[nextCursor] 为 null 表示没有更多。 */
public data class ImSearchResult(val items: List<ImSearchHit>, val nextCursor: String?)

/** 群变动（收到 `group_tip` 消息时发，`groupChangedFlow`）。action 见接入文档 §5.18，将来可能增加。 */
public data class ImGroupChange(
    val conversationId: Long,
    val groupId: String,
    val action: String,
    /** 操作人；接入方后端操作为 `@system`。 */
    val operator: String,
    val targets: List<String>,
    val message: ImMessage,
)

// MARK: - 站点开关

/** 站点开关（`GuokitIM.features`）。旧版服务端没有，全部按没开启。 */
public data class ImFeatures(
    /** 撤回时限（分钟），0 = 没开启，不要显示「撤回」。 */
    val recallMinutes: Int,
    /** 是否显示对方已读。 */
    val readReceipt: Boolean,
    /** 当前用户能发的文件大小上限（MB），0 = 不能发，不要显示「文件」。 */
    val fileMaxMb: Int = 0,
    /** 当前用户能发的视频大小上限（MB），0 = 不能发，不要显示「视频」。 */
    val videoMaxMb: Int = 0,
    /** 只允许好友互发：为 true 时给陌生人发消息会被拒（`IM_NOT_FRIEND`），聊天入口宜提示「加好友后才能聊天」。 */
    val friendOnly: Boolean = false,
    /** 本人的加好友方式（不是站点开关，同在 /me 里）：0 需要验证、1 任何人直接加、2 不允许任何人加。 */
    val addPolicy: Int = 0,
    /** 本人是否允许别人凭个人名片加我（同 [addPolicy]，不是站点开关）；旧版服务端没有，按允许。 */
    val addByCard: Boolean = true,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImFeatures {
            val f = J.jsonMap(json, "features")
            val policy = J.intOpt(json, "add_policy") ?: 0
            return ImFeatures(
                recallMinutes = J.intOpt(f, "recall_minutes") ?: 0,
                readReceipt = J.boolOpt(f, "read_receipt") ?: false,
                fileMaxMb = J.intOpt(f, "file_max_mb") ?: 0,
                videoMaxMb = J.intOpt(f, "video_max_mb") ?: 0,
                friendOnly = J.boolOpt(f, "friend_only") ?: false,
                addPolicy = if (policy in 0..2) policy else 0,
                addByCard = J.boolOpt(json, "add_by_card") ?: true,
            )
        }
    }
}

// MARK: - 好友

/** 好友（接入文档 §5.17）。一行 = 我把他当好友；[mutual] 为 false 表示对方已单向删了我。 */
public data class ImFriend(
    val userId: String,
    val nickname: String = "",
    val avatarUrl: String = "",
    /** 备注，没设为空串。 */
    val remark: String = "",
    /** 本人分组 id；可能残留已删分组的 id，按 `friendGroups()` 过滤。 */
    val groupIds: List<Long> = emptyList(),
    val mutual: Boolean = false,
    /** 成为好友的时间（UTC）。 */
    val createdAt: Date? = null,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImFriend {
            val gids = ArrayList<Long>()
            val raw = json["group_ids"]
            if (raw != null) {
                if (raw !is List<*>) throw J.fail("group_ids", "array")
                for (v in raw) gids.add((v as? Number)?.toLong() ?: throw J.fail("group_ids", "number array"))
            }
            return ImFriend(
                userId = J.str(json, "user_id"),
                nickname = J.strOpt(json, "nickname") ?: "",
                avatarUrl = J.strOpt(json, "avatar_url") ?: "",
                remark = J.strOpt(json, "remark") ?: "",
                groupIds = gids,
                mutual = J.boolOpt(json, "mutual") ?: false,
                createdAt = J.cstOpt(json, "created_at"),
            )
        }
    }
}

/** 好友申请。[userId] 是对方：收到的是申请人，发出的是被申请人。 */
public data class ImFriendRequest(
    val requestId: Long,
    val userId: String,
    val nickname: String,
    val avatarUrl: String,
    val message: String,
    /** `pending` / `accepted` / `rejected` / `expired`（待处理超过 30 天）。 */
    val status: String,
    val createdAt: Date,
    val updatedAt: Date,
    /** 申请来源：空串未标注、`card` 通过个人名片（v1.32.0 起）。保留字符串，将来可能加取值。 */
    val source: String = "",
    /** 推荐人（名片发送者），昵称为当前昵称；没有推荐人或推荐人已注销为 null。 */
    val referrer: ImFriendReferrer? = null,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImFriendRequest = ImFriendRequest(
            requestId = J.long(json, "request_id"),
            userId = J.str(json, "user_id"),
            nickname = J.strOpt(json, "nickname") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            message = J.strOpt(json, "message") ?: "",
            status = J.str(json, "status"),
            createdAt = J.cst(json, "created_at"),
            updatedAt = J.cst(json, "updated_at"),
            source = J.strOpt(json, "source") ?: "",
            referrer = J.mapOpt(json, "referrer")?.let { ImFriendReferrer.fromServer(it) },
        )
    }
}

/** 好友申请的推荐人（`ImFriendRequest.referrer`）。 */
public data class ImFriendReferrer(val userId: String, val nickname: String = "") {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImFriendReferrer =
            ImFriendReferrer(J.str(json, "user_id"), J.strOpt(json, "nickname") ?: "")
    }
}

/** 好友分组。 */
public data class ImFriendGroup(val id: Long, val name: String, val sort: Int) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImFriendGroup =
            ImFriendGroup(J.long(json, "id"), J.str(json, "name"), J.intOpt(json, "sort") ?: 0)
    }
}

// MARK: - 事件载荷

/** 上传进度（`sendProgressFlow`）。 */
public data class ImSendProgress(
    /** 哪条消息，对应 [ImMessage.clientMsgId]。 */
    val clientMsgId: String,
    /** 已交给系统发送的字节数。等于 [total] 只表示发完了，服务端可能还在存，结果以消息状态为准。 */
    val sent: Long,
    val total: Long,
)

/** 「正在输入」的变化（`typingFlow`）。 */
public data class ImTyping(
    val conversationId: Long,
    /** 正在输入的人；客服会话里是客服号（`@cs` 或 `@cs:<主体标识>`）。 */
    val from: String,
    /** true 显示「正在输入」，false 收起（过期，或收到了他的消息）。 */
    val active: Boolean,
)

/** 黑名单的一项。 */
public data class ImBlockItem(
    val userId: String,
    /** 拉黑时间（UTC）。 */
    val createdAt: Date,
    /** 被拉黑方的 IM 昵称、头像；对方没导入过 IM 或服务端早于 v1.30.0 时为空串。 */
    val nickname: String = "",
    val avatarUrl: String = "",
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImBlockItem = ImBlockItem(
            J.str(json, "user_id"),
            J.cst(json, "created_at"),
            J.strOpt(json, "nickname") ?: "",
            J.strOpt(json, "avatar_url") ?: "",
        )
    }
}

/** [GuokitIM.searchUser] 搜到的人（服务端 ≥ v1.30.0）。 */
public data class ImUserSearchResult(
    val userId: String,
    val nickname: String,
    val avatarUrl: String,
    /** 按哪个字段命中：`user_id` 或 `search_key`。服务端不返回搜索号本身，界面显示用户输入的那串即可。 */
    val matchedBy: String,
    /** 他是否已在我的好友列表里。 */
    val isFriend: Boolean,
    /** 搜到的是不是我自己。 */
    val isSelf: Boolean,
) {
    public companion object {
        public fun fromServer(json: Map<String, Any?>): ImUserSearchResult = ImUserSearchResult(
            userId = J.str(json, "user_id"),
            nickname = J.strOpt(json, "nickname") ?: "",
            avatarUrl = J.strOpt(json, "avatar_url") ?: "",
            matchedBy = if (J.strOpt(json, "matched_by") == "search_key") "search_key" else "user_id",
            isFriend = J.boolOpt(json, "is_friend") ?: false,
            isSelf = J.boolOpt(json, "is_self") ?: false,
        )
    }
}

/** 举报原因编码（接入文档 §5.16）：色情低俗、诈骗、骚扰辱骂、广告营销、违法违规、其他。 */
public val reportReasons: List<String> = listOf("porn", "fraud", "harass", "ad", "illegal", "other")

// MARK: - 客服

/** 客服接待状态（接入文档 §10.4）。 */
public enum class ImCsStatus(internal val wire: String) {
    /** 当前没有进行中的咨询。 */
    NONE("none"),

    /** 机器人接待中，可以放「转人工」按钮（见 `GuokitIM.handoffCs`）。 */
    BOT("bot"),

    /** 排队中。 */
    QUEUED("queued"),

    /** 坐席接待中。 */
    ACTIVE("active"),
}

/** `GET /api/imcs/v1/state` 的结果，用于客服会话页顶部的状态条。服务端不推送，按需刷新。 */
public data class ImCsState(
    val status: ImCsStatus,
    /** 当前这次接待的 id；[ImCsStatus.NONE] 时为 0。 */
    val sessionId: Long,
    /** 排队名次（含自己，排第一为 1）；非 [ImCsStatus.QUEUED] 时为 0。 */
    val queuePosition: Int,
    /** 是否有坐席在（在线或忙碌）；坐席都满额时仍为 true。v1.13.0 之前的服务端不给，按 true。 */
    val agentsOnline: Boolean = true,
    /** 站点是否开启了留言。v1.13.0 之前的服务端不给，按 false。 */
    val leaveEnabled: Boolean = false,
) {
    /** 现在可以给用户「留联系方式」的表单（见 `GuokitIM.leaveCs`）：排队中、没有坐席在、站点开了留言。 */
    public val canLeave: Boolean get() = status == ImCsStatus.QUEUED && !agentsOnline && leaveEnabled

    public companion object {
        /** 不认识的 status 按 [ImCsStatus.NONE] 处理，服务端将来加状态时不至于解析失败。 */
        public fun fromServer(json: Map<String, Any?>): ImCsState {
            val raw = json["status"]
            return ImCsState(
                status = ImCsStatus.entries.firstOrNull { it.wire == raw } ?: ImCsStatus.NONE,
                sessionId = J.long(json, "session_id"),
                queuePosition = J.int(json, "queue_position"),
                agentsOnline = J.boolOpt(json, "agents_online") ?: true,
                leaveEnabled = J.boolOpt(json, "leave_enabled") ?: false,
            )
        }
    }
}

// MARK: - 门面返回值
//
// Dart 返回 record 的门面方法，这里各用一个 data class，字段名同 Dart。

/** 黑名单一页（`GuokitIM.blocks`）。 */
public data class ImBlockPage(val items: List<ImBlockItem>, val hasMore: Boolean)

/** 举报结果（`GuokitIM.report`）：[duplicated] 为 true 表示对同一个人已有待处理的举报，返回的是原单。 */
public data class ImReportResult(val reportId: Long, val duplicated: Boolean)

/** 好友申请一页（`GuokitIM.friendRequests`）；[nextCursor] 为 null 表示没有更多。 */
public data class ImFriendRequestPage(val items: List<ImFriendRequest>, val nextCursor: String?)

/** 加好友结果（`GuokitIM.addFriend`）：[status] 为 `friend`（已经是或直接成为好友）或 `pending`（已发申请）。 */
public data class ImAddFriendResult(val status: String, val requestId: Long?)

/** 建群结果（`GuokitIM.createGroup`）：跳过的人在 [skipped] 里。 */
public data class ImCreateGroupResult(val group: ImGroup, val skipped: List<ImGroupSkipped>)

/** 群成员一页（`GuokitIM.groupMembers`）；[nextCursor] 为 null 表示没有更多。 */
public data class ImGroupMemberPage(val items: List<ImGroupMember>, val nextCursor: String?)

/** 拉人进群结果（`GuokitIM.addGroupMembers`）。 */
public data class ImAddGroupMembersResult(val added: List<String>, val skipped: List<ImGroupSkipped>)
