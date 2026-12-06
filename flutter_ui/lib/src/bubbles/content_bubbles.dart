import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';
import 'package:url_launcher/url_launcher.dart';

import '../contacts/user_card_page.dart';
import '../scope.dart';
import '../theme.dart';
import '../util/platform.dart';
import '../widgets/avatar.dart';
import 'rating_card.dart';

/// 气泡内容。文字类走带底色的气泡，图片、文件、位置、卡片、视频自带外框。
class ImMessageContent extends StatelessWidget {
  const ImMessageContent({
    super.key,
    required this.message,
    this.onImageTap,
    this.onVideoTap,
    this.onVoiceTap,
    this.localBytes,
    this.progress,
    this.playing = false,
  });

  final ImMessage message;

  /// Web 上发送中的图的字节，上传完成前做占位。
  final Uint8List? localBytes;

  /// 上传进度 0–1；null 表示没在上传。
  final double? progress;

  /// 这条语音正在播放。
  final bool playing;
  final void Function(ImMessage message)? onImageTap;
  final void Function(ImMessage message)? onVideoTap;
  final void Function(ImMessage message)? onVoiceTap;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final custom = scope.messageBuilders[message.type]?.call(context, message);
    if (custom != null) return custom;
    final s = scope.strings;
    final m = message;
    switch (m.type) {
      case 'text':
        return ImTextBubble(message: m);
      case 'image':
        return _ImageBubble(message: m, onTap: onImageTap, localBytes: localBytes, progress: progress);
      case 'file':
        return _FileBubble(message: m, progress: progress);
      case 'location':
        return _LocationBubble(message: m);
      case 'user_card':
        final uc = m.userCard;
        if (uc == null) return ImTextBubble(message: m, text: s.unsupported);
        return _UserCardBubble(message: m, card: uc);
      case 'video':
        return _VideoBubble(message: m, onTap: onVideoTap, progress: progress);
      case 'voice':
        return _VoiceBubble(message: m, onTap: onVoiceTap, playing: playing);
      case 'custom':
        final sid = ratingSessionId(m);
        if (sid != null) return ImRatingCard(message: m, sessionId: sid);
        final card = m.card;
        if (card != null) return _CardBubble(message: m, card: card);
        final desc = m.content['desc'];
        return ImTextBubble(message: m, text: desc is String && desc.isNotEmpty ? desc : s.unsupported);
      default:
        return ImTextBubble(message: m, text: s.unsupported);
    }
  }
}

/// 带底色的文字气泡。群消息里 `@昵称` 高亮。
class ImTextBubble extends StatelessWidget {
  const ImTextBubble({super.key, required this.message, this.text, this.child});

  final ImMessage message;

  /// 不传时取 `content['text']`。
  final String? text;

  /// 替代文字的内容（语音气泡用）。
  final Widget? child;

  static final _mention = RegExp(r'@[^\s@]+');

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    final self = message.isSelf;
    final bg = self ? theme.myBubbleColor : theme.peerBubbleColor;
    final fg = self ? theme.myBubbleTextColor : theme.peerBubbleTextColor;
    final r = Radius.circular(theme.bubbleRadius);
    const tight = Radius.circular(4);
    final style = TextStyle(color: fg, fontSize: 16, height: 1.4);
    final raw = text ?? (message.content['text'] as String? ?? '');
    final hasAt = message.groupId != null && message.content['at'] is List;

    Widget body =
        child ??
        (hasAt
            ? Text.rich(TextSpan(children: _spans(raw, style, self ? fg : theme.accent)), style: style)
            : Text(raw, style: style));

