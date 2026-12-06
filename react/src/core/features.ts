import type { GuokitIm, ImFeatures } from '@guokit-dev/im'

const cache = new WeakMap<GuokitIm, { userId: string; promise: Promise<ImFeatures> }>()

/**
 * 站点开关，按 (im, 当前账号) 缓存：`features()` 每次都请求 `GET /me`。
 *
 * 换号即失效（同一个 im 实例可以换号登录，与 Flutter 按实例缓存不同）；失败不缓存，下次再取；
 * 未登录返回 rejected Promise，不同步抛。
 */
export function cachedFeatures(im: GuokitIm): Promise<ImFeatures> {
  const me = im.currentUserId
  if (me === null) return Promise.reject(new Error('未登录'))
  const hit = cache.get(im)
  if (hit && hit.userId === me) return hit.promise
  let promise: Promise<ImFeatures>
  try {
    promise = im.features()
  } catch (e) {
    return Promise.reject(e)
  }
  const entry = { userId: me, promise }
  cache.set(im, entry)
  promise.catch(() => {
    if (cache.get(im) === entry) cache.delete(im)
  })
  return promise
}
