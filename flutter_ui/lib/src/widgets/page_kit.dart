// 好友线与群线内置页共用的小件：显示名、错误提示、确认框、输入框、设置行。
library;

import 'package:flutter/material.dart';
import 'package:guokit_im/guokit_im.dart';

import '../scope.dart';
import '../strings.dart';

/// 好友的显示名：备注 > 昵称 > userId。
String friendDisplayName(ImFriend f) =>
    f.remark.isNotEmpty ? f.remark : (f.nickname.isNotEmpty ? f.nickname : f.userId);

/// 接口错误的提示：服务端给了原因就用它，否则「操作失败」。
String imErrorText(Object e, ImUiStrings s) =>
    e is ImApiException && e.message.isNotEmpty ? e.message : s.operationFailed;

/// 本地日期 `yyyy/MM/dd`。
String imDate(DateTime t) {
  final l = t.toLocal();
  return '${l.year}/${l.month.toString().padLeft(2, '0')}/${l.day.toString().padLeft(2, '0')}';
}

void imTip(BuildContext context, String text) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

/// 二次确认，确定返回 true。[danger] 时确定按钮用警示色。
Future<bool> imConfirm(
  BuildContext context, {
  String? title,
  required String content,
  String? ok,
  bool danger = false,
}) async {
  final s = GuokitImUi.of(context).strings;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: title == null ? null : Text(title),
      content: Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(s.cancel)),
        TextButton(
          key: const Key('im-confirm-ok'),
          onPressed: () => Navigator.pop(ctx, true),
          style: danger ? TextButton.styleFrom(foregroundColor: Theme.of(ctx).colorScheme.error) : null,
          child: Text(ok ?? s.confirm),
        ),
      ],
    ),
  );
  return r == true;
}

/// 单行输入框弹窗（新建 / 重命名分组等），取消返回 null，返回值已去首尾空白。
Future<String?> imPrompt(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  int? maxLength,
}) {
  final s = GuokitImUi.of(context).strings;
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: TextField(
        key: const Key('im-prompt-field'),
        controller: ctrl,
        autofocus: true,
        maxLength: maxLength,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(s.cancel)),
        TextButton(
          key: const Key('im-prompt-ok'),
          onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
          child: Text(s.confirm),
        ),
      ],
    ),
  ).whenComplete(ctrl.dispose);
}

/// 内置页之间跳转：把 [GuokitImUi] 带进新路由。
Future<T?> imPush<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(MaterialPageRoute<T>(builder: (_) => carryImUi(context, page)));

/// 设置类页面的白底分组块。
class ImSection extends StatelessWidget {
  const ImSection({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    // 用 Material 而不是带底色的 Container：里面的 InkWell / ListTile 水波纹要画在它上面。
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 0.5, thickness: 0.5, indent: 16, color: theme.divider),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// 设置行：左标题，右值，可点时带箭头。
class ImSettingTile extends StatelessWidget {
  const ImSettingTile({super.key, required this.title, this.value, this.trailing, this.onTap, this.color});

  final String title;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;

  /// 标题颜色（退群、删除等用警示色）。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = GuokitImUi.themeOf(context);
    return InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 54),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Text(title, style: TextStyle(fontSize: 16, color: color)),
            const SizedBox(width: 16),
            Expanded(
              child: value == null
                  ? const SizedBox()
                  : Text(
                      value!,
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, color: theme.secondaryText),
                    ),
            ),
            ?trailing,
            if (onTap != null && trailing == null) ...[
              const SizedBox(width: 4),
              Icon(Icons.chevron_right, size: 20, color: theme.secondaryText),
            ],
          ],
        ),
      ),
    );
  }
}
