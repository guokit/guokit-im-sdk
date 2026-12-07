---
name: guokit-im
description: 接入 guokit IM（果壳软件即时通讯）时使用：写接入方后端的用户导入、签令牌、封禁、黑名单同步、代发消息、回调验签代码，或写 App / Web / uni-app / 微信小程序客户端的长连接、断线对账、消息去重、发送重试、图片语音文件视频收发、未读与已读代码。用户提到 guokit IM、guokit-im-sdk、/api/im/v1、X-Api-Key 为 imk_ 开头、Centrifuge 收 IM 推送、IM 回调 X-Im-Signature 时触发。
---

# guokit IM 接入

guokit IM 是可私有部署的即时通讯服务。三方角色：

- **接入方后端**：持有 API Key，调 `/api/im/v1/server/*`（请求头 `X-Api-Key`），负责导入用户、给登录用户签**用户令牌**、接收回调。
- **客户端（App / Web）**：用用户令牌调 `/api/im/v1/*`（`Authorization: Bearer`）发消息、拉会话；用同一令牌连 WebSocket **只收推送**。
- **IM 服务端**：MySQL 为唯一真相，推送只是加速。

权威资料：接口文档 https://im.guokit.com/docs/ （全文单文件 https://im.guokit.com/llms-full.txt ），机器可读规范 https://im.guokit.com/openapi.yaml 。本 skill 只讲流程与最容易写错的地方；字段细节以这两份为准，不要凭记忆编字段。

## 先看有没有 SDK

- **Flutter 客户端**：用 `guokit_im`（本仓库 `flutter/`），令牌续期、断线对账、本地缓存、发送重试与去重、附件上传与链接重拉、撤回与已读同步都已包好，下面客户端那半不用自己写。
- **Flutter 界面**：要现成的会话列表、聊天页与输入框，再加 `guokit_im_ui`（本仓库 `flutter_ui/`）：宿主自己 `login` 后用 `GuokitImUi(im: im, child: MaterialApp(...))` 包住，页面用 `ImConversationListPage` / `ImChatPage`，通讯录 `ImContactsPage` 放进宿主自己的 Tab、隐私 `ImPrivacyPage` 挂在「我」页（0.25.0 起，需服务端 v1.30.0；点头像、群聊右上角没传回调时打开内置资料卡与群资料页）；全局搜索 `ImSearchPage`（会话列表顶部搜索框默认进入，需服务端 v1.27.0）、客服会话 `ImChatPage.service()`（状态条、转人工、留联系方式、评价卡片自带，入口由宿主放）为 0.26.0 起；iOS 要配相册、相机、麦克风的 `Info.plist` 说明，Android 要 `RECORD_AUDIO`；撤回、已读、文件、视频入口按站点设置显隐（后台默认全关）。见 `flutter_ui/README.md`。
- **iOS 原生客户端**：用 `GuokitIM`（本仓库 `ios/`，Swift Package Manager），能力同 Flutter SDK，下面客户端那半同样不用自己写。
- **Android 原生客户端**：用 `io.github.guokit:guokit-im`（本仓库 `android/`，Kotlin，Maven Central），能力同 Flutter SDK，下面客户端那半同样不用自己写。
- **浏览器、uni-app、微信小程序**：用 `@guokit-dev/im`（本仓库 `js/`，`npm i @guokit-dev/im`；HBuilderX 与不用 npm 的工程从 GitHub Release 取），能力同上；本地缓存默认落盘（IndexedDB / 小程序本地存储），公共电脑退出用 `logout({ clearCache: true })`。uni-app 传 `platform: uniPlatform(uni)`，微信原生小程序传 `uniPlatform(wx)`，浏览器不传。装法、小程序合法域名、Origin 白名单见 `js/README.md`。
- **React 界面**：要现成的会话与聊天页，再加 `@guokit-dev/im-react`（本仓库 `react/`，0.27.0 起）：宿主自己 `new GuokitIm` 并 `login`，再用 `<GuokitImUi im={im} me={...}><ImWorkspace /></GuokitImUi>` 包一个有高度的容器（宽 ≥ 768px 分栏，窄了单栏），`import '@guokit-dev/im-react/style.css'` 放在宿主 CSS 之后（样式在 `@layer gkim`：Tailwind v4 不冲突，Tailwind v3、normalize 这类 layer 外的全局 reset 会压过组件样式，要让宿主用 `@import … layer(reset)` 放进排在前面的 layer）；换皮用 `theme` 或覆盖 `--gkim-*` 变量；Next.js 里实例要在客户端创建。页面与 IM 不同源要加 Origin 白名单。0.28.0 起有通讯录、添加朋友、资料卡、群资料与隐私（需要服务端 ≥ v1.30.0，`@guokit-dev/im` ≥ 0.28.0），点头像、群聊右上角没传回调时打开内置页。0.29.0 起有消息搜索（全局 `ImSearch`、会话内搜索，点结果进锚点定位，需要服务端 ≥ v1.27.0）与客服会话（`<ImChat service="" />` 是平台客服，顶部接待状态条、转人工、留联系方式、评价卡片），`@guokit-dev/im` ≥ 0.29.0。见 `react/README.md`。
- **uni-app x**：用插件 `guokit-im`（本仓库 `uniapp-x/guokit-im`，DCloud 插件市场免费下载），App 端调原生 SDK、Web 与微信小程序调 JS SDK，接口照 JS SDK；从 `@/uni_modules/guokit-im/js_sdk/index.uts` 引入，App 端要打自定义基座。差异见插件 `readme.md`。老版 uni-app（非 x）用上一条的 JS SDK。
- **PHP 后端**：用 `guokit/im`（本仓库根 `composer.json`，代码在 `php/`），含回调验签。
- **Go / Node / Java 后端**：用 `github.com/guokit/guokit-im-sdk/go`（包名 `imserver`，`go/`）、`@guokit-dev/im-server`（`node/`）、`com.guokit:im-server`（`java/`），方法与 PHP 同名、返回类型模型，含回调验签（0.32.0 起）。
- 其他服务端语言与鸿蒙等平台暂无 SDK，照本 skill 与 references 直接调接口。