    return Container(
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.66),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.only(
          topLeft: self ? r : tight,
          topRight: self ? tight : r,
          bottomLeft: r,
          bottomRight: r,
        ),
        border: self ? null : Border.all(color: theme.divider, width: 0.5),
      ),
      child: body,
    );
  }

  List<InlineSpan> _spans(String raw, TextStyle base, Color highlight) {
    final out = <InlineSpan>[];
    var i = 0;
    for (final m in _mention.allMatches(raw)) {
      if (m.start > i) out.add(TextSpan(text: raw.substring(i, m.start)));
      out.add(
        TextSpan(
          text: m.group(0),
          style: base.copyWith(color: highlight, fontWeight: FontWeight.w600),
        ),
      );
      i = m.end;
    }
    if (i < raw.length) out.add(TextSpan(text: raw.substring(i)));
    return out;
  }
}

/// 异步取现签地址；本组件存活期间只取一次。
class _AsyncUrl extends StatefulWidget {
  const _AsyncUrl({required this.load, required this.builder});

  final Future<String?> Function() load;
  final Widget Function(BuildContext context, String? url) builder;

  @override
  State<_AsyncUrl> createState() => _AsyncUrlState();
}

class _AsyncUrlState extends State<_AsyncUrl> {
  late final Future<String?> _f = Future.sync(widget.load).catchError((Object _) => null);

  @override
  Widget build(BuildContext context) =>
      FutureBuilder<String?>(future: _f, builder: (context, snap) => widget.builder(context, snap.data));
}

Size _fit(Object? w, Object? h, {double max = 180, double min = 80}) {
  final ww = w is num && w > 0 ? w.toDouble() : max;
  final hh = h is num && h > 0 ? h.toDouble() : max;
  final scale = max / (ww > hh ? ww : hh);
  return Size((ww * scale).clamp(min, max), (hh * scale).clamp(min, max));
}

BorderRadius _radius(ImUiResolvedTheme t) => BorderRadius.circular(t.bubbleRadius);

/// 上传中的半透明遮罩与百分比。
Widget _progressMask(double? p) => p == null
    ? const SizedBox.shrink()
    : Container(
        color: const Color(0x66000000),
        alignment: Alignment.center,
        child: Text('${(p * 100).round()}%', style: const TextStyle(color: Colors.white, fontSize: 14)),
      );

class _ImageBubble extends StatelessWidget {
  const _ImageBubble({required this.message, this.onTap, this.localBytes, this.progress});

