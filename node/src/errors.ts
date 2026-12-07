/**
 * IM 调用失败。`code` 是服务端的字符串错误码（如 `IM_USER_NOT_FOUND`），或 SDK 自己的：
 * `NETWORK`（连不上 / 超时，`httpStatus` 为 0，`cause` 是原错误）、`INTERNAL`（响应不是合法的响应包）、
 * `CALLBACK_INVALID`（回调验签失败）。4xx / 5xx 只看响应包，不算网络错误。
 */
export class ImError extends Error {
  override readonly name = 'ImError'
  readonly code: string
  readonly httpStatus: number

  constructor(code: string, message: string, httpStatus = 0, cause?: unknown) {
    super(message, cause === undefined ? undefined : { cause })
    this.code = code
    this.httpStatus = httpStatus
  }
}
