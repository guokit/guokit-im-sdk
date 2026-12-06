import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';

void main() {
  test('合法卡片逐字段解析，ImMessage.card 取到同一张', () {
    final data = {
      'order_id': 1,
      'im_card': {
        'kind': 'order',
        'title': '订单 #20261123001',
        'subtitle': '待发货',
        'fields': [
          {'label': '金额', 'value': '¥99.00'},
          {'label': '', 'value': '丢弃'},
          {'label': '数量', 'value': 2},
        ],
        'web_link': 'https://shop.example.com/order/1',
        'mp_path': '/pages/order/detail?id=1',
        'mp_appid': 'wx1234567890abcdef',
        'image': 123,
      },
    };
    final card = ImCard.tryParse(data)!;
    expect(card.kind, 'order');
    expect(card.title, '订单 #20261123001');
    expect(card.subtitle, '待发货');
    expect(card.image, isNull);
    expect(card.fields.map((f) => (f.label, f.value)).toList(), [
      ('金额', '¥99.00'),
    ]);
    expect(card.webLink, 'https://shop.example.com/order/1');
    expect(card.appLink, isNull);
    expect(card.mpPath, '/pages/order/detail?id=1');
    expect(card.mpAppid, 'wx1234567890abcdef');

    final msg = ImMessage.fromServer({
      'id': 1,
      'conversation_id': 2,
      'seq': 3,
      'from': 'u2',
      'type': 'custom',
      'content': {'data': data, 'desc': '[订单]'},
      'client_msg_id': 'c1',
      'created_at': '2026-11-23 10:00:00',
    }, me: 'u1');
    expect(msg.card?.title, '订单 #20261123001');
    expect(msg.card?.webLink, 'https://shop.example.com/order/1');
  });

  test('个人名片：userCard 取快照三键；不是名片或缺 user_id 为 null', () {
    ImMessage msg(String type, Map<String, dynamic> content) =>
        ImMessage.fromServer({
          'id': 1,
          'conversation_id': 2,
          'seq': 3,
          'from': 'u2',
          'type': type,
          'content': content,
          'client_msg_id': 'c1',
          'created_at': '2026-12-06 10:00:00',
        }, me: 'u1');
    final c = msg('user_card', {
      'user_id': 'u1003',
      'nickname': '李四',
      'avatar_url': 'https://a/b.png',
    }).userCard!;
    expect(
      (c.userId, c.nickname, c.avatarUrl),
      ('u1003', '李四', 'https://a/b.png'),
    );
    expect(msg('user_card', {'nickname': '李四'}).userCard, isNull);
    expect(msg('text', {'text': 'x', 'user_id': 'u1003'}).userCard, isNull);
  });

  test('缺 title 返回 null', () {
    expect(
      ImCard.tryParse({
        'im_card': {'kind': 'order', 'web_link': 'https://a.example.com'},
      }),
      isNull,
    );
  });
}
