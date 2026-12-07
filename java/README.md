# com.guokit:im-server（Java 服务端 SDK）

果壳 IM 服务端 Java SDK：导入用户、签令牌、封禁、黑名单与好友、会话设置、代发消息、群与客服管理、回调验签。**Java 11+**，同步调用（`java.net.http`），唯一依赖 Jackson databind，不依赖框架。方法与 PHP SDK（`guokit/im`）一一对应。

## 安装

Gradle：

```kotlin
dependencies {
    implementation("com.guokit:im-server:0.32.0")
}
```

Maven：

```xml
<dependency>
  <groupId>com.guokit</groupId>
  <artifactId>im-server</artifactId>
  <version>0.32.0</version>
</dependency>
```

## 快速上手

```java
import com.guokit.im.server.ImException;
import com.guokit.im.server.ImServerClient;
import com.guokit.im.server.Token;

import java.time.Duration;

ImServerClient im = new ImServerClient("https://im.example.com", System.getenv("IM_API_KEY"))
        .timeout(Duration.ofSeconds(5)); // 默认就是 5 秒，可不写

try {
    im.upsertUser("u1001", "张三", "https://cdn.example.com/a.png"); // 签令牌前必须先导入
    Token t = im.issueToken("u1001");   // t.getToken()、t.getExpiresAt() 如 "2026-11-27 10:00:00"
} catch (ImException e) {
    // e.getErrorCode() 如 IM_USER_NOT_FOUND / NETWORK / INTERNAL；e.getHttpStatus() 为 HTTP 状态码
}
```

一个实例配好之后可以多线程共用（建议做成单例 / Spring Bean）。

## API 一览

成功返回对应的模型类（字段为驼峰，对应服务端的 snake_case，服务端多出来的字段忽略）；业务失败（`code` 不是整数 0）、网络错误、响应不是 JSON 都抛 `ImException`（`RuntimeException`）。时间字段是东八区 `Y-m-d H:i:s` 字符串，可空的为 `null`。可选参数用重载提供，带 `null` 的参数表示「不改 / 不发」。

**用户与令牌**

| 方法 | 说明 |
|---|---|
| `ping()` → `PingResult` | 连通与 Key 自检，返回 `appId`、`name` |
| `upsertUser(userId[, nickname[, avatarUrl[, searchKey]]])` → `UserIdData` | 导入或更新单个用户（昵称头像不传即空串，空串即清空）；`searchKey` 搜索号，App 端「添加朋友」可按它精确找到这个人，`null` 不改、空串清掉，被别人占用抛 `IM_SEARCH_KEY_TAKEN`（需服务端 ≥ v1.30.0） |
| `importUsers(List<UserInput>)` → `CountResult` | 批量导入，1–100 个，任一项不合法整批拒绝；`new UserInput(userId, nickname, avatarUrl[, searchKey])`，任一搜索号被占用整批回滚 |
| `onlineStatus(List<String> userIds)` → `LinkedHashMap<String, Boolean>` | 批量查询在线状态（1–100 个），按请求顺序、重复的只出现一次；不存在、被封禁的为 `false` |
| `issueToken(userId)` → `Token` | 签令牌，返回 `token` 与 `expiresAt` |
| `setUserStatus(userId, int status)` → `UserStatus` | `0` 封禁、`1` 解封 |
| `kick(userId)` → `UserIdData` | 踢下线，旧令牌全部作废 |
| `deleteUser(userId)` → `void` | 注销用户：立即执行、不可恢复，消息保留、user_id 不能复用（需服务端 ≥ v1.23.0） |
| `exportUser(userId)` → `UserExport` | 导出资料、会话、黑名单、好友、好友分组、发出的好友申请与设备；**先导出再注销**（需服务端 ≥ v1.23.0） |
| `exportMessages(userId[, cursor[, limit]])` → `ExportMessagePage` | 导出他发出的消息，默认每页 100；`nextCursor` 为空串即完；撤回的保留原文并带 `recalledAt`、`recalledBy` |

**黑名单与好友**

