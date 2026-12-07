# CHANGELOG

八个 SDK（Flutter `guokit_im`、iOS 原生 `GuokitIM`、Android 原生 `io.github.guokit:guokit-im`、PHP `guokit/im`、JS `@guokit-dev/im`、Go `github.com/guokit/guokit-im-sdk/go`、Node `@guokit-dev/im-server`、Java `com.guokit:im-server`）、uni-app x 插件 `guokit-im`、Flutter UI 组件 `guokit_im_ui` 与 React UI 组件 `@guokit-dev/im-react` 共用仓库版本号。

## v0.32.0 — 2026-12-07

新增 Go、Node、Java 三个服务端 SDK，方法与 PHP `guokit/im` 一一对应：46 个服务端接口（用户与令牌、黑名单、好友、会话、消息与历史、群、平台客服）加回调验签与应答。返回值是带字段的类型模型，不是通用 map。服务端不用升级。三个包首发 0.32.0；PHP、JS、Flutter、iOS、Android、uni-app x 插件、两套 UI 组件本版无改动、不重发。

- **Go** `github.com/guokit/guokit-im-sdk/go` 0.32.0（包名 `imserver`，Go ≥ 1.21，零依赖）：`imserver.New(baseURL, apiKey, imserver.WithTimeout(d))`，方法首参 `context.Context`，错误 `*imserver.Error{Code, Message, HTTPStatus}`；回调 `VerifyCallback` 与 `Allow` / `Reject` / `Ack`。子目录模块，发布 tag 为 `go/v0.32.0`
- **Node** `@guokit-dev/im-server` 0.32.0（Node ≥ 18，TypeScript，零运行时依赖，ESM + CJS）：`new ImServerClient({ baseUrl, apiKey, timeoutMs })`，错误 `ImError`（`code`、`httpStatus`）；回调 `verifyCallback` 与 `callbackAllow` / `callbackReject` / `callbackAck`
- **Java** `com.guokit:im-server` 0.32.0（Java ≥ 11，依赖 Jackson）：`new ImServerClient(baseUrl, apiKey).timeout(Duration)`，同步调用，错误 `ImException`（`getErrorCode()`、`getHttpStatus()`）；回调 `ImCallback.verify` 与 `allow` / `reject` / `ack`
- 三门语言一致的口径：路径参数编码与 PHP `rawurlencode` 逐字节一致；连不上 / 超时为 `NETWORK`（HTTP 状态 0），响应不是 JSON 为 `INTERNAL`；回调应答串与 PHP 逐字节一致
- 文档：三个 README、根 README、`llms.txt`、Skill 服务端参考

## v0.31.0 — 2026-12-07

iOS、Android、uni-app x 跟上 Flutter 与 JS 已有的三项：「添加朋友」查人、黑名单项带昵称头像、消息往后翻页。**需要服务端 v1.30.0**（查人与黑名单昵称；往后翻页任何版本都能用）。iOS、Android、uni-app x 插件升到 0.31.0；JS、Flutter、PHP、两套 UI 组件本版无改动、不重发。

- **iOS** `GuokitIM` 0.31.0（含 podspec）：
  - `searchUser(_:)` 按完整账号或搜索号精确查人，返回 `ImUserSearchResult?`（`userId`、`nickname`、`avatarUrl`、`matchedBy`、`isFriend`、`isSelf`），口径同 Flutter 0.25.0
  - `ImBlockItem` 加 `nickname`、`avatarUrl`（旧服务端为空串，`init` 新参数有默认值）
  - `messages(_:before:after:limit:)` 新增 `after`：这条之后最早的一页，本地从起点连续且满一页直接用，否则按 `after_seq` 拉取入库再读；返回空即已到最新，不附未确认消息；`before` 与 `after` 同传、`after` 未确认时抛 `ImArgumentError`。口径同 Flutter 0.26.0
  - **不兼容**：自己实现 `ImStore` 的要补 `messagesAfter(_:afterSeq:limit:)`（`seq > afterSeq` 的最早 `limit` 条，按 seq 升序，不含未确认消息）
- **Android** `io.github.guokit:guokit-im` 0.31.0：同 iOS——`searchUser(q)`、`ImUserSearchResult`、`ImBlockItem.nickname` / `avatarUrl`、`messages(conversationId, before, limit, after)`（`after` 放在最后，按位置传 `(id, before, limit)` 的老调用不受影响）；**不兼容**：自己实现 `ImStore` 的要补 `messagesAfter(conversationId, afterSeq, limit)`
- **uni-app x** 插件 `guokit-im` 0.31.0：`searchUser(q)`、黑名单项 `nickname` / `avatarUrl`、`messages(id, { after })`，App 端与 Web、微信小程序一致；依赖的原生 SDK 升到 0.31.0
- 文档：iOS、Android、uni-app x 的 README 与 changelog、Skill 客户端参考

## v0.30.0 — 2026-12-06

个人名片：聊天里把自己或好友的名片发出去，对方点开看资料、加好友；通过名片加的好友，对方的申请里显示推荐人；新增隐私开关「允许通过名片添加我」。消息搜索能按名片上的昵称搜到名片。**需要服务端 v1.32.0**（旧服务端拒收名片消息，名片来源与名片开关也不生效）。JS、Flutter、iOS、Android、uni-app x 插件、Flutter UI 组件、React UI 组件统一升到 0.30.0；PHP 本版无改动、不重发（仍是透传，收发名片不用升级）。旧版本 UI 收到名片显示「暂不支持的消息」。

- **JS** `@guokit-dev/im` 0.30.0：
  - 发名片 `sendUserCard(to, userId)`：只能发自己或自己好友的名片，否则消息是 `rejected`（`VALIDATION`）；客服会话不支持。昵称、头像由服务端补成发送那一刻的快照，之后对方改资料不跟着变
  - 读名片用导出函数 `userCardOf(m)`，返回 `ImUserCard`（`userId`、`nickname`、`avatarUrl`），不是名片为 null；会话预览「[个人名片] 昵称」；发送中的名片关掉页面后再打开仍在，可以重发
  - 加好友 `addFriend(target, message, { cardMessageId })`：从聊天里的名片点开加时传那条名片消息的 id，对方的申请里会记下推荐人；名片已撤回、不是这个人、不在本人能看到的范围时抛 `VALIDATION`
  - 好友申请 `ImFriendRequest` 多了 `source`（`'card'` 表示通过名片）与 `referrer`（推荐人，可能为 null）
  - 「允许通过名片添加我」：`setFriendAddByCard(allow)`，当前值 `features().addByCard`（旧服务端按 true）；关掉后别人凭名片加我会被拒（`IM_FRIEND_ADD_DENIED`）
- **Flutter** `guokit_im` 0.30.0：同 JS——`sendUserCard(to, userId, {groupId})`、`ImMessage.userCard`（`ImUserCard?`）、`addFriend(target, {message, cardMessageId})`、`ImFriendRequest.source` / `referrer`（`ImFriendReferrer`）、`ImFeatures.addByCard` 与 `setFriendAddByCard(bool)`；本地预览「[个人名片] 昵称」
- **iOS** `GuokitIM` 0.30.0（含 podspec）：`sendUserCard(to:userId:groupId:)`、`ImMessage.userCard`、`addFriend(_:message:cardMessageId:)`、`ImFriendRequest.source` / `referrer`、`ImFeatures.addByCard` 与 `setFriendAddByCard(_:)`；本地预览「[个人名片] 昵称」
- **Android** `io.github.guokit:guokit-im` 0.30.0：`sendUserCard(to, userId, groupId)`、`ImMessage.userCard`、`addFriend(target, message, cardMessageId)`（id 为 Long）、`ImFriendRequest.source` / `referrer`、`ImFeatures.addByCard` 与 `setFriendAddByCard(allow)`；本地预览「[个人名片] 昵称」
- **uni-app x** 插件 `guokit-im` 0.30.0：`sendUserCard(to, userId)`、工具函数 `userCardOf(m)`、`addFriend(target, message, { cardMessageId })`、申请的 `source` / `referrer`、`features().addByCard` 与 `setFriendAddByCard(allow)`，App 端与 Web、微信小程序一致；依赖的原生 SDK 与 JS SDK 升到 0.30.0
- **Flutter UI** `guokit_im_ui` 0.30.0（依赖 `guokit_im` ^0.30.0）：
  - 名片气泡：头像、昵称，左下角「个人名片」；点开打开资料卡，陌生人可以直接加好友，对方的申请里显示推荐人。点自己的名片不响应
  - 发名片两个入口：「+」面板里的「个人名片」，选一位好友或「我自己」；好友资料卡「更多」→「推荐给朋友」，打开「选择会话」页（最近的单聊、群聊，可搜索），确认「把 X 的名片发给 Y？」后发出，提示「已发送」或失败原因。客服会话没有这两个入口
  - 隐私页加开关「允许通过名片添加我」
  - 新的朋友「收到的」里，通过名片来的申请在昵称下面显示「通过 某某 的名片」
  - 搜索结果里名片显示「[个人名片] 昵称」
