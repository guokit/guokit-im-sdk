import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/util/time_format.dart';

GuokitIm _im() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

ImConversation _conv({
  int id = 1,
  String remark = '',
  int unread = 0,
  bool muted = false,
  bool atMe = false,
  ImConversationGroup? group,
}) => ImConversation(
  id: id,
  type: group == null ? 'c2c' : 'group',
  peer: ImPeer(userId: 'u2', nickname: '林晓', avatarUrl: '', remark: remark),
  group: group,
  lastMessage: ImMessagePreview(seq: unread, from: 'u2', type: 'text', preview: '你好', createdAt: DateTime.utc(2026, 12, 5, 2)),
  maxSeq: unread,
  readSeq: 0,
  lastMsgAt: DateTime.utc(2026, 12, 5, 2),
  muted: muted,
  atMe: atMe,
);

Future<void> _pump(WidgetTester tester, ImConversation c) => tester.pumpWidget(MaterialApp(
  home: GuokitImUi(
    im: _im(),
    child: Scaffold(body: ImConversationTile(conversation: c, now: DateTime.utc(2026, 12, 5, 8))),
  ),
));

void main() {
  testWidgets('未读超过 99 显示 99+，备注优先于昵称', (tester) async {
    await _pump(tester, _conv(unread: 120, remark: '晓晓'));
    expect(find.text('99+'), findsOneWidget);
    expect(find.text('晓晓'), findsOneWidget);
    expect(find.text('林晓'), findsNothing);
  });

  testWidgets('免打扰有未读时显示小红点而不是数字', (tester) async {
    await _pump(tester, _conv(unread: 3, muted: true));
    expect(find.byKey(const Key('im-unread-dot')), findsOneWidget);
    expect(find.byKey(const Key('im-unread-badge')), findsNothing);
  });

  testWidgets('群里有人 @ 我时摘要加前缀，群名为空显示「群聊」', (tester) async {
    await _pump(tester, _conv(unread: 1, atMe: true, group: const ImConversationGroup(groupId: 'g1', name: '')));
    expect(find.text('群聊'), findsOneWidget);
    expect(find.textContaining('[有人@我]', findRichText: true), findsOneWidget);
    // 本地标已读后 SDK 的 atMe 要等对账才变 false，没有未读就不显示。
    await _pump(tester, _conv(atMe: true, group: const ImConversationGroup(groupId: 'g1', name: '')));
    expect(find.textContaining('[有人@我]', findRichText: true), findsNothing);
  });

  test('会话时间按今天、昨天、星期、日期分档', () {
    const s = ImUiStrings();
    final now = DateTime(2026, 12, 5, 16); // 星期六
    expect(formatConversationTime(DateTime(2026, 12, 5, 9, 5), now, s), '09:05');
    expect(formatConversationTime(DateTime(2026, 12, 4, 23), now, s), '昨天');
    expect(formatConversationTime(DateTime(2026, 12, 1, 8), now, s), '星期二');
    expect(formatConversationTime(DateTime(2026, 11, 20), now, s), '11/20');
    expect(formatConversationTime(DateTime(2025, 11, 20), now, s), '2025/11/20');
  });
}
