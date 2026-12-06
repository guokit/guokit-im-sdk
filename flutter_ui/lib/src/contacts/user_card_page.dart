import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/chat_page.dart';
import '../menu/report_sheet.dart';
import '../scope.dart';
import '../search/conversation_search_page.dart';
import '../search/pick_conversation_page.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';
import 'friend_settings_page.dart';

/// 资料卡：好友与陌生人两种形态。好友看内存好友表（[GuokitIm.friends]），推送来了就地切换。
///
/// 陌生人的资料 SDK 拿不到，从哪进来的就把昵称、头像带进来（群成员、搜索结果、好友申请）；
/// 不带时只显示 userId。
class ImUserCardPage extends StatefulWidget {
  const ImUserCardPage({
    super.key,
    required this.userId,
    this.nickname = '',
    this.avatarUrl = '',
    this.cardMessageId,
  });

  final String userId;
  final String nickname;
  final String avatarUrl;

  /// 从聊天里的个人名片点进来时那条名片消息的 id；陌生人形态加好友时带上，对方的申请里会显示推荐人。
  final int? cardMessageId;

  @override
  State<ImUserCardPage> createState() => _ImUserCardPageState();
}

class _ImUserCardPageState extends State<ImUserCardPage> {
  GuokitIm? _im;
  ImFriend? _friend;