- **React UI** `@guokit-dev/im-react` 0.30.0（peer 改为 `@guokit-dev/im` ≥ 0.30.0 且 < 1）。0.29.2、0.29.3 未单独发布，内容随本版发布（见下面两节）：
  - 个人名片，行为同 Flutter UI：名片气泡；宽屏「+」菜单第一项、窄屏「+」面板「文件」之后的「个人名片」，可选好友或「我自己」；好友资料卡「…」→「推荐给朋友」打开选择会话（窄屏整页）；隐私页「允许通过名片添加我」；新的朋友显示「通过 某某 的名片」；搜索结果摘要「[个人名片] 昵称」。客服会话没有名片入口
  - 宽屏「+」菜单在没有宿主扩展项时也会出现（里面有「个人名片」），客服会话里仍只在有扩展项时出现
  - 路由 `ImRoute` 新增 `pickConversation`，`userCard` 多一个可选 `cardMessageId`，`ImUserCard` 组件多一个可选 `cardMessageId` 属性
  - 窄屏「+」面板的「文件」改用文件夹图标
  - 容器宽 768–799px 时输入区不再在宽、窄两种布局之间来回切换
  - 窄屏「+」展开时图标变主色；发送过程中「发送」按钮不再闪回「+」
- **演示**：演示种子的开场消息加了一条王磊发给林晓的冯雪名片，用来演示陌生人通过名片加好友；React 演示站「+」面板加了「位置」，示范宿主怎样往「+」里加扩展项（浏览器定位后发位置消息，组件本身不内置位置）
- 文档：各包 README、`llms.txt`、Skill 客户端参考同步个人名片、通过名片加好友与名片开关

## v0.29.3 — 2026-12-06

React UI 组件补丁：整页跨宽窄屏断点不丢页面状态；窄屏输入区改成手机布局。服务端无改动。只有 React UI 组件有改动；JS 仍是 0.29.0，其余包本版无改动、不重发（SPM 随 tag 出现 0.29.3，与 0.25.2 相同）。

- **React UI** `@guokit-dev/im-react` 0.29.3（peer 仍为 `@guokit-dev/im` ≥ 0.29.0 且 < 1）：
  - `ImWorkspace` 容器跨过 768px 断点（桌面拖窗口、平板旋转）时页面不再整棵重挂：会话内搜索的关键词与结果、输入框草稿、已加载的消息都还在，也不重新请求
  - 窄屏从会话内搜索打开的锚点聊天在变宽提到主区时不重挂，少一次锚点附近消息的请求
  - 图片 / 视频预览开着时跨断点不重挂，看到第几张都在，视频接着播
  - 跨断点时落到窄屏下层的页面（如开着对话框时变窄），返回时滚动位置还在
  - 页面槽位按路由排位：抽屉中间有页出栈、开着对话框再打开抽屉时，其余页面不换位置（对话框仍在抽屉之上）
  - 整页模式下每个页面外多了一层 `.gkim-pagehost`（`display: contents`，不参与布局）；宿主样式若用子选择器（`>`）直接选页面根节点，要跟着改
  - 聊天页窄于 768px（窄屏整页、手机宽的容器里单独用 `ImChat`）时输入区换成手机布局，同 Flutter：一行灰底输入框（1 到 5 行自动增高，16px 字免得 iOS 聚焦放大）、表情、「+」，有内容时「+」换成「发送」；「+」展开四列面板（相册、拍摄、文件，后面接 `moreItems`），表情面板也展开在输入栏下面，点输入框收起；不显示「Enter 发送」提示。宽屏不变
  - 输入框聚焦不再叠一圈外框：聊天输入区同 Flutter 不加框，通讯录与群成员 / 选好友的搜索框聚焦时边框变主色

## v0.29.2 — 2026-12-06

React UI 组件补丁：会话内搜索侧栏的两处布局。服务端无改动。只有 React UI 组件有改动；JS 仍是 0.29.0，其余包本版无改动、不重发（SPM 随 tag 出现 0.29.2，与 0.25.2 相同）。

- **React UI** `@guokit-dev/im-react` 0.29.2（peer 仍为 `@guokit-dev/im` ≥ 0.29.0 且 < 1）：
  - 单页组件模式下会话内搜索侧栏打开时，`.gkim-root` 加 `gkim-root--side` 类并默认右侧让出 360px，宿主放在 `GuokitImUi` 里的聊天（本人气泡、发送按钮）不再被侧栏挡住；宿主不要时覆盖成 `padding-right: 0`
  - 窄屏从会话内搜索打开锚点聊天后把窗口拉宽（桌面拖窗口、平板旋转），聊天提到主区、会话内搜索留在旁边的侧栏，不再变成 360px 宽的模态抽屉

## v0.29.1 — 2026-12-06

React UI 组件补丁：会话内搜索与锚点模式的三处体验问题。服务端无改动。只有 React UI 组件有改动；JS 仍是 0.29.0，其余包本版无改动、不重发（SPM 随 tag 出现 0.29.1，与 0.25.2 相同）。

- **React UI** `@guokit-dev/im-react` 0.29.1（peer 仍为 `@guokit-dev/im` ≥ 0.29.0 且 < 1）：
  - 窄屏从资料卡 / 群资料「查找聊天记录」点结果，聊天压在搜索页上面（同 Flutter），返回回到搜索结果，关键词与当前项都在；原来搜索页会从栈里丢掉
  - 单页组件模式下会话内搜索也改为不盖遮罩的侧栏，宿主打开的锚点聊天不再被遮罩挡住
  - 锚点模式期间来的对方新消息照常刷新客服接待状态条（消息仍不进列表，「回到最新消息」亮红点）

## v0.29.0 — 2026-12-06

React UI 组件 C 期：消息搜索与客服会话。服务端无改动；**消息搜索需要服务端 ≥ v1.27.0**，客服留联系方式需要 ≥ v1.13.0。JS SDK 与 React UI 组件有改动；Flutter、iOS、Android、PHP、uni-app x 本版代码无改动、不重发（SPM 随 tag 出现 0.29.0，与 0.25.2 相同）。

