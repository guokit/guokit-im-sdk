import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/input/input_bar.dart';
import 'package:guokit_im_ui/src/input/mention.dart';

GuokitIm _im() => GuokitIm(
  ImConfig(
    baseUrl: 'http://127.0.0.1:1',
    tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
    store: MemoryImStore(),
    disconnectInBackground: false,
  ),
);

ImGroupMember _member(String id, String name, {int role = 0}) =>
    ImGroupMember(userId: id, nickname: name, avatarUrl: '', role: role, joinedAt: DateTime.utc(2026));

void main() {
  test('插入 @ 后发送带 userId，整段删除', () {
    final e = MentionEditing();
    var v = const TextEditingValue(text: '你好@', selection: TextSelection.collapsed(offset: 3));
    v = e.insert(v, 2, const ImMention('u2', '林晓'));
    expect(v.text, '你好@林晓 ');
    expect(v.selection.baseOffset, 6);
    expect(e.atIds(v.text), ['u2']);

    // 退格删掉末尾空格：整段「@林晓 」一起删。
    final after = e.onChanged(
      v.text,
      const TextEditingValue(text: '你好@林晓', selection: TextSelection.collapsed(offset: 5)),
    );
    expect(after.text, '你好');
    expect(after.selection.baseOffset, 2);
    expect(e.atIds(after.text), isEmpty);

    // 删别处不受影响。
    final other = e.onChanged(
      '你好@林晓 ',
      const TextEditingValue(text: '你@林晓 ', selection: TextSelection.collapsed(offset: 1)),
    );
    expect(other.text, '你@林晓 ');
  });

  testWidgets('群里输入 @ 选成员，发送时 at 带上 userId；非管理员看不到「所有人」', (tester) async {
    String? sentText;
    List<String>? sentAt;
    final members = [_member('u2', '林晓'), _member('u3', '王磊')];
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ImInputBar(
                  members: () => members,
                  onSend: (t, at) async {
                    sentText = t;
                    sentAt = at;
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.enterText(find.byKey(const Key('im-input')), '晚上吃饭@');
    await tester.pumpAndSettle();
    expect(find.text('选择提醒的人'), findsOneWidget);
    expect(find.text('所有人'), findsNothing);
    await tester.tap(find.text('王磊'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(find.byKey(const Key('im-input')));
    expect(field.controller!.text, '晚上吃饭@王磊 ');
    await tester.tap(find.byKey(const Key('im-send')));
    await tester.pump();
    expect(sentText, '晚上吃饭@王磊');
    expect(sentAt, ['u3']);
  });

  testWidgets('群主能 @所有人', (tester) async {
    List<String>? sentAt;
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ImInputBar(members: () => [_member('u2', '林晓')], canAtAll: true, onSend: (t, at) async => sentAt = at),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.byKey(const Key('im-input')), '@');
    await tester.pumpAndSettle();
    await tester.tap(find.text('所有人'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('im-send')));
    await tester.pump();
    expect(sentAt, ['@all']);
  });

  testWidgets('emoji 面板插入与删除', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ImInputBar(onSend: (_, _) async {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('im-emoji')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('😀'));
    await tester.tap(find.text('😂'));
    await tester.pump();
    final ctl = tester.widget<TextField>(find.byKey(const Key('im-input'))).controller!;
    expect(ctl.text, '😀😂');
    await tester.tap(find.byKey(const Key('im-emoji-backspace')));
    await tester.pump();
    expect(ctl.text, '😀');
  });

  testWidgets('有「+」面板时空输入显示「+」、有字换发送；不传 onVoice 不显示语音切换（Web）', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ImInputBar(
                  onSend: (_, _) async {},
                  morePanel: const SizedBox(height: 50, child: Text('面板')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(find.byKey(const Key('im-voice-toggle')), findsNothing);
    expect(find.byKey(const Key('im-send')), findsNothing);
    await tester.tap(find.byKey(const Key('im-more')));
    await tester.pump();
    expect(find.text('面板'), findsOneWidget);
    await tester.enterText(find.byKey(const Key('im-input')), '你好');
    await tester.pump();
    expect(find.byKey(const Key('im-more')), findsNothing);
    expect(find.byKey(const Key('im-send')), findsOneWidget);
  });

  testWidgets('传 onVoice 时可切到按住说话', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: GuokitImUi(
          im: _im(),
          child: Scaffold(
            body: Column(
              children: [
                const Spacer(),
                ImInputBar(onSend: (_, _) async {}, onVoice: (_, _) async {}),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('im-voice-toggle')));
    await tester.pump();
    expect(find.text('按住 说话'), findsOneWidget);
    expect(find.byKey(const Key('im-input')), findsNothing);
  });
}