  final ImMessage message;
  final void Function(ImMessage message)? onTap;
  final Uint8List? localBytes;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final size = _fit(message.content['width'], message.content['height']);
    final placeholder = Container(
      color: theme.divider,
      alignment: Alignment.center,
      child: Icon(Icons.image_outlined, color: theme.secondaryText),
    );
    return Semantics(
      image: true,
      label: scope.strings.image,
      child: GestureDetector(
        onTap: onTap == null || message.status != ImMessageStatus.sent ? null : () => onTap!(message),
        child: ClipRRect(
          borderRadius: _radius(theme),
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _local() ??
                    (message.status == ImMessageStatus.sent
                        ? _AsyncUrl(
                            load: () => scope.im.imageUrl(message),
                            builder: (context, url) => url == null || url.isEmpty
                                ? placeholder
                                : Image.network(
                                    url,
                                    webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => placeholder,
                                  ),
                          )
                        : placeholder),
                _progressMask(progress),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension on _ImageBubble {
  /// 本设备发出的图：上传完成前（以及刚完成时）用本地字节或文件，免得闪一下占位。
  Widget? _local() {
    final b = localBytes;
    if (b != null) return Image.memory(b, fit: BoxFit.cover, gaplessPlayback: true);
    final p = message.localPath;
    if (p != null && message.status != ImMessageStatus.sent) return localImage(p);
    return null;
  }
}

String formatFileSize(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

class _FileBubble extends StatelessWidget {
  const _FileBubble({required this.message, this.progress});

  final ImMessage message;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final name = message.fileName ?? scope.strings.file;
    final dot = name.lastIndexOf('.');
    final ext = dot > 0 && dot < name.length - 1 ? name.substring(dot + 1).toUpperCase() : '?';
    final tt = Theme.of(context).textTheme;
    return _Framed(
      onTap: message.status != ImMessageStatus.sent
          ? null
          : () async {
              final url = await Future.sync(() => scope.im.fileUrl(message)).catchError((Object _) => null);
              if (url != null && url.isNotEmpty) {
                await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
              }
            },
      child: SizedBox(
        width: 230,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.bodyMedium),
                  const SizedBox(height: 4),
                  Text(formatFileSize(message.fileSize), style: tt.bodySmall?.copyWith(color: theme.secondaryText)),
                  if (progress != null) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(value: progress, minHeight: 3),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 40,
              height: 46,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: theme.accent, borderRadius: BorderRadius.circular(6)),
              child: Text(
                ext.length > 4 ? ext.substring(0, 4) : ext,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onPrimary,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 白底细边框的外框，文件、位置、卡片、个人名片共用。
class _Framed extends StatelessWidget {
  const _Framed({required this.child, this.onTap, this.padding = const EdgeInsets.all(12)});

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return Material(
      color: Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: _radius(theme),
        side: BorderSide(color: theme.divider, width: 0.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

class _LocationBubble extends StatelessWidget {
  const _LocationBubble({required this.message});

  final ImMessage message;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final c = message.content;
    final name = (c['name'] as String?)?.trim();
    final address = (c['address'] as String?)?.trim();
    final tt = Theme.of(context).textTheme;
    final onTap = scope.callbacks.onLocationTap;
    return _Framed(
      padding: EdgeInsets.zero,
      onTap: onTap == null ? null : () => onTap(context, message),
      child: SizedBox(
        width: 230,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name == null || name.isEmpty ? scope.strings.location : name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodyMedium,
                  ),
                  if (address != null && address.isNotEmpty)
                    Text(
                      address,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: tt.bodySmall?.copyWith(color: theme.secondaryText),
                    ),
                ],
              ),
            ),
            Container(
              height: 90,
              color: theme.divider,
              alignment: Alignment.center,
              child: Icon(Icons.location_on, color: theme.danger, size: 32),
            ),
          ],
        ),
      ),
    );
  }
}

/// 个人名片：头像 + 昵称，分隔线，左下角「个人名片」。点开资料卡并带上名片来源；自己的名片不响应。
class _UserCardBubble extends StatelessWidget {
  const _UserCardBubble({required this.message, required this.card});

  final ImMessage message;
  final ImUserCard card;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final tt = Theme.of(context).textTheme;
    final name = card.nickname.isNotEmpty ? card.nickname : card.userId;
    final id = message.id;
    return _Framed(
      padding: EdgeInsets.zero,
      onTap: id == null
          ? null
          : () => openUserCard(
              context,
              card.userId,
              nickname: card.nickname,
              avatarUrl: card.avatarUrl,
              cardMessageId: id,
            ),
      child: SizedBox(
        width: 230,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  ImAvatar(id: card.userId, name: name, url: card.avatarUrl, size: 44, shape: theme.avatarShape),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.bodyLarge),
                  ),
                ],
              ),
            ),
            Divider(height: 0.5, thickness: 0.5, indent: 12, endIndent: 12, color: theme.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
              child: Text(scope.strings.userCardLabel, style: tt.labelSmall?.copyWith(color: theme.secondaryText)),
            ),
          ],
        ),
      ),
    );
  }
}

const _kindIcons = <String, IconData>{
  'order': Icons.receipt_long_outlined,
  'product': Icons.shopping_bag_outlined,
  'service': Icons.room_service_outlined,
  'article': Icons.article_outlined,
  'page': Icons.web_outlined,
  'ticket': Icons.support_agent_outlined,
};

class _CardBubble extends StatelessWidget {
  const _CardBubble({required this.message, required this.card});

