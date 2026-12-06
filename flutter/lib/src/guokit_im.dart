/// 门面 [GuokitIm]：组装 HTTP、令牌、存储、长连接与同步，对外只暴露 Dart 自带的 `Stream`。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:http/http.dart' as http;

import 'api.dart';
import 'errors.dart';
import 'friends.dart';
import 'models.dart';
import 'push.dart';
import 'realtime.dart';
import 'store.dart';
import 'store_factory.dart';
import 'sender.dart';
import 'session_store.dart';
import 'sync.dart';
import 'token.dart';

/// SDK 配置。
class ImConfig {
  const ImConfig({
    required this.baseUrl,
    required this.tokenProvider,
    this.store,
    this.httpClient,
    this.realtimeFactory,
    this.disconnectInBackground = true,
  });

  /// IM 服务地址，如 `https://im.example.com`。长连接地址由它推导（https → wss）。
  final String baseUrl;

  /// 向自家后端取 IM 令牌。用户已封禁 / 已登出时抛 [ImKickedOutException]（spec §3.6）。
  final Future<ImToken> Function() tokenProvider;

  /// 本地存储；默认 iOS / Android 用 SQLite、Web 用内存。桌面端需自行注入。
  final ImStore? store;

  /// HTTP 客户端（测试注入），默认新建。
  final http.Client? httpClient;

  /// 长连接实现（测试注入），默认 centrifuge。
  final ImRealtimeFactory? realtimeFactory;

  /// App 切到后台（`paused`）时断开长连接、回前台重连并对账。默认开：连接还活着时服务端
  /// 按在线算，既不发离线推送、用户也看不到消息。只对 iOS / Android 生效（接入文档 §5.20）。
  final bool disconnectInBackground;
}

/// 前后台切换的监听，一次登录一个。
class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.onChange);
  final void Function(AppLifecycleState) onChange;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => onChange(state);
}

/// 一次登录的全部状态，登出整套作废：换号后旧账号的在途请求、回调都落不到新账号上。
class _Session {
  _Session({
    required this.me,
    required this.store,
    required this.tokens,
    required this.api,
  });

  final String me;
  final SessionStore store;
  final TokenManager tokens;
  final ImApi api;
  late final ImSync sync;
  late final ImSender sender;
  late final FriendBook friends;
  ImRealtime? rt;
  StreamSubscription<ImRealtimeEvent>? rtSub;
  String? rtToken;
  bool kicked = false;

  /// 本次登录已登记过推送设备（每次登录连上后登记一次，失败下次连上再试）。
  bool pushRegistered = false;

  /// App 在后台：在途的连接、换令牌回来后都不再连。
  bool background = false;
  _Lifecycle? lifecycle;

  /// 连续 3500 换令牌重连的次数，连上后清零；到上限就停（防止 provider 一直给坏令牌时死循环）。
  int authRetries = 0;

  /// 正在输入的会话 → 到期计时器。
  final Map<int, Timer> typingTimers = {};

  /// 会话 → 上次告诉对方「正在输入」的时间，按 3 秒节流。
  final Map<int, DateTime> typingSent = {};

  /// 本次登录已用标已读上报到的 seq。不能只看 readSeq：一键清未读会把它推满，
  /// 之后打开聊天若不再上报，对方就永远看不到「已读」。
  final Map<int, int> reportedRead = {};
}

class GuokitIm {
  GuokitIm(this.config)
    : _store = config.store ?? createDefaultStore(),
      _client = config.httpClient ?? http.Client();

  final ImConfig config;
  final ImStore _store;

  /// 各次登录的接口层共用。
  final http.Client _client;

  final _newMessage = StreamController<ImMessage>.broadcast();
  final _messageUpdated = StreamController<ImMessage>.broadcast();
  final _conversations = StreamController<List<ImConversation>>.broadcast();
  final _totalUnreadCtrl = StreamController<int>.broadcast();
  final _connection = StreamController<ImConnectionState>.broadcast();
  final _kickedOut = StreamController<void>.broadcast();
  final _typing = StreamController<ImTyping>.broadcast();
  final _sendProgress = StreamController<ImSendProgress>.broadcast();
  final _friendRequest = StreamController<ImFriendRequest>.broadcast();
  final _friendsChanged = StreamController<List<ImFriend>>.broadcast();
  final _friendGroupsChanged = StreamController<void>.broadcast();
  final _groupChanged = StreamController<ImGroupChange>.broadcast();

  _Session? _s;
  int _totalUnread = 0;
  ImConnectionState _state = ImConnectionState.disconnected;

  /// 同一用户的登录还没完成时，再调 login 共用它。
  Future<void>? _loggingIn;
  String? _loggingUser;

  /// 每次登录、登出自增，用来认出「我已被更新的一次取代」。
  int _gen = 0;

  /// 开库、关库的串行队列，见 [_serial]。
  Future<void> _storeOps = Future<void>.value();

  /// 正在登出（或登出收尾失败）的用户。
  String? _closing;

  static const int _maxAuthRetries = 2;

  /// 推送设备，登出后仍保留：下次登录连上后自动登记。
  ({String deviceId, String platform, String? appVersion})? _pushDevice;

  /// 登出时没解绑掉的设备（内存一份，io 平台另落盘一份）。
  PendingUnbind? _pending;
  bool _pendingLoaded = false;

  /// 登出时发出的解绑还没回来：下次登记前要等它，否则同一账号重登时它晚到会删掉刚登记的设备。
  Future<void>? _unbinding;

  /// 补发解绑用的接口层：不挂在任何一次登录上，登出时不作废。
  late final ImApi _detachedApi = ImApi(
    baseUrl: config.baseUrl,
    tokens: TokenManager(() => throw StateError('补发解绑不换令牌')),
    client: _client,
  );

  // ---------------- 状态与事件 ----------------

  /// 当前登录用户，未登录为 null。
  String? get currentUserId => _s?.me;

  /// 当前总未读（各非免打扰会话 [ImConversation.unread] 之和，群变动消息不计）。
  int get totalUnread => _totalUnread;

  ImConnectionState get connectionState => _state;

  /// 新入库的消息：别人发来的，以及本人在其他设备发出的。本设备发出的、已撤回的不走这里。
  Stream<ImMessage> get onNewMessage => _newMessage.stream;

  /// 本地消息变化：发送中 → 成功 / 失败 / 被拒收；图片、语音、文件、视频换新链接；
  /// 变成已撤回（[ImMessage.isRecalled]，不分本人与对方，App 在这里清掉已下载的附件）。
  Stream<ImMessage> get onMessageUpdated => _messageUpdated.stream;

  /// 会话列表快照：置顶会话在前（按置顶时间倒序），其余按最后消息时间倒序。
  Stream<List<ImConversation>> get onConversationsChanged =>
      _conversations.stream;

  /// 总未读；登录时先推一次初始值，之后变化才推。
  Stream<int> get onTotalUnreadChanged => _totalUnreadCtrl.stream;

  Stream<ImConnectionState> get onConnectionChanged => _connection.stream;

  /// 被封禁或踢下线。SDK 已停止重连，App 应走登出。
  Stream<void> get onKickedOut => _kickedOut.stream;

  /// 对方「正在输入」的变化；约 6 秒没有新的、或收到他的消息时自动收起。
  Stream<ImTyping> get onTyping => _typing.stream;

  /// 图片、语音、文件、视频的上传进度（不含视频封面），只报正在传的；结果看 [onMessageUpdated]。
  /// 换令牌重传时从头计。Flutter Web 上会直接跳到 100%：浏览器里先读完整个请求体才发。
  Stream<ImSendProgress> get onSendProgress => _sendProgress.stream;

