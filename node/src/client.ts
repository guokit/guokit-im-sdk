import { ImError } from './errors.js'
import type { Json } from './models.js'

/** IM 接口前缀；客服接口用 `CS_PREFIX`。 */
export const IM_PREFIX = '/api/im/v1/server'
export const CS_PREFIX = '/api/imcs/v1/server'

export interface ImServerClientOptions {
  /** IM 服务地址，如 `https://im.example.com`；可带子路径，末尾的 `/` 会去掉。 */
  baseUrl: string
  /** 后台「IM 应用」里的 API Key。 */
  apiKey: string
  /** 单次请求超时（毫秒），默认 5000。 */
  timeoutMs?: number
}

/** 与 PHP `rawurlencode` 逐字节一致：除 `A-Za-z0-9-_.~` 外一律 `%XX`（大写）。 */
export function rawurlencode(s: string): string {
  return encodeURIComponent(s).replace(/[!'()*]/g, c => '%' + c.charCodeAt(0).toString(16).toUpperCase())
}

type Query = Record<string, string | number | boolean | undefined>

export interface CallOptions {
  query?: Query
  body?: unknown
  prefix?: string
}

/** 内部：请求与响应包解析。各组方法在子类里（users.ts、messages.ts …），最终合成 `ImServerClient`。 */
export class ClientCore {
  private readonly baseUrl: string
  private readonly apiKey: string
  private readonly timeoutMs: number

  constructor(options: ImServerClientOptions) {
    this.baseUrl = options.baseUrl.replace(/\/+$/, '')
    this.apiKey = options.apiKey
    this.timeoutMs = options.timeoutMs ?? 5000
  }

  /** 发请求，成功返回响应包里的 `data`（缺失、null、不是对象都给空对象），失败抛 `ImError`。 */
  protected async call(method: string, path: string, opt: CallOptions = {}): Promise<Json> {
    let url = this.baseUrl + (opt.prefix ?? IM_PREFIX) + path
    const qs = Object.entries(opt.query ?? {})
      .filter(([, v]) => v !== undefined)
      .map(([k, v]) => rawurlencode(k) + '=' + rawurlencode(String(v)))
      .join('&')
    if (qs) url += '?' + qs

    let status: number
    let text: string
    try {
      const res = await fetch(url, {
        method,
        headers: { 'X-Api-Key': this.apiKey, 'Content-Type': 'application/json' },
        body: opt.body === undefined ? undefined : JSON.stringify(opt.body),
        signal: AbortSignal.timeout(this.timeoutMs),
      })
      status = res.status
      text = await res.text()
    } catch (e) {
      throw new ImError('NETWORK', networkMessage(e, this.timeoutMs), 0, e)
    }

    let body: unknown
    try {
      body = JSON.parse(text)
    } catch {
      body = undefined
    }
    if (!isObject(body) || !('code' in body)) {
      throw new ImError('INTERNAL', `响应不是合法的 JSON 响应包（HTTP ${status}）`, status)
    }
    if (body.code !== 0) {
      throw new ImError(phpString(body.code), phpString(body.message), status)
    }
    return isObject(body.data) ? body.data : {}
  }
}

function isObject(v: unknown): v is Json {
  return typeof v === 'object' && v !== null && !Array.isArray(v)
}

/** 近似 PHP 的 `(string)`：null / false → 空串，true → "1"。 */
function phpString(v: unknown): string {
  if (v === undefined || v === null || v === false) return ''
  if (v === true) return '1'
  return typeof v === 'object' ? JSON.stringify(v) : String(v)
}

function networkMessage(e: unknown, timeoutMs: number): string {
  if (e instanceof Error) {
    if (e.name === 'TimeoutError' || e.name === 'AbortError') return `请求超时（${timeoutMs}ms）`
    const cause = (e as { cause?: unknown }).cause
    return cause instanceof Error && cause.message ? `${e.message}: ${cause.message}` : e.message
  }
  return String(e)
}
