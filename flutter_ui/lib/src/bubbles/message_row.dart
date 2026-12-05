import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../contacts/user_card_page.dart';
import '../widgets/avatar.dart';
import 'content_bubbles.dart';

/// 居中灰色提示：撤回、群变动、时间分隔共用。
class ImCenterTip extends StatelessWidget {
  const ImCenterTip(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 8),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: theme.timeDividerFontSize, color: theme.secondaryText),
        ),
      ),
    );
  }
}

/// 聊天页的一条普通消息：头像、群里对方的名字、气泡、发送状态、已读 / 未读、「AI 生成」。
class ImMessageRow extends StatelessWidget {
  const ImMessageRow({
    super.key,
    required this.message,
    required this.senderName,
    this.senderAvatarUrl = '',
    this.showName = false,
    this.read,
    this.onResend,
    this.onLongPress,
    this.onImageTap,
    this.onVideoTap,
    this.onVoiceTap,
    this.localBytes,
    this.progress,
    this.playing = false,
  });

  final ImMessage message;
  final String senderName;
  final String senderAvatarUrl;

  /// 群聊里对方的消息在气泡上方显示名字。
  final bool showName;

  /// 本人已确认消息的已读状态；null 不显示。
  final bool? read;

  /// 点 failed 消息的「!」。rejected 的不走这里，直接提示原因。
  final void Function(ImMessage message)? onResend;

  /// 长按（桌面右键）气泡。[bubble] 是气泡在屏幕上的位置，菜单贴着它弹。
  final void Function(ImMessage message, Rect bubble)? onLongPress;
  final void Function(ImMessage message)? onImageTap;
  final void Function(ImMessage message)? onVideoTap;
  final void Function(ImMessage message)? onVoiceTap;
  final Uint8List? localBytes;
  final double? progress;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final s = scope.strings;
    final m = message;
    final self = m.isSelf;
    final small = Theme.of(context).textTheme.bodySmall?.copyWith(color: theme.secondaryText, fontSize: 11);

    // 自己的头像、系统与客服坐席（`@` 开头）不响应；宿主传了 onAvatarTap 走宿主的，否则开内置资料卡。
    final tappable = !self && !m.from.startsWith('@');
    final avatar = ImAvatar(
      id: m.from,
      name: senderName,
      url: senderAvatarUrl,
      size: theme.avatarSize,
      shape: theme.avatarShape,
      onTap: tappable
          ? () => openUserCard(context, m.from, nickname: senderName, avatarUrl: senderAvatarUrl)
          : null,
    );

    Widget? status;
    switch (m.status) {
      case ImMessageStatus.sending:
        status = const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2));
      case ImMessageStatus.failed:
      case ImMessageStatus.rejected:
        final rejected = m.status == ImMessageStatus.rejected;
        status = Semantics(
          button: true,
          label: rejected ? s.sendRejected : s.operationFailed,
          child: InkResponse(
            key: const Key('im-send-failed'),
            radius: 16,
            onTap: () {
              if (rejected) {
                final msg = m.errorMessage;
                ScaffoldMessenger.maybeOf(
                  context,
                )?.showSnackBar(SnackBar(content: Text(msg == null || msg.isEmpty ? s.sendRejected : msg)));
              } else {
                onResend?.call(m);
              }
            },
            child: Icon(Icons.error, color: theme.danger, size: 20),
          ),
        );
      case ImMessageStatus.sent:
        status = null;
    }

    final content = Builder(
      builder: (ctx) {
        void open() {
          final box = ctx.findRenderObject() as RenderBox?;
          if (box == null || !box.hasSize) return;
          onLongPress!(m, box.localToGlobal(Offset.zero) & box.size);
        }

        return GestureDetector(
          key: const Key('im-bubble'),
          onLongPress: onLongPress == null ? null : open,
          onSecondaryTap: onLongPress == null ? null : open,
          child: ImMessageContent(
            message: m,
            onImageTap: onImageTap,
            onVideoTap: onVideoTap,
            onVoiceTap: onVoiceTap,
            localBytes: localBytes,
            progress: progress,
            playing: playing,
          ),
        );
      },
    );

    final column = Column(
      crossAxisAlignment: self ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        if (showName && !self)
          Padding(
            padding: const EdgeInsets.only(bottom: 3, left: 2),
            child: Text(senderName, style: small),
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (self && status != null) ...[status, const SizedBox(width: 6)],
            Flexible(child: content),
          ],
        ),
        if (read != null && self)
          Padding(
            padding: const EdgeInsets.only(top: 3, right: 2),
            child: Text(
              read! ? s.read : s.unreadMark,
              style: small?.copyWith(color: read! ? theme.secondaryText : theme.accent),
            ),
          ),
        if (m.isBot)
          Padding(
            padding: const EdgeInsets.only(top: 3, left: 2),
            child: Text(s.aiGenerated, style: small),
          ),
      ],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: self ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: self
            ? [Flexible(child: column), const SizedBox(width: 8), avatar]
            : [avatar, const SizedBox(width: 8), Flexible(child: column)],
      ),
    );
  }
}
