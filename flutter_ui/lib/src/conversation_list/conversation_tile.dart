import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../strings.dart';
import '../util/time_format.dart';
import '../widgets/avatar.dart';
import '../widgets/group_avatar.dart';

/// 会话的显示名：群用群名（空时「群聊」），单聊优先备注、再昵称、最后 userId。
String conversationTitle(ImConversation c, ImUiStrings s) {
  final g = c.group;
  if (g != null) return g.name.isNotEmpty ? g.name : s.groupChat;
  final p = c.peer;
  if (p.remark.isNotEmpty) return p.remark;
  if (p.nickname.isNotEmpty) return p.nickname;
  return p.userId;
}

/// 会话列表的一行。
class ImConversationTile extends StatelessWidget {
  const ImConversationTile({
    super.key,
    required this.conversation,
    this.onTap,
    this.onLongPress,
    this.now,
  });

  final ImConversation conversation;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 测试用：固定「现在」。
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final s = scope.strings;
    final c = conversation;
    final g = c.group;
    final title = conversationTitle(c, s);
    final unread = c.unread;
    final tt = Theme.of(context).textTheme;
    final size = theme.avatarSize * 1.2;

    // 已退群的拉不到成员，直接用单色块。
    Widget avatar = g != null && !g.quit
        ? ImGroupAvatar(groupId: g.groupId, name: title, url: g.avatarUrl, size: size)
        : ImAvatar(
            id: g?.groupId ?? c.peer.userId,
            name: title,
            url: g?.avatarUrl ?? c.peer.avatarUrl,
            size: size,
            shape: g != null ? theme.groupAvatarShape : theme.avatarShape,
          );
    if (unread > 0) {
      avatar = Stack(clipBehavior: Clip.none, children: [
        avatar,
        Positioned(
          top: c.muted ? -3 : -6,
          right: c.muted ? -3 : -8,
          child: c.muted
              ? Container(
                  key: const Key('im-unread-dot'),
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: theme.danger,
                    shape: BoxShape.circle,
                    border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
                  ),
                )
              : Container(
                  key: const Key('im-unread-badge'),
                  constraints: const BoxConstraints(minWidth: 20),
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.danger,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    style: TextStyle(color: theme.onDanger, fontSize: 11, fontWeight: FontWeight.w600, height: 1),
                  ),
                ),
        ),
      ]);
    }

    final last = c.lastMessage;
    final preview = last?.preview ?? '';
    final time = formatConversationTime(c.lastMsgAt, now ?? DateTime.now(), s);

    return Material(
      color: c.pinned ? Theme.of(context).colorScheme.surfaceContainerHigh : Theme.of(context).colorScheme.surface,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTap: onLongPress, // Web、桌面端右键
        child: Semantics(
          button: true,
          label: unread > 0 ? '$title，$unread 条未读' : title,
          excludeSemantics: false,
          child: Container(
            height: 72,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              avatar,
              const SizedBox(width: 12),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.divider, width: 0.5))),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Row(children: [
                      Expanded(
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: tt.titleMedium?.copyWith(fontSize: 16, fontWeight: FontWeight.w500)),
                      ),
                      const SizedBox(width: 8),
                      Text(time, style: tt.bodySmall?.copyWith(color: theme.secondaryText)),
                    ]),
                    const SizedBox(height: 4),
                    Row(children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(children: [
                            if (c.atMe && unread > 0) TextSpan(text: s.atMe, style: TextStyle(color: theme.danger)),
                            TextSpan(text: preview),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodyMedium?.copyWith(color: theme.secondaryText),
                        ),
                      ),
                      if (c.muted) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.notifications_off_outlined, size: 16, color: theme.secondaryText, semanticLabel: s.mute),
                      ],
                    ]),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
