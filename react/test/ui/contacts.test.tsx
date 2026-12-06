// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen, within } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import { GuokitImUi, ImWorkspace } from '../../src'
import { ImAddFriend, ImContacts, ImNewFriends, ImUserCard, rememberUser } from '../../src/ui/contacts'
import { FriendSettings } from '../../src/ui/contacts/FriendSettings'
import { fail, flush, loggedInIm, mockResizeObserver, ok, type FakePlatform } from '../helpers/fakeIm'

afterEach(cleanup)

const friendRaw = (id: string, nickname: string, over: object = {}) =>
  ({ user_id: id, nickname, avatar_url: '', remark: '', group_ids: [], mutual: true, created_at: '2026-10-12 09:00:00', ...over })
const bodyOf = (p: FakePlatform, method: string, path: string) =>
  JSON.parse(p.requests.find((r) => r.method === method && r.url.includes(path))!.body!)

/** 登录 + 好友、分组、申请的默认响应。 */
async function setup(friends: object[] = [], groups: object[] = []) {
  const r = await loggedInIm()
  r.p.routes['GET /friends'] = () => ok({ items: friends, next_cursor: '' })
  r.p.routes['GET /friend-groups'] = () => ok({ items: groups })
  r.p.routes['GET /friend-requests'] = () => ok({ items: [], next_cursor: '' })
  return r
}

test('通讯录：首字母分节（含英文名、备注优先）；本地搜索按备注昵称过滤，搜索时入口收起', async () => {
  const { im } = await setup([
    friendRaw('u2', '林晓', { remark: '陈总' }), friendRaw('u3', '冯雪'), friendRaw('u4', 'alice'), friendRaw('u5', '王磊'),
  ], [{ id: 1, name: '同事', sort: 0 }])
  render(<GuokitImUi im={im}><ImContacts /></GuokitImUi>)
  await act(flush)
  const heads = [...document.querySelectorAll('.gkim-indexed__head')].map((e) => e.textContent)
  expect(heads).toEqual(['A', 'C', 'F', 'W'])
  expect(within(screen.getByRole('region', { name: 'C' })).getByText('陈总')).toBeTruthy()
  expect(screen.getByText('（林晓）')).toBeTruthy()
  expect(screen.getByRole('button', { name: '全部 4' })).toBeTruthy()
  fireEvent.change(screen.getByRole('searchbox', { name: '搜索备注或昵称' }), { target: { value: '林' } })
  expect([...document.querySelectorAll('.gkim-friend__name')].map((e) => e.textContent)).toEqual(['陈总'])
  expect(screen.queryByText('新的朋友')).toBeNull()
  fireEvent.change(screen.getByRole('searchbox'), { target: { value: '没有这个人' } })
  expect(screen.getByText('还没有好友')).toBeTruthy()
  im.dispose()
})

test('资料卡：好友形态有备注分组、成为好友日期、发消息；陌生人形态填附言发申请，拒绝时按钮下给原因', async () => {
  const { im, p } = await setup([friendRaw('u2', '林晓', { remark: '小林摄影', group_ids: [1] })], [{ id: 1, name: '同事', sort: 0 }])
  const { unmount } = render(<GuokitImUi im={im}><ImUserCard userId="u2" /></GuokitImUi>)
  await act(flush)
  expect(screen.getByText('小林摄影')).toBeTruthy()
  expect(screen.getByText('昵称：林晓')).toBeTruthy()
  expect(screen.getByText('同事')).toBeTruthy()
  expect(screen.getByText('2026/10/12')).toBeTruthy()
  expect(screen.getByRole('button', { name: '发消息' })).toBeTruthy()
  unmount()

  rememberUser(im, 'u9', { nickname: '冯雪' })
  p.routes['POST /friends'] = () => ok({ status: 'pending', request_id: 9 })
  render(<GuokitImUi im={im} me={{ nickname: '小明' }}><ImUserCard userId="u9" /></GuokitImUi>)
  await act(flush)
  expect(screen.getByText('冯雪')).toBeTruthy()
  expect(screen.getByText('还不是好友')).toBeTruthy()
  const box = screen.getByRole('textbox', { name: '发送添加朋友申请' }) as HTMLTextAreaElement
  expect(box.value).toBe('我是小明')
  expect(box.maxLength).toBe(50)
  fireEvent.click(screen.getByRole('button', { name: '发送申请' }))
  await act(flush)
  expect(bodyOf(p, 'POST', '/friends')).toEqual({ target: 'u9', message: '我是小明' })
  expect(screen.getByText('申请已发送')).toBeTruthy()
  p.routes['POST /friends'] = () => fail('IM_FRIEND_ADD_DENIED')
  fireEvent.click(screen.getByRole('button', { name: '发送申请' }))
  await act(flush)
  expect(screen.getByRole('alert').textContent).toBe('对方不允许加好友')
  im.dispose()
})