| 方法 | 说明 |
|---|---|
| `block(userId, target)` / `unblock(userId, target)` → `void` | 拉黑 / 解除（`userId` 拒收 `target` 的消息） |
| `blocks(userId[, offset, limit])` → `BlockPage` | 黑名单列表，默认 0 / 50，返回 `items` 与 `hasMore` |
| `addFriend(userId, target[, remark])` → `FriendItem` | 建立双向好友（不看加好友方式与黑名单，双方须已导入且未注销），`remark` 设 `userId` 一侧备注。需服务端 ≥ v1.24.0，下同 |
| `removeFriend(userId, target[, boolean both])` → `void` | 解除好友，默认只删 `userId` 一侧，`both` 为 `true` 双向都删 |
| `importFriends(List<FriendPair>)` → `CountResult` | 批量建立 1–100 对 `new FriendPair(userId, friendId)`，任一不合法整批拒绝 |
| `friends(userId[, cursor[, limit]])` → `FriendPage` | 好友列表，默认每页 200，`items` 与 `nextCursor` |

**会话、消息与历史**

| 方法 | 说明 |
|---|---|
| `conversationSettings(userId, peerId)` → `ConversationSettings` | 按「用户 + 对方」查会话设置（对方 `@cs` 或 `@cs:<主体标识>` 即客服会话）；查不到抛 `VALIDATION`（HTTP 404） |
| `setConversationSettings(userId, peerId, Boolean pinned, Boolean muted)` → `ConversationSettings` | 置顶 / 免打扰，`null` 不改，至少给一个 |
| `clearConversation(userId, peerId)` → `ConversationSettings` | 清空该用户这一侧的聊天记录 |
| `deleteConversation(userId, peerId)` → `ConversationSettings` | 删除会话（清空 + 移出列表 + 取消置顶，免打扰保留） |
| `sendMessage(from, to, type, Map content, clientMsgId)` → `Message` | 以某用户身份代发，如 `Map.of("text", "你好")`；图片请用外链 `url` 形式，语音、文件、视频不能代发（要发单据用业务卡片的 `web_link`） |
| `sendGroupMessage(from, groupId, type, Map content, clientMsgId[, List<String> at])` → `Message` | 以某用户身份发群消息（`from` 须在群里，不查禁言）；`at` 只对 text 有效，`@all` 为 @所有人。需服务端 ≥ v1.25.0 |
| `recallMessage(long messageId)` → `Message` | 撤回消息，不限时，返回撤回后的消息（`type` 为 `recalled`）；不存在抛 `VALIDATION`（HTTP 404）。需服务端 ≥ v1.17.0 |
| `history(long conversationId[, Long afterSeq, Long beforeSeq, int limit])` → `MessagePage` | 查会话历史（审计），默认 30 条，`items` 按 seq 升序与 `hasMore` |

`Message.getContent()` 是通用 JSON（`Map<String, Object>`），形状按 `type` 不同。

**群**（需服务端 ≥ v1.25.0）

| 方法 | 说明 |
|---|---|
| `createGroup(ownerId[, CreateGroupOptions])` → `CreateGroupResult` | 建群：`new CreateGroupOptions().setGroupId(…).setName(…).setAvatarUrl(…).setMembers(…)`（群号可指定、大小写不敏感，成员 ≤50、不含群主）；返回 `group`（`role` 为群主 2）与 `skipped` |
| `group(groupId)` → `Group` | 群资料；已解散的照样返回（`dismissed` 为 `true`） |
| `updateGroup(groupId, UpdateGroupOptions)` → `Group` | 改 `name` `avatarUrl` `notice` `muteAll` `inviteAdminOnly`，只改设了的 |
| `dismissGroup(groupId)` → `void` | 解散，全员退出，聊天记录保留 |
| `groupMembers(groupId[, cursor[, limit]])` → `GroupMemberPage` | 在群成员，默认每页 50，`items` 与 `nextCursor` |
| `addGroupMembers(groupId, List<String> userIds)` → `AddGroupMembersResult` | 拉人 1–50，返回 `added` 与 `skipped`；超人数上限整批抛 `IM_GROUP_FULL` |
| `removeGroupMember(groupId, userId)` → `void` | 移出；群主不能移出（先转让） |
| `setGroupMember(groupId, userId, Integer role, Integer muteMinutes)` → `GroupMemberRole` | 设 `role`（0 成员、1 管理员）或禁言 `muteMinutes`（0–43200，0 解除），`null` 不改，至少给一个 |
| `transferGroup(groupId, userId)` → `void` | 转让群主，原群主变成员 |
| `userGroups(userId[, cursor[, limit]])` → `GroupPage` | 用户在的群（已退、已解散的不列），每项带他的 `role` |