  /// 有人向我发了好友申请。
  Stream<ImFriendRequest> get onFriendRequest => _friendRequest.stream;

  /// 好友快照（按 userId 升序）：推送、本设备操作、对账后都会发。
  Stream<List<ImFriend>> get onFriendsChanged => _friendsChanged.stream;

  /// 分组有增删改，请重拉 [friendGroups]。
  Stream<void> get onFriendGroupsChanged => _friendGroupsChanged.stream;

  /// 收到群变动消息（`group_tip`）：本地会话的群信息已就地更新，群资料、成员页按需重拉。
  Stream<ImGroupChange> get onGroupChanged => _groupChanged.stream;

  /// 同步队列排空时完成。
  @visibleForTesting
  Future<void> get idle => _s?.sync.idle ?? Future<void>.value();

  // ---------------- 登录 / 登出 ----------------

  /// 打开该用户本地库 → 推一次本地快照与总未读初始值 → 取令牌 → 连接；连上后自动对账。
  ///
  /// 不等对账完成就返回。取令牌失败不抛异常：provider 抛 [ImKickedOutException] 走 [onKickedOut]，
  /// 抛其他异常报 `disconnected`；本地数据照常可读。已登录同一用户且已断开时再调一次即重连。
  Future<void> login(String userId) {
    final pending = _loggingIn;
    if (pending != null && _loggingUser == userId) return pending;
    late final Future<void> f;
    f = _login(userId).whenComplete(() {
      if (identical(_loggingIn, f)) _loggingIn = null;
    });
    _loggingUser = userId;
    return _loggingIn = f;
  }

  Future<void> _login(String userId) async {
    final cur = _s;
    if (cur != null && cur.me == userId && !cur.kicked) {
      if (_state == ImConnectionState.disconnected) {
        cur.authRetries = 0; // App 主动重连，3500 重试次数重新算
        await _connect(cur);
      }
      return;
    }
    final gen = ++_gen;
    if (cur != null) await _close(cur, clearCache: false);
    // 打开失败直接抛，状态保持未登录。开库前后各核一次：被更新的登录 / 登出取代的不再继续。
    final s = await _serial(() async {
      if (gen != _gen) return null;
      await _store.open(userId);
      if (gen != _gen) {
        await _store.close();
        return null;
      }
      return _s = _newSession(userId);
    });
    if (s == null) return;
    await _emitSnapshot(s, forceTotal: true);
    await _connect(s);
  }

  _Session _newSession(String me) {
    final tokens = TokenManager(config.tokenProvider);
    final s = _Session(
      me: me,
      store: SessionStore(_store),
      tokens: tokens,
      api: ImApi(baseUrl: config.baseUrl, tokens: tokens, client: _client),
    );
    // 下面的回调都先核会话：登出后不再发事件。
    s.sync = ImSync(
      api: s.api,
      store: s.store,
      me: me,
      onNewMessage: (m) {
        if (!_live(s)) return;
        if (!m.isSelf) _stopTyping(s, m.conversationId!, m.from);
        _newMessage.add(m);
      },
      onMessageUpdated: (m) => _updated(s, m),
      onChanged: () => _emitSnapshot(s),
      onError: (e) {
        if (e is ImKickedOutException) _kick(s);
      },
      onTyping: (id, from, ttl) => _showTyping(s, id, from, ttl),
      onFriendPush: (ev) => _onFriendPush(s, ev),
      onGroupTip: (m) {
        if (!_live(s)) return;
        final t = m.content;
        _groupChanged.add(
          ImGroupChange(
            conversationId: m.conversationId!,
            groupId: m.groupId ?? '',
            action: '${t['action'] ?? ''}',
            operator: '${t['operator'] ?? ''}',
            targets: [
              for (final u in (t['targets'] as List?) ?? const []) '$u',
            ],
            message: m,
          ),
        );
      },
    );
    s.friends = FriendBook(
      api: s.api,
      store: s.store,
      onFriends: (list) {
        if (_live(s)) _friendsChanged.add(list);
      },
      onConversations: () => _emitSnapshot(s),
      onKickedOut: () => _kick(s),
    );
    s.sender = ImSender(
      api: s.api,
      store: s.store,
      sync: s.sync,
      me: me,
      onUpdated: (m) => _updated(s, m),
      onSnapshot: () => _emitSnapshot(s),
      onKickedOut: () => _kick(s),
      onProgress: (p) {
        if (_live(s)) _sendProgress.add(p);
      },
    );
    _watchLifecycle(s);
    return s;
  }

  /// 断开、清令牌、关闭本地库。[clearCache] 为 true 时删除该用户本地库。
  /// 还没返回的调用抛 [StateError]，还在发的消息以 failed / `UNKNOWN` 完成、不发事件。
  ///
  /// 还没完成的 [login] 一并取消，那次调用正常返回但不会登录上。
  Future<void> logout({bool clearCache = false}) =>
      _logout(clearCache: clearCache, unbindPush: true);

  Future<void> _logout({required bool clearCache, required bool unbindPush}) {
    _gen++;
    _loggingIn = null;
    final s = _s;
    if (s != null) {
      if (unbindPush) _unbindOnLogout(s);
      return _close(s, clearCache: clearCache);
    }
    // 上一次登出还在收尾（或收尾失败）：等它，要清缓存的接着清。
    final left = _closing;
    if (!clearCache || left == null) return _serial(() async {});
    return _serial(() async {
      await _store.deleteAll(left);
      if (_closing == left) _closing = null;
    });
  }

  /// 先整套作废（同步），再排队断连接、关库。
  Future<void> _close(_Session s, {required bool clearCache}) {
    _s = null;
    _closing = s.me;
    _unwatchLifecycle(s);
    s.sync.close();
    s.friends.close();
    s.api.invalidate();
    s.store.invalidate();
    s.tokens.clear();
    for (final t in s.typingTimers.values) {
      t.cancel();
    }
    return _serial(() async {
      try {
        await _closeRealtime(s);
        if (clearCache) {
          await _store.deleteAll(s.me);
        } else {
          await _store.close();
        }
        if (_closing == s.me) _closing = null;
      } finally {
        if (_totalUnread != 0) {
          _totalUnread = 0;
          _totalUnreadCtrl.add(0);
        }
        _setState(ImConnectionState.disconnected);
      }
    });
  }

  /// 开库、关库、删库一个接一个：并发会把别的账号刚打开的库关掉或换掉。
  Future<T> _serial<T>(Future<T> Function() f) {
    final r = _storeOps.then((_) => f());
    _storeOps = r.then((_) {}, onError: (Object _) {});
    return r;
  }

  static Future<void> _closeRealtime(_Session s) async {
    final rt = s.rt;
    s.rt = null;
    await s.rtSub?.cancel();
    s.rtSub = null;
    if (rt == null) return;
    try {
      await rt.close();
    } catch (_) {}
  }

  /// 登出并关闭全部事件流与 HTTP 客户端，之后不能再用。不解绑推送设备：销毁实例不等于用户登出。
  Future<void> dispose() async {
    await _logout(clearCache: false, unbindPush: false);
    if (config.httpClient == null) _client.close();
    for (final c in [
      _newMessage,
      _messageUpdated,
      _conversations,
      _totalUnreadCtrl,
      _connection,
      _kickedOut,
      _typing,
      _sendProgress,
      _friendRequest,
      _friendsChanged,
      _friendGroupsChanged,
      _groupChanged,
    ]) {
      await c.close();
    }
  }

