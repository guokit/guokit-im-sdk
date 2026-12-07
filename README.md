# guokit IM 接入套件

guokit IM（果壳软件）是可私有部署的即时通讯服务。本仓库是它的**公开接入资料**：SDK、接口文档、OpenAPI 规范、给 AI 编码助手用的接入说明（`llms.txt` 与 Agent Skill）。

需要 IM 服务端 **≥ v1.8.0**。其中机器人与网页客服需 ≥ v1.12.0，工单进展与留言需 ≥ v1.13.0，微信渠道需 ≥ v1.14.0（关注与菜单自动回复 ≥ v1.15.0，识别微信用户是哪个会员 `resolve_user` ≥ v1.16.0），撤回、语音、对方已读、正在输入需 ≥ v1.17.0，文件与视频需 ≥ v1.19.0，客服主体（每家门店一个客服）需 ≥ v1.20.0，其中同事接管、对账接口、坐席消息审核、接待变化回调需 ≥ v1.21.0，内置离线推送需 ≥ v1.29.0。

| 内容 | 位置 |
|---|---|
| Flutter 客户端 SDK `guokit_im`（iOS / Android 本地缓存，Web 内存缓存） | [flutter/](flutter/README.md) |
| Flutter UI 组件 `guokit_im_ui`（会话列表、聊天页、输入框、通讯录、群资料、消息搜索、客服会话，可换皮）与演示 | [flutter_ui/](flutter_ui/README.md)、[demo/](demo/README.md) |
| iOS 原生客户端 SDK `GuokitIM`（Swift，SPM，iOS 15+） | [ios/](ios/README.md) |
| Android 原生客户端 SDK `guokit-im`（Kotlin，Maven Central，minSdk 24） | [android/](android/README.md) |
| JS 客户端 SDK `@guokit-dev/im`（浏览器、uni-app、微信小程序） | [js/](js/README.md) |
| React UI 组件 `@guokit-dev/im-react`（整页会话与聊天、通讯录、资料卡、群资料、隐私、消息搜索与客服会话，宽屏分栏、窄屏单栏，CSS 变量换皮）与演示 | [react/](react/README.md)、[demo/web](demo/web) |
| uni-app x 插件 `guokit-im`（App 调原生 SDK，Web 与微信小程序调 JS SDK） | [uniapp-x/](uniapp-x/guokit-im/readme.md) |
| PHP 服务端 SDK `guokit/im`（PHP ≥ 8.0） | [php/](php/README.md) |
| Go 服务端 SDK `github.com/guokit/guokit-im-sdk/go`（Go ≥ 1.21，零依赖） | [go/](go/README.md) |
| Node 服务端 SDK `@guokit-dev/im-server`（Node ≥ 18，TypeScript，零依赖） | [node/](node/README.md) |
| Java 服务端 SDK `com.guokit:im-server`（Java ≥ 11） | [java/](java/README.md) |
| 接入文档（人读） | <https://im.guokit.com/docs/> |
| OpenAPI 3.1 规范（可导入 Postman / Apifox） | <https://im.guokit.com/openapi.yaml> |
| AI 接入说明 | [llms.txt](llms.txt)、全文 <https://im.guokit.com/llms-full.txt>、[skills/guokit-im](skills/guokit-im/SKILL.md) |

## SDK

