// 搜索结果的片段截取、关键词高亮与点结果跳上下文，全局搜索与会话内搜索共用。
library;

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../chat/anchor_target.dart';
import '../chat/chat_page.dart';
import '../scope.dart';
import '../strings.dart';
import '../widgets/page_kit.dart';

/// 服务端搜的那几处文字（接入文档 §5.19）拼成一行：文字、文件名、位置的地点名与地址、名片昵称、custom 的 desc。
String searchSource(ImMessage m, ImUiStrings s) {
  final c = m.content;
  switch (m.type) {
    case 'file':
      return '${s.file} ${m.fileName ?? ''}';
    case 'location':
      final parts = [
        for (final k in const ['name', 'address'])
          if ((c[k] as String?)?.trim().isNotEmpty ?? false) (c[k] as String).trim(),
      ];
      return '${s.location} ${parts.join(' · ')}';
    case 'user_card':
      return '${s.userCard} ${m.userCard?.nickname ?? ''}';
    case 'custom':
      return (c['desc'] as String?) ?? '';
    default:
      return (c['text'] as String?) ?? '';
  }
}

/// [text] 里关键词第一次出现的位置（不区分大小写），没有返回 -1。
int indexOfKeyword(String text, String keyword) {
  if (keyword.isEmpty) return -1;
  final lt = text.toLowerCase();
  // 少数字符转小写后长度会变，位置对不上就不高亮。
  if (lt.length != text.length) return -1;
  return lt.indexOf(keyword.toLowerCase());
}

/// 以关键词为中心截取：关键词前面超过 [lead] 个字时截掉，前面加「…」。换行压成空格。
String searchSnippet(String text, String keyword, {int lead = 10}) {
  final t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final i = indexOfKeyword(t, keyword);
  if (i <= lead) return t;
  return '…${t.substring(i - lead)}';
}

/// 把 [text] 里所有关键词（不区分大小写）标成 [highlight] 色。
TextSpan highlightSpan(String text, String keyword, Color highlight, {TextStyle? style}) {
  final spans = <TextSpan>[];
  final lt = text.toLowerCase();
  final lk = keyword.toLowerCase();
  if (lk.isEmpty || lt.length != text.length) return TextSpan(text: text, style: style);
  var start = 0;
  while (true) {
    final i = lt.indexOf(lk, start);
    if (i < 0) break;
    if (i > start) spans.add(TextSpan(text: text.substring(start, i)));
    spans.add(
      TextSpan(
        text: text.substring(i, i + lk.length),
        style: TextStyle(color: highlight),
      ),
    );
    start = i + lk.length;
  }
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return TextSpan(style: style, children: spans);
}

/// 点一条搜索结果：推得出会话对方就进聊天页锚点模式，推不出提示「会话已不存在」。
void openSearchHit(BuildContext context, ImMessage message, ImConversation? conversation) {
  if (anchorTarget(message, conversation) == null) {
    imTip(context, GuokitImUi.of(context).strings.conversationGone);
    return;
  }
  imPush(context, ImChatPage.anchor(message, conversation: conversation));
}

/// 搜索页顶部的圆角输入框。
class ImSearchField extends StatelessWidget {
  const ImSearchField({super.key, required this.controller, this.autofocus = false, this.onChanged, this.onSubmitted});

  final TextEditingController controller;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, v, _) => TextField(
        key: const Key('im-search-input'),
        controller: controller,
        autofocus: autofocus,
        maxLength: 50,
        textInputAction: TextInputAction.search,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        decoration: InputDecoration(
          isDense: true,
          counterText: '',
          hintText: s.search,
          prefixIcon: const Icon(Icons.search, size: 20),
          suffixIcon: v.text.isEmpty
              ? null
              : IconButton(
                  key: const Key('im-search-clear'),
                  icon: const Icon(Icons.cancel, size: 18),
                  onPressed: () {
                    controller.clear();
                    onChanged?.call('');
                  },
                ),
          filled: true,
          fillColor: cs.surfaceContainerLow,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
        ),
      ),
    );
  }
}

/// 搜索结果区块：灰色间隔 + 白底，带小标题。
class ImSearchBlock extends StatelessWidget {
  const ImSearchBlock({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  title!,
                  style: TextStyle(fontSize: 13, color: theme.secondaryText, fontWeight: FontWeight.w500),
                ),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// 一行搜索结果：左头像，右标题（可带时间）+ 副标题。
class ImSearchRow extends StatelessWidget {
  const ImSearchRow({
    super.key,
    required this.avatar,
    required this.title,
    this.subtitle,
    this.time,
    this.onTap,
    this.subtitleLines = 1,
    this.smallTitle = false,
  });

  final Widget avatar;
  final InlineSpan title;
  final InlineSpan? subtitle;
  final String? time;
  final VoidCallback? onTap;
  final int subtitleLines;

  /// 会话内搜索：标题是发送人名，小一号灰色；副标题是正文。
  final bool smallTitle;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    final tt = Theme.of(context).textTheme;
    final titleStyle = smallTitle
        ? tt.bodySmall?.copyWith(fontSize: 13, color: theme.secondaryText)
        : tt.titleMedium?.copyWith(fontSize: 16, fontWeight: FontWeight.w400);
    final subStyle = smallTitle
        ? tt.bodyLarge?.copyWith(fontSize: 15)
        : tt.bodyMedium?.copyWith(color: theme.secondaryText);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 16),
        child: Row(
          crossAxisAlignment: smallTitle ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: avatar),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.fromLTRB(0, 10, 16, 10),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: theme.divider, width: 0.5)),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text.rich(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
                        ),
                        if (time != null) ...[
                          const SizedBox(width: 8),
                          Text(time!, style: tt.bodySmall?.copyWith(color: theme.secondaryText)),
                        ],
                      ],
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text.rich(subtitle!, maxLines: subtitleLines, overflow: TextOverflow.ellipsis, style: subStyle),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 结果块底部的一行文字按钮（查看更多、继续加载、点击重试）或提示。
class ImSearchFooter extends StatelessWidget {
  const ImSearchFooter({super.key, required this.text, this.onTap, this.loading = false, this.accent = false});

  final String text;
  final VoidCallback? onTap;
  final bool loading;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return InkWell(
      onTap: loading ? null : onTap,
      child: Container(
        height: 48,
        alignment: Alignment.center,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (loading) ...[
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
            ],
            Text(text, style: TextStyle(fontSize: 14, color: accent ? theme.accent : theme.secondaryText)),
          ],
        ),
      ),
    );
  }
}
