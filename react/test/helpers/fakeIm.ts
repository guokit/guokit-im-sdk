// 组件测试用的假平台与 SDK 实例。js/test/fakes.ts 不在 npm 包里、checkFile 拒收 Blob，这里自写一份（spec §9）。
import { GuokitIm, type ImPlatform } from '@guokit-dev/im'

type HttpRequest = Parameters<ImPlatform['request']>[0]
type HttpResult = Awaited<ReturnType<ImPlatform['request']>>
type UploadRequest = Parameters<ImPlatform['upload']>[0]
type Reply = HttpResult | Error | Promise<HttpResult>

export const ok = (data: unknown): HttpResult => ({ status: 200, text: JSON.stringify({ code: 0, message: 'ok', data }) })
export const fail = (code: string, message = code): HttpResult => ({ status: 200, text: JSON.stringify({ code, message, data: {} }) })
export const flush = () => new Promise<void>((r) => setTimeout(r))
export const at = '2026-12-06 10:00:00'

export const convRaw = (over: object = {}) => ({
  conversation_id: 1, type: 'c2c', peer: { user_id: 'u2', nickname: '林晓' }, last_message: null,
  max_seq: 0, read_seq: 0, last_msg_at: at, ...over,
})

/** 按「方法 路径」给响应，记下全部请求；放行 Blob。 */
export class FakePlatform implements ImPlatform {
  suspends = false
  WebSocket = null as never
  requests: HttpRequest[] = []
  uploads: UploadRequest[] = []
  routes: Record<string, (r: HttpRequest) => Reply> = {}
  onUpload: (r: UploadRequest) => Reply = () => ok({ attachment_id: 7, ticket: 't7', url: 'https://x/7' })

  async request(r: HttpRequest): Promise<HttpResult> {
    this.requests.push(r)
    const path = r.url.replace(/^https?:\/\/[^/]+\/api\/(im|imcs)\/v1/, '').replace(/\?.*/, '')
    const h = this.routes[`${r.method} ${path}`]
    if (!h) throw new Error(`没有准备 ${r.method} ${path}`)
    const x = await h(r)
    if (x instanceof Error) throw x
    return x
  }

  async upload(r: UploadRequest): Promise<HttpResult> {
    this.uploads.push(r)
    const x = await this.onUpload(r)
    if (x instanceof Error) throw x
    return x
  }

  checkFile() {}
  async imageSize() { return { width: 10, height: 20 } }
  onVisibility() { return () => {} }
  onNetwork() { return () => {} }
}

// 实时连接相关类型 0.25.2 没从 index 导出（B1 补），先内联结构类型。
interface Hooks { onConnecting(): void; onConnected(): void; onDisconnected(code: number): void; onPublication(data: unknown): void }
type Factory = (url: string, p: ImPlatform, hooks: Hooks) => { connect(t: string): void; network(e: string): void; close(): void }

export class TestIm extends GuokitIm {
  hooks: Hooks | null = null
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  protected realtimeFactory: any = ((_url, _p, hooks) => {
    this.hooks = hooks
    return { connect: () => hooks.onConnected(), network: () => {}, close: () => {} }
  }) satisfies Factory
}

/** 新建并登录一个假实例：默认一条单聊会话。 */
export async function loggedInIm(convs: object[] = [convRaw({ max_seq: 3 })]) {
  const p = new FakePlatform()
  const empty = () => ok({ items: [], next_cursor: '', has_more: false })
  p.routes = {
    'GET /conversations': () => ok({ items: convs, next_cursor: '' }),
    'GET /conversations/changes': empty,
    'GET /recalls': empty,
  }
  const im = new TestIm({ baseUrl: 'https://im.test/', tokenProvider: () => ({ token: 't', expires_at: '2099-01-01 00:00:00' }), platform: p, cache: false })
  await im.login('u1')
  await flush()
  return { im, p }
}

/** jsdom 没有 ResizeObserver：装一个可以手动触发宽度的假的。 */
export function mockResizeObserver() {
  const all: { cb: ResizeObserverCallback; el?: Element }[] = []
  class RO {
    private rec: { cb: ResizeObserverCallback; el?: Element }
    constructor(cb: ResizeObserverCallback) { this.rec = { cb }; all.push(this.rec) }
    observe(el: Element) { this.rec.el = el }
    unobserve() {}
    disconnect() { this.rec.el = undefined }
  }
  globalThis.ResizeObserver = RO as unknown as typeof ResizeObserver
  return (width: number) => {
    for (const r of all) {
      if (r.el) r.cb([{ contentRect: { width } as DOMRectReadOnly, target: r.el } as ResizeObserverEntry], {} as ResizeObserver)
    }
  }
}
