import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/bubbles/message_row.dart';
import 'package:guokit_im_ui/src/search/pick_conversation_page.dart';
import 'package:guokit_im_ui/src/search/search_text.dart';

import 'support/fake_im.dart';

ImMessage _card(String userId, String nickname) => ImMessage(
  id: 42,
  clientMsgId: 'c42',
  conversationId: 1,
  seq: 1,
  from: 'u2',
  to: 'me',
  isSelf: false,
  type: 'user_card',
  content: {'user_id': userId, 'nickname': nickname, 'avatar_url': ''},
  status: ImMessageStatus.sent,
  createdAt: DateTime.utc(2026, 12, 6),
);

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

Future<void> _pump(WidgetTester tester, GuokitIm im, Widget page) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    MaterialApp(
      home: GuokitImUi(im: im, myNickname: '王磊', child: page),
    ),
  );
  await _settle(tester);
}

Map<String, Object?> _request(int id, {Map<String, Object?>? referrer}) => {
  'request_id': id,
  'user_id': 'r$id',
  'nickname': '申请人$id',
  'avatar_url': '',
  'message': '你好',
  'status': 'pending',
  'created_at': '2026-12-01 10:00:00',
  'updated_at': '2026-12-01 10:00:00',
  'source': referrer == null ? '' : 'card',
  'referrer': referrer,
};

