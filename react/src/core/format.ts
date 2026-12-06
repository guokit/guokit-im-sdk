import type { ImConversation, ImMessage } from '@guokit-dev/im'
import { fill, type ImUiStrings } from './strings'

// ---------------- 会话 ----------------

/** 会话的显示名：群用群名（空串时「群聊」），单聊优先备注、再昵称、最后 userId。 */
export function conversationTitle(c: ImConversation, s: ImUiStrings): string {
  const g = c.group
  if (g) return g.name !== '' ? g.name : s.groupChat
  const p = c.peer
  if (!p) return ''
  if (p.remark !== '') return p.remark
  if (p.nickname !== '') return p.nickname
  return p.userId
}

/**
 * 会话列表第二行。`atMe` 是要标红的前缀（群里有未读的 @ 我时为 `[有人@我] `，否则空串），
 * `text` 是最后一条的预览——SDK 已按类型算好占位、撤回、群提示（`lastMessage.preview`），同 Flutter。
 */
export function conversationSummary(c: ImConversation, s: ImUiStrings): { atMe: string; text: string } {
  return { atMe: c.atMe && c.unread > 0 ? s.atMe : '', text: c.lastMessage?.preview ?? '' }
}

/** 未读角标文字：超过 99 显示 `99+`。 */
export function formatUnread(n: number): string {
  return n > 99 ? '99+' : String(n)
}

// ---------------- 时间（本地时区，同 Flutter） ----------------

const two = (n: number) => String(n).padStart(2, '0')
const DAY = 86_400_000

function startOfDay(d: Date): number {
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime()
}

/**
 * 会话列表的时间：今天「时:分」，昨天「昨天」，7 天内「星期几」，更早「月/日」，跨年「年/月/日」。
 * `time` 是毫秒时间戳；`now` 便于测试固定「现在」。
 */
export function formatConversationTime(time: number, s: ImUiStrings, now: number | Date = Date.now()): string {
  const t = new Date(time)
  const n = new Date(now)
  // 夏令时那天不是整 24 小时，四舍五入到整天
  const diff = Math.round((startOfDay(n) - startOfDay(t)) / DAY)
  if (diff <= 0) return `${two(t.getHours())}:${two(t.getMinutes())}`
  if (diff === 1) return s.yesterday
  if (diff < 7) return s.weekdays[(t.getDay() + 6) % 7] // weekdays 从周一开始
  if (t.getFullYear() === n.getFullYear()) return `${t.getMonth() + 1}/${t.getDate()}`
  return `${t.getFullYear()}/${t.getMonth() + 1}/${t.getDate()}`
}

/** 聊天页时间分隔：今天「时:分」，其余在会话列表的写法后面加「时:分」。 */
export function formatMessageTime(time: number, s: ImUiStrings, now: number | Date = Date.now()): string {
  const t = new Date(time)
  const hm = `${two(t.getHours())}:${two(t.getMinutes())}`
  const day = formatConversationTime(time, s, now)
  return day === hm ? hm : `${day} ${hm}`
}

// ---------------- 居中提示 ----------------

/** 居中灰色提示类消息：撤回、群变动、`@system` 发的其他消息。 */
export function isTipMessage(m: ImMessage): boolean {
  return m.isRecalled || m.type === 'group_tip' || m.from === '@system'
}

/**
 * 提示的文字。`nameOf` 把 userId 换成显示名（群成员缓存，不在缓存里返回 userId）；
 * 群变动消息里 `nameOf` 查不到的人（已退群）再用 content 的昵称快照 `names`。`operator` 为 `@system` 表示系统。
 */
export function tipText(
  m: ImMessage,
  s: ImUiStrings,
  opts: { nameOf: (userId: string) => string; me: string | null; isGroup: boolean },
): string {
  const { nameOf, me, isGroup } = opts
  const c = m.content ?? {}
  const snap = c.names
  const who = (id: string): string => {
    if (id === '@system') return s.system
    if (id === me) return s.you
    const n = nameOf(id)
    if (n !== id) return n
    const v = snap && typeof snap === 'object' && !Array.isArray(snap) ? snap[id] : null
    return typeof v === 'string' && v !== '' ? v : id
  }

  if (m.isRecalled) {
    let name: string
    switch (m.recalledBy) {
      case 'agent':
      case 'server':
      case 'admin':
        name = s.admin
        break
      default:
        name = m.isSelf ? s.you : isGroup ? nameOf(m.from) : s.peer
    }
    return fill(s.recalled, { name })
  }

  if (m.type !== 'group_tip') {
    const t = c.text
    return typeof t === 'string' && t !== '' ? t : s.tipOther
  }

  const op = who(typeof c.operator === 'string' ? c.operator : '@system')
  const targets = Array.isArray(c.targets)
    ? c.targets.filter((x: unknown): x is string => typeof x === 'string').map(who).join('、')
    : ''
  const f = (tpl: string, name = '') => fill(tpl, { op, targets, name })

  switch (c.action) {
    case 'create':
      return f(s.tipCreate)
    case 'join':
      return f(s.tipJoin)
    case 'quit':
      return f(s.tipQuit)
    case 'kick':
      return f(s.tipKick)
    case 'dismiss':
      return f(s.tipDismiss)
    case 'update': {
      const name = c.fields && typeof c.fields === 'object' ? c.fields.name : null
      return typeof name === 'string' ? f(s.tipRename, name) : f(s.tipUpdate)
    }
    case 'notice':
      return f(s.tipNotice)
    case 'role':
      return f(c.role === 1 ? s.tipAdminOn : s.tipAdminOff)
    case 'transfer':
      return f(s.tipTransfer)
    case 'mute':
      return f(c.until == null ? s.tipUnmute : s.tipMute)
    default:
      return s.tipOther
  }
}