- **JS** `@guokit-dev/im` 0.29.0：`messages(id, { after: message })` 从某条消息往后取最早的一页（口径同 Flutter 0.26.0）：本地从起点连续满一页直接用，否则按 `after_seq` 拉取入库再读；返回空表示已到最新，after 页不附未确认消息；`before` 与 `after` 同传、`after` 是未确认消息时同步抛 `TypeError`
- **React UI** `@guokit-dev/im-react` 0.29.0（peer 改为 `@guokit-dev/im` ≥ 0.29.0 且 < 1）：
  - 全局搜索 `ImSearch`（设计稿同 Flutter C 期）：会话列表顶部搜索框进入，300ms 防抖；联系人、群聊本地筛各显示 3 条，聊天记录服务端搜、按会话归组（有下一页显示「N+」），片段截取并高亮命中词；只有 1 条的直接定位，多条的打开会话并列出会话内结果
  - 会话内搜索：资料卡、群资料加「查找聊天记录」入口；宽屏与聊天主区并排（主区让出宽度仍可操作），窄屏是一页
  - 锚点模式：`<ImChat anchor={message} />` 定位到某条消息并高亮，上下各取一页、滚动继续翻；期间新消息不打断、不标已读，「回到最新消息」或翻到底自然退出；锚点模式下发送前先回到最新
  - 客服会话：`<ImChat service="" />`（空串是平台客服），顶部接待状态条（智能助手 / 排队 / 人工 / 不在线）、转人工、留联系方式对话框；客服推来的评价卡片可打星、填写感受并提交，已评价显示「已评价」
  - `ImChat` 目标改为五选一（新增 `service`、`anchor`，`anchor` 可与 `conversation` 同传）；`ImConversationList` 的 `showSearch` 生效；`callbacks.onOpenConversation` 加第二个参数 `opened`（原始打开目标，从搜索来的带 `anchor`），只取第一个参数的宿主不受影响
  - 修复：隐私页的 `.gkim-row`（0.28.0 引入）与聊天行撞名，把两行以上的消息与卡片压成 50px 上下重叠；隐私页类名改为 `.gkim-privacy__row` / `.gkim-privacy__row-value`，覆盖过旧名的宿主要跟着改
- **演示**：`demo/web` 演示条加「联系客服」，右侧放单页组件 `<ImChat service="" />`；Chrome 宽屏与 390 窄屏端到端实测全局搜索、会话内搜索、单条直接定位、锚点上下翻 / 回到最新 / 翻到底退出、资料卡入口、客服状态条、留联系方式与评价提交（转人工需要在线的智能助手，本地站点未开，由单测覆盖）
- 文档：`react/README.md`（功能清单、单页组件表、`onOpenConversation`）、`js/README.md`（after）、根 README、接入文档 §11、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.28.0 — 2026-12-06

React UI 组件 B 期：通讯录、资料卡、群资料与隐私。服务端无改动；**通讯录相关页面需要服务端 ≥ v1.30.0**（按搜索号查人、黑名单带昵称），只用会话与聊天仍是 ≥ v1.19.0。JS SDK 与 React UI 组件有改动；Flutter、iOS、Android、PHP、uni-app x 本版代码无改动、不重发（SPM 随 tag 出现 0.28.0，与 0.25.2 相同）。

- **JS** `@guokit-dev/im` 0.28.0：新增 `searchUser(q)`，按完整账号或搜索号精确查人，返回 `ImUserSearchResult`（`matchedBy`、`isFriend`、`isSelf`），没找到为 null（口径同 Flutter 0.25.0）；`ImBlockItem` 加 `nickname`、`avatarUrl`（旧服务端为空串）；导出实时连接类型 `Realtime`、`RealtimeFactory`、`RealtimeHooks`
- **React UI** `@guokit-dev/im-react` 0.28.0（peer 改为 `@guokit-dev/im` ≥ 0.28.0 且 < 1）：
  - 新页面（设计稿同 Flutter B 期，另补宽屏五张）：通讯录 `ImContacts`（首字母分节与索引条、好友分组筛选、搜索备注或昵称、新的朋友角标、群聊列表、黑名单入口）、新的朋友、添加朋友对话框、资料卡 `ImUserCard`（好友 / 陌生人两态，备注与分组、分组管理、拉黑、举报、删除）、群资料 `ImGroupInfo`（成员格、全部成员与操作菜单——设管理员、禁言时长、移出、转让——、邀请、群名与群公告、免打扰与置顶、全员禁言、仅管理员可邀请、清空记录、退出与解散）、选择好友对话框（发起群聊与邀请共用）、隐私 `ImPrivacy`（加好友方式与黑名单）
  - `ImWorkspace` 导航条加通讯录、隐私两个标签，窄屏底部消息 / 通讯录 / 隐私；宽屏资料卡在主区，备注分组、群资料、群成员、群公告走右侧抽屉，单页组件模式下主区类页面也改为抽屉
  - 九宫格群头像 `ImGroupAvatar`：没有群头像时拼前 9 个成员，进入视口才拉成员、同一实例共用缓存、最多 3 个并发；会话列表的群聊改用它
  - 会话列表右上角「+」菜单：发起群聊、添加朋友，`ImConversationList` 的 `showAddMenu={false}` 可关
  - hooks 新增 `useFriends()`（好友快照，`friendsChanged` 时刷新）
  - **行为变化**：点头像、群聊右上角没传回调时由「不响应」改为打开内置资料卡与群资料；群聊右上角按钮改为始终显示；点自己的头像、客服与系统发送者的头像不响应也不回调。传了 `onAvatarTap` / `onGroupInfoTap` 的宿主不受影响
  - 修复：菜单贴着右边缘时二级菜单（如禁言时长）翻到左边，不再溢出视口
- **演示**：`demo/web` 依赖跟到 0.28.0；Chrome 宽屏与 390 窄屏端到端实测通讯录、备注与分组、发起群聊、群成员禁言、群公告、按账号加好友与通过、黑名单、加好友方式
- 文档：`react/README.md`（功能清单、单页组件表、默认路由）、`js/README.md`（查人）、根 README、接入文档 §11、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.27.0 — 2026-12-06

React UI 组件 A 期：新包 `@guokit-dev/im-react`。服务端无改动，需要 ≥ v1.19.0（文件与视频）。其余包本版代码无改动、不重发（SPM 随 tag 出现 0.27.0，与 0.25.2 相同）。

- **React UI** `@guokit-dev/im-react` 0.27.0（peer：`@guokit-dev/im` ≥ 0.25.2 且 < 1，`react` / `react-dom` ≥ 18.2）：
  - 整页 `ImWorkspace`：按**容器**宽度切换，≥ 768px 为导航条 + 会话列表 + 聊天主区 + 右侧抽屉，窄了变单栏页面栈（样式照 Flutter 稿）；内置视图栈，不依赖 react-router、不改 URL，`useImNavigator()` 与 `onNavigate` 给宿主接后退键
  - 单页组件 `ImConversationList`、`ImChat`（`conversation` / `peer` / `group` 三选一）、`ImUnreadBadge`、`ImAvatar`；hooks `useIm`、`useConversations`、`useTotalUnread`、`useConnection`
  - 会话列表、聊天页、输入框，行为与文案同 Flutter A 期：文字、emoji、图片、视频、文件、位置、业务卡片，语音只收听（Web 不录）；撤回、举报、失败重发、对方已读、正在输入、群 @ 与 @所有人；置顶、免打扰、删除、全部已读、断线横条
  - Web 专有：Enter 发送、组字中的 Enter 不发；粘贴截图、拖文件进聊天区、工具栏选图片视频与文件，发送前附件条预览，超过站点上限的文件直接拦下；消息悬停工具条与右键菜单（触屏长按）；图片查看器（缩放、左右切换）与视频播放浮层
  - 换皮：纯 CSS + CSS 变量，`theme` 属性写成 `.gkim-root` 的行内变量，宿主 CSS 也能覆盖；样式整体包在 `@layer gkim`，Tailwind v4 这类走 `@layer` 的 reset 冲不掉组件样式（Tailwind v3、normalize 等 layer 外的 reset 要宿主放进 layer，README 有写法）；类名 `gkim-` 前缀 BEM，算公开 API
  - 插槽：`messageRenderers`、`moreItems`、`menuItems`；文案 `strings` 浅合并，键名同 Flutter `ImUiStrings`
  - 零运行时依赖；产物带 `'use client'`，import 不碰 `window`，可用于 Next.js；浏览器下限 Chrome / Edge 111、Safari 16.4、Firefox 113
