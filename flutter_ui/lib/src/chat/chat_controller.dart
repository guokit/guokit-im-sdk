import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:guokit_im/guokit_im.dart';

import '../util/features.dart';

/// 一个聊天窗口的状态：消息、翻页、对方正在输入、会话（已读位置、群资料）。
///
/// 只给 `ImChatPage` 用；单聊传 [peerId]，群聊传 [groupId]，已知会话时再传 [conversation]。
class ImChatController extends ChangeNotifier {
  ImChatController({
    required this.im,
    this.peerId,
    this.groupId,
    ImConversation? conversation,
  }) : assert((peerId == null) != (groupId == null)),
       _conv = conversation;

  static const pageSize = 30;

  final GuokitIm im;
  final String? peerId;
  final String? groupId;

  ImConversation? _conv;
  final Map<String, ImMessage> _byClient = {};
  List<ImMessage>? _sorted;
  final _subs = <StreamSubscription<Object?>>[];
  bool _disposed = false;
  bool _historyLoaded = false;

  bool loading = true;
  bool loadingMore = false;
  bool hasMore = true;
  bool peerTyping = false;
  ImFeatures? features;

  /// 页面在前台：收到新消息时标已读。
  bool active = true;

  /// 有新消息进来（对方的、或本人在别的设备发的）；页面据此决定是否滚到底。
  final newMessages = StreamController<ImMessage>.broadcast();

  bool get isGroup => groupId != null;
  ImConversation? get conversation => _conv;
  int? get conversationId => _conv?.id;

  /// 已退群、被移出或群已解散。
  bool get quit => _conv?.group?.quit ?? false;

  /// 对方已读到的 seq；null = 站点没开已读回执或是群聊，不显示已读 / 未读。
  int? get peerReadSeq => isGroup ? null : _conv?.peerReadSeq;

  /// 按时间排好的消息：已确认的按 seq，未确认的（发送中 / 失败 / 被拒）排在后面按 `createdAt`。
  List<ImMessage> get messages => _sorted ??= _byClient.values.toList()..sort(_compare);

  static int _compare(ImMessage a, ImMessage b) {
    final sa = a.seq, sb = b.seq;
    if (sa != null && sb != null) return sa.compareTo(sb);
    if (sa != null) return -1;
    if (sb != null) return 1;
    return a.createdAt.compareTo(b.createdAt);
  }

  Future<void> start() async {
    _subs
      ..add(im.onNewMessage.listen((m) => _onMessage(m, fresh: true)))
      ..add(im.onMessageUpdated.listen((m) => _onMessage(m, fresh: false)))
      ..add(im.onConversationsChanged.listen(_onConversations))
      ..add(im.onTyping.listen((t) {
        if (!isGroup && t.conversationId == conversationId && peerTyping != t.active) {
          peerTyping = t.active;
          _notify();
        }
      }));
    cachedFeatures(im).then((f) {
      features = f;
      _notify();
    }, onError: (Object _) {});

    try {
      _conv ??= await (isGroup ? im.conversationWithGroup(groupId!) : im.conversationWith(peerId!));
      if (_disposed) return;
      if (_conv == null) {
        // 还没有会话：显示本地未确认消息，首条发送成功后再拉历史。
        final pending = await (isGroup ? im.pendingToGroup(groupId!) : im.pendingTo(peerId!));
        _merge(pending);
        hasMore = false;
      } else {
        await _loadLatest();
      }
    } catch (_) {
      hasMore = false;
    }
    loading = false;
    _notify();
  }

  Future<void> _loadLatest() async {
    final id = _conv!.id;
    _historyLoaded = true;
    final list = await im.messages(id, limit: pageSize);
    if (_disposed) return;
    _merge(list);
    hasMore = list.where((m) => m.seq != null).length >= pageSize;
    _markRead();
  }

  /// 滚到顶时调：用最早一条已确认的消息作 `before` 再取一页。
  Future<void> loadMore() async {
    final id = conversationId;
    if (loadingMore || !hasMore || id == null) return;
    ImMessage? first;
    for (final m in messages) {
      if (m.seq != null) {
        first = m;
        break;
      }
    }
    if (first == null) {
      hasMore = false;
      return;
    }
    loadingMore = true;
    _notify();
    try {
      final list = await im.messages(id, before: first, limit: pageSize);
      _merge(list);
      hasMore = list.length >= pageSize;
    } catch (_) {
      // 留着 hasMore，下次滚到顶再试。
    }
    loadingMore = false;
    _notify();
  }

  bool _belongs(ImMessage m) {
    final id = conversationId;
    if (id != null && m.conversationId == id) return true;
    if (isGroup) return m.groupId != null && m.groupId!.toLowerCase() == groupId!.toLowerCase();
    return m.groupId == null && (m.from == peerId || m.to == peerId);
  }

  void _onMessage(ImMessage m, {required bool fresh}) {
    if (_disposed || !_belongs(m)) return;
    _merge([m]);
    _adopt(m.conversationId);
    if (fresh) {
      if (!m.isSelf && peerTyping) peerTyping = false;
      _markRead();
      newMessages.add(m);
    }
    _notify();
  }

  /// 还没有会话时，首条消息发送成功后从消息里拿会话 id，再拉历史、标已读。
  void _adopt(int? id) {
    if (id == null || conversationId != null) return;
    im.conversations().then((list) {
      for (final c in list) {
        if (c.id == id) {
          _conv = c;
          break;
        }
      }
      if (_disposed || _conv == null || _historyLoaded) return;
      _loadLatest().then((_) => _notify(), onError: (Object _) {});
    }, onError: (Object _) {});
  }

  void _onConversations(List<ImConversation> list) {
    for (final c in list) {
      final hit = conversationId != null
          ? c.id == conversationId
          : isGroup
          ? c.group?.groupId.toLowerCase() == groupId!.toLowerCase()
          : c.group == null && c.peer.userId == peerId;
      if (!hit) continue;
      final first = _conv == null;
      _conv = c;
      if (first && !_historyLoaded && !loading) {
        _loadLatest().then((_) => _notify(), onError: (Object _) {});
      }
      _notify();
      return;
    }
  }

  void _merge(Iterable<ImMessage> list) {
    for (final m in list) {
      _byClient[m.clientMsgId] = m;
    }
    _sorted = null;
  }

  void _markRead() {
    final id = conversationId;
    if (id == null || !active) return;
    im.markRead(id).catchError((Object _) {});
  }

  /// 页面回到前台时补一次已读。
  void resume() {
    active = true;
    _markRead();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  String get _to => isGroup ? '' : peerId!;

  /// 发文字。失败不抛，看返回消息的 `status`。
  Future<ImMessage> sendText(String text, {List<String>? at}) async {
    final m = await im.sendText(_to, text, groupId: groupId, at: at);
    _onMessage(m, fresh: false);
    return m;
  }

  /// 重发 failed 的消息；rejected 的调用方不要传进来（SDK 会抛 ArgumentError）。
  Future<ImMessage> resend(ImMessage m) async {
    final r = await im.resend(m);
    _onMessage(r, fresh: false);
    return r;
  }

  /// 单聊输入变化时调；群聊服务端不支持，不发。
  void typing() {
    final id = conversationId;
    if (isGroup || id == null) return;
    im.sendTyping(id);
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      s.cancel();
    }
    newMessages.close();
    super.dispose();
  }
}
