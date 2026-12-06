// 手写的结构化假 im：只实现 core 用到的方法与 on()；事件由测试用 fire() 同步投递。
import type { GuokitIm, ImConversation, ImEvents, ImMessage } from '@guokit-dev/im'

export function msg(p: Partial<ImMessage> & { clientMsgId: string }): ImMessage {
  return {
    id: p.seq ?? null,
    conversationId: 1,
    seq: null,
    cseq: null,
    from: 'bob',
    to: 'me',
    groupId: null,
    isSelf: false,
    type: 'text',
    content: { text: 'hi' },
    status: 'sent',
    errorCode: null,
    errorMessage: null,
    createdAt: 0,
    localPath: null,
    urlFetchedAt: null,
    senderRole: null,
    isBot: false,
    isRecalled: false,
    recalledBy: null,
    duration: null,
    fileName: null,
    fileSize: null,
    ...p,
  }
}

export function conv(p: Partial<ImConversation> & { id: number }): ImConversation {
  return {
    type: 'c2c',
    peer: { userId: 'bob', nickname: 'Bob', avatarUrl: '', remark: '' },
    group: null,
    atMe: false,
    serviceId: null,
    lastMessage: null,
    maxSeq: 0,
    readSeq: 0,
    maxCseq: null,
    readCseq: null,
    unread: 0,
    lastMsgAt: 0,
    pinnedAt: null,
    pinned: false,
    muted: false,
    clearSeq: 0,
    peerReadSeq: null,
    isService: false,
    ...p,
  }
}

type Handlers = { [K in keyof ImEvents]?: Set<(p: ImEvents[K]) => void> }

export class FakeIm {
  currentUserId: string | null = 'me'
  totalUnread = 0
  connectionState: ImEvents['connection'] = 'connected'
  calls: string[] = []
  convs: ImConversation[] = []
  pending: ImMessage[] = []
  /** messages() 的应答：按调用顺序取。 */
  pages: ImMessage[][] = []
  messagesArgs: { id: number; opts: { before?: ImMessage | null; limit?: number } }[] = []
  features = (): Promise<any> => Promise.resolve({ fileMaxMb: 10, videoMaxMb: 20 })
  private handlers: Handlers = {}

  on<K extends keyof ImEvents>(event: K, fn: (p: ImEvents[K]) => void): () => void {
    let set = this.handlers[event] as Set<(p: ImEvents[K]) => void> | undefined
    if (!set) (this.handlers as any)[event] = set = new Set()
    set.add(fn)
    return () => void set!.delete(fn)
  }

  fire<K extends keyof ImEvents>(event: K, payload: ImEvents[K]): void {
    for (const fn of [...((this.handlers[event] as Set<(p: ImEvents[K]) => void>) ?? [])]) fn(payload)
  }

  listenerCount(event: keyof ImEvents): number {
    return this.handlers[event]?.size ?? 0
  }

  private session(): void {
    if (this.currentUserId === null) throw new Error('未登录')
  }

  conversations(): ImConversation[] {
    this.session()
    this.calls.push('conversations')
    return [...this.convs]
  }
  conversationWith(peerId: string): ImConversation | null {
    this.session()
    return this.convs.find((c) => c.group === null && c.peer?.userId === peerId) ?? null
  }
  conversationWithGroup(groupId: string): ImConversation | null {
    this.session()
    return this.convs.find((c) => c.group?.groupId === groupId) ?? null
  }
  pendingTo(): ImMessage[] {
    this.session()
    return [...this.pending]
  }
  async messages(id: number, opts: { before?: ImMessage | null; limit?: number } = {}): Promise<ImMessage[]> {
    this.messagesArgs.push({ id, opts })
    return this.pages.shift() ?? []
  }
  async markRead(id: number): Promise<void> {
    this.calls.push(`markRead:${id}`)
  }
  sendText = async (_to: unknown, text: string): Promise<ImMessage> =>
    msg({ clientMsgId: 'sent-' + text, isSelf: true, from: 'me', to: 'bob', status: 'sent', content: { text } })
  resend = async (m: ImMessage): Promise<ImMessage> => {
    this.calls.push('resend')
    return { ...m, status: 'sent' }
  }

  asIm(): GuokitIm {
    return this as unknown as GuokitIm
  }
}

/** 等在途的 Promise 回调跑完。 */
export const flush = () => new Promise<void>((r) => setTimeout(r, 0))
