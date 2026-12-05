import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/chat_page.dart';
import '../contacts/add_friend_page.dart';
import '../group/select_friends_page.dart';
import '../search/search_page.dart';
import '../widgets/page_kit.dart';
import '../scope.dart';
import 'conversation_tile.dart';

/// 会话列表页：置顶、未读、免打扰、断线提示、长按置顶 / 免打扰 / 删除、全部已读。
///
/// 点会话时调 [onOpen]；不传时 push [ImChatPage]。
class ImConversationListPage extends StatefulWidget {
  const ImConversationListPage({super.key, this.onOpen, this.showAppBar = true, this.showAddMenu = true, this.showSearch = true});

  final void Function(BuildContext context, ImConversation conversation)? onOpen;

  /// 宿主自己有标题栏时传 false，只渲染列表（「+」菜单也不画，宿主想要入口就自己 push `ImAddFriendPage` 等页面）。
  final bool showAppBar;

  /// 标题栏「全部已读」右边的「+」菜单：发起群聊、添加朋友。
  final bool showAddMenu;

  /// 列表顶部的搜索框，点了进 [ImSearchPage]；与 [showAppBar] 无关。
  final bool showSearch;

  @override
  State<ImConversationListPage> createState() => _ImConversationListPageState();
}

class _ImConversationListPageState extends State<ImConversationListPage> {
  GuokitIm? _im;
  List<ImConversation>? _convs;
  ImConnectionState _conn = ImConnectionState.connected;
  int _unread = 0;
  final _subs = <StreamSubscription<Object?>>[];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (im == _im) return;
    _im = im;
    for (final s in _subs) {
      s.cancel();
    }
    _subs
      ..clear()
      ..add(im.onConversationsChanged.listen((v) => setState(() => _convs = v)))
      ..add(im.onConnectionChanged.listen((v) => setState(() => _conn = v)))
      ..add(im.onTotalUnreadChanged.listen((v) => setState(() => _unread = v)));
    _conn = im.connectionState;
    _unread = im.totalUnread;
    im.conversations().then((v) {
      if (mounted && _im == im) setState(() => _convs = v);
    }, onError: (Object _) {
      if (mounted && _im == im) setState(() => _convs ??= const []);
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      if (!mounted) return;
      final s = GuokitImUi.of(context).strings;
      final msg = e is ImApiException ? e.message : s.operationFailed;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(msg)));
    }
  }

  void _open(ImConversation c) {
    final page = carryImUi(context, ImChatPage.conversation(c));
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  Future<void> _actions(ImConversation c) async {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final im = scope.im;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(c.pinned ? Icons.vertical_align_bottom : Icons.vertical_align_top),
            title: Text(c.pinned ? s.unpin : s.pin),
            onTap: () => Navigator.pop(ctx, 'pin'),
          ),
          ListTile(
            leading: Icon(c.muted ? Icons.notifications_active_outlined : Icons.notifications_off_outlined),
            title: Text(c.muted ? s.unmute : s.mute),
            onTap: () => Navigator.pop(ctx, 'mute'),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: Theme.of(ctx).colorScheme.error),
            title: Text(s.deleteConversation, style: TextStyle(color: Theme.of(ctx).colorScheme.error)),
            onTap: () => Navigator.pop(ctx, 'delete'),
          ),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'pin':
        await _run(() => im.setPinned(c.id, !c.pinned));
      case 'mute':
        await _run(() => im.setMuted(c.id, !c.muted));
      case 'delete':
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(s.deleteConversation),
            content: Text(s.deleteConversationConfirm),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(s.confirm)),
            ],
          ),
        );
        if (ok == true) await _run(() => im.deleteConversation(c.id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final s = scope.strings;
    final convs = _convs;

    final body = Column(children: [
      if (_conn == ImConnectionState.disconnected)
        Semantics(
          liveRegion: true,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            color: Theme.of(context).colorScheme.errorContainer,
            child: Row(children: [
              Icon(Icons.error_outline, size: 16, color: Theme.of(context).colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(s.disconnected,
                    style: TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onErrorContainer)),
              ),
            ]),
          ),
        ),
      if (widget.showSearch)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Material(
            color: Theme.of(context).colorScheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              key: const Key('im-conversation-search'),
              borderRadius: BorderRadius.circular(8),
              onTap: () => imPush(context, const ImSearchPage()),
              child: SizedBox(
                height: 36,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.search, size: 18, color: theme.secondaryText),
                  const SizedBox(width: 6),
                  Text(s.search, style: TextStyle(fontSize: 15, color: theme.secondaryText)),
                ]),
              ),
            ),
          ),
        ),
      Expanded(
        child: convs == null
            ? const Center(child: CircularProgressIndicator())
            : convs.isEmpty
            ? Center(child: Text(s.emptyConversations, style: TextStyle(color: theme.secondaryText)))
            : ListView.builder(
                itemCount: convs.length,
                itemBuilder: (context, i) {
                  final c = convs[i];
                  return ImConversationTile(
                    key: ValueKey(c.id),
                    conversation: c,
                    onTap: () => widget.onOpen != null ? widget.onOpen!(context, c) : _open(c),
                    onLongPress: () => _actions(c),
                  );
                },
              ),
      ),
    ]);

    if (!widget.showAppBar) return body;
    return Scaffold(
      appBar: AppBar(
        title: Text(_unread > 0 ? '${s.conversationsTitle}（${_unread > 99 ? '99+' : _unread}）' : s.conversationsTitle),
        actions: [
          IconButton(
            tooltip: s.markAllRead,
            icon: const Icon(Icons.done_all),
            // 总未读不含免打扰会话，按各会话判断，免打扰的也能一键清掉。
            onPressed: (convs ?? const []).any((c) => c.unread > 0) ? () => _run(() => scope.im.markAllRead()) : null,
          ),
          if (widget.showAddMenu)
            PopupMenuButton<String>(
              key: const Key('im-add-menu'),
              tooltip: s.more,
              icon: const Icon(Icons.add_circle_outline),
              position: PopupMenuPosition.under,
              onSelected: (v) {
                if (v == 'friend') imPush(context, const ImAddFriendPage());
                if (v == 'group') imPush(context, const ImSelectFriendsPage.create());
              },
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: 'group',
                  child: Row(children: [
                    const Icon(Icons.add_comment_outlined, size: 20),
                    const SizedBox(width: 12),
                    Text(s.startGroupChat),
                  ]),
                ),
                PopupMenuItem(
                  value: 'friend',
                  child: Row(children: [
                    const Icon(Icons.person_add_alt_outlined, size: 20),
                    const SizedBox(width: 12),
                    Text(s.addFriend),
                  ]),
                ),
              ],
            ),
        ],
      ),
      body: body,
    );
  }
}

/// 总未读角标，给宿主的底部 Tab 用：`ImUnreadBadge(child: Icon(Icons.chat))`。
class ImUnreadBadge extends StatefulWidget {
  const ImUnreadBadge({super.key, required this.child});

  final Widget child;

  @override
  State<ImUnreadBadge> createState() => _ImUnreadBadgeState();
}

class _ImUnreadBadgeState extends State<ImUnreadBadge> {
  GuokitIm? _im;
  StreamSubscription<int>? _sub;
  int _n = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (im == _im) return;
    _im = im;
    _sub?.cancel();
    _sub = im.onTotalUnreadChanged.listen((v) => setState(() => _n = v));
    _n = im.totalUnread;
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return Badge(
      isLabelVisible: _n > 0,
      backgroundColor: theme.danger,
      textColor: theme.onDanger,
      label: Text(_n > 99 ? '99+' : '$_n'),
      child: widget.child,
    );
  }
}
