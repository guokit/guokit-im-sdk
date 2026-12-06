// 对应 Dart：flutter/lib/src/sender.dart；iOS：Sender.swift
// 发送（spec §3.5）：文本、图片、语音、文件与视频（路径 / 字节）、位置、自定义、重发，以及上传的附件链接重拉。
//
// 由门面在登录时构造，一次登录一个实例。所有 `send*` / `resend` 都在终态（sent / failed / rejected）
// 完成，**发送失败不抛异常**，看返回消息的 `status` 与 `errorCode`。只有参数用错才抛（`ImArgumentError`）。
//
// 除服务端错误码外，SDK 自己会写的 `errorCode`：
// - `NETWORK`：超时、断网（可重发）；`BAD_RESPONSE`：响应不是合法响应包；
// - `IMAGE_DECODE`：图片解不出宽高；`FILE_READ`：按路径读文件失败；`IMAGE_MISSING` / `VOICE_MISSING` / `FILE_MISSING` / `VIDEO_MISSING`：重发时内容的字节已不在；
// - `KICKED_OUT`：换令牌时接入方 `tokenProvider` 抛了 `ImKickedOutError`（同时已走 `onKickedOut`）；
// - `UNKNOWN`：其他意外异常（`errorMessage` 为异常文本）。
//
// 与 Dart 的不可直译处：
// - Dart 依赖 `ImSync` 只为调一次 `sync.ingest(convId, items, notify: false)`；这里同 iOS 改成注入函数 `ingest`，
//   门面传 `{ id, raw -> sync.ingest(id, raw, notify = false) }`，免得发送层与同步层（片 6）互相绑定签名。
// - 回调：`onUpdated` / `onSnapshot` / `onKickedOut` 是 `suspend`（门面要切进自己的串行调度器；发送器逐个等，事件顺序与 Dart 一致）。
//   `onProgress` 保持同步，**在 OkHttp 的线程上调用**（上传层边写边报），门面在里面只做线程安全、不阻塞的投递（如 `tryEmit`）。
// - 内存里的字节表跨协程读写，用 `ConcurrentHashMap`（对应 Swift actor 的隔离），不给整条发送加锁，多条消息可以同时发。
// - Dart 的 `ArgumentError` 用 `ImArgumentError`；Dart 在 Web 上抛的 `UnsupportedError` 在 Android 上不会发生（恒能按路径读文件），不翻。
// - 带文件的发送：路径版收 `java.io.File`（`localPath` 存 `file.path`），字节版收 `ByteArray`；同名重载区分（Dart 是 `xxx` / `xxxBytes`）。
// - 时长参数 Dart 是 `Duration`，这里是 `Double` 秒（同 iOS）；取整口径照 Dart（先截到毫秒再四舍五入到秒，不足 1 秒算 1 秒），
//   写进 content 的是整秒 `Long`（与 `ImMessage.voiceDuration` 一致）。
// - 默认取图片宽高：Dart 用 `dart:ui` 解第一帧，这里用 `BitmapFactory` 只读边界，EXIF 方向为 5–8（旋转 90°）时宽高互换（同 iOS），
//   与 Flutter 解码后应用方向的结果一致。
// - `client_msg_id`：Dart 用 `uuid` 包的 v4（小写），这里用 `UUID.randomUUID()`（也是 v4）转小写。
// - `content` 取字符串（`as String?`）：Dart 类型不对会抛 TypeError，这里按 null 处理（同 iOS）。
// - 协程取消（`CancellationException`）不吞、原样上抛：Dart 的 Future 不能取消，没有对应；被取消的消息留在「发送中」，
//   存储层下次 `open` 时改成失败。
package io.github.guokit.im

import android.graphics.BitmapFactory
import android.media.ExifInterface
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayInputStream
import java.io.File
import java.util.Date
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/** 图片像素宽高。 */
internal data class ImImageSize(val width: Int, val height: Int)

/** 取图片宽高。 */
internal typealias ImImageSizeReader = suspend (ByteArray) -> ImImageSize

/** 图片解不出宽高（默认取宽高实现抛）。 */
internal class ImImageDecodeError(override val message: String) : Exception(message) {
    override fun toString(): String = message
}

