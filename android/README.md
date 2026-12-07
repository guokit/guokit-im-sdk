# GuokitIM · Android 原生客户端 SDK

guokit IM 的 Android 原生（Kotlin）客户端：替你处理令牌续期、断线对账补拉、本地消息缓存、失败重发与去重、图片、语音、文件与视频的上传、链接过期重拉，撤回与已读同步。
能力与 Flutter `guokit_im` 0.20.0、iOS `GuokitIM` 对齐，对外只暴露 Kotlin 协程自带的 `suspend` 与 `SharedFlow`，不绑定任何状态管理库。

- 本地缓存用 SQLite（每个用户一个库文件，在 `context.getDatabasePath("guokit_im_<userId>.db")`）。
- 需要 IM 服务端 ≥ v1.8.0；撤回、语音、对方已读、正在输入需要 ≥ v1.17.0；文件与视频需要 ≥ v1.19.0；消息搜索需要 ≥ v1.27.0；离线推送需要 ≥ v1.29.0；个人名片与通过名片加好友需要 ≥ v1.32.0。

## 要求

minSdk 24（Android 7.0），JDK 17，只支持 Kotlin（不提供面向 Java 的封装，接口都是 `suspend` 与 `Flow`）。

## 安装

发在 Maven Central，`settings.gradle.kts` 或根 `build.gradle.kts` 里要有 `mavenCentral()`：

```kotlin
// settings.gradle.kts
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

// app/build.gradle.kts
dependencies {
    implementation("io.github.guokit:guokit-im:0.31.0")
}
```

SDK 已声明 `INTERNET` 权限，不用再加。它依赖 `kotlinx-coroutines-android`、`okhttp`（`ImConfig.httpClient` 要传的类型）与 `centrifuge-java`（长连接）。

## 上手

```kotlin
import io.github.guokit.im.*

val im = GuokitIM(ImConfig(
    context = applicationContext,
    baseUrl = "https://im.example.com",
    // 向自家后端取令牌（后端用 API Key 调 IM 服务端「签令牌」接口）。客户端绝不持有 API Key。
    tokenProvider = {
        val json = myBackend.imToken()                       // 后端透传 {"token", "expires_at"}，转成 Map<String, Any?>
        if (json["banned"] == true) throw ImKickedOutError("账号已封禁")
        ImToken.fromServer(json)
    },
))

// 事件流先订阅、后登录。SharedFlow 不回放历史，晚订阅会漏掉登录期间的第一批事件
lifecycleScope.launch { im.newMessageFlow.collect { m -> /* 新消息（含本人在其他设备发出的） */ } }
lifecycleScope.launch { im.messageUpdatedFlow.collect { m -> /* 本设备消息状态变化、消息被撤回 */ } }
lifecycleScope.launch { im.conversationsChangedFlow.collect { list -> /* 会话列表快照 */ } }
lifecycleScope.launch { im.totalUnreadFlow.collect { n -> /* 角标 */ } }
lifecycleScope.launch { im.kickedOutFlow.collect { /* 被封禁或踢下线：走登出 */ } }

im.login("u1001")                         // 登录成功后（自家账号体系）调用

val convs = im.conversations()
val msgs = im.messages(convs[0].id)       // 本地优先，缺的段自动从服务端补齐
// 往前翻 messages(id, before = msgs.first())，往后翻 messages(id, after = msgs.last())（返回空即已到最新，0.31.0 起）
val r = im.sendText("u1002", "你好")       // 发送失败不抛，看 r.status / r.errorCode
im.markRead(convs[0].id)
im.logout()                               // 退出账号时调用；logout(clearCache = true) 会删本地库
// App 不再使用这个实例时调 im.dispose()。在 ViewModel.onCleared 里调要用 MainScope().launch（viewModelScope 那时已取消），见示例 AppModel.kt
```

