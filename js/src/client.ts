import { ImApi, type Raw } from './api.js'
import { Emitter } from './emitter.js'
import { isKickedOut } from './errors.js'
import { FriendBook } from './friends.js'
import {
  friendRequestFromServer, messageFromServer,
  type ImAddFriendResult, type ImBlockItem, type ImUserSearchResult, type ImConnectionState, type ImConversation, type ImCsState, type ImFeatures,
  type ImFriend, type ImFriendAddPolicy, type ImFriendGroup, type ImFriendRequest, type ImGroup, type ImGroupChange,
  type ImGroupMember, type ImGroupRole, type ImGroupSkipped, type ImMessage, type ImReportReason,
  type ImReportResult, type ImSearchResult, type ImSendProgress, type ImTarget, type ImToken, type ImTyping,
} from './models.js'
import { browserPlatform, isBrowser } from './platform/browser.js'
import type { ImFile, ImPlatform, NetworkChange } from './platform/types.js'
import { CODE_KICKED, CODE_TOKEN_INVALID, createRealtime, webSocketUrl, type Realtime, type RealtimeFactory } from './realtime.js'
import { Persist } from './persist.js'
import { Sender } from './sender.js'
import { Store } from './store.js'
import { Sync } from './sync.js'
import { TokenManager } from './token.js'

export interface ImConfig {
  /** IM 服务地址，如 `https://im.example.com`。 */
  baseUrl: string
  /** 向自家后端取 IM 令牌，原样返回签令牌接口的 `{ token, expires_at }`。用户已封禁 / 登出时抛 `ImKickedOutError`。 */
  tokenProvider: () => Promise<ImToken> | ImToken
  /** 平台：uni-app 传 `uniPlatform(uni)`，微信原生小程序传 `uniPlatform(wx)`，浏览器不传。 */
  platform?: ImPlatform
  /**
   * 本地缓存落盘（浏览器 IndexedDB，uni-app / 小程序本地存储），默认开。冷启动先显示上次的会话与最近消息，
   * 没发出去的文本类消息变成失败可重发。传 false 只用内存。
   */
  cache?: boolean
}

export interface ImEvents {
  /** 新入库的消息：别人发来的，以及本人在其他设备发的。没打开过（没调过 messages()）的老会话在离线期间来的消息只更新列表，不走这里。 */
  newMessage: ImMessage
  /** 本地消息变化：新建「发送中」、到终态、附件换新链接、变成已撤回。 */
  messageUpdated: ImMessage
  /** 会话列表快照，置顶在前。 */
  conversations: ImConversation[]
  totalUnread: number
  connection: ImConnectionState
  /** 被封禁或踢下线，SDK 已停止重连，请走登出。 */
  kickedOut: undefined
  typing: ImTyping
  sendProgress: ImSendProgress
  /** 有人向我发了好友申请。 */
  friendRequest: ImFriendRequest
  /** 好友快照（按 userId 升序）：推送、本设备操作、对账后都会发。 */
  friendsChanged: ImFriend[]
  /** 分组有增删改，请重拉 friendGroups()。 */
  friendGroupsChanged: undefined
  /** 收到群变动消息（`group_tip`）：本地会话的群信息已就地更新，群资料、成员页按需重拉。 */
  groupChanged: ImGroupChange
}

/** 换令牌重连的上限，连上或主动 login 后清零：防止 provider 一直给坏令牌时死循环。 */
const MAX_AUTH_RETRIES = 2
/** 小程序离开这么久再回来，连接多半已断，直接丢掉重连。 */
const AWAY_MS = 10_000
const TYPING_THROTTLE = 3000

/** 一次登录的全部状态。登出整套作废：换号后旧账号的在途请求、回调都落不到新账号上。 */
interface Session {
  me: string
  store: Store
  tokens: TokenManager
  api: ImApi
  sync: Sync
  sender: Sender
  friends: FriendBook
  persist: Persist | null
  rt: Realtime | null
  rtToken: string | null
  kicked: boolean
  authRetries: number
  /** 本次登录已上报的已读。不能只看 readSeq：一键清未读会把它推满，之后打开聊天也要上报对方才看得到「已读」。 */
  reportedRead: Map<number, number>
  typingTimers: Map<number, ReturnType<typeof setTimeout>>
  typingSent: Map<number, number>
  hiddenAt: number | null
  offs: (() => void)[]
}

export class GuokitIm {
  private emitter = new Emitter<ImEvents>()
  private platform: ImPlatform
  private base: string
  private s: Session | null = null
  private state: ImConnectionState = 'disconnected'
  private unread = 0
  private disposed = false

  /** 测试注入用。 */
  protected realtimeFactory: RealtimeFactory = createRealtime

