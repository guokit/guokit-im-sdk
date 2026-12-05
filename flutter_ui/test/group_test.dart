import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';
import 'package:guokit_im_ui/src/group/group_members_page.dart';
import 'package:guokit_im_ui/src/group/group_notice_page.dart';
import 'package:guokit_im_ui/src/group/select_friends_page.dart';

import 'support/fake_im.dart';

Map<String, Object?> _group({int role = 2, bool inviteAdminOnly = false, String notice = '', String noticeBy = ''}) => {
  'group_id': 'g1',
  'conversation_id': 7,
  'name': '产品群',
  'avatar_url': '',
  'owner_id': 'me',
  'notice': notice,
  'notice_by': noticeBy,
  'notice_at': notice.isEmpty ? null : '2026-12-05 10:20:00',
  'mute_all': false,
  'invite_admin_only': inviteAdminOnly,
  'member_count': 3,
  'dismissed': false,
  'created_at': '2026-12-01 10:00:00',
  'role': role,
  'quit': false,
};

Map<String, Object?> _member(String id, String nick, int role, {String? muteUntil}) => {
  'user_id': id,
  'nickname': nick,
  'avatar_url': '',
  'role': role,
  'mute_until': muteUntil,
  'joined_at': '2026-10-12 09:00:00',
};

final _members = {
  'items': [_member('me', '王磊', 2), _member('u_lin', '林晓', 1), _member('u_chen', '陈思远', 0)],
  'next_cursor': '',
};

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
  await tester.pump();
}

Future<void> _pump(WidgetTester tester, GuokitIm im, Widget page, {ImUiCallbacks callbacks = const ImUiCallbacks()}) async {
  await tester.pumpWidget(MaterialApp(home: GuokitImUi(im: im, callbacks: callbacks, myNickname: '王磊', child: page)));
  await _settle(tester);
}

