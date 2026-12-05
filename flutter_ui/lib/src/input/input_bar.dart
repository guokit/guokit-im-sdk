import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import 'emoji_panel.dart';
import 'mention.dart';
import 'mention_picker.dart';
import 'voice_button.dart';

/// 输入栏：多行文字框（最多 5 行自动增高）、emoji 面板、有字时「+」换成「发送」；群里输入「@」选成员。
class ImInputBar extends StatefulWidget {
  const ImInputBar({
    super.key,
    required this.onSend,
    this.onChanged,
    this.disabledHint,
    this.members,
    this.canAtAll = false,
    this.morePanel,
    this.onVoice,
    this.beforeSend,
  });

  /// 发送前调；返回 false 时不发、输入框内容保留（锚点模式下先回到最新，失败就不发）。
  final Future<bool> Function()? beforeSend;

  /// 发文字；[at] 是群里 @ 的 userId（`@all` 为所有人），单聊为空。
  final Future<void> Function(String text, List<String> at) onSend;
  final VoidCallback? onChanged;

  /// 非空时整条换成灰色提示，不能输入（已退群）。
  final String? disabledHint;

  /// 群成员；非 null 时输入「@」弹出选成员。
  final List<ImGroupMember> Function()? members;

  /// 本人是群主或管理员，能 @所有人。
  final bool canAtAll;

  /// 「+」面板；为 null 时不显示「+」，空输入时发送键置灰。
  final Widget? morePanel;

  /// 录好一段语音；为 null 时不显示语音切换（Web 上就是这样）。
  final Future<void> Function(String path, Duration duration)? onVoice;

  @override
  State<ImInputBar> createState() => _ImInputBarState();
}

enum _Panel { none, emoji, more }

class _ImInputBarState extends State<ImInputBar> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _mentions = MentionEditing();
  String _last = '';
  _Panel _panel = _Panel.none;
  bool _voice = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus && _panel != _Panel.none) setState(() => _panel = _Panel.none);
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _set(TextEditingValue v) {
    _text.value = v;
    _last = v.text;
    setState(() {});
    widget.onChanged?.call();
  }

  void _onChanged(String _) {
    final old = _last;
    final fixed = _mentions.onChanged(old, _text.value);
    if (!identical(fixed, _text.value) && fixed.text != _text.text) {
      _set(fixed);
      return;
    }
    _last = _text.text;
    setState(() {});
    widget.onChanged?.call();
    final sel = _text.selection.baseOffset;
    if (widget.members != null && _text.text.length > old.length && sel > 0 && _text.text[sel - 1] == '@') {
      _pickMention(sel - 1);
    }
  }

  Future<void> _pickMention(int atIndex) async {
    final m = await showMentionPicker(
      context,
      members: widget.members!(),
      canAtAll: widget.canAtAll,
      me: GuokitImUi.of(context).im.currentUserId,
    );
    if (!mounted || m == null) return;
    _set(_mentions.insert(_text.value, atIndex, m));
    _focus.requestFocus();
  }

  void _insert(String s) {
    final v = _text.value;
    final text = v.text;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: text.length);
    final next = text.replaceRange(sel.start, sel.end, s);
    _set(
      TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: sel.start + s.length),
      ),
    );
  }

  void _backspace() {
    final v = _text.value;
    final text = v.text;
    final sel = v.selection.isValid ? v.selection : TextSelection.collapsed(offset: text.length);
    if (!sel.isCollapsed) {
      _set(
        TextEditingValue(
          text: text.replaceRange(sel.start, sel.end, ''),
          selection: TextSelection.collapsed(offset: sel.start),
        ),
      );
      return;
    }
    if (sel.start == 0) return;
    // 按字形删一个（emoji 可能占多个码元）。
    final before = text.substring(0, sel.start).characters;
    final head = before.skipLast(1).toString();
    final next = TextEditingValue(
      text: head + text.substring(sel.start),
      selection: TextSelection.collapsed(offset: head.length),
    );
    _set(_mentions.onChanged(text, next));
  }

  Future<void> _send() async {
    final raw = _text.text;
    final t = raw.trim();
    if (t.isEmpty) return;
    final before = widget.beforeSend;
    if (before != null && !await before()) return;
    if (!mounted || _text.text != raw) return;
    final at = widget.members == null ? const <String>[] : _mentions.atIds(raw);
    _mentions.clear();
    _set(const TextEditingValue());
    await widget.onSend(t, at);
  }

  void _toggle(_Panel p) {
    if (_panel == p) {
      setState(() => _panel = _Panel.none);
      _focus.requestFocus();
    } else {
      _focus.unfocus();
      setState(() => _panel = p);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final hint = widget.disabledHint;
    final hasText = _text.text.trim().isNotEmpty;

    if (hint != null) {
      return Material(
        color: scheme.surfaceContainer,
        child: SafeArea(
          top: false,
          child: Container(
            height: 56,
            alignment: Alignment.center,
            child: Text(hint, style: TextStyle(color: theme.secondaryText)),
          ),
        ),
      );
    }

    final showMore = widget.morePanel != null && (!hasText || _voice);
    final onVoice = widget.onVoice;
    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (onVoice != null)
                    IconButton(
                      key: const Key('im-voice-toggle'),
                      tooltip: _voice ? s.keyboard : s.voiceInput,
                      icon: Icon(_voice ? Icons.keyboard_outlined : Icons.mic_none),
                      onPressed: () {
                        setState(() {
                          _voice = !_voice;
                          _panel = _Panel.none;
                        });
                        if (_voice) {
                          _focus.unfocus();
                        } else {
                          _focus.requestFocus();
                        }
                      },
                    ),
                  Expanded(
                    child: _voice && onVoice != null
                        ? ImVoiceButton(onRecorded: onVoice)
                        : TextField(
                            key: const Key('im-input'),
                            controller: _text,
                            focusNode: _focus,
                            minLines: 1,
                            maxLines: 5,
                            textInputAction: TextInputAction.newline,
                            onChanged: _onChanged,
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: scheme.surface,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                  ),
                  IconButton(
                    key: const Key('im-emoji'),
                    tooltip: _panel == _Panel.emoji ? s.keyboard : s.emoji,
                    icon: Icon(_panel == _Panel.emoji ? Icons.keyboard_outlined : Icons.emoji_emotions_outlined),
                    onPressed: () {
                      if (_voice) setState(() => _voice = false);
                      _toggle(_Panel.emoji);
                    },
                  ),
                  if (showMore)
                    IconButton(
                      key: const Key('im-more'),
                      tooltip: s.more,
                      icon: const Icon(Icons.add_circle_outline),
                      onPressed: () => _toggle(_Panel.more),
                    )
                  else
                    SizedBox(
                      height: 40,
                      child: FilledButton(
                        key: const Key('im-send'),
                        onPressed: hasText ? _send : null,
                        child: Text(s.send),
                      ),
                    ),
                ],
              ),
            ),
            if (_panel == _Panel.emoji) ImEmojiPanel(onPick: _insert, onBackspace: _backspace),
            if (_panel == _Panel.more && widget.morePanel != null) widget.morePanel!,
          ],
        ),
      ),
    );
  }
}
