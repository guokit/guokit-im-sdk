// 界面文案，默认中文。键名与 Flutter `flutter_ui/lib/src/strings.dart` 一致（由它生成），Web 才有的另起新键。
// 占位符：{name} {op} {targets} {id} {date} {n} {q} {mb} {time} {role} {label}，由 fill() 替换。

export interface ImUiStrings {
  conversationsTitle: string
  markAllRead: string
  disconnected: string
  emptyConversations: string
  /** 群名为空时的兜底名称。 */
  groupChat: string
  /** 会话摘要前缀：群里有人 @ 我。 */
  atMe: string
  pin: string
  unpin: string
  mute: string
  unmute: string
  deleteConversation: string
  deleteConversationConfirm: string
  cancel: string
  confirm: string
  yesterday: string
  /** 周一到周日。 */
  weekdays: readonly string[]
  operationFailed: string
  /** 单聊标题栏副标题。 */
  typing: string
  /** 已退群时替代输入框的提示。 */
  notInGroup: string
  read: string
  unreadMark: string
  /** 客服机器人消息的标注。 */
  aiGenerated: string
  send: string
  /** 被拒收（rejected）且服务端没给原因时的提示。 */
  sendRejected: string
  /** 撤回、群提示里指代人：本人、单聊对方、管理员、系统。 */
  you: string
  peer: string
  admin: string
  system: string
  /** 撤回提示，`{name}` 换成撤回人。 */
  recalled: string
  /** 没有专门气泡时的兜底文字。 */
  image: string
  voice: string
  video: string
  file: string
  location: string
  unsupported: string
  /** 群变动提示：`{op}` 操作人，`{targets}` 被操作的人（顿号连接），`{name}` 新群名。 */
  tipCreate: string
  tipJoin: string
  tipQuit: string
  tipKick: string
  tipDismiss: string
  tipUpdate: string
  tipRename: string
  tipNotice: string
  tipAdminOn: string
  tipAdminOff: string
  tipTransfer: string
  tipMute: string
  tipUnmute: string
  tipOther: string
  /** @ 选成员面板。 */
  mentionTitle: string
  search: string
  atAll: string
  /** 输入栏按钮的无障碍标签。 */
  emoji: string
  keyboard: string
  more: string
  /** 业务卡片 `kind` 的显示名；不在表里的显示 [cardKindOther]。 */
  cardKinds: Readonly<Record<string, string>>
  cardKindOther: string
  /** 「+」面板内置项。 */
  album: string
  camera: string
  fileItem: string
  /** 按住说话。 */
  holdToTalk: string
  releaseToSend: string
  slideUpToCancel: string
  releaseToCancel: string
  tooShort: string
  noMicPermission: string
  voiceInput: string
  /** 超过站点上限，`{mb}` 换成上限。 */
  fileTooLarge: string
  videoUnreadable: string
  /** 长按消息菜单。 */
  copy: string
  copied: string
  recall: string
  report: string
  /** 举报原因显示名，key 是 SDK `reportReasons`；举报弹窗按 SDK 列表顺序显示。 */
  reportReasons: Readonly<Record<string, string>>
  alsoBlock: string
  submit: string
  reported: string
  reportDuplicated: string
  // B 期：通用
  done: string
  /** 首字母索引条的无障碍标签。 */
  indexBar: string
  /** 没有昵称时的显示名，`{id}` 换成 userId。 */
  unknownUser: string
  rateLimited: string
  // B 期：会话列表「+」菜单
  startGroupChat: string
  addFriend: string
  // B 期：通讯录
  contactsTitle: string
  contactsSearchHint: string
  newFriends: string
  /** 通讯录入口与群聊列表页标题。 */
  groupChats: string
  blocklist: string
  /** 分组 chips 的第一项。 */
  allFriends: string
  emptyContacts: string
  emptyGroupChats: string
  // B 期：新的朋友
  requestsIn: string
  requestsOut: string
  accept: string
  reject: string
  /** 发出的申请还没处理。 */
  requestPending: string
  requestAccepted: string
  requestRejected: string
  requestExpired: string
  requestsTip: string
  emptyRequests: string
  // B 期：添加朋友
  addFriendHint: string
  addFriendTip: string
  /** 搜到的卡片副标题，`{q}` 换成输入的内容。 */
  matchedByUserId: string
  matchedBySearchKey: string
  view: string
  userNotFound: string
  userNotFoundTip: string
  searchSelf: string
  // B 期：资料卡
  userCardTitle: string
  /** 有备注时显示的昵称行。 */
  nicknameLabel: string
  accountLabel: string
  remarkAndGroups: string
  friendSince: string
  sendMessage: string
  blockUser: string
  blockConfirm: string
  deleteFriend: string
  deleteFriendConfirm: string
  addToContacts: string
  friendRequestTitle: string
  /** 申请附言默认值，`{name}` 换成本人昵称；本人昵称为空时附言留空。 */
  friendRequestDefault: string
  sendRequest: string
  requestSent: string
  becameFriends: string
  addDenied: string
  /** 双方有拉黑关系时（`IM_BLOCKED`）。 */
  addBlocked: string
  // B 期：备注与分组
  remark: string
  remarkTip: string
  clearRemark: string
  friendGroupsMulti: string
  manageFriendGroups: string
  newFriendGroup: string
  friendGroupName: string
  // B 期：分组管理
  friendGroupsTitle: string
  friendGroupsTip: string
  rename: string
  deleteFriendGroup: string
  deleteFriendGroupConfirm: string
  dragToSort: string
  // B 期：群资料
  groupInfoTitle: string
  groupIdAndCount: string
  inviteMember: string
  removeMember: string
  viewAllMembers: string
  groupNameLabel: string
  groupNotice: string
  notSet: string
  pinChat: string
  groupManage: string
  muteAll: string
  muteAllTip: string
  inviteAdminOnly: string
  groupAdmins: string
  peopleCount: string
  transferOwner: string
  clearHistory: string
  clearHistoryConfirm: string
  quitGroup: string
  quitGroupConfirm: string
  ownerQuitTip: string
  dismissGroup: string
  dismissGroupConfirm: string
  /** 群角色标签。 */
  roleOwner: string
  roleAdmin: string
  roleMember: string
  // B 期：群成员
  groupMembersTitle: string
  searchMembers: string
  mutedRemaining: string
  joinedAt: string
  viewProfile: string
  setAdmin: string
  unsetAdmin: string
  muteMember: string
  unmuteMember: string
  /** 禁言时长选项：秒数 → 显示名，按表里顺序列出。 */
  muteDurations: Readonly<Record<string, string>>
  /** 剩余时长。 */
  durationMinutes: string
  durationHours: string
  durationDays: string
  kickMember: string
  kickConfirm: string
  transferTo: string
  transferConfirm: string
  // B 期：选择好友
  selectFriendsTitle: string
  doneWithCount: string
  /** 选择好友对话框右栏，`{n}` 已选人数、`{max}` 上限。Web 新键。 */
  selectedCount: string
  /** 资料卡陌生人形态的标签。Web 新键。 */
  notFriendYet: string
  /** 原地新建分组的确认按钮。Web 新键。 */
  add: string
  searchFriends: string
  alreadyInGroup: string
  inviteToGroup: string
  skippedMembers: string
  /** 发起群聊的默认群名用它连接「我的昵称、前两位所选的昵称」。 */
  groupNameSeparator: string
  // B 期：群公告
  editNotice: string
  publish: string
  noticePublishedAt: string
  noticeEditTip: string
  noticeHint: string
  noticePublishTip: string
  emptyNotice: string
  // B 期：隐私与黑名单
  privacyTitle: string
  addMeWhen: string
  /** 加好友方式，下标即 `addPolicy`：0 需要验证、1 任何人直接加、2 不允许。 */
  addPolicyTitles: readonly string[]
  addPolicyTips: readonly string[]
  blocklistTip: string
  unblock: string
  blockedAt: string
  emptyBlocklist: string
  // C 期：消息搜索与定位
  searchContacts: string
  searchGroups: string
  searchMessagesTitle: string
  searchMore: string
  /** 一个会话里命中的条数；还有下一页时 `{n}` 是「已加载数+」，如「20+」。 */
  searchRelated: string
  searchLoadMore: string
  searchNoResult: string
  searchFailed: string
  searchNoMore: string
  findChatHistory: string
  /** 搜索结果推不出会话对方（本机没有这个会话、命中的是自己发的）时的提示。 */
  conversationGone: string
  backToLatest: string
  // C 期：客服会话
  csTitle: string
  csBot: string
  csHandoff: string
  /** 排队中，`{n}` 是排在自己前面的人数。 */
  csQueued: string
  csQueuedNext: string
  csOffline: string
  csOfflineWait: string
  csActive: string
  csLeave: string
  leaveTitle: string
  leaveTip: string
  leaveName: string
  leavePhone: string
  leaveEmail: string
  leaveOptional: string
  leaveContactTip: string
  leaveDone: string
  ratingTitle: string
  /** 1–5 星各自的说法，下标 0 是 1 星。 */
  ratingLevels: readonly string[]
  ratingScore: string
  ratingComment: string
  ratingCommentHint: string
  ratingSubmit: string
  ratingDone: string
  // Web 专有（Flutter 没有）
  back: string
  close: string
  /** 输入框占位。 */
  inputPlaceholder: string
  /** 发送按钮旁的按键提示。 */
  enterToSend: string
  /** 拖文件进聊天区时的遮罩，`{name}` 是会话名。 */
  dropToSend: string
  removeAttachment: string
  sendImageOrVideo: string
  sendFile: string
  zoomIn: string
  zoomOut: string
  prevImage: string
  nextImage: string
  openOriginal: string
  /** 导航条「消息」。 */
  navMessages: string
  selectConversation: string
  /** 站点没开放这一类文件。 */
  fileNotAllowed: string
  /** 图片预览的张数，`{n}` 当前第几张、`{total}` 共几张。 */
  imageIndex: string
  // 个人名片
  /** 搜索摘要等处的类型前缀。 */
  userCard: string
  /** 名片气泡左下角的小字、「+」里的入口。 */
  userCardLabel: string
  recommendToFriend: string
  /** 推荐名片时选会话的页面标题（不同于 `selectConversation` 空态占位）。 */
  pickConversation: string
  /** 发名片时选好友（单选）的标题。 */
  pickFriend: string
  /** 选好友列表顶部的「自己」那一行。 */
  myself: string
  /** `{name}` 名片主人、`{to}` 发给谁。 */
  confirmSendCard: string
  sent: string
  /** 隐私页开关。 */
  addByCard: string
  /** 好友申请的推荐人，`{name}` 换成推荐人昵称。 */
  viaCard: string
}

