import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/chat_page.dart';
import '../conversation_list/conversation_tile.dart';
import '../scope.dart';
import '../theme.dart';
import '../util/time_format.dart';
import '../widgets/avatar.dart';
import '../widgets/group_avatar.dart';
import '../widgets/page_kit.dart';
import 'conversation_search_page.dart';
import 'search_text.dart';

/// 联系人、群聊各先显示几条，多了「查看更多」。
const _fold = 3;

/// 会话的头像：没退的群用九宫格，退了的群与单聊用单色块。
Widget searchConversationAvatar(ImConversation c, String title, double size, ImUiResolvedTheme theme) {
  final g = c.group;
  if (g != null && !g.quit) return ImGroupAvatar(groupId: g.groupId, name: title, url: g.avatarUrl, size: size);
  return ImAvatar(
    id: g?.groupId ?? c.peer.userId,
    name: title,
    url: g?.avatarUrl ?? c.peer.avatarUrl,
    size: size,
    shape: g != null ? theme.groupAvatarShape : theme.avatarShape,
  );
}

/// 一个会话里命中的消息（新的在前）。
class _Group {
  _Group(this.conversationId, this.conversation, this.first);

  final int conversationId;
  final ImConversation? conversation;
  final ImMessage first;
  final List<ImSearchHit> hits = [];
}

/// 全局搜索：联系人、群聊（本地）与聊天记录（服务端，按会话归组）。
class ImSearchPage extends StatefulWidget {
  const ImSearchPage({super.key});

  @override
  State<ImSearchPage> createState() => _ImSearchPageState();
}

class _ImSearchPageState extends State<ImSearchPage> {
  final _ctrl = TextEditingController();
  Timer? _debounce;
  StreamSubscription<List<ImFriend>>? _friendSub;
  StreamSubscription<List<ImConversation>>? _convSub;
  GuokitIm? _im;

  List<ImFriend> _friends = const [];
  List<ImConversation> _convs = const [];

  /// 当前结果对应的关键词（去过首尾空白）；空串是空白态。
  String _kw = '';