- **演示**：新增 `demo/web/` React 演示客户端（Vite），选账号登录、整页工作区；右上角演示条切换账号、换主色、窄屏 390；「+」菜单「发商品」演示宿主扩展。复用 `demo/server`，构建产物也能交给 `DEMO_STATIC` 托管；Chrome 宽屏与 390 窄屏端到端实测收发、撤回、举报、群 @、会话操作、粘贴截图、拖文件、超限拦截与换主色
- **发布**：`npm-publish.yml` 加 `react` job（排在 JS 之后，版本已在 npm 上就跳过）；`@guokit-dev/im-react` 首发要本人手动 `npm publish --access public`，再绑 Trusted Publisher
- 文档：新增 `react/README.md`；根 README、`demo/README.md`、接入文档 §11、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.26.0 — 2026-12-06

Flutter UI 组件 C 期：消息搜索与客服会话。服务端无改动；**消息搜索需要服务端 ≥ v1.27.0**，客服的留联系方式需要 ≥ v1.13.0。只有 Flutter SDK 与 UI 组件有改动；JS、iOS、Android、PHP、uni-app x 本版代码无改动、不重发（SPM 随 tag 出现 0.26.0，与 0.25.2 相同）。

- **Flutter SDK** `guokit_im` 0.26.0：`messages(convId, {before, after, limit})` 新增 `after`，返回这条消息之后最早的一页（仍按 seq 升序），本地从起点连续且满一页直接用，否则向服务端拉并写进本地库；`before` 与 `after` 同传、`after` 是未确认的消息时抛 `ArgumentError`。配合 `searchMessages` 的命中往上下翻上下文
- **Flutter UI** `guokit_im_ui` 0.26.0（依赖改为 `guokit_im ^0.26.0`）：
  - 全局搜索 `ImSearchPage`：联系人、群聊本地匹配，聊天记录服务端搜并按会话归组，关键词高亮；单条命中直接定位，多条进会话内搜索。入口：会话列表顶部搜索框（`ImConversationListPage(showSearch: false)` 可关）、群资料与资料卡的「查找聊天记录」
  - 聊天页定位到某条消息：以命中消息为界上下都能翻，滑到最新自然回到普通模式；定位期间新消息只亮「回到最新消息」红点，发消息前先回到最新
  - 客服会话 `ImChatPage.service({serviceId})`：标题取客服昵称，顶部接待状态条（智能助手 / 排队 / 无人在线 / 人工接待）、转人工、无人在线时留联系方式（站点开启留言才出现）、接待结束的评价卡片；客服会话不显示已读
- **演示**：客户端「我」页加「联系客服」；Chrome 与 Android 模拟器端到端实测搜索、定位、留言、坐席接入与评价
- 文档：`flutter_ui/README.md`（功能清单、页面表、客服会话一节）、`flutter/README.md`、根 README、接入文档 §10 / §11、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.25.2 — 2026-12-06

JS、iOS、Android 跟进群变动消息的昵称快照，**建议服务端 v1.30.1**；旧服务端照旧显示 user_id，不报错。Flutter、PHP 本版无改动、不重发；uni-app x 插件仍依赖 JS 0.20.1、Android 0.22.0、iOS v0.23.0，本版不重发。

- **JS** `@guokit-dev/im` 0.25.2、**iOS** `GuokitIM` 0.25.2、**Android** `io.github.guokit:guokit-im` 0.25.2：实时收到群变动消息时，本地拼的会话预览改读 content 的昵称快照 `names`，没有时用 user_id（口径同服务端与 Flutter 0.25.1）。三端从上一版到这一版只有这一处代码改动

## v0.25.1 — 2026-12-06

群变动消息显示昵称。**建议服务端升到 v1.30.1**（群变动消息带昵称快照 `names`）；旧服务端照旧显示 user_id，不报错。只有 Flutter SDK 与 UI 组件有改动，其余不重发；JS、iOS、Android 实时收到群变动时本地拼的预览仍是 user_id，同步会话列表后换成服务端带昵称的预览。

- **Flutter SDK** `guokit_im` 0.25.1：实时收到群变动消息时，本地拼的会话预览改用 content 的昵称快照 `names`，没有时用 user_id（口径同服务端）
- **Flutter UI** `guokit_im_ui` 0.25.1（依赖改为 `guokit_im ^0.25.1`）：群变动提示里不在群成员缓存的人（已退群、被移出）改用昵称快照，不再显示 user_id
- 文档：接入文档 §5.1、§5.18 与 OpenAPI 补 `names`

## v0.25.0 — 2026-12-06

Flutter UI 组件 B 期：通讯录、资料卡、群资料与隐私。**需要服务端 ≥ v1.30.0**（按搜索号查人、黑名单带昵称）。Flutter SDK、UI 组件与 PHP 有改动；JS、iOS、Android、uni-app x 本版代码无改动、不重发（SPM 随 tag 出现 0.25.0，与 0.21.0 相同）。

- **Flutter SDK** `guokit_im` 0.25.0：新增 `searchUser(q)`，按完整账号或搜索号精确查人，返回 `ImUserSearchResult`（`matchedBy`、`isFriend`、`isSelf`），没找到为 null；`ImBlockItem` 加 `nickname`、`avatarUrl`（旧服务端为空串）
- **Flutter UI** `guokit_im_ui` 0.25.0（依赖改为 `guokit_im ^0.25.0`）：
  - 新页面：通讯录 `ImContactsPage`（首字母分节与索引条、好友分组筛选、搜索备注或昵称、新的朋友角标、群聊列表、黑名单入口）、`ImNewFriendsPage`、`ImAddFriendPage`、资料卡 `ImUserCardPage`（好友 / 陌生人两态，备注与分组、分组管理、拉黑、举报、删除）、群资料 `ImGroupInfoPage`（成员格、全部成员与操作表——设管理员、禁言、移出、转让——、邀请、群公告、免打扰与置顶、全员禁言、仅管理员可邀请、退出与解散）、隐私 `ImPrivacyPage`（加好友方式与黑名单）
  - 九宫格群头像 `ImGroupAvatar`，会话列表的群聊改用它；群聊标题人数跟成员变动实时更新
  - 会话列表右上角「+」菜单：发起群聊、添加朋友，`ImConversationListPage(showAddMenu: false)` 可关
  - **行为变化**：点头像、群聊右上角没传回调时由「不响应」改为打开内置资料卡与群资料页；群聊右上角按钮改为始终显示；点自己的头像、客服与系统发送者（`@cs`、`@cs:<id>`、`@system`）的头像不响应也不回调。除这两处外，传了 `onAvatarTap` / `onGroupInfoTap` 的宿主不受影响
- **PHP**：`upsertUser` 加末位可空参数 `$searchKey`（null 不改、空串清掉），`importUsers` 可在每项里带 `search_key`
- **演示**：客户端底部改为消息 / 通讯录 / 我，「我」页加隐私；seed 给每个账号设搜索号，新增谁都不是好友的冯雪（`fengxue`）演示按搜索号加好友；Chrome 与 Android 模拟器端到端实测
- 文档：`flutter_ui/README.md`（页面表、通讯录接入、回调与默认路由）、`flutter/README.md`、根 README、接入文档 §4.1 / §5.7 / §5.21 / §11、OpenAPI、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.24.0 — 2026-12-05

Flutter UI 组件首发（A 期）。**需要服务端 ≥ v1.8.0**，撤回、语音、对方已读需 ≥ v1.17.0，文件与视频需 ≥ v1.19.0。五个 SDK 与 uni-app x 插件本版代码无改动、不重发（SPM 随 tag 出现 0.24.0，与 0.21.0 相同）。

