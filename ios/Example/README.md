# guokit IM iOS 示例 App

演示 `GuokitIM` 的最小用法：登录、会话列表、单聊（文字、相册图片、长按撤回、失败点重发、进页标已读、对方已读）、连接状态。
只为演示与本机联调，不是 SDK 的一部分，根目录 `Package.swift` 的产品里没有它。最低 iOS 15，SwiftUI。

## 打开与运行

1. 用 Xcode 打开 `ios/Example/Example.swiftpm`（双击即可，这是 Xcode 的 App 包格式，不需要 `.xcodeproj`）。
   它以本地路径依赖仓库根目录的 SDK，改了 `ios/Sources` 重新运行就生效。
2. 选一台 iPhone 模拟器，运行。真机要在 Signing & Capabilities 里选自己的开发团队，并把 Bundle Identifier 改成自己的。

命令行构建（可选）：

```bash
cd ios/Example/Example.swiftpm
xcodebuild -scheme GuokitIMExample -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build
```

## 填什么

登录页三项：

| 项 | 说明 |
|---|---|
| IM 服务地址 | 模拟器连本机：`http://127.0.0.1:8080`。**真机连同一局域网的 Mac：填 Mac 的局域网 IP**，如 `http://192.168.1.10:8080`（Mac 上「系统设置 → 网络」查看，或 `ipconfig getifaddr en0`）；首次连接系统会弹「本地网络」授权，点允许 |
| 用户号 | 接入方的用户 id |
| IM 令牌 | 由接入方后端调 `POST /api/im/v1/server/users/{user_id}/token` 签发（见接入文档），这里直接粘贴。示例没有后端，令牌过期后服务端会断开，回登录页换一个即可 |

正式 App 不要让用户填令牌：在 `ImConfig.tokenProvider` 里调自家后端取，SDK 会在过期前自动换新。

也可以用启动参数预填（Xcode：Product → Scheme → Edit Scheme → Run → Arguments），`-IM_AUTOLOGIN YES` 表示启动即登录：

```
-IM_BASE http://127.0.0.1:8080 -IM_USER u1 -IM_TOKEN <令牌> -IM_AUTOLOGIN YES
```

命令行装到已启动的模拟器：

```bash
xcrun simctl install booted <构建产物>/GuokitIMExample.app
xcrun simctl launch booted dev.guokit.im.example -IM_BASE http://127.0.0.1:8080 -IM_USER u1 -IM_TOKEN <令牌> -IM_AUTOLOGIN YES
```

## 说明

- 撤回、对方已读、文件与视频要在 IM 后台「IM 设置」里打开，默认关闭；没开时示例不显示「撤回」、不显示「已读 / 未读」。
- `AdditionalInfo.plist` 为了连本机 http 开了 `NSAllowsLocalNetworking` 与 `NSAllowsArbitraryLoads`，**只为示例**；正式 App 连 https，两项都不要加。
- 两个账号互发：开两台模拟器各登录一个用户，或一台模拟器 + 另一端（Flutter / JS 示例、curl 调接口）。