  constructor(private config: ImConfig) {
    if (!/^https?:\/\//.test(config?.baseUrl ?? '')) throw new TypeError('baseUrl 须以 http:// 或 https:// 开头')
    if (typeof config.tokenProvider !== 'function') throw new TypeError('缺少 tokenProvider')
    if (!config.platform && !isBrowser()) {
      throw new Error('当前不是浏览器，请传 platform：uni-app 用 uniPlatform(uni)，微信原生小程序用 uniPlatform(wx)')
    }
    this.platform = config.platform ?? browserPlatform()
    this.base = config.baseUrl.replace(/\/+$/, '')
  }

  // ---------------- 状态与事件 ----------------

  get currentUserId(): string | null {
    return this.s?.me ?? null
  }

  /** 各非免打扰会话未读之和。 */
  get totalUnread(): number {
    return this.unread
  }

  get connectionState(): ImConnectionState {
    return this.state
  }

  /** 监听事件，返回取消函数。事件在下一拍投递。 */
  on<K extends keyof ImEvents>(event: K, fn: (payload: ImEvents[K]) => void): () => void {
    return this.emitter.on(event, fn)
  }

  private emit<K extends keyof ImEvents>(s: Session, event: K, payload: ImEvents[K]): void {
    if (event === 'newMessage' || event === 'messageUpdated') s.persist?.schedule()
    this.emitter.emit(event, payload, () => this.s === s)
  }

  // ---------------- 登录 / 登出 ----------------

  /**
   * 取令牌 → 连接，连上后自动对账（不等它完成）。取令牌失败不抛：被踢走 kickedOut，其余报 disconnected。
   * 同一用户已断开时再调一次即重连。
   */
  async login(userId: string): Promise<void> {
    if (this.disposed) throw new Error('已 dispose')
    if (!userId || typeof userId !== 'string') throw new TypeError('userId 须为非空字符串')
    if (this.s && (this.s.me !== userId || this.s.kicked)) this.logout()
    let s = this.s
    if (s) {
      if (this.state !== 'disconnected') return
      s.authRetries = 0
    } else {
      s = this.open(userId)
      if (s.persist) {
        // 先占住 connecting：读缓存期间再调 login 不会重复连
        this.setState('connecting')
        await s.persist.load()
        if (this.s !== s) return
        this.snapshot(s, true)
      }
    }
    await this.connect(s)
  }

  /**
   * 断开连接、清令牌。本地缓存默认留着，下次同一用户登录先显示；`clearCache: true` 时删掉该用户的本地缓存
   * （公共电脑上退出用）。不管哪种，没发出去的图片、语音、文件、视频都会丢。
   */
  logout(opts: { clearCache?: boolean } = {}): void {
    const s = this.s
    if (!s) return
    if (s.persist) {
      if (opts.clearCache) void s.persist.clear()
      else {
        void s.persist.flush()
        s.persist.close()
      }
    }
    this.s = null
    s.offs.forEach(f => f())
    s.typingTimers.forEach(t => clearTimeout(t))
    s.sync.close()
    s.friends.close()
    s.api.close()
    s.tokens.clear()
    s.rt?.close()
    s.rt = null
    if (this.unread !== 0) {
      this.unread = 0
      this.emitter.emit('totalUnread', 0)
    }
    this.setState('disconnected')
  }

  /** 登出（保留本地缓存）并移除全部监听，之后不能再用。 */
  dispose(): void {
    this.logout()
    this.disposed = true
    this.emitter.clear()
  }

  /** 平台自己监听不到回前台时，由接入方在 App 回到前台时调（如 App.vue 的 onShow）。 */
  foreground(): void {
    if (this.s) this.resume(this.s, true)
  }

  private open(me: string): Session {
    const store = new Store()
    const tokens = new TokenManager(this.config.tokenProvider)
    const api = new ImApi(this.base, tokens, this.platform)
    const sync = new Sync(api, store, me, {
      onNewMessage: m => {
        if (!m.isSelf) this.stopTyping(s, m.conversationId!, m.from)
        this.emit(s, 'newMessage', m)
      },
      onMessageUpdated: m => this.emit(s, 'messageUpdated', m),
      onChanged: () => this.snapshot(s),
      onError: e => isKickedOut(e) && this.kick(s),
      onTyping: (id, from, ttl) => this.showTyping(s, id, from, ttl),
      onFriendPush: ev => this.onFriendPush(s, ev),
      onGroupTip: m => this.emit(s, 'groupChanged', {
        conversationId: m.conversationId!, groupId: m.groupId ?? '', action: String(m.content.action ?? ''),
        operator: String(m.content.operator ?? ''), targets: Array.isArray(m.content.targets) ? m.content.targets : [], message: m,
      }),
    })
    const sender = new Sender(api, store, sync, this.platform, me, {
      onUpdated: m => this.emit(s, 'messageUpdated', m),
      onSnapshot: () => this.snapshot(s),
      onKickedOut: () => this.kick(s),
      onProgress: p => this.emit(s, 'sendProgress', p),
      closed: () => this.s !== s,
    })
    const friends = new FriendBook(api, store, {
      onFriends: list => this.emit(s, 'friendsChanged', list),
      onConversations: () => this.snapshot(s),
      onError: () => this.kick(s),
    })
    const storage = this.config.cache === false ? undefined : this.platform.storage
    const persist = storage ? new Persist(storage, Persist.prefix(this.base, me), store) : null
    const s: Session = {
      me, store, tokens, api, sync, sender, friends, persist, rt: null, rtToken: null, kicked: false, authRetries: 0,
      reportedRead: new Map(), typingTimers: new Map(), typingSent: new Map(), hiddenAt: null, offs: [],
    }
    this.s = s
    s.offs.push(
      this.platform.onVisibility(v => this.onVisibility(s, v)),
      this.platform.onNetwork(c => this.onNetwork(s, c)),
    )
    this.snapshot(s, true)
    return s
  }

  // ---------------- 会话与消息 ----------------

  /** 先返回本地快照，同时在后台对一次账（结果走 conversations 事件）。 */
  conversations(): ImConversation[] {
    const s = this.session()
    void s.sync.reconcile()
    return s.store.conversations()
  }

  /** 只查本地。null 可能是还没会话，也可能是还没同步到；聊天页照样可以直接发消息。 */
  conversationWith(peerId: string): ImConversation | null {
    return this.session().store.conversationByPeer(peerId)
  }

  /** 只查本地的群会话。 */
  conversationWithGroup(groupId: string): ImConversation | null {
    return this.session().store.conversationByGroup(groupId)
  }

  /** 发给对方的未确认消息（发送中 / 失败 / 被拒收）。已有会话时 messages() 的最新一页已带上它们。 */
  pendingTo(peerId: string): ImMessage[] {
    return this.session().store.unconfirmed(peerId).sort(byCreated)
  }

  /** 发到群里的未确认消息。 */
  pendingToGroup(groupId: string): ImMessage[] {
    return this.session().store.unconfirmedToGroup(groupId).sort(byCreated)
  }

  /**
   * 按 seq 升序的一页，本地优先，不连续或不足时从服务端补。
   * 不传 before / after（或 before 给未确认消息）是最新一页，末尾附上未确认消息；传了 before 是更早的，不含未确认消息。
   * 传 after 是这条之后**最早**的一页（不含未确认消息），配合 searchMessages 的命中往后翻；返回空表示已到最新。
   * before 与 after 同传、after 是未确认消息（seq 为 null）同步抛 TypeError。
   */
  messages(conversationId: number, opts: { before?: ImMessage | null; after?: ImMessage | null; limit?: number } = {}): Promise<ImMessage[]> {
    if (opts.before && opts.after) throw new TypeError('before 与 after 只能传一个')
    if (opts.after && opts.after.seq === null) throw new TypeError('after 不能是未确认的消息')
    return this.messagesImpl(conversationId, opts)
  }

  private async messagesImpl(conversationId: number, opts: { before?: ImMessage | null; after?: ImMessage | null; limit?: number }): Promise<ImMessage[]> {
    const s = this.session()
    const limit = opts.limit ?? 30
    return this.run(s, async () => {
      const { store, api, sync } = s
      const conv = store.conversation(conversationId)
      const firstSeq = (conv?.clearSeq ?? 0) + 1 // 清空后能看到的第一条
      const beforeSeq = opts.before?.seq

      if (opts.after) {
        // 本地从 start+1 起连续满一页才直接用；不凭本地 maxSeq 判「到最新」（可能是旧值），以服务端返回空为准。
        const start = Math.max(opts.after.seq!, firstSeq - 1)
        const local = store.messages(conversationId, limit, undefined, start)
        if (local.length >= limit && local[0].seq === start + 1 && isComplete(local, limit, firstSeq)) return local
        sync.ingest(conversationId, (await api.messages(conversationId, { afterSeq: start, limit })).items, false)
        return store.messages(conversationId, limit, undefined, start)
      }

      if (beforeSeq) {
        if (beforeSeq <= firstSeq) return []
        const local = store.messages(conversationId, limit, beforeSeq)
        if (isComplete(local, limit, firstSeq, beforeSeq)) return local
        sync.ingest(conversationId, (await api.messages(conversationId, { beforeSeq, limit })).items, false)
        return store.messages(conversationId, limit, beforeSeq)
      }

      let fetched = false
      let latest = false
      const fetchLatest = async () => {
        fetched = latest = true
        const { items } = await api.messages(conversationId, { limit })
        sync.ingest(conversationId, items, false)
        if (store.syncedSeq(conversationId) > 0) return
        // 清空过、之后没有新消息的会话是空页：起点就是清空到的位置
        store.setSyncedSeq(conversationId, items.length ? items[items.length - 1].seq : firstSeq - 1)
      }
      const synced = store.syncedSeq(conversationId)
      if (synced === 0) await fetchLatest()
      else if (conv && synced < conv.maxSeq) {
        fetched = true
        await sync.pullAfter(conversationId, synced, false)
      }
      let local = store.messages(conversationId, limit)
      if (!latest && !isComplete(local, limit, firstSeq)) {
        await fetchLatest()
        local = store.messages(conversationId, limit)
      }
      const now = store.conversation(conversationId)
      const pending = now?.group ? store.unconfirmedToGroup(now.group.groupId).sort(byCreated)
        : now?.peer ? store.unconfirmed(now.peer.userId).sort(byCreated) : []
      if (fetched) this.snapshot(s)
      return [...local, ...pending]
    })
  }

  /**
   * 按关键词搜本人能看到的消息：文字、文件名、位置的地点名与地址、custom 的 desc（接入文档 §5.19）。新的在前；
   * 传 conversationId 只搜这个会话。翻页把上次的 nextCursor 传回来。撤回的、清空前的不会出现。
   * **结果不写进本地消息库**（中间缺着的消息会打乱补拉起点）；点结果跳上下文用 messages(id, { before: message }) 与 messages(id, { after: message })。
   */
  searchMessages(keyword: string, opts: { conversationId?: number; cursor?: string | null; limit?: number } = {}): Promise<ImSearchResult> {
    const s = this.session()
    return this.run(s, async () => {
      const r = await s.api.searchMessages(keyword, opts)
      const items = r.items.map((it) => {
        const conversation = s.store.conversation(it.conversation_id) ?? null
        return { conversation, message: messageFromServer(it.message, s.me, conversation?.peer?.userId) }
      })
      return { items, nextCursor: r.nextCursor }
    })
  }

  /** 标已读到会话当前最大 seq。打开会话、会话打开着时收到新消息都要调：对方的「已读」只由它推进。 */
  async markRead(conversationId: number): Promise<void> {
    const s = this.session()
    const conv = s.store.conversation(conversationId)
    if (!conv || (conv.readSeq >= conv.maxSeq && (s.reportedRead.get(conversationId) ?? 0) >= conv.maxSeq)) return
    await this.run(s, async () => {
      const r = await s.api.markRead(conversationId, conv.maxSeq)
      s.reportedRead.set(conversationId, conv.maxSeq)
      s.store.setReadSeq(conversationId, r.readSeq, r.readCseq)
      this.snapshot(s)
    })
  }

  /** 一键清全部未读。 */
  async markAllRead(): Promise<void> {
    const s = this.session()
    await this.run(s, async () => {
      await s.api.markAllRead()
      s.store.markAllRead()
      this.snapshot(s)
    })
  }

  /** 置顶最多 50 个，超出抛 ImApiError。多端同步。 */
  setPinned(conversationId: number, pinned: boolean): Promise<void> {
    return this.change(api => api.setSettings(conversationId, { pinned }))
  }

  setMuted(conversationId: number, muted: boolean): Promise<void> {
    return this.change(api => api.setSettings(conversationId, { muted }))
  }

  /** 清空本人这一侧的记录，会话留在列表。 */
  clearConversation(conversationId: number): Promise<void> {
    return this.change(api => api.clearConversation(conversationId))
  }

  /** 删除会话（含本人这一侧的记录）。之后有新消息时会重新出现，只能看到新消息。 */
  deleteConversation(conversationId: number): Promise<void> {
    return this.change(api => api.deleteConversation(conversationId))
  }

  private async change(request: (api: ImApi) => Promise<Raw>): Promise<void> {
    const s = this.session()
    await this.run(s, async () => s.sync.applySettings(await request(s.api)))
  }

  /** 撤回自己发的一条。没开启、超过时限抛 ImApiError（IM_RECALL_NOT_ALLOWED，直接显示 message）。 */
  recall(message: ImMessage): Promise<void> {
    const s = this.session()
    const id = message.id
    if (id === null || message.from !== s.me) throw new TypeError('只能撤回自己已发送的消息')
    return this.run(s, async () => s.sync.applyRecall(await s.api.recall(id)))
  }

  /** 输入框内容变化时调即可，按会话 3 秒节流，失败静默。 */
  async sendTyping(conversationId: number): Promise<void> {
    const s = this.session()
    if (Date.now() - (s.typingSent.get(conversationId) ?? 0) < TYPING_THROTTLE) return
    s.typingSent.set(conversationId, Date.now())
    await this.run(s, () => s.api.typing(conversationId)).catch(() => {})
  }

  /** 站点开关：能不能撤回、显不显示对方已读、能发多大的文件与视频。登录后取一次即可。 */
  features(): Promise<ImFeatures> {
    const s = this.session()
    return this.run(s, () => s.api.features())
  }

  async block(userId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.block(userId))
  }

