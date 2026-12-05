import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/bubbles/message_row.dart';

import 'support/fake_im.dart';

GuokitIm _offline() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

final _friends = {
  'items': [
    friendJson('u_lin', '林晓', remark: '林总监', groups: [1]),
    friendJson('u_chen', '陈思远', groups: [1, 2]),
    friendJson('u_zhang', '张伟'),
    friendJson('u_bob', 'Bob'),
  ],
  'next_cursor': '',
};

final _groups = {
  'items': [
    {'id': 1, 'name': '同事', 'sort': 0},
    {'id': 2, 'name': '客户', 'sort': 1},
  ],
};

Future<void> _pump(WidgetTester tester, GuokitIm im, Widget page, {ImUiCallbacks callbacks = const ImUiCallbacks()}) async {
  await tester.pumpWidget(MaterialApp(home: GuokitImUi(im: im, callbacks: callbacks, myNickname: '王磊', child: page)));
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await tester.pump();
}

void main() {
  testWidgets('通讯录：按首字母分节，备注后带昵称；本地搜索与分组筛选；新的朋友角标', (tester) async {
    final server = FakeServer({
      'GET /friends': (_) => _friends,
      'GET /friend-groups': (_) => _groups,
      'GET /friend-requests': (_) => {
        'items': [
          for (final (i, st) in [(1, 'pending'), (2, 'pending'), (3, 'accepted')])
            {
              'request_id': i,
              'user_id': 'r$i',
              'nickname': '',
              'avatar_url': '',
              'message': '',
              'status': st,
              'created_at': '2026-12-01 10:00:00',
              'updated_at': '2026-12-01 10:00:00',
            },
        ],
        'next_cursor': '',
      },
    });
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImContactsPage());

    for (final l in ['B', 'C', 'L', 'Z']) {
      expect(find.byKey(Key('im-index-section-$l')), findsOneWidget);
    }
    expect(find.text('林总监'), findsOneWidget);
    expect(find.text('（林晓）'), findsOneWidget);
    expect(find.text('2'), findsOneWidget); // 两条待处理
    expect(find.text('同事 · 2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-chip-2')));
    await tester.pump();
    expect(find.text('陈思远'), findsOneWidget);
    expect(find.text('张伟'), findsNothing);

    await tester.tap(find.byKey(const Key('im-chip-all')));
    await tester.enterText(find.byKey(const Key('im-contacts-search')), '林晓');
    await tester.pump();
    expect(find.text('林总监'), findsOneWidget);
    expect(find.text('Bob'), findsNothing);
  });

  testWidgets('资料卡（好友）：备注、昵称、账号、分组与成为好友日期；更多里有删除好友', (tester) async {
    final server = FakeServer({'GET /friends': (_) => _friends, 'GET /friend-groups': (_) => _groups});
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImUserCardPage(userId: 'u_lin'));

    expect(find.text('林总监'), findsOneWidget);
    expect(find.text('昵称：林晓'), findsOneWidget);
    expect(find.text('账号：u_lin'), findsOneWidget);
    expect(find.text('同事'), findsOneWidget);
    expect(find.text('2026/09/18'), findsOneWidget);
    expect(find.byKey(const Key('im-card-chat')), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-card-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('im-card-delete')), findsOneWidget);
  });

  testWidgets('资料卡（陌生人）：附言默认「我是…」，发申请按结果提示，被拒加给文字', (tester) async {
    var denied = false;
    Object? sentMessage;
    final server = FakeServer({
      'POST /friends': (req) {
        if (denied) return imError('IM_FRIEND_ADD_DENIED', '对方不允许');
        sentMessage = (req.body.contains('message') ? req.body : null);
        return {'status': 'pending', 'request_id': 9};
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImUserCardPage(userId: 'u_feng', nickname: '冯雪'));

    expect(find.text('冯雪'), findsOneWidget);
    expect(find.byKey(const Key('im-card-chat')), findsNothing);
    final field = tester.widget<TextField>(find.byKey(const Key('im-card-message')));
    expect(field.controller!.text, '我是王磊');

    await tester.tap(find.byKey(const Key('im-card-add')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('申请已发送'), findsOneWidget);
    expect(sentMessage.toString(), contains('我是王磊'));

    denied = true;
    await tester.tap(find.byKey(const Key('im-card-add')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('对方不允许加好友'), findsOneWidget);
  });

  testWidgets('添加朋友：按搜索号命中显示「搜索号：q」，没找到给空态，搜到自己直接提示', (tester) async {
    Object? user;
    final server = FakeServer({'GET /users/search': (_) => {'user': user}});
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImAddFriendPage());

    Future<void> search(String q) async {
      await tester.enterText(find.byKey(const Key('im-add-input')), q);
      await tester.tap(find.byKey(const Key('im-add-search')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }

    user = {
      'user_id': 'u_feng',
      'nickname': '冯雪',
      'avatar_url': '',
      'matched_by': 'search_key',
      'is_friend': false,
      'is_self': false,
    };
    await search('fengxue_design');
    expect(find.text('搜索号：fengxue_design'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-add-view')));
    await tester.pumpAndSettle();
    expect(find.byType(ImUserCardPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();

    user = null;
    await search('nobody');
    expect(find.byKey(const Key('im-add-not-found')), findsOneWidget);

    user = {'user_id': 'me', 'nickname': '我', 'avatar_url': '', 'matched_by': 'user_id', 'is_friend': false, 'is_self': true};
    await search('me');
    expect(find.byKey(const Key('im-add-self')), findsOneWidget);
  });

  testWidgets('新的朋友：同意后变「已添加」，发出的待处理显示「等待验证」', (tester) async {
    Map<String, Object?> req(int id, String status) => {
      'request_id': id,
      'user_id': 'r$id',
      'nickname': '申请人$id',
      'avatar_url': '',
      'message': '你好',
      'status': status,
      'created_at': '2026-12-01 10:00:00',
      'updated_at': '2026-12-01 10:00:00',
    };
    final server = FakeServer({
      'GET /friend-requests': (r) => {
        'items': r.url.queryParameters['box'] == 'out' ? [req(5, 'pending')] : [req(1, 'pending')],
        'next_cursor': '',
      },
      'POST /friend-requests/1/accept': (_) => friendJson('r1', '申请人1'),
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImNewFriendsPage());

    await tester.tap(find.byKey(const Key('im-request-accept-1')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('已添加'), findsOneWidget);

    await tester.tap(find.text('发出的'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('等待验证'), findsOneWidget);
  });

  testWidgets('隐私：读当前加好友方式，点了即保存；黑名单显示人数，无昵称显示「用户 id」，移出后消失', (tester) async {
    Object? policyBody;
    var blocks = [
      {'user_id': 'u_ad', 'nickname': '推广小助手', 'avatar_url': '', 'created_at': '2026-11-30 10:00:00'},
      {'user_id': 'u_88213', 'nickname': '', 'avatar_url': '', 'created_at': '2026-10-03 10:00:00'},
    ];
    final server = FakeServer({
      'GET /me': (_) => {'user_id': 'me', 'nickname': '我', 'avatar_url': '', 'add_policy': 1},
      'PUT /me/friend-settings': (req) {
        policyBody = req.body;
        return <String, Object>{};
      },
      'GET /blocks': (_) => {'items': blocks, 'has_more': false},
      'DELETE /blocks/u_ad': (_) {
        blocks = blocks.where((b) => b['user_id'] != 'u_ad').toList();
        return <String, Object>{};
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImPrivacyPage());
    final selected = tester.widget<RadioListTile<int>>(find.byKey(const Key('im-privacy-1')));
    expect(RadioGroup.maybeOf<int>(tester.element(find.byWidget(selected)))?.groupValue, 1);
    expect(find.text('2 人'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-privacy-2')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    expect(policyBody.toString(), contains('"add_policy":2'));

    await tester.tap(find.byKey(const Key('im-privacy-blocklist')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('用户 u_88213'), findsOneWidget);
    await tester.tap(find.byKey(const Key('im-unblock-u_ad')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(find.text('推广小助手'), findsNothing);
  });

  group('默认路由', () {
    ImMessage msg({bool self = false}) => ImMessage(
      id: 1,
      clientMsgId: 'c1',
      conversationId: 1,
      seq: 1,
      from: self ? 'me' : 'u2',
      to: self ? 'u2' : 'me',
      isSelf: self,
      type: 'text',
      content: const {'text': 'hi'},
      status: ImMessageStatus.sent,
      createdAt: DateTime.utc(2026, 12, 5),
    );

    Future<void> row(WidgetTester tester, ImMessage m, {ImUiCallbacks callbacks = const ImUiCallbacks()}) =>
        tester.pumpWidget(MaterialApp(
          key: UniqueKey(), // 每次新导航栈，免得上一次推出的资料卡还盖在上面
          home: GuokitImUi(
            im: _offline(),
            callbacks: callbacks,
            child: Scaffold(body: ImMessageRow(message: m, senderName: '林晓')),
          ),
        ));

    testWidgets('不传 onAvatarTap 点头像打开内置资料卡，传了走宿主的，自己的头像不响应', (tester) async {
      await row(tester, msg());
      await tester.tap(find.text('林'));
      await tester.pumpAndSettle();
      expect(find.byType(ImUserCardPage), findsOneWidget);
      expect(find.text('账号：u2'), findsOneWidget);

      String? tapped;
      await row(tester, msg(), callbacks: ImUiCallbacks(onAvatarTap: (_, id) => tapped = id));
      await tester.tap(find.text('林'));
      await tester.pumpAndSettle();
      expect(tapped, 'u2');
      expect(find.byType(ImUserCardPage), findsNothing);

      tapped = null;
      await row(tester, msg(self: true), callbacks: ImUiCallbacks(onAvatarTap: (_, id) => tapped = id));
      await tester.tap(find.text('林'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(tapped, isNull);
    });

    testWidgets('会话列表「+」菜单可关；点「添加朋友」进添加朋友页', (tester) async {
      await tester.pumpWidget(MaterialApp(home: GuokitImUi(im: _offline(), child: const ImConversationListPage())));
      await tester.tap(find.byKey(const Key('im-add-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加朋友'));
      await tester.pumpAndSettle();
      expect(find.byType(ImAddFriendPage), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(home: GuokitImUi(im: _offline(), child: const ImConversationListPage(showAddMenu: false))),
      );
      expect(find.byKey(const Key('im-add-menu')), findsNothing);
    });
  });
}
