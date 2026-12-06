/// SDK 对外模型。
///
/// 两套序列化，别混：
/// - `fromServer`：解析服务端响应 / 推送（接入文档 §3、§5），时间是东八区字符串。
/// - `toJson` / `fromJson`：SDK 内部格式，给本地存储层用，时间是 UTC 毫秒时间戳。
library;

import 'time.dart';

int _int(Object? v) => (v as num).toInt();
int? _intOrNull(Object? v) => v == null ? null : (v as num).toInt();
Map<String, dynamic> _map(Object? v) =>
    v == null ? <String, dynamic>{} : Map<String, dynamic>.from(v as Map);
DateTime _fromMs(Object? v) =>
    DateTime.fromMillisecondsSinceEpoch(_int(v), isUtc: true);

/// `copyWith` 里区分「没传」与「显式传 null」。
const Object _unset = Object();

/// 用户令牌，由接入方的 `tokenProvider` 返回。
class ImToken {
  const ImToken(this.token, this.expiresAt);

  /// 解析接入方后端原样透传的签令牌结果 `{"token", "expires_at"}`（`expires_at` 为东八区字符串）。
  factory ImToken.fromServer(Map json) =>
      ImToken(json['token'] as String, parseCst(json['expires_at'] as String));

  /// 不透明字符串，不要解析它。
  final String token;

  /// 过期时间（UTC）。
  final DateTime expiresAt;
}

/// 本地消息状态。服务端拉来 / 推来的消息一律是 [sent]。
enum ImMessageStatus {
  /// 本设备发出、尚未拿到结果。
  sending,

  /// 服务端已接收（有 `id` / `seq`）。
  sent,

  /// 发送失败，可 `resend`（看 `errorCode` 决定是否值得重发）。
  failed,

  /// 被对方拉黑（`IM_BLOCKED`）或被发送前回调拒绝（`IM_MESSAGE_REJECTED`），不要重发。
  rejected,
}

/// 长连接状态。
enum ImConnectionState { connecting, connected, disconnected }

/// 一条消息。
///
/// 服务端消息对象没有 `to`，[to] 由 SDK 推导（见 [ImMessage.fromServer]）。
/// [isSelf] 是构造时定下的字段（`from == 当前用户`），不是运行时计算——
/// 模型里不持有当前用户，切换账号时各用户的本地库本来就是分开的。
class ImMessage {
  const ImMessage({
    this.id,
    required this.clientMsgId,
    this.conversationId,
    this.seq,
    this.cseq,
    required this.from,
    required this.to,
    required this.isSelf,
    required this.type,
    required this.content,
    required this.status,
    this.errorCode,
    this.errorMessage,
    required this.createdAt,
    this.localPath,
    this.urlFetchedAt,
    this.senderRole,
    this.groupId,
  });

  /// 解析服务端消息对象（发消息返回、拉消息列表、推送里的 `message`）。
  ///
  /// - [me]：当前登录用户 id，用来算 [isSelf] 与 [to]。
  /// - [peerId]：会话对方的 user_id。`from == me` 时 `to` 取它；调用方须传入，
  ///   缺省时 `to` 为空串（这条消息本人在别的设备发出、而本地还不知道会话对方）。
  /// - `from != me` 时 `to = me`，与 [peerId] 无关。
  /// - 上传图（content 有 `attachment_id`）的链接是服务端读取时现签的，[urlFetchedAt] 取本机当前时间。
  factory ImMessage.fromServer(Map json, {required String me, String? peerId}) {
    final from = json['from'] as String;
    final isSelf = from == me;
    final content = _map(json['content']);
    final gid = json['group_id'] as String?;
    final groupId = gid == null || gid.isEmpty ? null : gid;
    return ImMessage(
      id: _intOrNull(json['id']),
      clientMsgId: json['client_msg_id'] as String,
      conversationId: _intOrNull(json['conversation_id']),
      seq: _intOrNull(json['seq']),
      cseq: _intOrNull(json['cseq']),
      from: from,
      to: groupId != null ? '' : (isSelf ? (peerId ?? '') : me),
      groupId: groupId,
      isSelf: isSelf,
      type: json['type'] as String,
      content: content,
      status: ImMessageStatus.sent,
      createdAt: parseCst(json['created_at'] as String),
      urlFetchedAt: content.containsKey('attachment_id')
          ? DateTime.now().toUtc()
          : null,
      senderRole: json['sender_role'] as String?,
    );
  }

  /// 读取 [toJson] 的产物（存储层用）。
  factory ImMessage.fromJson(Map json) => ImMessage(
    id: _intOrNull(json['id']),
    clientMsgId: json['client_msg_id'] as String,
    conversationId: _intOrNull(json['conversation_id']),
    seq: _intOrNull(json['seq']),
    cseq: _intOrNull(json['cseq']),
    from: json['from'] as String,
    to: json['to'] as String,
    isSelf: json['is_self'] as bool,
    type: json['type'] as String,
    content: _map(json['content']),
    status: ImMessageStatus.values.byName(json['status'] as String),
    errorCode: json['error_code'] as String?,
    errorMessage: json['error_message'] as String?,
    createdAt: _fromMs(json['created_at']),
    localPath: json['local_path'] as String?,
    urlFetchedAt: json['url_fetched_at'] == null
        ? null
        : _fromMs(json['url_fetched_at']),
    senderRole: json['sender_role'] as String?,
    groupId: json['group_id'] as String?,
  );

  /// 服务端消息 id；本地「发送中 / 失败」时为 null。
  final int? id;

