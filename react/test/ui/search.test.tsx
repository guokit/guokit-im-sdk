// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { GuokitImUi, ImSearch } from '../../src'
import { initialNav, NavContext, type NavContextValue } from '../../src/ui/navigator'
import { at, convRaw, fail, flush, loggedInIm, ok } from '../helpers/fakeIm'

afterEach(cleanup)

const groupConv = convRaw({ conversation_id: 9, type: 'group', peer: null, group: { group_id: 'g1', name: '报价群', member_count: 3, role: 0 } })
const hit = (cid: number, seq: number, text: string, over: object = {}) =>
  ({ conversation_id: cid, message: { id: cid * 100 + seq, client_msg_id: `c${cid}-${seq}`, conversation_id: cid, seq, from: 'u2', type: 'text', content: { text }, created_at: at, ...over } })

async function setup(search: () => ReturnType<typeof ok>) {
  const r = await loggedInIm([convRaw({ max_seq: 9 }), groupConv])
  r.p.routes['GET /friends'] = () => ok({ items: [{ user_id: 'u2', nickname: '林晓', avatar_url: '', remark: '老周报价', group_ids: [], mutual: true, created_at: at }], next_cursor: '' })
  r.p.routes['GET /messages/search'] = search
  const open = vi.fn()
  const nav: NavContextValue = { state: initialNav, open, back: () => {}, close: () => {}, workspace: true, push: () => {}, promoteChat: () => {} }
  render(<GuokitImUi im={r.im}><NavContext.Provider value={nav}><ImSearch /></NavContext.Provider></GuokitImUi>)
  await act(flush)
  fireEvent.change(screen.getByRole('searchbox', { name: '搜索' }), { target: { value: ' 报价 ' } })
  await act(() => new Promise((res) => setTimeout(res, 350)))
  await act(flush)
  return { ...r, open }
}

test('全局搜索：联系人、群聊、聊天记录三块；单条进锚点模式，多条先开聊天再开会话内搜索抽屉', async () => {
  const { im, p, open } = await setup(() => ok({
    items: [hit(1, 5, '报价单我放在文件里了'), hit(9, 8, '下周把报价汇总', { group_id: 'g1' }), hit(9, 3, '报价我都问了', { group_id: 'g1' })],
    next_cursor: '',
  }))
  expect(p.requests.find((r) => r.url.includes('/messages/search'))!.url).toMatch(/keyword=%E6%8A%A5%E4%BB%B7&limit=50/)
  const text = (name: string) => [...screen.getByRole('region', { name }).querySelectorAll('.gkim-search__rowbody')].map((e) => e.textContent)
  expect(text('联系人')).toEqual(['老周报价（林晓）'])
  expect(text('群聊')).toEqual(['报价群（3）'])
  expect(text('聊天记录')).toEqual([expect.stringMatching(/^林晓.+报价单我放在文件里了$/), '报价群2 条相关聊天记录'])
  expect(screen.getByRole('region', { name: '联系人' }).querySelector('mark')!.textContent).toBe('报价')
  const msgs = within(screen.getByRole('region', { name: '聊天记录' })).getAllByRole('button')
  fireEvent.click(msgs.find((b) => b.textContent!.includes('报价单'))!)
  expect(open).toHaveBeenLastCalledWith({
    name: 'chat',
    target: { anchor: expect.objectContaining({ id: 105, seq: 5 }), conversation: expect.objectContaining({ id: 1 }) },
  })
  open.mockClear()
  fireEvent.click(msgs.find((b) => b.textContent!.includes('2 条'))!)
  expect(open.mock.calls.map((c) => c[0])).toEqual([
    { name: 'chat', target: { conversation: expect.objectContaining({ id: 9 }) } },
    { name: 'convSearch', conversationId: 9, title: '报价群', keyword: '报价' },
  ])
  im.dispose()
})

test('全局搜索：服务端限流时聊天记录块显示 rateLimited，联系人照常显示', async () => {
  const { im } = await setup(() => fail('IM_RATE_LIMITED', '请求太频繁'))
  expect(within(screen.getByRole('region', { name: '聊天记录' })).getByText('操作过于频繁，请稍后再试')).toBeTruthy()
  expect(screen.getByRole('region', { name: '联系人' })).toBeTruthy()
  im.dispose()
})

test('单页模式打开带 anchor 的聊天：回调拿到对方与原始目标', async () => {
  const { chatTargetOf } = await import('../../src/ui/context')
  const anchor = { conversationId: 9, groupId: null, isSelf: false, from: 'u2', seq: 5 } as never
  expect(chatTargetOf({ anchor })).toEqual({ peerId: 'u2', groupId: null, conversationId: 9, to: 'u2' })
  expect(chatTargetOf({ service: '' }).peerId).toBe('@cs')
})

