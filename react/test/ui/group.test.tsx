// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test, vi } from 'vitest'
import { GuokitImUi } from '../../src'
import { ImGroupInfo } from '../../src/ui/group/GroupInfo'
import { GroupMembersPage } from '../../src/ui/group/GroupMembers'
import { GroupNoticePage } from '../../src/ui/group/GroupNotice'
import { SelectFriendsDialog } from '../../src/ui/group/SelectFriends'
import { at, convRaw, flush, loggedInIm, ok } from '../helpers/fakeIm'

afterEach(cleanup)

const groupRaw = (over: object = {}) => ({ group_id: 'g1', conversation_id: 9, name: '产品群', owner_id: 'u1', member_count: 3, role: 2, ...over })
const memberRaw = (id: string, nickname: string, role = 0, over: object = {}) => ({ user_id: id, nickname, role, joined_at: at, ...over })
const groupConv = convRaw({ conversation_id: 9, type: 'group', peer: null, group: { group_id: 'g1', name: '产品群', member_count: 3, role: 2 } })

async function setup(group: object, members = [memberRaw('u1', '我', 2), memberRaw('u2', '林晓'), memberRaw('u3', '王磊', 1)]) {
  const r = await loggedInIm([groupConv])
  r.p.routes['GET /groups/g1'] = () => ok(groupRaw(group))
  r.p.routes['GET /groups/g1/members'] = () => ok({ items: members, next_cursor: '' })
  return r
}
const bodyOf = (p: { requests: { method: string; url: string; body?: string }[] }, method: string, path: string) =>
  JSON.parse(p.requests.find((r) => r.method === method && r.url.includes(path))!.body!)

test('群资料：群主看到群管理、转让与解散，点退出提示先转让；普通成员（仅管理员可邀请）只剩退出，群名不可点', async () => {
  const { im } = await setup({ role: 2 })
  const { unmount } = render(<GuokitImUi im={im}><ImGroupInfo groupId="g1" /></GuokitImUi>)
  expect(await screen.findByText('群号 g1 · 3 人')).toBeTruthy()
  await act(flush)
  for (const n of ['邀请', '移出', '群聊名称', '转让群主', '解散群聊', '群管理员']) expect(screen.getByRole('button', { name: new RegExp(n) })).toBeTruthy()
  expect(screen.getByRole('switch', { name: '全员禁言' })).toBeTruthy()
  expect(screen.getByRole('switch', { name: '消息免打扰' })).toBeTruthy()
  expect(screen.getByText('查找聊天记录')).toBeTruthy() // 有本地群会话才显示（FC §3.2）
  fireEvent.click(screen.getByRole('button', { name: '退出群聊' }))
  expect(await screen.findByText('群主要先转让群主，才能退出群聊', { selector: '.gkim-toast' })).toBeTruthy()
  unmount()
  im.dispose()

  const m = await setup({ role: 0, invite_admin_only: true })
  render(<GuokitImUi im={m.im}><ImGroupInfo groupId="g1" /></GuokitImUi>)
  expect(await screen.findByText('群号 g1 · 3 人')).toBeTruthy()
  await act(flush)
  expect(screen.getByRole('button', { name: '退出群聊' })).toBeTruthy()
  for (const n of ['邀请', '移出', '转让群主', '解散群聊']) expect(screen.queryByRole('button', { name: n })).toBeNull()
  expect(screen.queryByRole('switch', { name: '全员禁言' })).toBeNull()
  expect(screen.queryByRole('button', { name: /群聊名称/ })).toBeNull()
  expect(screen.getAllByRole('listitem').length).toBe(3)
  m.im.dispose()
})

