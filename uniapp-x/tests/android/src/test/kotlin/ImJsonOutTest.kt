package uts.sdk.modules.guokitIm

import io.github.guokit.im.ImApiError
import io.github.guokit.im.ImBlockItem
import io.github.guokit.im.ImConnectionState
import io.github.guokit.im.ImConversation
import io.github.guokit.im.ImConversationGroup
import io.github.guokit.im.ImCsState
import io.github.guokit.im.ImCsStatus
import io.github.guokit.im.ImFeatures
import io.github.guokit.im.ImFriend
import io.github.guokit.im.ImFriendGroup
import io.github.guokit.im.ImFriendReferrer
import io.github.guokit.im.ImFriendRequest
import io.github.guokit.im.ImGroup
import io.github.guokit.im.ImGroupChange
import io.github.guokit.im.ImGroupMember
import io.github.guokit.im.ImKickedOutError
import io.github.guokit.im.ImMessage
import io.github.guokit.im.ImMessagePreview
import io.github.guokit.im.ImMessageStatus
import io.github.guokit.im.ImParseError
import io.github.guokit.im.ImPeer
import io.github.guokit.im.ImSearchHit
import io.github.guokit.im.ImSearchResult
import io.github.guokit.im.ImSendProgress
import io.github.guokit.im.ImStateError
import io.github.guokit.im.ImTyping
import io.github.guokit.im.ImUserSearchResult
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import java.util.Date

/** 模型 JSON 出口的字段名必须与 JS SDK `models.ts` 一致：页面侧按这些名字 parseObject，写错不报错只会变 null。 */
@RunWith(RobolectricTestRunner::class)
class ImJsonOutTest {
    private val t0 = Date(1_700_000_000_000L)

    private fun voice() = ImMessage(
        id = 7, clientMsgId = "c7", conversationId = 3, seq = 9, cseq = null, from = "u1", to = "u2", isSelf = true,
        type = "voice", content = mapOf("url" to "https://x/v.m4a", "duration" to 5), status = ImMessageStatus.SENT,
        createdAt = t0, localPath = "/tmp/v.m4a", urlFetchedAt = t0,
    )

    @Test
    fun message() {
        val d = ImJsonOut.message(voice())
        assertEquals(
            setOf(
                "id", "clientMsgId", "conversationId", "seq", "cseq", "from", "to", "groupId", "isSelf", "type", "content",
                "status", "errorCode", "errorMessage", "createdAt", "localPath", "urlFetchedAt", "senderRole", "isBot",
                "isRecalled", "recalledBy", "duration", "fileName", "fileSize",
            ),
            d.keys,
        )
        assertEquals(1_700_000_000_000L, d["createdAt"])
        assertEquals("sent", d["status"])
        assertEquals(5L, d["duration"])
        // 编码后 null 字段要保留（org.json 的 put(null) 会删键）
        val o = JSONObject(ImJsonOut.encode(d))
        assertEquals(true, o.has("groupId") && o.isNull("groupId"))
        assertEquals("https://x/v.m4a", o.getJSONObject("content").getString("url"))
    }

    @Test
    fun messageRoundTrip() {
        val m = voice()
        val back = ImArgs.message(ImArgs.unwrapObject(JSONObject(ImJsonOut.encode(ImJsonOut.message(m)))))
        assertEquals(m.copy(content = back.content), back)
        assertEquals(5, (back.content["duration"] as Number).toInt())
    }

    @Test
    fun conversation() {
        val single = ImConversation(
            id = 3, type = "single", peer = ImPeer("u2", "B", "", "老B"),
            lastMessage = ImMessagePreview(9, "u2", "text", "hi", t0), maxSeq = 9, readSeq = 7, lastMsgAt = t0,
        )
        val d = ImJsonOut.conversation(single)
        assertEquals(
            setOf(
                "id", "type", "peer", "group", "atMe", "serviceId", "lastMessage", "maxSeq", "readSeq", "maxCseq", "readCseq",
                "unread", "lastMsgAt", "pinnedAt", "pinned", "muted", "clearSeq", "peerReadSeq", "isService",
            ),
            d.keys,
        )
        assertEquals(2L, d["unread"])
        assertEquals(setOf("userId", "nickname", "avatarUrl", "remark"), (d["peer"] as Map<*, *>).keys)
        assertEquals(setOf("seq", "from", "type", "preview", "createdAt"), (d["lastMessage"] as Map<*, *>).keys)
        assertNull(d["group"])

        val grp = ImConversation(
            id = 4, type = "group", peer = ImPeer("", "", ""), maxSeq = 1, readSeq = 1, lastMsgAt = t0,
            group = ImConversationGroup("g1", "群", memberCount = 3, role = 2),
        )
        val g = ImJsonOut.conversation(grp)
        assertNull(g["peer"])
        assertEquals(setOf("groupId", "name", "avatarUrl", "memberCount", "role", "quit"), (g["group"] as Map<*, *>).keys)
    }