`login` 不等对账完成就返回；取令牌失败不抛，只报 `DISCONNECTED`（`tokenProvider` 抛 `ImKickedOutError` 走 `kickedOutFlow`）。已登录同一用户时再调一次即重连。`GuokitIM` 的 `suspend` 方法可在任意线程调用，内部自己切调度器。

一个 `GuokitIM` 实例对应一个 App 内的 IM 会话，放在 `ViewModel` 或 `Application` 里持有，不要随 Activity 转屏重建。完整写法看示例 App 的 `AppModel.kt`。

## 事件流

`GuokitIM` 的事件都是 `SharedFlow`，多处收集互不影响，**不回放历史**；跨登录复用，`logout` 不停，`dispose()` 之后不再发（但流本身不会结束，收集方随自己的作用域取消）。缓冲无界：发事件从不等收集方、也不丢，收集方处理得慢时积压的事件会占内存，收集里别做耗时操作。

收集方要在登录之前就开始收集；用 `launch(start = CoroutineStart.UNDISPATCHED)` 可保证 `launch` 返回时已登记（示例 App 就是这么写的）。

| Kotlin | Flutter | 说明 |
|---|---|---|
| `newMessageFlow` | `onNewMessage` | 新入库的消息：别人发来的，以及本人在其他设备发出的 |
| `messageUpdatedFlow` | `onMessageUpdated` | 本设备消息状态变化、附件换新链接、消息变成已撤回 |
| `conversationsChangedFlow` | `onConversationsChanged` | 会话快照（置顶在前，其余按最后消息时间倒序） |
| `totalUnreadFlow` | `onTotalUnreadChanged` | 总未读（不计免打扰会话） |
| `connectionFlow` | `onConnectionChanged` | 连接状态（`ImConnectionState`：`CONNECTING` / `CONNECTED` / `DISCONNECTED`） |
| `kickedOutFlow` | `onKickedOut` | 被封禁或踢下线 |
| `typingFlow` | `onTyping` | 对方「正在输入」 |
| `sendProgressFlow` | `onSendProgress` | 图片、语音、文件、视频上传进度 |
| `friendRequestFlow` | `onFriendRequest` | 有人加我 |
| `friendsChangedFlow` | `onFriendsChanged` | 好友快照 |
| `friendGroupsChangedFlow` | `onFriendGroupsChanged` | 好友分组变了，重拉 `friendGroups()` |
| `groupChangedFlow` | `onGroupChanged` | 群变动消息，本地会话的群信息已就地更新 |

同步取值：`im.currentUserId` / `im.totalUnread` / `im.connectionState`。

## 发送

所有 `send*` 在终态（`SENT` / `FAILED` / `REJECTED`）返回，本地「发送中」消息立即经 `messageUpdatedFlow` 发出。**发送失败不抛**，看 `ImMessage.status` 与 `errorCode`（含义与 Flutter 相同，见 [Flutter README 的发送结果表](../flutter/README.md)）；只有未登录（`ImStateError`）、参数用错（`ImArgumentError`）这类编程错误会抛。

带文件的发送有 `File` 版与 `ByteArray` 版两种：

```kotlin
im.sendImage("u1002", file)                                       // File 版，边读边传
im.sendImage("u1002", jpegBytes, filename = "a.jpg")              // ByteArray 版
im.sendVoice("u1002", m4aFile, duration = 12.5)                   // 时长单位：秒（Double）
im.sendFile("u1002", pdfFile, name = "报价.pdf")
im.sendVideo("u1002", mp4File, duration = 30.0, width = 1280, height = 720, coverBytes = cover)
im.sendUserCard("u1002", "u1003")                                 // 个人名片：只能发自己或好友的
im.sendText("", "大家好", groupId = "g1")                          // 群消息：to 传空串
```

按 `File` 发时，发送成功前不要删文件。撤回、语音、文件与视频的限制、站点开关（`features()`）、已读显示、客服、好友、群聊等用法与 Flutter 一致，见 [Flutter README 的「常见问题」](../flutter/README.md)，方法名一一对应（`sendImageBytes` 对应 `sendImage(to, bytes, filename)`，依此类推）。