  // ---------------- 离线推送 ----------------

  /// 把阿里云推送的 deviceId 交给 SDK（接入文档 §5.20）。SDK 记住它，在每次登录连上后自动登记、
  /// [logout] 时自动解绑；没登录时只记不发。[platform] 为 `android` 或 `ios`。
  ///
  /// 已登录且已连上时立刻登记，接口失败照常抛出（下次连上会自动重试）。
  Future<void> registerPushDevice({
    required String deviceId,
    required String platform,
    String? appVersion,
  }) async {
    final id = deviceId.trim();
    if (id.isEmpty || id.length > 128) {
      throw ArgumentError.value(deviceId, 'deviceId', '必填，最长 128');
    }
    if (platform != 'android' && platform != 'ios') {
      throw ArgumentError.value(platform, 'platform', '只能是 android 或 ios');
    }
    _pushDevice = (deviceId: id, platform: platform, appVersion: appVersion);
    final s = _s;
    if (s == null || s.kicked || _state != ImConnectionState.connected) return;
    await _registerPush(s, rethrowErrors: true);
  }

  /// 解绑并忘掉推送设备（用户在 App 里关掉通知时用）。登出不用调，[logout] 会自动解绑。
  Future<void> unregisterPushDevice() async {
    final dev = _pushDevice;
    _pushDevice = null;
    final s = _s;
    if (dev == null || s == null || s.kicked) return;
    s.pushRegistered = false;
    await _call((s) => s.api.unregisterDevice(dev.deviceId));
  }

  Future<void> _registerPush(_Session s, {bool rethrowErrors = false}) async {
    final dev = _pushDevice;
    if (dev == null || !_live(s) || s.kicked) return;
    s.pushRegistered = true;
    try {
      // 先补上次登出没解绑掉的：顺序不能反，同一账号重登后再拿旧令牌去删会删掉刚登记的设备。
      await _flushPendingUnbind();
      if (!_live(s) || s.kicked || !identical(_pushDevice, dev)) return;
      await s.api.registerDevice(
        platform: dev.platform,
        deviceId: dev.deviceId,
        appVersion: dev.appVersion,
      );
    } catch (e) {
      if (_live(s)) s.pushRegistered = false;
      if (e is ImKickedOutException) _kick(s);
      if (rethrowErrors) rethrow;
    }
  }

  /// 登出时解绑：同步取缓存的令牌另发一个请求，**不等待**——中间插 await，A 登出途中 B 登入
  /// 会把 B 的会话一起关掉。被踢的跳过（服务端已删设备），没取到过令牌的发不了。
  void _unbindOnLogout(_Session s) {
    final dev = _pushDevice;
    final token = s.tokens.cached?.token;
    if (dev == null || s.kicked || token == null || token.isEmpty) return;
    final p = (deviceId: dev.deviceId, token: token);
    _pending = p;
    _pendingLoaded = true;
    final prev = _unbinding ?? Future<void>.value();
    late final Future<void> f;
    f = prev
        .then((_) async {
          await writePendingUnbind(p);
          await _sendPendingUnbind(p);
        })
        .whenComplete(() {
          if (identical(_unbinding, f)) _unbinding = null;
        });
    _unbinding = f;
    unawaited(f);
  }

  /// 等在途的登出解绑，再补发还记着的那条。
  Future<void> _flushPendingUnbind() async {
    final inflight = _unbinding;
    if (inflight != null) await inflight;
    if (!_pendingLoaded) {
      _pendingLoaded = true;
      _pending ??= await readPendingUnbind();
    }
    final p = _pending;
    if (p != null) await _sendPendingUnbind(p);
  }

  /// 发一次解绑。成功或旧令牌已失效（401）就删记录；断网、超时、服务端出错留着下次再补。
  Future<void> _sendPendingUnbind(PendingUnbind p) async {
    var done = false;
    try {
      await _detachedApi.unregisterDeviceWith(p.token, p.deviceId);
      done = true;
    } on ImApiException catch (e) {
      done = e.httpStatus == 401;
    } catch (_) {}
    if (done && identical(_pending, p)) {
      _pending = null;
      await writePendingUnbind(null);
    }
  }

  // ---------------- 前后台 ----------------

  void _watchLifecycle(_Session s) {
    if (!config.disconnectInBackground) return;
    try {
      final binding = WidgetsBinding.instance;
      final l = _Lifecycle((st) => _onLifecycle(s, st));
      binding.addObserver(l);
      s.lifecycle = l;
      s.background = binding.lifecycleState == AppLifecycleState.paused;
    } catch (_) {
      // 没有 binding（纯 Dart 测试、后台 isolate）：不跟前后台。
    }
  }

  void _unwatchLifecycle(_Session s) {
    final l = s.lifecycle;
    s.lifecycle = null;
    if (l == null) return;
    try {
      WidgetsBinding.instance.removeObserver(l);
    } catch (_) {}
  }

  /// 只认 `paused`：Web 与桌面不会进这个状态，不断开。Android 打开选文件等外部页面也会断开再重连。
  void _onLifecycle(_Session s, AppLifecycleState st) {
    if (!_live(s)) return;
    if (st == AppLifecycleState.paused) {
      if (s.background) return;
      s.background = true;
      final rt = s.rt;
      if (rt != null) unawaited(rt.disconnect().catchError((Object _) {}));
      _setState(ImConnectionState.disconnected);
    } else if (st == AppLifecycleState.resumed && s.background) {
      s.background = false;
      if (s.kicked) return; // 被踢的不再连，否则状态卡在 connecting
      s.authRetries = 0;
      unawaited(_connect(s));
    }
  }

  @visibleForTesting
  void debugLifecycle(AppLifecycleState st) {
    final s = _s;
    if (s != null) _onLifecycle(s, st);
  }

  // ---------------- 会话与消息 ----------------

  /// 先返回本地快照，同时在后台排一次对账（结果经 [onConversationsChanged] 推出）。
  Future<List<ImConversation>> conversations() async {
    final s = _session();
    final list = await s.store.listConversations();
    unawaited(s.sync.reconcile());
    return list;
  }

  /// 只查本地。null 可能是还没会话，也可能是还没同步到；聊天页照样可以直接发消息。
  Future<ImConversation?> conversationWith(String peerId) =>
      _session().store.conversationByPeer(peerId);

  /// 只查本地的群会话（群号大小写不敏感）。
  Future<ImConversation?> conversationWithGroup(String groupId) =>
      _session().store.conversationByGroup(groupId);