八个 SDK、uni-app x 插件与 Flutter、React UI 组件共用仓库版本号，当前 `v0.32.0`（变更见 [CHANGELOG.md](CHANGELOG.md)）；哪个包没改动就不重发。Flutter 发 pub.dev（SDK `guokit_im`、UI 组件 `guokit_im_ui`），iOS 原生 SDK 走 Swift Package Manager（推 tag 即发布），Android 原生 SDK 发 Maven Central（`io.github.guokit:guokit-im`），JS 发 npm（SDK `@guokit-dev/im`、React UI 组件 `@guokit-dev/im-react`），PHP 发 Packagist（`guokit/im`），Go 走 Go 模块代理（推 `go/vX.Y.Z` tag 即发布），Node 服务端 SDK 发 npm（`@guokit-dev/im-server`），Java 服务端 SDK 发 Maven Central（`com.guokit:im-server`），uni-app x 插件在 DCloud 插件市场（`guokit-im`，免费）；HBuilderX 与不用 npm 的工程从 [Releases](https://github.com/guokit/guokit-im-sdk/releases) 取 JS 单文件：

```yaml
# Flutter：pubspec.yaml
dependencies:
  guokit_im: ^0.30.0
  guokit_im_ui: ^0.30.0   # 可选：现成的会话列表、聊天页、通讯录、群资料、搜索与客服
```

```swift
// iOS 原生：Package.swift
.package(url: "https://github.com/guokit/guokit-im-sdk", from: "0.31.0")   // product: GuokitIM
```

```kotlin
// Android 原生：app/build.gradle.kts
implementation("io.github.guokit:guokit-im:0.31.0")
```

```bash
# PHP
composer require guokit/im
# Go
go get github.com/guokit/guokit-im-sdk/go@v0.32.0
# Node
npm i @guokit-dev/im-server
```

```kotlin
// Java：build.gradle.kts（Maven 同坐标）
implementation("com.guokit:im-server:0.32.0")
```

```php
$im = new Guokit\Im\Client('https://im.example.com', getenv('IM_API_KEY'));
$im->upsertUser('u1001', '张三');
['token' => $token, 'expires_at' => $exp] = $im->issueToken('u1001');   // 交给客户端
```

```go
im := imserver.New("https://im.example.com", os.Getenv("IM_API_KEY"))
im.UpsertUser(ctx, "u1001", "张三", "", nil)
tok, err := im.IssueToken(ctx, "u1001")   // tok.Token、tok.ExpiresAt 交给客户端
```

```ts
const im = new ImServerClient({ baseUrl: 'https://im.example.com', apiKey: process.env.IM_API_KEY! })
await im.upsertUser('u1001', '张三')
const { token, expiresAt } = await im.issueToken('u1001')   // 交给客户端
```

```java
ImServerClient im = new ImServerClient("https://im.example.com", System.getenv("IM_API_KEY"));
im.upsertUser("u1001", "张三");
Token t = im.issueToken("u1001");   // t.getToken()、t.getExpiresAt() 交给客户端
```

```dart
final im = GuokitIm(ImConfig(baseUrl: 'https://im.example.com', tokenProvider: fetchImTokenFromYourBackend));
await im.login('u1001');
await im.sendText('u1002', '你好');
```

```swift
let im = GuokitIM(config: ImConfig(baseURL: URL(string: "https://im.example.com")!, tokenProvider: fetchImTokenFromYourBackend))
try await im.login("u1001")
try await im.sendText(to: "u1002", text: "你好")
```

```kotlin
val im = GuokitIM(ImConfig(context = applicationContext, baseUrl = "https://im.example.com", tokenProvider = { fetchImTokenFromYourBackend() }))
im.login("u1001")
im.sendText("u1002", "你好")
```

```ts
// 浏览器；uni-app 加 platform: uniPlatform(uni)，微信原生小程序加 platform: uniPlatform(wx)
// uni-app x 用插件，写法相同：import { GuokitIm } from '@/uni_modules/guokit-im/js_sdk/index.uts'
const im = new GuokitIm({ baseUrl: 'https://im.example.com', tokenProvider: fetchImTokenFromYourBackend })
await im.login('u1001')
await im.sendText('u1002', '你好')
```

服务端 SDK 有 PHP、Go、Node、Java 四种；其他语言可按 [Agent Skill](skills/guokit-im/SKILL.md) 的参考片段直接调接口。

## 五分钟上手（不用 SDK 时）

```
接入方后端 ──X-Api-Key──▶ /api/im/v1/server/*   导入用户、签令牌、封禁、黑名单、代发
客户端     ──Bearer────▶ /api/im/v1/*          发消息、会话、已读、上传、黑名单、举报、好友、群聊
客户端     ◀─WebSocket── /api/im/v1/connect/websocket   只收推送（Centrifuge 协议）
接入方后端 ◀─签名回调──  before_send（同步审核） / after_send（异步，离线推送） / message_recalled（异步，撤回） / resolve_user（同步，微信用户是哪个会员） / report（异步，用户举报，默认关） / friend_changed（异步，好友变化，默认关） / group_changed（异步，群变化，默认关）
```

1. **拿 Key**：IM 后台「IM → 接入应用」新建，复制 API Key（只显示一次），放服务端配置，**不要下发客户端**。
2. **导入用户**：

   ```bash
   curl -X PUT https://im.example.com/api/im/v1/server/users/u1001 \
     -H "X-Api-Key: imk_xxx" -H "Content-Type: application/json" \
     -d '{"nickname":"张三","avatar_url":"https://cdn.example.com/a.png"}'
   ```

3. **登录时签令牌**，交给客户端：

   ```bash
   curl -X POST https://im.example.com/api/im/v1/server/users/u1001/token -H "X-Api-Key: imk_xxx"
   # {"code":0,"message":"ok","data":{"token":"…","expires_at":"2026-11-27 10:00:00"}}
   ```

4. **客户端连长连接**（Flutter / Web 用官方 `centrifuge` SDK，iOS 用 `centrifuge-swift`，Android 用 `centrifuge-java`，令牌作为 `token`），每次连上都按会话 `max_seq` 对账补拉。
5. **发一条消息**：

   ```bash
   curl -X POST https://im.example.com/api/im/v1/messages \
     -H "Authorization: Bearer <用户令牌>" -H "Content-Type: application/json" \
     -d '{"to":"u1002","type":"text","content":{"text":"你好"},"client_msg_id":"6f1c7f3e-0b8a-4a59-9d1e-2b1e5f0c9a11"}'
   ```

成功时 `code` 是**数字** `0`，失败时是字符串错误码。完整流程、同步规则与回调见[接入文档](https://im.guokit.com/docs/)。

## 让 AI 帮你写对接代码

Agent Skill 里有接入清单和十几条最容易写错的地方（令牌失效与暂时故障的区分、断线对账、发送重试幂等、回调验签……），比直接让 AI 读接口文档写得更对。

**Claude Code**：把 `skills/guokit-im` 目录放进项目的 `.claude/skills/`（只对本项目生效）或 `~/.claude/skills/`（全局）：

```bash
git clone --depth 1 https://github.com/guokit/guokit-im-sdk.git /tmp/guokit-im-sdk
mkdir -p .claude/skills && cp -R /tmp/guokit-im-sdk/skills/guokit-im .claude/skills/
```

之后在对话里提到「接入 guokit IM」即会自动启用。

**Codex**：支持 Agent Skills 的版本，把同一目录放进 `~/.codex/skills/`。

**Cursor 及其他工具**：把下面的链接交给 AI（Cursor 可在 Docs 设置里添加为文档源），或把 `SKILL.md` 内容放进项目规则文件：

```
https://im.guokit.com/llms-full.txt
```

## 许可证

[MIT](LICENSE) © 2026 济宁市果壳信息科技有限公司
