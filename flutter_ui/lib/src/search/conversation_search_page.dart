import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/member_cache.dart';
import '../conversation_list/conversation_tile.dart';
import '../scope.dart';
import '../strings.dart';
import '../util/time_format.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';
import 'search_text.dart';

/// 某个会话的聊天记录搜索（不导出）：从全局搜索进来带着关键词立即搜，从资料页进来为空。
class ImConversationSearchPage extends StatefulWidget {
  const ImConversationSearchPage({
    super.key,
    required this.conversationId,
    this.conversation,
    required this.title,
    this.sample,
    this.keyword = '',
  });

  final int conversationId;

  /// 本地会话，没有时为 null。
  final ImConversation? conversation;

  /// 页面标题（会话名）。
  final String title;

  /// 本地没有会话时，用这条命中的消息判断是不是群。
  final ImMessage? sample;
  final String keyword;

  /// 从本地会话打开（群资料、资料卡入口）。
  factory ImConversationSearchPage.of(ImConversation c, ImUiStrings s, {Key? key}) =>
      ImConversationSearchPage(key: key, conversationId: c.id, conversation: c, title: conversationTitle(c, s));

  @override
  State<ImConversationSearchPage> createState() => _ImConversationSearchPageState();
}

class _ImConversationSearchPageState extends State<ImConversationSearchPage> {
  late final _ctrl = TextEditingController(text: widget.keyword);
  final _scroll = ScrollController();
  Timer? _debounce;
  GroupMemberCache? _members;

  String _kw = '';
  int _round = 0;
  List<ImSearchHit> _hits = const [];
  String? _cursor;
  bool _searching = false;
  bool _loadingMore = false;

  /// 翻页失败后停住，等点底部重试，不随滚动反复请求。
  bool _moreFailed = false;
  Object? _error;

  String? get _groupId {
    final g = widget.conversation?.group?.groupId ?? widget.sample?.groupId;
    return g != null && g.isNotEmpty ? g : null;
  }

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final kw = widget.keyword.trim();
    if (kw.isNotEmpty) WidgetsBinding.instance.addPostFrameCallback((_) => _search(kw));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final gid = _groupId;
    if (_members == null && gid != null) {
      _members = GroupMemberCache(GuokitImUi.of(context).im, gid)..addListener(_onMembers);
    }
  }

  void _onMembers() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _members?.removeListener(_onMembers);
    _members?.dispose();
    _scroll.dispose();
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
        _moreFailed = false;
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(kw));
  }

  void _onScroll() {
    if (_scroll.position.extentAfter < 200) _loadMore();
  }

  Future<void> _search(String kw) async {
    final round = ++_round;
    setState(() {
      _kw = kw;
      _hits = const [];
      _cursor = null;
      _searching = true;
      _loadingMore = false;
      _moreFailed = false;
      _error = null;
    });
    try {
      final r = await GuokitImUi.of(context).im.searchMessages(kw, conversationId: widget.conversationId, limit: 20);
      if (!mounted || round != _round) return;
      setState(() {
        _hits = r.items;
        _cursor = r.nextCursor;
        _searching = false;
      });
      _fillIfShort();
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
    if (_loadingMore || _moreFailed || _searching || cursor == null) return;
    final round = _round;
    final s = GuokitImUi.of(context).strings;
    setState(() => _loadingMore = true);
    try {
      final r = await GuokitImUi.of(
        context,
      ).im.searchMessages(_kw, conversationId: widget.conversationId, cursor: cursor, limit: 20);
      if (!mounted || round != _round) return;
      setState(() {
        _hits = [..._hits, ...r.items];
        _cursor = r.nextCursor;
        _loadingMore = false;
      });
      _fillIfShort();
    } catch (e) {
      if (!mounted || round != _round) return;
      setState(() {
        _loadingMore = false;
        _moreFailed = true;
      });
      imTip(context, _isRateLimited(e) ? s.rateLimited : imErrorText(e, s));
    }
  }

  /// 一页不够撑满屏幕时滚不动，接着拉。
  void _fillIfShort() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients && _scroll.position.extentAfter < 200) _loadMore();
    });
  }

  static bool _isRateLimited(Object e) => e is ImApiException && e.code == 'IM_RATE_LIMITED';

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(title: Text(widget.title), centerTitle: true, backgroundColor: cs.surface),
      body: Column(
        children: [
          Container(
            color: cs.surface,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: ImSearchField(controller: _ctrl, autofocus: widget.keyword.isEmpty, onChanged: _onChanged),
          ),
          Expanded(child: _kw.isEmpty ? const SizedBox() : _results(context, s)),
        ],
      ),
    );
  }

  Widget _results(BuildContext context, ImUiStrings s) {
    final theme = GuokitImUi.themeOf(context);
    if (_searching) {
      return const Center(child: CircularProgressIndicator(key: Key('im-search-loading')));
    }
    final err = _error;
    if (err != null) {
      return Center(
        child: TextButton(
          key: const Key('im-search-error'),
          onPressed: () => _search(_kw),
          child: Text(_isRateLimited(err) ? s.rateLimited : s.searchFailed),
        ),
      );
    }
    if (_hits.isEmpty) {
      return Center(
        key: const Key('im-search-empty'),
        child: Text(s.searchNoResult, style: TextStyle(color: theme.secondaryText)),
      );
    }
    return ListView(
      controller: _scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 8),
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: Column(children: [for (final h in _hits) _row(context, h)]),
        ),
        ImSearchFooter(
          key: const Key('im-search-footer'),
          text: _cursor == null ? s.searchNoMore : (_moreFailed ? s.searchFailed : ''),
          loading: _cursor != null && !_moreFailed,
          accent: _moreFailed,
          onTap: _moreFailed
              ? () {
                  setState(() => _moreFailed = false);
                  _loadMore();
                }
              : null,
        ),
      ],
    );
  }

  Widget _row(BuildContext context, ImSearchHit h) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final m = h.message;
    final conv = h.conversation ?? widget.conversation;
    final members = _members;
    String name;
    String url = '';
    if (m.isSelf) {
      // 与聊天页一致：本人用宿主传的昵称与头像。
      final scope = GuokitImUi.of(context);
      name = scope.myNickname.isNotEmpty ? scope.myNickname : (members?.nameOf(m.from) ?? s.you);
      url = scope.myAvatarUrl;
    } else if (members != null) {
      name = members.nameOf(m.from);
      url = members[m.from]?.avatarUrl ?? '';
    } else {
      name = conv != null ? conversationTitle(conv, s) : m.from;
      url = conv?.peer.avatarUrl ?? '';
    }
    return ImSearchRow(
      key: Key('im-search-hit-${m.id}'),
      avatar: ImAvatar(id: m.from, name: name, url: url, size: theme.avatarSize, shape: theme.avatarShape),
      title: TextSpan(text: name),
      time: formatConversationTime(m.createdAt, DateTime.now(), s),
      subtitle: highlightSpan(searchSnippet(searchSource(m, s), _kw, lead: 20), _kw, theme.accent),
      subtitleLines: 2,
      smallTitle: true,
      onTap: () => openSearchHit(context, m, conv),
    );
  }
}
