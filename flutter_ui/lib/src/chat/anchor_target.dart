import 'package:guokit_im/guokit_im.dart';

/// 从一条搜索结果推出会话对方：群为 `groupId`，单聊为 `peerId`。推不出返回 null。
///
/// 本地有会话用会话的；没有时群看 `message.groupId`，单聊只能取对方发的消息的 `from`
/// （本机没有会话时，自己发的消息 `to` 为空串）。
({String? peerId, String? groupId})? anchorTarget(ImMessage message, ImConversation? conversation) {
  if (message.seq == null || message.conversationId == null) return null;
  if (conversation != null) {
    final g = conversation.group;
    return g != null ? (peerId: null, groupId: g.groupId) : (peerId: conversation.peer.userId, groupId: null);
  }
  final gid = message.groupId;
  if (gid != null && gid.isNotEmpty) return (peerId: null, groupId: gid);
  if (message.isSelf || message.from.isEmpty) return null;
  return (peerId: message.from, groupId: null);
}
