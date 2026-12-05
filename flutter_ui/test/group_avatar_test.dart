import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/widgets/group_avatar.dart';

GuokitIm _im() => GuokitIm(ImConfig(
  baseUrl: 'http://127.0.0.1:1',
  tokenProvider: () async => ImToken('t', DateTime.now().toUtc().add(const Duration(days: 1))),
  store: MemoryImStore(),
  disconnectInBackground: false,
));

List<ImGroupMember> _members(int n) => [
  for (var i = 0; i < n; i++)
    ImGroupMember(userId: 'u$i', nickname: '王林陈周刘赵张程芳'[i], avatarUrl: '', role: 0, joinedAt: DateTime(2026)),
];

ImGroupChange _change(String groupId, String action, [Map<String, dynamic> fields = const {}]) => ImGroupChange(
  conversationId: 1,
  groupId: groupId,
  action: action,
  operator: 'u0',
  targets: const [],
  message: ImMessage(
    clientMsgId: 'tip',
    conversationId: 1,
    seq: 1,
    from: '@system',
    to: '',
    groupId: groupId,
    isSelf: false,
    type: 'group_tip',
    content: {'action': action, if (fields.isNotEmpty) 'fields': fields},
    status: ImMessageStatus.sent,
    createdAt: DateTime(2026),
  ),
);

/// 可控的拉取：记下每次请求，由测试决定何时返回。
class _Fetcher {
  final calls = <String>[];
  final pending = <String, Completer<List<ImGroupMember>>>{};

  Future<List<ImGroupMember>> call(String id) {
    calls.add(id);
    return (pending[id] = Completer<List<ImGroupMember>>()).future;
  }

  void finish(String id, int n) => pending.remove(id)!.complete(_members(n));
}

void main() {
  group('ImGroupAvatar', () {
    Future<void> pump(WidgetTester tester, GuokitIm im, Widget child) =>
        tester.pumpWidget(MaterialApp(home: GuokitImUi(im: im, child: Scaffold(body: Center(child: child)))));

    for (final (n, cols) in [(1, 2), (4, 2), (5, 3), (9, 3)]) {
      testWidgets('$n 人是 $cols 列，每人一格', (tester) async {
        final im = _im();
        final changes = StreamController<ImGroupChange>.broadcast();
        GroupAvatarCache.debugSet(im, GroupAvatarCache.test((_) async => _members(n), changes.stream));
        await pump(tester, im, const ImGroupAvatar(groupId: 'g1', name: '产品群'));
        await tester.pump();
        expect(find.byKey(Key('im-group-grid-$cols')), findsOneWidget);
        for (var i = 0; i < n; i++) {
          expect(find.text('王林陈周刘赵张程芳'[i]), findsOneWidget);
        }
        await changes.close();
      });
    }

    testWidgets('群设了头像就不拉成员；拉失败退回单色块', (tester) async {
      final im = _im();
      var calls = 0;
      GroupAvatarCache.debugSet(
        im,
        GroupAvatarCache.test((_) async {
          calls++;
          throw Exception('down');
        }, const Stream.empty()),
      );
      await pump(tester, im, const ImGroupAvatar(groupId: 'g1', name: '产品群', url: 'http://x/a.png'));
      expect(calls, 0);
      expect(find.byKey(const Key('im-group-grid-2')), findsNothing);

      await pump(tester, im, const ImGroupAvatar(groupId: 'g2', name: '徒步群'));
      await tester.pump();
      expect(calls, 1);
      expect(find.text('徒'), findsOneWidget);
      expect(find.byKey(const Key('im-group-grid-2')), findsNothing);
    });
  });

  group('GroupAvatarCache', () {
    test('同时最多 3 个请求；卸下的排队项不再拉', () async {
      final f = _Fetcher();
      final cache = GroupAvatarCache.test(f.call, const Stream.empty());
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        cache.attach(id);
      }
      expect(f.calls, ['a', 'b', 'c']);
      cache.detach('d');
      f.finish('a', 2);
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, ['a', 'b', 'c', 'e']);
      expect(cache.membersOf('A')!.length, 2); // groupId 不分大小写
    });

    test('成员变动与改群头像重拉，改群名不拉；重拉到之前先留旧的', () async {
      final f = _Fetcher();
      final changes = StreamController<ImGroupChange>();
      final cache = GroupAvatarCache.test(f.call, changes.stream)..attach('g1');
      f.finish('g1', 3);
      await Future<void>.delayed(Duration.zero);

      changes.add(_change('g1', 'update', {'name': '新名'}));
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, ['g1']);

      changes.add(_change('G1', 'join'));
      await Future<void>.delayed(Duration.zero);
      expect(f.calls, ['g1', 'g1']);
      expect(cache.membersOf('g1')!.length, 3);
      f.finish('g1', 4);
      await Future<void>.delayed(Duration.zero);
      expect(cache.membersOf('g1')!.length, 4);

      changes.add(_change('g1', 'update', {'avatar_url': ''}));
      await Future<void>.delayed(Duration.zero);
      expect(f.calls.length, 3);
      await changes.close();
    });
  });
}
