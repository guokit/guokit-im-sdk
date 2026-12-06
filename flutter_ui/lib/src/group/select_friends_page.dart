import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/chat_page.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets/avatar.dart';
import '../widgets/indexed_list.dart';
import '../widgets/page_kit.dart';

/// 选择好友：发起群聊（[groupId] 为 null，选 1–50 人）、邀请进群（已在群里的置灰，≤50 人），
/// 或单选（[ImSelectFriendsPage.pick]，发个人名片用）。
///
/// 建群成功后换成群聊页；邀请成功返回 true。有人没能加入时提示「N 人未能加入」。
/// 单选时列表顶上多一行「我自己」，点一行即返回所选的 userId。
class ImSelectFriendsPage extends StatefulWidget {
  const ImSelectFriendsPage.create({super.key}) : groupId = null, existing = const {}, single = false;

  const ImSelectFriendsPage.invite({super.key, required String this.groupId, this.existing = const {}})
    : single = false;

  /// 单选：标题「选择好友」，不显示已选头像条与上限，点一行即 pop 返回 userId。
  const ImSelectFriendsPage.pick({super.key}) : groupId = null, existing = const {}, single = true;

  final String? groupId;

  /// 是否单选模式（[ImSelectFriendsPage.pick]）。
  final bool single;

  /// 已在群里的 userId（小写），邀请时置灰。
  final Set<String> existing;

  @override
  State<ImSelectFriendsPage> createState() => _ImSelectFriendsPageState();
}

class _ImSelectFriendsPageState extends State<ImSelectFriendsPage> {
  static const _max = 50;

  GuokitIm? _im;
  List<ImFriend> _friends = const [];
  final _picked = <String, ImFriend>{};
  String _query = '';
  bool _busy = false;
  StreamSubscription<List<ImFriend>>? _sub;

