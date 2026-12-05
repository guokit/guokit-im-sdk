import 'package:flutter/material.dart';

/// 头像形状。
enum ImAvatarShape {
  /// 圆形。
  circle,

  /// 圆角方形。
  rounded,
}

/// IM 组件的皮肤。没设的项从宿主 [ColorScheme] 推，所以默认就跟宿主 App 一个颜色。
///
/// 取值顺序：`GuokitImUi.theme` → `Theme.of(context).extension<ImUiTheme>()` → 默认。
/// 两处都给时逐项合并，`GuokitImUi.theme` 里设了的优先。
@immutable
class ImUiTheme extends ThemeExtension<ImUiTheme> {
  const ImUiTheme({
    this.myBubbleColor,
    this.myBubbleTextColor,
    this.peerBubbleColor,
    this.peerBubbleTextColor,
    this.bubbleRadius,
    this.avatarShape,
    this.groupAvatarShape,
    this.avatarSize,
    this.chatBackground,
    this.timeDividerFontSize,
  });

  /// 本人气泡底色，默认 `primary`。
  final Color? myBubbleColor;

  /// 本人气泡文字色，默认 `onPrimary`。
  final Color? myBubbleTextColor;

  /// 对方气泡底色，默认 `surface`。
  final Color? peerBubbleColor;

  /// 对方气泡文字色，默认 `onSurface`。
  final Color? peerBubbleTextColor;

  /// 气泡圆角，默认 12。靠头像的那个角固定为 4。
  final double? bubbleRadius;

  /// 单聊头像形状，默认圆形。
  final ImAvatarShape? avatarShape;

  /// 群头像形状，默认圆角方形。
  final ImAvatarShape? groupAvatarShape;

  /// 聊天页头像边长，默认 40；会话列表固定为它的 1.2 倍。
  final double? avatarSize;

  /// 聊天页背景，默认 `surfaceContainerLow`。
  final Color? chatBackground;

  /// 时间分隔字号，默认 12。
  final double? timeDividerFontSize;

  /// 逐项合并：[other] 里设了的覆盖本对象。
  ImUiTheme merge(ImUiTheme? other) {
    if (other == null) return this;
    return ImUiTheme(
      myBubbleColor: other.myBubbleColor ?? myBubbleColor,
      myBubbleTextColor: other.myBubbleTextColor ?? myBubbleTextColor,
      peerBubbleColor: other.peerBubbleColor ?? peerBubbleColor,
      peerBubbleTextColor: other.peerBubbleTextColor ?? peerBubbleTextColor,
      bubbleRadius: other.bubbleRadius ?? bubbleRadius,
      avatarShape: other.avatarShape ?? avatarShape,
      groupAvatarShape: other.groupAvatarShape ?? groupAvatarShape,
      avatarSize: other.avatarSize ?? avatarSize,
      chatBackground: other.chatBackground ?? chatBackground,
      timeDividerFontSize: other.timeDividerFontSize ?? timeDividerFontSize,
    );
  }

  /// 用 [scheme] 补齐没设的项，得到组件实际用的值。
  ImUiResolvedTheme resolve(ColorScheme scheme) => ImUiResolvedTheme(
    myBubbleColor: myBubbleColor ?? scheme.primary,
    myBubbleTextColor: myBubbleTextColor ?? scheme.onPrimary,
    peerBubbleColor: peerBubbleColor ?? scheme.surface,
    peerBubbleTextColor: peerBubbleTextColor ?? scheme.onSurface,
    bubbleRadius: bubbleRadius ?? 12,
    avatarShape: avatarShape ?? ImAvatarShape.circle,
    groupAvatarShape: groupAvatarShape ?? ImAvatarShape.rounded,
    avatarSize: avatarSize ?? 40,
    chatBackground: chatBackground ?? scheme.surfaceContainerLow,
    timeDividerFontSize: timeDividerFontSize ?? 12,
    secondaryText: scheme.onSurfaceVariant,
    divider: scheme.outlineVariant,
    danger: scheme.error,
    onDanger: scheme.onError,
    accent: scheme.primary,
  );