## 接入清单

后端：
1. IM 后台新建接入应用拿 API Key，放服务端配置（环境变量 / 密钥管理），**绝不下发客户端**。
2. 存量用户 `POST /server/users/batch` 批量导入（每批 ≤100）；注册、改昵称头像时 `PUT /server/users/{user_id}`。user_id 用自家用户主键字符串，满足 `[A-Za-z0-9_-]{1,64}`。要让用户在 App 里「添加朋友」查到人，可带 `search_key`（搜索号，1–32 位字母数字 `_.-`，全局唯一、大小写不敏感；不传不改、空串清掉，撞号回 `IM_SEARCH_KEY_TAKEN`，服务端 ≥ v1.30.0）。
3. 用户登录时 `POST /server/users/{user_id}/token`，把 `token` 与 `expires_at` 交给客户端；客户端令牌失效时找后端换。
4. 自家封号 → `PATCH /server/users/{user_id}` `{"status":0}`；退出全部设备 → `POST .../kick`；自家拉黑 → `PUT /server/users/{user_id}/blocks/{target}`。
5. 需要审核或离线推送时配回调：before_send 同步审核（2 秒内回），after_send 异步拿到后，`to_source` 为 `app`、`to_online` 为 false 且 `to_muted` 不为 true 时才走厂商推送；message_recalled 用来撤掉已发的推送、更新归档（可能比 after_send 先到，按 `message_id` 判断）。站点接了微信渠道、要让坐席认出微信用户是哪个会员的，再实现 `resolve_user`（同步，3 秒内回）。要在自家后台处理举报的，IM 设置打开「推送用户举报」收 `report`（异步）；不开也能在 IM 后台处置。你方已有好友关系、要同步进 IM 的，用 `PUT /server/users/{user_id}/friends/{target}` 与 `POST /server/friends/batch`，要知道用户在 App 里加删好友的，打开「推送好友变化」收 `friend_changed`（按 `via` 区分是不是你自己调的）。要用群聊的，App 端自己建群管群，或你方后端走 `/server/groups`（系统身份）；群消息的 after_send 按 `offline_user_ids` 推离线，群成员变化可打开「推送群变化」收 `group_changed`。

客户端：
1. 拿到令牌后连 `wss://<IM 域名>/api/im/v1/connect/websocket`（Centrifuge 协议，不用本仓 SDK 时用官方 SDK：Flutter `centrifuge`、iOS `centrifuge-swift`、Android `centrifuge-java`、Web `centrifuge`）。
2. 每次 connected（首连与重连）都做一次对账：拉会话列表，落后的会话按 `after_seq` 补拉。
3. 推送从服务端订阅的 publication 事件收：`message` / `read` / `read_all` / `conversation_changed` / `message_recalled` / `peer_read` / `typing`，用了好友的还有 `friend_request` / `friend_changed` / `friend_groups_changed`，不认识的忽略。群变动没有单独事件，是一条 `type: "group_tip"` 的 `message`。
4. 发消息、标已读、上传全走 HTTP。

详细写法：后端看 [references/server.md](references/server.md)，客户端看 [references/client.md](references/client.md)。

## 易错点（每条都是线上真出过或极易出的问题）

