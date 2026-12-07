# @guokit-dev/im-server（Node.js 服务端 SDK）

果壳 IM 服务端 Node.js SDK：导入用户、签令牌、封禁、黑名单、好友、代发消息、管群与客服、回调验签。**Node.js >= 18**，零运行时依赖（内置 `fetch` 与 `node:crypto`），自带 TypeScript 类型，ESM 与 CommonJS 都能用。方法与 PHP SDK `guokit/im` 一一对应。

## 安装

```bash
npm i @guokit-dev/im-server
```

## 快速上手

```ts
import { ImError, ImServerClient } from '@guokit-dev/im-server'
// CommonJS：const { ImServerClient, ImError } = require('@guokit-dev/im-server')

const im = new ImServerClient({ baseUrl: 'https://im.example.com', apiKey: process.env.IM_API_KEY!, timeoutMs: 5000 })

try {
  await im.upsertUser('u1001', '张三', 'https://cdn.example.com/a.png') // 签令牌前必须先导入
  const t = await im.issueToken('u1001') // { token: '…', expiresAt: '2026-11-27 10:00:00' }
} catch (e) {
  if (e instanceof ImError) {
    // e.code 如 IM_USER_NOT_FOUND / NETWORK / INTERNAL；e.httpStatus 为 HTTP 状态码（网络错误为 0，原错误在 e.cause）
  }
}
```

## API 一览

每个方法返回 `Promise`，结果是带类型的普通对象：字段名为驼峰（`expiresAt`、`nextCursor`），服务端缺的字段给零值（空串 / 0 / false / 空数组），可空的时间为 `null`，时间保持服务端的东八区 `YYYY-MM-DD HH:mm:ss` 字符串。入参同样用驼峰，SDK 内部转成接口的下划线字段。可选参数放在末参对象里。业务失败（`code` 不是整数 0）、网络错误、响应不是 JSON 都抛 `ImError`。

**连通、用户与令牌**

| 方法 | 说明 |
|---|---|
| `ping()` | 连通与 Key 自检，返回 `{ appId, name }` |
| `upsertUser(userId, nickname = '', avatarUrl = '', { searchKey })` | 导入或更新单个用户（昵称头像传空串即清空），返回 `{ userId }`；`searchKey` 搜索号，不给不改、空串清掉，被别人占用抛 `IM_SEARCH_KEY_TAKEN`（需服务端 ≥ v1.30.0） |
| `importUsers([{ userId, nickname, avatarUrl, searchKey }])` | 批量导入 1–100 个，任一项不合法整批拒绝，返回 `{ count }` |
| `onlineStatus(userIds)` | 批量查询在线状态（1–100 个），返回按请求顺序的 `Map<userId, boolean>`，重复的只出现一次 |
| `issueToken(userId)` | 签令牌，返回 `{ token, expiresAt }` |
| `setUserStatus(userId, status)` | `0` 封禁、`1` 解封，返回 `{ userId, status }` |
| `kick(userId)` | 踢下线，旧令牌全部作废，返回 `{ userId }` |
| `deleteUser(userId)` | 注销用户：立即执行、不可恢复，消息保留、user_id 不能复用（需服务端 ≥ v1.23.0）；无返回 |
| `exportUser(userId)` / `exportMessages(userId, { cursor, limit = 100 })` | 导出资料、会话、黑名单、好友、设备 / 他发出的消息（`{ items, nextCursor }`，空串即完，撤回的保留原文并带 `recalledAt` `recalledBy`）；**先导出再注销**（需服务端 ≥ v1.23.0） |

**黑名单与好友**

| 方法 | 说明 |
|---|---|
| `block(userId, target)` / `unblock(userId, target)` | 拉黑 / 解除（`userId` 拒收 `target` 的消息）；无返回 |
| `blocks(userId, { offset = 0, limit = 50 })` | 黑名单列表，返回 `{ items, hasMore }` |
| `addFriend(userId, target, { remark })` | 建立双向好友（不看加好友方式与黑名单，双方须已导入且未注销），`remark` 设 `userId` 一侧备注，返回该侧的好友项。需服务端 ≥ v1.24.0，下同 |
| `removeFriend(userId, target, { both })` | 解除好友，默认只删 `userId` 一侧，`both: true` 双向都删；无返回 |
| `importFriends([{ userId, friendId }])` | 批量建立 1–100 对，任一不合法整批拒绝，返回 `{ count }` |
| `friends(userId, { cursor, limit = 200 })` | 好友列表，返回 `{ items, nextCursor }` |

**会话与消息**