  @override
  ImUiTheme copyWith({
    Color? myBubbleColor,
    Color? myBubbleTextColor,
    Color? peerBubbleColor,
    Color? peerBubbleTextColor,
    double? bubbleRadius,
    ImAvatarShape? avatarShape,
    ImAvatarShape? groupAvatarShape,
    double? avatarSize,
    Color? chatBackground,
    double? timeDividerFontSize,
  }) => ImUiTheme(
    myBubbleColor: myBubbleColor ?? this.myBubbleColor,
    myBubbleTextColor: myBubbleTextColor ?? this.myBubbleTextColor,
    peerBubbleColor: peerBubbleColor ?? this.peerBubbleColor,
    peerBubbleTextColor: peerBubbleTextColor ?? this.peerBubbleTextColor,
    bubbleRadius: bubbleRadius ?? this.bubbleRadius,
    avatarShape: avatarShape ?? this.avatarShape,
    groupAvatarShape: groupAvatarShape ?? this.groupAvatarShape,
    avatarSize: avatarSize ?? this.avatarSize,
    chatBackground: chatBackground ?? this.chatBackground,
    timeDividerFontSize: timeDividerFontSize ?? this.timeDividerFontSize,
  );

  @override
  ImUiTheme lerp(ImUiTheme? other, double t) {
    if (other == null) return this;
    return ImUiTheme(
      myBubbleColor: Color.lerp(myBubbleColor, other.myBubbleColor, t),
      myBubbleTextColor: Color.lerp(myBubbleTextColor, other.myBubbleTextColor, t),
      peerBubbleColor: Color.lerp(peerBubbleColor, other.peerBubbleColor, t),
      peerBubbleTextColor: Color.lerp(peerBubbleTextColor, other.peerBubbleTextColor, t),
      bubbleRadius: _lerpDouble(bubbleRadius, other.bubbleRadius, t),
      avatarShape: t < 0.5 ? avatarShape : other.avatarShape,
      groupAvatarShape: t < 0.5 ? groupAvatarShape : other.groupAvatarShape,
      avatarSize: _lerpDouble(avatarSize, other.avatarSize, t),
      chatBackground: Color.lerp(chatBackground, other.chatBackground, t),
      timeDividerFontSize: _lerpDouble(timeDividerFontSize, other.timeDividerFontSize, t),
    );
  }

  static double? _lerpDouble(double? a, double? b, double t) {
    if (a == null && b == null) return null;
    return (a ?? b!) + ((b ?? a!) - (a ?? b!)) * t;
  }
}

/// 补齐后的皮肤，组件内部用；每项都有值。
@immutable
class ImUiResolvedTheme {
  const ImUiResolvedTheme({
    required this.myBubbleColor,
    required this.myBubbleTextColor,
    required this.peerBubbleColor,
    required this.peerBubbleTextColor,
    required this.bubbleRadius,
    required this.avatarShape,
    required this.groupAvatarShape,
    required this.avatarSize,
    required this.chatBackground,
    required this.timeDividerFontSize,
    required this.secondaryText,
    required this.divider,
    required this.danger,
    required this.onDanger,
    required this.accent,
  });

  final Color myBubbleColor;
  final Color myBubbleTextColor;
  final Color peerBubbleColor;
  final Color peerBubbleTextColor;
  final double bubbleRadius;
  final ImAvatarShape avatarShape;
  final ImAvatarShape groupAvatarShape;
  final double avatarSize;
  final Color chatBackground;
  final double timeDividerFontSize;

  /// 次要文字（时间、摘要），取 `onSurfaceVariant`。
  final Color secondaryText;

  /// 分隔线，取 `outlineVariant`。
  final Color divider;

  /// 未读角标、失败标记，取 `error`。
  final Color danger;
  final Color onDanger;

  /// 强调色（@ 高亮等），取 `primary`。
  final Color accent;
}