/** 默认用 `BitmapFactory` 只读边界取宽高，按 EXIF 方向换算成显示宽高。 */
internal suspend fun decodeImageSize(bytes: ByteArray): ImImageSize = withContext(Dispatchers.IO) {
    val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, o)
    if (o.outWidth <= 0 || o.outHeight <= 0) throw ImImageDecodeError("不是可识别的图片格式")
    val orientation = try {
        ExifInterface(ByteArrayInputStream(bytes))
            .getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
    } catch (e: Exception) {
        ExifInterface.ORIENTATION_NORMAL
    }
    if (orientation in 5..8) ImImageSize(o.outHeight, o.outWidth) else ImImageSize(o.outWidth, o.outHeight)
}

/** 本地失败（不经服务端）。 */
private class SenderLocalFailure(val code: String, override val message: String) : Exception(message)

internal class ImSender(
    private val api: ImApi,
    private val store: ImStore,
    /** 把服务端消息写进本地（对应 Dart `sync.ingest(convId, items, notify: false)`）。 */
    private val ingest: suspend (conversationId: Long, raw: List<ImRawMap>) -> Unit,
    val me: String,
    /** 发 `messageUpdatedFlow`。 */
    private val onUpdated: suspend (ImMessage) -> Unit,
    /** 推会话快照与总未读。 */
    private val onSnapshot: suspend () -> Unit,
    /** 走踢下线流程（发 `kickedOutFlow`、停止重连）。 */
    private val onKickedOut: suspend () -> Unit,
    /** 发 `sendProgressFlow`。在 OkHttp 的线程上调用，须线程安全、不阻塞。 */
    private val onProgress: (ImSendProgress) -> Unit,
    private val imageSize: ImImageSizeReader = { decodeImageSize(it) },
) {
    companion object {
        /** 上传的附件链接超过这么久（毫秒）就重拉（服务端约 24 小时过期）。 */
        const val URL_MAX_AGE_MS: Long = 20L * 3600 * 1000

        private fun uuid(): String = UUID.randomUUID().toString().lowercase()

        /** 群里被禁言、不在群、群已解散、@all 无权限：重发也不会成功 */
        private val rejectedCodes = setOf(
            "IM_BLOCKED",
            "IM_MESSAGE_REJECTED",
            "IM_NOT_FRIEND",
            "IM_GROUP_MUTED",
            "IM_NOT_GROUP_MEMBER",
            "IM_GROUP_NOT_FOUND",
            "IM_GROUP_PERMISSION_DENIED",
        )

        /** 要先上传的类型 → 发送时 content 带哪些键。 */
        private val media: Map<String, List<String>> = mapOf(
            "image" to listOf("attachment_id", "ticket", "width", "height"),
            "voice" to listOf("attachment_id", "ticket", "duration"),
            "file" to listOf("attachment_id", "ticket", "name"),
            "video" to listOf(
                "attachment_id",
                "ticket",
                "duration",
                "width",
                "height",
                "cover_attachment_id",
                "cover_ticket",
            ),
        )

        /** 内容的字节已不在、又没有本地路径可读时的错误。 */
        private val missing: Map<String, Pair<String, String>> = mapOf(
            "image" to ("IMAGE_MISSING" to "原图已不在内存中，无法重发"),
            "voice" to ("VOICE_MISSING" to "语音已不在内存中，无法重发"),
            "file" to ("FILE_MISSING" to "文件已不在内存中，无法重发"),
            "video" to ("VIDEO_MISSING" to "视频已不在内存中，无法重发"),
        )

        private val defaultNames: Map<String, String> = mapOf(
            "image" to "image.jpg",
            "voice" to "voice.m4a",
            "video" to "video.mp4",
        )

        private fun videoContent(d: Double, w: Int, h: Int): Map<String, Any?> {
            if (w < 1 || w > 20000 || h < 1 || h > 20000) {
                throw ImArgumentError("视频宽高须为 1–20000（当前 $w×$h）")
            }
            return linkedMapOf("duration" to seconds(d, 3600, "视频"), "width" to w.toLong(), "height" to h.toLong())
        }

        /** 时长取整秒；不足 1 秒算 1 秒，超过 [max] 秒抛 [ImArgumentError]。 */
        private fun seconds(d: Double, max: Long, what: String): Long {
            // 对应 Dart `(d.inMilliseconds / 1000).round()`：先截到毫秒，再四舍五入（.5 远离零）
            if (!(d > 0) || d.isInfinite()) throw ImArgumentError("${what}时长须在 $max 秒以内")
            val ms = kotlin.math.truncate(d * 1000)
            val s = Math.round(ms / 1000) // 这里恒为正，半数向上即远离零（kotlin.math.round 是银行家舍入，不能用）
            if (s > max) throw ImArgumentError("${what}时长须在 $max 秒以内")
            return if (s < 1) 1 else s
        }

        private suspend fun <T> read(f: suspend () -> T): T {
            try {
                return f()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw SenderLocalFailure("FILE_READ", e.toString())
            }
        }
    }

    /** bytes 版附件的原始字节，按 clientMsgId 保留到 sent / rejected（failed 时留着给重发）。 */
    private val bytes = ConcurrentHashMap<String, ByteArray>()
    private val filenames = ConcurrentHashMap<String, String>()

    /** 视频封面的字节，按 clientMsgId 保留到传上去为止；只在内存，进程重启后没有，重发就不带封面。 */
    private val covers = ConcurrentHashMap<String, ByteArray>()

    /** [at] 只在群里有效：被 @ 的 user_id，`@all` 为 @所有人（群主、管理员才能用）。 */
    suspend fun sendText(to: String, text: String, groupId: String? = null, at: List<String>? = null): ImMessage {
        if (!at.isNullOrEmpty() && groupId == null) {
            throw ImArgumentError("at 只能用在群消息里")
        }
        val content = linkedMapOf<String, Any?>("text" to text)
        if (!at.isNullOrEmpty()) content["at"] = at
        return sendNew(to, "text", content, groupId = groupId)
    }

    suspend fun sendLocation(
        to: String,
        lat: Double,
        lng: Double,
        name: String? = null,
        address: String? = null,
        groupId: String? = null,
    ): ImMessage {
        val content = linkedMapOf<String, Any?>("lat" to lat, "lng" to lng)
        if (name != null) content["name"] = name
        if (address != null) content["address"] = address
        return sendNew(to, "location", content, groupId = groupId)
    }

    /** 个人名片只带 `user_id`，昵称头像由服务端补快照（接入文档 §5.1）。 */
    suspend fun sendUserCard(to: String, userId: String, groupId: String? = null): ImMessage =
        sendNew(to, "user_card", linkedMapOf("user_id" to userId), groupId = groupId)

    /** [data] 必须是 JSON 对象（服务端要求），[desc] 用于会话预览与离线推送文字。 */
    suspend fun sendCustom(to: String, data: Map<String, Any?>, desc: String, groupId: String? = null): ImMessage =
        sendNew(to, "custom", linkedMapOf("data" to data, "desc" to desc), groupId = groupId)

    /** 按路径发图。重发时按 `localPath` 重读。 */
    suspend fun sendImage(to: String, file: File, groupId: String? = null): ImMessage =
        sendNew(to, "image", emptyMap(), localPath = file.path, groupId = groupId)

    /** 按字节发图。字节在内存里保留到终态，失败后可重发。 */
    suspend fun sendImage(
        to: String,
        bytes: ByteArray,
        filename: String = "image.jpg",
        groupId: String? = null,
    ): ImMessage {
        val cid = uuid()
        this.bytes[cid] = bytes
        filenames[cid] = filename
        return sendNew(to, "image", emptyMap(), clientMsgId = cid, groupId = groupId)
    }

    /** 按路径发语音。[duration] 为录音时长（秒），四舍五入到秒，须在 60 秒以内。重发时按 `localPath` 重读。 */
    suspend fun sendVoice(to: String, file: File, duration: Double, groupId: String? = null): ImMessage =
        sendNew(
            to,
            "voice",
            linkedMapOf("duration" to seconds(duration, 60, "语音")),
            localPath = file.path,
            groupId = groupId,
        )

    /** 按字节发语音。字节在内存里保留到终态，失败后可重发。 */
    suspend fun sendVoice(
        to: String,
        bytes: ByteArray,
        duration: Double,
        filename: String = "voice.m4a",
        groupId: String? = null,
    ): ImMessage {
        val s = seconds(duration, 60, "语音")
        val cid = uuid()
        this.bytes[cid] = bytes
        filenames[cid] = filename
        return sendNew(to, "voice", linkedMapOf("duration" to s), clientMsgId = cid, groupId = groupId)
    }

    /** 按路径发文件，边读边传。[name] 缺省取文件名，扩展名要和内容对得上。重发时按 `localPath` 重读。 */
    suspend fun sendFile(to: String, file: File, name: String? = null, groupId: String? = null): ImMessage =
        sendNew(to, "file", linkedMapOf("name" to (name ?: file.name)), localPath = file.path, groupId = groupId)

    /** 按字节发文件，[name] 即文件名。字节在内存里保留到终态，失败后可重发。 */
    suspend fun sendFile(to: String, bytes: ByteArray, name: String, groupId: String? = null): ImMessage {
        val cid = uuid()
        this.bytes[cid] = bytes
        return sendNew(to, "file", linkedMapOf("name" to name), clientMsgId = cid, groupId = groupId)
    }

    /** 按路径发视频，边读边传。[duration] 秒，四舍五入到秒，须在 3600 秒以内；[coverBytes] 是封面图片。重发时按 `localPath` 重读。 */
    suspend fun sendVideo(
        to: String,
        file: File,
        duration: Double,
        width: Int,
        height: Int,
        coverBytes: ByteArray? = null,
        groupId: String? = null,
    ): ImMessage {
        val content = videoContent(duration, width, height)
        val cid = uuid()
        if (coverBytes != null) covers[cid] = coverBytes
        return sendNew(to, "video", content, clientMsgId = cid, localPath = file.path, groupId = groupId)
    }

    /** 按字节发视频。字节在内存里保留到终态，失败后可重发。 */
    suspend fun sendVideo(
        to: String,
        bytes: ByteArray,
        duration: Double,
        width: Int,
        height: Int,
        coverBytes: ByteArray? = null,
        filename: String = "video.mp4",
        groupId: String? = null,
    ): ImMessage {
        val content = videoContent(duration, width, height)
        val cid = uuid()
        this.bytes[cid] = bytes
        filenames[cid] = filename
        if (coverBytes != null) covers[cid] = coverBytes
        return sendNew(to, "video", content, clientMsgId = cid, groupId = groupId)
    }

    /** 重发一条 failed 消息，沿用原 clientMsgId（服务端幂等）。rejected 不允许重发。 */
    suspend fun resend(failed: ImMessage): ImMessage {
        // isSelf 是这条消息所属账号的，换号后还要核是不是当前账号的
        if (failed.status != ImMessageStatus.FAILED || failed.from != me) {
            throw ImArgumentError("只能重发本人的 failed 消息（当前 ${failed.status.wire}）")
        }
        val current = store.getMessageByClientMsgId(me, failed.clientMsgId) ?: failed
        if (current.status == ImMessageStatus.SENT) return current
        val local = current.copy(status = ImMessageStatus.SENDING, errorCode = null, errorMessage = null)
        store.upsertMessage(local)
        onUpdated(local)
        return deliver(local)
    }

    /**
     * 图片可用地址：非图片 null；外链图原样返回；上传图链接为空或取得超过 [URL_MAX_AGE_MS] 时重拉这条消息，
     * 更新本地并发 `onUpdated` 后返回新地址。重拉失败返回旧地址，不抛。
     * 未确认（发送中 / 失败）的上传图没有会话可重拉，返回上传时拿到的临时链接（约 24 小时有效）；
     * 按路径发的图在本机优先用 `localPath` 显示。
     */
    suspend fun imageUrl(message: ImMessage): String? = if (message.type == "image") mediaUrl(message, "url") else null

    /** 语音可用地址，规则同 [imageUrl]；非语音 null。 */
    suspend fun voiceUrl(message: ImMessage): String? = if (message.type == "voice") mediaUrl(message, "url") else null

    /** 文件下载地址（下载下来是原文件名），规则同 [imageUrl]；非文件 null。 */
    suspend fun fileUrl(message: ImMessage): String? = if (message.type == "file") mediaUrl(message, "url") else null

    /** 视频可用地址，规则同 [imageUrl]；非视频 null。 */
    suspend fun videoUrl(message: ImMessage): String? = if (message.type == "video") mediaUrl(message, "url") else null

    /** 视频封面可用地址，规则同 [imageUrl]；非视频、没有封面 null。 */
    suspend fun videoCoverUrl(message: ImMessage): String? {
        // 没有封面时服务端给的 cover_attachment_id 是 0、cover_url 是空串，不能当成链接过期去重拉。
        val cover = if (message.type == "video") message.content["cover_attachment_id"] else null
        if (cover == null || (cover is Number && cover.toDouble() == 0.0)) return null
        return mediaUrl(message, "cover_url")
    }

    private suspend fun mediaUrl(message: ImMessage, key: String): String? {
        val m = message.id?.let { store.getMessageById(it) } ?: message
        val url = m.content[key] as? String
        if (!m.content.containsKey("attachment_id")) return url
        val convId = m.conversationId ?: return url
        val seq = m.seq ?: return url
        val fetched = m.urlFetchedAt
        if (!url.isNullOrEmpty() && fetched != null && Date().time - fetched.time < URL_MAX_AGE_MS) {
            return url
        }
        try {
            val r = api.messages(convId, afterSeq = seq - 1, limit = 1)
            ingest(convId, r.items)
            val latest = if (m.id == null) {
                store.getMessageByClientMsgId(m.from, m.clientMsgId)
            } else {
                store.getMessageById(m.id)
            }
            if (latest != null) {
                onUpdated(latest)
                return latest.content[key] as? String
            }
        } catch (e: ImKickedOutError) {
            onKickedOut()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // 重拉失败：返回旧地址。
        }
        return url
    }

    // MARK: - 内部

    private suspend fun sendNew(
        to: String,
        type: String,
        content: Map<String, Any?>,
        clientMsgId: String? = null,
        localPath: String? = null,
        groupId: String? = null,
    ): ImMessage {
        // 群消息 to 恒为空串；单聊 to 必填
        if (if (groupId != null) groupId.isEmpty() else to.isEmpty()) {
            throw ImArgumentError("to 与 groupId 必须且只能给一个（发群消息时 to 传空串）")
        }
        val conversationId = if (groupId != null) {
            store.conversationByGroup(groupId)?.id
        } else {
            store.conversationByPeer(to)?.id
        }
        val local = ImMessage(
            clientMsgId = clientMsgId ?: uuid(),
            conversationId = conversationId,
            from = me,
            to = if (groupId != null) "" else to,
            groupId = groupId,
            isSelf = true,
            type = type,
            content = content,
            status = ImMessageStatus.SENDING,
            createdAt = Date(),
            localPath = localPath,
        )
        store.upsertMessage(local)
        onUpdated(local)
        return deliver(local)
    }

    /** 从 sending 走到终态。任何异常都转成 failed / rejected，不往外抛（协程取消除外）。 */
    private suspend fun deliver(local: ImMessage): ImMessage {
        return try {
            deliverInner(local)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // 兜底（如登出后存储已关闭）：不落库，直接返回失败版本。
            local.copy(status = ImMessageStatus.FAILED, errorCode = "UNKNOWN", errorMessage = e.toString())
        }
    }

    private suspend fun deliverInner(local: ImMessage): ImMessage {
        var msg = local
        try {
            if (media.containsKey(msg.type) && !msg.content.containsKey("attachment_id")) {
                msg = uploadCover(msg) // 分两步各自落库：正文失败时，传好的封面不丢
                msg = upload(msg)
            }
            val keys = media[msg.type]
            val content: Map<String, Any?> = if (keys == null) {
                msg.content
            } else {
                val c = LinkedHashMap<String, Any?>()
                for (k in keys) {
                    val v = msg.content[k]
                    if (v != null) c[k] = v
                }
                c
            }
            val resp = api.sendMessage(
                to = msg.to,
                type = msg.type,
                content = content,
                clientMsgId = msg.clientMsgId,
                groupId = msg.groupId,
            )
            val r = store.upsertMessage(ImMessage.fromServer(resp, me = me, peerId = msg.to))
            forget(msg.clientMsgId)
            onUpdated(r.message)
            onSnapshot()
            return r.message
        } catch (e: ImKickedOutError) {
            onKickedOut()
            return finish(msg, ImMessageStatus.FAILED, "KICKED_OUT", e.message)
        } catch (e: ImApiError) {
            val rejected = e.code in rejectedCodes
            return finish(msg, if (rejected) ImMessageStatus.REJECTED else ImMessageStatus.FAILED, e.code, e.message)
        } catch (e: SenderLocalFailure) {
            return finish(msg, ImMessageStatus.FAILED, e.code, e.message)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // 其余异常（多为 tokenProvider 自家接口断网）按临时失败处理：落库为 failed 并发事件，可重发。
            return finish(msg, ImMessageStatus.FAILED, "NETWORK", e.toString())
        }
    }

    /**
     * 上传视频封面，成功后写回本地，重发时不再传。没有封面、或已传过的原样返回。
     * 服务端不收这张封面就不带封面继续发（再试也一样）；网络等其他失败照常上抛，重发时再传。
     */
    private suspend fun uploadCover(msg: ImMessage): ImMessage {
        val cid = msg.clientMsgId
        val cover = covers[cid] ?: return msg
        try {
            val up = api.upload({ ImUploadBody.bytes(cover) }, "cover.jpg")
            val content = LinkedHashMap(msg.content)
            content["cover_attachment_id"] = up.attachmentId
            content["cover_ticket"] = up.ticket
            content["cover_url"] = up.url
            val saved = store.upsertMessage(msg.copy(content = content)).message
            covers.remove(cid)
            return saved
        } catch (e: ImApiError) {
            if (e.code != "VALIDATION") throw e
            covers.remove(cid)
            return msg
        }
    }

    /**
     * 取内容 →（图片解宽高）→ 上传；成功后把附件 id、凭证等写回本地，重发时不再上传。
     * 按路径发的文件、视频边读边传，其余整个读进内存。
     */
    private suspend fun upload(msg: ImMessage): ImMessage {
        val cid = msg.clientMsgId
        val type = msg.type
        val path = if (ImFileReader.canReadFiles) msg.localPath else null
        val streamed = type == "file" || type == "video"
        var data = bytes[cid]
        if (data == null) {
            if (path == null) {
                val (code, message) = missing.getValue(type)
                throw SenderLocalFailure(code, message)
            }
            if (!streamed) data = read { ImFileReader.readFileBytes(path) }
        }
        var size: ImImageSize? = null
        if (type == "image") {
            size = try {
                imageSize(data!!)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                throw SenderLocalFailure("IMAGE_DECODE", "无法识别图片：$e")
            }
        }
        val filename = msg.fileName ?: filenames[cid] ?: (if (path == null) defaultNames.getValue(type) else File(path).name)
        var total = 0L
        val active = AtomicBoolean(true) // 超时后底层请求还在传，不再报它的进度
        val body = data
        try {
            val up = api.upload(
                open = {
                    val b = if (body != null) {
                        ImUploadBody.bytes(body)
                    } else {
                        ImUploadBody(read { ImFileReader.fileLength(path!!) }, ImFileReader.openFile(path!!))
                    }
                    total = b.length
                    b
                },
                filename = filename,
                kind = type,
                onProgress = { sent, t ->
                    if (active.get()) onProgress(ImSendProgress(clientMsgId = cid, sent = sent, total = t))
                },
            )
            val content = LinkedHashMap(msg.content)
            content["attachment_id"] = up.attachmentId
            content["ticket"] = up.ticket
            if (size != null) {
                content["width"] = size.width.toLong()
                content["height"] = size.height.toLong()
            }
            if (streamed) content["size"] = total
            content["url"] = up.url
            return store.upsertMessage(msg.copy(content = content)).message
        } finally {
            active.set(false)
        }
    }

    private suspend fun finish(msg: ImMessage, status: ImMessageStatus, code: String, message: String): ImMessage {
        val r = store.upsertMessage(msg.copy(status = status, errorCode = code, errorMessage = message))
        // 推送可能已先把它合并成 sent，store 不会降级，以落库结果为准。
        if (r.message.status != ImMessageStatus.FAILED) forget(msg.clientMsgId)
        onUpdated(r.message)
        return r.message
    }

    private fun forget(cid: String) {
        bytes.remove(cid)
        filenames.remove(cid)
        covers.remove(cid)
    }
}