  /// 客户端生成的幂等 id（UUID v4），重发时沿用。
  final String clientMsgId;

  /// 会话 id；首条消息发送成功前为 null。
  final int? conversationId;

  /// 会话内序号；未确认时为 null。
  final int? seq;

  /// 计数序号：只数正常消息，群变动消息（`group_tip`）不自增，未读按它算。未确认、老服务端为 null。
  final int? cseq;

  final String from;

  /// 单聊、客服的对方；群消息恒为空串（看 [groupId]）。
  final String to;

  /// 群消息的群号，单聊、客服为 null。
  final String? groupId;

  /// 是否当前用户发出（含本人在其他设备发出的）。
  final bool isSelf;

  /// `text` / `image` / `voice` / `file` / `video` / `location` / `user_card` / `custom`，已撤回的为 `recalled`（见 [isRecalled]），群变动为 `group_tip`。保留字符串，服务端将来加类型时不至于解析失败，
  /// App 遇到不认识的类型请兜底显示。
  final String type;

  /// 按 [type] 的内容，形状见接入文档 §5.1。
  final Map<String, dynamic> content;

  final ImMessageStatus status;

  /// 失败 / 拒收时的错误码（服务端码或 `NETWORK`），成功时为 null。
  final String? errorCode;
  final String? errorMessage;

  /// 服务端时间（UTC）；本地未确认的消息为本机发送时刻。
  final DateTime createdAt;

  /// 本设备发出的图片、语音、文件、视频的本地文件路径（io 端重发时重读用），其余为 null；撤回后清空（文件本身不删）。
  final String? localPath;

  /// 上传的图片、语音、文件、视频（content 有 `attachment_id`）的临时链接是何时取得的（UTC），用来判断是否该重拉（spec §3.5）。
  /// 其余消息为 null。
  final DateTime? urlFetchedAt;

  /// 客服消息的发送者：`agent` 坐席 / `bot` 机器人 / `system` 系统提示；
  /// 普通消息为 null。旧版服务端、以及升级 SDK 前已缓存在本地的客服消息也是 null，按坐席显示即可。
  /// 保留字符串，服务端将来加取值时不至于解析失败，不认识的按 `system` 处理。
  final String? senderRole;

  /// 是否机器人发的。内容由 AI 生成，**界面上要向用户标识**（如「AI 生成」）。
  bool get isBot => senderRole == 'bot';

  /// 是否已撤回。原文已不在，界面显示「消息已撤回」即可；撤回不可逆。
  bool get isRecalled => type == 'recalled';

  /// 谁撤回的：`sender` 发送者 / `agent` 坐席 / `server` 接入方 / `admin` 群主或管理员；没撤回为 null。
  String? get recalledBy => isRecalled ? content['by'] as String? : null;

  /// 语音时长；不是语音为 null。
  Duration? get voiceDuration {
    final d = type == 'voice' ? content['duration'] : null;
    return d is num ? Duration(seconds: d.toInt()) : null;
  }

  /// 视频时长，发送端上报；不是视频为 null。
  Duration? get videoDuration {
    final d = type == 'video' ? content['duration'] : null;
    return d is num ? Duration(seconds: d.toInt()) : null;
  }

  /// 文件名；不是文件为 null。
  String? get fileName => type == 'file' ? content['name'] as String? : null;

  /// 文件、视频的字节数；其余类型为 null，本设备发出、还没上传完的也是 null。
  int? get fileSize =>
      type == 'file' || type == 'video' ? _intOrNull(content['size']) : null;

  /// 业务卡片（接入文档 §5.9）：custom 消息的 `content['data']['im_card']`；
  /// 不是 custom、没带卡片或卡片缺 `title` 时为 null，调用方退回显示 `desc`（格式由服务端发送时把关）。
  ImCard? get card =>
      type == 'custom' ? ImCard.tryParse(content['data']) : null;

  /// 个人名片（接入文档 §5.1 `user_card`）；不是名片或缺 `user_id` 时为 null。
  /// 昵称头像是发送那一刻的快照，要最新资料按 [ImUserCard.userId] 自己查。
  ImUserCard? get userCard =>
      type == 'user_card' ? ImUserCard.tryParse(content) : null;

  /// 复制并替换部分字段。可空字段显式传 `null` 即清空（如重发前清掉 `errorCode`）。
  ImMessage copyWith({
    Object? id = _unset,
    String? clientMsgId,
    Object? conversationId = _unset,
    Object? seq = _unset,
    Object? cseq = _unset,
    String? from,
    String? to,
    bool? isSelf,
    String? type,
    Map<String, dynamic>? content,
    ImMessageStatus? status,
    Object? errorCode = _unset,
    Object? errorMessage = _unset,
    DateTime? createdAt,
    Object? localPath = _unset,
    Object? urlFetchedAt = _unset,
    Object? senderRole = _unset,
    Object? groupId = _unset,
  }) => ImMessage(
    id: identical(id, _unset) ? this.id : id as int?,
    clientMsgId: clientMsgId ?? this.clientMsgId,
    conversationId: identical(conversationId, _unset)
        ? this.conversationId
        : conversationId as int?,
    seq: identical(seq, _unset) ? this.seq : seq as int?,
    cseq: identical(cseq, _unset) ? this.cseq : cseq as int?,
    from: from ?? this.from,
    to: to ?? this.to,
    isSelf: isSelf ?? this.isSelf,
    type: type ?? this.type,
    content: content ?? this.content,
    status: status ?? this.status,
    errorCode: identical(errorCode, _unset)
        ? this.errorCode
        : errorCode as String?,
    errorMessage: identical(errorMessage, _unset)
        ? this.errorMessage
        : errorMessage as String?,
    createdAt: createdAt ?? this.createdAt,
    localPath: identical(localPath, _unset)
        ? this.localPath
        : localPath as String?,
    urlFetchedAt: identical(urlFetchedAt, _unset)
        ? this.urlFetchedAt
        : urlFetchedAt as DateTime?,
    senderRole: identical(senderRole, _unset)
        ? this.senderRole
        : senderRole as String?,
    groupId: identical(groupId, _unset) ? this.groupId : groupId as String?,
  );

