import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/chat_page.dart';
import '../conversation_list/conversation_tile.dart';
import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/group_avatar.dart';
import '../widgets/indexed_list.dart';
import '../widgets/page_kit.dart';
import 'add_friend_page.dart';
import 'new_friends_page.dart';
import 'privacy_page.dart';
import 'user_card_page.dart';

/// 通讯录：本地搜索、「新的朋友 / 群聊 / 黑名单」入口、分组筛选、好友按首字母分节 + 索引条。
///
/// 好友来自 [GuokitIm.friends]（内存快照，冷启动先空，对账完经 `onFriendsChanged` 刷新）。
/// 宿主放进自己的 tab；自己有标题栏时传 `showAppBar: false`。
class ImContactsPage extends StatefulWidget {
  const ImContactsPage({super.key, this.showAppBar = true});

  final bool showAppBar;

  @override
  State<ImContactsPage> createState() => _ImContactsPageState();
}

class _ImContactsPageState extends State<ImContactsPage> {
  GuokitIm? _im;
  List<ImFriend> _friends = const [];
  List<ImFriendGroup> _groups = const [];
  int? _group;
  String _query = '';
  int _pending = 0;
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
      ..add(im.onFriendsChanged.listen((v) => setState(() => _friends = v)))
      ..add(im.onFriendGroupsChanged.listen((_) => _loadGroups()))
      ..add(im.onFriendRequest.listen((_) => _loadPending()));
    try {
      _friends = im.friends();
    } catch (_) {}
    _loadGroups();
    _loadPending();
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }

  Future<void> _loadGroups() async {
    try {
      final g = await _im!.friendGroups();
      if (!mounted) return;
      setState(() {
        _groups = [...g]..sort((a, b) => a.sort != b.sort ? a.sort.compareTo(b.sort) : a.id.compareTo(b.id));
        if (_group != null && !_groups.any((x) => x.id == _group)) _group = null;
      });
    } catch (_) {}
  }

  /// 待处理数：收到的第一页（50 条）里 pending 的条数。
  Future<void> _loadPending() async {
    try {
      final r = await _im!.friendRequests(box: 'in', limit: 50);
      if (mounted) setState(() => _pending = r.items.where((x) => x.status == 'pending').length);
    } catch (_) {}
  }

  List<ImFriend> get _visible {
    final q = _query.trim().toLowerCase();
    return [
      for (final f in _friends)
        if ((_group == null || f.groupIds.contains(_group)) &&
            (q.isEmpty || f.remark.toLowerCase().contains(q) || f.nickname.toLowerCase().contains(q)))
          f,
    ];
  }

  Widget _entry(String label, IconData icon, Color color, VoidCallback onTap, {Key? key, int badge = 0}) {
    final theme = GuokitImUi.themeOf(context);
    return InkWell(
      key: key,
      onTap: onTap,
      child: SizedBox(
        height: 60,
        child: Row(children: [
          const SizedBox(width: 16),
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: Colors.white, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              height: 60,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
              child: Row(children: [
                Expanded(child: Text(label, style: const TextStyle(fontSize: 16))),
                if (badge > 0)
                  Container(
                    constraints: const BoxConstraints(minWidth: 20),
                    height: 20,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: theme.danger, borderRadius: BorderRadius.circular(10)),
                    child: Text(badge > 99 ? '99+' : '$badge',
                        style: TextStyle(color: theme.onDanger, fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                const SizedBox(width: 16),
              ]),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _chip(String label, bool selected, VoidCallback onTap, {Key? key}) {
    final theme = GuokitImUi.themeOf(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        key: key,
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        selectedColor: theme.accent,
        labelStyle: TextStyle(color: selected ? Colors.white : null),
        shape: StadiumBorder(side: BorderSide(color: selected ? theme.accent : theme.divider)),
        onSelected: (_) => onTap(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final visible = _visible;
    final counts = <int, int>{};
    for (final f in _friends) {
      for (final id in f.groupIds) {
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }

    final header = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: TextField(
          key: const Key('im-contacts-search'),
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            hintText: s.contactsSearchHint,
            prefixIcon: const Icon(Icons.search, size: 20),
            filled: true,
            fillColor: cs.surfaceContainerLow,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
          ),
        ),
      ),
      if (_query.trim().isEmpty) ...[
        _entry(s.newFriends, Icons.person_add_alt_1, const Color(0xFFEA580C), () async {
          await imPush(context, const ImNewFriendsPage());
          if (mounted) _loadPending();
        }, key: const Key('im-contacts-new-friends'), badge: _pending),
        _entry(s.groupChats, Icons.groups_outlined, const Color(0xFF2563EB), () => imPush(context, const ImGroupChatsPage()),
            key: const Key('im-contacts-groups')),
        _entry(s.blocklist, Icons.block, const Color(0xFF6B7280), () => imPush(context, const ImBlocklistPage()),
            key: const Key('im-contacts-blocklist')),
        if (_groups.isNotEmpty)
          Container(
            color: cs.surfaceContainerLow,
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                _chip(s.allFriends, _group == null, () => setState(() => _group = null), key: const Key('im-chip-all')),
                for (final g in _groups)
                  _chip('${g.name} · ${counts[g.id] ?? 0}', _group == g.id, () => setState(() => _group = g.id),
                      key: Key('im-chip-${g.id}')),
              ]),
            ),
          ),
      ],
    ]);

    final list = ImIndexedList<ImFriend>(
      sections: imIndexSections(visible, nameOf: friendDisplayName, idOf: (f) => f.userId),
      header: header,
      footer: visible.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(s.emptyContacts, textAlign: TextAlign.center, style: TextStyle(color: theme.secondaryText)),
            )
          : null,
      itemBuilder: (context, f) => _FriendRow(friend: f),
    );

    if (!widget.showAppBar) return list;
    return Scaffold(
      appBar: AppBar(
        title: Text(s.contactsTitle),
        centerTitle: true,
        actions: [
          IconButton(
            key: const Key('im-contacts-add'),
            tooltip: s.addFriend,
            icon: const Icon(Icons.person_add_alt_outlined),
            onPressed: () => imPush(context, const ImAddFriendPage()),
          ),
        ],
      ),
      body: list,
    );
  }
}

class _FriendRow extends StatelessWidget {
  const _FriendRow({required this.friend});

  final ImFriend friend;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    final f = friend;
    final name = friendDisplayName(f);
    return InkWell(
      onTap: () => openUserCard(context, f.userId, nickname: f.nickname, avatarUrl: f.avatarUrl),
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 28),
        child: Row(children: [
          ImAvatar(id: f.userId, name: name, url: f.avatarUrl, size: 40, shape: theme.avatarShape),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              height: 56,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
              child: Row(children: [
                Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16))),
                if (f.remark.isNotEmpty && f.nickname.isNotEmpty)
                  Flexible(
                    child: Text('（${f.nickname}）',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: theme.secondaryText)),
                  ),
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

/// 通讯录「群聊」入口：本地会话里没退的群，按最近消息排序。
class ImGroupChatsPage extends StatefulWidget {
  const ImGroupChatsPage({super.key});

  @override
  State<ImGroupChatsPage> createState() => _ImGroupChatsPageState();
}

class _ImGroupChatsPageState extends State<ImGroupChatsPage> {
  List<ImConversation>? _convs;
  StreamSubscription<List<ImConversation>>? _sub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub != null) return;
    final im = GuokitImUi.of(context).im;
    _sub = im.onConversationsChanged.listen((v) => setState(() => _convs = v));
    im.conversations().then((v) {
      if (mounted) setState(() => _convs ??= v);
    }, onError: (Object _) {
      if (mounted) setState(() => _convs ??= const []);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final groups = [
      for (final c in _convs ?? const <ImConversation>[])
        if (c.group != null && !c.group!.quit) c,
    ]..sort((a, b) => b.lastMsgAt.compareTo(a.lastMsgAt));
    return Scaffold(
      appBar: AppBar(title: Text(s.groupChats), centerTitle: true),
      body: _convs == null
          ? const Center(child: CircularProgressIndicator())
          : groups.isEmpty
          ? Center(child: Text(s.emptyGroupChats, style: TextStyle(color: theme.secondaryText)))
          : ListView.builder(
              itemCount: groups.length,
              itemBuilder: (context, i) {
                final c = groups[i];
                final g = c.group!;
                final title = conversationTitle(c, s);
                return InkWell(
                  onTap: () => imPush(context, ImChatPage.conversation(c)),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16),
                    child: Row(children: [
                      ImGroupAvatar(groupId: g.groupId, name: title, url: g.avatarUrl, size: 40),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          height: 60,
                          alignment: Alignment.centerLeft,
                          decoration:
                              BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
                          child: Text(
                            g.memberCount > 0 ? '$title（${g.memberCount}）' : title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 16),
                          ),
                        ),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}