  /// 发到群 [groupId] 的未确认消息，按 `createdAt` 升序，只查本地。
  Future<List<ImMessage>> pendingToGroup(String groupId) async {
    return (await _session().store.unconfirmedGroupMessages(groupId))
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// 发给 [peerId] 的未确认消息（发送中 / 失败 / 被拒收），按 `createdAt` 升序，只查本地。
  ///
  /// 会话建立前第一条消息就发失败时，[conversationWith] 为 null、[messages] 也取不到它；
  /// 聊天页这时调本方法显示这些消息，并可对 failed 的调 [resend]（rejected 不能重发）。已有会话时 [messages] 的最新一页已经附带它们。
  Future<List<ImMessage>> pendingTo(String peerId) async {
    return (await _session().store.unconfirmedMessages(peerId))
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  /// 按关键词搜本人能看到的消息：文字、文件名、位置的地点名与地址、custom 的 desc（接入文档 §5.19），新的在前。
  ///
  /// 传 [conversationId] 只搜这个会话；翻页把上次的 `nextCursor` 传回 [cursor]。撤回的、清空前的不会出现。
  /// **结果不写进本地消息库**（中间缺着的消息会打乱补拉起点）；点结果跳上下文用 [messages] 的 `before` / `after` 以这条为界往前、往后各拉一页。
  Future<ImSearchResult> searchMessages(
    String keyword, {
    int? conversationId,
    String? cursor,
    int limit = 20,
  }) => _call((s) async {
    final r = await s.api.searchMessages(
      keyword,
      conversationId: conversationId,
      cursor: cursor,
      limit: limit,
    );
    final items = <ImSearchHit>[];
    for (final it in r.items) {
      final conv = await s.store.getConversation(
        (it['conversation_id'] as num).toInt(),
      );
      items.add(
        ImSearchHit(
          conversation: conv,
          message: ImMessage.fromServer(
            it['message'] as Map,
            me: s.me,
            peerId: conv?.peer.userId,
          ),
        ),
      );
    }
    return ImSearchResult(items: items, nextCursor: r.nextCursor);
  });

  /// 按 seq 升序返回一页消息，本地优先，本地不连续或不足时从服务端补齐。
  ///
  /// - [before] 为空（或是未确认消息）：最新一页，末尾按 `createdAt` 追加发给该会话对方的未确认消息；
  ///   从没拉过的会话拉服务端最新一页并记下 `syncedSeq`；拉过但落后的先补拉追平。
  /// - [before] 非空：`seq < before.seq` 的 [limit] 条，不含未确认消息。
  /// - [after] 非空：`seq > after.seq` 的最早 [limit] 条（往后翻，如从搜索结果定位后往下滑），不含未确认消息；
  ///   返回不满 [limit] 条即已到最新。本地不连续或不满一页时向服务端拉 `after_seq`，拉到的写进本地库。
  ///
  /// [before] 与 [after] 只能传一个；[after] 必须是已确认消息（有 seq）。不满足抛 [ArgumentError]。
  Future<List<ImMessage>> messages(
    int conversationId, {
    ImMessage? before,
    ImMessage? after,
    int limit = 30,
  }) {
    if (after != null) {
      if (before != null) {
        throw ArgumentError('before 与 after 只能传一个');
      }
      final afterSeq = after.seq;
      if (afterSeq == null) {
        throw ArgumentError.value(after, 'after', '须为已确认消息（有 seq）');
      }
      return _messagesAfter(conversationId, afterSeq, limit);
    }
    return _messagesBefore(conversationId, before, limit);
  }

  Future<List<ImMessage>> _messagesAfter(
    int conversationId,
    int afterSeq,
    int limit,
  ) => _call((s) async {
    final store = s.store;
    // 清空记录后能看到的从 clearSeq + 1 起，与服务端口径一致。
    final conv = await store.getConversation(conversationId);
    final clearSeq = conv?.clearSeq ?? 0;
    final start = afterSeq > clearSeq ? afterSeq : clearSeq;
    final local = await store.messages(
      conversationId,
      afterSeq: start,
      limit: limit,
    );
    // 本地满一页且从 start + 1 起连续才直接用；不满一页一律问服务端——本地 maxSeq 可能是旧的，以服务端返回空为「到最新」。
    if (_completeAfter(local, limit, start)) return local;
    final r = await s.api.messages(
      conversationId,
      afterSeq: start,
      limit: limit,
    );
    await s.sync.ingest(conversationId, r.items, notify: false);
    return store.messages(conversationId, afterSeq: start, limit: limit);
  });

  static bool _completeAfter(List<ImMessage> l, int limit, int start) {
    if (l.length < limit || l.first.seq != start + 1) return false;
    for (var i = 1; i < l.length; i++) {
      if (l[i].seq != l[i - 1].seq! + 1) return false;
    }
    return true;
  }

  Future<List<ImMessage>> _messagesBefore(
    int conversationId,
    ImMessage? before,
    int limit,
  ) => _call((s) async {
    final sync = s.sync;
    final store = s.store;
    final beforeSeq = before?.seq;
    // 清空记录后，能看到的第一条是 clearSeq + 1。
    final conv = await store.getConversation(conversationId);
    final firstSeq = (conv?.clearSeq ?? 0) + 1;

    if (beforeSeq != null) {
      if (beforeSeq <= firstSeq) return <ImMessage>[];
      var local = await store.messages(
        conversationId,
        beforeSeq: beforeSeq,
        limit: limit,
      );
      if (!_complete(local, limit, firstSeq, beforeSeq: beforeSeq)) {
        final r = await s.api.messages(
          conversationId,
          beforeSeq: beforeSeq,
          limit: limit,
        );
        await sync.ingest(conversationId, r.items, notify: false);
        local = await store.messages(
          conversationId,
          beforeSeq: beforeSeq,
          limit: limit,
        );
      }
      return local;
    }

    var fetched = false;
    Future<void> fetchLatest() async {
      fetched = true;
      final r = await s.api.messages(conversationId, limit: limit);
      await sync.ingest(conversationId, r.items, notify: false);
      if (r.items.isNotEmpty && await store.syncedSeq(conversationId) == 0) {
        await store.setSyncedSeq(
          conversationId,
          (r.items.last['seq'] as num).toInt(),
        );
      }
    }

    final synced = await store.syncedSeq(conversationId);
    if (synced == 0) {
      await fetchLatest();
    } else if (conv != null && synced < conv.maxSeq) {
      await sync.pullAfter(conversationId, synced, notify: false);
    }
    var local = await store.messages(conversationId, limit: limit);
    if (!fetched && !_complete(local, limit, firstSeq)) {
      await fetchLatest();
      local = await store.messages(conversationId, limit: limit);
    }

    final now = await store.getConversation(conversationId);
    final group = now?.group;
    final pending = now == null
        ? <ImMessage>[]
        : (await (group != null
                ? store.unconfirmedGroupMessages(group.groupId)
                : store.unconfirmedMessages(now.peer.userId))
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt)));
    if (fetched || pending.isNotEmpty) await _emitSnapshot(s);
    return [...local, ...pending];
  });

  /// 本地这一页是否可直接用：seq 连续，条数够或已到能看到的第一条 [firstSeq]，翻历史时还要紧接 [beforeSeq]。
  static bool _complete(
    List<ImMessage> l,
    int limit,
    int firstSeq, {
    int? beforeSeq,
  }) {
    if (l.isEmpty) return false;
    for (var i = 1; i < l.length; i++) {
      if (l[i].seq != l[i - 1].seq! + 1) return false;
    }
    if (beforeSeq != null && l.last.seq != beforeSeq - 1) return false;
    return l.length >= limit || l.first.seq! <= firstSeq;
  }

  /// 标已读到该会话当前最大 seq，更新服务端并即时更新本地未读。
  /// 打开会话、会话打开着时收到新消息都要调：对方的「已读」只由它推进。
  Future<void> markRead(int conversationId) => _call((s) async {
    final conv = await s.store.getConversation(conversationId);
    if (conv == null ||
        (conv.readSeq >= conv.maxSeq &&
            (s.reportedRead[conversationId] ?? 0) >= conv.maxSeq)) {
      return;
    }
    final r = await s.api.markRead(conversationId, conv.maxSeq);
    s.reportedRead[conversationId] = conv.maxSeq;
    await s.store.setReadSeq(conversationId, r.readSeq, readCseq: r.readCseq);
    await _emitSnapshot(s);
  });