| 方法 | 说明 |
|---|---|
| `conversationSettings(userId, peerId)` | 按「用户 + 对方」查会话设置（对方 `@cs` 或 `@cs:<主体标识>` 即客服会话）；查不到抛 `VALIDATION`（HTTP 404） |
| `setConversationSettings(userId, peerId, { pinned, muted })` | 置顶 / 免打扰，至少给一个 |
| `clearConversation(userId, peerId)` | 清空该用户这一侧的聊天记录 |
| `deleteConversation(userId, peerId)` | 删除会话（清空 + 移出列表 + 取消置顶，免打扰保留） |
| `sendMessage(from, to, type, content, clientMsgId)` | 以某用户身份代发，返回消息对象；图片请用外链 `url` 形式，语音、文件、视频不能代发 |
| `sendGroupMessage(from, groupId, type, content, clientMsgId, { at })` | 以某用户身份发群消息（`from` 须在群里，不查禁言）；`at` 只对 text 有效，`@all` 为 @所有人。需服务端 ≥ v1.25.0 |
| `recallMessage(messageId)` | 撤回消息，不限时，返回撤回后的消息（`type` 为 `recalled`）；不存在抛 `VALIDATION`（HTTP 404） |
| `history(conversationId, { afterSeq, beforeSeq, limit = 30 })` | 查会话历史（审计），返回 `{ items, hasMore }` |

上面四个会话方法都返回 `ConversationSettings`（`conversationId`、`peerUserId`、`groupId`、`pinned`、`pinnedAt`、`muted`、`clearSeq`、`unread`、`visible`）。

**群**（需服务端 ≥ v1.25.0；系统身份，不查角色）

| 方法 | 说明 |
|---|---|
| `createGroup(ownerId, { groupId, name, avatarUrl, members })` | 建群（`groupId` 不给自动生成，`members` ≤50），返回 `{ group, skipped }`，`skipped` 每项 `{ userId, reason }` |
| `group(groupId)` / `updateGroup(groupId, { name, avatarUrl, notice, muteAll, inviteAdminOnly })` | 群资料（已解散的照样返回，`dismissed: true`）/ 只改传了的字段，至少一项 |
| `dismissGroup(groupId)` | 解散群，聊天记录保留；无返回 |
| `groupMembers(groupId, { cursor, limit = 50 })` | 成员列表，返回 `{ items, nextCursor }` |
| `addGroupMembers(groupId, userIds)` | 拉人 1–50，返回 `{ added, skipped }`；加完超上限整批抛 `IM_GROUP_FULL` |
| `removeGroupMember(groupId, userId)` | 移出成员（群主要先转让）；无返回 |
| `setGroupMember(groupId, userId, { role, muteMinutes })` | 设 `role`（0、1）或禁言 `muteMinutes`（0–43200，0 解除），返回 `{ userId, role, muteUntil }` |
| `transferGroup(groupId, userId)` | 转让群主；无返回 |
| `userGroups(userId, { cursor, limit = 50 })` | 用户在的群（每项带他的 `role`），返回 `{ items, nextCursor }` |

**客服**（需服务端 ≥ v1.20.0；对账、整份替换、批量导入 ≥ v1.21.0）

| 方法 | 说明 |
|---|---|
| `upsertService(serviceId, name, { avatarUrl, settings })` | 建或改客服主体，返回 `{ serviceId, userId }`（`@cs:<主体标识>`）；`settings` 不给不改，给了整个替换 |
| `setServiceStatus(serviceId, status)` / `serviceSummary(serviceId)` | 启停主体 / 资料、坐席数、在线坐席数与排队数 |
| `services({ cursor, limit = 50 })` | 主体列表，返回 `{ items, nextCursor }` |
| `serviceAgents(serviceId)` / `serviceSessions(serviceId)` | 在职坐席数组 / 未结束的接待数组（最多 200 条） |
| `replaceServiceAgents(serviceId, [{ externalId, nickname, maxConcurrent }])` | 坐席整份替换，返回 `{ added, updated, removed }` |
| `importServices([{ serviceId, name, avatarUrl, settings, agents }])` | 批量导入主体与坐席，最多 100 个主体、合计 500 个坐席，返回 `{ services, agents }` |
| `upsertServiceAgent(serviceId, externalId, nickname, { maxConcurrent })` / `removeServiceAgent(serviceId, externalId)` | 建或改 / 移除坐席（你方员工），返回 `{ serviceId, externalId, agentId }`（移除的 `agentId` 为 0） |
| `issueAgentToken(serviceId, externalId)` | 签坐席令牌交给嵌入的工作台页面，返回 `{ token, expiresAt }`。**签之前请自己确认该员工有权限** |

路径参数进路径前已自动编码（与 PHP `rawurlencode` 一致，`@` 为 `%40`、空格为 `%20`）。