  /// SDK 内部格式（存储层用）：`content` 仍是 Map，`created_at` 为 UTC 毫秒时间戳，`status` 为枚举名。
  Map<String, dynamic> toJson() => {
    'id': id,
    'client_msg_id': clientMsgId,
    'conversation_id': conversationId,
    'seq': seq,
    'cseq': cseq,
    'from': from,
    'to': to,
    'is_self': isSelf,
    'type': type,
    'content': content,
    'status': status.name,
    'error_code': errorCode,
    'error_message': errorMessage,
    'created_at': createdAt.millisecondsSinceEpoch,
    'local_path': localPath,
    'url_fetched_at': urlFetchedAt?.millisecondsSinceEpoch,
    'sender_role': senderRole,
    'group_id': groupId,
  };

  @override
  String toString() =>
      'ImMessage(id: $id, cmid: $clientMsgId, conv: $conversationId, seq: $seq, '
      '$from→$to, $type, ${status.name}${errorCode == null ? '' : ' $errorCode'})';
}

/// 业务卡片 `custom.data.im_card` 的一行关键信息，是发送那一刻的快照。
class ImCardField {
  const ImCardField({required this.label, required this.value});

  final String label;
  final String value;
}

/// 业务卡片外壳（接入文档 §5.9）。发送时把同形状的 Map 放进 `sendCustom` 的
/// `data['im_card']`，服务端校验；这里只负责解析，渲染由 App 自己做。
///
/// 各端取自己能用的链接：网站 / H5 用 [webLink]，原生 App 用 [appLink]，
/// 小程序用 [mpPath]（[mpAppid] 不为空时跳到另一个小程序）。
class ImCard {
  const ImCard({
    required this.title,
    this.kind,
    this.subtitle,
    this.image,
    this.fields = const [],
    this.webLink,
    this.appLink,
    this.mpPath,
    this.mpAppid,
  });

  /// 解析 custom 消息的 `content['data']`，取其中的 `im_card`。
  ///
  /// 没带卡片、`title` 不是非空字符串时返回 null；其余字段类型不对按缺省处理，
  /// [fields] 只收 label、value 都是非空字符串的项。不抛错。
  static ImCard? tryParse(Object? data) {
    if (data is! Map) return null;
    final c = data['im_card'];
    if (c is! Map) return null;
    final title = c['title'];
    if (title is! String || title.trim().isEmpty) return null;
    String? str(String key) {
      final v = c[key];
      return v is String && v.isNotEmpty ? v : null;
    }

    final fields = <ImCardField>[];
    final raw = c['fields'];
    if (raw is List) {
      for (final f in raw) {
        if (f is! Map) continue;
        final label = f['label'];
        final value = f['value'];
        if (label is String &&
            label.isNotEmpty &&
            value is String &&
            value.isNotEmpty) {
          fields.add(ImCardField(label: label, value: value));
        }
      }
    }
    return ImCard(
      title: title,
      kind: str('kind'),
      subtitle: str('subtitle'),
      image: str('image'),
      fields: fields,
      webLink: str('web_link'),
      appLink: str('app_link'),
      mpPath: str('mp_path'),
      mpAppid: str('mp_appid'),
    );
  }

  final String title;

  /// 推荐 `order` / `product` / `service` / `article` / `page`，只用来显示类型名和图标。
  final String? kind;
  final String? subtitle;

  /// 封面或缩略图（https）。
  final String? image;

  /// 关键信息，发送那一刻的快照，最新状态以点开详情为准。
  final List<ImCardField> fields;

  /// 网站、H5、客服工作台用（https）。
  final String? webLink;

  /// 原生 App 内跳转用，例如 `example://order/1`。
  final String? appLink;

  /// 小程序页面路径，例如 `/pages/order/detail?id=1`。
  final String? mpPath;

  /// 为空：跳本小程序内的 [mpPath]；不为空：跳到这个 AppID 的小程序。
  final String? mpAppid;
}

/// 个人名片消息的内容（`user_card`）：服务端补好的快照。
/// 点开名片加好友时把这条消息的 id 作为 `GuokitIm.addFriend` 的 `cardMessageId` 带上，申请里就会显示推荐人。
class ImUserCard {
  const ImUserCard({
    required this.userId,
    this.nickname = '',
    this.avatarUrl = '',
  });

  /// 解析 `user_card` 消息的 content；`user_id` 不是非空字符串时返回 null，不抛错。
  static ImUserCard? tryParse(Object? content) {
    if (content is! Map) return null;
    final id = content['user_id'];
    if (id is! String || id.isEmpty) return null;
    final nickname = content['nickname'];
    final avatar = content['avatar_url'];
    return ImUserCard(
      userId: id,
      nickname: nickname is String ? nickname : '',
      avatarUrl: avatar is String ? avatar : '',
    );
  }

  final String userId;
  final String nickname;
  final String avatarUrl;
}

/// 会话列表里的最后一条消息摘要（不是完整消息，服务端只给这几个字段）。
class ImMessagePreview {
  const ImMessagePreview({
    required this.seq,
    required this.from,
    required this.type,
    required this.preview,
    required this.createdAt,
  });