  /// 站点开关：能不能撤回、是否显示对方已读、能发多大的文件与视频。登录后取一次即可。
  Future<ImFeatures> features() => _call((s) => s.api.features());

  /// 撤回自己发的一条消息，双方都变成「已撤回」，经 [onMessageUpdated] 发出。需要 IM 服务端 v1.17.0 及以上。
  ///
  /// 未确认（发送中 / 失败）或别人发的抛 [ArgumentError]；没开启、超过时限抛 [ImApiException]
  /// （`IM_RECALL_NOT_ALLOWED`，直接显示 `message`）。与 `send*` 不同，失败会抛。
  Future<void> recall(ImMessage message) {
    final id = message.id;
    if (id == null || !message.isSelf) {
      throw ArgumentError('只能撤回自己已发送的消息');
    }
    return _call((s) async => s.sync.applyRecall(await s.api.recall(id)));
  }

  /// 告诉对方自己正在输入，输入框内容变化时调即可，SDK 按会话 3 秒节流。失败静默（旧服务端、断网、超频）。
  Future<void> sendTyping(int conversationId) async {
    final s = _session();
    final now = DateTime.now();
    final last = s.typingSent[conversationId];
    if (last != null && now.difference(last) < const Duration(seconds: 3)) {
      return;
    }
    s.typingSent[conversationId] = now;
    try {
      await s.api.typing(conversationId);
    } on ImKickedOutException {
      _kick(s);
    } catch (_) {
      // 提示性的，失败不打扰。
    }
  }

  /// 一键清全部未读。
  Future<void> markAllRead() => _call((s) async {
    await s.api.markAllRead();
    await s.store.markAllRead();
    await _emitSnapshot(s);
  });

  /// 置顶 / 取消置顶。超过 50 个、或会话不在列表里（已删除）时抛 [ImApiException]。多端同步。
  Future<void> setPinned(int conversationId, bool pinned) => _change(
    (api) => api.setConversationSettings(conversationId, pinned: pinned),
  );

  /// 开 / 关免打扰：会话自己的 `unread` 照常计数，但不计入总未读。多端同步。
  Future<void> setMuted(int conversationId, bool muted) => _change(
    (api) => api.setConversationSettings(conversationId, muted: muted),
  );

  /// 清空本人这一侧的记录：会话留在列表原位，预览为 null、未读为 0。对方与服务端的记录不受影响。
  /// 本设备还没发成功的消息（发送中 / 失败）不清。
  Future<void> clearConversation(int conversationId) =>
      _change((api) => api.clearConversation(conversationId));

  /// 删除会话：从列表消失，并清空本人这一侧的记录（含本设备没发成功的消息）。之后有新消息时会话会重新出现，
  /// 只能看到新消息；客服会话在坐席回复、欢迎语、转接提示、接待超时提示、评价邀请时也会这样重新出现。免打扰设置保留。
  Future<void> deleteConversation(int conversationId) =>
      _change((api) => api.deleteConversation(conversationId));

  /// 调会话设置写接口，返回的设置进同步队列应用到本地（顺带推快照）。
  Future<void> _change(
    Future<Map<String, dynamic>> Function(ImApi api) request,
  ) => _call((s) async => s.sync.applySettings(await request(s.api)));

  Future<void> block(String userId) => _call((s) => s.api.block(userId));

  Future<void> unblock(String userId) => _call((s) => s.api.unblock(userId));

  Future<({List<ImBlockItem> items, bool hasMore})> blocks({
    int? offset,
    int? limit,
  }) => _call((s) => s.api.blocks(offset: offset, limit: limit));

  /// 「添加朋友」查人：[q] 是对方完整的账号（user_id）或搜索号，大小写不敏感，不做昵称模糊搜索。
  /// 没找到返回 null；封禁、已注销的用户与网页访客也当搜不到。
  /// 每人每分钟 20 次、每天 300 次，超出抛 IM_RATE_LIMITED 的 [ImApiException]。服务端 ≥ v1.30.0。
  Future<ImUserSearchResult?> searchUser(String q) =>
      _call((s) => s.api.searchUser(q.trim()));

  /// 举报用户（接入文档 §5.16）。[reason] 取 [reportReasons] 之一；[messageIds] 是对方发的消息 id
  /// （最多 10 条，同一会话），作证据存快照；[block] 为 true 时同时拉黑。
  /// 对同一个人已有待处理的举报时返回原单（duplicated 为 true）。每人每天最多新建 20 张，超出是 IM_RATE_LIMITED。
  Future<({int reportId, bool duplicated})> report(
    String target,
    String reason, {
    String? detail,
    List<int>? messageIds,
    bool block = false,
  }) => _call(
    (s) => s.api.report(
      target,
      reason,
      detail: detail,
      messageIds: messageIds,
      block: block,
    ),
  );

  // ---------------- 好友 ----------------
  //
  // 好友只缓存在内存：冷启动为空，调过 friends() 后每次连上全量重拉一次（最多 6 个请求）。

  /// 先返回内存快照（按 userId 升序），同时在后台全量对账（结果经 [onFriendsChanged] 推出）。
  List<ImFriend> friends() {
    final s = _session();
    s.friends.used = true;
    unawaited(s.friends.reconcile());
    return s.friends.snapshot();
  }

  /// 只查内存缓存。
  ImFriend? friend(String userId) => _session().friends.get(userId);

  /// [box]：`in` 收到的（默认）、`out` 发出的；按最近更新时间倒序。待处理超过 30 天为 expired。
  Future<({List<ImFriendRequest> items, String? nextCursor})> friendRequests({
    String box = 'in',
    String? cursor,
    int? limit,
  }) => _call((s) => s.api.friendRequests(box, cursor: cursor, limit: limit));

  /// 加好友。status 为 `friend`（已经是或直接成为好友）或 `pending`（已发申请）。
  /// 被对方拉黑 IM_BLOCKED、对方不允许加 IM_FRIEND_ADD_DENIED、每天 50 条超出 IM_RATE_LIMITED，都抛 [ImApiException]。
  ///
  /// 从聊天里的个人名片点开加好友时把那条名片消息的 id 传给 [cardMessageId]，申请里会记下推荐人；
  /// 名片无效（已撤回、不是这个人、不在本人能看到的范围）抛 `VALIDATION`，对方关了「允许通过名片添加我」抛 IM_FRIEND_ADD_DENIED。
  Future<({String status, int? requestId})> addFriend(
    String target, {
    String? message,
    int? cardMessageId,
  }) => _call((s) async {
    final r = await s.api.addFriend(
      target,
      message: message,
      cardMessageId: cardMessageId,
    );
    if (r.status == 'friend' && s.friends.used) {
      unawaited(s.friends.reconcile()); // 推送会到，这里兜底
    }
    return r;
  });

  /// 同意申请，返回新好友。
  Future<ImFriend> acceptFriend(int requestId) => _call((s) async {
    final f = await s.api.acceptFriend(requestId);
    await s.friends.apply('added', f);
    return f;
  });

  /// 拒绝申请，不通知对方。
  Future<void> rejectFriend(int requestId) =>
      _call((s) => s.api.rejectFriend(requestId));

  /// 删除好友，只删我这一侧（对方列表里我还在）。
  Future<void> deleteFriend(String target) => _call((s) async {
    await s.api.deleteFriend(target);
    await s.friends.apply(
      'removed',
      s.friends.get(target) ?? ImFriend(userId: target),
    );
  });

