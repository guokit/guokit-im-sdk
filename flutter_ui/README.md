# guokit_im_ui · Flutter UI 组件

guokit IM 的 Flutter 界面组件：开箱即用的**会话列表页**、**聊天页**（单聊、群聊共用）与**输入框**，视觉跟随宿主主题，可换皮。
收发、缓存、断线补拉都交给 Flutter SDK [`guokit_im`](https://github.com/guokit/guokit-im-sdk/blob/main/flutter/README.md)，本包只管界面。

- 会话列表：置顶、免打扰、删除、全部已读，未读角标（99+）与 `[有人@我]`，连接断开时顶部横条。
- 聊天页：文字、emoji、按住说话（上滑取消）、图片、拍摄、文件、视频；七种消息与业务卡片 `im_card` 的气泡；时间分隔、已读 / 未读、失败重发；长按复制、撤回、举报；群里 `@成员` 与 `@所有人`；图片大图左右滑、视频播放。
- 平台：iOS、Android、Web。Web 不显示「按住说话」（能收能播语音）。桌面端不承诺。
- 不含：群资料与成员管理、联系人与好友、消息搜索、客服会话（后续版本）；发送位置要接地图，宿主可往「+」面板自己加。
- 需要 IM 服务端 ≥ v1.8.0；撤回、语音、对方已读需要 ≥ v1.17.0；文件与视频需要 ≥ v1.19.0。

## 安装

```yaml
dependencies:
  guokit_im: ^0.20.0
  guokit_im_ui: ^0.24.0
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
      body: const ImConversationListPage(),   // 点会话默认 push 聊天页
      bottomNavigationBar: NavigationBar(destinations: [
        NavigationDestination(icon: ImUnreadBadge(child: const Icon(Icons.chat_bubble_outline)), label: '消息'),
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

`GuokitIm` 实例归宿主所有：组件包不调 `login`、`logout`、`dispose`。账号切换时先换掉 `GuokitImUi` 再 `dispose` 旧实例。

## 页面与组件

| 名称 | 说明 |
|---|---|
| `GuokitImUi` | 放在 `MaterialApp` 外层，下发 SDK 实例、主题、文案、回调与插槽 |
| `ImConversationListPage({onOpen, showAppBar})` | 会话列表页；`onOpen` 不传时点会话 `Navigator.push(ImChatPage.conversation(c))` |
| `ImChatPage.conversation(c)` / `.peer(userId)` / `.group(groupId)` | 聊天页；`userId`、`groupId` 传空串抛 `ArgumentError` |
| `ImUnreadBadge` | 总未读角标，给宿主底部 Tab 用；免打扰会话不计入 |
| `ImConversationTile` / `ImAvatar` | 列表项与头像，宿主自己拼页面时可复用 |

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

组件包不接管路由，跳转都回调给宿主；没传的回调不响应（卡片除外，见上）。

| 回调 | 触发 |
|---|---|
| `onAvatarTap(context, userId)` | 点消息里的头像 |
| `onCardTap(context, card, message)` | 点业务卡片 |
| `onLocationTap(context, message)` | 点位置消息（A 期只渲染、不发送位置） |
| `onGroupInfoTap(context, groupId)` | 群聊页右上角 |
| `onKickedOut()` | 账号在别处登录或被停用，SDK 已断开 |

## 演示客户端

仓库 [`demo/`](https://github.com/guokit/guokit-im-sdk/blob/main/demo/README.md) 有一套可直接跑的演示：Go 演示后端（预置 6 个账号、一键灌数据）加 Flutter 演示客户端（Web、Android、iOS），「发商品」与换主色就是上面两类插槽的写法。
