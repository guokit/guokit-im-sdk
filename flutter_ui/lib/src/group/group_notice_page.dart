import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../widgets/avatar.dart';
import '../widgets/page_kit.dart';

/// 群公告：查看发布人、时间、正文；群主和管理员可编辑（≤1000 字），「发布」调 `updateGroup(notice:)`，
/// 服务端会在群里发提示消息。接入方后端发布的（noticeBy 为 `@system`）显示「系统」。
class ImGroupNoticePage extends StatefulWidget {
  const ImGroupNoticePage({super.key, required this.group, this.nameOf, this.avatarOf});

  final ImGroup group;

  /// 发布人的显示名与头像（群成员缓存）；不传显示 userId。
  final String Function(String userId)? nameOf;
  final String Function(String userId)? avatarOf;

  @override
  State<ImGroupNoticePage> createState() => _ImGroupNoticePageState();
}

class _ImGroupNoticePageState extends State<ImGroupNoticePage> {
  late ImGroup _group = widget.group;
  bool _editing = false;
  bool _busy = false;
  late final _text = TextEditingController(text: widget.group.notice);

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    final scope = GuokitImUi.of(context);
    setState(() => _busy = true);
    try {
      final g = await scope.im.updateGroup(_group.groupId, notice: _text.text.trim());
      if (!mounted) return;
      setState(() {
        _group = g;
        _editing = false;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      imTip(context, imErrorText(e, scope.strings));
    }
  }

  String _time(DateTime t) {
    final l = t.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${imDate(t)} ${two(l.hour)}:${two(l.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final cs = Theme.of(context).colorScheme;
    final g = _group;
    final canEdit = g.role >= 1 && !g.quit && !g.dismissed;
    final small = TextStyle(fontSize: 13, color: theme.secondaryText);

    if (_editing) {
      return Scaffold(
        appBar: AppBar(
          leadingWidth: 72,
          leading: TextButton(
            onPressed: _busy ? null : () => setState(() => _editing = false),
            child: Text(s.cancel),
          ),
          title: Text(s.groupNotice),
          centerTitle: true,
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                key: const Key('im-notice-publish'),
                onPressed: _busy || _text.text.trim() == g.notice ? null : _publish,
                style: FilledButton.styleFrom(backgroundColor: theme.accent, visualDensity: VisualDensity.compact),
                child: Text(s.publish),
              ),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(
              child: TextField(
                key: const Key('im-notice-field'),
                controller: _text,
                autofocus: true,
                maxLength: 1000,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: InputDecoration(
                  hintText: s.noticeHint,
                  filled: true,
                  fillColor: cs.surfaceContainerLow,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(s.noticePublishTip, style: small),
          ]),
        ),
      );
    }

    final by = g.noticeBy;
    final isSystem = by == '@system';
    final name = isSystem ? s.system : (widget.nameOf?.call(by) ?? by);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.groupNotice),
        centerTitle: true,
        actions: [
          if (canEdit)
            TextButton(
              key: const Key('im-notice-edit'),
              onPressed: () => setState(() {
                _text.text = g.notice;
                _editing = true;
              }),
              child: Text(s.editNotice, style: TextStyle(color: theme.accent, fontSize: 16)),
            ),
        ],
      ),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (g.notice.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 48),
            child: Text(s.emptyNotice, textAlign: TextAlign.center, style: TextStyle(color: theme.secondaryText)),
          )
        else ...[
          if (by.isNotEmpty)
            Row(children: [
              ImAvatar(
                id: by,
                name: name,
                url: isSystem ? '' : (widget.avatarOf?.call(by) ?? ''),
                size: 36,
                shape: theme.avatarShape,
              ),
              const SizedBox(width: 12),
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                if (g.noticeAt != null) Text(s.noticePublishedAt.replaceAll('{date}', _time(g.noticeAt!)), style: small),
              ]),
            ]),
          const SizedBox(height: 16),
          SelectableText(g.notice, style: const TextStyle(fontSize: 16, height: 1.7)),
        ],
        const SizedBox(height: 24),
        Text(s.noticeEditTip, style: small.copyWith(fontSize: 12)),
      ]),
    );
  }
}
