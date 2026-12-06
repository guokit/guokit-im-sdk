# guokit_im_ui · Flutter UI 组件

guokit IM 的 Flutter 界面组件：开箱即用的**会话列表页**、**聊天页**（单聊、群聊共用）与**输入框**，加上**通讯录**、**资料卡**、**群资料**、**隐私**页、**消息搜索**与**客服会话**，视觉跟随宿主主题，可换皮。
收发、缓存、断线补拉都交给 Flutter SDK [`guokit_im`](https://github.com/guokit/guokit-im-sdk/blob/main/flutter/README.md)，本包只管界面。

- 会话列表：置顶、免打扰、删除、全部已读，未读角标（99+）与 `[有人@我]`，连接断开时顶部横条。
- 聊天页：文字、emoji、按住说话（上滑取消）、图片、拍摄、文件、视频；八种消息（含个人名片）与业务卡片 `im_card` 的气泡；时间分隔、已读 / 未读、失败重发；长按复制、撤回、举报；群里 `@成员` 与 `@所有人`；图片大图左右滑、视频播放。
- 通讯录：首字母分节与右侧索引条、按好友分组筛选、搜索备注或昵称；新的朋友（收到的 / 发出的申请）、群聊列表、黑名单入口。
- 添加朋友：按账号或搜索号精确查人（不支持昵称模糊查）；资料卡分好友与陌生人两态，好友可改备注与分组、拉黑、举报、删除。
- 群资料：九宫格群头像、成员格与全部成员、邀请与移出、群公告、免打扰与置顶、全员禁言、仅管理员可邀请、设管理员、禁言、转让、退出与解散；会话列表的群聊也用九宫格头像。
- 隐私：加好友方式（需要验证 / 允许直接加 / 不允许）、「允许通过名片添加我」与黑名单。
- 个人名片（0.30.0 起）：「+」面板里的「个人名片」选一位好友或「我自己」发出；好友资料卡「更多」→「推荐给朋友」选一个最近会话发出；点名片气泡打开资料卡，陌生人可以直接加好友，对方「新的朋友」里显示「通过 某某 的名片」。客服会话没有这个入口。
- 消息搜索：会话列表顶部搜索框进全局搜索（联系人、群聊、聊天记录三块，关键词高亮），聊天记录单条命中直接跳到聊天页的那条消息、多条命中进会话内搜索再选，跳过去后上下都能接着翻；群资料与资料卡里也有「查找聊天记录」。
- 客服会话：`ImChatPage.service()` 打开平台客服，顶部状态条（智能助手 / 排队 / 无人在线 / 人工接待）、转人工、无人在线时留联系方式、接待结束的评价卡片都自带；客服会话不显示已读。
- 平台：iOS、Android、Web。Web 不显示「按住说话」（能收能播语音）。桌面端不承诺。
- 不含发送位置：要接地图，宿主可往「+」面板自己加。
- 需要 IM 服务端 ≥ v1.8.0；撤回、语音、对方已读需要 ≥ v1.17.0；文件与视频需要 ≥ v1.19.0；通讯录、群资料与隐私页需要 ≥ v1.30.0（按搜索号查人、黑名单带昵称从这版起才有）；消息搜索需要 ≥ v1.27.0；客服的留联系方式需要 ≥ v1.13.0；个人名片与名片开关需要 ≥ v1.32.0。

## 安装

```yaml
dependencies:
  guokit_im: ^0.30.0
  guokit_im_ui: ^0.30.0
```

### 各平台权限

本包直接依赖 `image_picker`、`file_picker`、`record`、`audioplayers`、`video_player`、`url_launcher`，宿主 App 要按这些插件的要求补权限。

**iOS** `ios/Runner/Info.plist`：

```xml
<key>NSPhotoLibraryUsageDescription</key>
<string>从相册选图片和视频发到聊天里</string>
<key>NSCameraUsageDescription</key>
<string>拍照后发到聊天里</string>
<key>NSMicrophoneUsageDescription</key>
<string>按住说话时录音</string>
```

**Android** `android/app/src/main/AndroidManifest.xml`：

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
```

相册走系统照片选择器、文件走系统文件选择器，不需要存储权限。本机用 `http://` 联调时，debug 包要放开明文（`<application android:usesCleartextTraffic="true"/>`，放在 `src/debug/AndroidManifest.xml`）。

**Web**：IM 后台「允许的 Origin」要加上网页的完整 origin（同时管 REST 与 WebSocket）。

### 站点设置

撤回时限、已读回执、文件上限、视频上限在 IM 后台默认全关；**不打开的话，界面里的撤回、已读 / 未读、「文件」与「视频」入口都不出现**。

## 上手

```dart
import 'package:guokit_im/guokit_im.dart';
import 'package:guokit_im_ui/guokit_im_ui.dart';

// 1. 宿主自己创建并登录 GuokitIm（令牌从自家后端取，见 guokit_im 的 README）
final im = GuokitIm(ImConfig(baseUrl: 'https://im.example.com', tokenProvider: fetchImTokenFromYourBackend));
await im.login('u1001');

// 2. 用 GuokitImUi 包住 MaterialApp，页面里直接用组件
runApp(GuokitImUi(
  im: im,
  myNickname: '王磊',                 // 单聊里本人头像的占位字与名字用
  callbacks: ImUiCallbacks(onKickedOut: () { /* 回登录页 */ }),
  child: MaterialApp(
    home: Scaffold(
      body: const ImConversationListPage(),   // 点会话默认 push 聊天页；右上角「+」是发起群聊与添加朋友
      bottomNavigationBar: NavigationBar(destinations: [
        NavigationDestination(icon: ImUnreadBadge(child: const Icon(Icons.chat_bubble_outline)), label: '消息'),
        const NavigationDestination(icon: Icon(Icons.contacts_outlined), label: '通讯录'),
        const NavigationDestination(icon: Icon(Icons.person_outline), label: '我'),
      ]),
    ),
  ),
));
```

直接打开某个聊天（还没有会话也能发）：

```dart
Navigator.push(context, MaterialPageRoute(builder: (_) => ImChatPage.peer('u1002')));
Navigator.push(context, MaterialPageRoute(builder: (_) => ImChatPage.group('g1')));
```

通讯录放进自己的 Tab，隐私页挂在「我」页的某一行（`GuokitImUi` 包在 `MaterialApp` 外面，直接 push 就拿得到）：

```dart
IndexedStack(index: tab, children: const [
  ImConversationListPage(),
  ImContactsPage(),          // 宿主已有标题栏时传 showAppBar: false
  MePage(),
]);

ListTile(
  title: const Text('隐私'),
  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ImPrivacyPage())),
);
```

`GuokitIm` 实例归宿主所有：组件包不调 `login`、`logout`、`dispose`。账号切换时先换掉 `GuokitImUi` 再 `dispose` 旧实例。

## 页面与组件

| 名称 | 说明 |
|---|---|
| `GuokitImUi` | 放在 `MaterialApp` 外层，下发 SDK 实例、主题、文案、回调与插槽 |
| `ImConversationListPage({onOpen, showAppBar, showAddMenu, showSearch})` | 会话列表页；`onOpen` 不传时点会话 `Navigator.push(ImChatPage.conversation(c))`；`showAddMenu: false` 隐藏右上角「+」（发起群聊、添加朋友）；`showSearch: false` 隐藏顶部搜索框 |
| `ImChatPage.conversation(c)` / `.peer(userId)` / `.group(groupId)` / `.service({serviceId})` | 聊天页；`userId`、`groupId` 传空串抛 `ArgumentError`；`.service()` 打开平台客服，传 `serviceId` 打开某个客服主体 |
| `ImChatPage.anchor(message, {conversation})` | 打开会话并定位到某条消息（如宿主自己做的搜索结果），上下都能接着翻，滑到最新变回普通聊天；`message` 缺 seq、会话 id 或推不出会话对方时抛 `ArgumentError` |
| `ImSearchPage` | 全局搜索；会话列表的搜索框默认 push 它，宿主也可以自己放入口 |
| `ImContactsPage({showAppBar})` | 通讯录，宿主放进自己的 Tab |
| `ImNewFriendsPage` / `ImAddFriendPage` | 新的朋友 / 添加朋友 |
| `ImUserCardPage(userId: …, nickname:, avatarUrl:, cardMessageId:)` | 资料卡；好友显示备注、分组与发消息，陌生人显示发申请。SDK 没有查陌生人资料的接口，`nickname`、`avatarUrl` 是宿主手里有的话传进来的占位；`cardMessageId` 是从个人名片点进来时那条名片消息的 id，加好友时带上，对方申请里显示推荐人 |
| `ImGroupInfoPage(groupId: …)` | 群资料；按我的角色显示管理项 |
| `ImPrivacyPage` | 隐私：加好友方式、「允许通过名片添加我」与黑名单 |
| `ImUnreadBadge` | 总未读角标，给宿主底部 Tab 用；免打扰会话不计入 |
| `ImConversationTile` / `ImAvatar` / `ImGroupAvatar` | 列表项、头像与九宫格群头像，宿主自己拼页面时可复用 |

备注与分组、分组管理、群成员、选择好友、选择会话（资料卡「推荐给朋友」）、群公告、黑名单、会话内搜索这几页只从上面几页进入，不单独导出。

## 客服会话

入口由宿主放，比如「我」页加一行：

```dart
ListTile(
  title: const Text('联系客服'),
  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => ImChatPage.service())),
);
```

还没有客服会话也能直接发，第一条消息发出后会话出现在列表里，标题换成客服的昵称。页面里这些都是自带的，不用宿主写：

- **状态条**：进页面、每来一条客服消息、转人工或留言后各取一次接待状态（服务端不推送状态）；没有进行中的咨询或站点没装客服时不显示。
- **转人工**：智能助手接待时状态条右侧的按钮。只有平台客服有，客服主体（`serviceId`）不显示。
- **留联系方式**：没有客服在线时状态条右侧的按钮，填姓名与电话或邮箱，提交后服务端生成工单。**要在 IM 后台客服设置里打开留言才出现**；只有平台客服有。
- **评价卡片**：接待结束时客服发来的评价邀请渲染成 5 星 + 选填评语的卡片，提交后变成已评价。已评价只记在内存里，App 重启后卡片恢复可评，再提交时服务端回「无法评价」也会置为已评价。

## 换皮

不设任何主题时，本人气泡用宿主 `ColorScheme.primary`，对方气泡用 `surface`，换宿主主色整套跟着变。要细调用 `ImUiTheme`：

```dart
GuokitImUi(
  im: im,
  theme: const ImUiTheme(
    myBubbleColor: Color(0xFF07C160),
    bubbleRadius: 6,
    avatarShape: ImAvatarShape.rounded,
    chatBackground: Color(0xFFEDEDED),
  ),
  child: app,
);
```

可配：本人 / 对方气泡色与文字色、气泡圆角、单聊与群头像形状、头像尺寸、聊天背景、时间分隔字号。`ImUiTheme` 是 `ThemeExtension`，也可以放进 `ThemeData.extensions`；取值顺序：`GuokitImUi.theme` → `Theme.of(context).extension<ImUiTheme>()` → 从 `ColorScheme` 推。

文案集中在 `ImUiStrings`，默认中文，构造参数逐项覆盖：`strings: const ImUiStrings(send: '发送', recall: '撤回消息')`。

## 三类插槽

**「+」面板追加项**：`ImChatTarget` 给出当前聊天对象，`to` 群聊时是空串。

```dart
morePanelItems: [
  ImMoreItem(
    icon: Icons.shopping_bag_outlined,
    label: '发商品',
    onTap: (context, target) => im.sendCustom(target.to, {
      'im_card': {
        'kind': 'product',
        'title': '无线降噪耳机',
        'subtitle': '40 小时续航',
        'fields': [{'label': '价格', 'value': '¥399'}],
        'web_link': 'https://shop.example.com/p/1001',
      },
    }, '[商品] 无线降噪耳机', groupId: target.groupId),
  ),
],
```

`im_card` 的字段上限见接入文档 §5.9；带 `im_card` 的自定义消息用内置卡片气泡渲染，点击默认按 `app_link`、没有时按 `web_link` 用 `url_launcher` 打开，传了 `callbacks.onCardTap` 则交给宿主。

**按消息类型覆盖气泡**：返回 `null` 走默认渲染。

```dart
messageBuilders: {
  'custom': (context, m) => m.content['order_id'] != null ? OrderBubble(m) : null,
},
```

**长按菜单追加项**：排在复制、撤回、举报之后。

```dart
messageMenuItems: (m) => [
  if (m.type == 'text') ImMenuItem(icon: Icons.translate, label: '翻译', onTap: (context, m) => translate(m)),
],
```

## 回调

传了回调就走宿主的；没传时打开组件的内置页（0.25.0 起，之前是不响应）。内置页之间的跳转（资料卡 → 发消息、群资料 → 成员资料卡）都在组件里 push，宿主想接管就传对应回调。

| 回调 | 触发 | 没传时 |
|---|---|---|
| `onAvatarTap(context, userId)` | 点头像（聊天页、通讯录、群成员等处），点自己不回调 | 打开 `ImUserCardPage` |
| `onGroupInfoTap(context, groupId)` | 群聊页右上角（按钮始终显示；单聊不加按钮） | 打开 `ImGroupInfoPage` |
| `onCardTap(context, card, message)` | 点业务卡片 | 按 `app_link`、再按 `web_link` 用系统打开 |
| `onLocationTap(context, message)` | 点位置消息（只渲染、不发送位置） | 不响应 |
| `onKickedOut()` | 账号在别处登录或被停用，SDK 已断开 | 不响应 |

## 演示客户端

仓库 [`demo/`](https://github.com/guokit/guokit-im-sdk/blob/main/demo/README.md) 有一套可直接跑的演示：Go 演示后端（预置 7 个账号、一键灌数据，每人有搜索号）加 Flutter 演示客户端（Web、Android、iOS，底部消息 / 通讯录 / 我），「发商品」与换主色就是上面两类插槽的写法。