  factory ImMessagePreview.fromServer(Map json) => ImMessagePreview(
    seq: _int(json['seq']),
    from: json['from'] as String,
    type: json['type'] as String,
    preview: json['preview'] as String,
    createdAt: parseCst(json['created_at'] as String),
  );

  factory ImMessagePreview.fromJson(Map json) => ImMessagePreview(
    seq: _int(json['seq']),
    from: json['from'] as String,
    type: json['type'] as String,
    preview: json['preview'] as String,
    createdAt: _fromMs(json['created_at']),
  );

  final int seq;
  final String from;
  final String type;

  /// 预览文字：text 前 50 字，image `[图片]`，voice `[语音]`，file `[文件] 名字`（共 50 字以内），video `[视频]`，
  /// location `[位置]`，user_card `[个人名片] 昵称`（共 50 字以内），custom 取 `desc`，已撤回 `[消息已撤回]`。
  final String preview;
  final DateTime createdAt;

  Map<String, dynamic> toJson() => {
    'seq': seq,
    'from': from,
    'type': type,
    'preview': preview,
    'created_at': createdAt.millisecondsSinceEpoch,
  };
}

/// 会话对方（服务端 User 形状）。资料以接入方自家用户系统为准，这里只是 IM 里登记的副本。
class ImPeer {
  const ImPeer({
    required this.userId,
    required this.nickname,
    required this.avatarUrl,
    this.remark = '',
  });

  factory ImPeer.fromServer(Map json) => ImPeer(
    userId: json['user_id'] as String,
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    remark: (json['remark'] as String?) ?? '',
  );

  /// `fromJson` 与 `fromServer` 键名相同。
  factory ImPeer.fromJson(Map json) = ImPeer.fromServer;

  /// 客服是 `@cs`（平台客服）或 `@cs:<主体标识>`，见 [ImConversation.serviceId]。
  final String userId;

  /// 可能为空串。
  final String nickname;

  /// 可能为空串。
  final String avatarUrl;

  /// 本人给他设的好友备注，不是好友或没设为空串；有就优先显示。旧服务端恒为空串。
  final String remark;

  ImPeer copyWith({String? remark}) => ImPeer(
    userId: userId,
    nickname: nickname,
    avatarUrl: avatarUrl,
    remark: remark ?? this.remark,
  );

  Map<String, dynamic> toJson() => {
    'user_id': userId,
    'nickname': nickname,
    'avatar_url': avatarUrl,
    'remark': remark,
  };
}

/// 从客服号取主体标识：平台客服 `@cs` 是空串，`@cs:<主体标识>` 是主体标识，不是客服返回 null。
String? csServiceId(String userId) {
  if (userId == '@cs') return '';
  return userId.startsWith('@cs:') ? userId.substring(4) : null;
}

/// 客服主体的客服号，发消息时当对方 id 用；[serviceId] 不传是平台客服。
String csUserId([String? serviceId]) =>
    serviceId == null || serviceId.isEmpty ? '@cs' : '@cs:$serviceId';

/// 会话列表里的群信息（我的视角）。
class ImConversationGroup {
  const ImConversationGroup({
    required this.groupId,
    this.name = '',
    this.avatarUrl = '',
    this.memberCount = 0,
    this.role = 0,
    this.quit = false,
  });

