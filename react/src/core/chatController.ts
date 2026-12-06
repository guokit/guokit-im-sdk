import type { GuokitIm, ImConversation, ImFeatures, ImMessage, ImTarget } from '@guokit-dev/im'
import { ListenerSet, type ExternalStore } from './externalStore'
import { cachedFeatures } from './features'

/** 聊天对象三选一：对方 userId、群号、已知会话（从会话列表进来）。 */
export type ChatTarget = { peer: string } | { group: string } | { conversation: ImConversation }

/** 聊天页的不可变快照；任何字段变化都换一个新对象，没变化时 getSnapshot 返回同一引用。 */
export interface ChatSnapshot {
  /** 已确认的按 seq，未确认的（发送中 / 失败 / 被拒）排在后面按 createdAt。 */
  readonly messages: readonly ImMessage[]
  /** 首屏加载中。 */
  readonly loading: boolean
  readonly loadingMore: boolean
  /** 还有更早的消息可以 loadMore。 */
  readonly hasMore: boolean
  /** 单聊对方正在输入。 */
  readonly peerTyping: boolean
  /** 本地会话；还没有会话（没聊过）时为 null，首条发送成功后补上。 */
  readonly conversation: ImConversation | null
  readonly conversationId: number | null
  /** 已退群、被移出或群已解散：输入区禁用。 */
  readonly quit: boolean
  /** 对方已读到的 seq；null = 站点没开已读回执、群聊或客服会话，不显示已读 / 未读。 */
  readonly peerReadSeq: number | null
  /** 站点开关；没取到前为 null。 */
  readonly features: ImFeatures | null
  /** 上传进度（0–1），按 clientMsgId；`null` = 总大小未知（不显示百分比）。发送结束即移除。 */
  readonly progress: Readonly<Record<string, number | null>>
  /** 本设备发出的图片原文件，按 clientMsgId；SDK 发 Blob 时不留本地路径，UI 用它生成 objectURL 做预览。 */
  readonly localFiles: Readonly<Record<string, Blob>>
}

/** 「+」菜单宿主扩展项要的目标信息（结构同 UI 层的 `ImChatTarget`）。 */
export interface ChatTargetInfo {
  peerId: string | null
  groupId: string | null
  conversationId: number | null
  /** 群聊为空串。 */
  to: string
}

/**
 * 一个聊天窗口的状态：消息、翻页、对方正在输入、会话（已读位置、群资料）、上传进度。
 * 对应 Flutter `ImChatController`（不含锚点模式）。
 *
 * 生命周期：`new` → `start()` → … → `dispose()`。构造不碰 SDK；参数不对同步抛 TypeError。
 */
export class ChatController implements ExternalStore<ChatSnapshot> {
  static readonly pageSize = 30

  readonly peerId: string | null
  readonly groupId: string | null

  private conv: ImConversation | null
  private byClient = new Map<string, ImMessage>()
  private sorted: readonly ImMessage[] | null = null
  private snap: ChatSnapshot | null = null
  private offs: (() => void)[] = []
  private listeners = new ListenerSet()
  private newListeners = new Set<(m: ImMessage) => void>()
  private started = false
  private disposed = false
  private historyLoaded = false
  private active = true

  private loading = true
  private loadingMore = false
  private hasMore = true
  private peerTyping = false
  private features: ImFeatures | null = null
  private progress: Readonly<Record<string, number | null>> = {}
  private localFiles: Readonly<Record<string, Blob>> = {}
  /** 发出去、还没从 messageUpdated 认领到 clientMsgId 的图片，按调用顺序。 */
  private awaiting: Blob[] = []

  constructor(
    readonly im: GuokitIm,
    target: ChatTarget,
  ) {
    let peerId: string | null = null
    let groupId: string | null = null
    let conv: ImConversation | null = null
    if ('conversation' in target) {
      conv = target.conversation
      groupId = conv?.group?.groupId ?? null
      peerId = groupId === null ? (conv?.peer?.userId ?? null) : null
    } else if ('group' in target) {
      groupId = target.group
    } else {
      peerId = target.peer
    }
    if (!peerId && !groupId) throw new TypeError('聊天对象不能为空：peer、group 须为非空字符串，conversation 须有 peer 或 group')
    this.peerId = peerId
    this.groupId = groupId
    this.conv = conv
  }

  get isGroup(): boolean {
    return this.groupId !== null
  }

  get conversationId(): number | null {
    return this.conv?.id ?? null
  }

  /** `send*` 的目标参数。 */
  get sendTarget(): ImTarget {
    return this.groupId !== null ? { groupId: this.groupId } : this.peerId!
  }

  get target(): ChatTargetInfo {
    return { peerId: this.peerId, groupId: this.groupId, conversationId: this.conversationId, to: this.peerId ?? '' }
  }

  // ---------------- 订阅 ----------------

  subscribe = (fn: () => void): (() => void) => this.listeners.add(fn)

  getSnapshot = (): ChatSnapshot => (this.snap ??= this.buildSnapshot())