export const defaultStrings: ImUiStrings = {
  conversationsTitle: "消息",
  markAllRead: "全部已读",
  disconnected: "网络连接已断开，正在重连…",
  emptyConversations: "暂无消息",
  groupChat: "群聊",
  atMe: "[有人@我] ",
  pin: "置顶",
  unpin: "取消置顶",
  mute: "消息免打扰",
  unmute: "取消免打扰",
  deleteConversation: "删除会话",
  deleteConversationConfirm: "删除后，聊天记录将从本设备移除。",
  cancel: "取消",
  confirm: "确定",
  yesterday: "昨天",
  weekdays: ["星期一", "星期二", "星期三", "星期四", "星期五", "星期六", "星期日"],
  operationFailed: "操作失败",
  typing: "对方正在输入…",
  notInGroup: "你已不在群聊中",
  read: "已读",
  unreadMark: "未读",
  aiGenerated: "AI 生成",
  send: "发送",
  sendRejected: "消息未能发出",
  you: "你",
  peer: "对方",
  admin: "管理员",
  system: "系统",
  recalled: "{name}撤回了一条消息",
  image: "[图片]",
  voice: "[语音]",
  video: "[视频]",
  file: "[文件]",
  location: "[位置]",
  unsupported: "[暂不支持的消息]",
  tipCreate: "{op}创建了群聊",
  tipJoin: "{op}邀请{targets}加入了群聊",
  tipQuit: "{targets}退出了群聊",
  tipKick: "{op}将{targets}移出了群聊",
  tipDismiss: "群聊已解散",
  tipUpdate: "{op}修改了群资料",
  tipRename: "{op}将群名改为「{name}」",
  tipNotice: "{op}更新了群公告",
  tipAdminOn: "{targets}成为管理员",
  tipAdminOff: "{targets}不再是管理员",
  tipTransfer: "{targets}成为新群主",
  tipMute: "{targets}被禁言",
  tipUnmute: "{targets}被解除禁言",
  tipOther: "[群通知]",
  mentionTitle: "选择提醒的人",
  search: "搜索",
  atAll: "所有人",
  emoji: "表情",
  keyboard: "键盘",
  more: "更多",
  cardKinds: { "order": "订单", "product": "商品", "service": "服务", "article": "文章", "page": "页面", "ticket": "工单" },
  cardKindOther: "链接",
  album: "相册",
  camera: "拍摄",
  fileItem: "文件",
  holdToTalk: "按住 说话",
  releaseToSend: "松开 发送",
  slideUpToCancel: "手指上滑，取消发送",
  releaseToCancel: "松开手指，取消发送",
  tooShort: "说话时间太短",
  noMicPermission: "没有麦克风权限",
  voiceInput: "语音输入",
  fileTooLarge: "文件过大，最大 {mb} MB",
  videoUnreadable: "读不了这个视频",
  copy: "复制",
  copied: "已复制",
  recall: "撤回",
  report: "举报",
  reportReasons: { "porn": "色情低俗", "fraud": "诈骗", "harass": "骚扰辱骂", "ad": "广告营销", "illegal": "违法违规", "other": "其他" },
  alsoBlock: "同时拉黑对方",
  submit: "提交",
  reported: "已提交，我们会尽快处理",
  reportDuplicated: "已有一条待处理的举报",
  // B 期：通用
  done: "完成",
  indexBar: "字母索引",
  unknownUser: "用户 {id}",
  rateLimited: "操作过于频繁，请稍后再试",
  // B 期：会话列表「+」菜单
  startGroupChat: "发起群聊",
  addFriend: "添加朋友",
  // B 期：通讯录
  contactsTitle: "通讯录",
  contactsSearchHint: "搜索备注或昵称",
  newFriends: "新的朋友",
  groupChats: "群聊",
  blocklist: "黑名单",
  allFriends: "全部",
  emptyContacts: "还没有好友",
  emptyGroupChats: "暂无群聊",
  // B 期：新的朋友
  requestsIn: "收到的",
  requestsOut: "发出的",
  accept: "同意",
  reject: "拒绝",
  requestPending: "等待验证",
  requestAccepted: "已添加",
  requestRejected: "已拒绝",
  requestExpired: "已过期",
  requestsTip: "超过 30 天未处理的申请自动过期；拒绝不会通知对方",
  emptyRequests: "暂无申请",
  // B 期：添加朋友
  addFriendHint: "账号或搜索号",
  addFriendTip: "需要完整输入对方的账号或搜索号，不支持按昵称模糊查找",
  matchedByUserId: "账号：{q}",
  matchedBySearchKey: "搜索号：{q}",
  view: "查看",
  userNotFound: "没有找到该用户",
  userNotFoundTip: "请确认账号或搜索号是否完整、正确",
  searchSelf: "这是你自己",
  // B 期：资料卡
  userCardTitle: "资料卡",
  nicknameLabel: "昵称：{name}",
  accountLabel: "账号：{id}",
  remarkAndGroups: "备注和分组",
  friendSince: "成为好友",
  sendMessage: "发消息",
  blockUser: "加入黑名单",
  blockConfirm: "对方不会收到通知。拉黑后对方发给你的消息会被拒收，也不能再申请加你为朋友。",
  deleteFriend: "删除好友",
  deleteFriendConfirm: "确定删除好友「{name}」？",
  addToContacts: "添加到通讯录",
  friendRequestTitle: "发送添加朋友申请",
  friendRequestDefault: "我是{name}",
  sendRequest: "发送申请",
  requestSent: "申请已发送",
  becameFriends: "已添加为好友",
  addDenied: "对方不允许加好友",
  addBlocked: "无法添加对方为好友",
  // B 期：备注与分组
  remark: "备注",
  remarkTip: "昵称：{name}。备注只有你自己能看到，清空后显示昵称",
  clearRemark: "清空备注",
  friendGroupsMulti: "分组（可多选）",
  manageFriendGroups: "管理分组",
  newFriendGroup: "新建分组",
  friendGroupName: "分组名称",
  // B 期：分组管理
  friendGroupsTitle: "好友分组",
  friendGroupsTip: "拖动右侧把手调整顺序；删除分组不会删除组里的好友",
  rename: "重命名",
  deleteFriendGroup: "删除分组",
  deleteFriendGroupConfirm: "删除分组「{name}」？组里的好友不会被删除。",
  dragToSort: "拖动排序",
  // B 期：群资料
  groupInfoTitle: "群聊信息",
  groupIdAndCount: "群号 {id} · {n} 人",
  inviteMember: "邀请",
  removeMember: "移出",
  viewAllMembers: "查看全部 {n} 名成员",
  groupNameLabel: "群聊名称",
  groupNotice: "群公告",
  notSet: "未设置",
  pinChat: "置顶聊天",
  groupManage: "群管理",
  muteAll: "全员禁言",
  muteAllTip: "开启后只有群主和管理员可以发言",
  inviteAdminOnly: "仅群主和管理员可邀请",
  groupAdmins: "群管理员",
  peopleCount: "{n} 人",
  transferOwner: "转让群主",
  clearHistory: "清空聊天记录",
  clearHistoryConfirm: "确定清空本群的聊天记录？",
  quitGroup: "退出群聊",
  quitGroupConfirm: "退出后，将不再接收此群聊的消息。",
  ownerQuitTip: "群主要先转让群主，才能退出群聊",
  dismissGroup: "解散群聊",
  dismissGroupConfirm: "解散后，所有成员都无法再发言。",
  roleOwner: "群主",
  roleAdmin: "管理员",
  roleMember: "成员",
  // B 期：群成员
  groupMembersTitle: "群成员",
  searchMembers: "搜索群成员",
  mutedRemaining: "禁言 · 还剩 {time}",
  joinedAt: "{role} · {date} 进群",
  viewProfile: "查看资料",
  setAdmin: "设为管理员",
  unsetAdmin: "取消管理员",
  muteMember: "禁言",
  unmuteMember: "解除禁言",
  muteDurations: { 600: "10 分钟", 3600: "1 小时", 43200: "12 小时", 86400: "1 天", 604800: "7 天", 2592000: "30 天" },
  durationMinutes: "{n} 分钟",
  durationHours: "{n} 小时",
  durationDays: "{n} 天",
  kickMember: "移出群聊",
  kickConfirm: "确定将「{name}」移出群聊？",
  transferTo: "转让群主给他",
  transferConfirm: "确定将群主转让给「{name}」？转让后你将成为普通成员。",
  // B 期：选择好友
  selectFriendsTitle: "选择好友",
  doneWithCount: "完成（{n}）",
  selectedCount: "已选 {n} 人 · 最多 {max} 人",
  notFriendYet: "还不是好友",
  add: "添加",
  searchFriends: "搜索好友",
  alreadyInGroup: "已在群里",
  inviteToGroup: "邀请进群",
  skippedMembers: "{n} 人未能加入",
  groupNameSeparator: "、",
  // B 期：群公告
  editNotice: "编辑",
  publish: "发布",
  noticePublishedAt: "{date} 发布",
  noticeEditTip: "只有群主和管理员可以编辑",
  noticeHint: "公告内容",
  noticePublishTip: "发布后会在群里发一条提示",
  emptyNotice: "暂无群公告",
  // B 期：隐私与黑名单
  privacyTitle: "隐私",
  addMeWhen: "加我为朋友时",
  addPolicyTitles: ["需要我验证", "允许任何人直接加我", "不允许任何人加我"],
  addPolicyTips: ["对方发申请，我同意后成为朋友", "对方点「添加」后直接成为朋友", "对方能搜到我，但发不了申请"],
  blocklistTip: "对方不会收到通知。拉黑后对方发给你的消息会被拒收，也不能再申请加你为朋友",
  unblock: "移出",
  blockedAt: "{date} 拉黑",
  emptyBlocklist: "黑名单是空的",
  // C 期：消息搜索与定位
  searchContacts: "联系人",
  searchGroups: "群聊",
  searchMessagesTitle: "聊天记录",
  searchMore: "查看更多",
  searchRelated: "{n} 条相关聊天记录",
  searchLoadMore: "继续加载",
  searchNoResult: "没有找到相关结果",
  searchFailed: "搜索失败，点击重试",
  searchNoMore: "没有更多了",
  findChatHistory: "查找聊天记录",
  conversationGone: "会话已不存在",
  backToLatest: "回到最新消息",
  // C 期：客服会话
  csTitle: "客服",
  csBot: "智能助手接待中",
  csHandoff: "转人工",
  csQueued: "排队中，前面还有 {n} 位",
  csQueuedNext: "排队中，马上为您接入",
  csOffline: "暂无客服在线，可以先留下联系方式",
  csOfflineWait: "暂无客服在线，请稍候",
  csActive: "人工客服接待中",
  csLeave: "留联系方式",
  leaveTitle: "留下联系方式",
  leaveTip: "客服上线后按您留的方式联系您。留言内容就是您刚才在会话里说的话，不用再填。",
  leaveName: "称呼（选填）",
  leavePhone: "手机号",
  leaveEmail: "邮箱",
  leaveOptional: "选填",
  leaveContactTip: "手机号与邮箱至少填一项",
  leaveDone: "已提交",
  ratingTitle: "请对本次服务进行评价",
  ratingLevels: ["非常不满意", "不满意", "一般", "满意", "非常满意"],
  ratingScore: "{n} 星 · {label}",
  ratingComment: "说说您的感受（选填）",
  ratingCommentHint: "200 字以内",
  ratingSubmit: "提交评价",
  ratingDone: "已评价，感谢您的反馈",
  back: "返回",
  close: "关闭",
  inputPlaceholder: "发消息…",
  enterToSend: "Enter 发送，Shift+Enter 换行",
  dropToSend: "松开即可发送给 {name}",
  removeAttachment: "移除",
  sendImageOrVideo: "发送图片或视频",
  sendFile: "发送文件",
  zoomIn: "放大",
  zoomOut: "缩小",
  prevImage: "上一张",
  nextImage: "下一张",
  openOriginal: "在新标签页打开原图",
  navMessages: "消息",
  selectConversation: "选择一个会话开始聊天",
  fileNotAllowed: "站点未开放发送这类文件",
  imageIndex: "{n} / {total}",
  userCard: "[个人名片]",
  userCardLabel: "个人名片",
  recommendToFriend: "推荐给朋友",
  pickConversation: "选择会话",
  pickFriend: "选择好友",
  myself: "我自己",
  confirmSendCard: "把 {name} 的名片发给 {to}？",
  sent: "已发送",
  addByCard: "允许通过名片添加我",
  viaCard: "通过 {name} 的名片",
}

/** 浅合并：传了的键整体覆盖（数组、对象也是整个替换）。 */
export function mergeStrings(over?: Partial<ImUiStrings>): ImUiStrings {
  return over ? { ...defaultStrings, ...over } : defaultStrings
}

/** 替换占位符 `{key}`；没给的保持原样。 */
export function fill(template: string, vars: Record<string, string | number>): string {
  return template.replace(/\{(\w+)\}/g, (m, k: string) => (k in vars ? String(vars[k]) : m))
}
