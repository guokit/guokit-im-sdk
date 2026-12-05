import 'package:flutter/widgets.dart';
import 'package:guokit_im/guokit_im.dart';

/// 当前聊天的对象，给「+」面板的宿主扩展项用：`im.sendCustom(target.to, data, desc, groupId: target.groupId)`。
@immutable
class ImChatTarget {
  const ImChatTarget({this.peerId, this.groupId, this.conversationId});

  /// 单聊对方；群聊为 null。
  final String? peerId;

  /// 群号；单聊为 null。
  final String? groupId;

  /// 会话 id；还没有会话时为 null。
  final int? conversationId;

  /// `send*` 的 `to` 参数：群聊传空串。
  String get to => peerId ?? '';
}

/// 「+」面板里宿主追加的一项。
@immutable
class ImMoreItem {
  const ImMoreItem({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final void Function(BuildContext context, ImChatTarget target) onTap;
}

/// 长按消息菜单里宿主追加的一项。
@immutable
class ImMenuItem {
  const ImMenuItem({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final void Function(BuildContext context, ImMessage message) onTap;
}
