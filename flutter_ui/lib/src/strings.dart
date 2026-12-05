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
    this.typing = '对方正在输入…',
    this.notInGroup = '你已不在群聊中',
    this.read = '已读',
    this.unreadMark = '未读',
    this.aiGenerated = 'AI 生成',
    this.send = '发送',
    this.sendRejected = '消息未能发出',
    this.you = '你',
    this.peer = '对方',
    this.admin = '管理员',
    this.system = '系统',
    this.recalled = '{name}撤回了一条消息',
    this.image = '[图片]',
    this.voice = '[语音]',
    this.video = '[视频]',
    this.file = '[文件]',
    this.location = '[位置]',
    this.unsupported = '[暂不支持的消息]',
    this.tipCreate = '{op}创建了群聊',
    this.tipJoin = '{op}邀请{targets}加入了群聊',
    this.tipQuit = '{targets}退出了群聊',
    this.tipKick = '{op}将{targets}移出了群聊',
    this.tipDismiss = '群聊已解散',
    this.tipUpdate = '{op}修改了群资料',
    this.tipRename = '{op}将群名改为「{name}」',
    this.tipNotice = '{op}更新了群公告',
    this.tipAdminOn = '{targets}成为管理员',
    this.tipAdminOff = '{targets}不再是管理员',
    this.tipTransfer = '{targets}成为新群主',
    this.tipMute = '{targets}被禁言',
    this.tipUnmute = '{targets}被解除禁言',
    this.tipOther = '[群通知]',
    this.mentionTitle = '选择提醒的人',
    this.search = '搜索',
    this.atAll = '所有人',
    this.emoji = '表情',
    this.keyboard = '键盘',
    this.more = '更多',
    this.cardKinds = const {
      'order': '订单',
      'product': '商品',
      'service': '服务',
      'article': '文章',
      'page': '页面',
      'ticket': '工单',
    },
    this.cardKindOther = '链接',
    this.album = '相册',
    this.camera = '拍摄',
    this.fileItem = '文件',
    this.holdToTalk = '按住 说话',
    this.releaseToSend = '松开 发送',
    this.slideUpToCancel = '手指上滑，取消发送',
    this.releaseToCancel = '松开手指，取消发送',
    this.tooShort = '说话时间太短',
    this.noMicPermission = '没有麦克风权限',
    this.voiceInput = '语音输入',
    this.fileTooLarge = '文件过大，最大 {mb} MB',
    this.videoUnreadable = '读不了这个视频',
    this.copy = '复制',
    this.copied = '已复制',
    this.recall = '撤回',
    this.report = '举报',
    this.reportReasons = const {
      'porn': '色情低俗',
      'fraud': '诈骗',
      'harass': '骚扰辱骂',
      'ad': '广告营销',
      'illegal': '违法违规',
      'other': '其他',
    },
    this.alsoBlock = '同时拉黑对方',
    this.submit = '提交',
    this.reported = '已提交，我们会尽快处理',
    this.reportDuplicated = '已有一条待处理的举报',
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

  /// 单聊标题栏副标题。
  final String typing;

  /// 已退群时替代输入框的提示。
  final String notInGroup;
  final String read;
  final String unreadMark;

  /// 客服机器人消息的标注。
  final String aiGenerated;
  final String send;

  /// 被拒收（rejected）且服务端没给原因时的提示。
  final String sendRejected;

  /// 撤回、群提示里指代人：本人、单聊对方、管理员、系统。
  final String you;
  final String peer;
  final String admin;
  final String system;

  /// 撤回提示，`{name}` 换成撤回人。
  final String recalled;

  /// 没有专门气泡时的兜底文字。
  final String image;
  final String voice;
  final String video;
  final String file;
  final String location;
  final String unsupported;

  /// 群变动提示：`{op}` 操作人，`{targets}` 被操作的人（顿号连接），`{name}` 新群名。
  final String tipCreate;
  final String tipJoin;
  final String tipQuit;
  final String tipKick;
  final String tipDismiss;
  final String tipUpdate;
  final String tipRename;
  final String tipNotice;
  final String tipAdminOn;
  final String tipAdminOff;
  final String tipTransfer;
  final String tipMute;
  final String tipUnmute;
  final String tipOther;

  /// @ 选成员面板。
  final String mentionTitle;
  final String search;
  final String atAll;

  /// 输入栏按钮的无障碍标签。
  final String emoji;
  final String keyboard;
  final String more;

  /// 业务卡片 `kind` 的显示名；不在表里的显示 [cardKindOther]。
  final Map<String, String> cardKinds;
  final String cardKindOther;

  /// 「+」面板内置项。
  final String album;
  final String camera;
  final String fileItem;

  /// 按住说话。
  final String holdToTalk;
  final String releaseToSend;
  final String slideUpToCancel;
  final String releaseToCancel;
  final String tooShort;
  final String noMicPermission;
  final String voiceInput;

  /// 超过站点上限，`{mb}` 换成上限。
  final String fileTooLarge;
  final String videoUnreadable;

  /// 长按消息菜单。
  final String copy;
  final String copied;
  final String recall;
  final String report;

  /// 举报原因显示名，key 是 SDK `reportReasons`；举报弹窗按 SDK 列表顺序显示。
  final Map<String, String> reportReasons;
  final String alsoBlock;
  final String submit;
  final String reported;
  final String reportDuplicated;
}
