import { ImKickedOutError, type ImToken } from '@guokit-dev/im'

/**
 * 演示后端地址；真实项目里这一层是自家后端。不传时：开发模式连本机 :8090，
 * 构建产物与演示后端同源（DEMO_STATIC 托管，或像 demo.im.guokit.cn 那样由 nginx 把 /try/ 与 /demo/ 放在同一域名下）。
 */
export const DEMO_SERVER = (import.meta.env.VITE_DEMO_SERVER as string | undefined)?.replace(/\/+$/, '')
  || (import.meta.env.DEV ? 'http://127.0.0.1:8090' : window.location.origin)

export interface DemoAccount {
  user_id: string
  nickname: string
  avatar_url: string
}

export class DemoApiError extends Error {
  constructor(readonly code: string, message: string) {
    super(message)
  }
}

async function call<T>(method: 'GET' | 'POST', path: string, body?: unknown): Promise<T> {
  const resp = await fetch(DEMO_SERVER + path, {
    method,
    headers: body ? { 'Content-Type': 'application/json' } : undefined,
    body: body ? JSON.stringify(body) : undefined,
  })
  let env: { code: number | string; message?: string; data?: T }
  try {
    env = await resp.json()
  } catch {
    throw new DemoApiError('BAD_RESPONSE', `演示后端返回异常（HTTP ${resp.status}）`)
  }
  if (String(env.code) !== '0') throw new DemoApiError(String(env.code), env.message || String(env.code))
  return env.data as T
}

/** epoch：演示数据的纪元，每天清空重灌后变化；演示后端没配时为空串（老版本演示后端没有这个字段）。 */
export function fetchAccounts(): Promise<{ items: DemoAccount[]; im_base_url: string; epoch?: string }> {
  return call('GET', '/demo/accounts')
}

/** 给 SDK 的 tokenProvider：账号被封禁时抛 ImKickedOutError，SDK 停止重连并发 kickedOut。 */
export function tokenProvider(userId: string): () => Promise<ImToken> {
  return async () => {
    try {
      return await call<ImToken>('POST', '/demo/token', { user_id: userId })
    } catch (e) {
      if (e instanceof DemoApiError && e.code === 'IM_USER_DISABLED') throw new ImKickedOutError(e.message)
      throw e
    }
  }
}
