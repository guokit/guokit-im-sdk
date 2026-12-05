import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/page_kit.dart';

/// 分组管理：重命名、删除（不删人）、新建、拖右侧把手排序。
///
/// 服务端没有批量重排，松手后对位置变了的分组逐个 `updateFriendGroup(sort:)`，sort 取新下标。
class ImFriendGroupsPage extends StatefulWidget {
  const ImFriendGroupsPage({super.key});

  @override
  State<ImFriendGroupsPage> createState() => _ImFriendGroupsPageState();
}

class _ImFriendGroupsPageState extends State<ImFriendGroupsPage> {
  List<ImFriendGroup>? _groups;
  Map<int, int> _counts = const {};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_groups == null) _load();
  }

  GuokitIm get _im => GuokitImUi.of(context).im;

  Future<void> _load() async {
    try {
      final g = await _im.friendGroups();
      final counts = <int, int>{};
      for (final f in _im.friends()) {
        for (final id in f.groupIds) {
          counts[id] = (counts[id] ?? 0) + 1;
        }
      }
      if (mounted) {
        setState(() {
          _groups = [...g]..sort((a, b) => a.sort != b.sort ? a.sort.compareTo(b.sort) : a.id.compareTo(b.id));
          _counts = counts;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _groups ??= const []);
      imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
  }

  Future<void> _guard(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
    if (mounted) await _load();
  }

  Future<void> _create() async {
    final s = GuokitImUi.of(context).strings;
    final name = await imPrompt(context, title: s.newFriendGroup, hint: s.friendGroupName, maxLength: 20);
    if (name == null || name.isEmpty || !mounted) return;
    await _guard(() => _im.createFriendGroup(name));
  }

  Future<void> _rename(ImFriendGroup g) async {
    final s = GuokitImUi.of(context).strings;
    final name = await imPrompt(context, title: s.rename, initial: g.name, hint: s.friendGroupName, maxLength: 20);
    if (name == null || name.isEmpty || name == g.name || !mounted) return;
    await _guard(() => _im.updateFriendGroup(g.id, name: name));
  }

  Future<void> _delete(ImFriendGroup g) async {
    final s = GuokitImUi.of(context).strings;
    final ok = await imConfirm(
      context,
      content: s.deleteFriendGroupConfirm.replaceAll('{name}', g.name),
      ok: s.deleteFriendGroup,
      danger: true,
    );
    if (!ok || !mounted) return;
    await _guard(() => _im.deleteFriendGroup(g.id));
  }

  Future<void> _reorder(int from, int to) async {
    final list = [..._groups!];
    list.insert(to, list.removeAt(from));
    setState(() => _groups = list);
    await _guard(() async {
      for (var i = 0; i < list.length; i++) {
        if (list[i].sort != i) await _im.updateFriendGroup(list[i].id, sort: i);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final groups = _groups;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(
        backgroundColor: cs.surface,
        title: Text(s.friendGroupsTitle),
        centerTitle: true,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              style: FilledButton.styleFrom(backgroundColor: theme.accent, visualDensity: VisualDensity.compact),
              child: Text(s.done),
            ),
          ),
        ],
      ),
      body: groups == null
          ? const Center(child: CircularProgressIndicator())
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(s.friendGroupsTip, style: TextStyle(fontSize: 12, color: theme.secondaryText)),
              ),
              Flexible(
                child: Container(
                  color: cs.surface,
                  child: ReorderableListView(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    onReorderItem: _reorder,
                    footer: InkWell(
                      key: const Key('im-groups-new'),
                      onTap: _create,
                      child: SizedBox(
                        height: 56,
                        child: Row(children: [
                          const SizedBox(width: 16),
                          Icon(Icons.add, color: theme.accent),
                          const SizedBox(width: 12),
                          Text(s.newFriendGroup, style: TextStyle(fontSize: 16, color: theme.accent)),
                        ]),
                      ),
                    ),
                    children: [
                      for (var i = 0; i < groups.length; i++)
                        Container(
                          key: ValueKey(groups[i].id),
                          height: 57,
                          decoration: BoxDecoration(
                            color: cs.surface,
                            border: Border(bottom: BorderSide(color: theme.divider, width: 0.5)),
                          ),
                          child: Row(children: [
                            IconButton(
                              tooltip: '${s.deleteFriendGroup} ${groups[i].name}',
                              icon: Icon(Icons.remove_circle, color: theme.danger),
                              onPressed: () => _delete(groups[i]),
                            ),
                            Expanded(child: Text(groups[i].name, style: const TextStyle(fontSize: 16))),
                            Text(s.peopleCount.replaceAll('{n}', '${_counts[groups[i].id] ?? 0}'),
                                style: TextStyle(fontSize: 14, color: theme.secondaryText)),
                            IconButton(
                              tooltip: '${s.rename} ${groups[i].name}',
                              icon: Icon(Icons.edit_outlined, size: 20, color: theme.secondaryText),
                              onPressed: () => _rename(groups[i]),
                            ),
                            ReorderableDragStartListener(
                              index: i,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(4, 12, 16, 12),
                                child: Icon(Icons.drag_handle,
                                    color: theme.secondaryText,
                                    semanticLabel: '${s.dragToSort} ${groups[i].name}'),
                              ),
                            ),
                          ]),
                        ),
                    ],
                  ),
                ),
              ),
            ]),
    );
  }
}
