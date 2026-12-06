import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:guokit_im/guokit_im.dart';

import '../more_item.dart';
import '../util/features.dart';

/// 一个聊天窗口的状态：消息、翻页、对方正在输入、会话（已读位置、群资料）。
///
/// 只给 `ImChatPage` 用；单聊传 [peerId]，群聊传 [groupId]，已知会话时再传 [conversation]。
class ImChatController extends ChangeNotifier {
  ImChatController({required this.im, this.peerId, this.groupId, ImConversation? conversation, ImMessage? anchor})
    : assert((peerId == null) != (groupId == null)),
      _conv = conversation,
      _anchor = anchor,
      _anchorConvId = anchor?.conversationId;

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

  /// 上传进度（0–1），按 clientMsgId；发送结束即移除。
  final Map<String, double> progress = {};

  /// Web 上发出的图：上传完成前没有地址、SDK 也不留字节，这里留着做占位。
  final Map<String, Uint8List> localBytes = {};
  final List<Uint8List> _awaitingBytes = [];

  bool loading = true;
  bool loadingMore = false;
  bool hasMore = true;

  /// 锚点模式（从搜索结果定位到某条消息）：非 null 时列表以它为界，新消息不进列表、不标已读。
  ImMessage? _anchor;
  final int? _anchorConvId;

  /// 锚点模式下，锚点之后还有没拉的消息。
  bool hasNewer = false;
  bool loadingNewer = false;

  /// 锚点模式期间来过新消息（没进列表），回到最新时要整页重拉。
  bool newerSuppressed = false;

  /// 每次「回到最新」加一；在途的翻页结果回来时轮次变了就丢掉，免得并进最新一页造成断档。
  int _round = 0;
  bool peerTyping = false;
  ImFeatures? features;

  /// 页面在前台：收到新消息时标已读。
  bool active = true;

  /// 有新消息进来（对方的、或本人在别的设备发的）；页面据此决定是否滚到底。
  final newMessages = StreamController<ImMessage>.broadcast();

  bool get isGroup => groupId != null;
  ImConversation? get conversation => _conv;
  int? get conversationId => _conv?.id ?? _anchorConvId;

  /// 在锚点模式中。
  bool get anchored => _anchor != null;

  /// 锚点消息；退出锚点模式后为 null。
  ImMessage? get anchor => _anchor;

  /// 已退群、被移出或群已解散。
  bool get quit => _conv?.group?.quit ?? false;

  /// 对方已读到的 seq；null = 站点没开已读回执、群聊或客服会话，不显示已读 / 未读。
  int? get peerReadSeq => isGroup || _conv?.type == 'service' ? null : _conv?.peerReadSeq;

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
      ..add(
        im.onSendProgress.listen((p) {
          if (!_byClient.containsKey(p.clientMsgId)) return;
          progress[p.clientMsgId] = p.total == 0 ? 0 : p.sent / p.total;
          _notify();
        }),
      )
      ..add(
        im.onTyping.listen((t) {
          if (!isGroup && t.conversationId == conversationId && peerTyping != t.active) {
            peerTyping = t.active;
            _notify();
          }
        }),
      );
    cachedFeatures(im).then((f) {
      features = f;
      _notify();
    }, onError: (Object _) {});

