import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/member_cache.dart';
import '../contacts/user_card_page.dart';
import '../scope.dart';
import '../strings.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';

/// 角色标签：2 群主、1 管理员、0 成员。
String groupRoleName(int role, ImUiStrings s) => switch (role) {
  2 => s.roleOwner,
  1 => s.roleAdmin,
  _ => s.roleMember,
};

/// 剩余时长：不足 1 小时按分钟、不足 1 天按小时、再长按天，都向上取整。
String remainingText(Duration d, ImUiStrings s) {
  final m = (d.inSeconds / 60).ceil();
  if (m < 60) return s.durationMinutes.replaceAll('{n}', '${m < 1 ? 1 : m}');
  final h = (m / 60).ceil();
  if (h < 24) return s.durationHours.replaceAll('{n}', '$h');
  return s.durationDays.replaceAll('{n}', '${(h / 24).ceil()}');
}

/// 群成员：本地搜索已加载的成员（最多 500）、角色与禁言标签；点成员弹操作表。
class ImGroupMembersPage extends StatefulWidget {
  const ImGroupMembersPage({super.key, required this.groupId, this.now});

  final String groupId;

  /// 测试用：固定「现在」。
  final DateTime Function()? now;

  @override
  State<ImGroupMembersPage> createState() => _ImGroupMembersPageState();
}

class _ImGroupMembersPageState extends State<ImGroupMembersPage> {
  GuokitIm? _im;
  GroupMemberCache? _members;
  ImGroup? _group;
  String _query = '';
  StreamSubscription<ImGroupChange>? _sub;

