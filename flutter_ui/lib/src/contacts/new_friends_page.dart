import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';
import 'add_friend_page.dart';
import 'user_card_page.dart';

/// 新的朋友：「收到的 / 发出的」两个 tab，滚到底翻页；收到的待处理给「拒绝 / 同意」。
class ImNewFriendsPage extends StatelessWidget {
  const ImNewFriendsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(s.newFriends),
          centerTitle: true,
          actions: [
            IconButton(
              tooltip: s.addFriend,
              icon: const Icon(Icons.person_add_alt_outlined),
              onPressed: () => imPush(context, const ImAddFriendPage()),
            ),
          ],
          bottom: TabBar(
            labelColor: theme.accent,
            indicatorColor: theme.accent,
            indicatorSize: TabBarIndicatorSize.tab,
            tabs: [Tab(text: s.requestsIn), Tab(text: s.requestsOut)],
          ),
        ),
        body: const TabBarView(children: [_RequestList(box: 'in'), _RequestList(box: 'out')]),
      ),
    );
  }
}

class _RequestList extends StatefulWidget {
  const _RequestList({required this.box});

  final String box;

  @override
  State<_RequestList> createState() => _RequestListState();
}

class _RequestListState extends State<_RequestList> with AutomaticKeepAliveClientMixin {
  GuokitIm? _im;
  List<ImFriendRequest>? _items;
  String? _cursor;
  bool _loading = false;
  final _busy = <int>{};
  StreamSubscription<ImFriendRequest>? _sub;
  final _scroll = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 200) _more();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (im == _im) return;
    _im = im;
    _sub?.cancel();
    if (widget.box == 'in') _sub = im.onFriendRequest.listen((_) => _reload());
    _reload();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _cursor = null;
    await _fetch(reset: true);
  }

  Future<void> _more() async {
    if (_cursor == null || _loading) return;
    await _fetch(reset: false);
  }

  Future<void> _fetch({required bool reset}) async {
    _loading = true;
    try {
      final r = await _im!.friendRequests(box: widget.box, cursor: reset ? null : _cursor);
      if (!mounted) return;
      setState(() {
        _items = reset ? r.items : [...?_items, ...r.items];
        _cursor = r.nextCursor;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _items ??= const []);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    } finally {
      _loading = false;
    }
  }

  Future<void> _handle(ImFriendRequest r, bool accept) async {
    setState(() => _busy.add(r.requestId));
    try {
      if (accept) {
        await _im!.acceptFriend(r.requestId);
      } else {
        await _im!.rejectFriend(r.requestId);
      }
      if (!mounted) return;
      setState(() {
        _items = [
          for (final x in _items!)
            x.requestId == r.requestId
                ? ImFriendRequest(
                    requestId: x.requestId,
                    userId: x.userId,
                    nickname: x.nickname,
                    avatarUrl: x.avatarUrl,
                    message: x.message,
                    status: accept ? 'accepted' : 'rejected',
                    createdAt: x.createdAt,
                    updatedAt: DateTime.now().toUtc(),
                    source: x.source,
                    referrer: x.referrer,
                  )
                : x,
        ];
      });
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    } finally {
      if (mounted) setState(() => _busy.remove(r.requestId));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final items = _items;
    if (items == null) return const Center(child: CircularProgressIndicator());
    final tip = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Text(s.requestsTip, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: theme.secondaryText)),
    );
    if (items.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 80),
        Text(s.emptyRequests, textAlign: TextAlign.center, style: TextStyle(color: theme.secondaryText)),
        tip,
      ]);
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: items.length + 1,
        itemBuilder: (context, i) => i == items.length ? tip : _row(items[i]),
      ),
    );
  }

  Widget _row(ImFriendRequest r) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final name = r.nickname.isNotEmpty ? r.nickname : r.userId;
    final busy = _busy.contains(r.requestId);
    final referrer = widget.box == 'in' ? r.referrer : null;
    final small = TextStyle(fontSize: 13, color: theme.secondaryText);
    Widget trailing;
    if (r.status == 'pending' && widget.box == 'in') {
      trailing = Row(mainAxisSize: MainAxisSize.min, children: [
        OutlinedButton(
          key: Key('im-request-reject-${r.requestId}'),
          onPressed: busy ? null : () => _handle(r, false),
          style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
          child: Text(s.reject),
        ),
        const SizedBox(width: 8),
        FilledButton(
          key: Key('im-request-accept-${r.requestId}'),
          onPressed: busy ? null : () => _handle(r, true),
          style: FilledButton.styleFrom(backgroundColor: theme.accent, visualDensity: VisualDensity.compact),
          child: Text(s.accept),
        ),
      ]);
    } else {
      final label = switch (r.status) {
        'pending' => s.requestPending,
        'accepted' => s.requestAccepted,
        'rejected' => s.requestRejected,
        _ => s.requestExpired,
      };
      trailing = Text(label, style: TextStyle(fontSize: 14, color: theme.secondaryText));
    }
    return InkWell(
      onTap: () => openUserCard(context, r.userId, nickname: r.nickname, avatarUrl: r.avatarUrl),
      child: Container(
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
        child: Row(children: [
          ImAvatar(id: r.userId, name: name, url: r.avatarUrl, size: 44, shape: theme.avatarShape),
          const SizedBox(width: 12),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
              if (referrer != null) ...[
                const SizedBox(height: 4),
                Text(
                  s.viaCard.replaceAll('{name}', referrer.nickname.isNotEmpty ? referrer.nickname : referrer.userId),
                  key: Key('im-request-via-${r.requestId}'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: small,
                ),
              ],
              if (r.message.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(r.message, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
              ],
            ]),
          ),
          const SizedBox(width: 8),
          trailing,
        ]),
      ),
    );
  }
}
