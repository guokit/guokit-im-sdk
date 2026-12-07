# GuokitIM · iOS 原生客户端 SDK

guokit IM 的 iOS 原生（Swift）客户端：替你处理令牌续期、断线对账补拉、本地消息缓存、失败重发与去重、图片、语音、文件与视频的上传、链接过期重拉，撤回与已读同步。
能力与 Flutter `guokit_im` 0.20.0 对齐，对外只暴露 Swift 自带的 `AsyncStream`，不绑定任何状态管理库。

- 本地缓存用 SQLite（每个用户一个库文件，在 `Application Support/guokit_im_<userId>.db`）。
- 需要 IM 服务端 ≥ v1.8.0；撤回、语音、对方已读、正在输入需要 ≥ v1.17.0；文件与视频需要 ≥ v1.19.0；消息搜索需要 ≥ v1.27.0；离线推送需要 ≥ v1.29.0；个人名片与通过名片加好友需要 ≥ v1.32.0。

## 要求

iOS 15+，Xcode 16+，用 Swift Package Manager 接入（不提供 CocoaPods）。

## 安装

Xcode：File → Add Package Dependencies，地址填 `https://github.com/guokit/guokit-im-sdk`，版本选 Up to Next Major 0.31.0，勾选 `GuokitIM`。

或在 `Package.swift` 里：

```swift
dependencies: [
    .package(url: "https://github.com/guokit/guokit-im-sdk", from: "0.31.0"),
],
targets: [
    .target(name: "YourApp", dependencies: [
        .product(name: "GuokitIM", package: "guokit-im-sdk"),
    ]),
]
```

## 上手

```swift
import GuokitIM

let im = GuokitIM(config: ImConfig(
    baseURL: URL(string: "https://im.example.com")!,
    // 向自家后端取令牌（后端用 API Key 调 IM 服务端「签令牌」接口）。客户端绝不持有 API Key。
    tokenProvider: {
        let json = try await myBackend.imToken()          // 后端透传 {"token", "expires_at"}
        if json["banned"] as? Bool == true { throw ImKickedOutError("账号已封禁") }
        return try ImToken.fromServer(json)
    }
))

try await im.login("u1001")              // 登录成功后（自家账号体系）调用

Task { for await m in im.newMessageStream { /* 新消息（含本人在其他设备发出的） */ } }
Task { for await m in im.messageUpdatedStream { /* 本设备消息状态变化、消息被撤回 */ } }
Task { for await list in im.conversationsChangedStream { /* 会话列表快照 */ } }
Task { for await n in im.totalUnreadStream { /* 角标 */ } }
Task { for await _ in im.kickedOutStream { /* 被封禁或踢下线：走登出 */ } }

let convs = try await im.conversations()
let msgs = try await im.messages(convs[0].id)     // 本地优先，缺的段自动从服务端补齐
// 往前翻 messages(id, before: msgs.first)，往后翻 messages(id, after: msgs.last)（返回空即已到最新，0.31.0 起）
let r = try await im.sendText(to: "u1002", text: "你好")   // 发送失败不抛，看 r.status / r.errorCode
try await im.markRead(convs[0].id)
try await im.logout()                    // 退出账号时调用；clearCache: true 会删本地库
// App 不再使用这个实例时（如销毁页面）：await im.dispose()
```

`login` 不等对账完成就返回；取令牌失败不抛，只报 `disconnected`（`tokenProvider` 抛 `ImKickedOutError` 走 `kickedOutStream`）。已登录同一用户时再调一次即重连。

## 事件流

`GuokitIM` 是 `actor`，事件流是 `nonisolated` 属性，每次访问返回一个新的 `AsyncStream`，多处订阅互不影响。**跨登录复用，`logout` 不关，只在 `dispose()` 时结束。**

| Swift | Flutter | 说明 |
|---|---|---|
| `newMessageStream` | `onNewMessage` | 新入库的消息：别人发来的，以及本人在其他设备发出的 |
| `messageUpdatedStream` | `onMessageUpdated` | 本设备消息状态变化、附件换新链接、消息变成已撤回 |
| `conversationsChangedStream` | `onConversationsChanged` | 会话快照（置顶在前，其余按最后消息时间倒序） |
| `totalUnreadStream` | `onTotalUnreadChanged` | 总未读（不计免打扰会话） |
| `connectionStream` | `onConnectionChanged` | 连接状态 |
| `kickedOutStream` | `onKickedOut` | 被封禁或踢下线 |
| `typingStream` | `onTyping` | 对方「正在输入」 |
| `sendProgressStream` | `onSendProgress` | 图片、语音、文件、视频上传进度 |
| `friendRequestStream` | `onFriendRequest` | 有人加我 |
| `friendsChangedStream` | `onFriendsChanged` | 好友快照 |
| `friendGroupsChangedStream` | `onFriendGroupsChanged` | 好友分组变了，重拉 `friendGroups()` |
| `groupChangedStream` | `onGroupChanged` | 群变动消息，本地会话的群信息已就地更新 |

同步取值：`await im.currentUserId` / `totalUnread` / `connectionState`。

## 发送

