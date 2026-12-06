import { expect, test } from 'vitest'
import { indexLetterOf, indexSections } from '../../src/core/pinyinIndex'

test('首字母：汉字取拼音首字母，英文取大写，数字、符号、空串归 #', () => {
  const got = ['陈', '程', '林', '刘', '王', '张', '赵', '冯', '周', '阿', '鑫', '佐', 'zoe', 'Amy', '9号', '', '😀']
    .map(indexLetterOf).join('')
  expect(got).toBe('CCLLWZZFZAXZZA###')
})

test('分节：节按 A–Z、# 排，节内按拼音序再按 id', () => {
  const names = ['赵敏', '陈思远', '程晨', '林总监', '刘洋', '王芳', '张伟', 'Amy', '9号', '陈思远']
  const s = indexSections(names.map((n, i) => ({ n, id: `u${9 - i}` })), (x) => x.n, (x) => x.id)
  expect(s.map((x) => `${x.letter}:${x.items.map((i) => i.n + i.id).join(',')}`)).toEqual([
    'A:Amyu2', 'C:陈思远u0,陈思远u8,程晨u7', 'L:林总监u6,刘洋u5', 'W:王芳u4', 'Z:张伟u3,赵敏u9', '#:9号u1',
  ])
})