- **Flutter UI**：新增 `guokit_im_ui`（`flutter_ui/`，发 pub.dev，依赖 `guokit_im ^0.20.0`），iOS / Android / Web。会话列表页（置顶、免打扰、删除、全部已读，未读 99+ 与 `[有人@我]`，断线横条）、聊天页（单聊群聊共用，时间分隔、已读 / 未读、失败重发）、输入框（文字、emoji、按住说话与上滑取消、「+」面板的相册 / 拍摄 / 文件 / 视频）、七种消息与 `im_card` 业务卡片的气泡、长按复制 / 撤回 / 举报（可同时拉黑）、群 `@成员` 与 `@所有人`、图片大图与视频播放、总未读角标 `ImUnreadBadge`。视觉跟随宿主 `ColorScheme`，`ImUiTheme`（`ThemeExtension`）换皮、`ImUiStrings` 覆盖文案；插槽：「+」面板 `morePanelItems`、按类型覆盖气泡 `messageBuilders`、长按菜单 `messageMenuItems`；跳转都回调给宿主。Web 不显示录音按钮
- **演示**：`demo/server`（Go 演示后端，预置 6 个账号签令牌，`seed` 子命令建好友、群与开场消息，可托管 Web 版）与 `demo/app`（Flutter 演示客户端，含「发商品」扩展与换主色）；Web、Android 模拟器实测
- 文档：新增 `flutter_ui/README.md`、`demo/README.md`；根 README、接入文档 §11、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.23.0 — 2026-12-05

uni-app x 插件首发。**需要服务端 ≥ v1.8.0**，各功能的服务端版本要求同 Flutter。五个 SDK 本版代码无改动、不重发（SPM 随 tag 出现 0.23.0，与 0.21.0 相同）。

- **uni-app x**：新增插件 `uniapp-x/guokit-im`（DCloud 插件市场 `guokit-im`，免费），一套代码跑 Android、iOS、Web、微信小程序：App 端调 Android 原生 SDK 0.22.0 与 iOS 原生 SDK 0.21.0，Web 与小程序调 JS SDK。接口照 JS SDK `GuokitIm`（类名、方法名、参数、模型字段一致）；差异：事件改为 `onNewMessage` 等 12 个 `onXxx` 方法，JS 里同步的读方法与 `logout`、`dispose` 改为返回 Promise，附件统一传 `ImFile { path, name? }`，App 端另有离线推送设备登记与 `parsePushPayload`。HBuilderX ≥ 5.0，Android minSdk 24、iOS 15，App 端要打自定义基座
- **iOS 依赖方式**：仓库根新增 `GuokitIM.podspec`（不发 trunk），插件用 CocoaPods 的 git + tag 引本仓库——HBuilderX 只带 SPM 依赖时传递依赖找不到，编不过
- **示例工程**：`uniapp-x/example` 端到端自检页（同页两个实例互发，覆盖登录、实时收发、已读回执、历史、图片、建群群发、撤回、好友、踢下线、重建实例、登出），附 `dev-token-server.mjs` 代替接入方后端签令牌；Web、iOS 模拟器、Android 模拟器（蒸汽模式自定义基座，okhttp 已升到 4.12，`uni.request` / `uni.downloadFile` 正常）、微信开发者工具实测全过
- **单元测试**：两端桥接层的模型 JSON 出口各一组（`uniapp-x/tests/ios` 用 `swift test`，`uniapp-x/tests/android` 用 Gradle + Robolectric），断言键集合与 JS SDK `models.ts` 一致
- 文档：新增插件 `readme.md`（含与 JS SDK 的差异表、okhttp 升级说明）；根 README、接入文档 §5.20 / §6 / §11、JS README、`llms.txt`、`llms-full.txt`、Skill 同步

## v0.22.0 — 2026-12-05

Android 原生 Kotlin SDK 首发。**需要服务端 ≥ v1.8.0**，各功能的服务端版本要求同 Flutter。JS、Flutter、PHP 本版无改动、不重发；iOS 代码无改动（SPM 随 tag 出现 0.22.0，与 0.21.0 相同）。

- **Android**：新增 `io.github.guokit:guokit-im`，发 Maven Central（`implementation("io.github.guokit:guokit-im:0.22.0")`），minSdk 24、JDK 17、只支持 Kotlin。能力对齐 Flutter v0.20.0 与 iOS v0.21.0：令牌续期、断线对账补拉、SQLite 本地缓存、失败手动重发与去重、图片 / 语音 / 文件 / 视频、撤回、对方已读、正在输入、消息搜索、好友、群聊、平台客服、离线推送设备登记与 `ImPushPayload.tryParse`、切后台断开 `disconnectInBackground`（默认开，靠 `ActivityLifecycleCallbacks` 自动判断）。命名差异：`onXxx` 改为 `xxxFlow`（`SharedFlow`，无界缓冲、不回放），方法为 `suspend`，时长用秒（`Double`），`dispose()` 可重复调用。库自带混淆规则，接入方不用加
- **示例 App**：`android/example`（Compose）：登录、会话列表、单聊、选图发送、撤回、失败重发、已读与连接状态
- 发布：新增 `.github/workflows/maven-publish.yml`，推 `v*` tag 自动发 Maven Central 并 release，`android/gradle.properties` 的版本已在 Central 上就跳过
- 文档：新增 `android/README.md`（含与完整版 `protobuf-java` 冲突时的排除写法）；根 README、接入文档 §5.20 / §6 / §11、`llms.txt`、`llms-full.txt`、Skill 同步，能力清单里的离线推送改为 Flutter、iOS 与 Android 原生 App

## v0.21.0 — 2026-12-05

iOS 原生 Swift SDK 首发。**需要服务端 ≥ v1.8.0**，各功能的服务端版本要求同 Flutter。JS、Flutter、PHP 本版无改动、不重发。

- **iOS**：新增 `GuokitIM`，用 Swift Package Manager 安装（`.package(url: "https://github.com/guokit/guokit-im-sdk", from: "0.21.0")`，product `GuokitIM`），iOS 15+、Xcode 16+。能力对齐 Flutter v0.20.0：令牌续期、断线对账补拉、SQLite 本地缓存、失败手动重发与去重、图片 / 语音 / 文件 / 视频、撤回、对方已读、正在输入、消息搜索、好友、群聊、平台客服、离线推送设备登记与 `ImPushPayload.tryParse`、切后台断开 `disconnectInBackground`（默认开）。命名差异：`onXxx` 改为 `xxxStream`（`AsyncStream`），字节版发送改为 `Data` 重载，时长用秒，方法为 `async`
- **示例 App**：`ios/Example`（SwiftUI）：登录、会话列表、单聊、撤回、失败重发、已读与连接状态
- 文档：新增 `ios/README.md`；根 README、接入文档 §11、`llms.txt`、`llms-full.txt` 同步，能力清单里的离线推送改为 Flutter 与 iOS 原生 App

## v0.20.1 — 2026-12-04

JS 补丁版，代码无改动；首次由 GitHub Actions 经 npm Trusted Publishing 发布（OIDC，带 provenance）。Flutter、PHP 无改动、不重发，Flutter 仍用 pub.dev 的 `guokit_im` 0.20.0。

- **JS**：`@guokit-dev/im@0.20.1`，npm 包页 README 换成 npm 安装口径；Releases 的离线包改为 `guokit-dev-im-0.20.1.tgz`，包名与 import 名一致（0.19.0 的 tgz 是改名前打的，装后要按 `@guokit/im` import）
- 发布：新增 `.github/workflows/npm-publish.yml`，推 `v*` tag 自动发 npm，`js/package.json` 的版本已在 npm 上就跳过

## v0.20.0 — 2026-12-04

离线推送，**需要服务端 ≥ v1.29.0**（接入文档 §5.20）。只有 Flutter 有代码改动；JS 不重发，仍用 v0.19.0 的文件；PHP 无改动。Flutter 首发 pub.dev（`guokit_im: ^0.20.0`），也可继续用 git `ref: v0.20.0`。

