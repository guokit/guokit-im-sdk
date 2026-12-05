import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import 'callbacks.dart';
import 'strings.dart';
import 'theme.dart';

/// IM 组件的根。放在 `MaterialApp` 外层或某个页面子树上，下面的 IM 页面从这里取 SDK 实例与配置。
///
/// [im] 由宿主创建并 `login`，组件包不负责 dispose。
class GuokitImUi extends StatefulWidget {
  const GuokitImUi({
    super.key,
    required this.im,
    required this.child,
    this.theme,
    this.strings = const ImUiStrings(),
    this.callbacks = const ImUiCallbacks(),
  });

  final GuokitIm im;
  final Widget child;

  /// 皮肤；也可以放进宿主 `ThemeData.extensions`。
  final ImUiTheme? theme;
  final ImUiStrings strings;
  final ImUiCallbacks callbacks;

  /// 取最近的 [GuokitImUi]。找不到时抛 [FlutterError]，提示把页面放进 `GuokitImUi` 下面。
  static ImUiScopeData of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<_ImUiInherited>();
    if (scope == null) {
      throw FlutterError('没有找到 GuokitImUi：IM 页面要放在 GuokitImUi 下面。');
    }
    return scope.data;
  }

  /// 补齐后的皮肤：合并 `GuokitImUi.theme` 与宿主 `ThemeData.extensions` 里的 [ImUiTheme]。
  static ImUiResolvedTheme themeOf(BuildContext context) {
    final data = of(context);
    final t = Theme.of(context);
    final base = t.extension<ImUiTheme>() ?? const ImUiTheme();
    return base.merge(data.theme).resolve(t.colorScheme);
  }

  @override
  State<GuokitImUi> createState() => _GuokitImUiState();
}

/// [GuokitImUi] 向下提供的数据。
@immutable
class ImUiScopeData {
  const ImUiScopeData({
    required this.im,
    required this.theme,
    required this.strings,
    required this.callbacks,
  });

  final GuokitIm im;
  final ImUiTheme? theme;
  final ImUiStrings strings;
  final ImUiCallbacks callbacks;
}

class _GuokitImUiState extends State<GuokitImUi> {
  StreamSubscription<void>? _kicked;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(GuokitImUi old) {
    super.didUpdateWidget(old);
    if (old.im != widget.im) {
      _kicked?.cancel();
      _listen();
    }
  }

  void _listen() {
    _kicked = widget.im.onKickedOut.listen((_) => widget.callbacks.onKickedOut?.call());
  }

  @override
  void dispose() {
    _kicked?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _ImUiInherited(
    data: ImUiScopeData(
      im: widget.im,
      theme: widget.theme,
      strings: widget.strings,
      callbacks: widget.callbacks,
    ),
    child: widget.child,
  );
}

class _ImUiInherited extends InheritedWidget {
  const _ImUiInherited({required this.data, required super.child});

  final ImUiScopeData data;

  @override
  bool updateShouldNotify(_ImUiInherited old) =>
      old.data.im != data.im ||
      old.data.theme != data.theme ||
      old.data.strings != data.strings ||
      old.data.callbacks != data.callbacks;
}
