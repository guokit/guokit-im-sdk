import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/search/conversation_search_page.dart';
import 'package:guokit_im_ui/src/search/search_text.dart';

import 'support/fake_im.dart';

Map<String, Object?> _c2c(int id, String peer, String nick) => {
  'conversation_id': id,
  'type': 'c2c',
  'peer': {'user_id': peer, 'nickname': nick, 'avatar_url': ''},
  'max_seq': 10,
  'read_seq': 10,
  'last_msg_at': '2026-12-05 10:00:00',
};

Map<String, Object?> _groupConv(int id, String gid, String name, {bool quit = false}) => {
  'conversation_id': id,
  'type': 'group',
  'peer': null,
  'max_seq': 10,
  'read_seq': 10,
  'last_msg_at': '2026-12-05 10:00:00',
  'group': {'group_id': gid, 'name': name, 'member_count': 4, 'role': 0, 'quit': quit},
};

Map<String, Object?> _hit(int conv, int seq, String text, {String from = 'u9', String? groupId}) => {
  'conversation_id': conv,
  'message': {
    'id': conv * 1000 + seq,
    'conversation_id': conv,
    'seq': seq,
    'from': from,
    'to': groupId == null ? (from == 'me' ? 'u9' : 'me') : '',
    'group_id': ?groupId,
    'type': 'text',
    'content': {'text': text},
    'client_msg_id': 'c$conv-$seq',
    'created_at': '2026-12-0${seq % 5 + 1} 10:00:00',
  },
};

Map<String, Object?> _page(List<Object?> items, [String next = '']) => {'items': items, 'next_cursor': next};

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pump();
  }
}

Future<void> _pump(WidgetTester tester, GuokitIm im, Widget page) async {
  await tester.pumpWidget(
    MaterialApp(
      home: GuokitImUi(im: im, child: page),
    ),
  );
  await _settle(tester);
}

/// 输入关键词并等过 300ms 防抖与请求返回。
Future<void> _type(WidgetTester tester, String kw) async {
  await tester.enterText(find.byKey(const Key('im-search-input')), kw);
  await tester.pump(const Duration(milliseconds: 350));
  await _settle(tester);
}

