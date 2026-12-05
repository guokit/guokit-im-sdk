import 'package:guokit_im/guokit_im.dart';

import '../strings.dart';

/// 居中灰色提示类消息：撤回、群变动、`@system` 发的其他消息。
bool isTipMessage(ImMessage m) => m.isRecalled || m.type == 'group_tip' || m.from == '@system';

/// 提示的文字。[nameOf] 把 userId 换成显示名（群成员缓存，不在缓存里返回 userId）；
/// 群变动消息里 [nameOf] 查不到的人（已退群）再用 content 的昵称快照 `names`。
String tipText(
  ImMessage m,
  ImUiStrings s, {
  required String Function(String userId) nameOf,
  required String? me,
  required bool isGroup,
}) {
  final snap = m.content['names'];
  String who(String id) {
    if (id == '@system') return s.system;
    if (id == me) return s.you;
    final n = nameOf(id);
    if (n != id) return n;
    final v = snap is Map ? snap[id] : null;
    return v is String && v.isNotEmpty ? v : id;
  }

  if (m.isRecalled) {
    final String name;
    switch (m.recalledBy) {
      case 'agent':
      case 'server':
      case 'admin':
        name = s.admin;
      default:
        name = m.isSelf ? s.you : (isGroup ? nameOf(m.from) : s.peer);
    }
    return s.recalled.replaceAll('{name}', name);
  }

  if (m.type != 'group_tip') {
    final t = m.content['text'];
    return t is String && t.isNotEmpty ? t : s.tipOther;
  }

  final c = m.content;
  final op = who(c['operator'] as String? ?? '@system');
  final raw = c['targets'];
  final targets = raw is List ? raw.whereType<String>().map(who).join('、') : '';
  String fill(String tpl, {String name = ''}) =>
      tpl.replaceAll('{op}', op).replaceAll('{targets}', targets).replaceAll('{name}', name);

  switch (c['action']) {
    case 'create':
      return fill(s.tipCreate);
    case 'join':
      return fill(s.tipJoin);
    case 'quit':
      return fill(s.tipQuit);
    case 'kick':
      return fill(s.tipKick);
    case 'dismiss':
      return fill(s.tipDismiss);
    case 'update':
      final fields = c['fields'];
      final name = fields is Map ? fields['name'] : null;
      return name is String ? fill(s.tipRename, name: name) : fill(s.tipUpdate);
    case 'notice':
      return fill(s.tipNotice);
    case 'role':
      return fill(c['role'] == 1 ? s.tipAdminOn : s.tipAdminOff);
    case 'transfer':
      return fill(s.tipTransfer);
    case 'mute':
      return fill(c['until'] == null ? s.tipUnmute : s.tipMute);
    default:
      return s.tipOther;
  }
}