  bool get _invite => widget.groupId != null;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (im == _im) return;
    _im = im;
    _sub?.cancel();
    _sub = im.onFriendsChanged.listen((v) => setState(() => _friends = v));
    try {
      _friends = im.friends();
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  bool _inGroup(ImFriend f) => widget.existing.contains(f.userId.toLowerCase());

  void _toggle(ImFriend f) {
    if (widget.single) {
      Navigator.of(context).pop(f.userId);
      return;
    }
    if (_inGroup(f)) return;
    setState(() {
      if (_picked.remove(f.userId) == null && _picked.length < _max) _picked[f.userId] = f;
    });
  }

  /// 默认群名：「我的昵称、前两位所选的昵称」，超 64 字截断（服务端不补群名）。
  String _defaultName() {
    final scope = GuokitImUi.of(context);
    final parts = [
      if (scope.myNickname.isNotEmpty) scope.myNickname,
      for (final f in _picked.values.take(2)) f.nickname.isNotEmpty ? f.nickname : f.userId,
    ];
    final name = parts.join(scope.strings.groupNameSeparator);
    final runes = name.runes.toList();
    return runes.length > 64 ? String.fromCharCodes(runes.take(64)) : name;
  }

  Future<void> _done() async {
    final s = GuokitImUi.of(context).strings;
    final ids = _picked.keys.toList();
    setState(() => _busy = true);
    try {
      List<ImGroupSkipped> skipped;
      if (_invite) {
        final r = await _im!.addGroupMembers(widget.groupId!, ids);
        skipped = r.skipped;
        if (!mounted) return;
        if (skipped.isNotEmpty) imTip(context, s.skippedMembers.replaceAll('{n}', '${skipped.length}'));
        Navigator.of(context).pop(true);
      } else {
        final r = await _im!.createGroup(name: _defaultName(), members: ids);
        skipped = r.skipped;
        if (!mounted) return;
        if (skipped.isNotEmpty) imTip(context, s.skippedMembers.replaceAll('{n}', '${skipped.length}'));
        final page = carryImUi(context, ImChatPage.group(r.group.groupId));
        Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => page));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      imTip(context, imErrorText(e, s));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final theme = GuokitImUi.themeOf(context);
    final single = widget.single;
    final q = _query.trim().toLowerCase();
    final visible = [
      for (final f in _friends)
        if (q.isEmpty || f.remark.toLowerCase().contains(q) || f.nickname.toLowerCase().contains(q)) f,
    ];

    final header = Container(
      height: 56,
      padding: const EdgeInsets.only(left: 16, right: 16),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
      child: Row(children: [
        if (!single)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(children: [
                for (final f in _picked.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ImAvatar(
                      id: f.userId,
                      name: friendDisplayName(f),
                      url: f.avatarUrl,
                      size: 34,
                      shape: theme.avatarShape,
                      onTap: () => _toggle(f),
                    ),
                  ),
              ]),
            ),
          ),
        Expanded(
          child: TextField(
            key: const Key('im-select-search'),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: _picked.isEmpty ? s.searchFriends : s.search,
              prefixIcon: _picked.isEmpty ? const Icon(Icons.search, size: 20) : null,
              border: InputBorder.none,
              isDense: true,
            ),
          ),
        ),
      ]),
    );

    return Scaffold(
      appBar: AppBar(
        leadingWidth: 72,
        leading: TextButton(onPressed: () => Navigator.of(context).maybePop(), child: Text(s.cancel)),
        title: Text(single ? s.pickFriend : (_invite ? s.inviteToGroup : s.startGroupChat)),
        centerTitle: true,
        actions: [
          if (!single)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                key: const Key('im-select-done'),
                onPressed: _picked.isEmpty || _busy ? null : _done,
                style: FilledButton.styleFrom(backgroundColor: theme.accent, visualDensity: VisualDensity.compact),
                child: Text(_picked.isEmpty ? s.done : s.doneWithCount.replaceAll('{n}', '${_picked.length}')),
              ),
            ),
        ],
      ),
      body: Column(children: [
        header,
        Expanded(
          child: ImIndexedList<ImFriend>(
            sections: imIndexSections(visible, nameOf: friendDisplayName, idOf: (f) => f.userId),
            itemExtent: 58,
            header: single && q.isEmpty ? _myselfRow(scope, theme) : null,
            itemBuilder: (context, f) {
              final disabled = _inGroup(f);
              final checked = disabled || _picked.containsKey(f.userId);
              final name = friendDisplayName(f);
              return Opacity(
                opacity: disabled ? 0.45 : 1,
                child: InkWell(
                  key: Key('im-select-${f.userId}'),
                  onTap: disabled ? null : () => _toggle(f),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 16, right: 28),
                    child: Row(children: [
                      if (!single) ...[
                        Icon(
                          checked ? Icons.check_circle : Icons.radio_button_unchecked,
                          color: checked ? theme.accent : theme.secondaryText,
                          size: 24,
                        ),
                        const SizedBox(width: 12),
                      ],
                      ImAvatar(id: f.userId, name: name, url: f.avatarUrl, size: 40, shape: theme.avatarShape),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Container(
                          height: 58,
                          alignment: Alignment.centerLeft,
                          decoration:
                              BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
                          child: Row(children: [
                            Flexible(
                              child: Text(name,
                                  maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16)),
                            ),
                            if (disabled) ...[
                              const SizedBox(width: 8),
                              Text(s.alreadyInGroup, style: TextStyle(fontSize: 12, color: theme.secondaryText)),
                            ],
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }

  /// 单选模式顶上的「我自己」：发自己的名片。
  Widget _myselfRow(ImUiScopeData scope, ImUiResolvedTheme theme) {
    final me = _im?.currentUserId ?? '';
    final name = scope.myNickname.isNotEmpty ? scope.myNickname : me;
    return InkWell(
      key: const Key('im-select-myself'),
      onTap: me.isEmpty ? null : () => Navigator.of(context).pop(me),
      child: Padding(
        padding: const EdgeInsets.only(left: 16, right: 28),
        child: Row(children: [
          ImAvatar(id: me, name: name, url: scope.myAvatarUrl, size: 40, shape: theme.avatarShape),
          const SizedBox(width: 12),
          Expanded(
            child: Container(
              height: 58,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
              child: Text(scope.strings.myself, style: const TextStyle(fontSize: 16)),
            ),
          ),
        ]),
      ),
    );
  }
}