void main() {
  testWidgets('群资料：群主见成员格 + 邀请 / 移出、群管理与解散；普通成员在仅管理员可邀请时都不见', (tester) async {
    var role = 2;
    var inviteAdminOnly = false;
    final server = FakeServer({
      'GET /groups/g1': (_) => _group(role: role, inviteAdminOnly: inviteAdminOnly),
      'GET /groups/g1/members': (_) => _members,
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImGroupInfoPage(groupId: 'g1'));

    expect(find.text('群聊信息（3）'), findsOneWidget);
    expect(find.text('群号 g1 · 3 人'), findsOneWidget);
    expect(find.byKey(const Key('im-group-cell-u_chen')), findsOneWidget);
    expect(find.byKey(const Key('im-group-invite')), findsOneWidget);
    expect(find.byKey(const Key('im-group-remove')), findsOneWidget);
    await tester.scrollUntilVisible(find.byKey(const Key('im-group-dismiss')), 200, scrollable: find.byType(Scrollable).first);
    expect(find.byKey(const Key('im-group-transfer')), findsOneWidget);

    role = 0;
    inviteAdminOnly = true;
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, const ImGroupInfoPage(groupId: 'g1'));
    expect(find.byKey(const Key('im-group-invite')), findsNothing);
    expect(find.byKey(const Key('im-group-remove')), findsNothing);
    expect(find.byKey(const Key('im-group-mute-all')), findsNothing);
    expect(find.byKey(const Key('im-group-dismiss')), findsNothing);
  });

  testWidgets('群聊右上角：不传回调打开内置群资料，传了走宿主的', (tester) async {
    final server = FakeServer({
      'GET /groups/g1': (_) => _group(),
      'GET /groups/g1/members': (_) => _members,
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.group('g1'));
    await tester.tap(find.byKey(const Key('im-chat-group-info')));
    await tester.pumpAndSettle();
    await _settle(tester);
    expect(find.byType(ImGroupInfoPage), findsOneWidget);

    String? tapped;
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, ImChatPage.group('g1'),
        callbacks: ImUiCallbacks(onGroupInfoTap: (_, id) => tapped = id));
    await tester.tap(find.byKey(const Key('im-chat-group-info')));
    await tester.pumpAndSettle();
    expect(tapped, 'g1');
    expect(find.byType(ImGroupInfoPage), findsNothing);
  });

  testWidgets('群聊标题人数跟成员缓存走：快照还是 3 人，邀请后成员接口已是 4 人', (tester) async {
    final server = FakeServer({
      'GET /conversations': (_) => {
        'items': [
          {
            'conversation_id': 7,
            'type': 'group',
            'peer': null,
            'max_seq': 1,
            'read_seq': 1,
            'last_msg_at': '2026-12-05 10:00:00',
            'group': {'group_id': 'g1', 'name': '产品群', 'member_count': 3, 'role': 2, 'quit': false},
          },
        ],
        'next_cursor': '',
      },
      'GET /groups/g1': (_) => _group(),
      'GET /groups/g1/members': (_) => {
        'items': [..._members['items']! as List, _member('u_zhou', '周婷', 0)],
        'next_cursor': '',
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, ImChatPage.group('g1'));
    await _settle(tester);
    expect(find.textContaining('（4）'), findsOneWidget);
  });

  testWidgets('群成员：禁言标签显示剩余时间；群主点成员可设管理员、禁言 1 小时、移出、转让', (tester) async {
    final puts = <String>[];
    final server = FakeServer({
      'GET /groups/g1': (_) => _group(),
      'GET /groups/g1/members': (_) => {
        'items': [
          _member('me', '王磊', 2),
          _member('u_zhou', '周婷', 0, muteUntil: '2026-12-05 12:00:00'),
          _member('u_chen', '陈思远', 0),
        ],
        'next_cursor': '',
      },
      'PUT /groups/g1/members/u_chen': (req) {
        puts.add(req.body);
        return <String, Object>{};
      },
    });
    final im = await loggedInIm(tester, server);
    // 北京时间 10:00，周婷禁言到 12:00。
    await _pump(tester, im, ImGroupMembersPage(groupId: 'g1', now: () => DateTime.utc(2026, 12, 5, 2)));
    expect(find.text('禁言 · 还剩 2 小时'), findsOneWidget);
    expect(find.text('群主'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-member-u_chen')));
    await tester.pumpAndSettle();
    expect(find.text('成员 · 2026/10/12 进群'), findsOneWidget);
    for (final k in ['im-member-admin', 'im-member-kick', 'im-member-transfer', 'im-member-mute-3600']) {
      expect(find.byKey(Key(k)), findsOneWidget);
    }
    await tester.tap(find.byKey(const Key('im-member-mute-3600')));
    await tester.pumpAndSettle();
    await _settle(tester);
    expect(jsonDecode(puts.single), {'mute_minutes': 60});
  });

  testWidgets('选择好友：发起群聊用「我、前两位」拼默认群名；邀请时已在群里的置灰点不动', (tester) async {
    Object? created;
    Object? invited;
    final server = FakeServer({
      'GET /friends': (_) => {
        'items': [friendJson('u_lin', '林晓'), friendJson('u_chen', '陈思远'), friendJson('u_zhang', '张伟')],
        'next_cursor': '',
      },
      'POST /groups': (req) {
        created = jsonDecode(req.body);
        return {'group': _group(), 'skipped': []};
      },
      'POST /groups/g1/members': (req) {
        invited = jsonDecode(req.body);
        return {
          'added': ['u_zhang'],
          'skipped': [
            {'user_id': 'u_x', 'reason': 'blocked'},
          ],
        };
      },
    });
    final im = await loggedInIm(tester, server);
    await _pump(tester, im, const ImSelectFriendsPage.create());

    await tester.tap(find.byKey(const Key('im-select-u_chen')));
    await tester.tap(find.byKey(const Key('im-select-u_lin')));
    await tester.pump();
    expect(find.text('完成（2）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('im-select-done')));
    await _settle(tester);
    expect(created, {'name': '王磊、陈思远、林晓', 'members': ['u_chen', 'u_lin']});

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, im, const ImSelectFriendsPage.invite(groupId: 'g1', existing: {'u_lin'}));
    expect(find.text('已在群里'), findsOneWidget);
    await tester.tap(find.byKey(const Key('im-select-u_lin')));
    await tester.tap(find.byKey(const Key('im-select-u_zhang')));
    await tester.pump();
    expect(find.text('完成（1）'), findsOneWidget);
    await tester.tap(find.byKey(const Key('im-select-done')));
    await _settle(tester);
    expect(invited, {'user_ids': ['u_zhang']});
    await tester.pump();
    expect(find.text('1 人未能加入'), findsOneWidget);
  });

  testWidgets('群公告：接入方后端发布的显示「系统」；管理员编辑后发布', (tester) async {
    Object? body;
    final server = FakeServer({
      'PUT /groups/g1': (req) {
        body = jsonDecode(req.body);
        return _group(notice: '新公告', noticeBy: 'me');
      },
    });
    final im = await loggedInIm(tester, server);
    final g = ImGroup.fromServer(_group(role: 1, notice: '旧公告', noticeBy: '@system'));
    await _pump(tester, im, ImGroupNoticePage(group: g));
    expect(find.text('系统'), findsOneWidget);
    expect(find.text('旧公告'), findsOneWidget);

    await tester.tap(find.byKey(const Key('im-notice-edit')));
    await tester.pump();
    await tester.enterText(find.byKey(const Key('im-notice-field')), '新公告');
    await tester.pump();
    await tester.tap(find.byKey(const Key('im-notice-publish')));
    await _settle(tester);
    expect(body, {'notice': '新公告'});
    expect(find.text('新公告'), findsOneWidget);
  });

  testWidgets('「+」菜单有「发起群聊」，点了进选择好友', (tester) async {
    final im = await loggedInIm(tester, FakeServer({}));
    await _pump(tester, im, const ImConversationListPage());
    await tester.tap(find.byKey(const Key('im-add-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发起群聊'));
    await tester.pumpAndSettle();
    expect(find.byType(ImSelectFriendsPage), findsOneWidget);
  });
}