  /** 有新消息进来（对方的、或本人在别的设备发的）；页面据此决定是否滚到底。返回取消函数。 */
  onNewMessage(fn: (m: ImMessage) => void): () => void {
    this.newListeners.add(fn)
    return () => void this.newListeners.delete(fn)
  }

  private buildSnapshot(): ChatSnapshot {
    const c = this.conv
    return {
      messages: (this.sorted ??= [...this.byClient.values()].sort(compare)),
      loading: this.loading,
      loadingMore: this.loadingMore,
      hasMore: this.hasMore,
      peerTyping: this.peerTyping,
      conversation: c,
      conversationId: c?.id ?? null,
      quit: c?.group?.quit ?? false,
      peerReadSeq: this.isGroup || c?.type === 'service' ? null : (c?.peerReadSeq ?? null),
      features: this.features,
      progress: this.progress,
      localFiles: this.localFiles,
    }
  }

  private notify(): void {
    if (this.disposed) return
    this.snap = null
    this.listeners.notify()
  }

  // ---------------- 加载 ----------------

  /** 挂上 SDK 事件并加载首屏。重复调用无效。 */
  async start(): Promise<void> {
    if (this.started || this.disposed) return
    this.started = true
    const im = this.im
    this.offs.push(
      im.on('newMessage', (m) => this.onMessage(m, true)),
      im.on('messageUpdated', (m) => this.onMessage(m, false)),
      im.on('conversations', (list) => this.onConversations(list)),
      im.on('sendProgress', (p) => {
        if (!this.byClient.has(p.clientMsgId)) return
        this.progress = { ...this.progress, [p.clientMsgId]: p.total > 0 ? p.sent / p.total : null }
        this.notify()
      }),
      im.on('typing', (t) => {
        if (!this.isGroup && t.conversationId === this.conversationId && this.peerTyping !== t.active) {
          this.peerTyping = t.active
          this.notify()
        }
      }),
    )
    cachedFeatures(im).then(
      (f) => {
        this.features = f
        this.notify()
      },
      () => {},
    )

    try {
      this.conv ??= this.isGroup ? im.conversationWithGroup(this.groupId!) : im.conversationWith(this.peerId!)
      if (this.conv === null) {
        // 还没有会话：显示本地未确认消息，首条发送成功后再拉历史
        this.merge(this.isGroup ? im.pendingToGroup(this.groupId!) : im.pendingTo(this.peerId!))
        this.hasMore = false
      } else {
        await this.loadLatest()
      }
    } catch {
      this.hasMore = false
    }
    if (this.disposed) return
    this.loading = false
    this.notify()
  }

  private async loadLatest(): Promise<void> {
    const id = this.conversationId!
    this.historyLoaded = true
    const list = await this.im.messages(id, { limit: ChatController.pageSize })
    if (this.disposed) return
    this.merge(list)
    // 最新一页末尾附带未确认消息，只数已确认的
    this.hasMore = list.filter((m) => m.seq !== null).length >= ChatController.pageSize
    this.markRead()
  }

  /** 滚到顶时调：用最早一条**已确认**的消息作 before 再取一页。失败留着 hasMore，下次再试。 */
  async loadMore(): Promise<void> {
    const id = this.conversationId
    if (this.loadingMore || !this.hasMore || id === null || this.disposed) return
    const first = this.getSnapshot().messages.find((m) => m.seq !== null)
    if (!first) {
      this.hasMore = false
      this.notify()
      return
    }
    this.loadingMore = true
    this.notify()
    try {
      const list = await this.im.messages(id, { before: first, limit: ChatController.pageSize })
      if (this.disposed) return
      this.merge(list)
      this.hasMore = list.length >= ChatController.pageSize
    } catch {
      // 留着 hasMore
    }
    this.loadingMore = false
    this.notify()
  }

  // ---------------- 事件 ----------------

  private belongs(m: ImMessage): boolean {
    const id = this.conversationId
    if (id !== null && m.conversationId === id) return true
    if (this.groupId !== null) return m.groupId !== null && m.groupId.toLowerCase() === this.groupId.toLowerCase()
    return m.groupId === null && (m.from === this.peerId || m.to === this.peerId)
  }

  private onMessage(m: ImMessage, fresh: boolean): void {
    if (this.disposed || !this.belongs(m)) return
    const cid = m.clientMsgId
    if (m.status !== 'sending' && cid in this.progress) {
      const rest = { ...this.progress }
      delete rest[cid]
      this.progress = rest
    }
    // 认领本页刚发出的图片：SDK 在 send* 里同步建「发送中」消息，事件按调用顺序到达
    if (m.isSelf && m.type === 'image' && m.status === 'sending' && !(cid in this.localFiles) && this.awaiting.length) {
      this.localFiles = { ...this.localFiles, [cid]: this.awaiting.shift()! }
    }
    this.merge([m])
    this.adopt(m.conversationId)
    if (fresh) {
      if (!m.isSelf) this.peerTyping = false
      this.markRead()
    }
    this.notify()
    if (fresh) for (const fn of [...this.newListeners]) fn(m)
  }

