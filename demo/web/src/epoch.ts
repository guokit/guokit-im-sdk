import { GuokitIm } from '@guokit-dev/im'

/**
 * 演示数据每天凌晨清空重灌，演示后端在 /demo/accounts 里带回这次的纪元（epoch）。
 * 清库后服务端 seq 从头开始，SDK 本地缓存的消息与同步游标比它大，新消息会拉不到：
 * 纪元变了就把本机登录过的演示账号的本地缓存清掉。
 */
const EPOCH_KEY = 'guokit-im-demo:epoch'
const USERS_KEY = 'guokit-im-demo:users'

const read = (key: string): string | null => {
  try {
    return localStorage.getItem(key)
  } catch {
    return null // 无痕模式等拿不到 localStorage：按没有记录
  }
}

const write = (key: string, value: string | null) => {
  try {
    if (value === null) localStorage.removeItem(key)
    else localStorage.setItem(key, value)
  } catch { /* 写不进就算了，下次照常判断 */ }
}

const loggedInUsers = (): string[] => {
  try {
    const v = JSON.parse(read(USERS_KEY) ?? '[]')
    return Array.isArray(v) ? v.filter((x): x is string => typeof x === 'string') : []
  } catch {
    return []
  }
}

/** 登录成功后调：记下这个账号在本机有缓存。 */
export function rememberLogin(userId: string) {
  const users = loggedInUsers()
  if (!users.includes(userId)) write(USERS_KEY, JSON.stringify([...users, userId]))
}

/** 删掉 userId 的本地缓存，不取令牌、不连接。 */
async function clearCache(baseUrl: string, userId: string) {
  const im = new GuokitIm({ baseUrl, tokenProvider: () => Promise.reject(new Error('只清本地缓存，不连接')) })
  // login 同步打开会话后才去读缓存；趁这时 logout({ clearCache: true }) 删掉该用户的缓存，读到一半的也不再灌入
  const loading = im.login(userId).catch(() => {})
  if (im.currentUserId !== userId) await loading
  im.logout({ clearCache: true })
  await loading
  im.dispose()
}

/**
 * 拿到 accounts 后调：纪元变了（且上次有记录）就清掉本机登录过的账号的本地缓存，再记下新纪元。
 * 演示后端没配纪元（空串）时什么也不做，也不覆盖上次的记录。
 */
export async function syncEpoch(epoch: string, imBaseUrl: string): Promise<void> {
  if (!epoch) return
  const prev = read(EPOCH_KEY)
  if (prev && prev !== epoch) {
    await Promise.all(loggedInUsers().map((u) => clearCache(imBaseUrl, u)))
    write(USERS_KEY, null)
  }
  write(EPOCH_KEY, epoch)
}