void main() {
  testWidgets('名片气泡：头像昵称与「个人名片」；点开资料卡加好友带 cardMessageId，名片无效显示服务端文字；自己的名片不响应', (tester) async {
    final bodies = <Map<String, dynamic>>[];
    var invalid = false;
    final server = FakeServer({
      'POST /friends': (req) {
        bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
        return invalid ? imError('VALIDATION', '名片无效') : {'status': 'pending', 'request_id': 9};
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(
      tester,
      im,
      Scaffold(
        body: ImMessageRow(message: _card('u_feng', '冯雪'), senderName: '林晓'),
      ),
    );
    expect(find.text('冯雪'), findsOneWidget);
    expect(find.text('个人名片'), findsOneWidget);

    await tester.tap(find.text('冯雪'));
    await tester.pumpAndSettle();
    expect(tester.widget<ImUserCardPage>(find.byType(ImUserCardPage)).cardMessageId, 42);
    await tester.tap(find.byKey(const Key('im-card-add')));
    await _settle(tester);
    expect(bodies.last, containsPair('source', 'card'));
    expect(bodies.last, containsPair('card_message_id', 42));
    expect(find.text('申请已发送'), findsOneWidget);

    invalid = true;
    await tester.tap(find.byKey(const Key('im-card-add')));
    await _settle(tester);
    expect(find.text('名片无效'), findsOneWidget);

    await _pump(
      tester,
      im,
      Scaffold(
        body: ImMessageRow(message: _card('me', '王磊'), senderName: '林晓'),
      ),
    );
    await tester.tap(find.text('王磊'));
    await tester.pumpAndSettle();
    expect(find.byType(ImUserCardPage), findsNothing);
  });

  testWidgets('「+」→ 个人名片 → 选好友页选「我自己」即发出；客服会话没有这个入口', (tester) async {
    Map<String, dynamic>? sent;
    final server = FakeServer({
      'POST /messages': (req) {
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return {
          'id': 77,
          'conversation_id': 7,
          'seq': 1,
          'from': 'me',
          'to': 'u9',
          'type': 'user_card',
          'content': {'user_id': 'me', 'nickname': '名片里的我', 'avatar_url': ''},
          'client_msg_id': sent!['client_msg_id'],
          'created_at': '2026-12-06 10:00:00',
        };
      },
      'GET /api/imcs/v1/state': (_) => {'status': 'none', 'session_id': 0, 'queue_position': 0, 'agents_online': true},
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.peer('u9'));

    await tester.tap(find.byKey(const Key('im-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('个人名片'));
    await tester.pumpAndSettle();
    expect(find.text('选择好友'), findsOneWidget);
    expect(find.byKey(const Key('im-select-done')), findsNothing);
    await tester.tap(find.byKey(const Key('im-select-myself')));
    await tester.pumpAndSettle();
    await _settle(tester);
    expect(sent?['type'], 'user_card');
    expect(sent?['content'], {'user_id': 'me'});
    expect(find.text('名片里的我'), findsOneWidget);

    await _pump(tester, im, ImChatPage.service());
    await tester.tap(find.byKey(const Key('im-more')));
    await tester.pumpAndSettle();
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('个人名片'), findsNothing);
  });

  testWidgets('隐私：「允许通过名片添加我」读 addByCard，切换即保存，失败回滚并提示', (tester) async {
    final bodies = <String>[];
    var fail = false;
    final server = FakeServer({
      'GET /me': (_) => {'user_id': 'me', 'nickname': '我', 'avatar_url': '', 'add_policy': 0, 'add_by_card': false},
      'PUT /me/friend-settings': (req) {
        bodies.add(req.body);
        return fail ? imError('INTERNAL', '保存失败') : <String, Object>{};
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImPrivacyPage());
    SwitchListTile tile() => tester.widget<SwitchListTile>(find.byKey(const Key('im-privacy-by-card')));
    expect(tile().value, false);

    await tester.tap(find.byKey(const Key('im-privacy-by-card')));
    await _settle(tester);
    expect(bodies.last, contains('"add_by_card":true'));
    expect(tile().value, true);

    fail = true;
    await tester.tap(find.byKey(const Key('im-privacy-by-card')));
    await _settle(tester);
    expect(tile().value, true);
    expect(find.text('保存失败'), findsOneWidget);
  });

  testWidgets('新的朋友：收到的有推荐人时显示「通过 X 的名片」，附言在其下；发出的不显示', (tester) async {
    final server = FakeServer({
      'GET /friend-requests': (r) => {
        'items': r.url.queryParameters['box'] == 'out'
            ? [
                _request(5, referrer: {'user_id': 'u_z', 'nickname': '张三'}),
              ]
            : [
                _request(1, referrer: {'user_id': 'u_z', 'nickname': '张三'}),
                _request(2),
              ],
        'next_cursor': '',
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImNewFriendsPage());
    expect(find.text('通过 张三 的名片'), findsOneWidget);
    expect(find.byKey(const Key('im-request-via-2')), findsNothing);
    final via = tester.getRect(find.byKey(const Key('im-request-via-1')));
    expect(tester.getRect(find.text('你好').first).top, greaterThan(via.top));

    await tester.tap(find.text('发出的'));
    await tester.pumpAndSettle();
    await _settle(tester);
    expect(find.byKey(const Key('im-request-via-5')), findsNothing);
  });

  test('搜索摘要：user_card 为「[个人名片] 昵称」', () {
    expect(searchSource(_card('u_feng', '冯雪'), const ImUiStrings()), '[个人名片] 冯雪');
  });

  group('推荐给朋友', () {
    Map<String, Object?> conv(
      int id, {
      String type = 'c2c',
      String peer = '',
      String nick = '',
      Map<String, Object?>? group,
    }) => {
      'conversation_id': id,
      'type': type,
      'peer': {'user_id': peer, 'nickname': nick, 'avatar_url': ''},
      'max_seq': 1,
      'read_seq': 1,
      'last_msg_at': '2026-12-05 10:00:00',
      'group': group,
    };

    FakeServer server(Object? Function(Map<String, dynamic> body) onSend) => FakeServer({
      'GET /friends': (_) => {
        'items': [friendJson('u_feng', '冯雪'), friendJson('u9', '林晓')],
        'next_cursor': '',
      },
      'GET /conversations': (_) => {
        'items': [
          conv(7, peer: 'u9', nick: '林晓'),
          conv(8, type: 'group', group: {'group_id': 'g1', 'name': '项目群', 'member_count': 3, 'role': 0, 'quit': false}),
          conv(9, type: 'group', group: {'group_id': 'g2', 'name': '旧群', 'member_count': 3, 'role': 0, 'quit': true}),
          conv(10, type: 'service', peer: '@cs', nick: '平台客服'),
        ],
        'next_cursor': '',
      },
      'POST /messages': (req) => onSend(jsonDecode(req.body) as Map<String, dynamic>),
    });

    Future<void> openPicker(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('im-card-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('im-card-recommend')));
      await tester.pumpAndSettle();
      await _settle(tester);
    }

    testWidgets('资料卡更多 → 选择会话（无客服、无已退的群），搜索后选群确认即发，提示「已发送」回到资料卡', (tester) async {
      Map<String, dynamic>? sent;
      final im = await loggedInIm(
        tester,
        server((body) {
          sent = body;
          return {
            'id': 88,
            'conversation_id': 8,
            'seq': 2,
            'from': 'me',
            'to': '',
            'group_id': 'g1',
            'type': 'user_card',
            'content': {'user_id': 'u_feng', 'nickname': '冯雪', 'avatar_url': ''},
            'client_msg_id': body['client_msg_id'],
            'created_at': '2026-12-06 10:00:00',
          };
        }),
      );
      await _pump(tester, im, const ImUserCardPage(userId: 'u_feng'));
      await openPicker(tester);
      expect(find.text('选择会话'), findsOneWidget);
      expect(find.byKey(const Key('im-pick-conv-7')), findsOneWidget);
      expect(find.byKey(const Key('im-pick-conv-8')), findsOneWidget);
      expect(find.byKey(const Key('im-pick-conv-9')), findsNothing);
      expect(find.byKey(const Key('im-pick-conv-10')), findsNothing);

      await tester.enterText(find.byKey(const Key('im-search-input')), '项目');
      await tester.pump();
      expect(find.byKey(const Key('im-pick-conv-7')), findsNothing);
      await tester.tap(find.byKey(const Key('im-pick-conv-8')));
      await tester.pumpAndSettle();
      expect(find.text('把 冯雪 的名片发给 项目群？'), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await _settle(tester);
      expect(sent?['group_id'], 'g1');
      expect(sent?['type'], 'user_card');
      expect(sent?['content'], {'user_id': 'u_feng'});
      expect(find.text('已发送'), findsOneWidget);
      expect(find.byType(ImPickConversationPage), findsNothing);
      expect(find.byType(ImUserCardPage), findsOneWidget);
    });

    testWidgets('被拒时提示原因并留在选择会话页', (tester) async {
      final im = await loggedInIm(tester, server((_) => imError('IM_MESSAGE_REJECTED', '对方拒收了你的消息')));
      await _pump(tester, im, const ImUserCardPage(userId: 'u_feng'));
      await openPicker(tester);
      await tester.tap(find.byKey(const Key('im-pick-conv-7')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      await _settle(tester);
      expect(find.text('对方拒收了你的消息'), findsOneWidget);
      expect(find.byType(ImPickConversationPage), findsOneWidget);
    });
  });
}
