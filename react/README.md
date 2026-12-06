# @guokit-dev/im-react

guokit IM 的 React UI 组件：开箱即用的整页会话与聊天，可换皮。建在 JS SDK [`@guokit-dev/im`](../js/README.md) 之上，页面行为与文案同 Flutter 版 [`guokit_im_ui`](../flutter_ui/README.md)。

- **整页 `ImWorkspace`**：撑满父容器，容器宽 ≥ 768px 时是「导航条 + 会话列表 + 聊天主区 + 右侧抽屉」，窄了自动变成单栏页面栈（底部消息 / 通讯录 / 隐私三个标签）。断点看的是容器，不是窗口，嵌在页面局部也能切对；跨断点时页面只换位置不重挂，搜索词、草稿与已加载的消息都还在（0.29.3 起）
- **会话列表**：置顶、免打扰、删除、全部已读、@我提示、未读角标、断线横条；右上角「+」菜单（发起群聊、添加朋友），群聊用九宫格头像
- **聊天页**：文字、图片、视频、语音（只收听，Web 不录）、文件、位置、个人名片、业务卡片；撤回、举报、失败重发、对方已读、正在输入、群 @ 与 @所有人
- **输入框**：Enter 发送、Shift+Enter 换行，输入法组字时的 Enter 不发；表情；粘贴截图、拖文件进聊天区、工具栏选图片视频与文件，发送前在附件条里预览；「+」菜单放宿主扩展项，超过服务端上限的直接拦下
- **通讯录与资料卡**（0.28.0 起）：首字母分节与索引条、好友分组筛选、搜索备注或昵称、新的朋友（角标）、群聊列表；添加朋友（按完整账号或搜索号）；资料卡分好友 / 陌生人两态，备注与分组、分组管理、拉黑、举报、删除
- **群资料**（0.28.0 起）：成员格、全部成员与操作菜单（设管理员、禁言时长、移出、转让群主）、邀请与发起群聊、群名与群公告、免打扰与置顶、全员禁言、仅管理员可邀请、清空记录、退群与解散
- **隐私**（0.28.0 起）：加好友方式、「允许通过名片添加我」（0.30.0 起）、黑名单
- **个人名片**（0.30.0 起）：「+」里的「个人名片」选一位好友或「我自己」发出；好友资料卡「…」→「推荐给朋友」选一个最近会话发出；点名片气泡打开资料卡，陌生人可以直接加好友，对方「新的朋友」里显示「通过 某某 的名片」。客服会话没有这个入口
- **消息搜索**（0.29.0 起）：会话列表顶部搜索框进全局搜索，联系人、群聊本地筛、聊天记录服务端搜并按会话归组，命中词高亮；资料卡、群资料的「查找聊天记录」进会话内搜索（宽屏与聊天并排）。点结果定位到那条消息（锚点模式），可上下翻、「回到最新消息」，发消息前自动回到最新
- **客服会话**（0.29.0 起）：`<ImChat service="" />` 打开平台客服，顶部接待状态条（智能助手 / 排队 / 人工 / 不在线）、转人工、留联系方式；客服推来的评价卡片可打星与填写感受
- **换皮**：一组 CSS 变量，`theme` 属性或宿主 CSS 都能改；文案可整体或部分替换
- **零运行时依赖**，样式是纯 CSS，不要求宿主用 Tailwind 或任何 CSS-in-JS

需要 IM 服务端 ≥ v1.30.0（按搜索号查人、黑名单带昵称）；只用会话与聊天时 ≥ v1.19.0 即可，消息搜索要 ≥ v1.27.0，个人名片与名片开关要 ≥ v1.32.0。JS SDK ≥ 0.30.0。

## 安装

```bash
npm i @guokit-dev/im @guokit-dev/im-react
```

peer 依赖：`react` / `react-dom` ≥ 18.2，`@guokit-dev/im` ≥ 0.30.0 且 < 1。

## 最小接入

```tsx
import { GuokitIm, ImKickedOutError } from '@guokit-dev/im'
import { GuokitImUi, ImWorkspace } from '@guokit-dev/im-react'
import '@guokit-dev/im-react/style.css'

const im = new GuokitIm({
  baseUrl: 'https://im.example.com',
  // 向自家后端取 IM 令牌（自家后端用 API Key 调签令牌接口），原样返回 { token, expires_at }
  tokenProvider: async () => {
    const r = await fetch('/my-api/im-token', { method: 'POST' }).then((r) => r.json())
    if (r.banned) throw new ImKickedOutError()
    return r.data
  },
})
await im.login(currentUser.id)

export function MessagesPage() {
  return (
    <div style={{ height: '100vh' }}>
      <GuokitImUi im={im} me={{ nickname: currentUser.name, avatarUrl: currentUser.avatar }}
        callbacks={{ onKickedOut: () => router.push('/login') }}>
        <ImWorkspace />
      </GuokitImUi>
    </div>
  )
}
```