**错误码**：`ImError.code` 在非业务错误时取值 `NETWORK`（连不上或超时，`httpStatus` 为 0）、`INTERNAL`（响应不是合法的 JSON 响应包）、`CALLBACK_INVALID`（回调验签失败）。业务错误码为 `VALIDATION`、`IM_KEY_INVALID`、`IM_USER_NOT_FOUND`、`IM_USER_DISABLED`、`IM_MESSAGE_REJECTED`、`IM_RATE_LIMITED`、`IM_BLOCKED`、`IM_NOT_FRIEND`、`IM_SEARCH_KEY_TAKEN`、`FORBIDDEN`、`LICENSE_*` 等；群组方法另有 `IM_GROUP_NOT_FOUND`、`IM_NOT_GROUP_MEMBER`、`IM_GROUP_PERMISSION_DENIED`、`IM_GROUP_MUTED`、`IM_GROUP_FULL`；客服接口另有 `CS_SERVICE_NOT_FOUND`、`CS_AGENT_NOT_FOUND`、`CS_SERVICE_DISABLED`（服务端 ≥ v1.21.0，之前是 `VALIDATION`）。

## 回调验签

必须用**原始请求体**验签：先让框架把 JSON 解析成对象再 `JSON.stringify` 回去，字节会变，签名必然对不上。时间戳须为数字且与当前相差不超过 300 秒（`{ windowSeconds }` 可改）。

`verifyCallback(raw, timestamp, signature, secret, options?)` 的 `raw` 可以是 `string` 或 `Buffer`，通过后返回 `{ name, data }`：`name` 为 `before_send` / `after_send` / `message_recalled` / `user_state` / `resolve_user` / `cs_session` / `report` / `friend_changed` / `group_changed`（不认识的事件也请回 `callbackAck()`），`data` 为事件数据。去重用的 `X-Im-Delivery-Id` 请自行从请求头取。

响应体用 `callbackAllow()`、`callbackReject('原因')`、`callbackAck()` 生成（均返回 JSON 字符串，与 PHP SDK 字节一致）。验签失败请回 401。

### Express

```ts
import express from 'express'
import { callbackAck, callbackAllow, callbackReject, verifyCallback } from '@guokit-dev/im-server'

const app = express()
// 只给回调路由挂 express.raw，req.body 就是原始 Buffer；不要在它前面挂 express.json()
app.post('/im/callback', express.raw({ type: 'application/json' }), (req, res) => {
  let event
  try {
    event = verifyCallback(req.body, req.get('X-Im-Timestamp'), req.get('X-Im-Signature'), process.env.IM_CALLBACK_SECRET!)
  } catch {
    return res.status(401).end()
  }
  res.type('application/json')
  if (event.name === 'before_send') {
    return res.send(containsBannedWords(event.data) ? callbackReject('含违规内容') : callbackAllow())
  }
  // after_send：先按 X-Im-Delivery-Id 落库去重，再处理；只给 to_source 为 app、to_online 为 false、to_muted 不为 true 的推离线
  res.send(callbackAck())
})
```

### Fastify

```ts
import Fastify from 'fastify'
import { callbackAck, verifyCallback } from '@guokit-dev/im-server'

const app = Fastify()
// 让 JSON 请求体保持原始字符串（在只放回调路由的插件里注册，避免影响其他路由）
app.addContentTypeParser('application/json', { parseAs: 'string' }, (_req, body, done) => done(null, body))

app.post('/im/callback', async (req, reply) => {
  try {
    const event = verifyCallback(req.body as string, req.headers['x-im-timestamp'] as string, req.headers['x-im-signature'] as string, process.env.IM_CALLBACK_SECRET!)
    // 按 event.name 处理……
  } catch {
    return reply.code(401).send()
  }
  return reply.type('application/json').send(callbackAck())
})
```

`resolve_user` 要回 `{"code":0,"data":{"user_id":"…"}}`（不认识回空串，查询出错回 `code` 非 0），自己 `JSON.stringify` 即可。

## 迁移与常见问题

- **从 PHP SDK 迁移**：方法名、参数顺序、默认值与 PHP 一致；区别是可选参数放进末参对象（如 PHP `friends($uid, $cursor, $limit)` → `friends(uid, { cursor, limit })`），返回值是驼峰字段的类型化对象而不是下划线数组，`onlineStatus` 返回 `Map`，`deleteUser` 等 7 个没有数据的方法返回 `Promise<void>`。
- **签令牌前先 `upsertUser`**，否则 `IM_USER_NOT_FOUND`。登录时同步资料再签令牌即可。
- `avatarUrl` 必须是 http(s) 绝对地址或空串，相对路径要先补全域名。
- `expiresAt` 是东八区的 `YYYY-MM-DD HH:mm:ss` 字符串，原样透传给客户端，以它判断何时续签。
- 令牌每次签发都是新的，旧令牌到期前仍有效；要让旧令牌全部作废用 `kick`。
- `id`、`seq`、`conversationId` 用 `number`，服务端自增 id 到不了 2^53，不会丢精度。
- SDK 不自动重试：`NETWORK` 时请求可能已到达服务端，重发消息请沿用同一个 `clientMsgId`（服务端按它幂等）。

## 测试

```bash
cd node
npm install
npm run type-check && npm test && npm run build
```
