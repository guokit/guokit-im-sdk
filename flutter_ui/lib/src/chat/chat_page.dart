import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/services.dart';
import 'package:guokit_im/guokit_im.dart';

import '../bubbles/message_row.dart';
import '../bubbles/tip_text.dart';
import '../conversation_list/conversation_tile.dart';
import '../group/group_info_page.dart';
import '../group/select_friends_page.dart';
import '../scope.dart';
import '../strings.dart';
import '../theme.dart';
import '../util/time_format.dart';
import '../input/input_bar.dart';
import '../input/more_panel.dart';
import '../menu/message_menu.dart';
import '../menu/report_sheet.dart';
import '../more_item.dart';
import '../util/platform.dart';
import '../viewer/image_viewer.dart';
import '../widgets/page_kit.dart';
import '../viewer/video_page.dart';
import 'anchor_target.dart';
import 'chat_controller.dart';
import 'cs_status_bar.dart';
import 'media_actions.dart';
import 'member_cache.dart';

/// 聊天页：单聊、群聊、客服会话共用。
///
/// - [ImChatPage.conversation]：从会话列表进来；
/// - [ImChatPage.peer] / [ImChatPage.group]：按对方 userId 或群号直接打开，还没有会话时也能发；
/// - [ImChatPage.service]：打开客服会话，顶部带接待状态条；
/// - [ImChatPage.anchor]：打开会话并定位到某条消息（如搜索结果）。
class ImChatPage extends StatefulWidget {
  ImChatPage.conversation(ImConversation this.conversation, {super.key})
    : peerId = conversation.group == null ? conversation.peer.userId : null,
      groupId = conversation.group?.groupId,
      anchor = null;

  ImChatPage.peer(String this.peerId, {super.key}) : groupId = null, conversation = null, anchor = null {
    if (peerId!.isEmpty) throw ArgumentError.value(peerId, 'peerId', '不能为空');
  }

  ImChatPage.group(String this.groupId, {super.key}) : peerId = null, conversation = null, anchor = null {
    if (groupId!.isEmpty) throw ArgumentError.value(groupId, 'groupId', '不能为空');
  }

  /// 打开客服会话：[serviceId] 是客服主体标识，不传是平台客服。等于 `.peer(csUserId(serviceId))`。
  factory ImChatPage.service({String? serviceId, Key? key}) => ImChatPage.peer(csUserId(serviceId), key: key);

  /// 打开 [message] 所在会话并定位到它：前后各拉一页，往上、往下滑接着拉，拉到最新变回普通聊天；
  /// 期间来新消息只亮「回到最新消息」，发消息前先回到最新。
  ///
  /// [message] 须带 seq 与 conversationId（`searchMessages` 的结果就是）；[conversation] 是本地会话，没有可不传。
  /// 推不出会话对方（本机没有这个会话、命中的又是自己发的单聊消息）时抛 [ArgumentError]。
  factory ImChatPage.anchor(ImMessage message, {ImConversation? conversation, Key? key}) {
    final t = anchorTarget(message, conversation);
    if (t == null) throw ArgumentError.value(message, 'message', '推不出会话对方，或缺 seq / conversationId');
    return ImChatPage._(peerId: t.peerId, groupId: t.groupId, conversation: conversation, anchor: message, key: key);
  }

  const ImChatPage._({this.peerId, this.groupId, this.conversation, this.anchor, super.key});

  final ImConversation? conversation;
  final String? peerId;
  final String? groupId;

  /// 定位到的消息；非 null 时进锚点模式。
  final ImMessage? anchor;

  @override
  State<ImChatPage> createState() => _ImChatPageState();
}