1. **不要把 API Key 放进客户端**，因为它能以任何用户身份代发消息、封禁用户；客户端只拿用户令牌。
2. **不要用 `code == "0"` 或真值判断成功**，因为成功时 `code` 是数字 `0`、失败时是字符串（如 `"IM_USER_NOT_FOUND"`）；PHP 用 `=== 0`，JS 用 `=== 0`，Dart 用 `== 0`；用服务端 SDK 时不必自己判，失败统一抛错（Go 返回 `*imserver.Error`）。
3. **不要把服务端暂时故障当令牌失效**：HTTP 401 `IM_TOKEN_INVALID` 或长连接断开码 3500 才换令牌；HTTP 500 `INTERNAL`、长连接 temporary 错误（code 100）只需重试，SDK 会自动重连。误判会把用户无故登出。
4. **3503 是被封禁或踢下线**，当作登出处理，不要自动换令牌重连，否则踢下线形同虚设。
5. **不要只靠推送收消息**：推送会因断网丢失。每次 connected 都按会话 `max_seq` 对账补拉；收到 `message` 推送时 `seq > 本地最大 seq + 1` 说明跳号，补拉中间段。
6. **发送超时重试必须沿用同一个 `client_msg_id`**，因为服务端按「发送者 + client_msg_id」幂等；换新 id 会发出重复消息。id 在用户点发送时生成（UUID），随本地「发送中」消息一起保存。
7. **自己发的消息要去重**：发送接口返回消息对象，同时长连接也会把这条推回发送者所有设备（含本机）。按消息 `id`（本地未确认时按 `client_msg_id`）合并。
8. **上传的附件要带 `attachment_id` + `ticket`**（图片另带宽高，语音带时长，文件带文件名，视频带时长与宽高），`ticket` 来自 `/upload` 且与上传者绑定；图片只带 `url` 会被当成外链图（要求 https）。
9. **收到的附件 `url` 约 24 小时过期**：不要长期保存链接，本地按 `attachment_id` 缓存文件；链接失效时重新拉该消息拿新链接。
10. **回调必须用原始请求体验签**：`hex(HMAC-SHA256(回调密钥, 时间戳 + "\n" + 原始请求体))`，常量时间比较，并校验 `X-Im-Timestamp` 在 5 分钟内；不要先解析 JSON 再序列化后验签。
11. **after_send 会重试**，按 `X-Im-Delivery-Id` 落库去重，见过的直接回 `{"code":0}`；处理慢的逻辑丢队列，先回 200。
12. **before_send 必须显式回 `{"code":0,"data":{"allow":true}}`**，缺省 `allow` 按拒绝处理；超时 2 秒。
13. **不要在客户端 `newSubscription` / 订阅频道**：服务端已自动订阅专属频道，客户端订阅会被拒绝。
14. **收到 `read_all` 要把所有会话未读清零**（或重拉会话列表），它不会附带各会话的 `read_seq`。
15. **`IM_BLOCKED` 是业务结果不是故障**：对方拉黑了发送者，提示「消息已发出，但被对方拒收了」，不要重试。
16. **平台客服是固定联系人 `@cs`**，站点里每家门店 / 商户各自的客服是 `@cs:<主体标识>`（接入文档 §10.11）：只能由用户本人从客户端发给它；服务端代发的 from / to 不能是客服，也不能拉黑客服。判断客服会话看 `type == "service"`，不要写死 `== "@cs"`。它的消息带 `sender_role`，`bot` 的要向用户标识为 AI 生成。
17. **撤回不可逆**：`type` 变成 `recalled` 的消息，之后拿到的旧版本（在途的翻历史、迟到的发送响应）不要再覆盖回去；撤回的是最后一条时会话预览也要换。撤回不产生新 seq，离线的靠 `GET /recalls` 补，不能靠 `after_seq`。
18. **不认识的消息类型要兜底显示**，不要报错：`type` 将来还会增加取值（`voice`、`recalled`、`file`、`video` 就是后加的）。
19. **对方已读只由 `POST /conversations/{id}/read` 推进**，一键清未读、清空、发消息都不算；打开会话时不要因为本地未读是 0 就不调。
20. **文件与视频默认关闭**：`GET /me` 的 `features.file_max_mb` / `video_max_mb` 为 0 就不要显示入口，发之前按它在本地判断大小。文件的扩展名要和内容对得上（对照表见接入文档 §5.6）；视频只收 mp4 / mov，先转成 H.264 的 MP4，放不了的给下载。没有封面就不要带 `cover_attachment_id`。
21. **搜索结果不要写进本地消息缓存**（`GET /messages/search` / `searchMessages`）：它是跳着的快照，混进本地会让「补拉到哪」的判断以为中间已经有了；撤回的、清空前的本来就搜不到，不用自己再滤。
22. **内置离线推送与自推只能选一个**：站点开了「内置离线推送」（接入文档 §5.20）时，接入方后端不要再按 after_send 推，否则一条消息弹两次。App 登记阿里云 deviceId（`POST /devices`，Flutter、iOS、Android SDK 是 `registerPushDevice`），登出解绑不能等它返回、也不能走 401 换令牌；Android 要建 `push_default` 通知通道；群推送不带角标，回前台用总未读重设。

## 选型提示

- 时间字段是 `YYYY-MM-DD HH:mm:ss`（Asia/Shanghai），不是 ISO 8601。
- id、seq 都是整数；只有 user_id 是字符串。
- 会话列表用游标分页（`cursor`），黑名单列表用 `offset/limit`，不要混用。
- 未读 = `max_cseq − read_cseq`（计数序号，群变动消息 `group_tip` 不计）；老服务端没有这两个字段时退回 `max_seq − read_seq`。自己发的消息会推进自己的已读，不计入自己的未读；群变动消息例外，不推进操作人的已读。
