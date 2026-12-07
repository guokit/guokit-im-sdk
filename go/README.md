# imserver（Go 服务端 SDK）

果壳 IM 服务端 Go SDK：导入用户、签令牌、封禁、黑名单、好友、代发消息、群、客服、回调验签。Go >= 1.21，零第三方依赖（只用 `net/http`、`encoding/json`）。方法与 PHP SDK（`guokit/im`）一一对应。

## 安装

```bash
go get github.com/guokit/guokit-im-sdk/go@v0.32.0
```

```go
import imserver "github.com/guokit/guokit-im-sdk/go"
```

## 快速上手

```go
im := imserver.New("https://im.example.com", os.Getenv("IM_API_KEY"), imserver.WithTimeout(5*time.Second))

ctx := context.Background()
if _, err := im.UpsertUser(ctx, "u1001", "张三", "https://cdn.example.com/a.png", nil); err != nil { // 签令牌前必须先导入
	return err
}
tok, err := im.IssueToken(ctx, "u1001") // tok.Token、tok.ExpiresAt（"2026-11-27 10:00:00"）
var e *imserver.Error
if errors.As(err, &e) {
	// e.Code 如 IM_USER_NOT_FOUND / NETWORK / INTERNAL；e.HTTPStatus 为 HTTP 状态码（网络错误为 0）
}
```

`Client` 可并发使用，建一个全局复用即可。每个方法首参是 `context.Context`，取消或超时会中断请求（返回 `NETWORK`，`errors.Is(err, context.DeadlineExceeded)` 仍可判断）。

## API 一览

返回值都是带类型的结构体（字段见 `models.go`）；可选参数是选项结构体指针，传 `nil` 用默认值。业务失败（`code` 不是整数 0）、网络错误、响应不是 JSON 都返回 `*imserver.Error`。`DeleteUser`、`Block`、`Unblock`、`RemoveFriend`、`DismissGroup`、`RemoveGroupMember`、`TransferGroup` 这 7 个只返回 `error`。

时间字段是服务端的东八区 `Y-m-d H:i:s` 字符串，可空的（`PinnedAt`、`NoticeAt`、`MuteUntil`、`RecalledAt`、`LastMsgAt`）是 `*string`。`Message.Content` 与回调的 `Data` 是 `map[string]any`（数字为 `float64`）。翻页：带 `NextCursor` 的为空串即完，带 `HasMore` 的为 `false` 即完；`CursorOptions` 的 `Cursor` 为空串取第一页、`Limit` 为 0 用默认值。

