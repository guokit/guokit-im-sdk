import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/bubbles/message_row.dart';
import 'package:guokit_im_ui/src/input/more_panel.dart';
import 'package:guokit_im_ui/src/menu/message_menu.dart';
import 'package:guokit_im_ui/src/menu/report_sheet.dart';

GuokitIm _im() => GuokitIm(
  ImConfig(
    baseUrl: 'http://127.0.0.1:1',
    tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
    store: MemoryImStore(),
    disconnectInBackground: false,
  ),
);

final _msg = ImMessage(
  id: 10,
  clientMsgId: 'c-1',
  conversationId: 1,
  seq: 1,
  from: 'u2',
  to: 'me',
  isSelf: false,
  type: 'text',
  content: const {'text': '你好'},
  status: ImMessageStatus.sent,
  createdAt: DateTime.utc(2026, 12, 5, 2),
);

void main() {
  testWidgets('长按气泡回调带上气泡位置', (tester) async {
    Rect? got;
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: ImMessageRow(message: _msg, senderName: '林晓', onLongPress: (_, r) => got = r),
          ),
        ),
      ),
    );
    await tester.longPress(find.byKey(const Key('im-bubble')));
    expect(got, isNotNull);
    expect(got!.width, greaterThan(0));
  });

  testWidgets('点菜单项先关菜单再执行', (tester) async {
    var copied = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showMessageMenu(
              context,
              anchor: const Rect.fromLTWH(100, 300, 120, 40),
              alignRight: true,
              entries: [ImPanelEntry(Icons.copy, '复制', () => copied++)],
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsOneWidget);
    await tester.tap(find.text('复制'));
    await tester.pumpAndSettle();
    expect(find.text('复制'), findsNothing);
    expect(copied, 1);
  });

  testWidgets('举报要先选原因，提交失败返回提示', (tester) async {
    String? tip = 'unset';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                tip = await showReportSheet(context, im: _im(), target: _msg.from, messageIds: [_msg.id!], strings: const ImUiStrings()),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final submit = find.byKey(const Key('im-report-submit'));
    expect(tester.widget<FilledButton>(submit).onPressed, isNull);
    await tester.tap(find.byKey(const Key('im-report-fraud')));
    await tester.pump();
    expect(tester.widget<FilledButton>(submit).onPressed, isNotNull);
    // 没登录的 SDK 实例调 report 会抛，弹窗关闭并返回「操作失败」。
    await tester.tap(submit);
    await tester.pumpAndSettle();
    expect(tip, const ImUiStrings().operationFailed);
  });
}
