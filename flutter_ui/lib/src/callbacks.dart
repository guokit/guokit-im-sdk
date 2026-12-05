import 'package:flutter/widgets.dart';
import 'package:guokit_im/guokit_im.dart';

/// 交给宿主处理的事件。传了就走宿主的；没传时打开组件内置页（点头像开资料卡，点群资料开群资料页）。
@immutable
class ImUiCallbacks {
  const ImUiCallbacks({
    this.onAvatarTap,
    this.onCardTap,
    this.onLocationTap,
    this.onGroupInfoTap,
    this.onKickedOut,
  });

  /// 点头像（聊天页、通讯录、新的朋友等处）。参数是该用户的 userId。点自己不回调。
  /// 不传时打开内置资料卡 `ImUserCardPage`。
  final void Function(BuildContext context, String userId)? onAvatarTap;

  /// 点业务卡片。不传时按 `appLink`、再按 `webLink` 用系统打开。
  final void Function(BuildContext context, ImCard card, ImMessage message)? onCardTap;

  /// 点位置消息。
  final void Function(BuildContext context, ImMessage message)? onLocationTap;

  /// 点群聊右上角的群资料按钮。不传时打开内置群资料页 `ImGroupInfoPage`。
  final void Function(BuildContext context, String groupId)? onGroupInfoTap;

  /// 当前账号在别处登录或被服务端踢下线。宿主一般回登录页。
  final VoidCallback? onKickedOut;
}
