import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/member_cache.dart';
import '../contacts/user_card_page.dart';
import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/group_avatar.dart';
import '../widgets/page_kit.dart';
import '../search/conversation_search_page.dart';
import 'group_members_page.dart';
import 'group_notice_page.dart';
import 'select_friends_page.dart';

/// 群资料：九宫格头像、群名、群号与人数、成员格、群名与公告、免打扰与置顶、群管理、清空记录、退群 / 解散。
///
/// 群资料与成员不缓存，进来拉一次，收到本群的 `onGroupChanged` 再拉。
class ImGroupInfoPage extends StatefulWidget {
  const ImGroupInfoPage({super.key, required this.groupId});

  final String groupId;

  @override
  State<ImGroupInfoPage> createState() => _ImGroupInfoPageState();
}

class _ImGroupInfoPageState extends State<ImGroupInfoPage> {
  /// 成员格最多 10 格（两行各 5 格），「邀请 / 移出」占在最后。
  static const _cells = 10;

  GuokitIm? _im;
  ImGroup? _group;
  Object? _error;
  ImConversation? _conv;
  GroupMemberCache? _members;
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
    _members?.dispose();
    _members = GroupMemberCache(im, widget.groupId)..addListener(_rebuild);
    _subs
      ..clear()
      ..add(
        im.onGroupChanged.listen((c) {
          if (_same(c.groupId)) _load();
        }),
      )
      ..add(
        im.onConversationsChanged.listen((list) {
          for (final c in list) {
            if (c.group != null && _same(c.group!.groupId)) {
              setState(() => _conv = c);
              return;
            }
          }
        }),
      );
    _load();
    _loadConv();
  }

  bool _same(String id) => id.toLowerCase() == widget.groupId.toLowerCase();

  void _rebuild() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final g = await _im!.group(widget.groupId);
      if (mounted) setState(() => _group = g);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _loadConv() async {
    try {
      final c = await _im!.conversationWithGroup(widget.groupId);
      if (mounted && c != null) setState(() => _conv = c);
    } catch (_) {}
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _members?.dispose();
    super.dispose();
  }

  Future<bool> _run(Future<void> Function() f) async {
    try {
      await f();
      return true;
    } catch (e) {
      if (mounted) imTip(context, imErrorText(e, GuokitImUi.of(context).strings));
      return false;
    }
  }

  Future<void> _rename() async {
    final s = GuokitImUi.of(context).strings;
    final g = _group!;
    final name = await imPrompt(context, title: s.groupNameLabel, initial: g.name, maxLength: 64);
    if (name == null || name.isEmpty || name == g.name || !mounted) return;
    await _run(() => _im!.updateGroup(g.groupId, name: name));
  }

  void _openMembers() => imPush(context, ImGroupMembersPage(groupId: widget.groupId));

  Future<void> _invite() async {
    final existing = {for (final m in _members?.members ?? const <ImGroupMember>[]) m.userId.toLowerCase()};
    await imPush<bool>(context, ImSelectFriendsPage.invite(groupId: widget.groupId, existing: existing));
  }

  Future<void> _clear() async {
    final s = GuokitImUi.of(context).strings;
    final conv = _conv;
    if (conv == null) return;
    if (!await imConfirm(context, content: s.clearHistoryConfirm, ok: s.clearHistory, danger: true)) return;
    await _run(() => _im!.clearConversation(conv.id));
  }

  Future<void> _quit() async {
    final s = GuokitImUi.of(context).strings;
    final g = _group!;
    if (g.role == 2) {
      imTip(context, s.ownerQuitTip);
      return;
    }
    if (!await imConfirm(context, title: s.quitGroup, content: s.quitGroupConfirm, ok: s.quitGroup, danger: true)) {
      return;
    }
    if (await _run(() => _im!.quitGroup(g.groupId)) && mounted) Navigator.of(context).maybePop();
  }

  Future<void> _dismiss() async {
    final s = GuokitImUi.of(context).strings;
    final g = _group!;
    if (!await imConfirm(
      context,
      title: s.dismissGroup,
      content: s.dismissGroupConfirm,
      ok: s.dismissGroup,
      danger: true,
    )) {
      return;
    }
    if (await _run(() => _im!.dismissGroup(g.groupId)) && mounted) Navigator.of(context).maybePop();
  }

  Widget _cell({required Widget avatar, required String label, String? badge, VoidCallback? onTap, Key? key}) {
    final theme = GuokitImUi.themeOf(context);
    return InkWell(
      key: key,
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.bottomCenter,
            children: [
              avatar,
              if (badge != null)
                Positioned(
                  bottom: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: theme.accent, borderRadius: BorderRadius.circular(4)),
                    child: Text(
                      badge,
                      style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: theme.secondaryText),
          ),
        ],
      ),
    );
  }

  Widget _dashed(IconData icon) {
    final theme = GuokitImUi.themeOf(context);
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: theme.secondaryText.withValues(alpha: 0.5)),
      ),
      child: Icon(icon, color: theme.secondaryText),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final g = _group;

    if (g == null) {
      return Scaffold(
        appBar: AppBar(title: Text(s.groupInfoTitle), centerTitle: true),
        body: Center(
          child: _error == null
              ? const CircularProgressIndicator()
              : Text(imErrorText(_error!, s), style: TextStyle(color: theme.secondaryText)),
        ),
      );
    }

    final active = !g.quit && !g.dismissed;
    final isAdmin = active && g.role >= 1;
    final isOwner = active && g.role == 2;
    final canInvite = active && (!g.inviteAdminOnly || isAdmin);
    final members = _members?.members ?? const <ImGroupMember>[];
    final buttons = (canInvite ? 1 : 0) + (isAdmin ? 1 : 0);
    final shown = members.take(_cells - buttons).toList();
    final title = g.name.isNotEmpty ? g.name : s.groupChat;
    final conv = _conv;
    final adminCount = members.where((m) => m.role == 1).length;

    final cells = <Widget>[
      for (final m in shown)
        _cell(
          key: Key('im-group-cell-${m.userId}'),
          avatar: ImAvatar(
            id: m.userId,
            name: m.nickname.isNotEmpty ? m.nickname : m.userId,
            url: m.avatarUrl,
            size: 48,
            shape: theme.avatarShape,
          ),
          label: m.nickname.isNotEmpty ? m.nickname : m.userId,
          badge: m.role == 2 ? s.roleOwner : (m.role == 1 ? s.roleAdmin : null),
          onTap: () => openUserCard(context, m.userId, nickname: m.nickname, avatarUrl: m.avatarUrl),
        ),
      if (canInvite)
        _cell(key: const Key('im-group-invite'), avatar: _dashed(Icons.add), label: s.inviteMember, onTap: _invite),
      if (isAdmin)
        _cell(
          key: const Key('im-group-remove'),
          avatar: _dashed(Icons.remove),
          label: s.removeMember,
          onTap: _openMembers,
        ),
    ];

    final children = <Widget>[
      Container(
        color: cs.surface,
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
        child: Row(
          children: [
            ImGroupAvatar(groupId: g.groupId, name: title, url: g.avatarUrl, size: 56),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s.groupIdAndCount.replaceAll('{id}', g.groupId).replaceAll('{n}', '${g.memberCount}'),
                    style: TextStyle(fontSize: 14, color: theme.secondaryText),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (active) const SizedBox(height: 8),
      if (active)
        Material(
          color: cs.surface,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 16, 8, 4),
            child: Column(
              children: [
                GridView.count(
                  crossAxisCount: 5,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 12,
                  childAspectRatio: 0.85,
                  children: cells,
                ),
                TextButton(
                  key: const Key('im-group-all-members'),
                  onPressed: _openMembers,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.viewAllMembers.replaceAll('{n}', '${g.memberCount}'),
                        style: TextStyle(fontSize: 15, color: theme.secondaryText),
                      ),
                      Icon(Icons.chevron_right, size: 20, color: theme.secondaryText),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      if (active)
        ImSection(
          children: [
            ImSettingTile(
              key: const Key('im-group-name'),
              title: s.groupNameLabel,
              value: title,
              onTap: isAdmin ? _rename : null,
            ),
            InkWell(
              key: const Key('im-group-notice'),
              onTap: () => imPush(
                context,
                ImGroupNoticePage(
                  group: g,
                  nameOf: (id) => _members?.nameOf(id) ?? id,
                  avatarOf: (id) => _members?[id]?.avatarUrl ?? '',
                ),
              ),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.groupNotice, style: const TextStyle(fontSize: 16)),
                          const SizedBox(height: 4),
                          Text(
                            g.notice.isEmpty ? s.notSet : g.notice,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 14, color: theme.secondaryText),
                          ),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 20, color: theme.secondaryText),
                  ],
                ),
              ),
            ),
            if (conv != null)
              ImSettingTile(
                key: const Key('im-group-find-history'),
                title: s.findChatHistory,
                onTap: () => imPush(context, ImConversationSearchPage.of(conv, s)),
              ),
          ],
        ),
      if (conv != null && active)
        ImSection(
          children: [
            ImSettingTile(
              title: s.mute,
              trailing: Switch(
                key: const Key('im-group-mute'),
                value: conv.muted,
                onChanged: (v) => _run(() => _im!.setMuted(conv.id, v)),
              ),
            ),
            ImSettingTile(
              title: s.pinChat,
              trailing: Switch(
                key: const Key('im-group-pin'),
                value: conv.pinned,
                onChanged: (v) => _run(() => _im!.setPinned(conv.id, v)),
              ),
            ),
          ],
        ),
      if (isAdmin) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: Text(s.groupManage, style: TextStyle(fontSize: 13, color: theme.secondaryText)),
        ),
        Material(
          color: cs.surface,
          child: Column(
            children: [
              SwitchListTile(
                key: const Key('im-group-mute-all'),
                title: Text(s.muteAll),
                subtitle: Text(s.muteAllTip, style: TextStyle(fontSize: 13, color: theme.secondaryText)),
                value: g.muteAll,
                onChanged: (v) => _run(() => _im!.updateGroup(g.groupId, muteAll: v)),
              ),
              Divider(height: 0.5, thickness: 0.5, indent: 16, color: theme.divider),
              SwitchListTile(
                key: const Key('im-group-invite-admin'),
                title: Text(s.inviteAdminOnly),
                value: g.inviteAdminOnly,
                onChanged: (v) => _run(() => _im!.updateGroup(g.groupId, inviteAdminOnly: v)),
              ),
              if (isOwner) ...[
                Divider(height: 0.5, thickness: 0.5, indent: 16, color: theme.divider),
                ImSettingTile(
                  key: const Key('im-group-admins'),
                  title: s.groupAdmins,
                  value: s.peopleCount.replaceAll('{n}', '$adminCount'),
                  onTap: _openMembers,
                ),
                Divider(height: 0.5, thickness: 0.5, indent: 16, color: theme.divider),
                ImSettingTile(key: const Key('im-group-transfer'), title: s.transferOwner, onTap: _openMembers),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 8),
      Material(
        color: cs.surface,
        child: Column(
          children: [
            if (conv != null)
              ListTile(
                key: const Key('im-group-clear'),
                title: Text(s.clearHistory, textAlign: TextAlign.center),
                onTap: _clear,
              ),
            if (active) ...[
              Divider(height: 0.5, thickness: 0.5, color: theme.divider),
              ListTile(
                key: const Key('im-group-quit'),
                title: Text(
                  s.quitGroup,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.danger),
                ),
                onTap: _quit,
              ),
            ],
            if (isOwner) ...[
              Divider(height: 0.5, thickness: 0.5, color: theme.divider),
              ListTile(
                key: const Key('im-group-dismiss'),
                title: Text(
                  s.dismissGroup,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.danger),
                ),
                onTap: _dismiss,
              ),
            ],
          ],
        ),
      ),
      if (isOwner)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          child: Text(
            s.ownerQuitTip,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: theme.secondaryText),
          ),
        ),
      const SizedBox(height: 24),
    ];

    return Scaffold(
      backgroundColor: cs.surfaceContainerLow,
      appBar: AppBar(
        backgroundColor: cs.surface,
        title: Text(g.memberCount > 0 ? '${s.groupInfoTitle}（${g.memberCount}）' : s.groupInfoTitle),
        centerTitle: true,
      ),
      body: ListView(children: children),
    );
  }
}
