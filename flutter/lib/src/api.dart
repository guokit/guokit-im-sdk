/// IM 客户端 HTTP 接口（接入文档 §5）。
///
/// 只做传输：拼前缀、带令牌、解析响应包、401 换令牌重试一次。
/// 返回值约定：
/// - 不依赖当前用户就能解析的，直接转模型：[ImApi.me] → [ImPeer]、
///   [ImApi.conversations] → [ImConversation]、[ImApi.blocks] → [ImBlockItem]；
/// - 消息相关（[ImApi.sendMessage]、[ImApi.messages]）返回服务端原始 Map，
///   因为推导 `to` 需要当前用户与会话对方，由上层调 `ImMessage.fromServer`。
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'errors.dart';
import 'models.dart';
import 'token.dart';

typedef _Build = FutureOr<http.BaseRequest> Function(String token);

/// 要上传的内容：字节数与取流的方法。每次尝试（含换令牌重发）都重新取，流只能读一次。
typedef ImUploadBody = ({int length, Stream<List<int>> stream});

class ImApi {
  ImApi({
    required String baseUrl,
    required TokenManager tokens,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.uploadTimeout = const Duration(seconds: 60),
    this.mediaUploadTimeout = const Duration(minutes: 5),
  }) : _base = baseUrl.endsWith('/')
           ? baseUrl.substring(0, baseUrl.length - 1)
           : baseUrl,
       _tokens = tokens,
       _client = client ?? http.Client(),
       _ownsClient = client == null;

  static const String _prefix = '/api/im/v1';

  /// 客服接口前缀（接入文档 §10.4、§10.5），鉴权与 IM 客户端接口相同。
  static const String _csPrefix = '/api/imcs/v1';

  final String _base;
  final TokenManager _tokens;
  final http.Client _client;
  final bool _ownsClient;

  /// 单次请求（发出到读完响应体）的超时，超时抛 `ImApiException('NETWORK', …, 0)`。
  final Duration timeout;

  /// 上传图片的超时：图片最大 8MB，慢网下 15 秒不够。
  final Duration uploadTimeout;

  /// 上传文件、视频的超时。超时只是不再等，底层请求不中断。
  final Duration mediaUploadTimeout;

  /// `GET /me`：当前用户，可用作令牌自检。
  Future<ImPeer> me() async =>
      ImPeer.fromServer(await _json('GET', '/me') as Map);

  /// `GET /me` 的站点开关。
  Future<ImFeatures> features() async =>
      ImFeatures.fromServer(await _json('GET', '/me') as Map);

  /// `POST /messages/{id}/recall`：撤回，返回撤回后的消息对象（原始 Map）。
  Future<Map<String, dynamic>> recall(int messageId) async =>
      _asMap(await _json('POST', '/messages/$messageId/recall'));

