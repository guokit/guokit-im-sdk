import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';
import 'user_card_page.dart';

/// 添加朋友：按完整账号或搜索号精确查人（[GuokitIm.searchUser]），命中显示一张卡，点「查看」进资料卡。
class ImAddFriendPage extends StatefulWidget {
  const ImAddFriendPage({super.key});

  @override
  State<ImAddFriendPage> createState() => _ImAddFriendPageState();
}

class _ImAddFriendPageState extends State<ImAddFriendPage> {
  final _q = TextEditingController();
  bool _busy = false;
  bool _searched = false;
  String _searchedQ = '';
  ImUserSearchResult? _result;
  String? _error;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty || _busy) return;
    final s = GuokitImUi.of(context).strings;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await GuokitImUi.of(context).im.searchUser(q);
      if (!mounted) return;
      setState(() {
        _result = r;
        _searched = true;
        _searchedQ = q;
      });
    } on ImApiException catch (e) {
      if (mounted) setState(() => _error = e.code == 'IM_RATE_LIMITED' ? s.rateLimited : imErrorText(e, s));
    } catch (e) {
      if (mounted) setState(() => _error = imErrorText(e, s));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final r = _result;
    final small = TextStyle(fontSize: 13, color: theme.secondaryText);

    Widget? body;
    if (_error != null) {
      body = Text(_error!, key: const Key('im-add-error'), style: small.copyWith(color: theme.danger));
    } else if (_searched && r == null) {
      body = Padding(
        padding: const EdgeInsets.only(top: 48),
        child: Column(children: [
          Text(s.userNotFound, key: const Key('im-add-not-found'), style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 6),
          Text(s.userNotFoundTip, style: small),
        ]),
      );
    } else if (r != null && r.isSelf) {
      body = Padding(
        padding: const EdgeInsets.only(top: 48),
        child: Text(s.searchSelf, key: const Key('im-add-self'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
      );
    } else if (r != null) {
      final name = r.nickname.isNotEmpty ? r.nickname : r.userId;
      final sub = (r.matchedBy == 'search_key' ? s.matchedBySearchKey : s.matchedByUserId).replaceAll('{q}', _searchedQ);
      body = Container(
        key: const Key('im-add-card'),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          ImAvatar(id: r.userId, name: name, url: r.avatarUrl, size: 56, shape: theme.avatarShape),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: small.copyWith(fontSize: 14)),
            ]),
          ),
          FilledButton.tonal(
            key: const Key('im-add-view'),
            onPressed: () => openUserCard(context, r.userId, nickname: r.nickname, avatarUrl: r.avatarUrl),
            style: FilledButton.styleFrom(
              foregroundColor: theme.accent,
              backgroundColor: theme.accent.withValues(alpha: 0.1),
              visualDensity: VisualDensity.compact,
            ),
            child: Text(s.view),
          ),
        ]),
      );
    }

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(backgroundColor: cs.surface, title: Text(s.addFriend), centerTitle: true),
      body: ListView(children: [
        Container(
          color: cs.surface,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(
              child: TextField(
                key: const Key('im-add-input'),
                controller: _q,
                autofocus: true,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: s.addFriendHint,
                  prefixIcon: const Icon(Icons.search, size: 20),
                  filled: true,
                  fillColor: cs.surfaceContainerLow,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              key: const Key('im-add-search'),
              onPressed: _busy ? null : _search,
              style: FilledButton.styleFrom(backgroundColor: theme.accent),
              child: Text(s.search),
            ),
          ]),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: Text(s.addFriendTip, style: small)),
        if (_busy) const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator())),
        if (!_busy && body != null) Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: body),
      ]),
    );
  }
}