`Group` 的 `role` / `quit` 只有 `createGroup` 与 `userGroups` 有值，其余接口为 `0` / `false`。

**客服**（需服务端 ≥ v1.20.0；列表、整份替换、批量导入需 ≥ v1.21.0）

| 方法 | 说明 |
|---|---|
| `upsertService(serviceId, name[, avatarUrl[, ServiceSettings]])` → `ServiceRef` | 建或改客服主体（每家门店一个客服这类场景），返回 `serviceId` 与 `userId`（`@cs:<主体标识>`）。`settings` 不传不改，传了整个替换（`new ServiceSettings()` 发 `{}`，全部用站点设置） |
| `setServiceStatus(serviceId, int status)` → `ServiceStatus` | 启停主体：1 启用，0 停用 |
| `serviceSummary(serviceId)` → `ServiceSummary` | 资料、设置、坐席数、在线坐席数与排队数；`blocked` 为 1 是平台停用 |
| `services([cursor[, limit]])` → `ServicePage` | 主体列表（对账），默认每页 50，`items` 与 `nextCursor` |
| `serviceAgents(serviceId)` → `List<ServiceAgent>` | 在职坐席 |
| `replaceServiceAgents(serviceId, List<ServiceAgentInput>)` → `ReplaceAgentsResult` | 坐席整份替换，返回 `added` / `updated` / `removed`；空列表是全部移除，最多 500 个 |
| `serviceSessions(serviceId)` → `List<ServiceSession>` | 未结束的接待（排队中与接待中），最多 200 条 |
| `importServices(List<ServiceInput>)` → `ImportServicesResult` | 批量导入主体与坐席，最多 100 个主体、合计 500 个坐席；遇错即停，可整批重试 |
| `upsertServiceAgent(serviceId, externalId, nickname[, Integer maxConcurrent])` → `AgentRef` | 建或改主体的坐席（你方员工），移除过的重新启用 |
| `removeServiceAgent(serviceId, externalId)` → `AgentRef` | 移除坐席，本来就不在的也算成功；返回的 `agentId` 为 0 |
| `issueAgentToken(serviceId, externalId)` → `Token` | 签坐席令牌，交给嵌入的工作台页面。**签之前请自己确认该员工有权限** |

路径里的 `userId`、`target`、群号、主体标识等已自动按 PHP `rawurlencode` 编码（`@` → `%40`、空格 → `%20`）。

**错误码**：`ImException.getErrorCode()` 在非业务错误时取值 `NETWORK`（连不上、超时，`getHttpStatus()` 为 0，`getCause()` 是原错误）、`INTERNAL`（响应不是合法 JSON 响应包）、`CALLBACK_INVALID`（回调验签失败）。业务错误码：`VALIDATION`（400 参数不合法；404 会话 / 消息不存在）、`IM_KEY_INVALID`（401）、`IM_USER_NOT_FOUND`、`IM_USER_DISABLED`、`IM_MESSAGE_REJECTED`、`IM_RATE_LIMITED`、`IM_BLOCKED`、`IM_NOT_FRIEND`、`IM_SEARCH_KEY_TAKEN`；群组另有 `IM_GROUP_NOT_FOUND`、`IM_NOT_GROUP_MEMBER`、`IM_GROUP_PERMISSION_DENIED`、`IM_GROUP_MUTED`、`IM_GROUP_FULL`；客服另有 `CS_SERVICE_NOT_FOUND`、`CS_AGENT_NOT_FOUND`、`CS_SERVICE_DISABLED`（服务端 ≥ v1.21.0，之前是 `VALIDATION`）；站点授权异常为 `LICENSE_INVALID` / `LICENSE_EXPIRED` / `LICENSE_DOMAIN`（403）。业务错误多数是 HTTP 200，请以错误码为准。

## 回调验签

必须用**原始请求体**验签：拿请求体的原始字节（`byte[]`）传进去，不要先用 Jackson / `@RequestBody` 绑成对象再序列化，字段顺序、空格、转义一变签名就对不上。时间戳须为纯数字且与当前相差不超过 300 秒（可用 `verify(raw, ts, sig, secret, windowSeconds, nowEpochSeconds)` 改窗口、在测试里注入当前时间）。