    @Test
    fun smallModels() {
        assertEquals(
            setOf("recallMinutes", "readReceipt", "fileMaxMb", "videoMaxMb", "friendOnly", "addPolicy", "addByCard"),
            ImJsonOut.features(ImFeatures(2, true)).keys,
        )
        assertEquals(true, ImJsonOut.features(ImFeatures(2, true))["addByCard"])
        assertEquals(false, ImJsonOut.features(ImFeatures(2, true, addByCard = false))["addByCard"])
        val f = ImJsonOut.friend(ImFriend("u2", groupIds = listOf(1L)))
        assertEquals(setOf("userId", "nickname", "avatarUrl", "remark", "groupIds", "mutual", "createdAt"), f.keys)
        assertEquals(0L, f["createdAt"])
        val plain = ImJsonOut.friendRequest(ImFriendRequest(1, "u2", "", "", "", "pending", t0, t0))
        assertEquals(
            setOf("requestId", "userId", "nickname", "avatarUrl", "message", "status", "createdAt", "updatedAt", "source", "referrer"),
            plain.keys,
        )
        assertEquals("", plain["source"])
        assertNull(plain["referrer"])
        // 编码后 referrer 的 null 要保留键
        assertEquals(true, JSONObject(ImJsonOut.encode(plain)).isNull("referrer"))
        val viaCard = ImJsonOut.friendRequest(
            ImFriendRequest(2, "u3", "", "", "", "pending", t0, t0, source = "card", referrer = ImFriendReferrer("u1", "张三")),
        )
        assertEquals("card", viaCard["source"])
        assertEquals(mapOf("userId" to "u1", "nickname" to "张三"), viaCard["referrer"])
        assertEquals(setOf("id", "name", "sort"), ImJsonOut.friendGroup(ImFriendGroup(1, "a", 0)).keys)
        assertEquals(
            setOf(
                "groupId", "conversationId", "name", "avatarUrl", "ownerId", "notice", "noticeBy", "noticeAt", "muteAll",
                "inviteAdminOnly", "memberCount", "dismissed", "createdAt", "role", "quit", "muteUntil",
            ),
            ImJsonOut.group(
                ImGroup(
                    groupId = "g1", conversationId = 4, name = "", avatarUrl = "", ownerId = "u1", notice = "", noticeBy = "",
                    muteAll = false, inviteAdminOnly = false, memberCount = 1, dismissed = false, createdAt = t0, role = 2, quit = false,
                ),
            ).keys,
        )
        assertEquals(
            setOf("userId", "nickname", "avatarUrl", "role", "muteUntil", "joinedAt"),
            ImJsonOut.member(ImGroupMember("u1", "", "", 0, joinedAt = t0)).keys,
        )
        val cs = ImJsonOut.csState(ImCsState(ImCsStatus.QUEUED, 1, 2, agentsOnline = false, leaveEnabled = true))
        assertEquals(setOf("status", "sessionId", "queuePosition", "agentsOnline", "leaveEnabled", "canLeave"), cs.keys)
        assertEquals("queued", cs["status"])
        assertEquals(setOf("conversationId", "from", "active"), ImJsonOut.typing(ImTyping(1, "u2", true)).keys)
        assertEquals(setOf("clientMsgId", "sent", "total"), ImJsonOut.progress(ImSendProgress("c", 1, 2)).keys)
        assertEquals(setOf("userId", "createdAt", "nickname", "avatarUrl"), ImJsonOut.block(ImBlockItem("u2", t0)).keys)
        assertEquals(
            setOf("userId", "nickname", "avatarUrl", "matchedBy", "isFriend", "isSelf"),
            ImJsonOut.userSearch(ImUserSearchResult("u2", "", "", "user_id", isFriend = false, isSelf = false)).keys,
        )
        assertEquals("connected", ImJsonOut.state(ImConnectionState.CONNECTED))
        // 事件 json 必须是合法 JSON：页面侧 JSON.parse
        assertEquals("\"connected\"", ImJsonOut.encode(ImJsonOut.state(ImConnectionState.CONNECTED)))
        assertEquals("3", ImJsonOut.encode(3))
        assertEquals("null", ImJsonOut.encode(null))
    }

    @Test
    fun searchAndGroupChange() {
        val s = ImJsonOut.search(ImSearchResult(listOf(ImSearchHit(null, voice())), null))
        assertEquals(setOf("items", "nextCursor"), s.keys)
        assertEquals(setOf("conversation", "message"), ((s["items"] as List<*>)[0] as Map<*, *>).keys)
        val c = ImJsonOut.groupChange(ImGroupChange(4, "g1", "join", "u1", listOf("u2"), voice()))
        assertEquals(setOf("conversationId", "groupId", "action", "operator", "targets", "message"), c.keys)
    }

    @Test
    fun errorJson() {
        val api = GuokitImBridge.errorJson(ImApiError("IM_TOKEN_INVALID", "过期", 401))
        assertEquals("ImApiError", api["name"])
        assertEquals(401, api["httpStatus"])
        assertEquals("BAD_RESPONSE", GuokitImBridge.errorJson(ImParseError("坏"))["code"])
        assertEquals("ImKickedOutError", GuokitImBridge.errorJson(ImKickedOutError())["name"])
        assertEquals("Error", GuokitImBridge.errorJson(ImStateError.notLoggedIn)["name"])
    }

    @Test
    fun file() {
        assertEquals("/var/a.jpg", ImArgs.file(mapOf("path" to "/var/a.jpg")).path)
        assertEquals("/var/a.jpg", ImArgs.file(mapOf("path" to "file:///var/a.jpg")).path)
        assertThrows(Exception::class.java) { ImArgs.file(null) }
    }
}
