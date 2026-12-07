## 0.31.0（2026-12-07）
`searchUser(q)` 按完整账号或搜索号查人，返回 `ImUserSearchResult`，没找到为 null；`blocks()` 的每一项多了 `nickname`、`avatarUrl`；`messages(id, { after })` 从某条消息往后取最早的一页，配合 `searchMessages` 的命中往后翻（返回空即已到最新）。App 端与 Web、微信小程序一致；依赖的 Android / iOS 原生 SDK 升到 0.31.0（JS SDK 0.30.0 本来就有）
## 0.30.0（2026-12-06）
个人名片：`sendUserCard(to, userId)` 发自己或好友的名片，`userCardOf(m)` 读名片；`addFriend(target, message, { cardMessageId })` 从名片加好友，对方申请里显示推荐人（申请项多了 `source`、`referrer`）；隐私开关 `setFriendAddByCard(allow)`，当前值 `features().addByCard`。需要 IM 服务端 v1.32.0；依赖的 Android / iOS 原生 SDK 与 JS SDK 升到 0.30.0
## 0.23.0（2026-12-05）
首发：App 端调 Android / iOS 原生 SDK，Web 与微信小程序调 JS SDK；接口照 JS SDK `@guokit-dev/im`。鸿蒙与支付宝小程序不支持