`ImCallback.verify` 通过后返回 `CallbackEvent`：`getName()`（`before_send` / `after_send` / `message_recalled` / `user_state` / `resolve_user` / `cs_session` / `report` / `friend_changed` / `group_changed`，不认识的事件也请回 `ImCallback.ack()`）与 `getData()`（`Map<String, Object>`）。去重用的 `X-Im-Delivery-Id` 请自行从请求头取。

响应体用 `ImCallback.allow()`、`ImCallback.reject("原因")`、`ImCallback.ack()` 生成（均返回 JSON 字符串，`Content-Type: application/json`）。

### Spring Boot

```java
@RestController
public class ImCallbackController {
    @Value("${im.callback-secret}")
    private String secret;

    @PostMapping(value = "/im/callback", produces = MediaType.APPLICATION_JSON_VALUE)
    public ResponseEntity<String> callback(@RequestBody byte[] raw,   // 原始字节，不要绑成对象
                                           @RequestHeader(value = "X-Im-Timestamp", required = false) String ts,
                                           @RequestHeader(value = "X-Im-Signature", required = false) String sig,
                                           @RequestHeader(value = "X-Im-Delivery-Id", required = false) String deliveryId) {
        CallbackEvent event;
        try {
            event = ImCallback.verify(raw, ts, sig, secret);
        } catch (ImException e) {
            return ResponseEntity.status(401).build();
        }
        switch (event.getName()) {
            case "before_send":
                return ResponseEntity.ok(containsBannedWords(event.getData()) ? ImCallback.reject("含违规内容") : ImCallback.allow());
            case "after_send":
                // 先按 deliveryId 落库去重，再处理；to_source 为 app、to_online 为 false、to_muted 不为 true 时推离线
                return ResponseEntity.ok(ImCallback.ack());
            default:
                return ResponseEntity.ok(ImCallback.ack());
        }
    }
}
```

`resolve_user` 要回 `{"code":0,"data":{"user_id":"…"}}`（不认识回空串，查询出错回 `code` 非 0），自己用 Jackson 拼即可，见 PHP README 的说明。

### Servlet（Jakarta / javax 同理）

```java
@WebServlet("/im/callback")
public class ImCallbackServlet extends HttpServlet {
    private final String secret = System.getenv("IM_CALLBACK_SECRET");

    @Override
    protected void doPost(HttpServletRequest req, HttpServletResponse resp) throws IOException {
        byte[] raw = req.getInputStream().readAllBytes(); // 原始请求体
        CallbackEvent event;
        try {
            event = ImCallback.verify(raw, req.getHeader("X-Im-Timestamp"), req.getHeader("X-Im-Signature"), secret);
        } catch (ImException e) {
            resp.setStatus(401);
            return;
        }
        String deliveryId = req.getHeader("X-Im-Delivery-Id");
        resp.setContentType("application/json;charset=UTF-8");
        resp.getWriter().write("before_send".equals(event.getName()) ? ImCallback.allow() : ImCallback.ack());
    }
}
```

验签失败请回 401，并把 `ImException` 捕获掉，不要让框架当成 500。

## 迁移与常见问题

- **签令牌前先 `upsertUser`**，否则 `IM_USER_NOT_FOUND`。登录时同步资料再签令牌即可。
- `avatarUrl` 必须是 http(s) 绝对地址或空串，相对路径要先补全域名。
- `expiresAt` 是东八区的 `Y-m-d H:i:s` 字符串，原样透传给客户端，以它判断何时续签。
- 令牌每次签发都是新的，旧令牌到期前仍有效；要让旧令牌全部作废用 `kick`。
- 从 PHP SDK 迁过来：方法名、参数顺序、默认值一致；PHP 的关联数组参数在 Java 里是入参类（`UserInput`、`FriendPair`、`CreateGroupOptions`、`UpdateGroupOptions`、`ServiceSettings`、`ServiceInput`、`ServiceAgentInput`）或可空参数，返回值从数组变成模型类。
- 不做自动重试：`NETWORK` 时请求可能已经到达服务端，写操作重试前请确认幂等（如 `sendMessage` 用同一个 `clientMsgId`）。
- 只有同步 API；需要异步时放进自己的线程池。

## 测试

```bash
cd java
./gradlew test
```