  /** 还没有会话时，首条消息发送成功后从消息里拿会话 id，再拉历史、标已读。 */
  private adopt(id: number | null): void {
    if (id === null || this.conversationId !== null) return
    let c: ImConversation | null = null
    try {
      // 按对方 / 群号查本地（只读 store，不像 conversations() 那样触发对账）；还没同步到就等 conversations 事件
      c = this.isGroup ? this.im.conversationWithGroup(this.groupId!) : this.im.conversationWith(this.peerId!)
    } catch {
      return
    }
    if (!c || c.id !== id) return
    this.conv = c
    if (!this.historyLoaded) this.loadLatest().then(() => this.notify(), () => {})
  }

  private onConversations(list: ImConversation[]): void {
    const id = this.conversationId
    const gid = this.groupId?.toLowerCase()
    for (const c of list) {
      const hit =
        id !== null
          ? c.id === id
          : gid !== undefined
            ? c.group?.groupId.toLowerCase() === gid
            : c.group === null && c.peer?.userId === this.peerId
      if (!hit) continue
      if (c === this.conv) return // store 里没变的会话引用不变
      const first = this.conv === null
      this.conv = c
      if (first && !this.historyLoaded && !this.loading) this.loadLatest().then(() => this.notify(), () => {})
      this.notify()
      return
    }
  }

  private merge(list: Iterable<ImMessage>): void {
    for (const m of list) this.byClient.set(m.clientMsgId, m)
    this.sorted = null
  }

  private markRead(): void {
    const id = this.conversationId
    if (id === null || !this.active || this.disposed) return
    try {
      this.im.markRead(id).catch(() => {})
    } catch {
      // 竞态下刚好登出
    }
  }

  /** 页面前后台切换时调（如 visibilitychange）；回到前台补一次已读。 */
  setActive(active: boolean): void {
    this.active = active
    if (active) this.markRead()
  }

  /** 单聊输入变化时调（SDK 按 3 秒节流）；群聊服务端不支持，不发。 */
  typing(): void {
    const id = this.conversationId
    if (this.isGroup || id === null) return
    try {
      this.im.sendTyping(id).catch(() => {})
    } catch {
      // 未登录
    }
  }

  // ---------------- 发送 ----------------
  //
  // 发送失败不抛，看返回消息的 status（failed 可 resend，rejected 只显示原因）与 errorCode。
  // 参数不对、未登录时 SDK 同步抛，这里变成 rejected Promise。

  private track(m: ImMessage): ImMessage {
    this.onMessage(m, false)
    return m
  }

  /** 发文字；at 只在群里有效（`@all` 为所有人）。 */
  async sendText(text: string, at?: readonly string[]): Promise<ImMessage> {
    const opts = at && at.length ? { at: [...at] } : {}
    return this.track(await this.im.sendText(this.sendTarget, text, opts))
  }

  /** 发图（JPEG / PNG / GIF / WebP）；原文件留在快照 `localFiles` 里做预览。 */
  async sendImage(file: Blob): Promise<ImMessage> {
    this.awaiting.push(file)
    let m: ImMessage
    try {
      m = await this.im.sendImage(this.sendTarget, file)
    } finally {
      const i = this.awaiting.indexOf(file)
      if (i >= 0) this.awaiting.splice(i, 1)
    }
    if (!(m.clientMsgId in this.localFiles)) this.localFiles = { ...this.localFiles, [m.clientMsgId]: file }
    return this.track(m)
  }

  /** 发视频（mp4 / mov）；时长与宽高必填（用 media 的 readVideoMeta 读），越界 SDK 抛 RangeError。 */
  async sendVideo(file: Blob, meta: { durationMs: number; width: number; height: number }): Promise<ImMessage> {
    const { durationMs, width, height } = meta
    return this.track(await this.im.sendVideo(this.sendTarget, file, { durationMs, width, height }))
  }

  /** 发文件；name 不传取 File.name（要带扩展名）。 */
  async sendFile(file: Blob, name?: string): Promise<ImMessage> {
    return this.track(await this.im.sendFile(this.sendTarget, file, name ? { name } : {}))
  }

  /** 重发 failed 的消息；rejected 等其他状态不调 SDK，直接 reject。 */
  async resend(m: ImMessage): Promise<ImMessage> {
    if (m.status !== 'failed') throw new TypeError('只能重发 failed 的消息')
    return this.track(await this.im.resend(m))
  }

  /** 撤回自己发的一条；没开启、超时限抛 ImApiError（直接显示 message）。成功后列表随 messageUpdated 更新。 */
  async recall(m: ImMessage): Promise<void> {
    await this.im.recall(m)
  }

  dispose(): void {
    if (this.disposed) return
    this.disposed = true
    this.offs.forEach((f) => f())
    this.offs = []
    this.listeners.clear()
    this.newListeners.clear()
  }
}

function compare(a: ImMessage, b: ImMessage): number {
  const sa = a.seq
  const sb = b.seq
  if (sa !== null && sb !== null) return sa - sb
  if (sa !== null) return -1
  if (sb !== null) return 1
  return a.createdAt - b.createdAt
}
