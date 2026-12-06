import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../conversation_list/conversation_tile.dart';
import '../scope.dart';
import '../widgets/page_kit.dart';
import 'search_text.dart';

/// 选择会话（资料卡「推荐给朋友」）：最近的单聊、群聊，不含客服会话与已退出 / 被移出 / 已解散的群；
/// 搜索按好友备注、昵称与群名匹配。选中确认后把 [userId] 的个人名片发过去：
/// 被拒提示原因，否则提示「已发送」并回到资料卡，不跳转。同 React 选择会话。
class ImPickConversationPage extends StatefulWidget {
  const ImPickConversationPage({super.key, required this.userId, required this.name});

  /// 名片主人。
  final String userId;

  /// 名片主人的显示名，用在确认框。
  final String name;

  @override
  State<ImPickConversationPage> createState() => _ImPickConversationPageState();
}

class _ImPickConversationPageState extends State<ImPickConversationPage> {
  final _ctrl = TextEditingController();
  final _subs = <StreamSubscription<Object?>>[];
  GuokitIm? _im;
  List<ImConversation> _convs = const [];
  List<ImFriend> _friends = const [];
  String _kw = '';
  bool _busy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (identical(im, _im)) return;
    _im = im;
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      ..add(
        im.onFriendsChanged.listen((v) {
          if (mounted) setState(() => _friends = v);
        }),
      )
      ..add(
        im.onConversationsChanged.listen((v) {
          if (mounted) setState(() => _convs = v);
        }),
      );
    try {
      _friends = im.friends();
    } catch (_) {}
    Future.sync(im.conversations).then((v) {
      if (mounted) setState(() => _convs = v);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _ctrl.dispose();
    super.dispose();
  }

  ImFriend? _friendOf(ImConversation c) {
    if (c.group != null) return null;
    for (final f in _friends) {
      if (f.userId == c.peer.userId) return f;
    }
    return null;
  }

  String _title(ImConversation c) {
    final f = _friendOf(c);
    return f != null ? friendDisplayName(f) : conversationTitle(c, GuokitImUi.of(context).strings);
  }

  List<ImConversation> get _candidates {
    final s = GuokitImUi.of(context).strings;
    return [
      for (final c in _convs)
        if (c.type != 'service' && !(c.group?.quit ?? false))
          if (_kw.isEmpty ||
              [
                conversationTitle(c, s),
                _friendOf(c)?.remark ?? '',
                _friendOf(c)?.nickname ?? '',
              ].any((t) => indexOfKeyword(t, _kw) >= 0))
            c,
    ];
  }

  Future<void> _pick(ImConversation c) async {
    if (_busy) return;
    final s = GuokitImUi.of(context).strings;
    final to = _title(c);
    final ok = await imConfirm(
      context,
      content: s.confirmSendCard.replaceAll('{name}', widget.name).replaceAll('{to}', to),
    );
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    void tip(String text) => messenger?.showSnackBar(SnackBar(content: Text(text)));
    try {
      final g = c.group;
      final m = await _im!.sendUserCard(g == null ? c.peer.userId : '', widget.userId, groupId: g?.groupId);
      if (m.status == ImMessageStatus.rejected) {
        tip(m.errorMessage?.isNotEmpty == true ? m.errorMessage! : s.sendRejected);
        if (mounted) setState(() => _busy = false);
        return;
      }
      tip(s.sent);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      tip(imErrorText(e, s));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final list = _candidates;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(backgroundColor: cs.surface, title: Text(s.pickConversation), centerTitle: true),
      body: Column(
        children: [
          Container(
            color: cs.surface,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: ImSearchField(controller: _ctrl, onChanged: (v) => setState(() => _kw = v.trim())),
          ),
          Expanded(
            child: list.isEmpty
                ? Center(
                    child: Text(
                      _kw.isEmpty ? s.emptyConversations : s.searchNoResult,
                      style: TextStyle(color: theme.secondaryText),
                    ),
                  )
                : ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (context, i) => ImConversationTile(
                      key: Key('im-pick-conv-${list[i].id}'),
                      conversation: list[i],
                      onTap: _busy ? null : () => _pick(list[i]),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
