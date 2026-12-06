// 搜索结果的片段截取与关键词高亮区间，全局搜索与会话内搜索共用（同 FC §3.3、Flutter `search_text.dart`）。
// 点结果推会话对方用 chatController 的 `anchorTarget`，与聊天页同一套规则。
import type { ImMessage } from '@guokit-dev/im'
import type { ImUiStrings } from './strings'

const str = (v: unknown): string => (typeof v === 'string' ? v : '')

/** 服务端搜的那几处文字（接入文档 §5.19）拼成一行：文字、文件名、位置的地点名与地址、custom 的 desc、名片昵称。 */
export function searchSource(m: ImMessage, s: Pick<ImUiStrings, 'file' | 'location' | 'userCard'>): string {
  const c = (m.content ?? {}) as Record<string, unknown>
  switch (m.type) {
    case 'file':
      return `${s.file} ${m.fileName ?? ''}`
    case 'location': {
      const parts = [str(c.name).trim(), str(c.address).trim()].filter((x) => x !== '')
      return `${s.location} ${parts.join(' · ')}`
    }
    case 'custom':
      return str(c.desc)
    case 'user_card':
      return `${s.userCard} ${str(c.nickname)}`
    default:
      return str(c.text)
  }
}

/** `text` 里关键词第一次出现的位置（不区分大小写），没有返回 -1。少数字符转小写后长度会变，位置对不上就当没有。 */
export function indexOfKeyword(text: string, keyword: string): number {
  if (keyword === '') return -1
  const lt = text.toLowerCase()
  if (lt.length !== text.length) return -1
  return lt.indexOf(keyword.toLowerCase())
}

/** 以关键词为中心截取：关键词前面超过 `lead` 个字时截掉，前面加「…」。连续空白（含换行）压成一个空格。 */
export function searchSnippet(text: string, keyword: string, lead = 10): string {
  const t = text.replace(/\s+/g, ' ').trim()
  const i = indexOfKeyword(t, keyword)
  if (i <= lead) return t
  return `…${t.slice(i - lead)}`
}

/** 把 `text` 切成普通段与命中段（不区分大小写，全部命中都标）；没有命中返回整段一个普通段。 */
export function highlightParts(text: string, keyword: string): { text: string; hit: boolean }[] {
  const lt = text.toLowerCase()
  const lk = keyword.toLowerCase()
  if (lk === '' || lt.length !== text.length) return [{ text, hit: false }]
  const out: { text: string; hit: boolean }[] = []
  let start = 0
  for (let i = lt.indexOf(lk); i >= 0; i = lt.indexOf(lk, start)) {
    if (i > start) out.push({ text: text.slice(start, i), hit: false })
    out.push({ text: text.slice(i, i + lk.length), hit: true })
    start = i + lk.length
  }
  if (start < text.length || out.length === 0) out.push({ text: text.slice(start), hit: false })
  return out
}

