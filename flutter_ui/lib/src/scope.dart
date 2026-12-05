import 'dart:async';

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import 'callbacks.dart';
import 'more_item.dart';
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
    this.messageBuilders = const {},
    this.morePanelItems = const [],
    this.messageMenuItems,
    this.myNickname = '',
    this.myAvatarUrl = '',
  });

  final GuokitIm im;
  final Widget child;

  /// 皮肤；也可以放进宿主 `ThemeData.extensions`。
  final ImUiTheme? theme;
  final ImUiStrings strings;
  final ImUiCallbacks callbacks;

  /// 按消息 `type` 覆盖气泡内容；builder 返回 null 时走默认渲染。
  final Map<String, ImMessageBuilder> messageBuilders;

  /// 「+」面板里接在内置项（相册、拍摄、文件）后面的宿主扩展项。
  final List<ImMoreItem> morePanelItems;

  /// 长按消息菜单里接在内置项（复制、撤回、举报）后面的宿主扩展项，按消息返回；返回空列表不追加。
  final ImMessageMenuBuilder? messageMenuItems;

  /// 本人昵称与头像，聊天页里本人头像用（SDK 不提供本人资料，群聊里优先用群成员资料）。
  final String myNickname;
  final String myAvatarUrl;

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

/// 自定义气泡：返回 null 时走默认渲染。
typedef ImMessageBuilder = Widget? Function(BuildContext context, ImMessage message);

/// 长按菜单的宿主扩展项。
typedef ImMessageMenuBuilder = List<ImMenuItem> Function(ImMessage message);

/// [GuokitImUi] 向下提供的数据。
@immutable
class ImUiScopeData {
  const ImUiScopeData({
    required this.im,
    required this.theme,
    required this.strings,
    required this.callbacks,
    this.messageBuilders = const {},
    this.morePanelItems = const [],
    this.messageMenuItems,
    this.myNickname = '',
    this.myAvatarUrl = '',
  });

  final GuokitIm im;
  final ImUiTheme? theme;
  final ImUiStrings strings;
  final ImUiCallbacks callbacks;
  final Map<String, ImMessageBuilder> messageBuilders;
  final List<ImMoreItem> morePanelItems;
  final ImMessageMenuBuilder? messageMenuItems;
  final String myNickname;
  final String myAvatarUrl;
}

/// 组件内部用：把当前的 [GuokitImUi] 带进新路由。宿主把 `GuokitImUi` 放在某个页面子树里时，
/// `Navigator.push` 出去的页面不在它下面，靠这个补上。
Widget carryImUi(BuildContext context, Widget child) => _ImUiInherited(data: GuokitImUi.of(context), child: child);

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
      messageBuilders: widget.messageBuilders,
      morePanelItems: widget.morePanelItems,
      messageMenuItems: widget.messageMenuItems,
      myNickname: widget.myNickname,
      myAvatarUrl: widget.myAvatarUrl,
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
      old.data.callbacks != data.callbacks ||
      old.data.messageBuilders != data.messageBuilders ||
      old.data.morePanelItems != data.morePanelItems ||
      old.data.messageMenuItems != data.messageMenuItems ||
      old.data.myNickname != data.myNickname ||
      old.data.myAvatarUrl != data.myAvatarUrl;
}
