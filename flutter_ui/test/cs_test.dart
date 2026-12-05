import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

import 'support/fake_im.dart';

Map<String, Object?> _state(String status, {int position = 0, bool agents = true, bool leave = false}) => {
  'status': status,
  'session_id': status == 'none' ? 0 : 5,
  'queue_position': position,
  'agents_online': agents,
  'leave_enabled': leave,
};

Map<String, Object?> _serviceConv() => {
  'conversation_id': 9,
  'type': 'service',
  'peer': {'user_id': '@cs', 'nickname': '平台客服', 'avatar_url': ''},
  'max_seq': 1,
  'read_seq': 1,
  'last_msg_at': '2026-12-05 10:00:00',
};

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
      home: GuokitImUi(im: im, child: page),
    ),
  );
  await _settle(tester);
}

void main() {
  testWidgets('状态条五种文字与按钮；非平台客服不显示「转人工」；取不到状态不显示；标题没会话时为「客服」', (tester) async {
    Object? state = _state('bot');
    final server = FakeServer({'GET /api/imcs/v1/state': (_) => state});
    final im = await loggedInIm(tester, server);

    await _pump(tester, im, ImChatPage.service());
    expect(find.text('客服'), findsOneWidget);
    expect(find.text('智能助手接待中'), findsOneWidget);
    expect(find.byKey(const Key('im-cs-handoff')), findsOneWidget);

    await _pump(tester, im, ImChatPage.service(serviceId: 'shop1'));
    expect(find.text('智能助手接待中'), findsOneWidget);
    expect(find.byKey(const Key('im-cs-handoff')), findsNothing);
    expect(server.requests, contains('GET /api/imcs/v1/state?service_id=shop1'));

    final cases = <Object?, String>{
      _state('queued', position: 3): '排队中，前面还有 2 位',
      _state('queued', position: 1): '排队中，马上为您接入',
      _state('queued', position: 1, agents: false, leave: true): '暂无客服在线，可以先留下联系方式',
      _state('queued', position: 1, agents: false): '暂无客服在线，请稍候',
      _state('active'): '人工客服接待中',
    };
    for (final e in cases.entries) {
      state = e.key;
      await _pump(tester, im, ImChatPage.service());
      expect(find.text(e.value), findsOneWidget, reason: e.value);
      expect(find.byKey(const Key('im-cs-leave')), e.value.contains('留下') ? findsOneWidget : findsNothing);
      expect(find.byKey(const Key('im-cs-handoff')), findsNothing);
    }

    state = _state('none');
    await _pump(tester, im, ImChatPage.service());
    expect(find.byKey(const Key('im-cs-status')), findsNothing);

    state = imError('NOT_FOUND', '');
    await _pump(tester, im, ImChatPage.service());
    expect(find.byKey(const Key('im-cs-status')), findsNothing);
  });

  testWidgets('转人工：用返回的状态更新状态条', (tester) async {
    final server = FakeServer({
      'GET /api/imcs/v1/state': (_) => _state('bot'),
      'POST /api/imcs/v1/handoff': (_) => _state('queued', position: 3),
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.service());

    await tester.tap(find.byKey(const Key('im-cs-handoff')));
    await _settle(tester);
    expect(server.requests, contains('POST /api/imcs/v1/handoff'));
    expect(find.text('排队中，前面还有 2 位'), findsOneWidget);
  });

  testWidgets('留联系方式：参数错误与限流显示在表单底部；成功关表单、提示已提交、刷新状态', (tester) async {
    var state = _state('queued', position: 1, agents: false, leave: true);
    var leaveCalls = 0;
    Object? body;
    final server = FakeServer({
      'GET /api/imcs/v1/state': (_) => state,
      'POST /api/imcs/v1/leave': (req) {
        leaveCalls++;
        body = jsonDecode(req.body);
        if (leaveCalls == 1) return imError('IM_RATE_LIMITED', '操作过于频繁，请稍后再试');
        state = _state('none');
        return {'ticket_no': 'T001'};
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.service());

    await tester.tap(find.byKey(const Key('im-cs-leave')));
    await tester.pumpAndSettle();
    expect(find.text('留下联系方式'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-leave-submit')));
    await tester.pump();
    expect(find.text('电话与邮箱至少填一项'), findsOneWidget);
    expect(leaveCalls, 0);

    await tester.enterText(find.byKey(const Key('im-leave-name')), '王先生');
    await tester.enterText(find.byKey(const Key('im-leave-phone')), '138 0000 0000');
    await tester.tap(find.byKey(const Key('im-leave-submit')));
    await _settle(tester);
    expect(find.text('操作过于频繁，请稍后再试'), findsOneWidget);
    expect(find.text('留下联系方式'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-leave-submit')));
    await _settle(tester);
    await tester.pumpAndSettle();
    expect(body, {'contact_name': '王先生', 'contact_phone': '138 0000 0000'});
    expect(find.text('留下联系方式'), findsNothing);
    expect(find.text('已提交'), findsOneWidget);
    await _settle(tester);
    expect(find.byKey(const Key('im-cs-status')), findsNothing);
  });

  testWidgets('有会话时按 type 判客服、标题取客服昵称；对方新消息 500ms 内合并刷新一次状态', (tester) async {
    final rt = FakeRealtime();
    final server = FakeServer({
      'GET /conversations': (_) => {
        'items': [_serviceConv()],
        'next_cursor': '',
      },
      'GET /api/imcs/v1/state': (_) => _state('active'),
    });
    final im = await loggedInIm(tester, server, realtime: rt);
    final convs = await tester.runAsync(im.conversations);
    await _pump(tester, im, ImChatPage.conversation(convs!.single));
    expect(find.text('平台客服'), findsOneWidget);
    expect(find.text('人工客服接待中'), findsOneWidget);
    int count() => server.requests.where((r) => r.startsWith('GET /api/imcs/v1/state')).length;
    final before = count();

    for (final seq in [2, 3]) {
      rt.emit(
        ImRealtimePublication({
          'event': 'message',
          'conversation_id': 9,
          'seq': seq,
          'message': {
            'id': 900 + seq,
            'conversation_id': 9,
            'seq': seq,
            'from': '@cs',
            'to': 'me',
            'type': 'text',
            'content': {'text': '客服回复$seq'},
            'client_msg_id': 'cs$seq',
            'sender_role': 'agent',
            'created_at': '2026-12-05 10:0$seq:00',
          },
        }),
      );
      await _settle(tester);
    }
    expect(find.text('客服回复3'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 600));
    await _settle(tester);
    expect(count(), before + 1);
  });
}