  factory ImConversationGroup.fromServer(Map json) => ImConversationGroup(
    groupId: json['group_id'] as String,
    name: (json['name'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    memberCount: _intOrNull(json['member_count']) ?? 0,
    role: _role(json['role']),
    quit: (json['quit'] as bool?) ?? false,
  );

  /// `fromJson` 与 `fromServer` 键名相同。
  factory ImConversationGroup.fromJson(Map json) =
      ImConversationGroup.fromServer;

  final String groupId;

  /// 可能是空串，请自己拼成员名。
  final String name;
  final String avatarUrl;
  final int memberCount;

  /// 我的角色：2 群主、1 管理员、0 成员。
  final int role;

  /// 我已退群、被移出或群已解散：之后的消息看不到，会话停在退群那条。
  final bool quit;

  ImConversationGroup copyWith({
    String? name,
    String? avatarUrl,
    int? memberCount,
    int? role,
    bool? quit,
  }) => ImConversationGroup(
    groupId: groupId,
    name: name ?? this.name,
    avatarUrl: avatarUrl ?? this.avatarUrl,
    memberCount: memberCount ?? this.memberCount,
    role: role ?? this.role,
    quit: quit ?? this.quit,
  );

  Map<String, dynamic> toJson() => {
    'group_id': groupId,
    'name': name,
    'avatar_url': avatarUrl,
    'member_count': memberCount,
    'role': role,
    'quit': quit,
  };
}

int _role(Object? v) => v == 1 || v == 2 ? v as int : 0;

/// 群会话的 [ImConversation.peer] 占位：保持非空，老代码 `conv.peer.xxx` 不受影响。判断是不是群用 `group != null`。
const ImPeer _groupPeer = ImPeer(userId: '', nickname: '', avatarUrl: '');

/// 一个会话（单聊、客服或群）。
///
/// [unread] 是计算属性（服务端口径），不单独存：[maxCseq]、[readCseq] 都非 null 时为 `maxCseq − readCseq`
/// （群变动消息不计），否则为 `maxSeq − readSeq`（老服务端）。收到 `read` / `read_all` 推送只改已读位置，未读自动跟着变。
class ImConversation {
  const ImConversation({
    required this.id,
    required this.type,
    required this.peer,
    this.lastMessage,
    required this.maxSeq,
    required this.readSeq,
    this.maxCseq,
    this.readCseq,
    required this.lastMsgAt,
    this.pinnedAt,
    this.muted = false,
    this.clearSeq = 0,
    this.peerReadSeq,
    this.group,
    this.atMe = false,
  });

  /// 解析会话列表的一项（接入文档 §5.2 / §10.2）。服务端的 `unread` 字段不读，见 [unread]。
  /// 旧版服务端没有 `pinned_at` / `muted` / `clear_seq`，按未置顶、未免打扰、没清空过处理。
  factory ImConversation.fromServer(Map json) {
    final last = json['last_message'];
    return ImConversation(
      id: _int(json['conversation_id']),
      type: json['type'] as String,
      peer: json['peer'] == null
          ? _groupPeer
          : ImPeer.fromServer(json['peer'] as Map),
      lastMessage: last == null
          ? null
          : ImMessagePreview.fromServer(last as Map),
      maxSeq: _int(json['max_seq']),
      readSeq: _int(json['read_seq']),
      maxCseq: _intOrNull(json['max_cseq']),
      readCseq: _intOrNull(json['read_cseq']),
      lastMsgAt: parseCst(json['last_msg_at'] as String),
      pinnedAt: json['pinned_at'] == null
          ? null
          : parseCst(json['pinned_at'] as String),
      muted: (json['muted'] as bool?) ?? false,
      clearSeq: _intOrNull(json['clear_seq']) ?? 0,
      peerReadSeq: _intOrNull(json['peer_read_seq']),
      group: json['group'] == null
          ? null
          : ImConversationGroup.fromServer(json['group'] as Map),
      atMe: (json['at_me'] as bool?) ?? false,
    );
  }

  factory ImConversation.fromJson(Map json) {
    final last = json['last_message'];
    return ImConversation(
      id: _int(json['id']),
      type: json['type'] as String,
      peer: json['peer'] == null
          ? _groupPeer
          : ImPeer.fromJson(json['peer'] as Map),
      lastMessage: last == null ? null : ImMessagePreview.fromJson(last as Map),
      maxSeq: _int(json['max_seq']),
      readSeq: _int(json['read_seq']),
      maxCseq: _intOrNull(json['max_cseq']),
      readCseq: _intOrNull(json['read_cseq']),
      lastMsgAt: _fromMs(json['last_msg_at']),
      pinnedAt: json['pinned_at'] == null ? null : _fromMs(json['pinned_at']),
      muted: (json['muted'] as bool?) ?? false,
      clearSeq: _intOrNull(json['clear_seq']) ?? 0,
      peerReadSeq: _intOrNull(json['peer_read_seq']),
      group: json['group'] == null
          ? null
          : ImConversationGroup.fromJson(json['group'] as Map),
      atMe: (json['at_me'] as bool?) ?? false,
    );
  }

  final int id;

  /// `c2c` 普通单聊 / `service` 客服 / `group` 群。
  final String type;

  /// 会话对方。群会话是 `userId` 为空串的占位（不是 null），判断是不是群用 [group] `!= null`。
  final ImPeer peer;

  /// 群会话的群信息，其余为 null。
  final ImConversationGroup? group;

  /// 群会话里有未读的 @ 我的消息；标已读后变 false。
  final bool atMe;

  bool get isGroup => group != null;

  /// 客服会话的主体标识：平台客服是空串，其他主体是它的标识；不是客服会话为 null。
  String? get serviceId => csServiceId(peer.userId);

  /// 本人清空过记录且之后没有新消息时为 null；极少数情况下服务端也会不给。
  final ImMessagePreview? lastMessage;
  final int maxSeq;
  final int readSeq;

  /// 计数序号（群变动消息不计）的上界与已读位置；老服务端、升级前的本地缓存为 null，此时按 seq 算未读。
  final int? maxCseq;
  final int? readCseq;

  /// 按计数序号算未读：[maxCseq]、[readCseq] 都非 null。
  bool get hasCseq => maxCseq != null && readCseq != null;

  /// 最后消息时间（UTC），会话列表里非置顶会话按它倒序。
  final DateTime lastMsgAt;

  /// 本人置顶该会话的时间（UTC），未置顶为 null。
  final DateTime? pinnedAt;

  /// 本人对该会话开了免打扰：[unread] 照常计数（可显示成小红点），但不计入总未读。
  final bool muted;

  /// 本人清空到的序号，`seq <= clearSeq` 的消息看不到；没清空过为 0。
  final int clearSeq;

  /// 对方读到哪条：自己发的 `seq <= peerReadSeq` 的消息即对方已读。
  /// 站点没开启对方已读、旧版服务端、客服会话为 null，不要显示「已读 / 未读」。
  final int? peerReadSeq;

  bool get isService => type == 'service';

  bool get pinned => pinnedAt != null;

  /// 未读数，群变动消息不计（老服务端计入）。
  int get unread {
    final (top, read) = hasCseq ? (maxCseq!, readCseq!) : (maxSeq, readSeq);
    return top > read ? top - read : 0;
  }

  ImConversation copyWith({
    String? type,
    ImPeer? peer,
    Object? lastMessage = _unset,
    int? maxSeq,
    int? readSeq,
    Object? maxCseq = _unset,
    Object? readCseq = _unset,
    DateTime? lastMsgAt,
    Object? pinnedAt = _unset,
    bool? muted,
    int? clearSeq,
    Object? peerReadSeq = _unset,
    Object? group = _unset,
    bool? atMe,
  }) => ImConversation(
    id: id,
    type: type ?? this.type,
    peer: peer ?? this.peer,
    lastMessage: identical(lastMessage, _unset)
        ? this.lastMessage
        : lastMessage as ImMessagePreview?,
    maxSeq: maxSeq ?? this.maxSeq,
    readSeq: readSeq ?? this.readSeq,
    maxCseq: identical(maxCseq, _unset) ? this.maxCseq : maxCseq as int?,
    readCseq: identical(readCseq, _unset) ? this.readCseq : readCseq as int?,
    lastMsgAt: lastMsgAt ?? this.lastMsgAt,
    pinnedAt: identical(pinnedAt, _unset)
        ? this.pinnedAt
        : pinnedAt as DateTime?,
    muted: muted ?? this.muted,
    clearSeq: clearSeq ?? this.clearSeq,
    peerReadSeq: identical(peerReadSeq, _unset)
        ? this.peerReadSeq
        : peerReadSeq as int?,
    group: identical(group, _unset)
        ? this.group
        : group as ImConversationGroup?,
    atMe: atMe ?? this.atMe,
  );

  /// SDK 内部格式（存储层用），时间为 UTC 毫秒时间戳。
  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type,
    'peer': peer.toJson(),
    'last_message': lastMessage?.toJson(),
    'max_seq': maxSeq,
    'read_seq': readSeq,
    'max_cseq': maxCseq,
    'read_cseq': readCseq,
    'last_msg_at': lastMsgAt.millisecondsSinceEpoch,
    'pinned_at': pinnedAt?.millisecondsSinceEpoch,
    'muted': muted,
    'clear_seq': clearSeq,
    'peer_read_seq': peerReadSeq,
    'group': group?.toJson(),
    'at_me': atMe,
  };
}

/// 群资料（我的视角，`GuokitIm.group`）。
class ImGroup {
  const ImGroup({
    required this.groupId,
    required this.conversationId,
    required this.name,
    required this.avatarUrl,
    required this.ownerId,
    required this.notice,
    required this.noticeBy,
    this.noticeAt,
    required this.muteAll,
    required this.inviteAdminOnly,
    required this.memberCount,
    required this.dismissed,
    required this.createdAt,
    required this.role,
    required this.quit,
    this.muteUntil,
  });