  /// 改备注与分组：不传不改，[remark] 传空串清空，[groupIds] 传空列表移出全部分组。
  Future<ImFriend> setFriend(
    String target, {
    String? remark,
    List<int>? groupIds,
  }) => _call((s) async {
    final f = await s.api.setFriend(target, remark: remark, groupIds: groupIds);
    await s.friends.apply('updated', f);
    return f;
  });

  Future<List<ImFriendGroup>> friendGroups() =>
      _call((s) => s.api.friendGroups());

  Future<ImFriendGroup> createFriendGroup(String name) =>
      _call((s) => s.api.createFriendGroup(name));

  Future<ImFriendGroup> updateFriendGroup(int id, {String? name, int? sort}) =>
      _call((s) => s.api.updateFriendGroup(id, name: name, sort: sort));

  /// 删分组，好友不删；好友项里残留的这个 id 下次对账时去掉。
  Future<void> deleteFriendGroup(int id) => _call((s) async {
    await s.api.deleteFriendGroup(id);
    if (s.friends.used) unawaited(s.friends.reconcile());
  });

  /// 加好友方式：0 需要验证、1 任何人直接加、2 不允许任何人加。
  Future<void> setFriendAddPolicy(int policy) {
    if (policy < 0 || policy > 2) {
      throw ArgumentError.value(policy, 'policy', '只能是 0、1、2');
    }
    return _call((s) => s.api.setFriendAddPolicy(policy));
  }

  /// 是否允许别人凭我的个人名片加我（默认允许）。当前值见 [features] 的 `addByCard`。
  Future<void> setFriendAddByCard(bool allow) =>
      _call((s) => s.api.setFriendAddByCard(allow));

  void _onFriendPush(_Session s, Map<String, dynamic> ev) {
    if (!_live(s)) return;
    try {
      switch (ev['event']) {
        case 'friend_request':
          final r = ev['request'];
          if (r is Map) _friendRequest.add(ImFriendRequest.fromServer(r));
        case 'friend_changed':
          final f = ev['friend'];
          if (f is Map) {
            unawaited(
              s.friends.apply(
                ev['action'] as String? ?? '',
                ImFriend.fromServer(f),
              ),
            );
          }
        case 'friend_groups_changed':
          _friendGroupsChanged.add(null);
      }
    } catch (_) {
      // 推送处理不能抛出去。
    }
  }

  // ---------------- 群 ----------------
  //
  // 群资料与成员不缓存，每次调接口。群变动走 [onGroupChanged]（本地会话的群信息已就地更新）。需要 IM 服务端 v1.25.0 及以上。

  /// 建群：[members] 不含自己，≤50。跳过的人在 skipped 里（not_found / disabled / blocked / not_friend）。
  Future<({ImGroup group, List<ImGroupSkipped> skipped})> createGroup({
    String? name,
    String? avatarUrl,
    required List<String> members,
  }) => _call((s) async {
    final r = await s.api.createGroup(
      name: name,
      avatarUrl: avatarUrl,
      members: members,
    );
    unawaited(s.sync.reconcile());
    return r;
  });

  /// 群资料与我的角色；已退群也能看。
  Future<ImGroup> group(String groupId) => _call((s) => s.api.group(groupId));

  /// 改群资料与公告（群主、管理员），只改传了的。
  Future<ImGroup> updateGroup(
    String groupId, {
    String? name,
    String? avatarUrl,
    String? notice,
    bool? muteAll,
    bool? inviteAdminOnly,
  }) => _call(
    (s) => s.api.updateGroup(groupId, {
      'name': ?name,
      'avatar_url': ?avatarUrl,
      'notice': ?notice,
      'mute_all': ?muteAll,
      'invite_admin_only': ?inviteAdminOnly,
    }),
  );

  /// 解散（群主）。
  Future<void> dismissGroup(String groupId) =>
      _call((s) => s.api.dismissGroup(groupId));

  /// 在群成员，按进群先后翻页。
  Future<({List<ImGroupMember> items, String? nextCursor})> groupMembers(
    String groupId, {
    String? cursor,
    int? limit,
  }) => _call((s) => s.api.groupMembers(groupId, cursor: cursor, limit: limit));

  /// 拉人，≤50，直接进群。超人数上限抛 [ImApiException]（`IM_GROUP_FULL`）。
  Future<({List<String> added, List<ImGroupSkipped> skipped})> addGroupMembers(
    String groupId,
    List<String> userIds,
  ) => _call((s) => s.api.addGroupMembers(groupId, userIds));

  /// 移出：群主能移出任何人，管理员只能移出成员。
  Future<void> removeGroupMember(String groupId, String userId) =>
      _call((s) => s.api.removeGroupMember(groupId, userId));

  /// 设管理员（[role] 0 / 1，只有群主）或禁言（[muteMinutes] 0 解除，最多 43200）。
  Future<void> setGroupMember(
    String groupId,
    String userId, {
    int? role,
    int? muteMinutes,
  }) {
    if (role != null && role != 0 && role != 1) {
      throw ArgumentError.value(role, 'role', '只能是 0 或 1，转让群主用 transferGroup');
    }
    return _call(
      (s) => s.api.setGroupMember(
        groupId,
        userId,
        role: role,
        muteMinutes: muteMinutes,
      ),
    );
  }

  /// 退群；群主要先转让（只剩自己时等于解散）。
  Future<void> quitGroup(String groupId) =>
      _call((s) => s.api.quitGroup(groupId));

  /// 转让群主，原群主变成员。
  Future<void> transferGroup(String groupId, String userId) =>
      _call((s) => s.api.transferGroup(groupId, userId));

  // ---------------- 客服 ----------------

  /// 当前客服接待状态，用于客服会话页顶部的「排队中，前面还有 N 位」状态条。
  /// 服务端不推送，建议进入客服会话、收到客服新消息时各刷新一次。站点没装客服时抛 [ImApiException]。
  ///
  /// [serviceId] 是客服主体标识（`conversation.serviceId`），不传或空串是平台客服；
  /// 其他主体需要 IM 服务端 v1.20.0，旧服务端会忽略它、给平台客服的状态。
  Future<ImCsState> csState({String? serviceId}) =>
      _call((s) => s.api.csState(serviceId: serviceId));

  /// 转人工（只有平台客服支持），返回转完的状态（排队中或坐席接待中）；当前没有机器人接待时什么都不做，返回当前状态。
  /// 需要 IM 服务端 v1.12.0 及以上，旧服务端上抛 [ImApiException]。
  Future<ImCsState> handoffCs() => _call((s) => s.api.csHandoff());

  /// 评价一次已结束的接待。[sessionId] 取评价邀请消息（`custom`，`content['data']['kind'] == 'imcs_rating'`）
  /// 里的 `content['data']['session_id']`；[rating] 为 1–5、[comment] 去首尾空白后 ≤200 字，不满足抛 [ArgumentError]。
  /// 重复评价、评别人的或未结束的接待抛 [ImApiException]（`VALIDATION`「无法评价」），可把卡片置为已评价。
  /// 评语长度在这里先拦：服务端超长同样回 `VALIDATION`，不拦的话接入方会把没存上的评价当成已评价。
  Future<void> rateCs(int sessionId, int rating, {String? comment}) {
    if (rating < 1 || rating > 5) {
      throw ArgumentError.value(rating, 'rating', '评分须为 1–5');
    }
    if (comment != null && comment.trim().runes.length > 200) {
      throw ArgumentError.value(comment, 'comment', '评语不能超过 200 字');
    }
    return _call((s) => s.api.csRate(sessionId, rating, comment: comment));
  }

