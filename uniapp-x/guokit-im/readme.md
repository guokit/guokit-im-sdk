# guokit IM · uni-app x 插件

guokit IM 的 uni-app x 客户端插件，一套代码跑在四个平台。令牌续期、断线对账补拉、本地消息缓存、失败重发与去重、附件上传与链接续期、撤回与已读同步都已包好；界面由你自己写。

| 平台 | 底层 |
|---|---|
| Android | 原生 SDK `io.github.guokit:guokit-im` 0.31.0 |
| iOS | 原生 SDK `GuokitIM` 0.31.0 |
| Web | JS SDK `@guokit-dev/im` |
| 微信小程序 | JS SDK `@guokit-dev/im` |

接口照 JS SDK `@guokit-dev/im`：类名、方法名、参数、模型字段一致，用过 JS SDK 的代码基本能直接搬过来，差异见下文「与 JS SDK 的差异」。

- 需要 IM 服务端 ≥ v1.8.0；撤回、语音、对方已读、正在输入需要 ≥ v1.17.0；文件与视频需要 ≥ v1.19.0；消息搜索需要 ≥ v1.27.0；离线推送需要 ≥ v1.29.0。
- 只支持 uni-app x。老版 uni-app（Vue2 / Vue3，非 x）继续用 [JS SDK](https://github.com/guokit/guokit-im-sdk/blob/main/js/README.md)。鸿蒙暂不支持。

## 要求

- HBuilderX ≥ 5.0
- Android minSdk 24（Android 7.0）；iOS 15
- **App 端要打自定义基座**：插件带了原生依赖（Android 的 Maven 包、iOS 的 CocoaPods 包），标准基座跑不起来。在 HBuilderX「运行 → 运行到手机或模拟器 → 制作自定义调试基座」打一次，之后运行时选「使用自定义基座」。**升级插件后要重打一次**：插件的原生代码与依赖是打进基座的，本机编译拿不到 Maven / CocoaPods 依赖
- 基座按代码里用到的 API 裁剪模块：打基座前代码里没用到的模块（如 `uni.request` 所在的 uni-network）不会打进去，之后再用就报「模块不存在，请重新打自定义基座」
- Mac 上本机运行 iOS（不走云打包）要装 CocoaPods：`brew install cocoapods`

## 安装

在插件市场点「下载插件并导入 HBuilderX」，插件进到工程的 `uni_modules/guokit-im/`。也可以从 [GitHub 仓库](https://github.com/guokit/guokit-im-sdk/tree/main/uniapp-x/guokit-im) 把整个 `guokit-im` 目录拷进 `uni_modules/`。

业务代码从 `js_sdk/index.uts` 引入，**不是**插件根路径：

```ts
import { GuokitIm, ImMessage, ImToken } from '@/uni_modules/guokit-im/js_sdk/index.uts'
```

## 上手

```ts
import {
	GuokitIm, ImConversation, ImGroupTarget, ImMessage, ImSendTextOptions, ImToken,
} from '@/uni_modules/guokit-im/js_sdk/index.uts'

// 向自家后端取令牌（后端用 API Key 调 IM 服务端「签令牌」接口，把 data 原样返回）。客户端绝不持有 API Key。
function fetchImToken() : Promise<ImToken> {
	return new Promise<ImToken>((resolve, reject) => {
		uni.request<ImToken>({
			url: 'https://api.example.com/im/token',
			success: (res) => {
				if (res.statusCode == 200 && res.data != null) resolve(res.data!)
				else reject(new Error('取令牌失败'))
			},
			fail: (e) => { reject(new Error(e.errMsg)) },
		})
	})
}

export const im = new GuokitIm({
	baseUrl: 'https://im.example.com',
	tokenProvider: () : Promise<ImToken> => fetchImToken(),
})

// 事件先订阅、后登录。返回值是取消函数
const off = im.onNewMessage((m : ImMessage) => {
	if (m.type == 'text') console.log(m.from, m.content.getString('text'))
})
im.onConversations((list : ImConversation[]) => { /* 会话列表快照 */ })
im.onTotalUnread((n : number) => { /* 角标 */ })
im.onKickedOut(() => { /* 被封禁或踢下线：走登出 */ })

await im.login('u1001')                              // 自家账号登录成功后调用

const convs = await im.conversations()
const msgs = await im.messages(convs[0].id)          // 本地优先，缺的段自动从服务端补齐
const r = await im.sendText('u1002', '你好')          // 发送失败不抛，看 r.status / r.errorCode
await im.sendText({ groupId: 'g1' } as ImGroupTarget, '@所有人', { at: ['@all'] } as ImSendTextOptions)
await im.markRead(convs[0].id)
await im.logout()                                    // 退出账号时调用；logout({ clearCache: true }) 会删本地缓存
```

- 一个 `GuokitIm` 实例对应一个 App 内的 IM 会话，**放在 App 级**（如上面那样从一个模块导出），不要每个页面各建一个。页面卸载不会自动 `dispose()`，App 不再用这个实例时自己调 `await im.dispose()`。
- `login` 不等对账完成就返回；取令牌失败不抛，只把连接状态报成 `disconnected`（`tokenProvider` 抛 `ImKickedOutError` 走 `onKickedOut`）。
- 消息的 `content` 是 `UTSJSONObject`，按类型取字段：文字 `getString('text')`，图片 `getString('url')`、`getNumber('width')` 等，字段名同 JS SDK。

## 事件

12 个 `onXxx(fn)`，各自返回取消函数：

| 方法 | 回调参数 |
|---|---|
| `onNewMessage` | `ImMessage`（含本人在其他设备发出的） |
| `onMessageUpdated` | `ImMessage`（本设备消息状态变化、被撤回） |
| `onConversations` | `ImConversation[]` |
| `onTotalUnread` | `number` |
| `onConnection` | `'connecting' \| 'connected' \| 'disconnected'` |
| `onKickedOut` | 无 |
| `onTyping` | `ImTyping` |
| `onSendProgress` | `ImSendProgress` |
| `onFriendRequest` | `ImFriendRequest` |
| `onFriendsChanged` | `ImFriend[]` |
| `onFriendGroupsChanged` | 无 |
| `onGroupChanged` | `ImGroupChange` |

## 发送附件

附件统一传 `ImFile { path, name? }`，`path` 就是 `uni.chooseImage`、`uni.chooseVideo`、录音管理器等给的临时路径：

```ts
uni.chooseImage({
	count: 1,
	success: (res) => {
		im.sendImage('u1002', { path: res.tempFilePaths[0] } as ImFile)
	},
})
await im.sendVoice('u1002', { path: voicePath } as ImFile, { durationMs: 3200 } as ImSendVoiceOptions)
await im.sendVideo('u1002', { path: videoPath } as ImFile, { durationMs: 30000, width: 1280, height: 720, cover: { path: coverPath } as ImFile } as ImSendVideoOptions)
const url = await im.imageUrl(m)                     // 收到的图片取可用地址（过期自动重拉）
```

发送成功前不要删临时文件。撤回、语音、文件与视频的限制、站点开关（`features()`）、已读显示、客服、好友、群聊等用法与 JS SDK 一致，见 [JS SDK README](https://github.com/guokit/guokit-im-sdk/blob/main/js/README.md)。

## 个人名片

需要 IM 服务端 v1.32.0 及以上。只能发自己或自己好友的名片，客服会话不支持：

```ts
await im.sendUserCard('u1002', 'u1003')                         // 把 u1003 的名片发给 u1002；群里传 { groupId } as ImGroupTarget
const card = userCardOf(m)                                       // 不是名片为 null；昵称、头像是发送那一刻的快照
if (card != null && m.id != null) {
	await im.addFriend(card.userId, '', { cardMessageId: m.id } as ImAddFriendOptions)  // 对方的申请里显示推荐人
}
await im.setFriendAddByCard(false)                               // 不允许别人通过名片加我；当前值看 features().addByCard
```

收到的好友申请 `ImFriendRequest` 多了 `source`（空串或 `card`）与 `referrer`（`{ userId, nickname }`，没有为 null），可显示成「通过 张三 的名片」。

## 与 JS SDK 的差异

| 项 | JS SDK | 本插件 |
|---|---|---|
| 事件 | `on('newMessage', fn)` | `onNewMessage(fn)` 等 12 个方法 |
| 同步读 | `conversations()`、`conversationWith()`、`conversationWithGroup()`、`pendingTo()`、`pendingToGroup()`、`friends()`、`friend()` 同步返回 | 全部返回 `Promise`（原生两端都是异步），`logout()`、`dispose()` 也是 |
| 同步抛错 | 未登录、参数错同步抛 | 统一变成 Promise reject |
| 仍是同步的 | — | `currentUserId`、`totalUnread`、`connectionState` 三个属性，`foreground()` |
| 附件 | `File` / `Blob` / 临时路径 | 统一 `ImFile { path, name? }` |
| `sendImage` 的宽高 | 有效 | App 端忽略（原生 SDK 自己读） |
| `cache: false` | 只用内存 | 同左（App 端用原生内存存储） |
| `foreground()` | 小程序 / App 前后台不灵时手动调 | App 端空操作（原生 SDK 自己监听前后台），Web / 小程序同 JS SDK |
| 离线推送 | 不支持 | App 端支持，见下节；Web / 小程序调用 reject |
| 推送参数解析 | — | `parsePushPayload(extras)` |

错误类与 JS SDK 一致：`ImApiError`（`code`、`message`、`httpStatus`，及 `isTokenInvalid` / `isNetwork` / `isTemporary`）与 `ImKickedOutError`；其余（未登录、参数错、本地存储出错）是普通 `Error`。工具函数 `csServiceId`、`csUserId`、`messageCard`、`userCardOf`、`reportReasons` 同 JS SDK。

## 离线推送（App 端）

站点在「IM 设置」打开「内置离线推送」后（需服务端 ≥ v1.29.0），用户不在线时由 IM 服务端经阿里云移动推送发到手机（Android 走各厂商通道，iOS 走 APNs），规则见接入文档 §5.20。插件不带推送 SDK：App 自己接阿里云推送，拿到 deviceId 后交给插件。

```ts
// 推送初始化成功、拿到 deviceId 之后
await im.registerPushDevice(deviceId, uni.getSystemInfoSync().platform == 'ios' ? 'ios' : 'android', appVersion)

// 用户点击通知时，在推送插件的回调里
const p = parsePushPayload(extras)                   // 对象、JSON 字符串、带 extras 的整条消息都接
if (p != null) {
	// p.conversationId / p.type / p.peer / p.groupId → 打开对应聊天页
}
```

- 调一次 `registerPushDevice` 就够：登录前后都能调，每次登录连上后自动登记，`logout` 时自动解绑。用户在 App 里关掉通知时调 `unregisterPushDevice()`。
- 默认 App 切到后台断开长连接、回前台自动重连并对账（连接还在时服务端按在线算、不推）。
- Android 要建 id 为 `push_default` 的通知通道、Android 13+ 申请通知权限；各厂商的消息分类申请见接入文档 §5.20。

## Android：okhttp 会升到 4.12

原生 SDK 依赖 okhttp 4.12，uni-app x 运行时自带的是 okhttp 3.12。打自定义基座时 Gradle 按同坐标取高版本，**整个 App 的 okhttp 会升到 4.12**。工程里如果还有别的原生插件直接用 okhttp 3 的接口，打完基座后把那些功能（网络请求、上传下载）点一遍。

## 示例工程

仓库的 [`uniapp-x/example`](https://github.com/guokit/guokit-im-sdk/tree/main/uniapp-x/example) 是一个端到端自检页：同一页面里两个实例互发，逐条打印登录、实时收发、已读回执、历史、图片、建群群发、撤回、好友、踢下线、重建实例、登出的结果。跑法：

1. 本机起 IM 服务端，后台「IM → 应用」建一个应用拿 API Key。
2. `cd uniapp-x/example && GUOKIT_IM_API_KEY=<Key> node dev-token-server.mjs`（代替你的后端签令牌，只用于本机联调）。
3. HBuilderX 打开 `example` 运行到浏览器、iOS 模拟器、微信开发者工具或 Android（自定义基座）。Web 端要在后台「IM 设置 → 允许的网页来源」里加上运行地址的 Origin；Android 模拟器先 `adb reverse tcp:8080 tcp:8080` 与 `adb reverse tcp:8097 tcp:8097`。

## 许可

MIT。源码：<https://github.com/guokit/guokit-im-sdk>