class _ImChatPageState extends State<ImChatPage> with WidgetsBindingObserver {
  ImChatController? _c;
  GroupMemberCache? _members;
  StreamSubscription<ImMessage>? _newSub;
  // 锚点模式与普通模式两种列表轮流挂在它上面，不保存滚动位置，免得把锚点列表的负偏移带进普通列表。
  final _scroll = ScrollController(keepScrollOffset: false);
  final _centerKey = UniqueKey();
  final _bottomKey = GlobalKey();
  final _listKey = GlobalKey();
  bool _wasAnchored = false;
  bool _anchorPlaced = false;
  bool _flash = false;
  Timer? _flashTimer;
  AudioPlayer? _player;
  String? _playing;
  StreamSubscription<void>? _playDone;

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
      anchor: widget.anchor,
    )..addListener(_rebuild);
    _wasAnchored = c.anchored;
    _anchorPlaced = false;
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
    if (!mounted) return;
    final c = _c;
    if (c != null && _wasAnchored && !c.anchored) {
      // 退出锚点模式：硬切回倒着的普通列表，此刻就在最新处，贴底。
      _wasAnchored = false;
      _flashTimer?.cancel();
      _flash = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(0);
      });
    }
    setState(() {});
  }

  /// 锚点列表第一次画出来后：下方内容不满一屏就往上挪把空白补掉，再闪一下锚点那条。
  void _placeAnchor() {
    if (_anchorPlaced) return;
    _anchorPlaced = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final sentinel = _bottomKey.currentContext?.findRenderObject() as RenderBox?;
      final list = _listKey.currentContext?.findRenderObject() as RenderBox?;
      if (sentinel != null && list != null && sentinel.attached && list.attached) {
        final bottom = sentinel.localToGlobal(Offset(0, sentinel.size.height), ancestor: list).dy;
        final blank = list.size.height - bottom;
        final p = _scroll.position;
        if (blank > 0) _scroll.jumpTo((p.pixels - blank).clamp(p.minScrollExtent, p.maxScrollExtent));
      }
      setState(() => _flash = true);
      _flashTimer = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) setState(() => _flash = false);
      });
    });
  }

  /// 锚点模式下发送前先回到最新；失败提示并返回 false（不发）。
  Future<bool> _ensureLatest() async {
    final c = _c;
    if (c == null || !c.anchored) return true;
    final failed = GuokitImUi.of(context).strings.operationFailed;
    final ok = await c.backToLatest();
    if (!ok) _tip(failed);
    return ok;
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
    final c = _c;
    if (c == null || !_scroll.hasClients) return;
    final p = _scroll.position;
    if (c.anchored) {
      // 锚点列表是正着的：往上是负偏移（更早），往下是正偏移（更新）。
      if (c.loading) return;
      if (p.pixels <= p.minScrollExtent + 200) c.loadMore();
      if (p.pixels >= p.maxScrollExtent - 200) {
        if (c.hasNewer) {
          c.loadNewer();
        } else if (p.pixels >= p.maxScrollExtent - 1 && p.userScrollDirection != ScrollDirection.idle) {
          c.settleAtLatest();
        }
      }
      return;
    }
    if (p.pixels >= p.maxScrollExtent - 200) c.loadMore();
  }

  void _toBottom() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _flashTimer?.cancel();
    _playDone?.cancel();
    _player?.dispose();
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

  /// 媒体发送：选、发，结果被拒收或出错时提示。
  Future<void> _media(Future<Object?> Function(ImMediaActions a) run) async {
    final s = GuokitImUi.of(context).strings;
    if (!await _ensureLatest()) return;
    final a = ImMediaActions(_c!, tooLarge: s.fileTooLarge, videoUnreadable: s.videoUnreadable);
    try {
      final r = await run(a);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      final list = r is List<ImMessage> ? r : [if (r is ImMessage) r];
      for (final m in list) {
        if (m.status == ImMessageStatus.rejected) _tip(m.errorMessage);
      }
    } on ImMediaException catch (e) {
      _tip(e.message);
    } catch (_) {
      _tip(s.operationFailed);
    }
  }

  Future<void> _voice(String path, Duration d) => _media((a) => _c!.sendVoice(path, d));

  /// 同一时间只放一条：点正在放的停，点别的换。
  Future<void> _toggleVoice(ImMessage m) async {
    final p = _player ??= AudioPlayer();
    _playDone ??= p.onPlayerComplete.listen((_) {
      if (mounted) setState(() => _playing = null);
    });
    if (_playing == m.clientMsgId) {
      await p.stop();
      setState(() => _playing = null);
      return;
    }
    await p.stop();
    final url = await Future.sync(() => _c!.im.voiceUrl(m)).catchError((Object _) => null);
    if (!mounted || url == null || url.isEmpty) return;
    setState(() => _playing = m.clientMsgId);
    try {
      await p.play(UrlSource(url));
    } catch (_) {
      if (mounted) setState(() => _playing = null);
    }
  }

  void _openImage(ImMessage m) {
    final c = _c!;
    final images = c.messages.where((x) => x.type == 'image' && x.status == ImMessageStatus.sent).toList();
    final i = images.indexWhere((x) => x.clientMsgId == m.clientMsgId);
    if (i < 0) return;
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        pageBuilder: (_, _, _) => ImImageViewer(im: c.im, images: images, initial: i),
        transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
      ),
    );
  }

  void _openVideo(ImMessage m) {
    _player?.stop();
    final im = _c!.im;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ImVideoPage(im: im, message: m),
      ),
    );
  }

  /// 撤回入口：自己的已确认消息、站点开了撤回、且没超时限（按 createdAt 算，服务端仍会再判）。
  bool _canRecall(ImMessage m) {
    final minutes = _c!.features?.recallMinutes ?? 0;
    return m.isSelf &&
        m.id != null &&
        m.status == ImMessageStatus.sent &&
        minutes > 0 &&
        DateTime.now().difference(m.createdAt) < Duration(minutes: minutes);
  }

  void _onLongPress(ImMessage m, Rect bubble) {
    final scope = GuokitImUi.of(context);
    final s = scope.strings;
    final entries = <ImPanelEntry>[
      if (m.type == 'text')
        ImPanelEntry(Icons.copy_outlined, s.copy, () async {
          // Web 上页面没焦点时浏览器会拒绝写剪贴板。
          try {
            await Clipboard.setData(ClipboardData(text: m.content['text'] as String? ?? ''));
            _tip(s.copied);
          } catch (_) {
            _tip(s.operationFailed);
          }
        }),
      if (_canRecall(m)) ImPanelEntry(Icons.undo, s.recall, () => _recall(m)),
      if (!m.isSelf && m.id != null) ImPanelEntry(Icons.flag_outlined, s.report, () => _report(m)),
      for (final item in scope.messageMenuItems?.call(m) ?? const <ImMenuItem>[])
        ImPanelEntry(item.icon, item.label, () => item.onTap(context, m)),
    ];
    if (entries.isEmpty) return;
    showMessageMenu(context, anchor: bubble, alignRight: m.isSelf, entries: entries);
  }

  Future<void> _recall(ImMessage m) async {
    final s = GuokitImUi.of(context).strings;
    try {
      await _c!.im.recall(m);
    } on ImApiException catch (e) {
      _tip(e.message.isEmpty ? s.operationFailed : e.message);
    } catch (_) {
      _tip(s.operationFailed);
    }
  }

  Future<void> _report(ImMessage m) async {
    final scope = GuokitImUi.of(context);
    final id = m.id;
    final tip = await showReportSheet(
      context,
      im: scope.im,
      target: m.from,
      messageIds: id == null ? null : [id],
      strings: scope.strings,
    );
    if (tip != null) _tip(tip);
  }

  Widget _morePanel(ImUiStrings s) {
    final scope = GuokitImUi.of(context);
    final c = _c!;
    final a = ImMediaActions(c, tooLarge: s.fileTooLarge, videoUnreadable: s.videoUnreadable);
    return ImMorePanel(
      entries: [
        ImPanelEntry(Icons.photo_outlined, s.album, () => _media((a) => a.album())),
        ImPanelEntry(Icons.photo_camera_outlined, s.camera, () => _media((a) => a.camera())),
        if (a.canSendFile) ImPanelEntry(Icons.folder_outlined, s.fileItem, () => _media((a) => a.file())),
        if (_serviceId == null) ImPanelEntry(Icons.contact_page_outlined, s.userCardLabel, _sendUserCard),
        for (final item in scope.morePanelItems)
          ImPanelEntry(item.icon, item.label, () async {
            // 宿主可能直接调 im.sendX，不经过控制器：锚点模式下先回到最新，否则发出的消息看不见。
            if (!await _ensureLatest() || !mounted) return;
            item.onTap(context, c.target);
          }),
      ],
    );
  }

  /// 「+」→「个人名片」：先回到最新，再单选好友（含自己），选中即发。
  Future<void> _sendUserCard() async {
    final failed = GuokitImUi.of(context).strings.operationFailed;
    if (!await _ensureLatest() || !mounted) return;
    final userId = await imPush<String>(context, const ImSelectFriendsPage.pick());
    if (userId == null || !mounted) return;
    try {
      final m = await _c!.sendUserCard(userId);
      if (_scroll.hasClients) _scroll.jumpTo(0);
      if (m.status == ImMessageStatus.rejected) _tip(m.errorMessage);
    } catch (_) {
      _tip(failed);
    }
  }

  void _tip(String? msg) {
    if (!mounted) return;
    final s = GuokitImUi.of(context).strings;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(msg == null || msg.isEmpty ? s.sendRejected : msg)));
  }

  /// 客服会话的主体标识（平台客服为空串），不是客服会话为 null。有会话看 type，还没有会话看对方 id。
  String? get _serviceId {
    final conv = _c?.conversation;
    if (conv != null) return conv.type == 'service' ? (conv.serviceId ?? '') : null;
    final p = widget.peerId;
    return p == null ? null : csServiceId(p);
  }

  String _title(ImUiStrings s) {
    final conv = _c?.conversation;
    // 客服先判：conversationTitle 没昵称会回退成 @cs。
    if (_serviceId != null) {
      final nick = conv?.peer.nickname ?? '';
      return nick.isNotEmpty ? nick : s.csTitle;
    }
    if (conv != null) {
      final title = conversationTitle(conv, s);
      final g = conv.group;
      // 会话快照里的人数要等下次会话列表同步才变（SDK 不在本地加减），邀请 / 移出后用成员缓存的实数；
      // 缓存到上限（可能没拉全）或还没拉到时退回快照。已退群、被移出、已解散不显示人数。
      var n = g?.memberCount ?? 0;
      final cached = _members?.members.length ?? 0;
      if (cached > 0 && cached < GroupMemberCache.max) n = cached;
      return g != null && !g.quit && n > 0 ? '$title（$n）' : title;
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
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(_title(s), maxLines: 1, overflow: TextOverflow.ellipsis),
            if (!isGroup && c.peerTyping)
              Text(s.typing, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: theme.secondaryText)),
          ],
        ),
        centerTitle: true,
        actions: [
          if (isGroup)
            IconButton(
              key: const Key('im-chat-group-info'),
              tooltip: s.groupInfoTitle,
              icon: const Icon(Icons.more_horiz),
              onPressed: () => groupInfo != null
                  ? groupInfo(context, c.groupId!)
                  : imPush(context, ImGroupInfoPage(groupId: c.groupId!)),
            ),
        ],
      ),
      body: Column(
        children: [
          if (_serviceId case final sid?) ImCsStatusBar(serviceId: sid, incoming: c.newMessages.stream),
          Expanded(
            child: c.loading
                ? const Center(child: CircularProgressIndicator())
                : c.anchored
                ? Stack(
                    children: [
                      Positioned.fill(child: _list(context)),
                      Positioned(right: 16, bottom: 16, child: _backToLatestButton(s, theme)),
                    ],
                  )
                : _list(context),
          ),
          ImInputBar(
            beforeSend: c.anchored ? _ensureLatest : null,
            onSend: _send,
            onChanged: c.typing,
            disabledHint: c.quit ? s.notInGroup : null,
            members: _members == null ? null : () => _members!.members,
            canAtAll: (c.conversation?.group?.role ?? 0) >= 1,
            morePanel: _morePanel(s),
            onVoice: canRecordVoice ? _voice : null,
          ),
        ],
      ),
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
    // 锚点模式记下锚点那条（连同它前面的时间分隔）从第几项开始，分到 center 那段。
    final msgs = c.messages;
    final items = <Widget>[];
    final anchor = c.anchor;
    final anchorSeq = anchor?.seq;
    int? splitAt;
    DateTime? prev;
    for (final m in msgs) {
      if (anchorSeq != null && splitAt == null && (m.seq == null || m.seq! >= anchorSeq)) splitAt = items.length;
      final t = m.createdAt.toLocal();
      if (prev == null || t.difference(prev).inMinutes >= 5) {
        items.add(ImCenterTip(formatMessageTime(t, now, s), key: ValueKey('t-${m.clientMsgId}')));
      }
      prev = t;
      if (isTipMessage(m)) {
        items.add(
          ImCenterTip(
            tipText(m, s, nameOf: nameOf, me: me, isGroup: c.isGroup),
            key: ValueKey(m.clientMsgId),
          ),
        );
        continue;
      }
      final seq = m.seq;
      final row = ImMessageRow(
        key: ValueKey(m.clientMsgId),
        message: m,
        senderName: nameOf(m.from),
        senderAvatarUrl: avatarOf(m.from),
        showName: c.isGroup,
        read: m.isSelf && peerReadSeq != null && seq != null ? seq <= peerReadSeq : null,
        onResend: _resend,
        onLongPress: _onLongPress,
        onImageTap: _openImage,
        onVideoTap: _openVideo,
        onVoiceTap: _toggleVoice,
        localBytes: c.localBytes[m.clientMsgId],
        progress: c.progress[m.clientMsgId],
        playing: _playing == m.clientMsgId,
      );
      if (anchor != null && m.clientMsgId == anchor.clientMsgId) {
        final theme = GuokitImUi.themeOf(context);
        items.add(
          AnimatedContainer(
            key: const Key('im-anchor-row'),
            duration: const Duration(milliseconds: 600),
            color: theme.accent.withValues(alpha: _flash ? 0.12 : 0),
            child: row,
          ),
        );
      } else {
        items.add(row);
      }
    }

    const spinner = Padding(
      padding: EdgeInsets.all(12),
      child: Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))),
    );

    if (anchor != null) {
      _placeAnchor();
      final cut = splitAt ?? items.length;
      final before = items.sublist(0, cut);
      final after = items.sublist(cut);
      // 正着的列表以锚点为 center：center 之上的 sliver 往上长（第 0 项贴着锚点），center 往下长。
      return CustomScrollView(
        key: _listKey,
        controller: _scroll,
        center: _centerKey,
        anchor: 0.2,
        slivers: [
          if (c.loadingMore) const SliverToBoxAdapter(child: spinner),
          SliverList(
            delegate: SliverChildBuilderDelegate(
              (context, i) => before[before.length - 1 - i],
              childCount: before.length,
            ),
          ),
          SliverList(
            key: _centerKey,
            delegate: SliverChildListDelegate([
              ...after,
              if (c.loadingNewer) spinner,
              SizedBox(key: _bottomKey, height: 8),
            ]),
          ),
        ],
      );
    }

    final reversed = items.reversed.toList(growable: false);
    return ListView.builder(
      controller: _scroll,
      reverse: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: reversed.length + (c.loadingMore ? 1 : 0),
      itemBuilder: (context, i) => i < reversed.length ? reversed[i] : spinner,
    );
  }

  Widget _backToLatestButton(ImUiStrings s, ImUiResolvedTheme theme) {
    final c = _c!;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 2,
      shape: StadiumBorder(side: BorderSide(color: theme.divider)),
      child: InkWell(
        key: const Key('im-back-to-latest'),
        customBorder: const StadiumBorder(),
        onTap: () async {
          if (!await c.backToLatest()) _tip(s.operationFailed);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.keyboard_arrow_down, size: 18, color: theme.accent),
              const SizedBox(width: 4),
              Text(s.backToLatest, style: TextStyle(fontSize: 13, color: theme.accent)),
              if (c.newerSuppressed) ...[
                const SizedBox(width: 6),
                Container(
                  key: const Key('im-back-to-latest-dot'),
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(color: theme.danger, shape: BoxShape.circle),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