  static final _leavePhone = RegExp(r'^[0-9+\- ]{5,30}$');

  /// 没有坐席在时留联系方式（只有平台客服支持），把这次排队立刻转成留言，返回单号。[ImCsState.canLeave] 为 true 时再给用户表单；
  /// 留言内容不用另填，就是用户这次在会话里说的话。
  ///
  /// [phone] 与 [email] 至少填一项，都去首尾空白：称呼 ≤50 字，电话为 5–30 位数字、`+`、`-`、空格，
  /// 邮箱 ≤120 字节；不满足抛 [ArgumentError]，邮箱格式由服务端校验。
  ///
  /// 成功后这次排队结束（状态变 [ImCsStatus.none]），会收到一条带单号的系统消息，请再取一次 [csState]。
  /// 已经转成留言的再调，只更新那张单的联系方式。
  ///
  /// 抛 [ImApiException]：`VALIDATION`（有坐席在、还没说过话、留言已处理完、格式不对；没装工单或没开留言时
  /// `httpStatus` 为 404），直接显示 `message`；`IM_RATE_LIMITED` 是每小时 5 次，**不要按
  /// [ImApiException.isTemporary] 自动重试**；其余的提示稍后再试。需要 IM 服务端 v1.13.0 及以上。
  Future<String> leaveCs({String? name, String? phone, String? email}) {
    final n = name?.trim() ?? '';
    final p = phone?.trim() ?? '';
    final e = email?.trim() ?? '';
    if (p.isEmpty && e.isEmpty) {
      throw ArgumentError('电话与邮箱至少填一项');
    }
    if (n.runes.length > 50) {
      throw ArgumentError.value(name, 'name', '称呼不能超过 50 字');
    }
    if (p.isNotEmpty && !_leavePhone.hasMatch(p)) {
      throw ArgumentError.value(phone, 'phone', '电话须为 5–30 位数字、+、-、空格');
    }
    if (utf8.encode(e).length > 120) {
      throw ArgumentError.value(email, 'email', '邮箱不能超过 120 字节');
    }
    return _call((s) => s.api.csLeave(name: n, phone: p, email: e));
  }

  // ---------------- 发送 ----------------
  //
  // 都返回 `Future<ImMessage>`：本地「发送中」消息立即经 [onMessageUpdated] 发出，Future 在终态
  // （sent / failed / rejected）完成。**发送失败不抛异常**，看 `status` 与 `errorCode`（含义见 sender.dart）。
  // 只有未登录（StateError）、参数用错（ArgumentError / UnsupportedError）这类编程错误会抛。

  /// 发文本。发群消息时 [to] 传空串、[groupId] 传群号；[at] 只在群里有效（`@all` 为 @所有人，群主、管理员才能用）。
  /// 下面所有 send* 都有 [groupId]，规则相同。
  Future<ImMessage> sendText(
    String to,
    String text, {
    String? groupId,
    List<String>? at,
  }) => _session().sender.sendText(to, text, groupId: groupId, at: at);

  /// 按文件路径发图（iOS / Android）。Web 上抛 [UnsupportedError]，请用 [sendImageBytes]。
  Future<ImMessage> sendImage(String to, String filePath, {String? groupId}) =>
      _session().sender.sendImage(to, filePath, groupId: groupId);

  /// 按字节发图（Web 必须用这个）。
  Future<ImMessage> sendImageBytes(
    String to,
    Uint8List bytes, {
    String filename = 'image.jpg',
    String? groupId,
  }) => _session().sender.sendImageBytes(
    to,
    bytes,
    filename: filename,
    groupId: groupId,
  );

  /// 按文件路径发语音（iOS / Android），m4a（AAC）或 mp3，60 秒、2MB 以内。录音由 App 自己做。
  /// Web 上抛 [UnsupportedError]，请用 [sendVoiceBytes]。需要 IM 服务端 v1.17.0 及以上。
  Future<ImMessage> sendVoice(
    String to,
    String filePath,
    Duration duration, {
    String? groupId,
  }) => _session().sender.sendVoice(to, filePath, duration, groupId: groupId);

  /// 按字节发语音。
  Future<ImMessage> sendVoiceBytes(
    String to,
    Uint8List bytes,
    Duration duration, {
    String filename = 'voice.m4a',
    String? groupId,
  }) => _session().sender.sendVoiceBytes(
    to,
    bytes,
    duration,
    filename: filename,
    groupId: groupId,
  );

  /// 按文件路径发文件（iOS / Android），边读边传，不整个读进内存。[name] 缺省取路径里的文件名，
  /// 扩展名要和内容对得上（可发的类型见接入文档 §5.6）。大小上限先看 [features] 的 `fileMaxMb`，0 = 不能发。
  /// Web 上抛 [UnsupportedError]，请用 [sendFileBytes]。需要 IM 服务端 v1.19.0 及以上。
  Future<ImMessage> sendFile(
    String to,
    String filePath, {
    String? name,
    String? groupId,
  }) => _session().sender.sendFile(to, filePath, name: name, groupId: groupId);

  /// 按字节发文件。[name] 要带扩展名。
  Future<ImMessage> sendFileBytes(
    String to,
    Uint8List bytes, {
    required String name,
    String? groupId,
  }) =>
      _session().sender.sendFileBytes(to, bytes, name: name, groupId: groupId);

  /// 按文件路径发视频（iOS / Android），边读边传。只收 mp4 与 mov，发送前请转成 H.264 的 MP4，
  /// HEVC（iPhone 默认拍的）很多浏览器放不了。大小上限先看 [features] 的 `videoMaxMb`，0 = 不能发。
  ///
  /// [duration] 1 秒–1 小时，[width] / [height] 1–20000，越界抛 [ArgumentError]；[coverBytes] 是封面图片，由 App 自己截。
  /// 封面只在内存里：还没传上去进程就退出的，重发时不带封面；服务端不收的封面直接不带。
  /// Web 上抛 [UnsupportedError]，请用 [sendVideoBytes]。需要 IM 服务端 v1.19.0 及以上。
  Future<ImMessage> sendVideo(
    String to,
    String filePath, {
    required Duration duration,
    required int width,
    required int height,
    Uint8List? coverBytes,
    String? groupId,
  }) => _session().sender.sendVideo(
    to,
    filePath,
    duration: duration,
    width: width,
    height: height,
    coverBytes: coverBytes,
    groupId: groupId,
  );

  /// 按字节发视频。
  Future<ImMessage> sendVideoBytes(
    String to,
    Uint8List bytes, {
    required Duration duration,
    required int width,
    required int height,
    Uint8List? coverBytes,
    String filename = 'video.mp4',
    String? groupId,
  }) => _session().sender.sendVideoBytes(
    to,
    bytes,
    duration: duration,
    width: width,
    height: height,
    coverBytes: coverBytes,
    filename: filename,
    groupId: groupId,
  );

  /// 发位置。
  Future<ImMessage> sendLocation(
    String to,
    double lat,
    double lng, {
    String? name,
    String? address,
    String? groupId,
  }) => _session().sender.sendLocation(
    to,
    lat,
    lng,
    name: name,
    address: address,
    groupId: groupId,
  );

  /// 发个人名片：只传被分享人的 [userId]，昵称头像由服务端补发送时的快照。单聊给 [to]，群聊给 [groupId]。
  /// 只能发自己或自己好友的名片，否则 rejected（`VALIDATION`）；客服会话不支持。收到的用 [ImMessage.userCard] 解析。
  Future<ImMessage> sendUserCard(String to, String userId, {String? groupId}) =>
      _session().sender.sendUserCard(to, userId, groupId: groupId);