- **Flutter**：新增 `registerPushDevice({deviceId, platform, appVersion})` / `unregisterPushDevice()`：App 自己集成阿里云推送插件，把 deviceId 交给 SDK，之后每次登录连上后自动登记、`logout` 时自动解绑（不等待、不换令牌；断网没解绑掉的下次登记前补发）。新增 `ImPushPayload.tryParse` 解析通知参数
- **行为变化**：新增 `ImConfig.disconnectInBackground`，**默认开**——App 切到后台（`paused`）即断开长连接、回前台自动重连并对账，所以站点开了内置推送时切后台立刻按离线推送。`user_state` 下线回调仍要断开 30 秒后才发，短暂切后台不会多出下线回调。不想要的传 `false`，并照旧在回前台时调 `login`
- **npm 首发** `@guokit-dev/im@0.19.0`：`guokit` 这个 npm 组织已被他人占用，改用 `@guokit-dev` 作用域（2026-12-04）；README 安装段改为 npm 安装，Releases 仍留作离线与 HBuilderX 取包
- **Packagist 上架** `guokit/im`（2026-12-04，v0.1.0 起全部 tag 可装）：PHP 安装改为 `composer require guokit/im`，不用再配 VCS 仓库
- 文档：接入文档、OpenAPI、`llms-full.txt` 同步；Flutter README 加接入示例（`aliyun_push`、`push_default` 通道、点通知进会话），JS README 写明不支持；Skill 加易错点 22 与客户端参考「离线推送设备」，`llms.txt` 能力清单加内置离线推送

## v0.19.0 — 2026-12-01

消息搜索，**需要服务端 ≥ v1.27.0**（接入文档 §5.19）。JS、Flutter 有改动，PHP 无代码改动；JS 从 Release 取 `guokit-im-0.19.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`，Flutter 改用 `ref: v0.19.0`。

- **JS**：新增 `searchMessages(keyword, { conversationId?, cursor?, limit? })`，返回 `{ items: [{ conversation, message }], nextCursor }`；`conversation` 取本地会话（没有为 `null`），结果不写进本地缓存；类型 `ImSearchHit`、`ImSearchResult`。浏览器示例加搜索框
- **Flutter**：新增 `searchMessages(keyword, {conversationId, cursor, limit = 20})`，返回 `ImSearchResult`（`items` 为 `ImSearchHit(conversation, message)`，`nextCursor` 为 null 表示没有更多），结果不写进本地库；不改 `ImStore`，本地库版本不变
- **PHP**：无改动（接入方后端已有 `history`、`exportMessages`）
- 文档：接入文档、OpenAPI、`llms-full.txt` 同步；两端 README 补搜消息用法，Skill 客户端参考加「消息搜索」与易错点 21，`llms.txt` 能力清单加消息搜索

## v0.18.0 — 2026-12-01

群变动消息不计未读，**配合服务端 ≥ v1.26.0**（接入文档 §5.2、§5.18、§7「未读」）；连老服务端时自动退回原口径。JS、Flutter 有改动，PHP 只透传、不用改；JS 从 Release 取 `guokit-im-0.18.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`，Flutter 改用 `ref: v0.18.0`。

- **未读口径**：消息加 `cseq`（计数序号，群变动消息不自增），会话加 `maxCseq`、`readCseq`；两项都有时 `unread = maxCseq − readCseq`，群变动消息不再让角标 +1，否则按 `maxSeq − readSeq`（老服务端、升级前的本地缓存）。本人发的群变动消息不推进自己的已读；标已读返回与 `read` 推送带 `read_cseq`；清空推送晚于新消息到达时不吞新消息的未读
- **JS**：老缓存直接可读，不升落盘版本
- **Flutter**：本地库升到 v7（会话加 `max_cseq`、`read_cseq`，消息加 `cseq`，旧行为空按 seq 差算）；**`ImStore.setReadSeq` 多一个可选命名参数 `readCseq`**，自己实现 `ImStore` 的要跟着改并多存这几列（见 `flutter/README.md`）
- 文档：接入文档、OpenAPI、`llms-full.txt` 同步；Skill 与两端 README 改未读公式

## v0.17.0 — 2026-11-30

群聊，**需要服务端 ≥ v1.25.0**（接入文档 §4.13、§5.18、§8.10）。三端都有改动；JS 从 v0.16.0 直接到 v0.17.0，从 Release 取 `guokit-im-0.17.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`；Flutter 改用 `ref: v0.17.0`。

- **JS**：会话加 `group`、`atMe`，群会话 `peer` 为 `null`；消息加 `groupId`（群消息 `to` 为空串）。所有 `send*` 的目标可以传 `{ groupId }`，`sendText` 可带 `at`。新增 `createGroup` `group` `updateGroup` `dismissGroup` `groupMembers` `addGroupMembers` `removeGroupMember` `setGroupMember` `quitGroup` `transferGroup` `conversationWithGroup` `pendingToGroup` 与事件 `groupChanged`。被禁言、不在群、群已解散、无权 @所有人发出的消息是 `rejected`。老缓存直接可读
- **Flutter**：`ImConversation.peer` **保持非空**，群会话是 `userId` 为空串的占位（不做破坏性变更），新增 `group`、`atMe`、`isGroup`，判断群用 `group != null`；`ImMessage.groupId`。发送方法加命名参数 `groupId`（`to` 传空串），`sendText` 加 `at`；群方法同 JS，事件 `onGroupChanged`。本地库升到 v6（会话加群字段、消息加 `group_id`），自己实现 `ImStore` 的要补 `conversationByGroup`、`unconfirmedGroupMessages`
- **PHP**：新增群方法 `createGroup` `group` `updateGroup` `dismissGroup` `groupMembers` `addGroupMembers` `removeGroupMember` `setGroupMember` `transferGroup` `userGroups` 与 `sendGroupMessage`；回调事件新增 `group_changed`
- 文档：接入文档、OpenAPI、`llms-full.txt`、Skill 同步群聊

## v0.16.1 — 2026-11-30

只有 Flutter 有代码改动，不需要升级服务端；JS 不重发，仍用 v0.16.0 的文件。Flutter 改用 `ref: v0.16.1`。

- **Flutter**：上次被杀进程或登出时还在「发送中」的消息，下次打开本地库改成 `failed`（`errorCode: 'UNKNOWN'`），可以 `resend`；以前会一直卡在发送中、没法重发。服务端其实已收到的，对账时合并成 `sent`。自己实现 `ImStore` 的请在 `open` 里照做

## v0.16.0 — 2026-11-30

JS 本地缓存落盘，不需要升级服务端。只有 JS 有代码改动；JS 从 Release 取 `guokit-im-0.16.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`。

- **JS**：缓存默认落盘，浏览器用 IndexedDB，uni-app / 小程序用本地存储。冷启动先显示上次的会话与最近消息再对账；没发出去的文本、位置、自定义消息还原成 `failed`，可以重发。列表前 50 个会话各存最近 100 条
- **JS**：`logout()` 默认保留缓存（以前是全部清掉），新增 `logout({ clearCache: true })`；新增配置 `cache: false` 关掉落盘；`ImPlatform` 新增可选的 `storage`

## v0.15.0 — 2026-11-27

联系人与好友，**需要服务端 ≥ v1.24.0**（接入文档 §4.12、§5.17、§8.9）。三端都有改动；JS 从 v0.13.0 直接到 v0.15.0，从 Release 取 `guokit-im-0.15.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`。

- **JS / Flutter**：新增 `friends()`、`friend(userId)`、`friendRequests`、`addFriend`、`acceptFriend` / `rejectFriend`、`deleteFriend`（单向）、`setFriend`（备注与分组）、`friendGroups` 与增删改、`setFriendAddPolicy`；事件 `friendRequest`、`friendsChanged`、`friendGroupsChanged`
- **JS / Flutter**：好友只缓存在内存，冷启动为空；调过 `friends()` 之后每次连上全量重拉（最多 6 个请求），单独排队，旧服务端没有 `/friends` 不影响会话同步
- **JS / Flutter**：会话 `peer` 新增 `remark`（好友备注），收到 `friend_changed` 与好友对账后按对方回写；`features()` 新增 `friendOnly`、`addPolicy`；`IM_NOT_FRIEND` 与 `IM_BLOCKED` 一样落成 `rejected`
- **Flutter**：`ImPeer` 新增可选参数 `remark`（默认空串，不破坏现有调用）；SQLite 本地库升到 v5（`conversations` 加 `peer_remark` 列），升级自动完成。自己实现 `ImStore` 的不用改接口，要保留备注请把 `peer.remark` 一起存
- **PHP**：新增 `addFriend($userId, $target, $remark = '')`、`removeFriend($userId, $target, $both = false)`、`importFriends($pairs)`、`friends($userId, $cursor = '', $limit = 200)`；回调事件新增 `friend_changed`
- 接入文档、OpenAPI、Skill、`llms-full.txt` 同步

