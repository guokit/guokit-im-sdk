import { makeConversation, makeMessage, type ImConversation, type ImMessage } from './models.js'
import type { ImStorage } from './platform/types.js'
import type { Store } from './store.js'

/** 结构变了就加一：键前缀带着它，旧版本的数据自然读不到。 */
const VERSION = 1
/** 会话行最多存这么多（按列表顺序）；冷启动第一次对账总会把列表翻全，存不下的会回来。 */
const MAX_CONVS = 500
/** 只给列表前这么多个会话存消息，每个最多存最近这么多条。小程序单键 1MB、总共 10MB。 */
const MSG_CONVS = 50
const MAX_MSGS = 100
const DEBOUNCE_MS = 800
/** 有的 WebView 里 IndexedDB.open 会一直不回，不能让登录卡在 connecting。 */
const LOAD_TIMEOUT_MS = 3000
/** 附件本体只在内存里，冷启动后重发不了：这几类以外的未确认消息不落盘。 */
const RESTORABLE = new Set(['text', 'location', 'user_card', 'custom'])

interface Meta {
  v: number
  changesCursor: string | null
  recallsCursor: string | null
  conversations: ImConversation[]
  /** 有 `c:<id>` 键的会话。 */
  withMessages: number[]
  pending: ImMessage[]
}

interface ConvEntry {
  synced: number
  messages: ImMessage[]
}

/** 本地路径（`blob:`、小程序临时文件）只在本次运行有效，落盘后界面会优先用它而显示不出来。 */
const noLocalPath = (m: ImMessage): ImMessage => (m.localPath === null ? m : { ...m, localPath: null })

const parse = <T>(raw: string | null): T | null => {
  if (!raw) return null
  try {
    return JSON.parse(raw) as T
  } catch {
    return null
  }
}

/**
 * 一次登录的本地缓存：登录时读一次灌进 Store，之后有变化防抖写回。内存 Store 仍是唯一的工作集，
 * 这里只做快照；读写失败都吞掉，只在内存里照常工作。
 */
export class Persist {
  private timer: ReturnType<typeof setTimeout> | null = null
  private chain: Promise<void> = Promise.resolve()
  /** 键 → 上次写下（或读到）的内容。内容没变不重写；不再需要的 `c:` 键据此删掉。 */
  private written = new Map<string, string>()
  /** 读完之前不写：否则会用空的 Store 盖掉盘上的内容。 */
  private loaded = false
  private closed = false
  private timedOut = false
  private warned = false

  constructor(private storage: ImStorage, private prefix: string, private store: Store) {}

  static prefix(baseUrl: string, userId: string): string {
    return `gkim:${VERSION}:${baseUrl}:${userId}:`
  }

  /**
   * 读上次落盘的内容灌进 Store。读不出、结构不对按没有；读的过程中关掉了就什么也不做。
   * 平台存储挂住时最多等 LOAD_TIMEOUT_MS，超时按没有缓存继续登录，之后才读回来的也不再灌入。
   */
  async load(): Promise<void> {
    let timer: ReturnType<typeof setTimeout> | undefined
    const timeout = new Promise<void>(resolve => (timer = setTimeout(() => {
      this.timedOut = true
      this.warn(new Error('读本地缓存超时'))
      resolve()
    }, LOAD_TIMEOUT_MS)))
    await Promise.race([this.read(), timeout])
    clearTimeout(timer)
    this.loaded = true
  }

