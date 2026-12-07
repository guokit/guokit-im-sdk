import { createHmac, timingSafeEqual } from 'node:crypto'
import { ImError } from './errors.js'
import type { Json } from './models.js'

/**
 * 验签通过后的回调事件。`name`：`before_send` / `after_send` / `message_recalled` / `user_state` / `resolve_user` /
 * `cs_session` / `report` / `friend_changed` / `group_changed`，不认识的事件也请回 `callbackAck()`。
 */
export interface CallbackEvent {
  name: string
  /** 事件数据，不是对象时为空对象 */
  data: Json
}

export interface VerifyCallbackOptions {
  /** 时间戳与本机允许相差的秒数，默认 300。 */
  windowSeconds?: number
  /** 当前 Unix 时间（秒），测试注入用；默认取本机时间。 */
  now?: number
}

/**
 * 校验回调：时间戳（纯数字、与本机相差不超过窗口）→ 签名（小写 hex 的 HMAC-SHA256(secret, ts + "\n" + 原始请求体)）
 * → 请求体是带字符串 `event` 的 JSON。任一不过抛 `ImError`（`CALLBACK_INVALID`）。
 * 必须传**原始请求体**（如 express 的 `express.raw()`），不要先解析成对象再编码。
 */
export function verifyCallback(
  raw: string | Buffer,
  timestamp: string | null | undefined,
  signature: string | null | undefined,
  secret: string,
  options: VerifyCallbackOptions = {},
): CallbackEvent {
  if (!timestamp || !/^[0-9]+$/.test(timestamp)) {
    throw new ImError('CALLBACK_INVALID', '回调时间戳缺失或不是数字')
  }
  const now = options.now ?? Math.floor(Date.now() / 1000)
  if (Math.abs(now - Number(timestamp)) > (options.windowSeconds ?? 300)) {
    throw new ImError('CALLBACK_INVALID', '回调时间戳已过期')
  }
  const body = typeof raw === 'string' ? Buffer.from(raw, 'utf8') : raw
  const expect = Buffer.from(createHmac('sha256', secret).update(timestamp + '\n').update(body).digest('hex'))
  const got = Buffer.from(signature ?? '')
  if (got.length !== expect.length || !timingSafeEqual(got, expect)) {
    throw new ImError('CALLBACK_INVALID', '回调签名不匹配')
  }
  let payload: unknown
  try {
    payload = JSON.parse(body.toString('utf8'))
  } catch {
    payload = undefined
  }
  if (!isObject(payload) || typeof payload.event !== 'string') {
    throw new ImError('CALLBACK_INVALID', '回调请求体不是合法的事件 JSON')
  }
  return { name: payload.event, data: isObject(payload.data) ? payload.data : {} }
}

/** 放行（`before_send`、`resolve_user` 等需要决定的回调）。 */
export function callbackAllow(): string {
  return phpJson({ code: 0, data: { allow: true } })
}

/** 拒绝并给出原因。 */
export function callbackReject(reason: string): string {
  return phpJson({ code: 0, data: { allow: false, reason } })
}

/** 通知类回调的应答。 */
export function callbackAck(): string {
  return phpJson({ code: 0 })
}

function isObject(v: unknown): v is Json {
  return typeof v === 'object' && v !== null && !Array.isArray(v)
}

/** 与 PHP `json_encode(..., JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES)` 字节一致：PHP 仍转义 U+2028 / U+2029。 */
function phpJson(v: unknown): string {
  return JSON.stringify(v).replace(new RegExp('[\\u2028\\u2029]', 'g'), c => '\\u' + c.charCodeAt(0).toString(16))
}