| 方法 | 说明 |
|---|---|
| `Ping(ctx) (*PingResult, error)` | 连通与 Key 自检，返回 `AppID`、`Name` |
| `UpsertUser(ctx, userID, nickname, avatarURL, *UpsertUserOptions) (*UserIDData, error)` | 导入或更新单个用户（昵称头像传空串即清空）；`SearchKey` 搜索号，`nil` 不改、指向空串清掉，被别人占用回 `IM_SEARCH_KEY_TAKEN`（需服务端 ≥ v1.30.0） |
| `ImportUsers(ctx, []UserInput) (*CountResult, error)` | 批量导入，1–100 个，任一项不合法整批拒绝；任一项搜索号被占用整批回滚 |
| `OnlineStatus(ctx, userIDs) (map[string]bool, error)` | 批量查询在线状态（1–100 个）。**Go map 无序**，不保留请求顺序；不存在、被封禁的为 `false` |
| `IssueToken(ctx, userID) (*Token, error)` | 签令牌，返回 `Token` 与 `ExpiresAt` |
| `SetUserStatus(ctx, userID, status) (*UserStatus, error)` | `0` 封禁、`1` 解封 |
| `Kick(ctx, userID) (*UserIDData, error)` | 踢下线，旧令牌全部作废 |
| `DeleteUser(ctx, userID) error` | 注销用户：立即执行、不可恢复，消息保留、user_id 不能复用（需服务端 ≥ v1.23.0） |
| `ExportUser(ctx, userID) (*UserExport, error)` | 导出资料、会话、黑名单、好友、好友分组、发出的好友申请与设备；**先导出再注销**（需服务端 ≥ v1.23.0） |
| `ExportMessages(ctx, userID, *CursorOptions) (*ExportMessagePage, error)` | 导出他发出的消息（`Limit` 默认 100），撤回的保留原文并带 `RecalledAt`、`RecalledBy` |
| `Block(ctx, userID, target) error` / `Unblock(ctx, userID, target) error` | 拉黑 / 解除（`userID` 拒收 `target` 的消息） |
| `Blocks(ctx, userID, *BlocksOptions) (*BlockPage, error)` | 黑名单列表（`Offset` 默认 0、`Limit` 默认 50），返回 `Items` 与 `HasMore` |
| `AddFriend(ctx, userID, target, *AddFriendOptions) (*FriendItem, error)` | 建立双向好友（不看加好友方式与黑名单，双方须已导入且未注销；`Remark` 设 `userID` 一侧备注）。需服务端 ≥ v1.24.0，下同 |
| `RemoveFriend(ctx, userID, target, *RemoveFriendOptions) error` | 解除好友，默认只删 `userID` 一侧，`Both: true` 双向都删 |
| `ImportFriends(ctx, []FriendPair) (*CountResult, error)` | 批量建立 1–100 对，任一不合法整批拒绝 |
| `Friends(ctx, userID, *CursorOptions) (*FriendPage, error)` | 好友列表（`Limit` 默认 200） |
| `ConversationSettings(ctx, userID, peerID) (*ConversationSettings, error)` | 按「用户 + 对方」查会话设置（对方 `@cs` 或 `@cs:<主体标识>` 即客服会话）；查不到回 `VALIDATION`（HTTP 404） |
| `SetConversationSettings(ctx, userID, peerID, ConversationSettingsInput) (*ConversationSettings, error)` | 置顶 / 免打扰：`Pinned`、`Muted`（`*bool`），至少一个 |
| `ClearConversation(ctx, userID, peerID) (*ConversationSettings, error)` | 清空该用户这一侧的聊天记录 |
| `DeleteConversation(ctx, userID, peerID) (*ConversationSettings, error)` | 删除会话（清空 + 移出列表 + 取消置顶，免打扰保留） |
| `SendMessage(ctx, from, to, msgType, content, clientMsgID) (*Message, error)` | 以某用户身份代发；图片请用外链 `url` 形式，语音、文件、视频不能代发 |
| `SendGroupMessage(ctx, from, groupID, msgType, content, clientMsgID, *SendGroupMessageOptions) (*Message, error)` | 以某用户身份发群消息（`from` 须在群里，不查禁言）；`At` 只对 text 有效，`"@all"` 为 @所有人。需服务端 ≥ v1.25.0 |
| `RecallMessage(ctx, messageID) (*Message, error)` | 撤回消息，不限时，返回撤回后的消息（`Type` 为 `recalled`）；不存在回 `VALIDATION`（HTTP 404） |
| `History(ctx, conversationID, *HistoryOptions) (*MessagePage, error)` | 查会话历史（审计）：`AfterSeq` / `BeforeSeq`（`*int64`）、`Limit` 默认 30 |
| `CreateGroup(ctx, ownerID, *CreateGroupOptions) (*CreateGroupResult, error)` | 建群：`GroupID`（可指定，大小写不敏感）、`Name`、`AvatarURL`、`Members`（≤50）；返回 `Group` 与 `Skipped`。群组方法需服务端 ≥ v1.25.0，下同 |
| `Group(ctx, groupID) (*Group, error)` | 群资料；已解散的照样返回（`Dismissed` 为 true） |
| `UpdateGroup(ctx, groupID, UpdateGroupInput) (*Group, error)` | 改 `Name` `AvatarURL` `Notice` `MuteAll` `InviteAdminOnly`，只改非 nil 的，至少一项 |
| `DismissGroup(ctx, groupID) error` | 解散群：全员退出，聊天记录保留 |
| `GroupMembers(ctx, groupID, *CursorOptions) (*GroupMemberPage, error)` | 成员列表，按进群先后（`Limit` 默认 50） |
| `AddGroupMembers(ctx, groupID, userIDs) (*AddGroupMembersResult, error)` | 拉人 1–50，返回 `Added` 与 `Skipped` |
| `RemoveGroupMember(ctx, groupID, userID) error` | 移出成员；群主不能移出（先转让） |
| `SetGroupMember(ctx, groupID, userID, SetGroupMemberInput) (*GroupMemberRole, error)` | 设 `Role`（0、1）或 `MuteMinutes`（0–43200，0 解除），至少一项 |
| `TransferGroup(ctx, groupID, userID) error` | 转让群主，原群主变成员 |
| `UserGroups(ctx, userID, *CursorOptions) (*GroupPage, error)` | 用户在的群（已退、已解散的不列），每项带他的 `Role`（`Limit` 默认 50） |
| `UpsertService(ctx, serviceID, name, *UpsertServiceOptions) (*ServiceRef, error)` | 建或改客服主体，返回 `ServiceID` 与 `UserID`（`@cs:<主体标识>`）；`Settings` 为 nil 不改、非 nil 整个替换。需服务端 ≥ v1.20.0，下同 |
| `SetServiceStatus(ctx, serviceID, status) (*ServiceStatus, error)` | 启停主体：1 启用、0 停用 |
| `ServiceSummary(ctx, serviceID) (*ServiceSummary, error)` | 主体资料、坐席数、在线坐席数与排队数 |
| `Services(ctx, *CursorOptions) (*ServicePage, error)` | 主体列表，对账用（`Limit` 默认 50）。需服务端 ≥ v1.21.0，下同 |
| `ServiceAgents(ctx, serviceID) ([]ServiceAgent, error)` | 在职坐席 |
| `ReplaceServiceAgents(ctx, serviceID, []AgentInput) (*ReplaceAgentsResult, error)` | 坐席整份替换，空切片是全部移除，返回 `Added` / `Updated` / `Removed` |
| `ServiceSessions(ctx, serviceID) ([]ServiceSession, error)` | 未结束的接待，最多 200 条 |
| `ImportServices(ctx, []ServiceInput) (*ImportServicesResult, error)` | 批量导入主体与坐席，最多 100 个主体、合计 500 个坐席 |
| `UpsertServiceAgent(ctx, serviceID, externalID, nickname, *UpsertServiceAgentOptions) (*AgentRef, error)` | 建或改坐席（你方员工）；`MaxConcurrent` 新建缺省 5 |
| `RemoveServiceAgent(ctx, serviceID, externalID) (*AgentRef, error)` | 移除坐席，本来就不在的也算成功（返回的 `AgentID` 为 0） |
| `IssueAgentToken(ctx, serviceID, externalID) (*Token, error)` | 签坐席令牌，交给嵌入的工作台页面。**签之前请自己确认该员工有权限** |

