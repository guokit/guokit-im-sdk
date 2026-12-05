import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/widgets/indexed_list.dart';

GuokitIm _im() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

typedef _P = ({String id, String nick});

String _name(_P p) => p.nick.isEmpty ? p.id : p.nick;

void main() {
  test('按拼音首字母分节：英文名、数字开头归 #、无昵称用 userId；节内按全拼再按 id', () {
    const people = <_P>[
      (id: 'u1', nick: '张伟'),
      (id: 'u2', nick: 'Alice'),
      (id: 'u3', nick: '123abc'),
      (id: 'u_9', nick: ''),
      (id: 'u5', nick: '陈思远'),
      (id: 'u6', nick: '程晨'),
      (id: 'u7', nick: 'bob'),
      (id: 'u8b', nick: '林晓'),
      (id: 'u8a', nick: '林晓'),
      (id: 'u10', nick: '😀小明'),
    ];
    final sections = imIndexSections(people, nameOf: _name, idOf: (p) => p.id);
    expect(sections.map((s) => s.letter), ['A', 'B', 'C', 'L', 'U', 'Z', '#']);
    String names(String letter) =>
        sections.firstWhere((s) => s.letter == letter).items.map((p) => '${_name(p)}/${p.id}').join(',');
    expect(names('C'), '程晨/u6,陈思远/u5'); // chengchen < chensiyuan
    expect(names('L'), '林晓/u8a,林晓/u8b');
    expect(names('U'), 'u_9/u_9');
    expect(names('#'), '123abc/u3,😀小明/u10');
    expect(imIndexLetterOf('重庆'), 'C');
  });

  testWidgets('点索引条跳到对应分节，按住时显示字母气泡', (tester) async {
    final people = <_P>[
      for (final n in ['阿', '白', '陈', '林', '王', '张'])
        for (var i = 0; i < 6; i++) (id: '$n$i', nick: '$n$i'),
    ];
    final sections = imIndexSections(people, nameOf: _name, idOf: (p) => p.id);
    await tester.pumpWidget(MaterialApp(
      home: GuokitImUi(
        im: _im(),
        child: Scaffold(
          body: ImIndexedList<_P>(
            sections: sections,
            header: const SizedBox(height: 120, child: Text('头部')),
            itemBuilder: (_, p) => Text(p.nick),
          ),
        ),
      ),
    ));
    expect(find.byKey(const Key('im-index-section-Z')), findsNothing);

    final z = find.descendant(of: find.byKey(const Key('im-index-bar')), matching: find.text('Z'));
    final g = await tester.startGesture(tester.getCenter(z));
    await tester.pump();
    expect(find.byKey(const Key('im-index-bubble')), findsOneWidget);
    await g.up();
    await tester.pump();
    expect(find.byKey(const Key('im-index-bubble')), findsNothing);
    expect(find.byKey(const Key('im-index-section-Z')), findsOneWidget);
    expect(find.text('头部'), findsNothing);

    // 没有这一节的字母跳到后面最近的一节：M → W。
    await tester.tap(find.descendant(of: find.byKey(const Key('im-index-bar')), matching: find.text('↑')));
    await tester.pump();
    expect(find.text('头部'), findsOneWidget);
    await tester.tap(find.descendant(of: find.byKey(const Key('im-index-bar')), matching: find.text('M')));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(const Key('im-index-section-W'))).dy, lessThan(1));
  });
}
