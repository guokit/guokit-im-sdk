import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../bubbles/message_row.dart';
import '../bubbles/tip_text.dart';
import '../conversation_list/conversation_tile.dart';
import '../scope.dart';
import '../strings.dart';
import '../util/time_format.dart';
import '../input/input_bar.dart';
import 'chat_controller.dart';
import 'member_cache.dart';

/// 聊天页：单聊、群聊、客服会话共用。
///
/// - [ImChatPage.conversation]：从会话列表进来；
/// - [ImChatPage.peer] / [ImChatPage.group]：按对方 userId 或群号直接打开，还没有会话时也能发。
class ImChatPage extends StatefulWidget {
  ImChatPage.conversation(ImConversation this.conversation, {super.key})
    : peerId = conversation.group == null ? conversation.peer.userId : null,
      groupId = conversation.group?.groupId;

  ImChatPage.peer(String this.peerId, {super.key}) : groupId = null, conversation = null {
    if (peerId!.isEmpty) throw ArgumentError.value(peerId, 'peerId', '不能为空');
  }

  ImChatPage.group(String this.groupId, {super.key}) : peerId = null, conversation = null {
    if (groupId!.isEmpty) throw ArgumentError.value(groupId, 'groupId', '不能为空');
  }

  final ImConversation? conversation;
  final String? peerId;
  final String? groupId;

  @override
  State<ImChatPage> createState() => _ImChatPageState();
}

class _ImChatPageState extends State<ImChatPage> with WidgetsBindingObserver {
  ImChatController? _c;
  GroupMemberCache? _members;
  StreamSubscription<ImMessage>? _newSub;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final im = GuokitImUi.of(context).im;
    if (_c?.im == im) return;
    _dropController();
    final c = ImChatController(
      im: im,
      peerId: widget.peerId,
      groupId: widget.groupId,
      conversation: widget.conversation,
    )..addListener(_rebuild);
    _c = c;
    _newSub = c.newMessages.stream.listen((m) {
      // 本人在别的设备发的、或停在底部附近时，滚到最新。
      if (_scroll.hasClients && (m.isSelf || _scroll.offset < 120)) _toBottom();
    });
    if (widget.groupId != null) _members = GroupMemberCache(im, widget.groupId!)..addListener(_rebuild);
    c.start();
  }

  void _dropController() {
    _newSub?.cancel();
    _c?.removeListener(_rebuild);
    _c?.dispose();
    _members?.removeListener(_rebuild);
    _members?.dispose();
    _c = null;
    _members = null;
  }

  void _rebuild() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _c;
    if (c == null) return;
    if (state == AppLifecycleState.resumed) {
      c.resume();
    } else {
      c.active = false;
    }
  }

  void _onScroll() {
    final p = _scroll.position;
    if (p.pixels >= p.maxScrollExtent - 200) _c?.loadMore();
  }

  void _toBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dropController();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text, List<String> at) async {
    final c = _c!;
    final m = await c.sendText(text, at: at.isEmpty ? null : at);
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (m.status == ImMessageStatus.rejected && mounted) _tip(m.errorMessage);
  }

  Future<void> _resend(ImMessage m) async {
    try {
      await _c!.resend(m);
    } catch (_) {
      _tip(null);
    }
  }

  void _tip(String? msg) {
    if (!mounted) return;
    final s = GuokitImUi.of(context).strings;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg == null || msg.isEmpty ? s.sendRejected : msg)),
    );
  }

  String _title(ImUiStrings s) {
    final conv = _c?.conversation;
    if (conv != null) {
      final title = conversationTitle(conv, s);
      final n = conv.group?.memberCount ?? 0;
      return conv.group != null && n > 0 ? '$title（$n）' : title;
    }
    return widget.groupId ?? widget.peerId ?? '';
  }

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final s = scope.strings;
    final c = _c!;
    final isGroup = c.isGroup;
    final groupInfo = scope.callbacks.onGroupInfoTap;

    return Scaffold(
      backgroundColor: theme.chatBackground,
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Text(_title(s), maxLines: 1, overflow: TextOverflow.ellipsis),
          if (!isGroup && c.peerTyping)
            Text(s.typing, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: theme.secondaryText)),
        ]),
        centerTitle: true,
        actions: [
          if (isGroup && groupInfo != null)
            IconButton(
              icon: const Icon(Icons.more_horiz),
              onPressed: () => groupInfo(context, widget.groupId!),
            ),
        ],
      ),
      body: Column(children: [
        Expanded(child: c.loading ? const Center(child: CircularProgressIndicator()) : _list(context)),
        ImInputBar(
          onSend: _send,
          onChanged: c.typing,
          disabledHint: c.quit ? s.notInGroup : null,
          members: _members == null ? null : () => _members!.members,
          canAtAll: (c.conversation?.group?.role ?? 0) >= 1,
        ),
      ]),
    );
  }

  Widget _list(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final c = _c!;
    final members = _members;
    final me = scope.im.currentUserId;
    final conv = c.conversation;
    final peerReadSeq = c.peerReadSeq;
    final now = DateTime.now();

    String nameOf(String id) {
      if (members != null) return members.nameOf(id);
      if (id == me) return scope.myNickname.isNotEmpty ? scope.myNickname : id;
      final p = conv?.peer;
      if (p != null && p.userId == id) return conversationTitle(conv!, s);
      return id;
    }

    String avatarOf(String id) {
      final m = members?[id];
      if (m != null && m.avatarUrl.isNotEmpty) return m.avatarUrl;
      if (id == me) return scope.myAvatarUrl;
      final p = conv?.peer;
      return p != null && p.userId == id ? p.avatarUrl : '';
    }

    // 按时间顺序拼出条目（间隔超过 5 分钟插时间分隔），列表倒着显示，最新在底部。
    final msgs = c.messages;
    final items = <Widget>[];
    DateTime? prev;
    for (final m in msgs) {
      final t = m.createdAt.toLocal();
      if (prev == null || t.difference(prev).inMinutes >= 5) {
        items.add(ImCenterTip(formatMessageTime(t, now, s), key: ValueKey('t-${m.clientMsgId}')));
      }
      prev = t;
      if (isTipMessage(m)) {
        items.add(ImCenterTip(
          tipText(m, s, nameOf: nameOf, me: me, isGroup: c.isGroup),
          key: ValueKey(m.clientMsgId),
        ));
        continue;
      }
      final seq = m.seq;
      items.add(ImMessageRow(
        key: ValueKey(m.clientMsgId),
        message: m,
        senderName: nameOf(m.from),
        senderAvatarUrl: avatarOf(m.from),
        showName: c.isGroup,
        read: m.isSelf && peerReadSeq != null && seq != null ? seq <= peerReadSeq : null,
        onResend: _resend,
      ));
    }

    final reversed = items.reversed.toList(growable: false);
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: reversed.length + (c.loadingMore ? 1 : 0),
      itemBuilder: (context, i) => i < reversed.length
          ? reversed[i]
          : const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
            ),
    );
  }
}
