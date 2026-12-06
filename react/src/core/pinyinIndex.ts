/**
 * 首字母分节（spec §5，口径同 Flutter `indexed_list.dart`）。不引拼音库：用浏览器自带的拼音排序规则
 * `Intl.Collator('zh-Hans-CN-u-co-pinyin')`，拿每个字母在拼音序里的第一个字当边界，二分出首字母。
 */

/** 索引条上的字母，`#` 排最后。 */
export const indexLetters = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z', '#'] as const
export type IndexLetter = (typeof indexLetters)[number]

export interface IndexSection<T> {
  letter: IndexLetter
  items: T[]
}

// 拼音里没有以 I、U、V 开头的音节，所以 23 个边界。
const BOUND_LETTERS = 'ABCDEFGHJKLMNOPQRSTWXYZ'
const BOUNDS = '阿八嚓哒妸发旮哈讥咔垃妈拏噢妑七呥仨他屲夕丫帀'
const HAN = /[㐀-䶿一-鿿豈-﫿]/

let collator: Intl.Collator | null = null
function coll(): Intl.Collator {
  return (collator ??= new Intl.Collator('zh-Hans-CN-u-co-pinyin', { sensitivity: 'base', numeric: true }))
}

/** 名字所在的节：英文字母取大写，汉字取拼音首字母，其他归 `#`。 */
export function indexLetterOf(name: string): IndexLetter {
  const s = name.trim()
  if (!s) return '#'
  const ch = String.fromCodePoint(s.codePointAt(0)!)
  const c = ch.toUpperCase()
  if (c >= 'A' && c <= 'Z' && c.length === 1) return c as IndexLetter
  if (!HAN.test(ch)) return '#'
  const cl = coll()
  if (cl.compare(ch, BOUNDS[0]) < 0) return '#'
  let lo = 0, hi = BOUNDS.length - 1
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1
    if (cl.compare(BOUNDS[mid], ch) <= 0) lo = mid
    else hi = mid - 1
  }
  return BOUND_LETTERS[lo] as IndexLetter
}

/** 按首字母分节：节按 A–Z、# 排；节内按拼音序、再按 idOf 排。 */
export function indexSections<T>(items: Iterable<T>, nameOf: (it: T) => string, idOf: (it: T) => string): IndexSection<T>[] {
  const by = new Map<IndexLetter, { it: T; name: string; id: string }[]>()
  for (const it of items) {
    const name = nameOf(it)
    const l = indexLetterOf(name)
    let list = by.get(l)
    if (!list) by.set(l, (list = []))
    list.push({ it, name, id: idOf(it) })
  }
  const cl = coll()
  const out: IndexSection<T>[] = []
  for (const letter of indexLetters) {
    const list = by.get(letter)
    if (!list) continue
    list.sort((a, b) => cl.compare(a.name, b.name) || (a.id < b.id ? -1 : a.id > b.id ? 1 : 0))
    out.push({ letter, items: list.map((x) => x.it) })
  }
  return out
}