路径参数（`userID`、`target`、`groupID` 等）已自动按 PHP `rawurlencode` 的规则编码。

**错误码**：`*imserver.Error` 的 `Code` 在非业务错误时为 `NETWORK`（连接失败、超时，`HTTPStatus` 为 0，`errors.Unwrap` 取原错误）、`INTERNAL`（响应不是合法 JSON 响应包，带 HTTP 状态码）、`CALLBACK_INVALID`（回调验签失败）。业务错误码常见的有 `VALIDATION`、`IM_KEY_INVALID`、`IM_RATE_LIMITED`、`IM_USER_NOT_FOUND`、`IM_USER_DISABLED`、`IM_SEARCH_KEY_TAKEN`、`IM_BLOCKED`；客服主体另有 `CS_SERVICE_NOT_FOUND`、`CS_AGENT_NOT_FOUND`、`CS_SERVICE_DISABLED`（服务端 ≥ v1.21.0，之前是 `VALIDATION`）；群组另有 `IM_GROUP_NOT_FOUND`、`IM_NOT_GROUP_MEMBER`、`IM_GROUP_PERMISSION_DENIED`、`IM_GROUP_MUTED`、`IM_GROUP_FULL`。完整清单见 `spec/openapi.yaml`。

## 回调验签

必须用**原始请求体**验签，不要先解 JSON 再编码。时间戳须为数字且与当前相差不超过 300 秒（`imserver.WithWindow` 可改，`imserver.WithNow` 可注入当前时间做测试）。

