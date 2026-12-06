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
    // B 期：通用
    this.done = '完成',
    this.indexBar = '字母索引',
    this.unknownUser = '用户 {id}',
    this.rateLimited = '操作过于频繁，请稍后再试',
    // B 期：会话列表「+」菜单
    this.startGroupChat = '发起群聊',
    this.addFriend = '添加朋友',
    // B 期：通讯录
    this.contactsTitle = '通讯录',
    this.contactsSearchHint = '搜索备注或昵称',
    this.newFriends = '新的朋友',
    this.groupChats = '群聊',
    this.blocklist = '黑名单',
    this.allFriends = '全部',
    this.emptyContacts = '还没有好友',
    this.emptyGroupChats = '暂无群聊',
    // B 期：新的朋友
    this.requestsIn = '收到的',
    this.requestsOut = '发出的',
    this.accept = '同意',
    this.reject = '拒绝',
    this.requestPending = '等待验证',
    this.requestAccepted = '已添加',
    this.requestRejected = '已拒绝',
    this.requestExpired = '已过期',
    this.requestsTip = '超过 30 天未处理的申请自动过期；拒绝不会通知对方',
    this.emptyRequests = '暂无申请',
    // B 期：添加朋友
    this.addFriendHint = '账号或搜索号',
    this.addFriendTip = '需要完整输入对方的账号或搜索号，不支持按昵称模糊查找',
    this.matchedByUserId = '账号：{q}',
    this.matchedBySearchKey = '搜索号：{q}',
    this.view = '查看',
    this.userNotFound = '没有找到该用户',
    this.userNotFoundTip = '请确认账号或搜索号是否完整、正确',
    this.searchSelf = '这是你自己',
    // B 期：资料卡
    this.userCardTitle = '资料卡',
    this.nicknameLabel = '昵称：{name}',
    this.accountLabel = '账号：{id}',
    this.remarkAndGroups = '备注和分组',
    this.friendSince = '成为好友',
    this.sendMessage = '发消息',
    this.blockUser = '加入黑名单',
    this.blockConfirm = '对方不会收到通知。拉黑后对方发给你的消息会被拒收，也不能再申请加你为朋友。',
    this.deleteFriend = '删除好友',
    this.deleteFriendConfirm = '确定删除好友「{name}」？',
    this.addToContacts = '添加到通讯录',
    this.friendRequestTitle = '发送添加朋友申请',
    this.friendRequestDefault = '我是{name}',
    this.sendRequest = '发送申请',
    this.requestSent = '申请已发送',
    this.becameFriends = '已添加为好友',
    this.addDenied = '对方不允许加好友',
    this.addBlocked = '无法添加对方为好友',
    // B 期：备注与分组
    this.remark = '备注',
    this.remarkTip = '昵称：{name}。备注只有你自己能看到，清空后显示昵称',
    this.clearRemark = '清空备注',
    this.friendGroupsMulti = '分组（可多选）',
    this.manageFriendGroups = '管理分组',
    this.newFriendGroup = '新建分组',
    this.friendGroupName = '分组名称',
    // B 期：分组管理
    this.friendGroupsTitle = '好友分组',
    this.friendGroupsTip = '拖动右侧把手调整顺序；删除分组不会删除组里的好友',
    this.rename = '重命名',
    this.deleteFriendGroup = '删除分组',
    this.deleteFriendGroupConfirm = '删除分组「{name}」？组里的好友不会被删除。',
    this.dragToSort = '拖动排序',
    // B 期：群资料
    this.groupInfoTitle = '群聊信息',
    this.groupIdAndCount = '群号 {id} · {n} 人',
    this.inviteMember = '邀请',
    this.removeMember = '移出',
    this.viewAllMembers = '查看全部 {n} 名成员',
    this.groupNameLabel = '群聊名称',
    this.groupNotice = '群公告',
    this.notSet = '未设置',
    this.pinChat = '置顶聊天',
    this.groupManage = '群管理',
    this.muteAll = '全员禁言',
    this.muteAllTip = '开启后只有群主和管理员可以发言',
    this.inviteAdminOnly = '仅群主和管理员可邀请',
    this.groupAdmins = '群管理员',
    this.peopleCount = '{n} 人',
    this.transferOwner = '转让群主',
    this.clearHistory = '清空聊天记录',
    this.clearHistoryConfirm = '确定清空本群的聊天记录？',
    this.quitGroup = '退出群聊',
    this.quitGroupConfirm = '退出后，将不再接收此群聊的消息。',
    this.ownerQuitTip = '群主要先转让群主，才能退出群聊',
    this.dismissGroup = '解散群聊',
    this.dismissGroupConfirm = '解散后，所有成员都无法再发言。',
    this.roleOwner = '群主',
    this.roleAdmin = '管理员',
    this.roleMember = '成员',
    // B 期：群成员
    this.groupMembersTitle = '群成员',
    this.searchMembers = '搜索群成员',
    this.mutedRemaining = '禁言 · 还剩 {time}',
    this.joinedAt = '{role} · {date} 进群',
    this.viewProfile = '查看资料',
    this.setAdmin = '设为管理员',
    this.unsetAdmin = '取消管理员',
    this.muteMember = '禁言',
    this.unmuteMember = '解除禁言',
    this.muteDurations = const {
      600: '10 分钟',
      3600: '1 小时',
      43200: '12 小时',
      86400: '1 天',
      604800: '7 天',
      2592000: '30 天',
    },
    this.durationMinutes = '{n} 分钟',
    this.durationHours = '{n} 小时',
    this.durationDays = '{n} 天',
    this.kickMember = '移出群聊',
    this.kickConfirm = '确定将「{name}」移出群聊？',
    this.transferTo = '转让群主给他',
    this.transferConfirm = '确定将群主转让给「{name}」？转让后你将成为普通成员。',
    // B 期：选择好友
    this.selectFriendsTitle = '选择好友',
    this.doneWithCount = '完成（{n}）',
    this.searchFriends = '搜索好友',
    this.alreadyInGroup = '已在群里',
    this.inviteToGroup = '邀请进群',
    this.skippedMembers = '{n} 人未能加入',
    this.groupNameSeparator = '、',
    // B 期：群公告
    this.editNotice = '编辑',
    this.publish = '发布',
    this.noticePublishedAt = '{date} 发布',
    this.noticeEditTip = '只有群主和管理员可以编辑',
    this.noticeHint = '公告内容',
    this.noticePublishTip = '发布后会在群里发一条提示',
    this.emptyNotice = '暂无群公告',
    // B 期：隐私与黑名单
    this.privacyTitle = '隐私',
    this.addMeWhen = '加我为朋友时',
    this.addPolicyTitles = const ['需要我验证', '允许任何人直接加我', '不允许任何人加我'],
    this.addPolicyTips = const ['对方发申请，我同意后成为朋友', '对方点「添加」后直接成为朋友', '对方能搜到我，但发不了申请'],
    this.blocklistTip = '对方不会收到通知。拉黑后对方发给你的消息会被拒收，也不能再申请加你为朋友',
    this.unblock = '移出',
    this.blockedAt = '{date} 拉黑',
    this.emptyBlocklist = '黑名单是空的',
    // C 期：消息搜索与定位
    this.searchContacts = '联系人',
    this.searchGroups = '群聊',
    this.searchMessagesTitle = '聊天记录',
    this.searchMore = '查看更多',
    this.searchRelated = '{n} 条相关聊天记录',
    this.searchLoadMore = '继续加载',
    this.searchNoResult = '没有找到相关结果',
    this.searchFailed = '搜索失败，点击重试',
    this.searchNoMore = '没有更多了',
    this.findChatHistory = '查找聊天记录',
    this.conversationGone = '会话已不存在',
    this.backToLatest = '回到最新消息',
    // C 期：客服会话
    this.csTitle = '客服',
    this.csBot = '智能助手接待中',
    this.csHandoff = '转人工',
    this.csQueued = '排队中，前面还有 {n} 位',
    this.csQueuedNext = '排队中，马上为您接入',
    this.csOffline = '暂无客服在线，可以先留下联系方式',
    this.csOfflineWait = '暂无客服在线，请稍候',
    this.csActive = '人工客服接待中',
    this.csLeave = '留联系方式',
    this.leaveTitle = '留下联系方式',
    this.leaveTip = '客服上线后按您留的方式联系您。留言内容就是您刚才在会话里说的话，不用再填。',
    this.leaveName = '称呼（选填）',
    this.leavePhone = '手机号',
    this.leaveEmail = '邮箱',
    this.leaveOptional = '选填',
    this.leaveContactTip = '手机号与邮箱至少填一项',
    this.leaveDone = '已提交',
    this.ratingTitle = '请对本次服务进行评价',
    this.ratingLevels = const ['非常不满意', '不满意', '一般', '满意', '非常满意'],
    this.ratingScore = '{n} 星 · {label}',
    this.ratingComment = '说说您的感受（选填）',
    this.ratingCommentHint = '200 字以内',
    this.ratingSubmit = '提交评价',
    this.ratingDone = '已评价，感谢您的反馈',
    // 个人名片
    this.userCard = '[个人名片]',
    this.userCardLabel = '个人名片',
    this.recommendToFriend = '推荐给朋友',
    this.pickConversation = '选择会话',
    this.pickFriend = '选择好友',
    this.myself = '我自己',
    this.confirmSendCard = '把 {name} 的名片发给 {to}？',
    this.sent = '已发送',
    this.addByCard = '允许通过名片添加我',
    this.viaCard = '通过 {name} 的名片',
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

  // B 期：通用
  final String done;

  /// 首字母索引条的无障碍标签。
  final String indexBar;

  /// 没有昵称时的显示名，`{id}` 换成 userId。
  final String unknownUser;
  final String rateLimited;

  // B 期：会话列表「+」菜单
  final String startGroupChat;
  final String addFriend;

  // B 期：通讯录
  final String contactsTitle;
  final String contactsSearchHint;
  final String newFriends;

  /// 通讯录入口与群聊列表页标题。
  final String groupChats;
  final String blocklist;

  /// 分组 chips 的第一项。
  final String allFriends;
  final String emptyContacts;
  final String emptyGroupChats;

  // B 期：新的朋友
  final String requestsIn;
  final String requestsOut;
  final String accept;
  final String reject;

  /// 发出的申请还没处理。
  final String requestPending;
  final String requestAccepted;
  final String requestRejected;
  final String requestExpired;
  final String requestsTip;
  final String emptyRequests;

  // B 期：添加朋友
  final String addFriendHint;
  final String addFriendTip;

  /// 搜到的卡片副标题，`{q}` 换成输入的内容。
  final String matchedByUserId;
  final String matchedBySearchKey;
  final String view;
  final String userNotFound;
  final String userNotFoundTip;
  final String searchSelf;

  // B 期：资料卡
  final String userCardTitle;

  /// 有备注时显示的昵称行。
  final String nicknameLabel;
  final String accountLabel;
  final String remarkAndGroups;
  final String friendSince;
  final String sendMessage;
  final String blockUser;
  final String blockConfirm;
  final String deleteFriend;
  final String deleteFriendConfirm;
  final String addToContacts;
  final String friendRequestTitle;

  /// 申请附言默认值，`{name}` 换成本人昵称；本人昵称为空时附言留空。
  final String friendRequestDefault;
  final String sendRequest;
  final String requestSent;
  final String becameFriends;
  final String addDenied;

  /// 双方有拉黑关系时（`IM_BLOCKED`）。
  final String addBlocked;

  // B 期：备注与分组
  final String remark;
  final String remarkTip;
  final String clearRemark;
  final String friendGroupsMulti;
  final String manageFriendGroups;
  final String newFriendGroup;
  final String friendGroupName;

  // B 期：分组管理
  final String friendGroupsTitle;
  final String friendGroupsTip;
  final String rename;
  final String deleteFriendGroup;
  final String deleteFriendGroupConfirm;
  final String dragToSort;

  // B 期：群资料
  final String groupInfoTitle;
  final String groupIdAndCount;
  final String inviteMember;
  final String removeMember;
  final String viewAllMembers;
  final String groupNameLabel;
  final String groupNotice;
  final String notSet;
  final String pinChat;
  final String groupManage;
  final String muteAll;
  final String muteAllTip;
  final String inviteAdminOnly;
  final String groupAdmins;
  final String peopleCount;
  final String transferOwner;
  final String clearHistory;
  final String clearHistoryConfirm;
  final String quitGroup;
  final String quitGroupConfirm;
  final String ownerQuitTip;
  final String dismissGroup;
  final String dismissGroupConfirm;

  /// 群角色标签。
  final String roleOwner;
  final String roleAdmin;
  final String roleMember;

  // B 期：群成员
  final String groupMembersTitle;
  final String searchMembers;
  final String mutedRemaining;
  final String joinedAt;
  final String viewProfile;
  final String setAdmin;
  final String unsetAdmin;
  final String muteMember;
  final String unmuteMember;

  /// 禁言时长选项：秒数 → 显示名，按表里顺序列出。
  final Map<int, String> muteDurations;

  /// 剩余时长。
  final String durationMinutes;
  final String durationHours;
  final String durationDays;
  final String kickMember;
  final String kickConfirm;
  final String transferTo;
  final String transferConfirm;

  // B 期：选择好友
  final String selectFriendsTitle;
  final String doneWithCount;
  final String searchFriends;
  final String alreadyInGroup;
  final String inviteToGroup;
  final String skippedMembers;

  /// 发起群聊的默认群名用它连接「我的昵称、前两位所选的昵称」。
  final String groupNameSeparator;

  // B 期：群公告
  final String editNotice;
  final String publish;
  final String noticePublishedAt;
  final String noticeEditTip;
  final String noticeHint;
  final String noticePublishTip;
  final String emptyNotice;

  // B 期：隐私与黑名单
  final String privacyTitle;
  final String addMeWhen;

  /// 加好友方式，下标即 `addPolicy`：0 需要验证、1 任何人直接加、2 不允许。
  final List<String> addPolicyTitles;
  final List<String> addPolicyTips;
  final String blocklistTip;
  final String unblock;
  final String blockedAt;
  final String emptyBlocklist;

  // C 期：消息搜索与定位
  final String searchContacts;
  final String searchGroups;
  final String searchMessagesTitle;
  final String searchMore;

  /// 一个会话里命中的条数；还有下一页时 `{n}` 是「已加载数+」，如「20+」。
  final String searchRelated;
  final String searchLoadMore;
  final String searchNoResult;
  final String searchFailed;
  final String searchNoMore;
  final String findChatHistory;

  /// 搜索结果推不出会话对方（本机没有这个会话、命中的是自己发的）时的提示。
  final String conversationGone;
  final String backToLatest;

  // C 期：客服会话
  /// 客服会话没有昵称时的标题。
  final String csTitle;
  final String csBot;
  final String csHandoff;

  /// 排队中，`{n}` 是排在自己前面的人数。
  final String csQueued;
  final String csQueuedNext;
  final String csOffline;
  final String csOfflineWait;
  final String csActive;
  final String csLeave;
  final String leaveTitle;
  final String leaveTip;
  final String leaveName;
  final String leavePhone;
  final String leaveEmail;
  final String leaveOptional;
  final String leaveContactTip;
  final String leaveDone;
  final String ratingTitle;

  /// 1–5 星各自的说法，下标 0 是 1 星。
  final List<String> ratingLevels;
  final String ratingScore;
  final String ratingComment;
  final String ratingCommentHint;
  final String ratingSubmit;
  final String ratingDone;

  // 个人名片
  /// 搜索摘要等处的前缀，后接昵称。
  final String userCard;

  /// 名片气泡左下角、「+」面板里的字样。
  final String userCardLabel;
  final String recommendToFriend;
  final String pickConversation;

  /// 发名片时选好友（单选）的标题。
  final String pickFriend;

  /// 选好友单选列表顶部那一行：发自己的名片。
  final String myself;

  /// `{name}` 名片主人，`{to}` 发给谁。
  final String confirmSendCard;
  final String sent;
  final String addByCard;

  /// 好友申请里的推荐人，`{name}` 换成推荐人昵称。
  final String viaCard;
}
