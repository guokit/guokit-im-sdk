import 'package:flutter/material.dart';

/// 常用 Unicode emoji，按国内 IM 的常用顺序。
const imEmojis = <String>[
  '😀', '😁', '😂', '🤣', '😊', '😍', '😘', '😜', '🤔', '😏',
  '😎', '🥳', '😭', '😢', '😡', '😱', '😴', '🤗', '🙄', '😅',
  '😆', '😉', '😋', '😇', '🥰', '🤩', '😌', '😔', '😳', '🤯',
  '😤', '😷', '🤒', '🤧', '🥺', '😬', '🤐', '🤫', '🤭', '😶',
  '👍', '👎', '👏', '🙏', '💪', '👌', '✌️', '🤝', '👋', '🙌',
  '❤️', '💔', '💯', '🔥', '✨', '🎉', '🎁', '🌹', '☕', '🍺',
  '🍉', '🍰', '🧧', '💰', '📅', '⏰', '✅', '❌', '❓', '⭐',
];

/// emoji 面板：点一个插到光标处，右下角删除键。
class ImEmojiPanel extends StatelessWidget {
  const ImEmojiPanel({super.key, required this.onPick, required this.onBackspace});

  final ValueChanged<String> onPick;
  final VoidCallback onBackspace;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 240,
      child: Stack(children: [
        GridView.count(
          crossAxisCount: 8,
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 56),
          children: [
            for (final e in imEmojis)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => onPick(e),
                child: Center(child: Text(e, style: const TextStyle(fontSize: 26))),
              ),
          ],
        ),
        Positioned(
          right: 12,
          bottom: 10,
          child: IconButton.filledTonal(
            key: const Key('im-emoji-backspace'),
            icon: const Icon(Icons.backspace_outlined),
            onPressed: onBackspace,
          ),
        ),
      ]),
    );
  }
}
