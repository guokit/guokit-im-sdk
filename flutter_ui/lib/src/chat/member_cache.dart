import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:guokit_im/guokit_im.dart';

/// 群成员名缓存：userId → 昵称、头像、角色。消息里没有发送人资料，群聊靠它解析。
///
/// 进群聊页拉全部成员（500 人封顶，每页 100 按游标翻），收到本群的 `onGroupChanged` 时重拉。
class GroupMemberCache extends ChangeNotifier {
  GroupMemberCache(this.im, this.groupId) {
    _sub = im.onGroupChanged.listen((c) {
      if (c.groupId.toLowerCase() == groupId.toLowerCase()) reload();
    });
    reload();
  }

  static const _max = 500;

  final GuokitIm im;
  final String groupId;
  StreamSubscription<ImGroupChange>? _sub;
  Map<String, ImGroupMember> _members = const {};
  int _gen = 0;
  bool _disposed = false;

  /// 当前在群的成员，按进群先后。
  List<ImGroupMember> get members => _members.values.toList(growable: false);

  ImGroupMember? operator [](String userId) => _members[userId];

  /// 显示名：在缓存里用昵称（空时 userId），不在（已退群）用 userId。
  String nameOf(String userId) {
    final m = _members[userId];
    return m == null || m.nickname.isEmpty ? userId : m.nickname;
  }

  Future<void> reload() async {
    final gen = ++_gen;
    final next = <String, ImGroupMember>{};
    String? cursor;
    try {
      do {
        final page = await im.groupMembers(groupId, cursor: cursor, limit: 100);
        for (final m in page.items) {
          next[m.userId] = m;
        }
        cursor = page.nextCursor;
      } while (cursor != null && next.length < _max);
    } catch (_) {
      // 拉不到就沿用旧的；名字退回显示 userId。
      return;
    }
    if (_disposed || gen != _gen) return;
    _members = next;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _sub?.cancel();
    super.dispose();
  }
}
