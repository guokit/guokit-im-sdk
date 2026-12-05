import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/chat/chat_controller.dart';
import 'package:http/http.dart' as http;

import 'support/fake_im.dart';

Map<String, Object?> _msg(int conv, int seq, {String from = 'u9'}) => {
  'id': conv * 1000 + seq,
  'conversation_id': conv,
  'seq': seq,
  'from': from,
  'to': from == 'me' ? 'u9' : 'me',
  'type': 'text',
  'content': {'text': 's$seq'},
  'client_msg_id': 'c$conv-$seq',
  'created_at': '2026-12-05 10:00:00',
};

/// 会话 [conv] 共 [maxSeq] 条消息的假服务端；[gate] 非空时 after_seq 大于 [gateAfter] 的请求等它放行。
class _Server {
  _Server({this.maxSeq = 100, this.readSeq = 100});

  int maxSeq;
  int readSeq;
  Completer<void>? gate;
  int gateAfter = 1 << 30;

  Object? page(http.Request req) async {
    final q = req.url.queryParameters;
    final conv = int.parse(RegExp(r'/conversations/(\d+)/').firstMatch(req.url.path)!.group(1)!);
    final limit = int.tryParse(q['limit'] ?? '') ?? 30;
    int from, to;
    if (q['after_seq'] != null) {
      final after = int.parse(q['after_seq']!);
      if (after > gateAfter) await gate?.future;
      from = after + 1;
      to = min(maxSeq, after + limit);
    } else if (q['before_seq'] != null) {
      to = int.parse(q['before_seq']!) - 1;
      from = max(1, to - limit + 1);
    } else {
      to = maxSeq;
      from = max(1, maxSeq - limit + 1);
    }
    return {
      'items': [for (var s = from; s <= to; s++) _msg(conv, s)],
      'has_more': false,
    };
  }

  FakeServer build() => FakeServer({
    'GET /conversations': (_) => {
      'items': [
        {
          'conversation_id': 7,
          'type': 'c2c',
          'peer': {'user_id': 'u9', 'nickname': '九', 'avatar_url': ''},
          'max_seq': maxSeq,
          'read_seq': readSeq,
          'unread': maxSeq - readSeq,
          'clear_seq': 0,
          'last_msg_at': '2026-12-05 10:00:00',
        },
      ],
      'next_cursor': '',
    },
    'GET /conversations/7/messages': page,
    'GET /conversations/8/messages': page,
  });
}

ImMessage _anchor(int seq, {int conv = 7, String from = 'u9'}) => ImMessage.fromServer(
  _msg(conv, seq, from: from),
  me: 'me',
  peerId: conv == 7 ? 'u9' : null,
);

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

