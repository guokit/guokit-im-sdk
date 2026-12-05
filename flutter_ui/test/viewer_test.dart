import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/src/viewer/image_viewer.dart';

GuokitIm _im() => GuokitIm(
  ImConfig(
    baseUrl: 'http://127.0.0.1:1',
    tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
    store: MemoryImStore(),
    disconnectInBackground: false,
  ),
);

ImMessage _img(int seq) => ImMessage(
  id: seq,
  clientMsgId: 'c-$seq',
  conversationId: 1,
  seq: seq,
  from: 'me',
  to: 'u2',
  isSelf: true,
  type: 'image',
  content: const {'path': 'x.png', 'width': 320, 'height': 240},
  status: ImMessageStatus.sent,
  createdAt: DateTime.utc(2026, 12, 5, 2),
);

void main() {
  testWidgets('手指左滑切到下一张', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ImImageViewer(im: _im(), images: [_img(1), _img(2)], initial: 0),
      ),
    );
    await tester.pump();
    expect(find.text('1 / 2'), findsOneWidget);
    final g = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    for (var i = 0; i < 20; i++) {
      await g.moveBy(const Offset(-30, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('2 / 2'), findsOneWidget);
  });
}