test('会话内搜索点结果：窄屏把聊天压到栈顶（返回回到结果），宽屏抽屉里开主区再把抽屉放回', async () => {
  const { ConversationSearch } = await import('../../src/ui/search/ConversationSearch')
  const { FrameContext } = await import('../../src/ui/layout/frame')
  const r = await loggedInIm([convRaw({ max_seq: 9 }), groupConv])
  r.p.routes['GET /messages/search'] = () => ok({ items: [hit(9, 8, '下周把报价汇总', { group_id: 'g1' })], next_cursor: '' })
  const drawer = [{ name: 'convSearch' as const, conversationId: 9, title: '报价群', keyword: '报价' }]
  for (const kind of ['page', 'drawer'] as const) {
    const open = vi.fn()
    const push = vi.fn()
    const nav: NavContextValue = { state: { ...initialNav, drawer }, open, back: () => {}, close: () => {}, workspace: true, push, promoteChat: () => {} }
    render(
      <GuokitImUi im={r.im}><NavContext.Provider value={nav}>
        <FrameContext.Provider value={{ kind, canBack: true, back: () => {}, close: () => {} }}>
          <ConversationSearch conversationId={9} title="报价群" keyword="报价" />
        </FrameContext.Provider>
      </NavContext.Provider></GuokitImUi>,
    )
    await act(flush)
    fireEvent.click(screen.getByText((_, el) => el?.tagName === 'MARK' && el.textContent === '报价').closest('button')!)
    const chat = { name: 'chat', target: { anchor: expect.objectContaining({ seq: 8 }), conversation: expect.objectContaining({ id: 9 }) } }
    if (kind === 'page') {
      expect(push).toHaveBeenCalledWith(chat)
      expect(open).not.toHaveBeenCalled()
    } else {
      expect(push).not.toHaveBeenCalled()
      expect(open.mock.calls.map((c) => c[0])).toEqual([chat, drawer[0]])
    }
    cleanup()
  }
  r.im.dispose()
})

test('窄屏压进抽屉的锚点聊天，变宽时提到主区；单页模式会话内搜索打开时根节点加 gkim-root--side', async () => {
  const { navReducer } = await import('../../src/ui/navigator')
  const conv = { name: 'convSearch' as const, conversationId: 9, title: '报价群' }
  const anchorChat = { name: 'chat' as const, target: { peer: 'u2' } }
  const st = { ...initialNav, main: { name: 'chat' as const, target: { group: 'g1' } }, drawer: [{ name: 'userCard' as const, userId: 'u2' }, conv, anchorChat] }
  const up = navReducer(st, { type: 'promoteChat' })
  expect(up.main).toBe(anchorChat)
  expect(up.drawer).toEqual([{ name: 'userCard', userId: 'u2' }, conv])
  expect(navReducer(up, { type: 'promoteChat' })).toBe(up)
  // 抽屉里两个聊天（锚点聊天里又进资料卡、再搜再点）：提最后一个，前面的一并清掉，不会被二次提升覆盖
  const chatB = { name: 'chat' as const, target: { peer: 'u3' } }
  const two = navReducer({ ...initialNav, drawer: [conv, anchorChat, { name: 'userCard' as const, userId: 'u2' }, conv, chatB] }, { type: 'promoteChat' })
  expect(two.main).toBe(chatB)
  expect(two.drawer).toEqual([conv, { name: 'userCard', userId: 'u2' }, conv])

  const { useImNavigator } = await import('../../src')
  const r = await loggedInIm([convRaw({ max_seq: 9 }), groupConv])
  r.p.routes['GET /messages/search'] = () => ok({ items: [], next_cursor: '' })
  let nav: ReturnType<typeof useImNavigator> | null = null
  const Grab = () => { nav = useImNavigator(); return null }
  const { container } = render(<GuokitImUi im={r.im}><Grab /></GuokitImUi>)
  const root = container.querySelector('.gkim-root')!
  expect(root.classList.contains('gkim-root--side')).toBe(false)
  act(() => nav!.open({ name: 'userCard', userId: 'u2' }))
  expect(root.classList.contains('gkim-root--side')).toBe(false)
  act(() => nav!.open(conv))
  expect(root.classList.contains('gkim-root--side')).toBe(true)
  expect(container.querySelector('.gkim-scrim')).toBeNull()
  act(() => nav!.back())
  expect(root.classList.contains('gkim-root--side')).toBe(false)
  await act(flush)
  r.im.dispose()
})