    try {
      _conv ??= await (isGroup ? im.conversationWithGroup(groupId!) : im.conversationWith(peerId!));
      if (_disposed) return;
      if (_anchor != null) {
        await _loadAround();
      } else if (_conv == null) {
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

  /// 锚点模式进场：以锚点为界往前、往后各取一页。任一路失败退回最新一页。
  Future<void> _loadAround() async {
    final a = _anchor!;
    final id = conversationId!;
    // 防 _onConversations / _adopt 在锚点模式中途拉最新一页，造成列表中间断档。
    _historyLoaded = true;
    try {
      final r = await Future.wait([
        im.messages(id, before: a, limit: pageSize),
        im.messages(id, after: a, limit: pageSize),
      ]);
      if (_disposed) return;
      _merge([...r[0], a, ...r[1]]);
      hasMore = r[0].length >= pageSize;
      hasNewer = r[1].length >= pageSize;
    } catch (_) {
      if (_disposed) return;
      _anchor = null;
      _byClient.clear();
      _sorted = null;
      await _loadLatest();
    }
  }

  /// 锚点模式滚到底时调：用最后一条已确认的消息作 `after` 再取一页。
  Future<void> loadNewer() async {
    final id = conversationId;
    if (!anchored || loadingNewer || !hasNewer || id == null) return;
    ImMessage? last;
    for (final m in messages.reversed) {
      if (m.seq != null) {
        last = m;
        break;
      }
    }
    if (last == null) {
      hasNewer = false;
      return;
    }
    final round = _round;
    loadingNewer = true;
    _notify();
    try {
      final list = await im.messages(id, after: last, limit: pageSize);
      if (_disposed || round != _round) return;
      _merge(list);
      hasNewer = list.length >= pageSize;
    } catch (_) {
      // 留着 hasNewer，下次滚到底再试。
    }
    if (round != _round) return;
    loadingNewer = false;
    _notify();
  }

  /// 回到最新：清空列表、拉最新一页、退出锚点模式。失败（如离线）留在锚点模式，返回 false。
  Future<bool> backToLatest() async {
    final prev = _anchor;
    if (prev == null) return true;
    final saved = Map.of(_byClient);
    _round++;
    _anchor = null;
    _byClient.clear();
    _sorted = null;
    loading = true;
    loadingMore = false;
    loadingNewer = false;
    _notify();
    var ok = true;
    try {
      await _loadLatest();
      hasNewer = false;
      newerSuppressed = false;
    } catch (_) {
      ok = false;
      _anchor = prev;
      _byClient
        ..clear()
        ..addAll(saved);
      _sorted = null;
    }
    loading = false;
    _notify();
    return ok;
  }

  /// 锚点模式下已拉到最新、用户滚到底边时调：退出锚点模式。期间来过新消息就整页重拉，否则并入未确认消息、标已读。
  Future<void> settleAtLatest() async {
    if (!anchored || hasNewer || loadingNewer) return;
    if (newerSuppressed) {
      await backToLatest();
      return;
    }
    _anchor = null;
    try {
      final pending = await (isGroup ? im.pendingToGroup(groupId!) : im.pendingTo(peerId!));
      if (_disposed) return;
      _merge(pending);
    } catch (_) {}
    _markRead();
    _notify();
  }

  Future<void> _loadLatest() async {
    final id = conversationId!;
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
    final round = _round;
    loadingMore = true;
    _notify();
    try {
      final list = await im.messages(id, before: first, limit: pageSize);
      if (_disposed || round != _round) return;
      _merge(list);
      hasMore = list.length >= pageSize;
    } catch (_) {
      // 留着 hasMore，下次滚到顶再试。
    }
    if (round != _round) return;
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
    if (_anchor != null) {
      // 锚点模式：新消息与锚点那段之间可能有缺口，不进列表，只让页面亮「回到最新消息」；更新只认列表里已有的。
      if (fresh) {
        newerSuppressed = true;
        _notify();
        return;
      }
      if (!_byClient.containsKey(m.clientMsgId)) return;
    }
    if (m.status != ImMessageStatus.sending) progress.remove(m.clientMsgId);
    if (m.isSelf &&
        m.type == 'image' &&
        m.status == ImMessageStatus.sending &&
        !localBytes.containsKey(m.clientMsgId) &&
        _awaitingBytes.isNotEmpty) {
      localBytes[m.clientMsgId] = _awaitingBytes.removeAt(0);
    }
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
    if (id == null || !active || anchored) return;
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

  Future<ImMessage> _track(Future<ImMessage> send) async {
    final m = await send;
    _onMessage(m, fresh: false);
    return m;
  }

  /// 发图。Web 上 [path] 为空，传 [bytes]。
  Future<ImMessage> sendImage({String? path, Uint8List? bytes, String filename = 'image.jpg'}) async {
    if (bytes != null) {
      _awaitingBytes.add(bytes);
      final m = await _track(im.sendImageBytes(_to, bytes, filename: filename, groupId: groupId));
      _awaitingBytes.remove(bytes);
      localBytes[m.clientMsgId] ??= bytes;
      return m;
    }
    return _track(im.sendImage(_to, path!, groupId: groupId));
  }

  Future<ImMessage> sendFile({String? path, Uint8List? bytes, required String name}) => _track(
    bytes != null
        ? im.sendFileBytes(_to, bytes, name: name, groupId: groupId)
        : im.sendFile(_to, path!, name: name, groupId: groupId),
  );

  Future<ImMessage> sendVideo({
    String? path,
    Uint8List? bytes,
    required Duration duration,
    required int width,
    required int height,
    String filename = 'video.mp4',
  }) => _track(
    bytes != null
        ? im.sendVideoBytes(
            _to,
            bytes,
            duration: duration,
            width: width,
            height: height,
            filename: filename,
            groupId: groupId,
          )
        : im.sendVideo(_to, path!, duration: duration, width: width, height: height, groupId: groupId),
  );

  Future<ImMessage> sendVoice(String path, Duration duration) =>
      _track(im.sendVoice(_to, path, duration, groupId: groupId));

  /// 发 [userId] 的个人名片（自己或好友）。失败不抛，看返回消息的 `status`。
  Future<ImMessage> sendUserCard(String userId) => _track(im.sendUserCard(_to, userId, groupId: groupId));

  ImChatTarget get target => ImChatTarget(peerId: peerId, groupId: groupId, conversationId: conversationId);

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
