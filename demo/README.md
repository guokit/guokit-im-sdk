# guokit IM UI 演示

[`guokit_im_ui`](../flutter_ui/README.md) 与 [`@guokit-dev/im-react`](../react/README.md) 的体验套件，对标「组件库 + 体验 App」：

- `server/`：Go 演示后端（独立 module，只用标准库），替客户端向 IM 签令牌，也是「接入方后端」的最小样板；预置 7 个演示账号，`seed` 子命令一键设搜索号、建好友、建群、发开场消息。
- `web/`：React 演示客户端，整页 `ImWorkspace`，宽屏分栏、窄屏单栏。
- `app/`：Flutter 演示客户端，选一个账号登录即可体验会话列表、聊天页与输入框，通讯录（好友、分组、新的朋友、群聊、添加好友）与群资料，「我 → 隐私」的加好友方式与黑名单；「+」面板的「发商品」和「我」页的换主色演示了宿主扩展与换皮。

> 演示账号谁都能登录，这是演示站的设计，不要照搬到生产：真实接入里令牌由你的后端按自家登录态签发，客户端绝不持有 API Key。

## 本机跑起来

前提：一个能访问的 IM 服务端（≥ v1.30.0，搜索号从这版起才有），在它的后台建好 API Key，并打开**撤回时限、已读回执、文件上限、视频上限**（默认全关，不开则界面里对应入口不出现）。

**1. 灌演示数据（可重跑）**

```bash
cd demo/server
IM_BASE_URL=http://127.0.0.1:8080 IM_API_KEY=<API Key> go run . seed
```

建 7 个用户并各设一个搜索号（如林晓 `linxiao`、冯雪 `fengxue`），除冯雪外两两加好友、建演示群 `demo_group`、发几条开场消息。冯雪只和王磊是好友，其他人都不认识她：留着演示「通讯录 → 添加好友」按搜索号查人；王磊还给林晓发了一张冯雪的名片，林晓点开可演示「通过名片加好友」。好友分组没有开放接口，不灌。

**2. 起演示后端**

```bash
IM_BASE_URL=http://127.0.0.1:8080 IM_API_KEY=<API Key> go run .
```

默认监听 `:8090`，接口 `GET /demo/accounts`、`POST /demo/token`，按 IP 每分钟 30 次。

**3. 跑演示客户端**

```bash
cd demo/app
flutter run -d chrome --dart-define=DEMO_SERVER=http://127.0.0.1:8090
```

- Web：IM 后台「允许的 Origin」要加上 `flutter run` 打印的地址（如 `http://localhost:5xxxx`）。
- Android 模拟器：`adb reverse tcp:8090 tcp:8090` 与 `adb reverse tcp:8080 tcp:8080` 后照默认地址连本机；debug 包已放开明文 http。
- iOS 模拟器：直接连 `127.0.0.1`。

开两个端各登一个账号互发，能看到实时刷新、已读、撤回等效果。

**4. React 演示客户端（可选）**

```bash
cd js && npm ci && npm run build         # 先构建 JS SDK 与组件包
cd ../react && npm ci && npm run build
cd ../demo/web && npm install
npx vite                                 # 默认 http://127.0.0.1:5174，连本机 :8090 的演示后端
```

- IM 后台「允许的 Origin」加上 `http://127.0.0.1:5174`。
- 演示后端不在本机时用 `VITE_DEMO_SERVER=https://… npx vite` 指过去。
- 右上角演示条：切换账号、换主色、「窄屏 390」把容器限宽看窄屏布局；「+」菜单里的「发商品」演示宿主扩展。演示站自己用 Tailwind v4，顺带验证它的 preflight（在 `@layer base`）冲不掉组件样式；Tailwind v3 等 layer 外的 reset 见 `react/README.md`「与宿主全局样式共存」。

## 环境变量

| 变量 | 说明 |
|---|---|
| `IM_BASE_URL` | 必填，演示后端调 IM 开放接口的地址 |
| `IM_API_KEY` | 必填，IM 后台建的 API Key |
| `IM_PUBLIC_URL` | 客户端访问 IM 的地址，下发给演示客户端；演示后端走内网时与 `IM_BASE_URL` 不同，默认相同 |
| `DEMO_ADDR` | 监听地址，默认 `:8090` |
| `DEMO_STATIC` | 演示客户端 Web 版目录（`flutter build web` 的产物），非空时同进程托管，Web 版与演示后端同源 |

## 部署演示站

1. 部署一个 IM 服务端实例。
2. IM 后台：建 API Key；「允许的 Origin」加上演示站的完整 origin（同时管 REST 与 WebSocket）；打开撤回时限、已读回执、文件上限、视频上限。
3. 打 Web 版并交给演示后端托管：
   ```bash
   cd demo/app && flutter build web
   cd ../server && go build -o server .
   IM_BASE_URL=... IM_API_KEY=... DEMO_STATIC=../app/build/web ./server
   ```
   Web 版不传 `DEMO_SERVER` 时用页面自己的 origin 当演示后端地址。
   React 版二选一：`cd demo/web && npm run build`，`DEMO_STATIC=../web/dist`，同样与演示后端同源。
4. 跑一次 `./server seed`。
5. 安卓包：`flutter build apk --dart-define=DEMO_SERVER=https://<演示站域名>`；iOS 走 TestFlight。

服务端消息保留期最短 180 天，旧消息清不掉；要重置就重建演示库后再 `seed`。