## 离线推送

站点在「IM 设置」打开「内置离线推送」后（需服务端 ≥ v1.29.0），用户不在线时由 IM 服务端经阿里云移动推送发到手机，Android 经各手机厂商通道下发，规则见接入文档 §5.20。SDK 不依赖阿里云 SDK：App 自己集成[阿里云推送 Android SDK](https://help.aliyun.com/zh/mobile-push/)，拿到 deviceId 后交给 SDK。

```kotlin
// 阿里云推送初始化成功、拿到 deviceId 之后（CloudPushService.getDeviceId()，具体取法见阿里云文档）
im.registerPushDevice(deviceId = deviceId, platform = "android", appVersion = BuildConfig.VERSION_NAME)

// 用户点击通知时，在阿里云推送给你的回调里（onNotificationOpened 一类，拿到的是 extraMap 或 JSON 字符串）
val p = ImPushPayload.tryParse(extraMap)      // Map<String, String>、JSON 字符串、JSONObject 都接
if (p != null) {
    // p.conversationId / p.type / p.peer / p.groupId → 打开对应聊天页
} else {
    // 不是 IM 的通知，走你自己的逻辑
}
```

- 调一次 `registerPushDevice` 就够：登录前后都能调，SDK 记住设备号，每次登录连上后自动登记，`logout` 时自动解绑（断网没解绑掉的下次登记前补发，记录存在 `context.filesDir/guokit_im_push_pending.json`）。`dispose()` 不解绑。`appVersion` 可省略。
- 用户在 App 里关掉通知时调 `unregisterPushDevice()`。
- App 侧要做：建一个 id 为 `push_default` 的通知通道（IM 通知走这个通道）；Android 13+ 申请 `POST_NOTIFICATIONS` 运行时权限；OPPO、vivo、华为的即时通讯类消息分类与小米的通知类别要在各厂商后台单独申请，见接入文档 §5.20。
- 群推送不带角标，App 回前台时用 `totalUnread` 重设；单聊与客服推送带接收方总未读。

## 前后台

默认 App 切到后台断开长连接、回前台自动重连并对账，不用自己处理：SDK 登录后用 `Application.registerActivityLifecycleCallbacks` 监听 Activity 的 start / stop，全部 stop 即算进后台（转屏重建不算）。连接还活着时服务端按在线算，不发离线推送，所以切后台即按离线推送。不想要的传 `ImConfig(..., disconnectInBackground = false)`，SDK 就不再监听前后台，回前台时自己调一次 `login`。

## 错误类型

| 类型 | 说明 |
|---|---|
| `ImApiError` | 接口返回的错误，带 `code`、`message`、`httpStatus`，以及 `isTokenInvalid` / `isNetwork` / `isTemporary` |
| `ImKickedOutError` | 用户已封禁或已登出：在 `tokenProvider` 里抛它，SDK 发 `kickedOutFlow` 并停止重连 |
| `ImArgumentError` | 参数用错（时长越界、`platform` 不合法等） |
| `ImStateError` | 状态不对（未登录就调接口等） |

协程被取消时照常抛 `CancellationException`，catch 宽异常时记得原样重抛（示例 App 里有写法）。

## 混淆

SDK 自带 consumer 规则（`consumer-rules.pro`），接入方**不用**加任何 `-keep`：SDK 没有靠反射访问的类。长连接用的 `centrifuge-java` 在 jar 里自带 `META-INF/proguard/centrifuge-java.pro`（保住 protobuf-lite 生成类的字段），R8 会自动读取，同样不用管。示例 App 的 `:example:assembleRelease` 就是开着 R8 出的包。

## 与 Flutter / iOS 的差异

能力与行为一致，只有命名与 Kotlin 惯例上的差异：

- `onXxx`（Flutter 的 `Stream`）、`xxxStream`（iOS 的 `AsyncStream`）改为 `xxxFlow`（`SharedFlow`）
- 方法都是 `suspend`（iOS 的 `async throws`），在协程里调用；`friends()`、`friend(userId)` 是普通同步函数
- 按字节发送的 `sendXxxBytes`（Flutter）、`Data` 重载（iOS）改为 `ByteArray` 重载；按路径发改为 `File` 重载
- 时长用秒，类型 `Double`（与 iOS 一致）
- 时间是 `java.util.Date`，整数 id、seq、计数是 `Long`
- 创建 `ImConfig` 要传 `Context`（默认库路径、前后台监听、推送记录要用），内部只留 `applicationContext`
- 模型是 `data class`，要改字段用 `copy()`
- 事件流缓冲无界，且 `dispose()` 后不会结束（iOS 的 `AsyncStream` 会结束），收集方随自己的作用域取消

## 与 protobuf 的冲突

长连接依赖 `centrifuge-java`，它传递依赖精简版 `com.google.protobuf:protobuf-javalite`（当前 `3.25.5`，用 `./gradlew :guokit-im:dependencies --configuration releaseRuntimeClasspath` 核实过）。接入方工程里如果已经有完整版 `com.google.protobuf:protobuf-java`（比如自家的 protobuf 代码或某个第三方库带进来的），两者含有同名的 `com.google.protobuf.*` 类，构建时会报 `Duplicate class com.google.protobuf...`。

两个库只能留一个，推荐去掉 SDK 带来的 javalite、统一用你工程里已有的完整版：

```kotlin
dependencies {
    implementation("io.github.guokit:guokit-im:0.31.0") {
        exclude(group = "com.google.protobuf", module = "protobuf-javalite")
    }
    implementation("com.google.protobuf:protobuf-java:3.25.5")   // 你工程里已有的，版本不低于 3.25.5
}
```

注意：

- 完整版 `protobuf-java` 里包含精简版的 `GeneratedMessageLite` 等类，`centrifuge-java` 的生成代码能直接用，但**版本不能低于 3.25.5**（生成代码要求运行时不低于生成它的版本）。
- 反过来（自家代码改用 javalite）也行：去掉你工程里的完整版，让它只留 SDK 带来的 `protobuf-javalite`。自家 protobuf 代码若用了 `descriptor`、`reflection` 等只有完整版才有的接口，就走不通，用上面的 exclude 办法。
- 工程里统一用 Gradle 平台或约束管理版本时，也可以在 `configurations.all { exclude(group = "com.google.protobuf", module = "protobuf-javalite") }` 里全局排除。
- 这是依赖层面的说明，SDK 本身不改。

## 示例 App

[android/example](example)：Jetpack Compose，演示登录、会话列表、单聊（文字、选图发送）、撤回、失败重发、已读与连接状态。

1. Android Studio 打开 `android/`（整个 Gradle 工程，JDK 17），运行配置选 `example`；它以 `project(":guokit-im")` 依赖 SDK，改了 `guokit-im/src` 重新运行就生效。命令行：`cd android && ./gradlew :example:installDebug`。
2. 登录页填三项：IM 服务地址、用户号、IM 令牌（由接入方后端调「签令牌」接口得到，直接粘贴）。模拟器连本机的 IM 服务填 `http://10.0.2.2:8080`（`10.0.2.2` 是模拟器访问宿主机的地址，示例已放行这个地址与 `127.0.0.1` 的明文 http）；用 `adb reverse tcp:8080 tcp:8080` 把端口转过去后，也可以填 `http://127.0.0.1:8080`。真机请连 https 的测试服。
3. 也可以用启动参数预填并自动登录：`adb shell am start -n io.github.guokit.im.example/.MainActivity --es IM_BASE http://10.0.2.2:8080 --es IM_USER u1 --es IM_TOKEN <令牌> --ez IM_AUTOLOGIN true`。

## 单元测试

```bash
cd android && ./gradlew :guokit-im:testDebugUnitTest
```

单元测试用 Robolectric，不需要模拟器或真机。