  /// 发自定义消息。[data] 必须是 JSON 对象，[desc] 用于会话预览与离线推送文字。
  Future<ImMessage> sendCustom(
    String to,
    Map<String, dynamic> data,
    String desc, {
    String? groupId,
  }) => _session().sender.sendCustom(to, data, desc, groupId: groupId);

  /// 重发 failed 消息，沿用原 clientMsgId。传入非 failed（含 rejected）抛 [ArgumentError]。
  Future<ImMessage> resend(ImMessage failed) =>
      _session().sender.resend(failed);

  /// 图片可用地址：外链图原样返回；上传图链接过期（取得超过 20 小时或为空）时重拉这条消息，
  /// 更新本地并发 [onMessageUpdated] 后返回新地址；重拉失败返回旧地址。非图片返回 null。
  /// 未确认（发送中 / 失败）的上传图返回上传时拿到的临时链接（约 24 小时有效），按路径发的图优先用 `localPath`。
  Future<String?> imageUrl(ImMessage message) =>
      _session().sender.imageUrl(message);

  /// 语音可用地址，规则同 [imageUrl]；非语音返回 null。播放由 App 自己做。
  Future<String?> voiceUrl(ImMessage message) =>
      _session().sender.voiceUrl(message);

  /// 文件下载地址（强制下载、带原文件名），规则同 [imageUrl]；非文件返回 null。下载由 App 自己做。
  Future<String?> fileUrl(ImMessage message) =>
      _session().sender.fileUrl(message);

  /// 视频可用地址，规则同 [imageUrl]；非视频返回 null。播放由 App 自己做。
  Future<String?> videoUrl(ImMessage message) =>
      _session().sender.videoUrl(message);

  /// 视频封面可用地址，规则同 [imageUrl]；非视频、没有封面返回 null。
  Future<String?> videoCoverUrl(ImMessage message) =>
      _session().sender.videoCoverUrl(message);

  // ---------------- 内部 ----------------

  void _showTyping(_Session s, int conversationId, String from, Duration ttl) {
    if (!_live(s)) return;
    s.typingTimers.remove(conversationId)?.cancel();
    s.typingTimers[conversationId] = Timer(
      ttl,
      () => _stopTyping(s, conversationId, from),
    );
    _typing.add(
      ImTyping(conversationId: conversationId, from: from, active: true),
    );
  }

  void _stopTyping(_Session s, int conversationId, String from) {
    final t = s.typingTimers.remove(conversationId);
    if (t == null) return;
    t.cancel();
    if (!_live(s)) return;
    _typing.add(
      ImTyping(conversationId: conversationId, from: from, active: false),
    );
  }

  bool _live(_Session s) => identical(_s, s);

  _Session _session() => _s ?? (throw StateError('GuokitIm 未登录'));

  void _updated(_Session s, ImMessage m) {
    if (_live(s)) _messageUpdated.add(m);
  }

  /// HTTP 调用统一入口：换令牌时 provider 抛 [ImKickedOutException] 先走 [onKickedOut] 再上抛。
  Future<T> _call<T>(Future<T> Function(_Session s) f) async {
    final s = _session();
    try {
      return await f(s);
    } on ImKickedOutException {
      _kick(s);
      rethrow;
    }
  }

  void _setState(ImConnectionState s) {
    if (_state == s) return;
    _state = s;
    _connection.add(s);
  }

  /// 期间登出了就什么都不发。
  Future<void> _emitSnapshot(_Session s, {bool forceTotal = false}) async {
    if (!_live(s)) return;
    final list = await s.store.listConversations();
    if (!_live(s)) return;
    final total = await s.store.totalUnread();
    if (!_live(s)) return;
    _conversations.add(list);
    if (forceTotal || total != _totalUnread) {
      _totalUnread = total;
      _totalUnreadCtrl.add(total);
    }
  }

  Future<void> _connect(_Session s) async {
    if (!_live(s) || s.background) return;
    _setState(ImConnectionState.connecting);
    final String token;
    try {
      token = await s.tokens.current();
    } on ImKickedOutException {
      _kick(s);
      return;
    } catch (_) {
      if (_live(s)) _setState(ImConnectionState.disconnected);
      return;
    }
    if (!_live(s) || s.kicked) return;
    if (s.background) {
      _setState(ImConnectionState.disconnected);
      return;
    }
    var rt = s.rt;
    if (rt == null) {
      final factory = config.realtimeFactory ?? CentrifugeRealtime.new;
      rt = s.rt = factory(imWebSocketUrl(config.baseUrl), token);
      s.rtSub = rt.events.listen((e) => _onRealtime(s, e));
    } else {
      rt.setToken(token);
    }
    s.rtToken = token;
    try {
      await rt.connect();
    } catch (_) {
      if (_live(s)) _setState(ImConnectionState.disconnected);
    }
  }

  void _onRealtime(_Session s, ImRealtimeEvent e) {
    if (!_live(s) || s.kicked) return;
    try {
      switch (e) {
        case ImRealtimeConnecting():
          _setState(ImConnectionState.connecting);
        case ImRealtimeConnected():
          s.authRetries = 0;
          _setState(ImConnectionState.connected);
          unawaited(s.sync.reconcile());
          if (s.friends.used) unawaited(s.friends.reconcile());
          if (!s.pushRegistered && _pushDevice != null) {
            unawaited(_registerPush(s));
          }
        case ImRealtimeDisconnected(:final code):
          if (code == 3503) {
            _kick(s);
          } else if (code == 3500) {
            unawaited(_reauth(s));
          } else {
            _setState(ImConnectionState.disconnected);
          }
        case ImRealtimePublication(:final data):
          unawaited(s.sync.handlePush(data));
      }
    } catch (_) {
      // 事件处理不能抛出去。
    }
  }

  /// 3500：换令牌（单次）后 setToken + connect。3500 不触发 centrifuge 的 getToken，要手动做。
  Future<void> _reauth(_Session s) async {
    if (s.authRetries >= _maxAuthRetries) {
      // 缓存里还是刚被拒的令牌，丢掉它：否则再调 login 时 _connect 会拿它连、又收 3500，
      // 永远不再调 provider。别的请求已换过新令牌时缓存不等于 rtToken，保留。
      if (s.rtToken != null && s.tokens.cached?.token == s.rtToken) {
        s.tokens.clear();
      }
      _setState(ImConnectionState.disconnected);
      return;
    }
    s.authRetries++;
    _setState(ImConnectionState.connecting);
    try {
      final t = await s.tokens.refresh(stale: s.rtToken);
      final rt = s.rt;
      if (!_live(s) || s.kicked || rt == null) return;
      if (s.background) {
        _setState(ImConnectionState.disconnected);
        return;
      }
      s.rtToken = t;
      rt.setToken(t);
      await rt.connect();
    } on ImKickedOutException {
      _kick(s);
    } catch (_) {
      if (_live(s)) _setState(ImConnectionState.disconnected);
    }
  }

  /// 被封 / 被踢：停止重连，不再调 provider，发 [onKickedOut]。本地库保持打开，等 App 调 [logout]。
  void _kick(_Session s) {
    if (!_live(s) || s.kicked) return;
    s.kicked = true;
    _setState(ImConnectionState.disconnected);
    _kickedOut.add(null);
    final rt = s.rt;
    if (rt != null) unawaited(rt.disconnect().catchError((Object _) {}));
  }
}
