import type { ImFeatures } from '@guokit-dev/im'

/** 附件走哪个发送方法：sendImage / sendVideo / sendFile。 */
export type MediaKind = 'image' | 'video' | 'file'

// SDK 的 sendImage 只收这四种，sendVideo 只收 mp4 / mov；按 MIME 白名单分，其余（svg、heic、webm…）都当文件
const IMAGE_MIME = new Set(['image/jpeg', 'image/png', 'image/gif', 'image/webp'])
const VIDEO_MIME = new Set(['video/mp4', 'video/quicktime'])

export function classifyFile(file: Blob & { name?: string }): MediaKind {
  const mime = (file.type || '').toLowerCase()
  if (IMAGE_MIME.has(mime)) return 'image'
  if (VIDEO_MIME.has(mime)) return 'video'
  return 'file'
}

/** 预检不通过的原因：`disabled` 站点没开这类（上限为 0）；`tooLarge` 超过 `maxMb`。 */
export interface SizeIssue {
  reason: 'disabled' | 'tooLarge'
  maxMb: number
}

/** 按 `fileMaxMb` / `videoMaxMb` 预检；图片没有上限。通过返回 null。 */
export function checkSize(file: Blob, kind: MediaKind, features: ImFeatures): SizeIssue | null {
  if (kind === 'image') return null
  const maxMb = kind === 'video' ? features.videoMaxMb : features.fileMaxMb
  if (!(maxMb > 0)) return { reason: 'disabled', maxMb: 0 }
  return file.size > maxMb * 1024 * 1024 ? { reason: 'tooLarge', maxMb } : null
}

export interface VideoMeta {
  durationMs: number
  width: number
  height: number
}

/**
 * 用 `<video>` 读视频时长与宽高（sendVideo 必填）。读不出宽高或时长、解码失败、10 秒没结果都返回 null，
 * 调用方改走 sendFile。只能在浏览器里用。
 */
export function readVideoMeta(file: Blob, timeoutMs = 10_000): Promise<VideoMeta | null> {
  return new Promise((resolve) => {
    const url = URL.createObjectURL(file)
    const video = document.createElement('video')
    let done = false
    const finish = (v: VideoMeta | null) => {
      if (done) return
      done = true
      clearTimeout(timer)
      video.onloadedmetadata = null
      video.onerror = null
      video.removeAttribute('src')
      video.load()
      URL.revokeObjectURL(url)
      resolve(v)
    }
    const timer = setTimeout(() => finish(null), timeoutMs)
    video.preload = 'metadata'
    video.muted = true
    video.onloadedmetadata = () => {
      const width = video.videoWidth
      const height = video.videoHeight
      const sec = video.duration
      if (!(width > 0 && height > 0 && Number.isFinite(sec) && sec > 0)) return finish(null)
      finish({ durationMs: Math.round(sec * 1000), width, height })
    }
    video.onerror = () => finish(null)
    video.src = url
  })
}

/**
 * 本地预览用的 objectURL，按 key（clientMsgId）登记与回收。发 Blob 时 SDK 不留本地路径，
 * 上传完成前只能靠它显示；离开聊天页时 `releaseAll()`。
 */
export class ObjectUrlRegistry {
  private entries = new Map<string, { file: Blob; url: string }>()

  /** 登记并返回地址；同一 key 同一文件重复登记返回原地址，换了文件先回收旧的。 */
  register(key: string, file: Blob): string {
    const hit = this.entries.get(key)
    if (hit && hit.file === file) return hit.url
    if (hit) URL.revokeObjectURL(hit.url)
    const url = URL.createObjectURL(file)
    this.entries.set(key, { file, url })
    return url
  }

  get(key: string): string | null {
    return this.entries.get(key)?.url ?? null
  }

  release(key: string): void {
    const hit = this.entries.get(key)
    if (!hit) return
    URL.revokeObjectURL(hit.url)
    this.entries.delete(key)
  }

  /** 和一份 key → 文件 的表对齐（如 ChatController 快照的 `localFiles`）：缺的登记，多出来的回收。 */
  sync(files: Readonly<Record<string, Blob>>): void {
    for (const key of [...this.entries.keys()]) if (!(key in files)) this.release(key)
    for (const [key, file] of Object.entries(files)) this.register(key, file)
  }

  releaseAll(): void {
    for (const { url } of this.entries.values()) URL.revokeObjectURL(url)
    this.entries.clear()
  }
}