- `im` 由宿主创建、登录、登出；组件只订阅，卸载时取消订阅。还没登录时组件显示空态
- `me` 是本人昵称与头像（SDK 不提供本人资料），聊天页本人头像用
- `ImWorkspace` 撑满父容器，父容器要有高度
- 组件样式整体在 `@layer gkim` 里，宿主有全局 reset 时见下文「与宿主全局样式共存」

完整可跑的例子见 [demo/web](../demo/web)。

## 单页组件

宿主自己拼版时，不用 `ImWorkspace`，直接放单页组件（仍要包在 `GuokitImUi` 里）：

| 组件 | 说明 |
|---|---|
| `ImConversationList` | 会话列表。props：`onOpen(conversation)`、`selectedId`、`showAddMenu`（默认 true，右上角「+」菜单）、`showSearch`（默认 true，顶部搜索框，单页模式下就地换成 `ImSearch`） |
| `ImChat` | 聊天页。目标五选一：`conversation`（会话对象）、`peer`（对方 userId）、`group`（群号）、`service`（客服主体，空串是平台客服，0.29.0 起）、`anchor`（定位到这条消息，可同时带 `conversation`，0.29.0 起）；传空或多传同步抛 `TypeError` |
| `ImSearch` | 全局搜索（0.29.0 起）。props：`onCancel()`，单独放时必须传（`ImWorkspace` 里不传则回会话列表） |
| `ImContacts` | 通讯录。props：`onSelect(userId)`，不传时打开内置资料卡 |
| `ImUserCard` | 资料卡。好友形态「…」菜单里有「推荐给朋友」（0.30.0 起：选一个最近会话，确认后把这位好友的个人名片发过去，客服会话不在候选里）。props：`userId`、`cardMessageId`（可选，0.30.0 起：从聊天里的个人名片点开时传那条名片消息的 id，陌生人形态加好友时随申请带上，对方能看到推荐人）；陌生人的昵称头像 SDK 拿不到，取单聊会话里的对方资料，都没有只显示 userId |
| `ImGroupInfo` | 群资料。props：`groupId` |
| `ImPrivacy` | 隐私：加好友方式、「允许通过名片添加我」（0.30.0 起）与黑名单 |
| `ImUnreadBadge` | 总未读角标，放宿主自己的导航上 |
| `ImAvatar` / `ImGroupAvatar` | 头像，配色与 Flutter 版一致；群头像用群头像图，没有时拼前 9 个成员的九宫格（进入视口才拉成员，同一实例共用缓存） |

单页模式下点会话：传了 `onOpen` 走它，否则回调 `callbacks.onOpenConversation(target, opened)`，由宿主决定去哪。`opened` 是原始打开目标（0.29.0 起）：从搜索结果来的带 `anchor`，宿主照原样传给 `<ImChat anchor={opened.anchor} />` 就能定位；客服会话带 `service`。单页组件里打开的资料卡、群资料、新的朋友、群成员等页面以右侧抽屉或对话框浮在 `GuokitImUi` 里，不用宿主接路由；要开聊天时回调 `onOpenConversation`。会话内搜索的抽屉不盖遮罩（宽 360px，贴 `GuokitImUi` 右边），方便同时看宿主打开的聊天；它打开期间 `.gkim-root` 带 `gkim-root--side` 类、默认 `padding-right: 360px` 让出宽度（0.29.2 起），宿主自己排版时可以覆盖成 0 并按这个类名处理。`GuokitImUi` 很窄（如手机宽）或里面同时放了 `ImWorkspace` 时，建议覆盖成 0，免得宿主内容被挤窄、`ImWorkspace` 跨过 768px 断点。

路由（`ImRoute`，0.30.0 起）：新增 `pickConversation`（`{ name: 'pickConversation', userId }`，选择会话推荐 `userId` 的名片，对话框）；`userCard` 多一个可选 `cardMessageId`；`selectFriends` 多一个 `onPick`，**只供组件内部用**（发个人名片时单选好友），宿主别传。

Hooks：`useIm()`、`useConversations()`、`useTotalUnread()`、`useConnection()`、`useFriends()`（好友快照，`friendsChanged` 时刷新）、`useImNavigator()`（`open(route)` / `back()` / `close()`，`ImWorkspace` 内用）。

### 默认路由（0.28.0 行为变化）

点头像、群聊右上角按钮，**没传回调时**由「不响应」改为打开内置资料卡与群资料；群聊右上角按钮改为始终显示。点自己的头像、客服与系统发送者（`@cs`、`@cs:<id>`、`@system`）的头像不响应也不回调。传了 `callbacks.onAvatarTap` / `onGroupInfoTap` 的宿主不受影响，口径同 Flutter `guokit_im_ui` 0.25.0。

## 换皮

`theme` 属性写成 `.gkim-root` 上的行内 CSS 变量，没写的用默认值：

```tsx
<GuokitImUi im={im} theme={{ accent: '#0F766E', avatarShape: 'rounded', bubbleRadius: 8 }}>
```