  /// 与对方的本地会话，「查找聊天记录」要它的 id；没有就不显示那一行。
  ImConversation? _conv;
  List<ImFriendGroup> _groups = const [];
  final _subs = <StreamSubscription<Object?>>[];
  final _message = TextEditingController();
  bool _busy = false;
  String? _result;
  bool _resultIsError = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = GuokitImUi.of(context);
    final im = scope.im;
    if (im == _im) return;
    _im = im;
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      ..add(im.onFriendsChanged.listen((_) => _syncFriend()))
      ..add(im.onFriendGroupsChanged.listen((_) => _loadGroups()));
    final me = scope.myNickname;
    _message.text = me.isEmpty ? '' : scope.strings.friendRequestDefault.replaceAll('{name}', me);
    try {
      im.friends(); // 冷启动时触发一次对账，结果经 onFriendsChanged 回来
    } catch (_) {}
    _syncFriend();
    _loadGroups();
    // 未登录时 conversationWith 同步抛错，包进 Future 一并吞掉。
    Future.sync(() => im.conversationWith(widget.userId)).then((c) {
      if (mounted) setState(() => _conv = c);
    }, onError: (Object _) {});
  }

  void _syncFriend() {
    ImFriend? f;
    try {
      f = _im!.friend(widget.userId);
    } catch (_) {}
    if (mounted) setState(() => _friend = f);
  }

  Future<void> _loadGroups() async {
    try {
      final g = await _im!.friendGroups();
      if (mounted) setState(() => _groups = g);
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _message.dispose();
    super.dispose();
  }

  bool get _isSelf => _im?.currentUserId == widget.userId;

  String get _nickname => _friend?.nickname.isNotEmpty == true ? _friend!.nickname : widget.nickname;

  Future<void> _add() async {
    final s = GuokitImUi.of(context).strings;
    setState(() {
      _busy = true;
      _result = null;
    });
    try {
      final text = _message.text.trim();
      final r = await _im!.addFriend(
        widget.userId,
        message: text.isEmpty ? null : text,
        cardMessageId: widget.cardMessageId,
      );
      _result = r.status == 'friend' ? s.becameFriends : s.requestSent;
      _resultIsError = false;
    } on ImApiException catch (e) {
      _resultIsError = true;
      _result = switch (e.code) {
        'IM_FRIEND_ADD_DENIED' => s.addDenied,
        'IM_BLOCKED' => s.addBlocked,
        'IM_RATE_LIMITED' => s.rateLimited,
        _ => imErrorText(e, s),
      };
    } catch (e) {
      _resultIsError = true;
      _result = imErrorText(e, s);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _more() async {
    final s = GuokitImUi.of(context).strings;
    final danger = Theme.of(context).colorScheme.error;
    final friend = _friend;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (friend != null)
            ListTile(
              key: const Key('im-card-recommend'),
              title: Text(s.recommendToFriend),
              onTap: () => Navigator.pop(ctx, 'recommend'),
            ),
          ListTile(key: const Key('im-card-block'), title: Text(s.blockUser), onTap: () => Navigator.pop(ctx, 'block')),
          ListTile(key: const Key('im-card-report'), title: Text(s.report), onTap: () => Navigator.pop(ctx, 'report')),
          if (friend != null)
            ListTile(
              key: const Key('im-card-delete'),
              title: Text(s.deleteFriend, style: TextStyle(color: danger)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    final im = _im!;
    switch (choice) {
      case 'recommend':
        imPush(context, ImPickConversationPage(userId: widget.userId, name: friendDisplayName(friend!)));
      case 'block':
        if (!await imConfirm(context, title: s.blockUser, content: s.blockConfirm, danger: true)) return;
        await _run(() => im.block(widget.userId));
      case 'report':
        final tip = await showReportSheet(context, im: im, target: widget.userId, strings: s);
        if (tip != null && mounted) imTip(context, tip);
      case 'delete':
        final name = friendDisplayName(friend!);
        final ok = await imConfirm(
          context,
          content: s.deleteFriendConfirm.replaceAll('{name}', name),
          ok: s.deleteFriend,
          danger: true,
        );
        if (!ok) return;
        if (await _run(() => im.deleteFriend(widget.userId)) && mounted) Navigator.of(context).maybePop();
    }
  }

  Future<bool> _run(Future<void> Function() f) async {
    try {
      await f();
      return true;
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final s = scope.strings;
    final cs = Theme.of(context).colorScheme;
    final f = _friend;
    final title = f != null ? friendDisplayName(f) : (widget.nickname.isNotEmpty ? widget.nickname : widget.userId);
    final avatarUrl = f?.avatarUrl.isNotEmpty == true ? f!.avatarUrl : widget.avatarUrl;
    final sub = TextStyle(fontSize: 14, color: theme.secondaryText);

    final header = Container(
      color: cs.surface,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      child: Row(children: [
        ImAvatar(id: widget.userId, name: title, url: avatarUrl, size: 64, shape: theme.avatarShape),
        const SizedBox(width: 16),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
            if (f != null && f.remark.isNotEmpty && _nickname.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(s.nicknameLabel.replaceAll('{name}', _nickname), style: sub),
            ],
            const SizedBox(height: 4),
            Text(s.accountLabel.replaceAll('{id}', widget.userId), style: sub),
          ]),
        ),
      ]),
    );

    final children = <Widget>[header];
    if (f != null) {
      final names = [
        for (final g in _groups)
          if (f.groupIds.contains(g.id)) g.name,
      ];
      children.addAll([
        ImSection(children: [
          ImSettingTile(
            key: const Key('im-card-settings'),
            title: s.remarkAndGroups,
            value: names.join('、'),
            onTap: () => imPush(context, ImFriendSettingsPage(friend: f)),
          ),
          if (f.createdAt != null) ImSettingTile(title: s.friendSince, value: imDate(f.createdAt!)),
          if (_conv case final conv?)
            ImSettingTile(
              key: const Key('im-card-find-history'),
              title: s.findChatHistory,
              onTap: () => imPush(context, ImConversationSearchPage.of(conv, s)),
            ),
        ]),
        ImSection(children: [
          InkWell(
            key: const Key('im-card-chat'),
            onTap: () => imPush(context, ImChatPage.peer(widget.userId)),
            child: SizedBox(
              height: 56,
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.chat_bubble_outline, size: 20, color: theme.accent),
                const SizedBox(width: 8),
                Text(s.sendMessage, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: theme.accent)),
              ]),
            ),
          ),
        ]),
      ]);
    } else if (!_isSelf) {
      children.add(Container(
        margin: const EdgeInsets.only(top: 8),
        color: cs.surface,
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(s.friendRequestTitle, style: sub),
          const SizedBox(height: 8),
          TextField(
            key: const Key('im-card-message'),
            controller: _message,
            maxLength: 50,
            maxLines: 3,
            minLines: 1,
            decoration: InputDecoration(
              filled: true,
              fillColor: cs.surfaceContainerLow,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            key: const Key('im-card-add'),
            onPressed: _busy ? null : _add,
            style: FilledButton.styleFrom(backgroundColor: theme.accent, minimumSize: const Size.fromHeight(46)),
            child: _busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Text(s.sendRequest),
          ),
          if (_result != null) ...[
            const SizedBox(height: 10),
            Text(
              _result!,
              key: const Key('im-card-result'),
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: _resultIsError ? theme.danger : theme.secondaryText),
            ),
          ],
        ]),
      ));
    }

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(
        backgroundColor: cs.surface,
        // 设计稿不显示标题；文案留给读屏。
        title: Semantics(label: s.userCardTitle, child: const SizedBox()),
        actions: [
          if (!_isSelf)
            IconButton(key: const Key('im-card-more'), tooltip: s.more, icon: const Icon(Icons.more_horiz), onPressed: _more),
        ],
      ),
      body: ListView(children: children),
    );
  }
}

/// 打开某人的资料：宿主传了 `onAvatarTap` 走宿主的（只给 userId），否则 push 内置资料卡。自己不响应。
/// 从个人名片点开时传 [cardMessageId]，资料卡加好友会带上名片来源。
void openUserCard(
  BuildContext context,
  String userId, {
  String nickname = '',
  String avatarUrl = '',
  int? cardMessageId,
}) {
  final scope = GuokitImUi.of(context);
  if (userId == scope.im.currentUserId) return;
  final cb = scope.callbacks.onAvatarTap;
  if (cb != null) {
    cb(context, userId);
    return;
  }
  imPush(
    context,
    ImUserCardPage(userId: userId, nickname: nickname, avatarUrl: avatarUrl, cardMessageId: cardMessageId),
  );
}
