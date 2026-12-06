/** 输入框里的一个 @：显示为「@昵称 」，发送时换成 userId（`@all` 为所有人）。 */
export interface ImMention {
  userId: string
  name: string
}

/** 输入框的文本与光标（光标是 UTF-16 下标，同 `textarea.selectionStart`）。 */
export interface TextEdit {
  text: string
  cursor: number
}

/** 一个 @ 在文本里的样子：`@昵称 `（末尾一个空格）。 */
export const mentionToken = (m: ImMention): string => `@${m.name} `

/**
 * 群 @ 的编辑规则：插入、整段删除、发送时取 at 列表。纯逻辑，不碰 DOM。同 Flutter `MentionEditing`。
 */
export class MentionEditing {
  /** 一条最多 @ 20 人（服务端限制）。 */
  static readonly maxAt = 20

  private list: ImMention[] = []

  get mentions(): readonly ImMention[] {
    return this.list
  }

  clear(): void {
    this.list = []
  }

  /** 把 `value` 里 `atIndex` 处那个「@」换成 `@昵称 `，光标放到它后面；那里不是「@」时插在光标处。 */
  insert(value: TextEdit, atIndex: number, m: ImMention): TextEdit {
    const { text } = value
    const token = mentionToken(m)
    const hasAt = atIndex >= 0 && atIndex < text.length && text[atIndex] === '@'
    const start = hasAt ? atIndex : Math.min(Math.max(value.cursor, 0), text.length)
    const end = hasAt ? atIndex + 1 : start
    this.list.push(m)
    return { text: text.slice(0, start) + token + text.slice(end), cursor: start + token.length }
  }

  /**
   * 输入变化时调：删除碰到某个 `@昵称 ` 时把整段删掉。返回应当显示的值；没变就原样返回 `next`（同一引用）。
   * 删除同时有插入（替换选区）时不处理。
   */
  onChanged(old: string, next: TextEdit): TextEdit {
    const now = next.text
    if (now.length >= old.length || this.list.length === 0) return next
    // 公共前缀、后缀定位被删的区间 [a, old.length - b)
    let a = 0
    while (a < now.length && old[a] === now[a]) a++
    let b = 0
    while (b < now.length - a && old[old.length - 1 - b] === now[now.length - 1 - b]) b++
    const delStart = a
    const delEnd = old.length - b
    if (now.length - a - b !== 0) return next
    for (const m of this.list) {
      const token = mentionToken(m)
      let from = 0
      for (;;) {
        const i = old.indexOf(token, from)
        if (i < 0) break
        const j = i + token.length
        if (delStart < j && delEnd > i) {
          const s = Math.min(delStart, i)
          const e = Math.max(delEnd, j)
          return { text: old.slice(0, s) + old.slice(e), cursor: s }
        }
        from = j
      }
    }
    return next
  }

  /** 发送时的 at 列表：文字里还完整留着的 @，去重，最多 20 个。 */
  atIds(text: string): string[] {
    const out: string[] = []
    for (const m of this.list) {
      if (text.includes(mentionToken(m)) && !out.includes(m.userId)) out.push(m.userId)
      if (out.length >= MentionEditing.maxAt) break
    }
    return out
  }
}