| theme 字段 | CSS 变量 | 默认 |
|---|---|---|
| `accent` | `--gkim-accent` | `#2563EB`，按钮、选中态、本人气泡都跟它 |
| `selfBubble` / `selfBubbleText` | `--gkim-bubble-self-bg` / `--gkim-bubble-self-fg` | 跟 accent / `#FFFFFF` |
| `peerBubble` / `peerBubbleText` | `--gkim-bubble-peer-bg` / `--gkim-bubble-peer-fg` | `#FFFFFF` / `#1A1D23` |
| `bubbleRadius` | `--gkim-bubble-radius` | `12px`，靠头像的角固定 4px |
| `avatarShape` | `--gkim-avatar-radius` | `'circle'`（50%），`'rounded'` 为 25% |
| `groupAvatarShape` | `--gkim-group-avatar-radius` | `'rounded'` |
| `avatarSize` | `--gkim-avatar-size` | `40px`，会话列表是 1.2 倍 |
| `chatBackground` | `--gkim-chat-bg` | `#F5F6F8` |
| `timeDividerSize` | `--gkim-time-divider-size` | `12px` |

另有 `--gkim-text` / `-text-2` / `-text-3`、`--gkim-divider`、`--gkim-border`、`--gkim-danger`、`--gkim-surface` / `-surface-2`、`--gkim-font`、`--gkim-accent-soft`（由 accent 派生的浅底）等，宿主可以直接写 CSS 覆盖：

```css
.gkim-root { --gkim-divider: #e2e8f0; }
.gkim-bubble { font-size: 15px; }
```

类名统一 `gkim-` 前缀、BEM 写法，算公开 API，改名会写进 CHANGELOG。

## 插槽与文案

```tsx
<GuokitImUi
  im={im}
  messageRenderers={{ custom: (msg) => (msg.content.data?.order ? <OrderBubble msg={msg} /> : null) }}
  moreItems={[{ icon: <BagIcon />, label: '发商品', onClick: (target) => openProductPicker(target) }]}
  menuItems={(msg) => [{ label: '收藏', onClick: (m) => favorite(m) }]}
  strings={{ send: '发出', inputPlaceholder: '说点什么…' }}
  callbacks={{ onAvatarTap: (userId) => openProfile(userId), onCardTap: (card) => openCard(card) }}
>
```

- `messageRenderers`：按消息 type 覆盖气泡内容，返回 `null` 走默认
- `moreItems`：「+」追加项，宽屏在「+」菜单里排在内置的「个人名片」后面，聊天页窄于 768px 时排在「+」面板的相册、拍摄、文件、个人名片后面（客服会话没有「个人名片」，0.30.0 起）。`target.to` 单聊是对方 userId、群聊为空串，群聊用 `{ groupId: target.groupId }` 发
- `menuItems`：追加到消息悬停「更多」与右键菜单末尾
- `strings`：键名同 Flutter `ImUiStrings`，浅合并；默认值导出为 `defaultStrings`
- `callbacks`：传了走宿主，没传用内置行为（`onAvatarTap`、`onGroupInfoTap` 见上文「默认路由」）。`onCardTap` 没传时新标签页打开卡片的 `web_link`（其次 `app_link`）；`onLocationTap` 没传时位置气泡不可点；`onNavigate(route)` 在内置视图栈变化时回调，宿主要接浏览器后退键时用

## 与宿主全局样式共存

组件样式整体包在 `@layer gkim` 里。按 CSS 层叠规则，**不在任何 layer 里的声明总是压过 layer 里的**，与引入顺序无关；layer 之间则后声明的层优先。所以：

- **Tailwind v4**（preflight 在原生 `@layer base`）及其他用 `@layer` 的 reset：把 `style.css` 放在宿主 CSS 之后引入，`gkim` 层排在它们后面，reset 冲不掉组件样式
- **Tailwind v3、normalize.css、Bootstrap reboot** 这类写在 layer 外的全局 reset，会压过组件样式（如 `button { background-color: transparent }` 让发送按钮看不见、`* { border-width: 0 }` 让气泡边框消失）。把它们放进一个排在前面的 layer：

```css
@layer reset, gkim;
@import 'normalize.css' layer(reset);   /* Tailwind v3：@import 'tailwindcss/base' layer(reset); */
```

宿主自己写来覆盖组件的 CSS 不放进 layer 就会生效（见上文「换皮」）。

## SSR（Next.js 等）

产物首行带 `'use client'`，import 时不碰 `window` 与 IndexedDB，可以在服务端组件树里引用。`GuokitIm` 实例要在客户端创建（如 `useEffect` 里，或放在只在客户端加载的模块里）。

## 浏览器

Chrome / Edge ≥ 111、Safari ≥ 16.4、Firefox ≥ 113（用到 `@layer` 与 `color-mix()`）。

## 跨域

浏览器直连 IM：IM 后台「IM 设置 → 允许的 Origin」要加上你站点的完整 origin（同时管 REST 与长连接），否则接口与长连接都会被拦。
