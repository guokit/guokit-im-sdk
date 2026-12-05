// 对应 Dart：flutter/lib/src/push.dart、push_pending_io.dart；iOS：Push.swift
//
// 离线推送：通知参数解析，与登出时没解绑掉的设备的本地记录。登记与补登记逻辑在门面里（GuokitIM.kt）。
//
// 与 Dart 的不可直译处（对外行为一致，做法同 iOS）：
// - `tryParse` 收 `Any?`：阿里云推送在 Android 上给的是 `Map<String, String>`（extraMap）或 JSON 字符串，也接 `JSONObject`。
//   Dart 的字符串插值 `'${v}'` 照 Dart 的口径转字符串（整数不带小数点、布尔为 true / false）。
// - Dart 的 record `PendingUnbind` 改成普通 class：门面要按「是不是同一条」判断（Dart 的 `identical`）。
// - 本地记录照 io 平台：`context.filesDir/guokit_im_push_pending.json`，读写在 `Dispatchers.IO` 上。
//   目录可注入（测试传临时目录）；读写失败吞掉，效果等同只用内存（同 Dart）。
package io.github.guokit.im

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import org.json.JSONTokener
import java.io.File

/** IM 离线推送通知附带的跳转参数（接入文档 §5.20）。 */
public data class ImPushPayload(
    /** 会话号。 */
    val conversationId: Long,
    /** `c2c` / `group` / `service`，同 [ImConversation.type]。 */
    val type: String,
    /** 单聊与客服：对方 user_id（客服为 `@cs` 或 `@cs:<主体标识>`）。 */
    val peer: String? = null,
    /** 群聊：群号。 */
    val groupId: String? = null,
) {
    public companion object {
        /**
         * 解析推送 SDK 给的通知参数：Map 或 JSON 字符串都接（阿里云推送在不同平台给的不一样），
         * 也可以直接传回调里的整条消息（参数在它的 `extras` 里）。
         * 不是 IM 的通知（没有 `im=1`）或缺会话号返回 null。
         */
        public fun tryParse(extras: Any?): ImPushPayload? {
            var data = decode(extras)
            if (data is Map<*, *> && !data.containsKey("im")) {
                data = decode(data["extras"] ?: data["Extras"] ?: data["extra"])
            }
            if (data !is Map<*, *>) return null
            if (interp(data["im"]) != "1") return null
            val id = interp(data["conversation_id"]).toLongOrNull()
            if (id == null || id <= 0) return null
            fun str(key: String): String? = (data[key] as? String)?.takeIf { it.isNotEmpty() }
            return ImPushPayload(
                conversationId = id,
                type = str("conv_type") ?: "c2c",
                peer = str("peer"),
                groupId = str("group_id"),
            )
        }

        /** 字符串按 JSON 解，解不了为 null；JSON 对象转成普通 Map；其余原样。 */
        private fun decode(v: Any?): Any? = when (v) {
            is String -> try {
                ImJson.toPlain(JSONTokener(v).nextValue())
            } catch (_: Exception) {
                null
            }
            is JSONObject, is JSONArray -> ImJson.toPlain(v)
            else -> v
        }

        /** Dart 的 `'${v ?? ''}'`。 */
        private fun interp(v: Any?): String = when (v) {
            null, JSONObject.NULL -> ""
            is Float, is Double -> {
                val d = (v as Number).toDouble()
                // Dart 的 double 插值总带小数点（12.0），int.tryParse 解不了。
                if (d == Math.rint(d) && Math.abs(d) < 9.0e15) "${d.toLong()}.0" else d.toString()
            }
            else -> v.toString()
        }
    }
}

/** 推送设备（`registerPushDevice` 交来的），登出后仍保留：下次登录连上后自动登记。用引用判断是不是同一次交来的。 */
internal class ImPushDevice(val deviceId: String, val platform: String, val appVersion: String?)

/** 登出时没解绑掉的设备：设备号与当时的令牌。用引用判断是不是同一条（Dart 的 `identical`）。 */
internal class PendingUnbind(val deviceId: String, val token: String)

/** 「未解绑记录」的本地文件，App 被杀后下次启动还能补发解绑。 */
internal class PushPendingFile(
    /** 存放目录，默认 `context.filesDir`。 */
    private val directory: () -> File,
) {
    private fun file(): File = File(directory(), "guokit_im_push_pending.json")

    /** 读本地记录；没有、损坏或取不到目录都返回 null。 */
    suspend fun read(): PendingUnbind? = withContext(Dispatchers.IO) {
        try {
            val f = file()
            if (!f.exists()) return@withContext null
            val raw = f.readText()
            if (raw.isEmpty()) return@withContext null
            val m = ImJson.toPlain(JSONTokener(raw).nextValue()) as? Map<*, *> ?: return@withContext null
            val d = text(m["device_id"])
            val t = text(m["token"])
            if (d.isEmpty() || t.isEmpty()) null else PendingUnbind(d, t)
        } catch (_: Exception) {
            null
        }
    }

    /** 写本地记录，null 为删除。失败忽略：内存里还有一份，只是 App 被杀后补不了。 */
    suspend fun write(p: PendingUnbind?) {
        withContext(Dispatchers.IO) {
            try {
                val f = file()
                if (p == null) {
                    f.delete()
                } else {
                    val tmp = File(f.parentFile, f.name + ".tmp")
                    tmp.writeText(ImJson.stringify(mapOf("device_id" to p.deviceId, "token" to p.token)))
                    if (!tmp.renameTo(f)) {
                        f.writeText(tmp.readText())
                        tmp.delete()
                    }
                }
            } catch (_: Exception) {
            }
        }
    }

    /** Dart 的 `'${m[k] ?? ''}'`。 */
    private fun text(v: Any?): String = v?.toString() ?: ""
}
