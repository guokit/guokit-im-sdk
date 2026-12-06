import { expect, test } from 'vitest'
import type { ImMessage } from '@guokit-dev/im'
import { highlightParts, searchSnippet, searchSource } from '../../src/core/searchSnippet'
import { defaultStrings as s } from '../../src/core/strings'

const msg = (over: Partial<ImMessage>) => ({ seq: 5, conversationId: 1, from: 'u2', isSelf: false, groupId: null, type: 'text', content: {}, fileName: null, ...over }) as ImMessage

test('片段：关键词前超过 lead 个字截掉加「…」，空白压成一个空格；不区分大小写', () => {
  expect(searchSnippet('上周 开会说\n\n的那份 Report 呢', 'report', 4)).toBe('…的那份 Report 呢')
  expect(searchSnippet('报价单在这', '报价')).toBe('报价单在这')
  expect(searchSnippet('没有命中的一段很长很长很长的文字', 'xyz')).toBe('没有命中的一段很长很长很长的文字')
})

test('高亮区间：全部命中都标，大小写原样保留；空关键词整段不标', () => {
  expect(highlightParts('Ab ab AB', 'ab')).toEqual([
    { text: 'Ab', hit: true }, { text: ' ', hit: false }, { text: 'ab', hit: true }, { text: ' ', hit: false }, { text: 'AB', hit: true },
  ])
  expect(highlightParts('报价', '')).toEqual([{ text: '报价', hit: false }])
})

test('搜索来源：文件名、位置名称与地址、custom 的 desc', () => {
  expect(searchSource(msg({ type: 'file', fileName: '报价.xlsx' }), s)).toBe('[文件] 报价.xlsx')
  expect(searchSource(msg({ type: 'location', content: { name: '公司', address: ' 南山区 ' } }), s)).toBe('[位置] 公司 · 南山区')
  expect(searchSource(msg({ type: 'custom', content: { desc: '商品卡片' } }), s)).toBe('商品卡片')
})

test('搜索来源：个人名片是「[个人名片] 昵称」', () => {
  expect(searchSource(msg({ type: 'user_card', content: { user_id: 'u9', nickname: '冯雪' } }), s)).toBe('[个人名片] 冯雪')
})
