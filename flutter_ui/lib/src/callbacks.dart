import 'package:flutter/widgets.dart';
import 'package:guokit_im/guokit_im.dart';

/// 交给宿主处理的事件。组件包不接管路由：没传的回调，对应的点击不响应。
@immutable
class ImUiCallbacks {
  const ImUiCallbacks({
    this.onAvatarTap,
    this.onCardTap,
    this.onLocationTap,
    this.onGroupInfoTap,
    this.onKickedOut,
  });

  /// 点头像。参数是该用户的 userId。
  final void Function(BuildContext context, String userId)? onAvatarTap;

  /// 点业务卡片。不传时按 `appLink`、再按 `webLink` 用系统打开。
  final void Function(BuildContext context, ImCard card, ImMessage message)? onCardTap;

  /// 点位置消息。
  final void Function(BuildContext context, ImMessage message)? onLocationTap;

  /// 点群聊右上角的群资料按钮。
  final void Function(BuildContext context, String groupId)? onGroupInfoTap;

  /// 当前账号在别处登录或被服务端踢下线。宿主一般回登录页。
  final VoidCallback? onKickedOut;
}
