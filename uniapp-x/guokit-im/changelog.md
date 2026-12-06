## 0.30.0（2026-12-06）
个人名片：`sendUserCard(to, userId)` 发自己或好友的名片，`userCardOf(m)` 读名片；`addFriend(target, message, { cardMessageId })` 从名片加好友，对方申请里显示推荐人（申请项多了 `source`、`referrer`）；隐私开关 `setFriendAddByCard(allow)`，当前值 `features().addByCard`。需要 IM 服务端 v1.32.0；依赖的 Android / iOS 原生 SDK 与 JS SDK 升到 0.30.0
## 0.23.0（2026-12-05）
首发：App 端调 Android / iOS 原生 SDK，Web 与微信小程序调 JS SDK；接口照 JS SDK `@guokit-dev/im`。鸿蒙与支付宝小程序不支持
