import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/page_kit.dart';
import 'friend_groups_page.dart';

/// 备注与分组：备注 ≤32 字（清空显示昵称），分组多选，可新建、进分组管理。「完成」调 `setFriend`。
class ImFriendSettingsPage extends StatefulWidget {
  const ImFriendSettingsPage({super.key, required this.friend});

  final ImFriend friend;

  @override
  State<ImFriendSettingsPage> createState() => _ImFriendSettingsPageState();
}

class _ImFriendSettingsPageState extends State<ImFriendSettingsPage> {
  late final _remark = TextEditingController(text: widget.friend.remark);
  late Set<int> _picked = {...widget.friend.groupIds};
  List<ImFriendGroup>? _groups;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _remark.addListener(() => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_groups == null) _load();
  }

  Future<void> _load() async {
    try {
      final g = await GuokitImUi.of(context).im.friendGroups();
      if (!mounted) return;
      setState(() {
        _groups = g;
        // 好友项里可能残留已删分组的 id。
        _picked = _picked.where((id) => g.any((x) => x.id == id)).toSet();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _groups ??= const []);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
  }

  @override
  void dispose() {
    _remark.dispose();
    super.dispose();
  }

  Future<void> _newGroup() async {
    final s = GuokitImUi.of(context).strings;
    final name = await imPrompt(context, title: s.newFriendGroup, hint: s.friendGroupName, maxLength: 20);
    if (name == null || name.isEmpty || !mounted) return;
    try {
      final g = await GuokitImUi.of(context).im.createFriendGroup(name);
      if (!mounted) return;
      setState(() {
        _groups = [...?_groups, g];
        _picked.add(g.id);
      });
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, s));
    }
  }

  Future<void> _save() async {
    final scope = GuokitImUi.of(context);
    final f = widget.friend;
    final remark = _remark.text.trim();
    final before = f.groupIds.toSet();
    final groupsChanged = before.length != _picked.length || !before.containsAll(_picked);
    if (remark == f.remark && !groupsChanged) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _busy = true);
    try {
      final order = [for (final g in _groups ?? const <ImFriendGroup>[]) if (_picked.contains(g.id)) g.id];
      await scope.im.setFriend(
        f.userId,
        remark: remark == f.remark ? null : remark,
        groupIds: groupsChanged ? order : null,
      );
      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      imTip(context, imErrorText(e, scope.strings));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final f = widget.friend;
    final label = TextStyle(fontSize: 14, color: theme.secondaryText);
    final groups = _groups;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(
        backgroundColor: cs.surface,
        title: Text(s.remarkAndGroups),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              key: const Key('im-settings-done'),
              onPressed: _busy || groups == null ? null : _save,
              style: FilledButton.styleFrom(backgroundColor: theme.accent, visualDensity: VisualDensity.compact),
              child: Text(s.done),
            ),
          ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(s.remark, style: label),
        const SizedBox(height: 8),
        TextField(
          key: const Key('im-settings-remark'),
          controller: _remark,
          maxLength: 32,
          decoration: InputDecoration(
            counterText: '',
            filled: true,
            fillColor: cs.surface,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            suffixIcon: _remark.text.isEmpty
                ? null
                : IconButton(tooltip: s.clearRemark, icon: const Icon(Icons.cancel, size: 20), onPressed: _remark.clear),
          ),
        ),
        const SizedBox(height: 6),
        Text(s.remarkTip.replaceAll('{name}', f.nickname.isNotEmpty ? f.nickname : f.userId),
            style: label.copyWith(fontSize: 12)),
        const SizedBox(height: 24),
        Row(children: [
          Expanded(child: Text(s.friendGroupsMulti, style: label)),
          GestureDetector(
            key: const Key('im-settings-manage'),
            onTap: () async {
              await imPush(context, const ImFriendGroupsPage());
              if (mounted) _load();
            },
            child: Text(s.manageFriendGroups, style: TextStyle(fontSize: 14, color: theme.accent)),
          ),
        ]),
        const SizedBox(height: 10),
        if (groups == null)
          const Center(child: CircularProgressIndicator())
        else
          Wrap(spacing: 10, runSpacing: 10, children: [
            for (final g in groups)
              FilterChip(
                key: Key('im-settings-group-${g.id}'),
                label: Text(g.name),
                selected: _picked.contains(g.id),
                selectedColor: theme.accent.withValues(alpha: 0.12),
                checkmarkColor: theme.accent,
                shape: StadiumBorder(side: BorderSide(color: _picked.contains(g.id) ? theme.accent : theme.divider)),
                onSelected: (v) => setState(() => v ? _picked.add(g.id) : _picked.remove(g.id)),
              ),
            ActionChip(
              key: const Key('im-settings-new-group'),
              avatar: const Icon(Icons.add, size: 18),
              label: Text(s.newFriendGroup),
              shape: StadiumBorder(side: BorderSide(color: theme.divider)),
              onPressed: _newGroup,
            ),
          ]),
      ]),
    );
  }
}
