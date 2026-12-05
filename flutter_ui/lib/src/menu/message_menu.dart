import 'package:flutter/material.dart';

import '../input/more_panel.dart';

/// 长按消息菜单：压暗背景，深色横排菜单贴在气泡上方（上方放不下时放下方），按消息左右对齐。
///
/// 点一项先关菜单再执行，执行时用的是调用方的 context。
Future<void> showMessageMenu(
  BuildContext context, {
  required Rect anchor,
  required bool alignRight,
  required List<ImPanelEntry> entries,
}) async {
  final picked = await showGeneralDialog<ImPanelEntry>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x73111827),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (ctx, _, _) => CustomSingleChildLayout(
      delegate: _MenuLayout(anchor: anchor, alignRight: alignRight, padding: MediaQuery.paddingOf(ctx)),
      child: _Menu(entries: entries),
    ),
    transitionBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  );
  picked?.onTap();
}

class _Menu extends StatelessWidget {
  const _Menu({required this.entries});

  final List<ImPanelEntry> entries;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF1F2937),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          children: [
            for (final e in entries)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.of(context).pop(e),
                child: SizedBox(
                  width: 64,
                  height: 60,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(e.icon, color: Colors.white, size: 20),
                      const SizedBox(height: 4),
                      Text(
                        e.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 12),
                      ),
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

class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout({required this.anchor, required this.alignRight, required this.padding});

  static const _gap = 10.0;
  static const _margin = 16.0;

  final Rect anchor;
  final bool alignRight;
  final EdgeInsets padding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints.loose(Size(constraints.maxWidth - _margin * 2, constraints.maxHeight));

  @override
  Offset getPositionForChild(Size size, Size child) {
    var x = alignRight ? anchor.right - child.width : anchor.left;
    x = x.clamp(_margin, size.width - child.width - _margin);
    var y = anchor.top - _gap - child.height;
    if (y < padding.top + 8) y = anchor.bottom + _gap;
    y = y.clamp(padding.top + 8, size.height - padding.bottom - child.height - 8);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuLayout old) =>
      old.anchor != anchor || old.alignRight != alignRight || old.padding != padding;
}