  DateTime _now() => (widget.now ?? DateTime.now)().toUtc();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (im == _im) return;
    _im = im;
    _members?.dispose();
    _members = GroupMemberCache(im, widget.groupId)..addListener(_rebuild);
    _sub?.cancel();
    _sub = im.onGroupChanged.listen((c) {
      if (c.groupId.toLowerCase() == widget.groupId.toLowerCase()) _loadGroup();
    });
    _loadGroup();
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _loadGroup() async {
    try {
      final g = await _im!.group(widget.groupId);
      if (mounted) setState(() => _group = g);
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    _members?.dispose();
    super.dispose();
  }

  bool _muted(ImGroupMember m) => m.muteUntil != null && m.muteUntil!.isAfter(_now());

  Future<void> _actions(ImGroupMember m) async {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final theme = GuokitImUi.themeOf(context);
    final me = _im!.currentUserId;
    if (m.userId == me) return;
    final myRole = _group?.role ?? 0;
    final isOwner = myRole == 2;
    // 群主管所有人；管理员只管普通成员。
    final canManage = isOwner || (myRole == 1 && m.role == 0);
    final muted = _muted(m);
    final name = m.nickname.isNotEmpty ? m.nickname : m.userId;
    final danger = Theme.of(context).colorScheme.error;

    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Row(children: [
              ImAvatar(id: m.userId, name: name, url: m.avatarUrl, size: 44, shape: theme.avatarShape),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(
                    s.joinedAt.replaceAll('{role}', groupRoleName(m.role, s)).replaceAll('{date}', imDate(m.joinedAt)),
                    style: TextStyle(fontSize: 13, color: theme.secondaryText),
                  ),
                ]),
              ),
              TextButton(
                key: const Key('im-member-profile'),
                onPressed: () => Navigator.pop(ctx, 'profile'),
                child: Text(s.viewProfile, style: TextStyle(color: theme.accent)),
              ),
            ]),
          ),
          if (isOwner) ...[
            const Divider(height: 1),
            ListTile(
              key: const Key('im-member-admin'),
              title: Text(m.role == 1 ? s.unsetAdmin : s.setAdmin, textAlign: TextAlign.center),
              onTap: () => Navigator.pop(ctx, 'admin'),
            ),
          ],
          if (canManage) ...[
            const Divider(height: 1),
            if (muted)
              ListTile(
                key: const Key('im-member-unmute'),
                title: Text(s.unmuteMember, textAlign: TextAlign.center),
                onTap: () => Navigator.pop(ctx, 'unmute'),
              )
            else
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(s.muteMember, style: TextStyle(fontSize: 13, color: theme.secondaryText)),
                  const SizedBox(height: 10),
                  GridView.count(
                    crossAxisCount: 3,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 3.2,
                    children: [
                      for (final e in s.muteDurations.entries)
                        OutlinedButton(
                          key: Key('im-member-mute-${e.key}'),
                          onPressed: () => Navigator.pop(ctx, 'mute:${e.key}'),
                          child: Text(e.value),
                        ),
                    ],
                  ),
                ]),
              ),
            const Divider(height: 1),
            ListTile(
              key: const Key('im-member-kick'),
              title: Text(s.kickMember, textAlign: TextAlign.center, style: TextStyle(color: danger)),
              onTap: () => Navigator.pop(ctx, 'kick'),
            ),
          ],
          if (isOwner) ...[
            const Divider(height: 1),
            ListTile(
              key: const Key('im-member-transfer'),
              title: Text(s.transferTo, textAlign: TextAlign.center),
              onTap: () => Navigator.pop(ctx, 'transfer'),
            ),
          ],
          Container(height: 8, color: Theme.of(ctx).colorScheme.surfaceContainerLow),
          ListTile(title: Text(s.cancel, textAlign: TextAlign.center), onTap: () => Navigator.pop(ctx)),
        ]),
      ),
    );
    if (!mounted || choice == null) return;
    final im = _im!;
    final g = widget.groupId;
    switch (choice) {
      case 'profile':
        openUserCard(context, m.userId, nickname: m.nickname, avatarUrl: m.avatarUrl);
      case 'admin':
        await _run(() => im.setGroupMember(g, m.userId, role: m.role == 1 ? 0 : 1));
      case 'unmute':
        await _run(() => im.setGroupMember(g, m.userId, muteMinutes: 0));
      case 'kick':
        if (await imConfirm(context, content: s.kickConfirm.replaceAll('{name}', name), ok: s.kickMember, danger: true)) {
          await _run(() => im.removeGroupMember(g, m.userId));
        }
      case 'transfer':
        if (await imConfirm(context, content: s.transferConfirm.replaceAll('{name}', name), danger: true)) {
          await _run(() => im.transferGroup(g, m.userId));
        }
      default:
        if (choice.startsWith('mute:')) {
          final minutes = int.parse(choice.substring(5)) ~/ 60;
          await _run(() => im.setGroupMember(g, m.userId, muteMinutes: minutes));
        }
    }
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
    }
    // 群变动推送会触发重拉；禁言没有群提示消息，这里补一次。
    await _members?.reload();
    await _loadGroup();
  }

  Widget _tag(String text, Color fg, Color bg) => Container(
    margin: const EdgeInsets.only(left: 8),
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
    child: Text(text, style: TextStyle(fontSize: 11, color: fg)),
  );

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final all = _members?.members ?? const <ImGroupMember>[];
    final q = _query.trim().toLowerCase();
    final list = [
      for (final m in all)
        if (q.isEmpty || m.nickname.toLowerCase().contains(q) || m.userId.toLowerCase().contains(q)) m,
    ];
    final count = _group?.memberCount ?? all.length;
    return Scaffold(
      appBar: AppBar(title: Text(count > 0 ? '${s.groupMembersTitle}（$count）' : s.groupMembersTitle), centerTitle: true),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            key: const Key('im-members-search'),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              isDense: true,
              hintText: s.searchMembers,
              prefixIcon: const Icon(Icons.search, size: 20),
              filled: true,
              fillColor: cs.surfaceContainerLow,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: list.length,
            itemBuilder: (context, i) {
              final m = list[i];
              final name = m.nickname.isNotEmpty ? m.nickname : m.userId;
              return InkWell(
                key: Key('im-member-${m.userId}'),
                onTap: () => _actions(m),
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Row(children: [
                    ImAvatar(id: m.userId, name: name, url: m.avatarUrl, size: 40, shape: theme.avatarShape),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        height: 60,
                        padding: const EdgeInsets.only(right: 16),
                        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
                        child: Row(children: [
                          Flexible(
                            child: Text(name,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
                          ),
                          if (m.role == 2) _tag(s.roleOwner, const Color(0xFF92400E), const Color(0xFFFEF3C7)),
                          if (m.role == 1) _tag(s.roleAdmin, const Color(0xFF1E40AF), const Color(0xFFDBEAFE)),
                          if (_muted(m))
                            _tag(
                              s.mutedRemaining.replaceAll('{time}', remainingText(m.muteUntil!.difference(_now()), s)),
                              theme.danger,
                              theme.danger.withValues(alpha: 0.08),
                            ),
                        ]),
                      ),
                    ),
                  ]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}
