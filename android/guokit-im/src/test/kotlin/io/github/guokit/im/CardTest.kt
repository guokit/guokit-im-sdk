// 对应 Dart：flutter/test/card_test.dart
package io.github.guokit.im

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class CardTest {
    @Test
    fun `合法卡片逐字段解析，ImMessage 的 card 取到同一张`() {
        val data = mapOf(
            "order_id" to 1L,
            "im_card" to mapOf(
                "kind" to "order",
                "title" to "订单 #20261123001",
                "subtitle" to "待发货",
                "fields" to listOf(
                    mapOf("label" to "金额", "value" to "¥99.00"),
                    mapOf("label" to "", "value" to "丢弃"),
                    mapOf("label" to "数量", "value" to 2L),
                ),
                "web_link" to "https://shop.example.com/order/1",
                "mp_path" to "/pages/order/detail?id=1",
                "mp_appid" to "wx1234567890abcdef",
                "image" to 123L,
            ),
        )
        val card = ImCard.tryParse(data)!!
        assertEquals("order", card.kind)
        assertEquals("订单 #20261123001", card.title)
        assertEquals("待发货", card.subtitle)
        assertNull(card.image)
        assertEquals(listOf("金额" to "¥99.00"), card.fields.map { it.label to it.value })
        assertEquals("https://shop.example.com/order/1", card.webLink)
        assertNull(card.appLink)
        assertEquals("/pages/order/detail?id=1", card.mpPath)
        assertEquals("wx1234567890abcdef", card.mpAppid)

        val msg = ImMessage.fromServer(
            mapOf(
                "id" to 1L,
                "conversation_id" to 2L,
                "seq" to 3L,
                "from" to "u2",
                "type" to "custom",
                "content" to mapOf("data" to data, "desc" to "[订单]"),
                "client_msg_id" to "c1",
                "created_at" to "2026-11-23 10:00:00",
            ),
            me = "u1",
        )
        assertEquals("订单 #20261123001", msg.card?.title)
        assertEquals("https://shop.example.com/order/1", msg.card?.webLink)
    }

    @Test
    fun `缺 title 返回 null`() {
        assertNull(
            ImCard.tryParse(
                mapOf("im_card" to mapOf("kind" to "order", "web_link" to "https://a.example.com")),
            ),
        )
    }

    @Test
    fun `个人名片：userCard 取快照三键，非名片或缺 user_id 为 null`() {
        fun msg(type: String, content: Map<String, Any?>) = ImMessage.fromServer(
            mapOf(
                "id" to 1L, "conversation_id" to 2L, "seq" to 3L, "from" to "u2", "type" to type,
                "content" to content, "client_msg_id" to "c1", "created_at" to "2026-12-06 10:00:00",
            ),
            me = "u1",
        )
        val card = msg("user_card", mapOf("user_id" to "u1003", "nickname" to "李四", "avatar_url" to "https://a/x.png"))
        assertEquals(ImUserCard("u1003", "李四", "https://a/x.png"), card.userCard)
        assertNull(msg("text", mapOf("text" to "hi")).userCard)
        assertNull(msg("user_card", mapOf("nickname" to "李四")).userCard)
    }

    @Test
    fun `features 读 add_by_card，缺省按允许；申请带来源与推荐人，缺省为空`() {
        assertEquals(false, ImFeatures.fromServer(mapOf("add_by_card" to false)).addByCard)
        assertEquals(true, ImFeatures.fromServer(emptyMap()).addByCard)
        val base = mapOf(
            "request_id" to 9L, "user_id" to "u2", "status" to "pending",
            "created_at" to "2026-12-06 10:00:00", "updated_at" to "2026-12-06 10:00:00",
        )
        val r = ImFriendRequest.fromServer(
            base + mapOf("source" to "card", "referrer" to mapOf("user_id" to "u1002", "nickname" to "李四")),
        )
        assertEquals("card", r.source)
        assertEquals(ImFriendReferrer("u1002", "李四"), r.referrer)
        val old = ImFriendRequest.fromServer(base)
        assertEquals("", old.source)
        assertNull(old.referrer)
    }
}