  final ImMessage message;
  final ImCard card;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final tt = Theme.of(context).textTheme;
    final onCardTap = scope.callbacks.onCardTap;
    final link = card.appLink ?? card.webLink;
    final VoidCallback? onTap = onCardTap != null
        ? () => onCardTap(context, card, message)
        : link == null
        ? null
        : () => launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
    final image = card.image;
    return _Framed(
      onTap: onTap,
      child: SizedBox(
        width: 240,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (card.kind != null) ...[
              Row(
                children: [
                  Icon(_kindIcons[card.kind] ?? Icons.link, size: 14, color: theme.secondaryText),
                  const SizedBox(width: 4),
                  Text(
                    scope.strings.cardKinds[card.kind] ?? scope.strings.cardKindOther,
                    style: tt.labelSmall?.copyWith(color: theme.secondaryText),
                  ),
                ],
              ),
              const SizedBox(height: 6),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (image != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.network(
                      image,
                      webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(width: 56, height: 56, color: theme.divider),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(card.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.bodyMedium),
                      if (card.subtitle != null)
                        Text(
                          card.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall?.copyWith(color: theme.secondaryText),
                        ),
                    ],
                  ),
                ),
              ],
            ),
            if (card.fields.isNotEmpty) ...[
              Divider(height: 16, color: theme.divider),
              for (final f in card.fields.take(4))
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    children: [
                      Text(f.label, style: tt.bodySmall?.copyWith(color: theme.secondaryText)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          f.value,
                          textAlign: TextAlign.end,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tt.bodySmall,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

String formatDuration(Duration? d) {
  if (d == null) return '';
  final s = d.inSeconds;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

class _VideoBubble extends StatelessWidget {
  const _VideoBubble({required this.message, this.onTap, this.progress});

  final ImMessage message;
  final void Function(ImMessage message)? onTap;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final scope = GuokitImUi.of(context);
    final theme = GuokitImUi.themeOf(context);
    final size = _fit(message.content['width'], message.content['height'], max: 200);
    const dark = ColoredBox(color: Color(0xFF1F2328));
    return Semantics(
      button: true,
      label: scope.strings.video,
      child: GestureDetector(
        onTap: onTap == null || message.status != ImMessageStatus.sent ? null : () => onTap!(message),
        child: ClipRRect(
          borderRadius: _radius(theme),
          child: SizedBox.fromSize(
            size: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (message.status == ImMessageStatus.sent)
                  _AsyncUrl(
                    load: () => scope.im.videoCoverUrl(message),
                    builder: (context, url) => url == null || url.isEmpty
                        ? dark
                        : Image.network(
                            url,
                            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => dark,
                          ),
                  )
                else
                  dark,
                if (progress == null) const Center(child: Icon(Icons.play_circle_fill, color: Colors.white, size: 44)),
                _progressMask(progress),
                Positioned(
                  right: 8,
                  bottom: 6,
                  child: Text(
                    formatDuration(message.videoDuration),
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _VoiceBubble extends StatelessWidget {
  const _VoiceBubble({required this.message, this.onTap, this.playing = false});

  final ImMessage message;
  final void Function(ImMessage message)? onTap;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    final secs = message.voiceDuration?.inSeconds ?? 0;
    final fg = message.isSelf ? theme.myBubbleTextColor : theme.peerBubbleTextColor;
    // 宽度随时长变：1 秒 70，60 秒封顶 200。
    final width = 70.0 + (secs.clamp(1, 60) - 1) * (130 / 59);
    return GestureDetector(
      onTap: onTap == null || message.status != ImMessageStatus.sent ? null : () => onTap!(message),
      child: ImTextBubble(
        message: message,
        child: SizedBox(
          width: width,
          child: Row(
            mainAxisAlignment: message.isSelf ? MainAxisAlignment.end : MainAxisAlignment.start,
            textDirection: message.isSelf ? TextDirection.rtl : TextDirection.ltr,
            children: [
              Icon(playing ? Icons.stop_circle_outlined : Icons.graphic_eq, size: 18, color: fg),
              const SizedBox(width: 6),
              Text('$secs″', style: TextStyle(color: fg, fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}
