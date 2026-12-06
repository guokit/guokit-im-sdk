import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';

/// 隐私：加好友方式三选一（进来读 `features().addPolicy`，点了即 `setFriendAddPolicy`）、
/// 「允许通过名片添加我」开关（`addByCard` / `setFriendAddByCard`），黑名单入口带人数。
class ImPrivacyPage extends StatefulWidget {
  const ImPrivacyPage({super.key});

  @override
  State<ImPrivacyPage> createState() => _ImPrivacyPageState();
}

class _ImPrivacyPageState extends State<ImPrivacyPage> {
  int? _policy;
  bool _byCard = true;
  String? _blocked;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _load();
  }

  Future<void> _load() async {
    final im = GuokitImUi.of(context).im;
    try {
      final f = await im.features();
      if (mounted) {
        setState(() {
          _policy = f.addPolicy;
          _byCard = f.addByCard;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _policy ??= 0);
    }
    await _loadBlocked();
  }

  Future<void> _loadBlocked() async {
    try {
      final r = await GuokitImUi.of(context).im.blocks(limit: 100);
      if (mounted) setState(() => _blocked = r.hasMore ? '${r.items.length}+' : '${r.items.length}');
    } catch (_) {}
  }

  Future<void> _set(int p) async {
    final old = _policy;
    if (p == old) return;
    setState(() => _policy = p);
    try {
      await GuokitImUi.of(context).im.setFriendAddPolicy(p);
    } catch (e) {
      if (!mounted) return;
      setState(() => _policy = old);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
  }

  Future<void> _setByCard(bool v) async {
    setState(() => _byCard = v);
    try {
      await GuokitImUi.of(context).im.setFriendAddByCard(v);
    } catch (e) {
      if (!mounted) return;
      setState(() => _byCard = !v);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final policy = _policy;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(backgroundColor: cs.surface, title: Text(s.privacyTitle), centerTitle: true),
      body: ListView(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(s.addMeWhen, style: TextStyle(fontSize: 13, color: theme.secondaryText)),
        ),
        if (policy == null)
          const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
        else
          Material(
            color: cs.surface,
            child: RadioGroup<int>(
              groupValue: policy,
              onChanged: (v) {
                if (v != null) _set(v);
              },
              child: Column(children: [
                for (var i = 0; i < s.addPolicyTitles.length; i++) ...[
                  if (i > 0) Divider(height: 0.5, thickness: 0.5, indent: 16, color: theme.divider),
                  RadioListTile<int>(
                    key: Key('im-privacy-$i'),
                    value: i,
                    controlAffinity: ListTileControlAffinity.trailing,
                    activeColor: theme.accent,
                    title: Text(s.addPolicyTitles[i]),
                    subtitle: i < s.addPolicyTips.length
                        ? Text(s.addPolicyTips[i], style: TextStyle(fontSize: 13, color: theme.secondaryText))
                        : null,
                  ),
                ],
              ]),
            ),
          ),
        if (policy != null) ...[
          const SizedBox(height: 8),
          Material(
            color: cs.surface,
            child: SwitchListTile(
              key: const Key('im-privacy-by-card'),
              title: Text(s.addByCard),
              value: _byCard,
              onChanged: _setByCard,
            ),
          ),
        ],
        const SizedBox(height: 16),
        ImSection(children: [
          ImSettingTile(
            key: const Key('im-privacy-blocklist'),
            title: s.blocklist,
            value: _blocked == null ? null : s.peopleCount.replaceAll('{n}', _blocked!),
            onTap: () async {
              await imPush(context, const ImBlocklistPage());
              if (mounted) _loadBlocked();
            },
          ),
        ]),
      ]),
    );
  }
}

/// 黑名单：头像、昵称（无昵称显示「用户 userId」）、拉黑日期，「移出」即 `unblock`；滚到底翻页。
class ImBlocklistPage extends StatefulWidget {
  const ImBlocklistPage({super.key});

  @override
  State<ImBlocklistPage> createState() => _ImBlocklistPageState();
}

class _ImBlocklistPageState extends State<ImBlocklistPage> {
  static const _page = 50;

  List<ImBlockItem>? _items;
  bool _hasMore = false;
  bool _loading = false;
  final _busy = <String>{};
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 200) _fetch();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_items == null && !_loading) _fetch();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _fetch() async {
    if (_loading || (_items != null && !_hasMore)) return;
    _loading = true;
    try {
      final r = await GuokitImUi.of(context).im.blocks(offset: _items?.length ?? 0, limit: _page);
      if (!mounted) return;
      setState(() {
        _items = [...?_items, ...r.items];
        _hasMore = r.hasMore;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _items ??= const []);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    } finally {
      _loading = false;
    }
  }

  Future<void> _unblock(ImBlockItem b) async {
    setState(() => _busy.add(b.userId));
    try {
      await GuokitImUi.of(context).im.unblock(b.userId);
      if (mounted) setState(() => _items = [for (final x in _items!) if (x.userId != b.userId) x]);
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    } finally {
      if (mounted) setState(() => _busy.remove(b.userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final items = _items;
    final tip = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Text(s.blocklistTip, style: TextStyle(fontSize: 13, color: theme.secondaryText)),
    );
    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(backgroundColor: cs.surface, title: Text(s.blocklist), centerTitle: true),
      body: items == null
          ? const Center(child: CircularProgressIndicator())
          : items.isEmpty
          ? ListView(children: [
              tip,
              const SizedBox(height: 60),
              Text(s.emptyBlocklist,
                  key: const Key('im-blocklist-empty'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.secondaryText)),
            ])
          : ListView.builder(
              controller: _scroll,
              itemCount: items.length + 1,
              itemBuilder: (context, i) {
                if (i == 0) return tip;
                final b = items[i - 1];
                final name = b.nickname.isNotEmpty ? b.nickname : s.unknownUser.replaceAll('{id}', b.userId);
                return Material(
                  color: cs.surface,
                  child: Container(
                    height: 66,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
                    child: Row(children: [
                      ImAvatar(id: b.userId, name: name, url: b.avatarUrl, size: 40, shape: theme.avatarShape),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
                            Text(s.blockedAt.replaceAll('{date}', imDate(b.createdAt)),
                                style: TextStyle(fontSize: 13, color: theme.secondaryText)),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        key: Key('im-unblock-${b.userId}'),
                        onPressed: _busy.contains(b.userId) ? null : () => _unblock(b),
                        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact),
                        child: Text(s.unblock),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}
