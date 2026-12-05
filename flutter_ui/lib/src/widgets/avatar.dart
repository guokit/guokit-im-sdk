import 'package:flutter/material.dart';

import '../theme.dart';

/// 头像：有图显示图，没图或加载失败显示名字首字，底色按 [id] 固定取色。
class ImAvatar extends StatelessWidget {
  const ImAvatar({
    super.key,
    required this.id,
    required this.name,
    this.url = '',
    this.size = 40,
    this.shape = ImAvatarShape.circle,
    this.onTap,
  });

  /// 用来取底色的稳定标识（userId 或 groupId）。
  final String id;

  /// 显示名，取第一个字作占位。
  final String name;
  final String url;
  final double size;
  final ImAvatarShape shape;
  final VoidCallback? onTap;

  /// 白字对比度都 ≥ 4.5:1 的底色。
  static const _palette = <Color>[
    Color(0xFF0F766E),
    Color(0xFFB45309),
    Color(0xFF7C3AED),
    Color(0xFFBE185D),
    Color(0xFF4D7C0F),
    Color(0xFF0369A1),
    Color(0xFF9A3412),
    Color(0xFF475569),
  ];

  static Color colorFor(String id) {
    var h = 0;
    for (final c in id.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return _palette[h % _palette.length];
  }

  static String initialOf(String name, String id) {
    final s = name.trim().isNotEmpty ? name.trim() : id;
    if (s.isEmpty) return '?';
    return String.fromCharCode(s.runes.first).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final radius = shape == ImAvatarShape.circle ? BorderRadius.circular(size / 2) : BorderRadius.circular(size / 4);
    final placeholder = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: colorFor(id),
      child: Text(
        initialOf(name, id),
        style: TextStyle(color: Colors.white, fontSize: size * 0.42, fontWeight: FontWeight.w600),
      ),
    );
    Widget child = url.isEmpty
        ? placeholder
        : Image.network(
            url,
            webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => placeholder,
          );
    child = ClipRRect(borderRadius: radius, child: child);
    child = Semantics(label: name.isEmpty ? id : name, image: true, child: child);
    if (onTap == null) return child;
    return GestureDetector(onTap: onTap, child: child);
  }
}