test('添加朋友：空输入不能搜；命中显示卡片、没找到、搜到自己', async () => {
  const { im, p } = await setup()
  let user: object | null = { user_id: 'u3', nickname: '冯雪', matched_by: 'search_key', is_friend: false, is_self: false }
  p.routes['GET /users/search'] = () => ok({ user })
  render(<GuokitImUi im={im}><ImAddFriend /></GuokitImUi>)
  const input = screen.getByRole('searchbox', { name: '账号或搜索号' })
  const btn = screen.getByRole('button', { name: '搜索' })
  expect((btn as HTMLButtonElement).disabled).toBe(true)
  const search = async (q: string) => {
    fireEvent.change(input, { target: { value: q } })
    fireEvent.click(btn)
    await act(flush)
  }
  await search('linxiao')
  expect(screen.getByText('冯雪')).toBeTruthy()
  expect(screen.getByText('搜索号：linxiao')).toBeTruthy()
  expect(screen.getByRole('button', { name: '查看' })).toBeTruthy()
  user = null
  await search('nobody')
  expect(screen.getByText('没有找到该用户')).toBeTruthy()
  user = { user_id: 'u1', nickname: '我', matched_by: 'user_id', is_friend: false, is_self: true }
  await search('u1')
  expect(screen.getByText('这是你自己')).toBeTruthy()
  im.dispose()
})

test('新的朋友：同意收到的申请后该行显示已添加', async () => {
  const { im, p } = await setup()
  p.routes['GET /friend-requests'] = (r) => ok({
    items: r.url.includes('box=in')
      ? [{ request_id: 5, user_id: 'u3', nickname: '冯雪', message: '我是摄影展上认识的冯雪', status: 'pending', created_at: '2026-12-06 09:00:00', updated_at: '2026-12-06 09:00:00' }]
      : [],
    next_cursor: '',
  })
  p.routes['POST /friend-requests/5/accept'] = () => ok(friendRaw('u3', '冯雪'))
  render(<GuokitImUi im={im}><ImNewFriends /></GuokitImUi>)
  await act(flush)
  expect(screen.getByText('我是摄影展上认识的冯雪')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: '同意' }))
  await act(flush)
  expect(p.requests.some((r) => r.method === 'POST' && r.url.endsWith('/friend-requests/5/accept'))).toBe(true)
  expect(screen.getByText('已添加')).toBeTruthy()
  expect(screen.queryByRole('button', { name: '同意' })).toBeNull()
  im.dispose()
})

test('备注与分组：改备注、勾分组，「完成」调 setFriend 只带改过的字段', async () => {
  const { im, p } = await setup([friendRaw('u2', '林晓', { group_ids: [2] })], [{ id: 1, name: '同事', sort: 0 }, { id: 2, name: '家人', sort: 1 }])
  p.routes['PUT /friends/u2'] = () => ok(friendRaw('u2', '林晓', { remark: '林总监', group_ids: [1, 2] }))
  render(<GuokitImUi im={im}><FriendSettings userId="u2" /></GuokitImUi>)
  await act(flush)
  fireEvent.change(screen.getByRole('textbox', { name: '备注' }), { target: { value: ' 林总监 ' } })
  fireEvent.click(screen.getByRole('button', { name: '同事' }))
  expect(screen.getByRole('button', { name: '同事' }).getAttribute('aria-pressed')).toBe('true')
  fireEvent.click(screen.getByRole('button', { name: '完成' }))
  await act(flush)
  expect(bodyOf(p, 'PUT', '/friends/u2')).toEqual({ remark: '林总监', group_ids: [1, 2] })
  im.dispose()
})

test('宽屏工作区：通讯录选好友在主区出资料卡，「备注和分组」进右侧抽屉', async () => {
  const setWidth = mockResizeObserver()
  const { im } = await setup([friendRaw('u2', '林晓')])
  const { container } = render(<GuokitImUi im={im}><ImWorkspace /></GuokitImUi>)
  act(() => setWidth(1280))
  fireEvent.click(screen.getByRole('button', { name: '通讯录' }))
  await act(flush)
  fireEvent.click(screen.getByRole('button', { name: /林晓/ }))
  expect(container.querySelector('.gkim-main .gkim-usercard--main')).not.toBeNull()
  expect(container.querySelector('.gkim-friend--selected')).not.toBeNull()
  fireEvent.click(screen.getByRole('button', { name: /备注和分组/ }))
  expect(container.querySelector('.gkim-drawer .gkim-friendsettings')).not.toBeNull()
  im.dispose()
})