void main() {
  testWidgets('定位：前后各一页、锚点闪烁；期间来新消息不进列表只亮红点；回到最新是最新一页', (tester) async {
    final srv = _Server();
    final rt = FakeRealtime();
    final im = await loggedInIm(tester, srv.build(), realtime: rt);
    await _pump(tester, im, ImChatPage.anchor(_anchor(50)));

    expect(find.byKey(const Key('im-anchor-row')), findsOneWidget);
    expect(find.text('s50'), findsOneWidget);
    expect(find.text('s49', skipOffstage: false), findsOneWidget);
    expect(find.text('s51', skipOffstage: false), findsOneWidget);
    expect(find.text('s100', skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('im-back-to-latest')), findsOneWidget);
    expect(find.byKey(const Key('im-back-to-latest-dot')), findsNothing);

    srv.maxSeq = 101;
    rt.emit(ImRealtimePublication({'event': 'message', 'conversation_id': 7, 'seq': 101, 'message': _msg(7, 101)}));
    await _settle(tester);
    expect(find.text('s101', skipOffstage: false), findsNothing);
    expect(find.byKey(const Key('im-back-to-latest-dot')), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-back-to-latest')));
    await _settle(tester);
    expect(find.byKey(const Key('im-anchor-row')), findsNothing);
    expect(find.byKey(const Key('im-back-to-latest')), findsNothing);
    expect(find.text('s101'), findsOneWidget);
    expect(find.text('s50', skipOffstage: false), findsNothing);
  });

  testWidgets('定位位置：锚点在视口上部；往下滑接着拉；锚点在最新几条里时下方不留空白', (tester) async {
    final srv = _Server();
    final server = srv.build();
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.anchor(_anchor(50)));
    await _settle(tester);

    final list = tester.getRect(find.byType(CustomScrollView));
    final row = tester.getRect(find.byKey(const Key('im-anchor-row')));
    expect(row.top - list.top, closeTo(list.height * 0.2, 2));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await _settle(tester);
    expect(server.requests, contains('GET /conversations/7/messages?after_seq=80&limit=30'));

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, ImChatPage.anchor(_anchor(98)));
    await _settle(tester);
    final list2 = tester.getRect(find.byType(CustomScrollView));
    final last = tester.getRect(find.text('s100'));
    expect(list2.bottom - last.bottom, lessThan(40));
    expect(tester.getRect(find.text('s97')).bottom, lessThan(last.top));
  });

  testWidgets('锚点模式下发消息：先回到最新再发', (tester) async {
    final srv = _Server();
    final server = srv.build();
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.anchor(_anchor(50)));

    await tester.enterText(find.byKey(const Key('im-input')), '你好');
    await tester.pump();
    await tester.tap(find.byKey(const Key('im-send')));
    await _settle(tester);

    expect(find.byKey(const Key('im-anchor-row')), findsNothing);
    final latest = server.requests.lastIndexOf('GET /conversations/7/messages?limit=30');
    final send = server.requests.indexWhere((r) => r.startsWith('POST /messages'));
    expect(latest, greaterThanOrEqualTo(0));
    expect(send, greaterThan(latest));
    expect(find.text('你好'), findsOneWidget);
  });

  testWidgets('控制器：回到最新后，在途的往后翻结果丢弃', (tester) async {
    final srv = _Server(maxSeq: 200);
    final im = await loggedInIm(tester, srv.build());
    final c = ImChatController(im: im, peerId: 'u9', anchor: _anchor(50));
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      await c.start();
      expect(c.messages.map((m) => m.seq), [for (var s = 20; s <= 80; s++) s]);
      expect((c.anchored, c.hasMore, c.hasNewer), (true, true, true));

      srv
        ..gateAfter = 79
        ..gate = Completer<void>();
      final newer = c.loadNewer();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(c.loadingNewer, true);
      expect(await c.backToLatest(), true);
      srv.gate!.complete();
      await newer;
    });
    expect(c.anchored, false);
    expect(c.loadingNewer, false);
    expect(c.messages.map((m) => m.seq), [for (var s = 171; s <= 200; s++) s]);
  });

  testWidgets('控制器：锚点在最新几条里，滚到底边退出锚点模式并标已读', (tester) async {
    final srv = _Server(readSeq: 0);
    final server = srv.build();
    final im = await loggedInIm(tester, server);
    final c = ImChatController(im: im, peerId: 'u9', anchor: _anchor(90));
    addTearDown(c.dispose);
    await tester.runAsync(() async {
      await c.start();
      expect((c.anchored, c.hasNewer), (true, false));
      expect(server.requests.where((r) => r.contains('/read')), isEmpty);
      await c.settleAtLatest();
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    expect(c.anchored, false);
    expect(c.messages.last.seq, 100);
    expect(server.requests.where((r) => r.startsWith('POST /conversations/7/read')), isNotEmpty);
  });

  testWidgets('本机没有这个会话也能定位；推不出对方时 ImChatPage.anchor 抛 ArgumentError', (tester) async {
    final srv = _Server();
    final im = await loggedInIm(tester, srv.build());
    final page = ImChatPage.anchor(_anchor(50, conv: 8, from: 'u5'));
    expect((page.peerId, page.groupId), ('u5', null));
    final c = ImChatController(im: im, peerId: 'u5', anchor: page.anchor);
    addTearDown(c.dispose);
    await tester.runAsync(c.start);
    expect(c.conversationId, 8);
    expect(c.messages.first.seq, 20);
    expect(c.anchored, true);

    expect(() => ImChatPage.anchor(_anchor(50, conv: 8, from: 'me')), throwsArgumentError);
  });
}
