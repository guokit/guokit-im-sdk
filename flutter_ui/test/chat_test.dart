import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/bubbles/message_row.dart';
import 'package:guokit_im_ui/src/bubbles/tip_text.dart';

GuokitIm _im() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

ImMessage _msg(
  String type,
  Map<String, dynamic> content, {
  bool self = false,
  ImMessageStatus status = ImMessageStatus.sent,
  int? seq = 1,
  String? groupId,
  String? senderRole,
}) => ImMessage(
  id: status == ImMessageStatus.sent ? 10 : null,
  clientMsgId: 'c-$type-$seq',
  conversationId: 1,
  seq: status == ImMessageStatus.sent ? seq : null,
  from: self ? 'me' : 'u2',
  to: self ? 'u2' : 'me',
  groupId: groupId,
  isSelf: self,
  type: type,
  content: content,
  status: status,
  createdAt: DateTime.utc(2026, 12, 5, 2),
  senderRole: senderRole,
);

Future<void> _row(WidgetTester tester, ImMessage m, {bool? read}) => tester.pumpWidget(MaterialApp(
  home: GuokitImUi(
    im: _im(),
    child: Scaffold(body: ImMessageRow(message: m, senderName: '林晓', read: read)),
  ),
));

void main() {
  testWidgets('各类型消息都能渲染', (tester) async {
    final cases = <ImMessage>[
      _msg('text', {'text': '你好'}),
      _msg('image', {'width': 800, 'height': 600}),
      _msg('file', {'name': '报价单.pdf', 'size': 2048}),
      _msg('location', {'lat': 31.2, 'lng': 121.4, 'name': '人民广场', 'address': '黄浦区'}),
      _msg('custom', {
        'desc': '[商品]',
        'data': {
          'im_card': {
            'kind': 'product',
            'title': '无线耳机',
            'fields': [
              {'label': '价格', 'value': '¥199'},
            ],
          },
        },
      }),
      _msg('custom', {'desc': '自定义兜底', 'data': {}}),
      _msg('video', {'duration': 12, 'width': 720, 'height': 1280}),
      _msg('voice', {'duration': 5}),
      _msg('unknown_type', {}),
    ];
    final expectText = ['你好', null, '报价单.pdf', '人民广场', '商品', '自定义兜底', '0:12', '5″', '[暂不支持的消息]'];
    for (var i = 0; i < cases.length; i++) {
      await _row(tester, cases[i]);
      expect(tester.takeException(), isNull, reason: cases[i].type);
      final t = expectText[i];
      if (t != null) expect(find.text(t), findsOneWidget, reason: cases[i].type);
    }
  });

  testWidgets('已读 / 未读按传入状态显示，null 不显示', (tester) async {
    await _row(tester, _msg('text', {'text': 'a'}, self: true), read: true);
    expect(find.text('已读'), findsOneWidget);
    await _row(tester, _msg('text', {'text': 'a'}, self: true), read: false);
    expect(find.text('未读'), findsOneWidget);
    await _row(tester, _msg('text', {'text': 'a'}, self: true));
    expect(find.text('已读'), findsNothing);
    expect(find.text('未读'), findsNothing);
  });

  testWidgets('被拒收点「!」只提示原因，失败的点「!」重发', (tester) async {
    ImMessage? resent;
    final rejected = _msg('text', {'text': 'a'}, self: true, status: ImMessageStatus.rejected).copyWith(
      errorMessage: '对方已拒收你的消息',
    );
    await tester.pumpWidget(MaterialApp(
      home: GuokitImUi(
        im: _im(),
        child: Scaffold(body: ImMessageRow(message: rejected, senderName: 'x', onResend: (m) => resent = m)),
      ),
    ));
    await tester.tap(find.byKey(const Key('im-send-failed')));
    await tester.pump();
    expect(find.text('对方已拒收你的消息'), findsOneWidget);
    expect(resent, isNull);

    final failed = _msg('text', {'text': 'b'}, self: true, status: ImMessageStatus.failed);
    await tester.pumpWidget(MaterialApp(
      home: GuokitImUi(
        im: _im(),
        child: Scaffold(body: ImMessageRow(message: failed, senderName: 'x', onResend: (m) => resent = m)),
      ),
    ));
    await tester.tap(find.byKey(const Key('im-send-failed')));
    expect(resent, same(failed));
  });

  testWidgets('客服机器人消息标「AI 生成」', (tester) async {
    await _row(tester, _msg('text', {'text': '您好'}, senderRole: 'bot'));
    expect(find.text('AI 生成'), findsOneWidget);
  });

  test('撤回与群变动提示换成昵称', () {
    const s = ImUiStrings();
    String nameOf(String id) => {'u2': '林晓', 'u3': '王磊'}[id] ?? id;
    final recalled = _msg('recalled', {'by': 'sender'});
    expect(tipText(recalled, s, nameOf: nameOf, me: 'me', isGroup: false), '对方撤回了一条消息');
    expect(tipText(recalled, s, nameOf: nameOf, me: 'me', isGroup: true), '林晓撤回了一条消息');
    expect(
      tipText(_msg('recalled', {'by': 'admin'}), s, nameOf: nameOf, me: 'me', isGroup: true),
      '管理员撤回了一条消息',
    );
    final join = _msg('group_tip', {
      'action': 'join',
      'operator': 'me',
      'targets': ['u2', 'u3', 'u9'],
    });
    expect(tipText(join, s, nameOf: nameOf, me: 'me', isGroup: true), '你邀请林晓、王磊、u9加入了群聊');
    // 已退群的人不在成员缓存里，用消息里的昵称快照
    final kick = _msg('group_tip', {
      'action': 'kick',
      'operator': 'u2',
      'targets': ['u9'],
      'names': {'u2': '旧昵称', 'u9': '周婷'},
    });
    expect(tipText(kick, s, nameOf: nameOf, me: 'me', isGroup: true), '林晓将周婷移出了群聊');
    final rename = _msg('group_tip', {
      'action': 'update',
      'operator': '@system',
      'fields': {'name': '周末约饭'},
    });
    expect(tipText(rename, s, nameOf: nameOf, me: 'me', isGroup: true), '系统将群名改为「周末约饭」');
  });

  test('ImChatPage.peer 传空串抛 ArgumentError', () {
    expect(() => ImChatPage.peer(''), throwsArgumentError);
    expect(() => ImChatPage.group(''), throwsArgumentError);
  });
}