  async unblock(userId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.unblock(userId))
  }

  blocks(opts: { offset?: number; limit?: number } = {}): Promise<{ items: ImBlockItem[]; hasMore: boolean }> {
    const s = this.session()
    return this.run(s, () => s.api.blocks(opts.offset, opts.limit))
  }

  /**
   * 「添加朋友」查人：q 是对方完整的账号（user_id）或搜索号，大小写不敏感，先去掉首尾空白，不做昵称模糊搜索。
   * 没找到返回 null；封禁、已注销的用户与网页访客也当搜不到。
   * 每人每分钟 20 次、每天 300 次，超出抛 IM_RATE_LIMITED 的 ImApiError。服务端 ≥ v1.30.0。
   */
  searchUser(q: string): Promise<ImUserSearchResult | null> {
    const s = this.session()
    return this.run(s, () => s.api.searchUser(q.trim()))
  }

  /**
   * 举报用户。messageIds 是对方发的消息 id（最多 10 条，同一会话），作证据存快照；block 为 true 时同时拉黑。
   * 对同一个人已有待处理的举报时返回原单（duplicated 为 true）。每人每天最多新建 20 张，超出是 IM_RATE_LIMITED。
   */
  report(
    target: string,
    reason: ImReportReason,
    opts: { detail?: string; messageIds?: number[]; block?: boolean } = {},
  ): Promise<ImReportResult> {
    const s = this.session()
    return this.run(s, () => s.api.report(target, reason, opts.detail, opts.messageIds, opts.block))
  }

  // ---------------- 好友 ----------------
  //
  // 好友只缓存在内存：冷启动为空，调过 friends() 后每次连上全量重拉一次（最多 6 个请求）。

  /** 先返回内存快照（按 userId 升序），同时在后台全量对账（结果走 friendsChanged 事件）。 */
  friends(): ImFriend[] {
    const s = this.session()
    s.friends.used = true
    void s.friends.reconcile()
    return s.friends.snapshot()
  }

  /** 只查内存缓存。 */
  friend(userId: string): ImFriend | null {
    return this.session().friends.get(userId)
  }

  /** box：in 收到的（默认）、out 发出的；按最近更新时间倒序。待处理超过 30 天显示为 expired。 */
  friendRequests(box: 'in' | 'out' = 'in', opts: { cursor?: string | null; limit?: number } = {}): Promise<{ items: ImFriendRequest[]; nextCursor: string | null }> {
    const s = this.session()
    return this.run(s, () => s.api.friendRequests(box, opts.cursor, opts.limit))
  }

  /**
   * 加好友。friend：已经是或直接成为好友；pending：已发申请。
   * 被对方拉黑 IM_BLOCKED、对方不允许加 IM_FRIEND_ADD_DENIED、每天 50 条超出 IM_RATE_LIMITED，都抛 ImApiError。
   * 从聊天里的个人名片加时传 cardMessageId（那条名片消息的 id），申请里会记推荐人；名片无效（撤回、不在会话里、不是这个人）抛 VALIDATION。
   */
  addFriend(target: string, message = '', opts: { cardMessageId?: number } = {}): Promise<ImAddFriendResult> {
    const s = this.session()
    const card = opts.cardMessageId
    if (card !== undefined && !(Number.isInteger(card) && card > 0)) throw new TypeError('cardMessageId 须为正整数')
    return this.run(s, async () => {
      const r = await s.api.addFriend(target, message || undefined, card)
      if (r.status === 'friend' && s.friends.used) void s.friends.reconcile() // 推送会到，这里兜底
      return r
    })
  }

  /** 同意申请，返回新好友。 */
  acceptFriend(requestId: number): Promise<ImFriend> {
    const s = this.session()
    return this.run(s, async () => {
      const f = await s.api.acceptFriend(requestId)
      await s.friends.apply('added', f)
      return f
    })
  }

  /** 拒绝申请，不通知对方。 */
  async rejectFriend(requestId: number): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.rejectFriend(requestId))
  }

  /** 删除好友，只删我这一侧（对方列表里我还在）。 */
  async deleteFriend(target: string): Promise<void> {
    const s = this.session()
    await this.run(s, async () => {
      await s.api.deleteFriend(target)
      const f = s.friends.get(target)
      await s.friends.apply('removed', f ?? { userId: target, nickname: '', avatarUrl: '', remark: '', groupIds: [], mutual: false, createdAt: 0 })
    })
  }

  /** 改备注与分组：不传不改，remark 传空串清空，groupIds 传空数组移出全部分组。 */
  setFriend(target: string, patch: { remark?: string; groupIds?: number[] }): Promise<ImFriend> {
    const s = this.session()
    return this.run(s, async () => {
      const f = await s.api.setFriend(target, { remark: patch.remark, group_ids: patch.groupIds })
      await s.friends.apply('updated', f)
      return f
    })
  }

  friendGroups(): Promise<ImFriendGroup[]> {
    const s = this.session()
    return this.run(s, () => s.api.friendGroups())
  }

  createFriendGroup(name: string): Promise<ImFriendGroup> {
    const s = this.session()
    return this.run(s, () => s.api.createFriendGroup(name))
  }

  updateFriendGroup(id: number, patch: { name?: string; sort?: number }): Promise<ImFriendGroup> {
    const s = this.session()
    return this.run(s, () => s.api.updateFriendGroup(id, patch))
  }

  /** 删分组，好友不删；好友项里残留的这个 id 下次对账时去掉。 */
  async deleteFriendGroup(id: number): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.deleteFriendGroup(id))
    if (s.friends.used) void s.friends.reconcile()
  }

  async setFriendAddPolicy(policy: ImFriendAddPolicy): Promise<void> {
    const s = this.session()
    if (![0, 1, 2].includes(policy)) throw new RangeError('加好友方式只能是 0、1、2')
    await this.run(s, () => s.api.setFriendAddPolicy(policy))
  }

  /** 允不允许别人通过我的个人名片加我（默认允许）；当前值看 features().addByCard。 */
  async setFriendAddByCard(allow: boolean): Promise<void> {
    const s = this.session()
    if (typeof allow !== 'boolean') throw new TypeError('allow 须为布尔')
    await this.run(s, () => s.api.setFriendAddByCard(allow))
  }

  // ---------------- 群 ----------------
  //
  // 群资料与成员不缓存，每次调接口。群变动走 groupChanged 事件（本地会话的群信息已就地更新）。需服务端 ≥ v1.25.0。

  /** 建群：members 不含自己，≤50。跳过的人在 skipped 里（not_found / disabled / blocked / not_friend）。 */
  createGroup(opts: { name?: string; avatarUrl?: string; members: string[] }): Promise<{ group: ImGroup; skipped: ImGroupSkipped[] }> {
    const s = this.session()
    return this.run(s, async () => {
      const r = await s.api.createGroup({ name: opts.name, avatar_url: opts.avatarUrl, members: opts.members ?? [] })
      void s.sync.ensureConversation(r.group.conversationId)
      return r
    })
  }

  /** 群资料与我的角色；已退群也能看。 */
  group(groupId: string): Promise<ImGroup> {
    const s = this.session()
    return this.run(s, () => s.api.group(groupId))
  }

  /** 改群资料与公告，群主、管理员；只改传了的。 */
  updateGroup(groupId: string, patch: { name?: string; avatarUrl?: string; notice?: string; muteAll?: boolean; inviteAdminOnly?: boolean }): Promise<ImGroup> {
    const s = this.session()
    return this.run(s, () => s.api.updateGroup(groupId, {
      name: patch.name, avatar_url: patch.avatarUrl, notice: patch.notice, mute_all: patch.muteAll, invite_admin_only: patch.inviteAdminOnly,
    }))
  }

  /** 解散，群主。 */
  async dismissGroup(groupId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.dismissGroup(groupId))
  }

  /** 在群成员，按进群先后翻页。 */
  groupMembers(groupId: string, opts: { cursor?: string | null; limit?: number } = {}): Promise<{ items: ImGroupMember[]; nextCursor: string | null }> {
    const s = this.session()
    return this.run(s, () => s.api.groupMembers(groupId, opts.cursor, opts.limit))
  }

  /** 拉人，≤50；直接进群。超人数上限抛 ImApiError（IM_GROUP_FULL）。 */
  addGroupMembers(groupId: string, userIds: string[]): Promise<{ added: string[]; skipped: ImGroupSkipped[] }> {
    const s = this.session()
    return this.run(s, () => s.api.addGroupMembers(groupId, userIds))
  }

  /** 移出：群主能移出任何人，管理员只能移出成员。 */
  async removeGroupMember(groupId: string, userId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.removeGroupMember(groupId, userId))
  }

  /** 设管理员（role 0 / 1，只有群主）或禁言（muteMinutes 0 解除，最多 43200）。 */
  async setGroupMember(groupId: string, userId: string, patch: { role?: Exclude<ImGroupRole, 2>; muteMinutes?: number }): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.setGroupMember(groupId, userId, { role: patch.role, mute_minutes: patch.muteMinutes }))
  }

  /** 退群；群主要先转让（只剩自己时等于解散）。 */
  async quitGroup(groupId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.quitGroup(groupId))
  }

  /** 转让群主，原群主变成员。 */
  async transferGroup(groupId: string, userId: string): Promise<void> {
    const s = this.session()
    await this.run(s, () => s.api.transferGroup(groupId, userId))
  }

  private onFriendPush(s: Session, ev: Record<string, any>): void {
    if (this.s !== s) return
    if (ev.event === 'friend_request' && ev.request) this.emit(s, 'friendRequest', friendRequestFromServer(ev.request))
    else if (ev.event === 'friend_changed' && ev.friend) void s.friends.apply(ev.action, ev.friend)
    else if (ev.event === 'friend_groups_changed') this.emit(s, 'friendGroupsChanged', undefined)
  }

  // ---------------- 客服 ----------------

  /** 客服接待状态，服务端不推送：进入客服会话、收到客服新消息时各刷一次。serviceId 不传是平台客服。 */
  csState(opts: { serviceId?: string } = {}): Promise<ImCsState> {
    const s = this.session()
    return this.run(s, () => s.api.csState(opts.serviceId))
  }

  /** 转人工（只有平台客服支持）。当前没有机器人接待时什么都不做，返回当前状态。 */
  handoffCs(): Promise<ImCsState> {
    const s = this.session()
    return this.run(s, () => s.api.csHandoff())
  }

  /** 评价一次已结束的接待，sessionId 取评价邀请消息（custom，`data.kind === 'imcs_rating'`）的 `data.session_id`。 */
  rateCs(sessionId: number, rating: number, comment = ''): Promise<void> {
    const s = this.session()
    const text = comment.trim()
    if (!(rating >= 1 && rating <= 5 && Number.isInteger(rating))) throw new RangeError('评分须为 1–5')
    // 在这里拦：服务端超长同样回 VALIDATION，会被当成「已评价」
    if (Array.from(text).length > 200) throw new RangeError('评语不能超过 200 字')
    return this.run(s, async () => void (await s.api.csRate(sessionId, rating, text)))
  }

  /** 没有坐席在时留联系方式，返回单号。电话与邮箱至少填一项。IM_RATE_LIMITED 是每小时 5 次，不要自动重试。 */
  leaveCs(contact: { name?: string; phone?: string; email?: string }): Promise<string> {
    const s = this.session()
    const name = (contact.name ?? '').trim()
    const phone = (contact.phone ?? '').trim()
    const email = (contact.email ?? '').trim()
    if (!phone && !email) throw new RangeError('电话与邮箱至少填一项')
    if (Array.from(name).length > 50) throw new RangeError('称呼不能超过 50 字')
    if (phone && !/^[0-9+\- ]{5,30}$/.test(phone)) throw new RangeError('电话须为 5–30 位数字、+、-、空格')
    if (utf8Length(email) > 120) throw new RangeError('邮箱不能超过 120 字节')
    return this.run(s, () => s.api.csLeave(name, phone, email))
  }

  // ---------------- 发送 ----------------
  //
  // 都返回 Promise<ImMessage>，在终态（sent / failed / rejected）完成，发送失败不抛，看 status 与 errorCode：
  // 服务端错误码，或 NETWORK / BAD_RESPONSE / IMAGE_DECODE / *_MISSING / KICKED_OUT / UNKNOWN。
  // 未登录、参数用错同步抛。

  /** to 是对方 user_id，或 `{ groupId }` 发群消息；at 只在群里有效（`@all` 为 @所有人）。 */
  sendText(to: ImTarget, text: string, opts: { at?: string[] } = {}): Promise<ImMessage> {
    return this.session().sender.text(to, text, opts.at)
  }

  /** 宽高不传时由 SDK 取。只收 JPEG / PNG / GIF / WebP。 */
  sendImage(to: ImTarget, file: ImFile, opts: { width?: number; height?: number } = {}): Promise<ImMessage> {
    return this.session().sender.image(to, file, opts)
  }

  /** m4a（AAC）或 mp3，60 秒、2MB 以内；小程序录音用 mp3。录音由接入方做。 */
  sendVoice(to: ImTarget, file: ImFile, opts: { durationMs: number }): Promise<ImMessage> {
    return this.session().sender.voice(to, file, opts.durationMs)
  }

  /** 大小上限先看 features().fileMaxMb，0 = 不能发。文件名的扩展名要和内容对得上（接入文档 §5.6）。 */
  sendFile(to: ImTarget, file: ImFile, opts: { name?: string } = {}): Promise<ImMessage> {
    return this.session().sender.file(to, file, opts.name)
  }

  /** 只收 mp4 / mov，发送前请转成 H.264 的 MP4。大小上限看 features().videoMaxMb。封面由接入方截。 */
  sendVideo(to: ImTarget, file: ImFile, opts: { durationMs: number; width: number; height: number; cover?: ImFile }): Promise<ImMessage> {
    return this.session().sender.video(to, file, opts)
  }

  sendLocation(to: ImTarget, lat: number, lng: number, opts: { name?: string; address?: string } = {}): Promise<ImMessage> {
    return this.session().sender.location(to, lat, lng, opts)
  }

  /** 发个人名片：只能发自己或自己好友的 userId，客服会话不支持。解析收到的名片用 userCardOf(m)。 */
  sendUserCard(to: ImTarget, userId: string): Promise<ImMessage> {
    return this.session().sender.userCard(to, userId)
  }

  /** data 须为对象（业务卡片放 data.im_card），desc 用于会话预览与离线推送。 */
  sendCustom(to: ImTarget, data: Record<string, unknown>, desc: string): Promise<ImMessage> {
    return this.session().sender.custom(to, data, desc)
  }

  /** 重发本人的 failed 消息，沿用原 clientMsgId。 */
  resend(failed: ImMessage): Promise<ImMessage> {
    return this.session().sender.resend(failed)
  }

  /** 图片可用地址，过期会自动续；类型不对为 null。语音、文件、视频同理。 */
  imageUrl(m: ImMessage): Promise<string | null> {
    return this.mediaUrl(m, 'image')
  }

  voiceUrl(m: ImMessage): Promise<string | null> {
    return this.mediaUrl(m, 'voice')
  }

  /** 文件下载地址（强制下载、带原文件名）。 */
  fileUrl(m: ImMessage): Promise<string | null> {
    return this.mediaUrl(m, 'file')
  }

  videoUrl(m: ImMessage): Promise<string | null> {
    return this.mediaUrl(m, 'video')
  }

  videoCoverUrl(m: ImMessage): Promise<string | null> {
    return this.mediaUrl(m, 'video', 'cover_url')
  }

  private async mediaUrl(m: ImMessage, type: string, key?: 'url' | 'cover_url'): Promise<string | null> {
    const url = await this.session().sender.mediaUrl(m, type, key)
    return url && url[0] === '/' ? this.base + url : url
  }

  // ---------------- 内部 ----------------

  private session(): Session {
    if (!this.s) throw new Error('未登录')
    return this.s
  }

  /** 接口调用统一入口：换令牌时 provider 说被踢了，先走 kickedOut 再上抛。 */
  private async run<T>(s: Session, f: () => Promise<T>): Promise<T> {
    try {
      return await f()
    } catch (e) {
      if (isKickedOut(e)) this.kick(s)
      throw e
    }
  }

  private setState(state: ImConnectionState): void {
    if (this.state === state) return
    this.state = state
    this.emitter.emit('connection', state)
  }

  private snapshot(s: Session, forceTotal = false): void {
    if (this.s !== s) return
    s.persist?.schedule()
    this.emit(s, 'conversations', s.store.conversations())
    const total = s.store.totalUnread()
    if (forceTotal || total !== this.unread) {
      this.unread = total
      this.emit(s, 'totalUnread', total)
    }
  }

  private showTyping(s: Session, id: number, from: string, ttlMs: number): void {
    if (this.s !== s) return
    clearTimeout(s.typingTimers.get(id))
    s.typingTimers.set(id, setTimeout(() => this.stopTyping(s, id, from), ttlMs))
    this.emit(s, 'typing', { conversationId: id, from, active: true })
  }

  private stopTyping(s: Session, id: number, from: string): void {
    const t = s.typingTimers.get(id)
    if (t === undefined) return
    clearTimeout(t)
    s.typingTimers.delete(id)
    this.emit(s, 'typing', { conversationId: id, from, active: false })
  }

  private async connect(s: Session): Promise<void> {
    this.setState('connecting')
    try {
      const token = await s.tokens.current()
      if (this.s !== s || s.kicked) return
      this.dial(s, token)
    } catch (e) {
      this.connectFailed(s, e)
    }
  }

  private dial(s: Session, token: string): void {
    s.rt ??= this.realtimeFactory(webSocketUrl(this.base), this.platform, {
      onConnecting: () => this.live(s) && this.setState('connecting'),
      onConnected: () => {
        if (!this.live(s)) return
        s.authRetries = 0
        this.setState('connected')
        void s.sync.reconcile()
        if (s.friends.used) void s.friends.reconcile()
      },
      onDisconnected: code => {
        if (!this.live(s)) return
        if (code === CODE_KICKED) this.kick(s)
        // 1：centrifuge 自己认为令牌不可用（本服务端正常不会出现）
        else if (code === CODE_TOKEN_INVALID || code === 1) void this.reauth(s)
        else this.setState('disconnected')
      },
      onPublication: data => this.live(s) && s.sync.handlePush(data),
    })
    s.rtToken = token
    s.rt.connect(token)
  }

  private live(s: Session): boolean {
    return this.s === s && !s.kicked
  }

  private connectFailed(s: Session, e: unknown): void {
    if (!this.live(s)) return
    if (isKickedOut(e)) return this.kick(s)
    console.warn('[guokit-im] 取令牌或连接失败', e)
    this.setState('disconnected')
  }

  private async reauth(s: Session): Promise<void> {
    if (s.authRetries >= MAX_AUTH_RETRIES) {
      // 缓存里还是刚被拒的令牌就丢掉，否则再 login 会一直拿它连
      if (s.rtToken !== null && s.tokens.cached === s.rtToken) s.tokens.clear()
      this.setState('disconnected')
      return
    }
    s.authRetries++
    this.setState('connecting')
    try {
      const token = await s.tokens.refresh(s.rtToken ?? undefined)
      if (this.live(s)) this.dial(s, token)
    } catch (e) {
      this.connectFailed(s, e)
    }
  }

  /** 被封 / 被踢：先断开再发事件。本地数据还能读，等 App 调 logout。 */
  private kick(s: Session): void {
    if (!this.live(s)) return
    s.kicked = true
    s.rt?.close()
    s.rt = null
    this.setState('disconnected')
    this.emit(s, 'kickedOut', undefined)
  }

  private onVisibility(s: Session, visible: boolean): void {
    if (!visible) {
      s.hiddenAt = Date.now()
      void s.persist?.flush() // 退后台可能就被杀了，不等防抖
      return
    }
    const away = s.hiddenAt === null ? 0 : Date.now() - s.hiddenAt
    s.hiddenAt = null
    // 已在重连就不再丢一次：刚开始连的那条在安卓微信上关不掉，会白占一条直到服务端 15 秒后清掉
    this.resume(s, this.platform.suspends && away >= AWAY_MS && this.state === 'connected')
  }

  private onNetwork(s: Session, c: NetworkChange): void {
    if (!c.online) s.rt?.network('offline')
    else this.resume(s, c.switched === true)
  }

  /** 回前台 / 恢复网络。force：现有连接不可信，丢掉重连。 */
  private resume(s: Session, force: boolean): void {
    if (!this.live(s)) return
    // centrifuge 已断开时派事件没用，由门面重连；不清换令牌计数，免得每次回前台都打满 provider
    if (this.state === 'disconnected') return void this.connect(s)
    if (!s.rt) return // 正在取令牌
    if (force) s.rt.network('offline')
    s.rt.network('online')
    if (!force && this.state === 'connected') void s.sync.reconcile()
  }
}

const byCreated = (a: ImMessage, b: ImMessage) => a.createdAt - b.createdAt

/** 本地这一页能否直接用：seq 连续，条数够或已到能看到的第一条，翻历史时还要紧接 beforeSeq。 */
function isComplete(l: ImMessage[], limit: number, firstSeq: number, beforeSeq?: number): boolean {
  if (!l.length) return false
  for (let i = 1; i < l.length; i++) if (l[i].seq !== l[i - 1].seq! + 1) return false
  if (beforeSeq && l[l.length - 1].seq !== beforeSeq - 1) return false
  return l.length >= limit || l[0].seq! <= firstSeq
}

function utf8Length(s: string): number {
  let n = 0
  for (const ch of s) {
    const c = ch.codePointAt(0)!
    n += c < 0x80 ? 1 : c < 0x800 ? 2 : c < 0x10000 ? 3 : 4
  }
  return n
}
