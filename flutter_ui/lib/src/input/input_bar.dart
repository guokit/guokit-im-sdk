import 'package:flutter/material.dart';

import '../scope.dart';

/// 输入栏：多行文字框（最多 5 行自动增高）与发送按钮。
class ImInputBar extends StatefulWidget {
  const ImInputBar({super.key, required this.onSend, this.onChanged, this.disabledHint});

  /// 返回 false 时保留输入内容（例如还没发出去）。
  final Future<void> Function(String text) onSend;
  final VoidCallback? onChanged;

  /// 非空时整条换成灰色提示，不能输入（已退群）。
  final String? disabledHint;

  @override
  State<ImInputBar> createState() => _ImInputBarState();
}

class _ImInputBarState extends State<ImInputBar> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    _text.clear();
    setState(() {});
    await widget.onSend(t);
  }

  @override
  Widget build(BuildContext context) {
    final s = GuokitImUi.of(context).strings;
    final theme = GuokitImUi.themeOf(context);
    final scheme = Theme.of(context).colorScheme;
    final hint = widget.disabledHint;

    return Material(
      color: scheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: hint != null
              ? Container(
                  height: 40,
                  alignment: Alignment.center,
                  child: Text(hint, style: TextStyle(color: theme.secondaryText)),
                )
              : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(
                    child: TextField(
                      key: const Key('im-input'),
                      controller: _text,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 5,
                      textInputAction: TextInputAction.newline,
                      onChanged: (_) {
                        setState(() {});
                        widget.onChanged?.call();
                      },
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: scheme.surface,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    height: 40,
                    child: FilledButton(
                      key: const Key('im-send'),
                      onPressed: _text.text.trim().isEmpty ? null : _send,
                      child: Text(s.send),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }
}
