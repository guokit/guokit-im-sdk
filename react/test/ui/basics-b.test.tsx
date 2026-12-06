// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import type { ImGroupMember } from '@guokit-dev/im'
import { GuokitImUi, ImConversationList, ImGroupAvatar, ImWorkspace } from '../../src'
import { GroupAvatarCache } from '../../src/core/groupAvatarCache'
import { convRaw, flush, loggedInIm, mockResizeObserver, ok } from '../helpers/fakeIm'

afterEach(cleanup)

const member = (i: number): ImGroupMember => ({ userId: `m${i}`, nickname: `成员${i}`, avatarUrl: '' }) as ImGroupMember

test('九宫格：1–4 人两列、5–9 人三列、最多 9 格；有群头像不拉成员；同时最多 3 个请求', async () => {
  const { im } = await loggedInIm()
  const pending: Record<string, (v: ImGroupMember[]) => void> = {}
  const cache = new GroupAvatarCache((id) => new Promise((r) => (pending[id] = r)), () => () => {})
  GroupAvatarCache.set(im, cache)
  const { container } = render(
    <GuokitImUi im={im}>
      {['g1', 'g4', 'g5', 'g12'].map((g) => <ImGroupAvatar key={g} groupId={g} name={g} />)}
      <ImGroupAvatar groupId="gu" name="有图" url="https://x/a.png" />
    </GuokitImUi>,
  )
  await flush()
  expect(Object.keys(pending)).toEqual(['g1', 'g4', 'g5'])
  await act(async () => {
    pending.g1([member(1)]); pending.g4([1, 2, 3, 4].map(member)); pending.g5([1, 2, 3, 4, 5].map(member))
    await flush()
  })
  expect(Object.keys(pending)).toContain('g12')
  await act(async () => { pending.g12(Array.from({ length: 12 }, (_, i) => member(i))); await flush() })
  const grids = [...container.querySelectorAll<HTMLElement>('.gkim-groupgrid')]
  expect(grids.map((g) => `${g.dataset.cols}:${g.querySelectorAll('.gkim-groupgrid__tile').length}`)).toEqual(['2:1', '2:4', '3:5', '3:9'])
  expect(container.querySelector('img[src="https://x/a.png"]')).not.toBeNull()
  expect(pending.gu).toBeUndefined()
  im.dispose()
})

test('会话列表「+」菜单：默认显示两项，点「添加朋友」打开对话框；showAddMenu=false 不显示', async () => {
  const { im } = await loggedInIm()
  const { rerender } = render(<GuokitImUi im={im}><ImConversationList /></GuokitImUi>)
  fireEvent.click(screen.getByRole('button', { name: '发起群聊 / 添加朋友' }))
  expect(screen.getAllByRole('menuitem').map((e) => e.textContent)).toEqual(['发起群聊', '添加朋友'])
  fireEvent.click(screen.getByRole('menuitem', { name: '添加朋友' }))
  expect(document.querySelector('.gkim-dialog')).not.toBeNull()
  rerender(<GuokitImUi im={im}><ImConversationList showAddMenu={false} /></GuokitImUi>)
  expect(screen.queryByRole('button', { name: '发起群聊 / 添加朋友' })).toBeNull()
  im.dispose()
})

test('导航条切到通讯录；窄屏底页有标签条；聊天里点对方头像默认打开资料卡抽屉', async () => {
  const setWidth = mockResizeObserver()
  const { im, p } = await loggedInIm([convRaw({ conversation_id: 1, max_seq: 1, peer: { user_id: 'u2', nickname: '林晓' } })])
  p.routes['GET /conversations/1/messages'] = () => ok({
    items: [{ id: 11, seq: 1, conversation_id: 1, from: 'u2', to: 'u1', type: 'text', content: { text: '在吗' }, client_msg_id: 'x1', created_at: '2026-12-06 10:00:00' }],
    has_more: false,
  })
  p.routes['POST /conversations/1/read'] = () => ok({})
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(390))
  expect(screen.getByRole('tablist')).toBeTruthy()
  act(() => setWidth(1280))
  fireEvent.click(screen.getByRole('button', { name: '通讯录' }))
  expect(screen.getByRole('button', { name: '通讯录' }).getAttribute('aria-current')).toBe('page')
  fireEvent.click(screen.getByRole('button', { name: '消息' }))
  fireEvent.click(await screen.findByText('林晓'))
  await flush()
  fireEvent.click(await screen.findByRole('button', { name: '林晓' }))
  expect(container.querySelector('.gkim-drawer')).not.toBeNull()
  im.dispose()
})