## v0.14.0 — 2026-11-26

用户注销与个人数据导出，**需要服务端 ≥ v1.23.0**（接入文档 §4.11）。只有 PHP 有代码改动；JS 不重发，仍用 v0.13.0 的文件。

- **PHP**：新增 `deleteUser($userId)`、`exportUser($userId)`、`exportMessages($userId, $cursor = null, $limit = 100)`
- **JS / Flutter**：代码不变（被注销用户的令牌失效走现有重新取令牌流程）
- 接入文档 §4.11、OpenAPI、Skill、`llms-full.txt` 同步

## v0.13.0 — 2026-11-26

举报用户，**需要服务端 ≥ v1.22.0**（接入文档 §5.16、§8.8）。JS 从 Release 取 `guokit-im-0.13.0.tgz`、`guokit-im.esm.js`、`guokit-im.min.js`。

- **JS**：新增 `report(target, reason, { detail, messageIds, block })` 与常量 `reportReasons`
- **JS**：小程序从后台回来时若已在重连，不再丢掉重来（安卓微信上会多占一条连接约 15 秒）。安卓微信真机已验证
- **Flutter**：新增 `report(target, reason, {detail, messageIds, block})` 与常量 `reportReasons`
- **PHP**：代码不变；回调事件说明补 `report`（`CallbackEvent` 文档顺手补 `cs_session`）
- 接入文档 §5.16、§8.8、OpenAPI、Skill、`llms-full.txt` 同步

## v0.12.1 — 2026-11-25

修 Flutter SDK 换号串账号，**支持切换账号的 App 请尽快升级**。

- **Flutter**：同一个 `GuokitIm` 实例里 A 登出、B 登录，而 A 还有请求没返回时，A 的会话与消息会写进 B 的本地库，A 的消息可能以 B 的身份发出，A 迟到的被踢会把 B 踢下线。改为每次登录一整套、登出整套作废
- **Flutter** 行为变化：登出时还没返回的调用抛 `StateError`；登出时还在发的消息以 failed / `UNKNOWN` 完成、不发事件；`block` / `unblock` / `blocks` 要先登录（与其他方法一致）；开库、关库串行，没等 `logout()` 完成就 `login()` 的会等它收尾完；`login()` 没完成时又登出或登录别的用户，前一次正常返回但不会登录上；`resend` 别的账号的消息抛 `ArgumentError`
- 已经写错的本地数据不会自动清理，怀疑受影响的可以 `logout(clearCache: true)` 后重新登录
- **JS、PHP**：代码不变，JS 仍用 v0.12.0 的文件

## v0.12.0 — 2026-11-25

新增 JS 客户端 SDK。需要 IM 服务端 v1.17.0（文件与视频 v1.19.0，客服主体 v1.20.0），服务端不用改。

- **JS**：新增 `@guokit/im`，浏览器、uni-app（微信小程序 / H5 / App）、微信原生小程序共用一套内核，能力对齐 Flutter SDK。先从 GitHub Release 分发：npm 包 tgz、给 uni-app Vue3 的 ESM 单文件、给浏览器与微信原生小程序的单文件。只有内存缓存，没有 UI 组件
- **Flutter、PHP**：代码不变
- 接入文档 §6、§11 补 JS 与小程序；Skill、`llms.txt` 同步

## v0.11.0 — 2026-11-25

客服主体接待补全。需要 IM 服务端 v1.21.0。

- **PHP**：新增 `services`、`serviceAgents`、`replaceServiceAgents`、`serviceSessions`；回调事件加 `cs_session`（透传，`Callback` 不用改）
- **Flutter**：代码不变
- **注意**：主体 / 坐席不存在、主体停用的错误码由 `VALIDATION` 改为 `CS_SERVICE_NOT_FOUND`、`CS_AGENT_NOT_FOUND`、`CS_SERVICE_DISABLED`；`settings` 的文案给空串由「用站点设置」改为「不发」；开了 before_send 的站点会收到主体坐席的回复（`from` 为 `@cs:<主体标识>`），请放行或审核
- 工作台嵌入接口只加不改：`onReady`、`onError`、`open`、`back`，`onRemind` 多一个参数，`onTokenExpired` 会重复回调
- 接入文档 §10.11 大改，§8.1、§4.10 补充；OpenAPI、Skill、`llms-full.txt` 同步

## v0.10.0 — 2026-11-25

客服主体：一个站点里多个各自接待的客服（如每家门店一个）。需要 IM 服务端 v1.20.0；旧服务端上给主体发消息为用户不存在，`csState(serviceId)` 会给平台客服的状态，其余功能不受影响。**旧版 App 会先把主体会话当成普通单聊显示，请等用户都升级后再放出入口。**

- **Flutter**：新增 `csUserId` / `csServiceId`、`ImConversation.serviceId`，`csState` 加可选参数 `serviceId`；收到主体的第一条消息时会话类型正确为 `service`。只加不改
- **PHP**：新增 `upsertService`、`setServiceStatus`、`serviceSummary`、`importServices`、`upsertServiceAgent`、`removeServiceAgent`、`issueAgentToken`；README 的 after_send 示例改为排除全部客服
- 接入文档新增 §10.11 客服主体（维护接口、嵌入工作台、员工离线提醒），§10.7 挂件加 `service`；OpenAPI、Skill、`llms-full.txt` 同步

## v0.9.0 — 2026-11-25

文件与视频消息。需要 IM 服务端 v1.19.0；旧服务端上 `features()` 两项按 0，发送失败，其余功能不受影响。**要站点在「IM 设置」打开（默认关闭）；旧版 App 不认识这两种消息，会话预览是空白，请等用户都升级后再打开。**

- **Flutter**：新增 `sendFile` / `sendFileBytes`、`sendVideo` / `sendVideoBytes`、`fileUrl` / `videoUrl` / `videoCoverUrl`、上传进度 `onSendProgress`；`ImMessage` 加 `fileName` / `fileSize` / `videoDuration`，`ImFeatures` 加 `fileMaxMb` / `videoMaxMb`（缺省 0）；新错误码 `FILE_MISSING`、`VIDEO_MISSING`。只加不改
- **Flutter**：按路径发的文件、视频边读边传，不整个读进内存，上传最长等 5 分钟；视频封面先传，传过的重发不再传。选文件、转码、截封面、播放、下载由 App 自己做，示例 App 演示了选文件、选视频、播放与下载
- **PHP**：代码不变；文件、视频不能代发
- 接入文档改 §4.5、§5.1、§5.6（含类型与扩展名对照表）、§8.1、§9、§10；OpenAPI、Skill、`llms-full.txt` 同步。OpenAPI 的消息 `content` 由 `oneOf` 改为 `anyOf`：视频的字段包含了图片的字段，`oneOf` 会判成不合法

## v0.8.0 — 2026-11-25

撤回、语音消息、对方已读、正在输入。需要 IM 服务端 v1.17.0；旧服务端上 `recall` 抛 `ImApiException`、语音发送失败、`features()` 全部按没开启，其余功能不受影响。**撤回与对方已读要站点在「IM 设置」打开，请等用户都升级后再打开。**

- **Flutter**：新增 `recall`、`sendVoice` / `sendVoiceBytes` / `voiceUrl`、`sendTyping` / `onTyping`、`features`；`ImMessage` 加 `isRecalled` / `recalledBy` / `voiceDuration`，`ImConversation` 加 `peerReadSeq`（可空）；处理 `message_recalled`、`peer_read`、`typing` 推送，对账时调 `GET /recalls` 补齐离线期间的撤回；变成已撤回的消息经 `onMessageUpdated` 发出。本地库 v3 → v4 自动升级
- **Flutter**：`markRead` 每次登录后对每个会话至少上报一次，不再因为未读已是 0 就跳过（否则一键清未读之后再打开聊天，对方永远看不到已读）
- **不兼容**：自己实现 `ImStore`（桌面端注入）的要补 `recallsCursor`、`setRecallsCursor`、`setPeerReadSeq`，多存 `peerReadSeq`，并按接口注释加撤回的合并规则（本地已撤回的不被旧版本覆盖、撤回时清 `localPath`、撤回的是最后一条时换预览）
- **PHP**：新增 `recallMessage`；回调事件加 `message_recalled`（透传，`Callback` 不用改）
- 接入文档新增 §4.10、§5.12–§5.15、§8.7；OpenAPI、Skill、`llms-full.txt` 同步

