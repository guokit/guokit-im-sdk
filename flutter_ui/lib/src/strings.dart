import 'package:flutter/foundation.dart';

/// 界面文案，默认中文；构造时逐项覆盖。后续各页面用到的文案都集中在这里。
@immutable
class ImUiStrings {
  const ImUiStrings({
    this.conversationsTitle = '消息',
    this.markAllRead = '全部已读',
    this.disconnected = '网络连接已断开，正在重连…',
    this.emptyConversations = '暂无消息',
    this.groupChat = '群聊',
    this.atMe = '[有人@我] ',
    this.pin = '置顶',
    this.unpin = '取消置顶',
    this.mute = '消息免打扰',
    this.unmute = '取消免打扰',
    this.deleteConversation = '删除会话',
    this.deleteConversationConfirm = '删除后，聊天记录将从本设备移除。',
    this.cancel = '取消',
    this.confirm = '确定',
    this.yesterday = '昨天',
    this.weekdays = const ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'],
    this.operationFailed = '操作失败',
  });

  final String conversationsTitle;
  final String markAllRead;
  final String disconnected;
  final String emptyConversations;

  /// 群名为空时的兜底名称。
  final String groupChat;

  /// 会话摘要前缀：群里有人 @ 我。
  final String atMe;
  final String pin;
  final String unpin;
  final String mute;
  final String unmute;
  final String deleteConversation;
  final String deleteConversationConfirm;
  final String cancel;
  final String confirm;
  final String yesterday;

  /// 周一到周日。
  final List<String> weekdays;
  final String operationFailed;
}