void main() {
  test('片段：关键词前面太长截掉加「…」；高亮不区分大小写、标出每一处', () {
    expect(searchSnippet('短句设计', '设计'), '短句设计');
    final long = searchSnippet('这是一段前面有很多很多很多很多字的话，然后才说到设计稿', '设计', lead: 4);
    expect(long, '…后才说到设计稿');

    final span = highlightSpan('Design 和 design', 'DESIGN', Colors.blue);
    final parts = span.children!.cast<TextSpan>();
    expect(parts.map((e) => e.text), ['Design', ' 和 ', 'design']);
    expect(parts.where((e) => e.style?.color == Colors.blue).length, 2);
  });

  testWidgets('联系人与群聊本地匹配：各先显示 3 条，「查看更多」就地展开；已退的群不出现；只命中账号时第二行写账号', (tester) async {
    final server = FakeServer({
      'GET /friends': (_) => _page([
        friendJson('u1', '设计一'),
        friendJson('u2', '设计二'),
        friendJson('u3', '设计三'),
        friendJson('u4', '老四', remark: '设计四'),
        friendJson('sheji_5', '王五'),
      ]),
      'GET /conversations': (_) => _page([_groupConv(21, 'g1', '设计评审'), _groupConv(22, 'g2', '设计旧群', quit: true)]),
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImSearchPage());

    await _type(tester, '设计');
    expect(find.byKey(const Key('im-search-contacts')), findsOneWidget);
    expect(find.byKey(const Key('im-search-friend-u4')), findsNothing);
    expect(find.byKey(const Key('im-search-friend-u3')), findsOneWidget);
    await tester.tap(find.byKey(const Key('im-search-more-contacts')));
    await tester.pump();
    expect(find.byKey(const Key('im-search-friend-u4')), findsOneWidget);
    expect(find.text('设计四（老四）', findRichText: true), findsOneWidget);
    expect(find.byKey(const Key('im-search-more-contacts')), findsNothing);

    expect(find.byKey(const Key('im-search-group-g1')), findsOneWidget);
    expect(find.byKey(const Key('im-search-group-g2')), findsNothing);
    // 聊天记录为空时整块不出现
    expect(find.byKey(const Key('im-search-messages')), findsNothing);

    await _type(tester, 'SHEJI');
    expect(find.byKey(const Key('im-search-friend-sheji_5')), findsOneWidget);
    expect(find.text('账号：sheji_5', findRichText: true), findsOneWidget);

    await _type(tester, '查无此人');
    expect(find.byKey(const Key('im-search-empty')), findsOneWidget);
  });

  testWidgets('聊天记录：有下一页时每组「N+」；加载完后多条显示条数、单条直接显示高亮片段；推不出对方提示会话已不存在', (tester) async {
    final server = FakeServer({
      'GET /conversations': (_) => _page([_c2c(7, 'u9', '九')]),
      'GET /messages/search': (req) {
        final q = req.url.queryParameters;
        if (q['conversation_id'] == '7') return _page([_hit(7, 3, '设计甲'), _hit(7, 2, '设计乙'), _hit(7, 1, '设计丙')]);
        if (q['cursor'] == 'n1') return _page([_hit(7, 1, '设计丙')]);
        return _page([_hit(7, 3, '设计甲'), _hit(11, 4, '我说的设计', from: 'me'), _hit(7, 2, '设计乙')], 'n1');
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImSearchPage());

    await _type(tester, '设计');
    expect(server.requests, contains('GET /messages/search?keyword=%E8%AE%BE%E8%AE%A1&limit=50'));
    expect(find.text('2+ 条相关聊天记录'), findsOneWidget);
    expect(find.text('1+ 条相关聊天记录'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-search-load-more')));
    await _settle(tester);
    expect(find.byKey(const Key('im-search-load-more')), findsNothing);
    expect(find.text('3 条相关聊天记录'), findsOneWidget);
    expect(find.text('我说的设计', findRichText: true), findsOneWidget);

    // 本机没有会话 11、命中的又是自己发的：推不出对方
    await tester.tap(find.byKey(const Key('im-search-conv-11')));
    await tester.pump();
    expect(find.text('会话已不存在'), findsOneWidget);

    // 多条：进会话内搜索，带着关键词立即搜
    await tester.tap(find.byKey(const Key('im-search-conv-7')));
    await tester.pumpAndSettle();
    await _settle(tester);
    expect(find.byType(ImConversationSearchPage), findsOneWidget);
    expect(server.requests.any((r) => r.contains('conversation_id=7') && r.contains('limit=20')), true);
    expect(find.byKey(const Key('im-search-hit-7001')), findsOneWidget);
    expect(find.text('没有更多了'), findsOneWidget);
  });

  testWidgets('限流在聊天记录块提示，联系人照常；新一轮开始后旧请求回来的结果丢弃', (tester) async {
    final gate = Completer<void>();
    final server = FakeServer({
      'GET /friends': (_) => _page([friendJson('u1', 'abc')]),
      'GET /messages/search': (req) async {
        final kw = req.url.queryParameters['keyword'];
        if (kw == 'a') {
          await gate.future;
          return _page([_hit(7, 1, 'a 旧结果')]);
        }
        if (kw == 'ab') return _page([_hit(8, 1, 'ab 新结果')]);
        return imError('IM_RATE_LIMITED', '');
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImSearchPage());

    await _type(tester, 'abc');
    expect(find.byKey(const Key('im-search-friend-u1')), findsOneWidget);
    expect(find.text('操作过于频繁，请稍后再试'), findsOneWidget);

    await _type(tester, 'a');
    await _type(tester, 'ab');
    gate.complete();
    await _settle(tester);
    expect(find.text('ab 新结果', findRichText: true), findsOneWidget);
    expect(find.text('a 旧结果', findRichText: true), findsNothing);
  });

  testWidgets('会话内搜索翻页失败停住不反复请求，点底部重试接着拉', (tester) async {
    var fail = true;
    final server = FakeServer({
      'GET /messages/search': (req) {
        final cursor = req.url.queryParameters['cursor'];
        if (cursor == null) return _page([for (var i = 30; i > 0; i--) _hit(7, i, '设计$i')], 'n1');
        if (fail) return imError('SERVER_ERROR', '服务繁忙');
        return _page([_hit(7, 99, '设计末页')]);
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImConversationSearchPage(conversationId: 7, title: '九', keyword: '设计'));
    await _settle(tester);
    ScrollPosition pos() => tester.state<ScrollableState>(find.byType(Scrollable).last).position;
    pos().jumpTo(pos().maxScrollExtent);
    await _settle(tester);
    pos().jumpTo(pos().maxScrollExtent);
    await tester.pump();
    expect(find.text('搜索失败，点击重试'), findsOneWidget);
    final calls = server.requests.where((r) => r.contains('cursor=n1')).length;
    pos().jumpTo(pos().maxScrollExtent - 50);
    pos().jumpTo(pos().maxScrollExtent);
    await _settle(tester);
    expect(server.requests.where((r) => r.contains('cursor=n1')).length, calls);

    fail = false;
    // 底部可能被失败提示的 SnackBar 盖住，直接触发它的点击
    tester.widget<ImSearchFooter>(find.byKey(const Key('im-search-footer'))).onTap!();
    await _settle(tester);
    pos().jumpTo(pos().maxScrollExtent);
    await tester.pump();
    expect(find.text('没有更多了'), findsOneWidget);
  });

  testWidgets('入口：会话列表搜索框（showSearch 关掉不显示）、群资料与好友资料卡的「查找聊天记录」', (tester) async {
    final server = FakeServer({
      'GET /conversations': (_) => _page([_groupConv(7, 'g1', '产品群'), _c2c(8, 'u_lin', '林晓')]),
      'GET /friends': (_) => _page([friendJson('u_lin', '林晓')]),
      'GET /groups/g1': (_) => {
        'group_id': 'g1',
        'conversation_id': 7,
        'name': '产品群',
        'avatar_url': '',
        'owner_id': 'me',
        'notice': '',
        'mute_all': false,
        'invite_admin_only': false,
        'member_count': 3,
        'dismissed': false,
        'created_at': '2026-12-01 10:00:00',
        'role': 2,
        'quit': false,
      },
    });
    final im = await loggedInIm(tester, server);

    await _pump(tester, im, const ImConversationListPage(showSearch: false));
    expect(find.byKey(const Key('im-conversation-search')), findsNothing);
    await _pump(tester, im, const ImConversationListPage());
    await tester.tap(find.byKey(const Key('im-conversation-search')));
    await tester.pumpAndSettle();
    expect(find.byType(ImSearchPage), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, const ImGroupInfoPage(groupId: 'g1'));
    await _settle(tester);
    await tester.scrollUntilVisible(
      find.byKey(const Key('im-group-find-history')),
      100,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('im-group-find-history')));
    await tester.pumpAndSettle();
    expect(find.byType(ImConversationSearchPage), findsOneWidget);
    expect(find.text('产品群'), findsOneWidget);
    expect(server.requests.where((r) => r.startsWith('GET /messages/search')), isEmpty);

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, const ImUserCardPage(userId: 'u_lin'));
    await _settle(tester);
    await tester.tap(find.byKey(const Key('im-card-find-history')));
    await tester.pumpAndSettle();
    expect(find.byType(ImConversationSearchPage), findsOneWidget);
    await tester.enterText(find.byKey(const Key('im-search-input')), '你好');
    await tester.pump(const Duration(milliseconds: 350));
    await _settle(tester);
    expect(server.requests.any((r) => r.contains('conversation_id=8')), true);
  });
}
