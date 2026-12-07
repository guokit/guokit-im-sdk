# 客户端参考（App / Web / 小程序）

> **Flutter 首选 SDK**：[flutter/README.md](../../../flutter/README.md)（`guokit_im`），下面这些状态处理它都已包好。
> **iOS 原生首选 SDK**：[ios/README.md](../../../ios/README.md)（`GuokitIM`）；**Android 原生首选 SDK**：[android/README.md](../../../android/README.md)（`io.github.guokit:guokit-im`），同上。
> **浏览器、uni-app、微信小程序首选 SDK**：[js/README.md](../../../js/README.md)（`@guokit-dev/im`），同上。
> 本页的手写片段给暂时没有 SDK 的平台（鸿蒙等）参考。

HTTP 前缀 `https://<IM 域名>/api/im/v1`，请求头 `Authorization: Bearer <用户令牌>`。
长连接 `wss://<IM 域名>/api/im/v1/connect/websocket`，Centrifuge 协议，连接时把用户令牌作为 SDK 的 `token`。
字段以接入文档的[客户端接口](https://im.guokit.com/docs/client/)、[长连接](https://im.guokit.com/docs/realtime/)、[可靠性与同步](https://im.guokit.com/docs/reliability/)为准（全文单文件 https://im.guokit.com/llms-full.txt ）。下面片段只示意正确的状态处理，存储层（`store`）换成你自己的本地库。

## 1. 状态机要点

| 情况 | 识别 | 做法 |
|---|---|---|
| 令牌失效 | HTTP 401 `IM_TOKEN_INVALID`；长连接断开 code 3500 | 向自家后端换新令牌 → `setToken` → 重连 / 重试原请求 |
| 被封禁或踢下线 | 长连接断开 code 3503 | 当作登出，交给自家后端决定是否重新签令牌，**不要自动重连** |
| 服务端暂时不可用 | HTTP 500 `INTERNAL`；长连接 temporary 错误（code 100） | 退避重试，SDK 自动重连；**不要登出** |
| 网络断开 | 其他断开码 | SDK 自动重连；connected 后对账 |
| 被对方拉黑 | 发消息返回 `IM_BLOCKED` | 消息标「被对方拒收」，不重试 |

## 2. 对账与推送（每次 connected 都做）

1. 翻会话列表 `GET /conversations?cursor=`：比对每个会话的 `max_seq` 与本地最大 seq，一整页都已追平即可停。
2. 落后的会话按 `after_seq=<本地最大 seq>` 补拉，`has_more` 为真就用最后一条的 seq 继续。
3. 用列表里的 `unread` / `read_seq` / `read_cseq` 刷新角标，或 `GET /unread` 取 `total`（不计免打扰会话）。
4. 带上次保存的 `next_cursor` 调 `GET /conversations/changes?cursor=`，逐项按下面 `conversation_changed` 的规则应用；
   `has_more` 为真就接着翻，每页都保存 `next_cursor`（为空不存）。离线期间别的设备删掉的会话只能从这里知道。
5. 同样的用法调 `GET /recalls?cursor=`，按 `message_id` 替换本地已有的消息与会话预览，本地没有的不插入。

`seq <= clear_seq` 的消息本人看不到、服务端也不再返回：会话的 `clear_seq` 变大时删掉本地这些消息，
补拉起点取 `max(本地最大 seq, clear_seq)`，晚到的旧消息直接丢弃。

推送事件：

- `message`：`seq > 本地最大 seq + 1` → 先补拉中间段；再按消息 `id` upsert（自己发的也会推回来）。
- `read`：把该会话 `read_seq`、`read_cseq` 设为事件值（各自只进不退；老服务端没有 `read_cseq`）。
- `read_all`：所有会话未读清零（或重拉会话列表）。
- `conversation_changed`：用 `conversation` 覆盖本地设置，不必看 `action`。按 `clear_seq` 删本地旧消息；
  `visible` 为 false 时把会话和它的全部消息一起删掉（本地已有 `seq > clear_seq` 的消息说明结果晚到，只清不删）。
- `message_recalled`：本地有这个会话就用 `message` 替换那条（`type` 为 `recalled`），没有就忽略；撤回不可逆，旧版本不再覆盖；是最后一条时换会话预览，清掉已下载的附件。
- `peer_read`：对方读到 `peer_read_seq`，只进不退。
- `typing`：`from` 正在输入，`expires_in` 秒后或收到他的消息时收起。自己输入时最多每 3 秒调一次 `POST /conversations/{id}/typing`。

## 3. 发送

```
点发送 → 生成 client_msg_id（UUID）→ 本地插入「发送中」消息（以 client_msg_id 为键）
       → POST /messages
          ├─ 成功：用返回的消息对象（带 id、seq）替换本地这条
          ├─ 超时 / 网络错误：标「失败」，用户点重发时**沿用同一个 client_msg_id**
          ├─ IM_BLOCKED：标「被对方拒收」
          └─ IM_RATE_LIMITED：稍后重试，同样沿用 client_msg_id
推送回来的同一条消息 → 按 id 合并；若本地还是「发送中」，按 client_msg_id 匹配后替换
```

图片：`POST /upload`（multipart，字段 `file`，只收 JPEG/PNG/GIF/WebP）→ 拿 `attachment_id` + `ticket` →
发 `{"type":"image","content":{"attachment_id":…,"ticket":"…","width":…,"height":…}}`。
收到的上传图 content 带 `url`（约 24 小时有效）：本地按 `attachment_id` 缓存图片文件；加载失败（403/404）时重新拉该消息拿新 `url`。

语音：`POST /upload` 带表单字段 `kind=voice`（只收 m4a / mp3，≤2MB）→ 发 `{"type":"voice","content":{"attachment_id":…,"ticket":"…","duration":3}}`（1–60 的整数秒）。收到的 content 为 `{attachment_id, duration, size, mime, url}`，`url` 规则同图片。

文件：`features.file_max_mb` 大于 0 才显示入口。`POST /upload` 带 `kind=file`，multipart 的 `filename` 带上真实扩展名（pdf / docx / xlsx / pptx / doc / xls / ppt / wps / et / dps / txt / csv / md / log / zip / rar，要和内容对得上）→ 发 `{"type":"file","content":{"attachment_id":…,"ticket":"…","name":"合同.pdf"}}`。收到的 content 为 `{attachment_id, name, size, mime, url}`，`url` 是强制下载的地址。会话预览 `[文件] 名字`（合计 50 字）。

视频：`features.video_max_mb` 大于 0 才显示入口。先转成 H.264 的 MP4，`POST /upload` 带 `kind=video`（只收 mp4 / mov）→ 发 `{"type":"video","content":{"attachment_id":…,"ticket":"…","duration":12,"width":1080,"height":1920}}`（1–3600 的整数秒）。封面可选：另传一张图片，多带 `cover_attachment_id` 与 `cover_ticket`，没有就不带这两个键（不要写 null）。收到的 content 为 `{attachment_id, duration, width, height, size, mime, cover_attachment_id, url, cover_url}`，没有封面时 `cover_url` 为空串。放不了的（多为 HEVC）给下载链接。会话预览 `[视频]`。

个人名片（服务端 ≥ v1.32.0）：发 `{"type":"user_card","content":{"user_id":"u1003"}}`，只带 `user_id`，其余键丢弃；服务端补发送那一刻的快照，收到的 content 为 `{user_id, nickname, avatar_url}`，之后对方改资料或注销不刷新，要最新资料按 `user_id` 自己查。只能发自己或自己好友的名片（否则 `VALIDATION`「只能发自己或好友的名片」），对方不存在或已注销回 `IM_USER_NOT_FOUND`；客服会话不支持。会话预览 `[个人名片] 昵称`。SDK：JS / uni-app x `sendUserCard(to, userId)` + `userCardOf(m)`（`to` 群聊传 `{ groupId }`），Flutter `sendUserCard(to, userId, {groupId})` + `msg.userCard`，iOS `sendUserCard(to:userId:groupId:)`、Android `sendUserCard(to, userId, groupId)` + `message.userCard`。旧版本客户端收到会当作不认识的类型。

上传文件、视频把超时放宽到几分钟；传好的 `attachment_id` 与 `ticket` 可以反复用，发消息失败重试时不要再传。

撤回：`GET /me` 的 `features.recall_minutes` 大于 0 且在时限内才显示「撤回」，调 `POST /messages/{id}/recall`，`IM_RECALL_NOT_ALLOWED` 直接显示 `message`。已读：`features.read_receipt` 为真时，自己发的 `seq <= peer_read_seq`（会话列表项）的消息显示「已读」。

## 4. Flutter（pub 包 `centrifuge`，默认 Protobuf，publication 的 data 是字节）

```dart
import 'dart:convert';
import 'package:centrifuge/centrifuge.dart' as centrifuge;

Future<centrifuge.Client> connectIm(String token) async {
  final client = centrifuge.createClient(
    'wss://im.example.com/api/im/v1/connect/websocket',
    centrifuge.ClientConfig(token: token),
  );

  client.connected.listen((_) => syncAll());          // 首连与每次重连都对账

  client.disconnected.listen((e) async {
    if (e.code == 3500) {                              // 令牌失效
      client.setToken(await fetchImTokenFromYourBackend());
      await client.connect();
    } else if (e.code == 3503) {                       // 封禁 / 踢下线
      onImKickedOut();
    }
  });

  client.publication.listen((e) async {                // 服务端订阅推送；不要自己 newSubscription
    final ev = jsonDecode(utf8.decode(e.data)) as Map<String, dynamic>;
    switch (ev['event']) {
      case 'message':
        final convId = ev['conversation_id'] as int;
        final local = store.maxSeq(convId);
        if ((ev['seq'] as int) > local + 1) await pullAfter(convId, local);
        store.upsertMessage(ev['message']);            // 按 id 去重
      case 'read':
        store.setReadSeq(ev['conversation_id'] as int, ev['read_seq'] as int,
            readCseq: ev['read_cseq'] as int?);
      case 'read_all':
        store.clearAllUnread();
      case 'conversation_changed':
        store.applyConvSettings(ev['conversation']);   // 规则见 §2
      case 'message_recalled':
        store.applyRecall(ev['message']);              // 规则见 §2
      case 'peer_read':
        store.setPeerReadSeq(ev['conversation_id'] as int, ev['peer_read_seq'] as int);
      case 'typing':
        showTyping(ev['conversation_id'] as int, ev['from'] as String);
    }
  });

  await client.connect();
  return client;
}

Future<void> pullAfter(int convId, int afterSeq) async {
  for (var cursor = afterSeq;;) {
    final r = await api.get('/conversations/$convId/messages', {'after_seq': '$cursor', 'limit': '100'});
    final items = (r['items'] as List).cast<Map<String, dynamic>>();
    items.forEach(store.upsertMessage);
    if (items.isEmpty || r['has_more'] != true) break;
    cursor = items.last['seq'] as int;
  }
}
```

HTTP 判定：`r['code'] == 0` 才是成功（数字）；401 时换令牌后重试一次。

## 5. Web（npm 包 `centrifuge`，默认 JSON 协议，publication 的 data 已是对象）

能用 `@guokit-dev/im` 就不要手写这一段。小程序没有浏览器的 `WebSocket`，要自己包 `connectSocket`，且 `onclose` 必须带非空 `reason`，否则 3500 / 3503 会变成无限重连。

Web 跨域接入前，在 IM 后台「IM 设置 → 允许的 Origin」加上你的页面源（`scheme://host[:port]`），否则握手被拒；原生 App 不带 Origin，不受影响。

```ts
import { Centrifuge } from 'centrifuge';

export function connectIm(token: string) {
  const c = new Centrifuge('wss://im.example.com/api/im/v1/connect/websocket', { token });

  c.on('connected', () => { void syncAll(); });
  c.on('disconnected', async (ctx) => {
    if (ctx.code === 3500) {
      c.setToken(await fetchImTokenFromYourBackend());
      c.connect();
    } else if (ctx.code === 3503) {
      onImKickedOut();
    }
  });
  c.on('publication', async (ctx) => {          // 服务端订阅推送
    const ev = ctx.data as { event: string; conversation_id?: number; seq?: number; read_seq?: number; read_cseq?: number; peer_read_seq?: number; from?: string; message?: unknown; conversation?: unknown };
    if (ev.event === 'message') {
      const local = store.maxSeq(ev.conversation_id!);
      if (ev.seq! > local + 1) await pullAfter(ev.conversation_id!, local);
      store.upsertMessage(ev.message);
    } else if (ev.event === 'read') {
      store.setReadSeq(ev.conversation_id!, ev.read_seq!, ev.read_cseq ?? null);
    } else if (ev.event === 'read_all') {
      store.clearAllUnread();
    } else if (ev.event === 'conversation_changed') {
      store.applyConvSettings(ev.conversation);  // 规则见 §2
    } else if (ev.event === 'message_recalled') {
      store.applyRecall(ev.message);             // 规则见 §2
    } else if (ev.event === 'peer_read') {
      store.setPeerReadSeq(ev.conversation_id!, ev.peer_read_seq!);
    } else if (ev.event === 'typing') {
      showTyping(ev.conversation_id!, ev.from!);
    }
  });
  c.connect();
  return c;
}

async function api<T>(method: string, path: string, body?: unknown): Promise<T> {
  const res = await fetch(`https://im.example.com/api/im/v1${path}`, {
    method,
    headers: { Authorization: `Bearer ${currentToken()}`, 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const r = await res.json();
  if (r.code === 0) return r.data as T;          // 成功是数字 0
  if (res.status === 401) throw new TokenInvalidError();   // 换令牌后重试
  throw new ImError(r.code, r.message);          // 业务失败：code 是字符串
}
```

## 6. 平台客服

站点装了客服模块时，`to: "@cs"` 就是给平台客服发消息，客服会话和普通单聊一样出现在会话列表里（`peer.user_id` 为 `@cs`）。
欢迎语、排队提示、坐席回复都以 `@cs` 身份到达；接待状态 `GET /api/imcs/v1/state`，评价 `POST /api/imcs/v1/sessions/{id}/rating`（`{id}` 即评价卡片里的 `session_id`），见接入文档 §10。Flutter SDK 对应 `csState()` / `handoffCs()` / `rateCs(sessionId, rating, {comment})`。
`status` 为 `queued`、`agents_online` 为 `false`、`leave_enabled` 为 `true` 时可以给「留联系方式」的表单，提交 `POST /api/imcs/v1/leave` `{contact_name, contact_phone, contact_email}`（电话与邮箱至少一项，内容不用填），返回 `ticket_no`，排队随之结束；每小时 5 次，`IM_RATE_LIMITED` 不要自动重试。两个字段旧服务端没有，缺省分别按 `true`、`false`。Flutter SDK 对应 `ImCsState.canLeave` 与 `leaveCs({name, phone, email})`（服务端 ≥ v1.13.0）。
站点开了机器人时 `status` 多一个 `bot`，可放「转人工」按钮调 `POST /api/imcs/v1/handoff`；不认识的 `status` 按 `none` 处理。`@cs` 的消息带 `sender_role`：`agent` / `bot` / `system`，**`bot` 的内容由 AI 生成，界面要标识**（Flutter 用 `msg.isBot`）。
网站只要客服窗口、不自己写聊天界面的，用站点自带的挂件：一行 `<script src="https://<IM 域名>/imcs-widget/loader.js" async></script>`，已登录用户传 `window.CSWidgetConfig.token`，见接入文档 §10.7。

站点里每家门店 / 商户各有客服的，把 `to` 换成 `@cs:<主体标识>`，会话列表里 `type` 同为 `service`，接待状态带 `?service_id=<主体标识>`，没有机器人与留言，见接入文档 §10.11。Flutter SDK 用 `csUserId(id)` 得到客服号、`conversation.serviceId` 取主体标识、`csState(serviceId: …)`。

## 7. 业务卡片

订单、商品、文章这类「点开是详情页」的消息用 `custom` 发，并在 `data.im_card` 里带标准卡片外壳：`title` 必填，`kind`、`subtitle`、`image`、`fields`（最多 6 行发送时快照）可选，链接按端分 `web_link`（https，网页与客服工作台）、`app_link`（App 内跳转）、`mp_path` + 可选 `mp_appid`（小程序）。不合规范整条拒收（`VALIDATION`）。自家已有卡片协议的，在同一个 `data` 里加 `im_card` 键即可。Flutter SDK 收到时用 `msg.card` 解析。详见接入文档 §5.9。

## 8. 举报

- `POST /api/im/v1/reports` `{target, reason, detail?, message_ids?, block?}` → `{report_id, duplicated}`；JS / Flutter SDK 是 `report(target, reason, {detail, messageIds, block})`
- `reason` 只能是 `porn` / `fraud` / `harass` / `ad` / `illegal` / `other`（SDK 导出 `reportReasons`），入口文案自己定
- 证据用长按对方消息多选，传消息 `id`（不是 `client_msg_id`），最多 10 条、同一会话、必须是对方发的；已撤回的也能选
- 「同时拉黑」勾选就传 `block: true`，效果同拉黑接口；拉黑后照常刷新黑名单
- `duplicated: true` 时照样提示「已收到举报」，不要当失败；超频回 `IM_RATE_LIMITED`（每人每天 20 张），提示明天再试
- 处置结果不会推给举报人，界面不要承诺「处理后通知你」

## 9. 好友

需要服务端 ≥ v1.24.0，接入文档 §5.17。怎么找到对方（搜手机号、扫码）是你方的事，IM 只认 user_id。

- 「添加朋友」查人 `GET /users/search?q=`（服务端 ≥ v1.30.0，§5.21，SDK 是 `searchUser`）：只认**完整**的 user_id 或搜索号（接入方导入用户时带 `search_key`），不做昵称模糊搜；没找到 `{"user": null}`，每人每分钟 20、每天 300 次。手机号、扫码等其他找人方式仍是你方的事

- 加好友 `POST /api/im/v1/friends` `{target, message?}` → `{status: friend | pending, request_id?}`。`friend` 是已经是 / 直接成为好友（对方还留着我、对方设了任何人可加、对方也申请过我），不要再显示「等待验证」
- 申请 `GET /friend-requests?box=in|out`，同意 `POST /friend-requests/{id}/accept`（返回好友项）、拒绝 `/reject`（不通知申请人）；待处理 30 天后是 `expired`
- **删除是单向的**：`DELETE /friends/{target}` 只删我这一侧，对方那边我还在、他看到的 `mutual` 变 false；不要做成「删了双方都没了」
- 备注、分组 `PUT /friends/{target}` `{remark?, group_ids?}`：不传不改，空串清空备注；会话列表 `peer.remark` 有值就优先显示
- 好友没有增量接口：每次 connected 后（用到好友的才需要）全量翻 `/friends`（每页 500）整份覆盖，并按它回写会话的 `peer.remark`；`friend_changed` 推送只是加速。JS / Flutter SDK 的 `friends()` 已这样做，且只放内存
- 站点开了「只允许好友互发」（`/me` 的 `features.friend_only`）时，给不互为好友的人发消息回 `IM_NOT_FRIEND`，按被拒收处理、提示先加好友；客服会话不受限
- 每天新发申请 50 条（`IM_RATE_LIMITED`），对方设了不允许加回 `IM_FRIEND_ADD_DENIED`，被拉黑回 `IM_BLOCKED`
- **通过名片加好友**（服务端 ≥ v1.32.0）：从聊天里的名片点开加好友时多带 `source: "card"` 与 `card_message_id`（那条名片消息的 `id`），对方的申请列表项多出 `source: "card"` 与 `referrer: {user_id, nickname}`（推荐人 = 名片发送者，已注销的不出这个键），可显示成「通过 张三 的名片」。名片撤回了、不是这个人、不在本人能看到的范围都回 `VALIDATION`「名片无效」。SDK：JS / uni-app x `addFriend(target, message, { cardMessageId })`，Flutter `addFriend(target, {message, cardMessageId})`，iOS `addFriend(_:message:cardMessageId:)`，Android `addFriend(target, message, cardMessageId)`（Long）；申请模型的 `source`、`referrer`
- 「允许通过名片添加我」开关默认开：`PUT /me/friend-settings {add_by_card}`（与 `add_policy` 都可选、至少传一个），当前值在 `GET /me` 的 `add_by_card`。关了之后别人凭名片加我回 `IM_FRIEND_ADD_DENIED`（不区分是哪个开关拦的）；对方还留着我、对方也申请过我两种情况照旧直接成为好友。SDK 是 `setFriendAddByCard(allow)`，当前值 `features().addByCard`（旧服务端缺省 true）

## 10. 群聊

需要服务端 ≥ v1.25.0，接入文档 §5.18。社交小群 ≤500 人，拉人直接进群。

- 群会话 `type: "group"`，HTTP 里 `peer` 为 null、带 `group: {group_id, name, avatar_url, member_count, role, quit}` 与 `at_me`。**Flutter SDK 的群会话 `peer` 不是 null**（userId 为空串的占位），一律用 `group != null` 判断是不是群
- 发群消息 `POST /messages` 把 `to` 换成 `group_id`；text 可带 `"at": ["u2", "@all"]`（≤20，`@all` 只有群主、管理员能用）。被禁言 `IM_GROUP_MUTED`、不在群 `IM_NOT_GROUP_MEMBER`、群已解散 `IM_GROUP_NOT_FOUND` 都按被拒收处理，不要重发
- 群消息对象带 `group_id`；群变动是一条 `type: "group_tip"` 的普通消息（不计入未读、不推进操作人自己的已读、不能撤回），按 `content.action` 渲染（create / join / quit / kick / dismiss / update / notice / role / transfer / mute），收到后按需刷新群资料与成员；不认识的 action 显示「[群通知]」
- 新成员看不到进群前的消息；退群、被移出、解散后看不到之后的，会话停在退群那条（服务端已截断 `max_seq` / `max_cseq`，本地照常用 `max_cseq - read_cseq` 算未读即可）；自己退群时服务端把本人已读推到退群那条，角标清零，被移出、解散则保留
- 群里没有对方已读，正在输入回 400；群资料与成员不缓存，进页面拉 `GET /groups/{id}`、`GET /groups/{id}/members`
- 角色：2 群主、1 管理员、0 成员。改资料与公告群主、管理员；解散、设管理员、转让只有群主；群主退群要先转让（只剩自己时等于解散）

## 11. 消息搜索

需要服务端 ≥ v1.27.0，接入文档 §5.19。`GET /messages/search?keyword=&conversation_id=&cursor=&limit=`，SDK 是 `searchMessages`。

- 可搜文字正文、文件名、位置的地点名与地址、个人名片的昵称（服务端 ≥ v1.32.0）、custom 的 `desc`（想让业务消息被搜到就把可读文字写进 `desc`）；图片、语音、视频、群变动不搜
- 口径同拉消息：清空 / 删除前的、进群前与退群后的搜不到，撤回的不出现；不返回总数，`next_cursor` 为空即没有更多
- **结果不要写进本地消息缓存**：中间缺着的消息会让「本地补拉到哪」的判断出错；跳上下文用 `before_seq` / `after_seq` 以命中那条的 `seq` 为界拉（SDK 是 `messages` 的 `before` / `after`，五端都有）
- 单独限速 10 秒 20 次，做「边输边搜」要自己防抖

## 12. 离线推送设备

需要服务端 ≥ v1.29.0，接入文档 §5.20。站点开了「内置离线推送」后由服务端经阿里云推，App 只负责登记设备与点通知跳转。

- 登记：`POST /devices {platform: android|ios, device_id, app_version}`，重复登记安全（按设备号 upsert，换人登录改归属）；每次登录连上后登记一次。Flutter、iOS、Android SDK：调一次 `registerPushDevice`，之后自动登记与解绑
- 解绑：登出时 `DELETE /devices/{device_id}`，**用当时的令牌另发、不等待、不换令牌**（登出时接入方后端多半已作废登录态，换令牌会误判被踢）。没发出去的记下来，**下次登记之前**先补发，顺序反了会把同一账号刚登记的设备删掉；旧令牌 401 就放弃。被封禁、踢下线、注销时服务端已删设备
- 在线口径：有任一条长连接就不推。Flutter、iOS、Android SDK 默认切后台断开（`disconnectInBackground`），JS SDK 不断开，网页、小程序开着时手机收不到
- 通知参数：`im=1`、`conversation_id`、`conv_type`（c2c / group / service）、`peer` 或 `group_id`，值都是字符串；Flutter、iOS、Android 用 `ImPushPayload.tryParse`。阿里云插件在不同平台给 Map 或 JSON 字符串，两种都要接
- Android 建 `push_default` 通道；群推送不带 iOS 角标，App 回前台用总未读重设