test('群成员：群主从「…」菜单选禁言 1 小时，调 setGroupMember(muteMinutes: 60)；自己那行没有「…」', async () => {
  const { im, p } = await setup({ role: 2 })
  p.routes['PUT /groups/g1/members/u2'] = () => ok({})
  render(<GuokitImUi im={im}><GroupMembersPage groupId="g1" /></GuokitImUi>)
  fireEvent.click(await screen.findByRole('button', { name: '更多 林晓' }))
  expect(screen.queryByRole('button', { name: '更多 我' })).toBeNull()
  expect(screen.getByRole('menuitem', { name: /设为管理员/ })).toBeTruthy()
  fireEvent.mouseEnter(screen.getByRole('menuitem', { name: /禁言/ }))
  await act(async () => { fireEvent.click(screen.getByRole('menuitem', { name: '1 小时' })); await flush() })
  expect(bodyOf(p, 'PUT', '/groups/g1/members/u2')).toEqual({ mute_minutes: 60 })
  im.dispose()
})

test('选择好友：发起群聊调 createGroup（默认群名）后打开群聊；没选人时完成不可点；邀请模式已在群里的置灰', async () => {
  const { im, p } = await setup({ role: 2 })
  p.routes['GET /friends'] = () => ok({ items: [{ user_id: 'u2', nickname: '林晓' }, { user_id: 'u4', nickname: '冯雪' }], next_cursor: '' })
  p.routes['POST /groups'] = () => ok({ group: groupRaw({ group_id: 'g2', conversation_id: 20 }), skipped: [{ user_id: 'u4', reason: 'blocked' }] })
  p.routes['GET /conversations/20'] = () => ok(convRaw({ conversation_id: 20, type: 'group', peer: null, group: { group_id: 'g2', name: '' } }))
  const onOpen = vi.fn()
  const { unmount } = render(<GuokitImUi im={im} me={{ nickname: '我' }} callbacks={{ onOpenConversation: onOpen }}><SelectFriendsDialog /></GuokitImUi>)
  const done = screen.getByRole('button', { name: '完成' }) as HTMLButtonElement
  expect(done.disabled).toBe(true)
  fireEvent.click(await screen.findByRole('checkbox', { name: '林晓' }))
  fireEvent.click(screen.getByRole('checkbox', { name: '冯雪' }))
  await act(async () => { fireEvent.click(screen.getByRole('button', { name: '完成（2）' })); await flush() })
  expect(bodyOf(p, 'POST', '/groups')).toEqual({ name: '我、林晓、冯雪', members: ['u2', 'u4'] })
  expect(onOpen).toHaveBeenCalledWith(expect.objectContaining({ groupId: 'g2' }), expect.anything())
  expect(screen.getByText('1 人未能加入')).toBeTruthy()
  unmount()

  render(<GuokitImUi im={im}><SelectFriendsDialog groupId="g1" /></GuokitImUi>)
  await act(flush)
  expect((screen.getByRole('checkbox', { name: '林晓' }) as HTMLInputElement).disabled).toBe(true)
  expect(screen.getByText('已在群里')).toBeTruthy()
  expect((screen.getByRole('checkbox', { name: '冯雪' }) as HTMLInputElement).disabled).toBe(false)
  im.dispose()
})

test('群公告：管理员编辑后发布调 updateGroup({notice})，回到查看态；内容没改时发布不可点', async () => {
  const { im, p } = await setup({ role: 1, notice: '旧公告', notice_by: 'u3', notice_at: at })
  p.routes['PUT /groups/g1'] = () => ok(groupRaw({ role: 1, notice: '新公告', notice_by: 'u1', notice_at: at }))
  render(<GuokitImUi im={im}><GroupNoticePage groupId="g1" /></GuokitImUi>)
  expect(await screen.findByText('旧公告')).toBeTruthy()
  fireEvent.click(screen.getByRole('button', { name: '编辑' }))
  expect((screen.getByRole('button', { name: '发布' }) as HTMLButtonElement).disabled).toBe(true)
  fireEvent.change(screen.getByRole('textbox', { name: '群公告' }), { target: { value: ' 新公告 ' } })
  expect(screen.getByText('5 / 1000')).toBeTruthy()
  await act(async () => { fireEvent.click(screen.getByRole('button', { name: '发布' })); await flush() })
  expect(bodyOf(p, 'PUT', '/groups/g1')).toEqual({ notice: '新公告' })
  expect(screen.getByText('新公告')).toBeTruthy()
  expect(screen.queryByRole('textbox')).toBeNull()
  im.dispose()
})