  /// 轮次号：新一轮开始时 +1，回来的结果轮次不对就丢掉。
  int _round = 0;
  List<ImSearchHit> _hits = const [];
  String? _cursor;
  bool _searching = false;
  bool _loadingMore = false;
  Object? _error;
  bool _allContacts = false;
  bool _allGroups = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (identical(im, _im)) return;
    _im = im;
    _friendSub?.cancel();
    _convSub?.cancel();
    _friends = im.friends();
    _friendSub = im.onFriendsChanged.listen((v) {
      if (mounted) setState(() => _friends = v);
    });
    _convSub = im.onConversationsChanged.listen((v) {
      if (mounted) setState(() => _convs = v);
    });
    im.conversations().then((v) {
      if (mounted) setState(() => _convs = v);
    }, onError: (Object _) {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _friendSub?.cancel();
    _convSub?.cancel();
    _ctrl.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final kw = v.trim();
    if (kw.isEmpty) {
      setState(() {
        _round++;
        _kw = '';
        _hits = const [];
        _cursor = null;
        _searching = false;
        _loadingMore = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(kw));
  }

  Future<void> _search(String kw) async {
    final round = ++_round;
    setState(() {
      _kw = kw;
      _hits = const [];
      _cursor = null;
      _searching = true;
      _loadingMore = false;
      _error = null;
      _allContacts = false;
      _allGroups = false;
    });
    try {
      final r = await GuokitImUi.of(context).im.searchMessages(kw, limit: 50);
      if (!mounted || round != _round) return;
      setState(() {
        _hits = r.items;
        _cursor = r.nextCursor;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || round != _round) return;
      setState(() {
        _error = e;
        _searching = false;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _cursor;
    if (_loadingMore || cursor == null) return;
    final round = _round;
    final s = GuokitImUi.of(context).strings;
    setState(() => _loadingMore = true);
    try {
      final r = await GuokitImUi.of(context).im.searchMessages(_kw, cursor: cursor, limit: 50);
      if (!mounted || round != _round) return;
      setState(() {
        _hits = [..._hits, ...r.items];
        _cursor = r.nextCursor;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || round != _round) return;
      setState(() => _loadingMore = false);
      imTip(context, _isRateLimited(e) ? s.rateLimited : imErrorText(e, s));
    }
  }

  static bool _isRateLimited(Object e) => e is ImApiException && e.code == 'IM_RATE_LIMITED';

  bool _has(String text) => indexOfKeyword(text, _kw) >= 0;

  List<ImFriend> get _matchedFriends => [
    for (final f in _friends)
      if (_has(f.remark) || _has(f.nickname) || _has(f.userId)) f,
  ];

  List<ImConversation> get _matchedGroups => [
    for (final c in _convs)
      if (c.group != null && !c.group!.quit && _has(c.group!.name)) c,
  ];

  List<_Group> get _groups {
    final map = <int, _Group>{};
    for (final h in _hits) {
      final id = h.message.conversationId;
      if (id == null) continue;
      (map[id] ??= _Group(id, h.conversation, h.message)).hits.add(h);
    }
    return map.values.toList()..sort((a, b) => b.first.createdAt.compareTo(a.first.createdAt));
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      body: SafeArea(
        child: Column(
          children: [
            Container(
              color: cs.surface,
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(
                children: [
                  Expanded(
                    child: ImSearchField(controller: _ctrl, autofocus: true, onChanged: _onChanged),
                  ),
                  TextButton(
                    key: const Key('im-search-cancel'),
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: Text(s.cancel),
                  ),
                ],
              ),
            ),
            Expanded(child: _kw.isEmpty ? const SizedBox() : _results(context)),
          ],
        ),
      ),
    );
  }

  Widget _results(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final friends = _matchedFriends;
    final groups = _matchedGroups;
    final msgGroups = _groups;
    final noMessages = !_searching && _error == null && msgGroups.isEmpty;
    if (friends.isEmpty && groups.isEmpty && noMessages) {
      return Center(
        key: const Key('im-search-empty'),
        child: Text(s.searchNoResult, style: TextStyle(color: theme.secondaryText)),
      );
    }
    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      children: [
        if (friends.isNotEmpty)
          ImSearchBlock(
            key: const Key('im-search-contacts'),
            title: s.searchContacts,
            children: [
              for (final f in _allContacts ? friends : friends.take(_fold)) _friendRow(context, f),
              if (!_allContacts && friends.length > _fold)
                ImSearchFooter(
                  key: const Key('im-search-more-contacts'),
                  text: s.searchMore,
                  accent: true,
                  onTap: () => setState(() => _allContacts = true),
                ),
            ],
          ),
        if (groups.isNotEmpty)
          ImSearchBlock(
            key: const Key('im-search-groups'),
            title: s.searchGroups,
            children: [
              for (final c in _allGroups ? groups : groups.take(_fold)) _groupRow(context, c),
              if (!_allGroups && groups.length > _fold)
                ImSearchFooter(
                  key: const Key('im-search-more-groups'),
                  text: s.searchMore,
                  accent: true,
                  onTap: () => setState(() => _allGroups = true),
                ),
            ],
          ),
        if (!noMessages)
          ImSearchBlock(
            key: const Key('im-search-messages'),
            title: s.searchMessagesTitle,
            children: [
              if (_searching)
                const ImSearchFooter(key: Key('im-search-loading'), text: '', loading: true)
              else if (_error != null)
                ImSearchFooter(
                  key: const Key('im-search-error'),
                  text: _isRateLimited(_error!) ? s.rateLimited : s.searchFailed,
                  onTap: () => _search(_kw),
                )
              else ...[
                for (final g in msgGroups) _messageGroupRow(context, g),
                if (_cursor != null)
                  ImSearchFooter(
                    key: const Key('im-search-load-more'),
                    text: s.searchLoadMore,
                    loading: _loadingMore,
                    onTap: _loadMore,
                  ),
              ],
            ],
          ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _friendRow(BuildContext context, ImFriend f) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final name = f.remark.isNotEmpty
        ? (f.nickname.isNotEmpty ? '${f.remark}（${f.nickname}）' : f.remark)
        : (f.nickname.isNotEmpty ? f.nickname : f.userId);
    final showAccount = !_has(name) && _has(f.userId);
    return ImSearchRow(
      key: Key('im-search-friend-${f.userId}'),
      avatar: ImAvatar(
        id: f.userId,
        name: friendDisplayName(f),
        url: f.avatarUrl,
        size: theme.avatarSize,
        shape: theme.avatarShape,
      ),
      title: highlightSpan(name, _kw, theme.accent),
      subtitle: showAccount ? highlightSpan(s.accountLabel.replaceAll('{id}', f.userId), _kw, theme.accent) : null,
      onTap: () => imPush(context, ImChatPage.peer(f.userId)),
    );
  }

  Widget _groupRow(BuildContext context, ImConversation c) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final g = c.group!;
    final title = conversationTitle(c, s);
    return ImSearchRow(
      key: Key('im-search-group-${g.groupId}'),
      avatar: searchConversationAvatar(c, title, theme.avatarSize, theme),
      title: TextSpan(
        children: [
          highlightSpan(title, _kw, theme.accent),
          if (g.memberCount > 0) TextSpan(text: '（${g.memberCount}）'),
        ],
      ),
      onTap: () => imPush(context, ImChatPage.group(g.groupId)),
    );
  }

  Widget _messageGroupRow(BuildContext context, _Group g) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final c = g.conversation;
    final m = g.first;
    final gid = m.groupId;
    final fallbackId = gid != null && gid.isNotEmpty ? gid : m.from;
    final title = c != null ? conversationTitle(c, s) : (gid != null && gid.isNotEmpty ? s.groupChat : m.from);
    final avatar = c != null
        ? searchConversationAvatar(c, title, theme.avatarSize, theme)
        : ImAvatar(id: fallbackId, name: title, size: theme.avatarSize, shape: theme.avatarShape);
    final more = _cursor != null;
    final single = !more && g.hits.length == 1;
    final key = Key('im-search-conv-${g.conversationId}');
    if (single) {
      return ImSearchRow(
        key: key,
        avatar: avatar,
        title: TextSpan(text: title),
        time: formatConversationTime(m.createdAt, DateTime.now(), s),
        subtitle: highlightSpan(searchSnippet(searchSource(m, s), _kw), _kw, theme.accent),
        onTap: () => openSearchHit(context, m, c),
      );
    }
    final n = more ? '${g.hits.length}+' : '${g.hits.length}';
    return ImSearchRow(
      key: key,
      avatar: avatar,
      title: TextSpan(text: title),
      subtitle: TextSpan(text: s.searchRelated.replaceAll('{n}', n)),
      onTap: () => imPush(
        context,
        ImConversationSearchPage(
          conversationId: g.conversationId,
          conversation: c,
          title: title,
          sample: m,
          keyword: _kw,
        ),
      ),
    );
  }
}