所有 `send*` 在终态（`sent` / `failed` / `rejected`）返回，本地「发送中」消息立即经 `messageUpdatedStream` 发出。**发送失败不抛**，看 `ImMessage.status` 与 `errorCode`（含义与 Flutter 相同，见 [Flutter README 的发送结果表](../flutter/README.md)）；只有未登录（`ImStateError`）、参数用错（`ImArgumentError`）这类编程错误会抛。

带文件的发送有路径版与 `Data` 版两种：

```swift
try await im.sendImage(to: "u1002", fileURL: url)                    // 路径版，边读边传
try await im.sendImage(to: "u1002", data: jpeg, filename: "a.jpg")   // Data 版
try await im.sendVoice(to: "u1002", fileURL: m4a, duration: 12.5)    // 时长单位：秒
try await im.sendFile(to: "u1002", fileURL: pdf, name: "报价.pdf")
try await im.sendVideo(to: "u1002", fileURL: mp4, duration: 30, width: 1280, height: 720, coverData: cover)
try await im.sendUserCard(to: "u1002", userId: "u1003")              // 个人名片：只能发自己或好友的
try await im.sendText(to: "", text: "大家好", groupId: "g1")         // 群消息：to 传空串
```

按路径发时，发送成功前不要删文件。撤回、语音、文件与视频的限制、站点开关（`features()`）、已读显示、客服、好友、群聊等用法与 Flutter 一致，见 [Flutter README 的「常见问题」](../flutter/README.md)，方法名一一对应（`sendImageBytes` 对应 `sendImage(to:data:)`，依此类推）。

## 离线推送

站点在「IM 设置」打开「内置离线推送」后（需服务端 ≥ v1.29.0），用户不在线时由 IM 服务端经阿里云移动推送发到手机，iOS 走 APNs，规则见接入文档 §5.20。SDK 不依赖阿里云 SDK：App 自己集成[阿里云推送 iOS SDK](https://help.aliyun.com/zh/mobile-push/)，拿到 deviceId 后交给 SDK。

```swift
// 阿里云推送初始化成功、拿到 deviceId 之后（具体取法见阿里云文档）
try await im.registerPushDevice(deviceId: deviceId, platform: "ios")

// 用户点击通知（UNUserNotificationCenterDelegate.didReceive）
let userInfo = response.notification.request.content.userInfo
if let p = ImPushPayload.tryParse(userInfo) {
    // p.conversationId / p.type / p.peer / p.groupId → 打开对应聊天页
} else {
    // 不是 IM 的通知，走你自己的逻辑
}
```

- 调一次 `registerPushDevice` 就够：登录前后都能调，SDK 记住设备号，每次登录连上后自动登记，`logout` 时自动解绑（断网没解绑掉的下次登记前补发）。`dispose()` 不解绑。
- 用户在 App 里关掉通知时调 `unregisterPushDevice()`。
- 工程配置照阿里云文档：Xcode 打开 Push Notifications 能力，在阿里云控制台上传 APNs 证书，并请求通知授权。
- 群推送不带角标，App 回前台时用 `totalUnread` 重设；单聊与客服推送带接收方总未读。

## 前后台

默认 App 切到后台断开长连接、回前台自动重连并对账，不用自己处理：连接还活着时服务端按在线算，不发离线推送，所以切后台即按离线推送。不想要的传 `ImConfig(disconnectInBackground: false)`，并在回前台时自己调一次 `login`。

## 错误类型

| 类型 | 说明 |
|---|---|
| `ImApiError` | 接口返回的错误，带 `code`、`message`、`httpStatus`，以及 `isTokenInvalid` / `isNetwork` / `isTemporary` |
| `ImKickedOutError` | 用户已封禁或已登出：在 `tokenProvider` 里抛它，SDK 发 `kickedOutStream` 并停止重连 |
| `ImArgumentError` | 参数用错（时长越界、`platform` 不合法等） |
| `ImStateError` | 状态不对（未登录就调接口等） |

## 与 Flutter 的差异

能力与行为一致，只有命名与 Swift 惯例上的差异：

- `onXxx` 改为 `xxxStream`（`AsyncStream`）
- 按字节发送的 `sendXxxBytes` 改为 `Data` 重载（`sendImage(to:data:)`）
- 时长用秒（`TimeInterval`）
- 方法基本都是 `async throws`，调用写 `try await`；`friends()`、`friend(_:)` 是同步 `throws`，但 `GuokitIM` 是 actor，外部调用照样要 `await`
- 模型是 `Sendable` 的 `struct`，加 `Equatable`

## 示例 App

[ios/Example](Example/README.md)：SwiftUI，演示登录、会话列表、单聊、撤回、失败重发、已读与连接状态。

## 集成测试

默认 `swift test` 只跑单元测试；连一台真的 IM 服务跑端到端，设置环境变量（令牌由接入方后端签发，不要提交进仓库）：

```bash
GUOKIT_IM_E2E_BASE=http://127.0.0.1:8080 \
GUOKIT_IM_E2E_USER_A=u1 GUOKIT_IM_E2E_TOKEN_A=<令牌A> \
GUOKIT_IM_E2E_USER_B=u2 GUOKIT_IM_E2E_TOKEN_B=<令牌B> \
swift test --filter IntegrationTests
```

没设 `GUOKIT_IM_E2E_BASE` 时整组跳过。撤回、对方已读两项看站点「IM 设置」，没开时对应断言跳过。