  factory ImGroup.fromServer(Map json) => ImGroup(
    groupId: json['group_id'] as String,
    conversationId: _int(json['conversation_id']),
    name: (json['name'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    ownerId: (json['owner_id'] as String?) ?? '',
    notice: (json['notice'] as String?) ?? '',
    noticeBy: (json['notice_by'] as String?) ?? '',
    noticeAt: _cstOrNull(json['notice_at']),
    muteAll: (json['mute_all'] as bool?) ?? false,
    inviteAdminOnly: (json['invite_admin_only'] as bool?) ?? false,
    memberCount: _intOrNull(json['member_count']) ?? 0,
    dismissed: (json['dismissed'] as bool?) ?? false,
    createdAt: parseCst(json['created_at'] as String),
    role: _role(json['role']),
    quit: (json['quit'] as bool?) ?? false,
    muteUntil: _cstOrNull(json['mute_until']),
  );

  final String groupId;
  final int conversationId;
  final String name;
  final String avatarUrl;
  final String ownerId;
  final String notice;

  /// 公告发布人，接入方后端发布为 `@system`。
  final String noticeBy;
  final DateTime? noticeAt;

  /// 全员禁言（群主、管理员不受限）。
  final bool muteAll;

  /// 只有群主和管理员能拉人。
  final bool inviteAdminOnly;
  final int memberCount;
  final bool dismissed;
  final DateTime createdAt;

  /// 我的角色：2 群主、1 管理员、0 成员。
  final int role;
  final bool quit;

  /// 我的禁言到期时间（UTC），没禁言为 null。
  final DateTime? muteUntil;
}

/// 群成员（`GuokitIm.groupMembers`）。
class ImGroupMember {
  const ImGroupMember({
    required this.userId,
    required this.nickname,
    required this.avatarUrl,
    required this.role,
    this.muteUntil,
    required this.joinedAt,
  });

  factory ImGroupMember.fromServer(Map json) => ImGroupMember(
    userId: json['user_id'] as String,
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    role: _role(json['role']),
    muteUntil: _cstOrNull(json['mute_until']),
    joinedAt: parseCst(json['joined_at'] as String),
  );

  final String userId;
  final String nickname;
  final String avatarUrl;
  final int role;
  final DateTime? muteUntil;
  final DateTime joinedAt;
}

/// 拉人时被跳过的人：`not_found` 不存在或已注销、`disabled` 封禁、`blocked` 对方拉黑了你、`not_friend` 站点只允许好友互发而不是好友。
class ImGroupSkipped {
  const ImGroupSkipped({required this.userId, required this.reason});

  factory ImGroupSkipped.fromServer(Map json) => ImGroupSkipped(
    userId: json['user_id'] as String,
    reason: json['reason'] as String,
  );

  final String userId;
  final String reason;
}

/// 一条搜索结果（`GuokitIm.searchMessages`）：[conversation] 取本地会话，本地还没有的为 null（用 `message.conversationId` 自己取）。
class ImSearchHit {
  const ImSearchHit({required this.conversation, required this.message});

  final ImConversation? conversation;
  final ImMessage message;
}

/// 搜索一页结果；[nextCursor] 为 null 表示没有更多。
class ImSearchResult {
  const ImSearchResult({required this.items, required this.nextCursor});

  final List<ImSearchHit> items;
  final String? nextCursor;
}

/// 群变动（收到 `group_tip` 消息时发，`GuokitIm.onGroupChanged`）。action 见接入文档 §5.18，将来可能增加。
class ImGroupChange {
  const ImGroupChange({
    required this.conversationId,
    required this.groupId,
    required this.action,
    required this.operator,
    required this.targets,
    required this.message,
  });

  final int conversationId;
  final String groupId;
  final String action;

  /// 操作人；接入方后端操作为 `@system`。
  final String operator;
  final List<String> targets;
  final ImMessage message;
}

DateTime? _cstOrNull(Object? v) =>
    v is String && v.isNotEmpty ? parseCst(v) : null;

/// 站点开关（`GuokitIm.features`）。旧版服务端没有，全部按没开启。
class ImFeatures {
  const ImFeatures({
    required this.recallMinutes,
    required this.readReceipt,
    this.fileMaxMb = 0,
    this.videoMaxMb = 0,
    this.friendOnly = false,
    this.addPolicy = 0,
    this.addByCard = true,
  });

  factory ImFeatures.fromServer(Map json) {
    final f = _map(json['features']);
    final policy = _intOrNull(json['add_policy']) ?? 0;
    return ImFeatures(
      recallMinutes: _intOrNull(f['recall_minutes']) ?? 0,
      readReceipt: (f['read_receipt'] as bool?) ?? false,
      fileMaxMb: _intOrNull(f['file_max_mb']) ?? 0,
      videoMaxMb: _intOrNull(f['video_max_mb']) ?? 0,
      friendOnly: (f['friend_only'] as bool?) ?? false,
      addPolicy: policy >= 0 && policy <= 2 ? policy : 0,
      addByCard: (json['add_by_card'] as bool?) ?? true,
    );
  }

  /// 撤回时限（分钟），0 = 没开启，不要显示「撤回」。
  final int recallMinutes;

  /// 是否显示对方已读。
  final bool readReceipt;

  /// 当前用户能发的文件大小上限（MB），0 = 不能发，不要显示「文件」。
  final int fileMaxMb;

  /// 当前用户能发的视频大小上限（MB），0 = 不能发，不要显示「视频」。
  final int videoMaxMb;

  /// 只允许好友互发：为 true 时给陌生人发消息会被拒（`IM_NOT_FRIEND`），聊天入口宜提示「加好友后才能聊天」。
  final bool friendOnly;

  /// 本人的加好友方式（不是站点开关，同在 /me 里）：0 需要验证、1 任何人直接加、2 不允许任何人加。
  final int addPolicy;

  /// 本人是否允许别人凭我的个人名片加我（同在 /me 里）；旧版服务端没有，按 true。
  final bool addByCard;
}

/// 好友（接入文档 §5.17）。一行 = 我把他当好友；[mutual] 为 false 表示对方已单向删了我。
class ImFriend {
  const ImFriend({
    required this.userId,
    this.nickname = '',
    this.avatarUrl = '',
    this.remark = '',
    this.groupIds = const [],
    this.mutual = false,
    this.createdAt,
  });

  factory ImFriend.fromServer(Map json) => ImFriend(
    userId: json['user_id'] as String,
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    remark: (json['remark'] as String?) ?? '',
    groupIds: [
      for (final v in (json['group_ids'] as List?) ?? const []) _int(v),
    ],
    mutual: (json['mutual'] as bool?) ?? false,
    createdAt: json['created_at'] == null
        ? null
        : parseCst(json['created_at'] as String),
  );

  final String userId;
  final String nickname;
  final String avatarUrl;

  /// 备注，没设为空串。
  final String remark;

  /// 本人分组 id；可能残留已删分组的 id，按 `friendGroups()` 过滤。
  final List<int> groupIds;
  final bool mutual;

  /// 成为好友的时间（UTC）。
  final DateTime? createdAt;
}

/// 好友申请。[userId] 是对方：收到的是申请人，发出的是被申请人。
class ImFriendRequest {
  const ImFriendRequest({
    required this.requestId,
    required this.userId,
    required this.nickname,
    required this.avatarUrl,
    required this.message,
    required this.status,
    required this.createdAt,
    required this.updatedAt,
    this.source = '',
    this.referrer,
  });

  factory ImFriendRequest.fromServer(Map json) => ImFriendRequest(
    requestId: _int(json['request_id']),
    userId: json['user_id'] as String,
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    message: (json['message'] as String?) ?? '',
    status: json['status'] as String,
    createdAt: parseCst(json['created_at'] as String),
    updatedAt: parseCst(json['updated_at'] as String),
    source: (json['source'] as String?) ?? '',
    referrer: ImFriendReferrer.tryParse(json['referrer']),
  );

  final int requestId;
  final String userId;
  final String nickname;
  final String avatarUrl;
  final String message;

  /// `pending` / `accepted` / `rejected` / `expired`（待处理超过 30 天）。
  final String status;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 申请来源：空串未标注、`card` 通过名片。保留字符串，服务端将来加取值时不至于解析失败。
  final String source;

  /// 推荐人（名片发送者）；没有推荐人或推荐人已注销时为 null。可显示成「通过 某某 的名片」。
  final ImFriendReferrer? referrer;
}

/// 好友申请的推荐人，昵称为当前昵称。
class ImFriendReferrer {
  const ImFriendReferrer({required this.userId, this.nickname = ''});

  static ImFriendReferrer? tryParse(Object? json) {
    if (json is! Map) return null;
    final id = json['user_id'];
    if (id is! String || id.isEmpty) return null;
    final nickname = json['nickname'];
    return ImFriendReferrer(userId: id, nickname: nickname is String ? nickname : '');
  }

  final String userId;
  final String nickname;
}

/// 好友分组。
class ImFriendGroup {
  const ImFriendGroup({
    required this.id,
    required this.name,
    required this.sort,
  });

  factory ImFriendGroup.fromServer(Map json) => ImFriendGroup(
    id: _int(json['id']),
    name: json['name'] as String,
    sort: _intOrNull(json['sort']) ?? 0,
  );

  final int id;
  final String name;
  final int sort;
}

/// 上传进度（`GuokitIm.onSendProgress`）。
class ImSendProgress {
  const ImSendProgress({
    required this.clientMsgId,
    required this.sent,
    required this.total,
  });

  /// 哪条消息，对应 [ImMessage.clientMsgId]。
  final String clientMsgId;

  /// 已交给系统发送的字节数。等于 [total] 只表示发完了，服务端可能还在存，结果以消息状态为准。
  final int sent;
  final int total;
}

/// 「正在输入」的变化（`GuokitIm.onTyping`）。
class ImTyping {
  const ImTyping({
    required this.conversationId,
    required this.from,
    required this.active,
  });

  final int conversationId;

  /// 正在输入的人；客服会话里是客服号（`@cs` 或 `@cs:<主体标识>`）。
  final String from;

  /// true 显示「正在输入」，false 收起（过期，或收到了他的消息）。
  final bool active;
}

/// 黑名单的一项。
class ImBlockItem {
  const ImBlockItem({
    required this.userId,
    required this.createdAt,
    this.nickname = '',
    this.avatarUrl = '',
  });

  factory ImBlockItem.fromServer(Map json) => ImBlockItem(
    userId: json['user_id'] as String,
    createdAt: parseCst(json['created_at'] as String),
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
  );

  final String userId;

  /// 拉黑时间（UTC）。
  final DateTime createdAt;

  /// 被拉黑方的 IM 昵称、头像；对方没导入过 IM 或服务端早于 v1.30.0 时为空串。
  final String nickname;
  final String avatarUrl;
}

/// [GuokitIm.searchUser] 搜到的人（服务端 ≥ v1.30.0）。
class ImUserSearchResult {
  const ImUserSearchResult({
    required this.userId,
    required this.nickname,
    required this.avatarUrl,
    required this.matchedBy,
    required this.isFriend,
    required this.isSelf,
  });

  factory ImUserSearchResult.fromServer(Map json) => ImUserSearchResult(
    userId: json['user_id'] as String,
    nickname: (json['nickname'] as String?) ?? '',
    avatarUrl: (json['avatar_url'] as String?) ?? '',
    matchedBy: (json['matched_by'] as String?) ?? 'user_id',
    isFriend: (json['is_friend'] as bool?) ?? false,
    isSelf: (json['is_self'] as bool?) ?? false,
  );

  final String userId;
  final String nickname;
  final String avatarUrl;

  /// 按哪个字段命中：`user_id` 或 `search_key`。服务端不返回搜索号本身，界面显示用户输入的那串即可。
  final String matchedBy;

  /// 他是否已在我的好友列表里。
  final bool isFriend;

  /// 搜到的是不是我自己。
  final bool isSelf;
}

/// 举报原因编码（接入文档 §5.16）：色情低俗、诈骗、骚扰辱骂、广告营销、违法违规、其他。
const reportReasons = ['porn', 'fraud', 'harass', 'ad', 'illegal', 'other'];

/// 客服接待状态（接入文档 §10.4）。
enum ImCsStatus {
  /// 当前没有进行中的咨询。
  none,

  /// 机器人接待中，可以放「转人工」按钮（见 `GuokitIm.handoffCs`）。
  bot,

  /// 排队中。
  queued,

  /// 坐席接待中。
  active,
}

/// `GET /api/imcs/v1/state` 的结果，用于客服会话页顶部的状态条。服务端不推送，按需刷新。
class ImCsState {
  const ImCsState({
    required this.status,
    required this.sessionId,
    required this.queuePosition,
    this.agentsOnline = true,
    this.leaveEnabled = false,
  });

  /// 不认识的 status 按 [ImCsStatus.none] 处理，服务端将来加状态时不至于解析失败。
  factory ImCsState.fromServer(Map json) => ImCsState(
    status: ImCsStatus.values.firstWhere(
      (s) => s.name == json['status'],
      orElse: () => ImCsStatus.none,
    ),
    sessionId: (json['session_id'] as num).toInt(),
    queuePosition: (json['queue_position'] as num).toInt(),
    agentsOnline: json['agents_online'] as bool? ?? true,
    leaveEnabled: json['leave_enabled'] as bool? ?? false,
  );

  final ImCsStatus status;

  /// 当前这次接待的 id；[ImCsStatus.none] 时为 0。
  final int sessionId;

  /// 排队名次（含自己，排第一为 1）；非 [ImCsStatus.queued] 时为 0。
  final int queuePosition;

  /// 是否有坐席在（在线或忙碌）；坐席都满额时仍为 true。v1.13.0 之前的服务端不给，按 true。
  final bool agentsOnline;

  /// 站点是否开启了留言。v1.13.0 之前的服务端不给，按 false。
  final bool leaveEnabled;

  /// 现在可以给用户「留联系方式」的表单（见 `GuokitIm.leaveCs`）：排队中、没有坐席在、站点开了留言。
  bool get canLeave =>
      status == ImCsStatus.queued && !agentsOnline && leaveEnabled;
}
