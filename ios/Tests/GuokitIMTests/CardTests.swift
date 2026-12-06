// 对应 Dart：flutter/test/card_test.dart
import XCTest
@testable import GuokitIM

final class CardTests: XCTestCase {
    func testValidCardParsedFieldByField() throws {
        let data: JSONValue = [
            "order_id": 1,
            "im_card": [
                "kind": "order",
                "title": "订单 #20261123001",
                "subtitle": "待发货",
                "fields": [
                    ["label": "金额", "value": "¥99.00"],
                    ["label": "", "value": "丢弃"],
                    ["label": "数量", "value": 2],
                ],
                "web_link": "https://shop.example.com/order/1",
                "mp_path": "/pages/order/detail?id=1",
                "mp_appid": "wx1234567890abcdef",
                "image": 123,
            ],
        ]
        let card = try XCTUnwrap(ImCard.tryParse(data))
        XCTAssertEqual(card.kind, "order")
        XCTAssertEqual(card.title, "订单 #20261123001")
        XCTAssertEqual(card.subtitle, "待发货")
        XCTAssertNil(card.image)
        XCTAssertEqual(card.fields, [ImCardField(label: "金额", value: "¥99.00")])
        XCTAssertEqual(card.webLink, "https://shop.example.com/order/1")
        XCTAssertNil(card.appLink)
        XCTAssertEqual(card.mpPath, "/pages/order/detail?id=1")
        XCTAssertEqual(card.mpAppid, "wx1234567890abcdef")

        let msg = try ImMessage.fromServer([
            "id": 1,
            "conversation_id": 2,
            "seq": 3,
            "from": "u2",
            "type": "custom",
            "content": ["data": data.toAny(), "desc": "[订单]"],
            "client_msg_id": "c1",
            "created_at": "2026-11-23 10:00:00",
        ], me: "u1")
        XCTAssertEqual(msg.card?.title, "订单 #20261123001")
        XCTAssertEqual(msg.card?.webLink, "https://shop.example.com/order/1")
    }

    func testUserCardParsedAndNilForOtherTypesOrMissingUserId() throws {
        let msg = try ImMessage.fromServer([
            "id": 9001, "conversation_id": 2, "seq": 3, "from": "u2", "type": "user_card",
            "content": ["user_id": "u1003", "nickname": "王五", "avatar_url": "https://a.example.com/w.png"],
            "client_msg_id": "c1", "created_at": "2026-12-06 10:00:00",
        ], me: "u1")
        XCTAssertEqual(msg.userCard, ImUserCard(userId: "u1003", nickname: "王五", avatarUrl: "https://a.example.com/w.png"))
        var text = msg
        text.type = "text"
        XCTAssertNil(text.userCard)
        var empty = msg
        empty.content = ["nickname": "王五"]
        XCTAssertNil(empty.userCard)
    }

    func testMissingTitleReturnsNil() {
        XCTAssertNil(ImCard.tryParse([
            "im_card": ["kind": "order", "web_link": "https://a.example.com"],
        ]))
    }
}
