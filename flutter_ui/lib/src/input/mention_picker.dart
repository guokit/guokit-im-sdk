import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/avatar.dart';
import 'mention.dart';

/// 选要 @ 的群成员。可按昵称搜；[canAtAll] 时顶部有「所有人」。返回 null 表示取消。
Future<ImMention?> showMentionPicker(
  BuildContext context, {
  required List<ImGroupMember> members,
  required bool canAtAll,
  required String? me,
}) {
  final page = carryImUi(context, _MentionPicker(members: members, canAtAll: canAtAll, me: me));
  return showModalBottomSheet<ImMention>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => FractionallySizedBox(heightFactor: 0.7, child: page),
  );
}

class _MentionPicker extends StatefulWidget {
  const _MentionPicker({required this.members, required this.canAtAll, required this.me});

  final List<ImGroupMember> members;
  final bool canAtAll;
  final String? me;

  @override
  State<_MentionPicker> createState() => _MentionPickerState();
}

class _MentionPickerState extends State<_MentionPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final theme = GuokitImUi.themeOf(context);
    final q = _q.trim().toLowerCase();
    final list = widget.members
        .where((m) => m.userId != widget.me)
        .where((m) => q.isEmpty || m.nickname.toLowerCase().contains(q) || m.userId.toLowerCase().contains(q))
        .toList();

    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Text(s.mentionTitle, style: Theme.of(context).textTheme.titleMedium),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: TextField(
          key: const Key('im-mention-search'),
          onChanged: (v) => setState(() => _q = v),
          decoration: InputDecoration(
            isDense: true,
            prefixIcon: const Icon(Icons.search),
            hintText: s.search,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Expanded(
        child: ListView(children: [
          if (widget.canAtAll && q.isEmpty)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: theme.accent,
                child: Icon(Icons.groups, color: Theme.of(context).colorScheme.onPrimary),
              ),
              title: Text(s.atAll),
              onTap: () => Navigator.pop(context, ImMention('@all', s.atAll)),
            ),
          for (final m in list)
            ListTile(
              leading: ImAvatar(id: m.userId, name: m.nickname, url: m.avatarUrl, size: 40),
              title: Text(m.nickname.isEmpty ? m.userId : m.nickname),
              onTap: () => Navigator.pop(context, ImMention(m.userId, m.nickname.isEmpty ? m.userId : m.nickname)),
            ),
        ]),
      ),
    ]);
  }
}
