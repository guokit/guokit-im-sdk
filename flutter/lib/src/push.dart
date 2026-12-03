/// 离线推送：通知参数解析，与登出时没解绑掉的设备的本地记录。
library;

import 'dart:convert';

import 'push_pending_stub.dart'
    if (dart.library.io) 'push_pending_io.dart'
    as impl;

/// IM 离线推送通知附带的跳转参数（接入文档 §5.20）。
class ImPushPayload {
  const ImPushPayload({
    required this.conversationId,
    required this.type,
    this.peer,
    this.groupId,
  });

  /// 会话号。
  final int conversationId;

  /// `c2c` / `group` / `service`，同 [ImConversation.type]。
  final String type;

  /// 单聊与客服：对方 user_id（客服为 `@cs` 或 `@cs:<主体标识>`）。
  final String? peer;

  /// 群聊：群号。
  final String? groupId;

  /// 解析推送插件给的通知参数：Map 或 JSON 字符串都接（阿里云插件在不同平台给的不一样），
  /// 也可以直接传插件回调里的整条消息（参数在它的 `extras` 里）。
  /// 不是 IM 的通知（没有 `im=1`）或缺会话号返回 null。
  static ImPushPayload? tryParse(Object? extras) {
    Object? decode(Object? v) {
      if (v is! String) return v;
      try {
        return jsonDecode(v);
      } catch (_) {
        return null;
      }
    }

    var data = decode(extras);
    if (data is Map && !data.containsKey('im')) {
      data = decode(data['extras'] ?? data['Extras'] ?? data['extra']);
    }
    if (data is! Map) return null;
    if ('${data['im'] ?? ''}' != '1') return null;
    final id = int.tryParse('${data['conversation_id'] ?? ''}');
    if (id == null || id <= 0) return null;
    String? str(String key) {
      final v = data is Map ? data[key] : null;
      return v is String && v.isNotEmpty ? v : null;
    }

    return ImPushPayload(
      conversationId: id,
      type: str('conv_type') ?? 'c2c',
      peer: str('peer'),
      groupId: str('group_id'),
    );
  }
}

/// 登出时没解绑掉的设备：设备号与当时的令牌。
typedef PendingUnbind = ({String deviceId, String token});

/// 读本地记录；没有、损坏或平台不支持都返回 null。
Future<PendingUnbind?> readPendingUnbind() async {
  try {
    final raw = await impl.read();
    if (raw == null || raw.isEmpty) return null;
    final m = jsonDecode(raw);
    if (m is! Map) return null;
    final d = '${m['device_id'] ?? ''}', t = '${m['token'] ?? ''}';
    if (d.isEmpty || t.isEmpty) return null;
    return (deviceId: d, token: t);
  } catch (_) {
    return null;
  }
}

/// 写本地记录，null 为删除。失败忽略：内存里还有一份，只是 App 被杀后补不了。
Future<void> writePendingUnbind(PendingUnbind? p) async {
  try {
    await impl.write(
      p == null ? null : jsonEncode({'device_id': p.deviceId, 'token': p.token}),
    );
  } catch (_) {}
}