  /// `GET /recalls`：撤回增量一页，`items` 每项含 `conversation_id` / `message_id` / `seq` / `message`。
  Future<({List<Map<String, dynamic>> items, String nextCursor, bool hasMore})>
  recalls({String? cursor, int? limit}) async {
    final d = _asMap(
      await _json(
        'GET',
        '/recalls',
        query: {
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    return (
      items: [for (final e in d['items'] as List) _asMap(e)],
      nextCursor: d['next_cursor'] as String,
      hasMore: d['has_more'] as bool,
    );
  }

  /// `GET /messages/search`：搜消息一页，`items` 每项含 `conversation_id` 与服务端原始 `message`。
  Future<({List<Map<String, dynamic>> items, String? nextCursor})>
  searchMessages(
    String keyword, {
    int? conversationId,
    String? cursor,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '/messages/search',
        query: {
          'keyword': keyword,
          if (conversationId != null) 'conversation_id': '$conversationId',
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    final next = d['next_cursor'] as String?;
    return (
      items: [for (final e in d['items'] as List) _asMap(e)],
      nextCursor: next == null || next.isEmpty ? null : next,
    );
  }

  /// `POST /conversations/{id}/typing`：正在输入。
  Future<void> typing(int conversationId) =>
      _json('POST', '/conversations/$conversationId/typing');

  /// `POST /messages`：发消息，返回服务端消息对象（原始 Map）。
  ///
  /// 业务失败（`IM_USER_NOT_FOUND` / `IM_BLOCKED` / `IM_RATE_LIMITED` 等）抛 [ImApiException]，
  /// 状态映射交给发送层（spec §3.5）。
  ///
  /// 发群消息时 [to] 传空串、[groupId] 传群号。
  Future<Map<String, dynamic>> sendMessage({
    required String to,
    required String type,
    required Map<String, dynamic> content,
    required String clientMsgId,
    String? groupId,
  }) async => _asMap(
    await _json(
      'POST',
      '/messages',
      body: {
        if (groupId != null) 'group_id': groupId else 'to': to,
        'type': type,
        'content': content,
        'client_msg_id': clientMsgId,
      },
    ),
  );

  /// `POST /upload`：上传图片、语音、文件或视频（multipart 字段 `file`，[kind] 为 `image` / `voice` / `file` / `video`）。
  /// 服务端按内容识别格式，文件另核 [filename] 的扩展名与内容对得上。
  ///
  /// [open] 每次尝试都调一次，抛的异常原样上抛。[onProgress] 报已交给系统的字节数与总字节数，换令牌重发时从头计；
  /// Web 上不可靠：浏览器里 `http` 包先读完整个请求体才发，会直接跳到 100%。
  Future<({int attachmentId, String url, String ticket})> upload(
    Future<ImUploadBody> Function() open,
    String filename, {
    String kind = 'image',
    void Function(int sent, int total)? onProgress,
  }) async {
    final d = _asMap(
      await _send(
        (token) async {
          final body = await open();
          var sent = 0;
          return http.MultipartRequest('POST', _uri('/upload'))
            ..headers['Authorization'] = 'Bearer $token'
            ..fields['kind'] = kind
            ..files.add(
              http.MultipartFile(
                'file',
                onProgress == null
                    ? body.stream
                    : body.stream.map((chunk) {
                        sent += chunk.length;
                        onProgress(sent, body.length);
                        return chunk;
                      }),
                body.length,
                filename: filename,
              ),
            );
        },
        timeout: kind == 'file' || kind == 'video'
            ? mediaUploadTimeout
            : uploadTimeout,
      ),
    );
    return (
      attachmentId: (d['attachment_id'] as num).toInt(),
      url: d['url'] as String,
      ticket: d['ticket'] as String,
    );
  }

  /// `GET /conversations`：会话列表一页。[nextCursor] 为 null 表示没有下一页（服务端回的是空串）。
  Future<({List<ImConversation> items, String? nextCursor})> conversations({
    String? cursor,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '/conversations',
        query: {
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    final next = d['next_cursor'] as String?;
    return (
      items: [
        for (final e in d['items'] as List) ImConversation.fromServer(e as Map),
      ],
      nextCursor: (next == null || next.isEmpty) ? null : next,
    );
  }

  /// `GET /unread`：总未读。
  Future<int> unread() async =>
      (_asMap(await _json('GET', '/unread'))['total'] as num).toInt();

  /// `GET /conversations/{id}/messages`：[afterSeq] 补拉、[beforeSeq] 翻历史、都不传为最新一页，
  /// 只能传一个。`items` 为服务端原始消息 Map，按 seq 升序。
  Future<({List<Map<String, dynamic>> items, bool hasMore})> messages(
    int conversationId, {
    int? afterSeq,
    int? beforeSeq,
    int? limit,
  }) async {
    if (afterSeq != null && beforeSeq != null) {
      throw ArgumentError('afterSeq 与 beforeSeq 只能传一个');
    }
    final d = _asMap(
      await _json(
        'GET',
        '/conversations/$conversationId/messages',
        query: {
          if (afterSeq != null) 'after_seq': '$afterSeq',
          if (beforeSeq != null) 'before_seq': '$beforeSeq',
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    return (
      items: [for (final e in d['items'] as List) _asMap(e)],
      hasMore: d['has_more'] as bool,
    );
  }

  /// `POST /conversations/{id}/read`：标已读到 [seq]（只进不退）。`readCseq` 老服务端为 null。
  Future<({int readSeq, int? readCseq, int unread})> markRead(
    int conversationId,
    int seq,
  ) async {
    final d = _asMap(
      await _json(
        'POST',
        '/conversations/$conversationId/read',
        body: {'seq': seq},
      ),
    );
    return (
      readSeq: (d['read_seq'] as num).toInt(),
      readCseq: (d['read_cseq'] as num?)?.toInt(),
      unread: (d['unread'] as num).toInt(),
    );
  }

  /// `POST /conversations/read-all`：一键清全部未读，返回实际变更的会话数。
  Future<int> markAllRead() async =>
      (_asMap(await _json('POST', '/conversations/read-all'))['updated'] as num)
          .toInt();

  /// `PUT /conversations/{id}/settings`：改置顶 / 免打扰，至少给一个。
  /// 这里与 [clearConversation]、[deleteConversation] 都返回会话设置的原始 Map（接入文档 §5.10），由同步层应用。
  Future<Map<String, dynamic>> setConversationSettings(
    int conversationId, {
    bool? pinned,
    bool? muted,
  }) async => _asMap(
    await _json(
      'PUT',
      '/conversations/$conversationId/settings',
      body: {'pinned': ?pinned, 'muted': ?muted},
    ),
  );

  /// `POST /conversations/{id}/clear`：清空本人这一侧的记录。
  Future<Map<String, dynamic>> clearConversation(int conversationId) async =>
      _asMap(await _json('POST', '/conversations/$conversationId/clear'));

  /// `DELETE /conversations/{id}`：删除会话（清空 + 从本人列表隐藏）。
  Future<Map<String, dynamic>> deleteConversation(int conversationId) async =>
      _asMap(await _json('DELETE', '/conversations/$conversationId'));

  /// `GET /conversations/changes`：会话设置增量补齐一页，含已删除（`visible: false`）的会话。
  /// 没有新修改时 `nextCursor` 就是传入值；从没改过设置时为空串。
  Future<({List<Map<String, dynamic>> items, String nextCursor, bool hasMore})>
  conversationChanges({String? cursor, int? limit}) async {
    final d = _asMap(
      await _json(
        'GET',
        '/conversations/changes',
        query: {
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    return (
      items: [for (final e in d['items'] as List) _asMap(e)],
      nextCursor: d['next_cursor'] as String,
      hasMore: d['has_more'] as bool,
    );
  }

  /// `PUT /blocks/{target}`：拉黑（幂等）。
  Future<void> block(String target) =>
      _json('PUT', '/blocks/${Uri.encodeComponent(target)}');

  /// `DELETE /blocks/{target}`：解除拉黑（幂等）。
  Future<void> unblock(String target) =>
      _json('DELETE', '/blocks/${Uri.encodeComponent(target)}');

  /// `GET /friends`：好友一页，按 user_id 升序；nextCursor 为 null 即没有下一页。
  Future<({List<ImFriend> items, String? nextCursor})> friends({
    String? cursor,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '/friends',
        query: {
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    final next = d['next_cursor'] as String?;
    return (
      items: [
        for (final e in d['items'] as List) ImFriend.fromServer(e as Map),
      ],
      nextCursor: next == null || next.isEmpty ? null : next,
    );
  }

  /// `POST /friends`：加好友。status 为 friend 或 pending。带 [cardMessageId] 时按名片来源发。
  Future<({String status, int? requestId})> addFriend(
    String target, {
    String? message,
    int? cardMessageId,
  }) async {
    final d = _asMap(
      await _json(
        'POST',
        '/friends',
        body: {
          'target': target,
          if (message != null && message.isNotEmpty) 'message': message,
          if (cardMessageId != null) ...{
            'source': 'card',
            'card_message_id': cardMessageId,
          },
        },
      ),
    );
    return (
      status: d['status'] as String,
      requestId: (d['request_id'] as num?)?.toInt(),
    );
  }

  Future<void> deleteFriend(String target) =>
      _json('DELETE', '/friends/${Uri.encodeComponent(target)}');

  Future<ImFriend> setFriend(
    String target, {
    String? remark,
    List<int>? groupIds,
  }) async => ImFriend.fromServer(
    _asMap(
      await _json(
        'PUT',
        '/friends/${Uri.encodeComponent(target)}',
        body: {
          if (remark != null) 'remark': remark,
          if (groupIds != null) 'group_ids': groupIds,
        },
      ),
    ),
  );

  Future<({List<ImFriendRequest> items, String? nextCursor})> friendRequests(
    String box, {
    String? cursor,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '/friend-requests',
        query: {
          'box': box,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    final next = d['next_cursor'] as String?;
    return (
      items: [
        for (final e in d['items'] as List)
          ImFriendRequest.fromServer(e as Map),
      ],
      nextCursor: next == null || next.isEmpty ? null : next,
    );
  }

  Future<ImFriend> acceptFriend(int requestId) async => ImFriend.fromServer(
    _asMap(await _json('POST', '/friend-requests/$requestId/accept')),
  );

  Future<void> rejectFriend(int requestId) =>
      _json('POST', '/friend-requests/$requestId/reject');

  Future<List<ImFriendGroup>> friendGroups() async {
    final d = _asMap(await _json('GET', '/friend-groups'));
    return [
      for (final e in d['items'] as List) ImFriendGroup.fromServer(e as Map),
    ];
  }

  Future<ImFriendGroup> createFriendGroup(String name) async =>
      ImFriendGroup.fromServer(
        _asMap(await _json('POST', '/friend-groups', body: {'name': name})),
      );

  Future<ImFriendGroup> updateFriendGroup(
    int id, {
    String? name,
    int? sort,
  }) async => ImFriendGroup.fromServer(
    _asMap(
      await _json(
        'PUT',
        '/friend-groups/$id',
        body: {if (name != null) 'name': name, if (sort != null) 'sort': sort},
      ),
    ),
  );

  Future<void> deleteFriendGroup(int id) =>
      _json('DELETE', '/friend-groups/$id');

  Future<void> setFriendAddPolicy(int policy) =>
      _json('PUT', '/me/friend-settings', body: {'add_policy': policy});

  Future<void> setFriendAddByCard(bool allow) =>
      _json('PUT', '/me/friend-settings', body: {'add_by_card': allow});

  /// `POST /reports`：举报用户。不传的可选项不发。
  Future<({int reportId, bool duplicated})> report(
    String target,
    String reason, {
    String? detail,
    List<int>? messageIds,
    bool block = false,
  }) async {
    final d = _asMap(
      await _json(
        'POST',
        '/reports',
        body: {
          'target': target,
          'reason': reason,
          if (detail != null && detail.isNotEmpty) 'detail': detail,
          if (messageIds != null && messageIds.isNotEmpty)
            'message_ids': messageIds,
          if (block) 'block': true,
        },
      ),
    );
    return (
      reportId: (d['report_id'] as num).toInt(),
      duplicated: d['duplicated'] as bool,
    );
  }

  /// `GET /blocks`：我的黑名单一页，按拉黑时间倒序。
  Future<({List<ImBlockItem> items, bool hasMore})> blocks({
    int? offset,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '/blocks',
        query: {
          if (offset != null) 'offset': '$offset',
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    return (
      items: [
        for (final e in d['items'] as List) ImBlockItem.fromServer(e as Map),
      ],
      hasMore: d['has_more'] as bool,
    );
  }

  /// `GET /users/search`：按完整账号或搜索号精确查人，没找到返回 null（服务端 ≥ v1.30.0）。
  Future<ImUserSearchResult?> searchUser(String q) async {
    final d = _asMap(await _json('GET', '/users/search', query: {'q': q}));
    final u = d['user'];
    return u is Map ? ImUserSearchResult.fromServer(u) : null;
  }

  // ---------------- 群（服务端 ≥ v1.25.0） ----------------

  String _groupPath(String groupId) =>
      '/groups/${Uri.encodeComponent(groupId)}';

  static List<ImGroupSkipped> _skipped(Object? v) => [
    if (v is List)
      for (final e in v) ImGroupSkipped.fromServer(e as Map),
  ];

  /// `POST /groups`：建群，[members] 不含自己。
  Future<({ImGroup group, List<ImGroupSkipped> skipped})> createGroup({
    String? name,
    String? avatarUrl,
    required List<String> members,
  }) async {
    final d = _asMap(
      await _json(
        'POST',
        '/groups',
        body: {'name': ?name, 'avatar_url': ?avatarUrl, 'members': members},
      ),
    );
    return (
      group: ImGroup.fromServer(d['group'] as Map),
      skipped: _skipped(d['skipped']),
    );
  }

  Future<ImGroup> group(String groupId) async =>
      ImGroup.fromServer(_asMap(await _json('GET', _groupPath(groupId))));

  Future<ImGroup> updateGroup(
    String groupId,
    Map<String, dynamic> body,
  ) async => ImGroup.fromServer(
    _asMap(await _json('PUT', _groupPath(groupId), body: body)),
  );

  Future<void> dismissGroup(String groupId) =>
      _json('DELETE', _groupPath(groupId));

  Future<({List<ImGroupMember> items, String? nextCursor})> groupMembers(
    String groupId, {
    String? cursor,
    int? limit,
  }) async {
    final d = _asMap(
      await _json(
        'GET',
        '${_groupPath(groupId)}/members',
        query: {
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
          if (limit != null) 'limit': '$limit',
        },
      ),
    );
    final next = d['next_cursor'] as String?;
    return (
      items: [
        for (final e in d['items'] as List) ImGroupMember.fromServer(e as Map),
      ],
      nextCursor: next == null || next.isEmpty ? null : next,
    );
  }

  Future<({List<String> added, List<ImGroupSkipped> skipped})> addGroupMembers(
    String groupId,
    List<String> userIds,
  ) async {
    final d = _asMap(
      await _json(
        'POST',
        '${_groupPath(groupId)}/members',
        body: {'user_ids': userIds},
      ),
    );
    return (
      added: [for (final e in (d['added'] as List?) ?? const []) e as String],
      skipped: _skipped(d['skipped']),
    );
  }

  Future<void> removeGroupMember(String groupId, String userId) => _json(
    'DELETE',
    '${_groupPath(groupId)}/members/${Uri.encodeComponent(userId)}',
  );

  Future<void> setGroupMember(
    String groupId,
    String userId, {
    int? role,
    int? muteMinutes,
  }) => _json(
    'PUT',
    '${_groupPath(groupId)}/members/${Uri.encodeComponent(userId)}',
    body: {'role': ?role, 'mute_minutes': ?muteMinutes},
  );

  Future<void> quitGroup(String groupId) =>
      _json('POST', '${_groupPath(groupId)}/quit');

  Future<void> transferGroup(String groupId, String userId) => _json(
    'POST',
    '${_groupPath(groupId)}/transfer',
    body: {'user_id': userId},
  );

  /// `GET /api/imcs/v1/state`：当前客服接待状态，[serviceId] 不传是平台客服。
  Future<ImCsState> csState({String? serviceId}) async => ImCsState.fromServer(
    _asMap(
      await _json(
        'GET',
        '/state',
        prefix: _csPrefix,
        query: {
          if (serviceId != null && serviceId.isNotEmpty)
            'service_id': serviceId,
        },
      ),
    ),
  );

  /// `POST /api/imcs/v1/handoff`：转人工，返回转完的接待状态；没有机器人接待时返回当前状态。
  Future<ImCsState> csHandoff() async => ImCsState.fromServer(
    _asMap(await _json('POST', '/handoff', prefix: _csPrefix)),
  );

  /// `POST /api/imcs/v1/sessions/{id}/rating`：评价一次已结束的接待，[sessionId] 取评价邀请消息的
  /// `content.data.session_id`。重复评价、评别人的或未结束的回 400 `VALIDATION`（「无法评价」）。
  Future<void> csRate(int sessionId, int rating, {String? comment}) => _json(
    'POST',
    '/sessions/$sessionId/rating',
    prefix: _csPrefix,
    body: {
      'rating': rating,
      if (comment != null && comment.isNotEmpty) 'comment': comment,
    },
  );

  /// `POST /api/imcs/v1/leave`：留联系方式，把这次排队转成留言，返回单号。空的项不带。
  Future<String> csLeave({String? name, String? phone, String? email}) async {
    final d = _asMap(
      await _json(
        'POST',
        '/leave',
        prefix: _csPrefix,
        body: {
          if (name != null && name.isNotEmpty) 'contact_name': name,
          if (phone != null && phone.isNotEmpty) 'contact_phone': phone,
          if (email != null && email.isNotEmpty) 'contact_email': email,
        },
      ),
    );
    return d['ticket_no'] as String;
  }

  /// `POST /devices`：登记离线推送设备（接入文档 §5.20）。
  Future<void> registerDevice({
    required String platform,
    required String deviceId,
    String? appVersion,
  }) => _json(
    'POST',
    '/devices',
    body: {
      'platform': platform,
      'device_id': deviceId,
      if (appVersion != null && appVersion.isNotEmpty)
        'app_version': appVersion,
    },
  );

  /// `DELETE /devices/{device_id}`：解绑本人名下的设备。
  Future<void> unregisterDevice(String deviceId) =>
      _json('DELETE', '/devices/${Uri.encodeComponent(deviceId)}');

  /// 用给定令牌解绑，**不换令牌重试**：登出与补发用，这时接入方后端多半已作废登录态，
  /// 再调 provider 会误判成被踢。
  Future<void> unregisterDeviceWith(
    String token,
    String deviceId, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final r = http.Request(
      'DELETE',
      _uri('/devices/${Uri.encodeComponent(deviceId)}'),
    )..headers['Authorization'] = 'Bearer $token';
    await _once(r, timeout);
  }

  bool _invalid = false;

  /// 登出时调：在途请求的结果作废，不再换令牌重试——否则会拿新账号的令牌重发旧账号的请求。
  /// 之后这个实例上的调用都抛 [StateError]。
  void invalidate() => _invalid = true;

  void _check() {
    if (_invalid) throw StateError('已登出');
  }

  /// 取令牌或等响应，期间登出了的（不论成败）统一抛 [StateError]。
  Future<T> _alive<T>(Future<T> Function() f) async {
    _check();
    try {
      return await f();
    } finally {
      _check();
    }
  }

  /// 关闭底层 HTTP 客户端（只关自己创建的，外部传入的由调用方管理）。
  void close() {
    if (_ownsClient) _client.close();
  }

  // ---------------- 内部 ----------------

  Uri _uri(String path, [Map<String, String>? query, String prefix = _prefix]) {
    final u = Uri.parse('$_base$prefix$path');
    return (query == null || query.isEmpty)
        ? u
        : u.replace(queryParameters: query);
  }

  /// JSON 请求。[body] 为 null 时不带请求体。
  Future<Object?> _json(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    String prefix = _prefix,
  }) {
    final uri = _uri(path, query, prefix);
    final encoded = body == null ? null : jsonEncode(body);
    return _send((token) {
      final r = http.Request(method, uri)
        ..headers['Authorization'] = 'Bearer $token';
      if (encoded != null) {
        r.headers['Content-Type'] = 'application/json; charset=utf-8';
        r.body = encoded;
      }
      return r;
    });
  }

  /// 发请求并返回响应包的 `data`。[build] 每次尝试都重新构造请求（请求对象只能发一次）。
  ///
  /// HTTP 401 + `IM_TOKEN_INVALID` 时换令牌后重试一次；再失败照常抛。
  /// 换令牌时 `tokenProvider` 抛的异常（含 [ImKickedOutException]）原样上抛。
  Future<Object?> _send(_Build build, {Duration? timeout}) async {
    var token = await _alive(_tokens.current);
    try {
      return await _once(await build(token), timeout ?? this.timeout);
    } on ImApiException catch (e) {
      if (e.httpStatus != 401 || !e.isTokenInvalid) rethrow;
    }
    token = await _alive(() => _tokens.refresh(stale: token));
    return _once(await build(token), timeout ?? this.timeout);
  }

  Future<Object?> _once(http.BaseRequest req, Duration timeout) =>
      _alive(() => _request(req, timeout));

  Future<Object?> _request(http.BaseRequest req, Duration timeout) async {
    final http.Response res;
    try {
      res = await _client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw ImApiException('NETWORK', '请求超时（${timeout.inSeconds} 秒）', 0);
    } on http.ClientException catch (e) {
      // io 端的 SocketException 会被 http 包包成 ClientException，这里不必 import dart:io（保持 Web 可编译）。
      throw ImApiException('NETWORK', e.message, 0);
    } on Exception catch (e) {
      // TLS 握手失败等其他传输层异常。
      throw ImApiException('NETWORK', e.toString(), 0);
    }
    return _parse(res);
  }

  Object? _parse(http.Response res) {
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(res.bodyBytes));
    } on FormatException {
      decoded = null;
    }
    if (decoded is! Map || !decoded.containsKey('code')) {
      throw ImApiException(
        'BAD_RESPONSE',
        '响应不是合法的响应包（HTTP ${res.statusCode}）',
        res.statusCode,
      );
    }
    final code = decoded['code'];
    // 成功时 code 是数字 0；失败时是字符串错误码。不能用 "0" 判断。
    if (code is num && code == 0) return decoded['data'];
    throw ImApiException(
      code.toString(),
      (decoded['message'] as String?) ?? '',
      res.statusCode,
    );
  }

  static Map<String, dynamic> _asMap(Object? v) =>
      v == null ? <String, dynamic>{} : Map<String, dynamic>.from(v as Map);
}