## v0.7.0 — 2026-11-24

没有客服在线时留联系方式。需要 IM 服务端 v1.13.0；旧服务端上除 `leaveCs` 抛 `ImApiException` 外，其余功能不受影响。

- **Flutter**：`ImCsState` 加 `agentsOnline`（旧服务端不给，按 true）、`leaveEnabled`（按 false）与 `canLeave`；新增 `leaveCs({name, phone, email})`，返回留言单号。只加不改
- **PHP**：代码不变；README 的回调示例加 `resolve_user`，after_send 的来源说明加 `wechat`
- 接入文档新增 §8.6 `resolve_user`（微信用户是哪个会员，服务端 v1.16.0）、§10.8 工单进展、§10.9 留言、§10.10 微信渠道，§8.5 用户来源加 `wechat`；OpenAPI 加 `POST /api/imcs/v1/leave`，客服状态加 `agents_online`、`leave_enabled`；README 注明各能力需要的服务端版本；Skill、`llms-full.txt` 同步

## v0.6.0 — 2026-11-24

智能客服：机器人接待状态、转人工、客服消息的发送者角色、回调里的用户来源。需要 IM 服务端 v1.12.0；旧服务端上除 `handoffCs` 抛 `ImApiException` 外，其余功能不受影响。

- **Flutter**：`ImMessage` 加 `senderRole`（`agent` / `bot` / `system`，只有 `@cs` 的消息有）与 `isBot`——机器人的内容由 AI 生成，**界面上要标识**；`ImCsStatus` 加 `bot`；新增 `handoffCs()` 转人工。本地库 v2 → v3 自动升级，升级前已缓存的客服消息 `senderRole` 为 null
- **注意**：用 `switch` 穷尽 `ImCsStatus` 的要补 `bot` 分支；自己实现 `ImStore` 且按列存消息的，要多存 `senderRole`（用 `toJson` / `fromJson` 的不用改）
- **PHP**：代码不变；README 的 after_send 示例改为只给自己的用户推离线（`to_source` 为 `app`，跳过网页访客与平台客服）
- 接入文档新增 §8.5 用户来源、§10.7 网页客服挂件；§10.2–§10.4 补 `sender_role`、机器人与转人工；OpenAPI 加 `POST /api/imcs/v1/handoff`、`POST /api/imcs/v1/visitor`；Skill、`llms-full.txt` 同步

## v0.5.0 — 2026-11-24

会话置顶、免打扰、清空记录、删除会话（都只影响本人，多端同步）。需要 IM 服务端支持会话设置接口（v1.11.0），旧服务端上新方法抛 `ImApiException`，其余功能不受影响。

- **Flutter**：新增 `setPinned` / `setMuted` / `clearConversation` / `deleteConversation`；`ImConversation` 加 `pinnedAt` / `pinned` / `muted` / `clearSeq`；会话快照置顶在前；总未读不计免打扰会话；处理 `conversation_changed` 推送，对账时调 `GET /conversations/changes` 补齐离线期间别的设备的改动；清空 / 删除后旧消息不再补拉、不复现。本地库 v1 → v2 自动升级
- **不兼容**：自己实现 `ImStore`（桌面端注入）的要补 `clearMessages`、`deleteConversation`、`changesCursor`、`setChangesCursor`，并按接口注释更新会话合并、排序、总未读规则
- **PHP**：新增 `conversationSettings` / `setConversationSettings` / `clearConversation` / `deleteConversation`（按对方定位，客服会话对方写 `@cs`）；README 演示 after_send 的 `to_muted`（为 true 时不推离线）
- 接入文档新增 §4.9 服务端会话设置、§5.10 / §5.11 客户端接口；after_send 加 `to_muted`，`to_unread_total` 与 `/unread` 不计免打扰会话；Skill、`llms-full.txt` 同步

## v0.4.1 — 2026-11-23

首个接入方实读 v0.1.0 源码时提的 4 处，PHP SDK 代码不变。

- **Flutter 新增 `pendingTo(peerId)`**：取发给对方的未确认消息（发送中 / 失败 / 被拒收）。会话建立前第一条就发失败时，`conversationWith` 为 null、`messages` 取不到它，聊天页现在可以用它显示并重发
- **`imageUrl` 文档如实描述**：未确认的上传图返回上传时的临时链接（约 24 小时有效），按路径发的图优先用 `localPath`；行为不变，原注释误写成返回 null
- **接入文档**：§4.2 写明批量导入遇到已存在用户只覆盖昵称与头像、不改封禁状态、可重复执行；§5.7 写明客户端与服务端黑名单是同一份名单

## v0.4.0 — 2026-11-23

只改了 PHP SDK 与文档，Flutter SDK 与 v0.3.0 相同。

- **PHP `onlineStatus(array $userIds)`**：批量查询在线状态（1–100 个），返回 `[user_id => bool]`；不存在、被封禁的用户为 false
- **回调 `user_state`**：`CallbackEvent` 的事件名多了 `user_state`（用户上下线，IM 设置里打开才推）；README 写明不认识的事件也回 `Callback::ack()`
- 接入文档新增 §4.8 查询在线状态、§8.4 `user_state` 回调；Agent Skill 与 `llms-full.txt` 同步

## v0.3.0 — 2026-11-23

只改了 Flutter SDK 与文档，PHP SDK 与 v0.1.0 相同。

- **业务卡片**：接入文档新增 §5.9「业务卡片 `im_card`」——订单、商品、文章这类 custom 消息在 `data.im_card` 里带标准卡片外壳（`title` 必填；`kind`、`subtitle`、`image`、最多 6 行 `fields` 快照；链接按端分 `web_link` / `app_link` / `mp_path` + `mp_appid`），服务端发送时校验、不合规范整条拒收（`VALIDATION`）。OpenAPI 新增 `ImCard`
- **Flutter**：新增 `ImCard` / `ImCardField` 模型与 `ImMessage.card`（非 custom、没带卡片或缺 `title` 时为 null）；`sendCustom` 不变，把 `im_card` 放进 `data` 即可。README 常见问题补「业务卡片怎么发、怎么显示」
- Agent Skill 与 `llms.txt` 补业务卡片说明

## v0.2.0 — 2026-11-23

只改了 Flutter SDK，PHP SDK 与 v0.1.0 相同。

- **新增客服接口**：`csState()` 取平台客服的接待状态（`ImCsState`：状态、接待 id、排队名次），
  `rateCs(sessionId, rating, {comment})` 评价一次已结束的接待。走 SDK 自管的令牌与 401 换令牌重试，
  不必再在 `tokenProvider` 里自留令牌。评分不在 1–5、评语去首尾空白后超过 200 字直接抛 `ArgumentError`。
  README 写明状态条与评价卡片的做法
- **修复**：换令牌重试用完、停在 disconnected 后，再调 `login(同一用户)` 恢复不了（拿缓存里被拒的令牌反复连，
  不再调 `tokenProvider`）。现在会重新取令牌并连上，与 README「再调一次 login 即重连」一致

## v0.1.0 — 2026-11-21

首个版本：接入文档、OpenAPI 3.1 规范、`llms.txt` 与 Agent Skill（`guokit-im`）；Flutter 客户端 SDK
（令牌自动续、断线对账补拉、本地消息库、发送三态与重发、图片链接过期重拉）；PHP 服务端 SDK
（用户、令牌、封禁、黑名单、代发、审计历史、回调验签）。