  private async read(): Promise<void> {
    try {
      const metaRaw = await this.storage.get(this.key('meta'))
      const meta = parse<Meta>(metaRaw)
      if (!meta || meta.v !== VERSION || !Array.isArray(meta.conversations)) return
      const ids = Array.isArray(meta.withMessages) ? meta.withMessages : []
      const raws = await Promise.all(ids.map(id => this.storage.get(this.key(`c:${id}`)).catch(() => null)))
      if (this.closed || this.timedOut) return

      this.written.set(this.key('meta'), metaRaw!)
      const messages: ImMessage[] = []
      const synced: [number, number][] = []
      ids.forEach((id, i) => {
        const raw = raws[i]
        const e = parse<ConvEntry>(raw)
        if (!e) return
        this.written.set(this.key(`c:${id}`), raw!)
        if (Array.isArray(e.messages)) messages.push(...e.messages.map(m => makeMessage(m)))
        if (e.synced > 0) synced.push([id, e.synced])
      })
      for (const m of meta.pending ?? []) {
        if (!RESTORABLE.has(m.type)) continue
        // 上次退出时还在发的，不知道到底发没发出去：按失败给用户重发，clientMsgId 不变，服务端去重
        messages.push(makeMessage(m.status === 'sending'
          ? { ...m, status: 'failed', errorCode: 'UNKNOWN', errorMessage: '上次退出时没有发完' }
          : m))
      }
      this.store.restore({
        conversations: meta.conversations.map(c => makeConversation(c)),
        messages, synced,
        changesCursor: meta.changesCursor ?? null,
        recallsCursor: meta.recallsCursor ?? null,
      })
    } catch (e) {
      this.warn(e)
    }
  }

  /** 有变化时调：防抖后写回。 */
  schedule(): void {
    if (this.closed || !this.loaded || this.timer) return
    this.timer = setTimeout(() => {
      this.timer = null
      void this.flush()
    }, DEBOUNCE_MS)
  }

  /** 立刻写回（退后台、登出时）。内容在调用这一刻取好，之后 Store 再变不影响这一次。 */
  flush(): Promise<void> {
    this.cancel()
    if (this.closed || !this.loaded) return this.chain
    const ops = this.collect()
    this.chain = this.chain.then(() => this.write(ops))
    return this.chain
  }

  /** 不再写。已经排上的那次照常写完。 */
  close(): void {
    this.closed = true
    this.cancel()
  }

  /** 关闭并删掉这个用户的全部键。 */
  clear(): Promise<void> {
    this.close()
    this.chain = this.chain.then(async () => {
      const keys = new Set(this.written.keys())
      keys.add(this.key('meta'))
      // 还没读完就登出时 written 是空的，从盘上的 meta 找全
      const meta = parse<Meta>(await this.storage.get(this.key('meta')).catch(() => null))
      for (const id of meta?.withMessages ?? []) keys.add(this.key(`c:${id}`))
      for (const k of keys) await this.storage.remove(k).catch(e => this.warn(e))
      this.written.clear()
    })
    return this.chain
  }

  private collect(): [string, string | null][] {
    const convs = this.store.conversations().slice(0, MAX_CONVS)
    const sets: [string, string][] = []
    const withMessages: number[] = []
    for (const c of convs.slice(0, MSG_CONVS)) {
      const messages = this.store.messages(c.id, MAX_MSGS).map(noLocalPath)
      const synced = this.store.syncedSeq(c.id)
      if (!messages.length && !synced) continue
      withMessages.push(c.id)
      sets.push([this.key(`c:${c.id}`), JSON.stringify({ synced, messages } satisfies ConvEntry)])
    }
    const meta: Meta = {
      v: VERSION,
      changesCursor: this.store.changesCursor,
      recallsCursor: this.store.recallsCursor,
      conversations: convs,
      withMessages,
      pending: this.store.allUnconfirmed().filter(m => RESTORABLE.has(m.type)).map(noLocalPath),
    }
    // 先写消息再写 meta，最后删不要的：中途失败时 meta 列着的键都还在
    const keep = new Set(sets.map(e => e[0]))
    const removes: [string, null][] = [...this.written.keys()]
      .filter(k => k.startsWith(this.key('c:')) && !keep.has(k))
      .map(k => [k, null])
    return [...sets, [this.key('meta'), JSON.stringify(meta)], ...removes]
  }

  private async write(ops: [string, string | null][]): Promise<void> {
    for (const [k, v] of ops) {
      if (v !== null && this.written.get(k) === v) continue
      try {
        if (v === null) {
          await this.storage.remove(k)
          this.written.delete(k)
        } else {
          await this.storage.set(k, v)
          this.written.set(k, v)
        }
      } catch (e) {
        this.warn(e) // 多半是超了配额；没写成的下次再试
      }
    }
  }

  private cancel(): void {
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
  }

  private key(name: string): string {
    return this.prefix + name
  }

  private warn(e: unknown): void {
    if (this.warned) return
    this.warned = true
    console.warn('[guokit-im] 本地缓存读写失败，只用内存：', e)
  }
}