`VerifyCallback` 通过后返回 `*CallbackEvent`：`Name`（`before_send` / `after_send` / `message_recalled` / `user_state` / `resolve_user` / `cs_session` / `report` / `friend_changed` / `group_changed`，不认识的事件也请回 `Ack()`）与 `Data`（`map[string]any`）。去重用的 `X-Im-Delivery-Id` 请自行从请求头取。

响应体用 `imserver.Allow()`、`imserver.Reject("原因")`、`imserver.Ack()` 生成（均返回 `[]byte`，与 PHP SDK 逐字节一致）。

### net/http

```go
http.HandleFunc("/im/callback", func(w http.ResponseWriter, r *http.Request) {
	raw, err := io.ReadAll(r.Body)
	if err != nil {
		http.Error(w, "", http.StatusBadRequest)
		return
	}
	ev, err := imserver.VerifyCallback(raw, r.Header.Get("X-Im-Timestamp"), r.Header.Get("X-Im-Signature"), os.Getenv("IM_CALLBACK_SECRET"))
	if err != nil {
		w.WriteHeader(http.StatusUnauthorized)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	switch ev.Name {
	case "before_send":
		if containsBannedWords(ev.Data) {
			w.Write(imserver.Reject("含违规内容"))
		} else {
			w.Write(imserver.Allow())
		}
	case "resolve_user":
		// 微信用户是哪个会员：按 openid / unionid 查绑定表，3 秒内回；不认识回空串，查询出错回 code 非 0
		uid := findMemberByWechat(ev.Data["appid"], ev.Data["openid"], ev.Data["unionid"])
		json.NewEncoder(w).Encode(map[string]any{"code": 0, "data": map[string]any{"user_id": uid}})
	default:
		// after_send：先按 X-Im-Delivery-Id 落库去重，再处理。只给自己的用户推离线：
		// to_source 为 app（旧版服务端没有该字段）、to 不以 @cs 开头、to_online 为 false、to_muted 不为 true
		w.Write(imserver.Ack())
	}
})
```

### Gin

```go
r.POST("/im/callback", func(c *gin.Context) {
	raw, _ := c.GetRawData()
	ev, err := imserver.VerifyCallback(raw, c.GetHeader("X-Im-Timestamp"), c.GetHeader("X-Im-Signature"), os.Getenv("IM_CALLBACK_SECRET"))
	if err != nil {
		c.Status(http.StatusUnauthorized)
		return
	}
	if ev.Name == "before_send" {
		c.Data(http.StatusOK, "application/json", imserver.Allow())
		return
	}
	// 其余事件：先按 c.GetHeader("X-Im-Delivery-Id") 落库去重，再处理
	c.Data(http.StatusOK, "application/json", imserver.Ack())
})
```

验签失败请回 401。请求头缺失时 `Header.Get` 返回空串，会按「时间戳缺失」拒绝。

## 迁移与常见问题

- **签令牌前先 `UpsertUser`**，否则 `IM_USER_NOT_FOUND`。登录时同步资料再签令牌即可。
- `avatarURL` 必须是 http(s) 绝对地址或空串，相对路径要先补全域名。
- `ExpiresAt` 是东八区的 `Y-m-d H:i:s` 字符串，原样透传给客户端，以它判断何时续签。
- 令牌每次签发都是新的，旧令牌到期前仍有效；要让旧令牌全部作废用 `Kick`。
- 从 PHP SDK 迁移：方法名首字母大写、首参加 `ctx`；PHP 的可选位置参数改成选项结构体指针（如 `upsertUser($id, $n, $a, 'k')` → `UpsertUser(ctx, id, n, a, &imserver.UpsertUserOptions{SearchKey: &k})`）；返回数组改成结构体，字段名由 snake_case 改为驼峰（`expires_at` → `ExpiresAt`）。
- `OnlineStatus` 返回 map，不像 PHP 那样按请求顺序；要保序请按自己的 `userIDs` 顺序取值。
- `ImException` 对应 `*imserver.Error`：`getErrorCode()` → `Code`，`getHttpStatus()` → `HTTPStatus`。
- 不做自动重试；需要时请按错误码自行重试（`NETWORK` 与 `IM_RATE_LIMITED` 可重试，写接口注意幂等）。

## 测试

```bash
cd go
go test ./...
```
