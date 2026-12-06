// @vitest-environment jsdom
import { act, cleanup, fireEvent, render, screen } from '@testing-library/react'
import { afterEach, expect, test } from 'vitest'
import { GuokitImUi, ImChat } from '../../src'
import { msg } from '../core/fakeIm'
import { at, convRaw, flush, loggedInIm, ok } from '../helpers/fakeIm'

afterEach(cleanup)

const raw = (seq: number, text: string) => ({
  id: seq, client_msg_id: `c${seq}`, conversation_id: 1, seq, from: 'u2', type: 'text', content: { text }, created_at: at,
})

test('定位到消息：显示锚点行与「回到最新消息」，点了回到最新一页并退出锚点模式', async () => {
  const { im, p } = await loggedInIm([convRaw({ max_seq: 62, read_seq: 62 })])
  const asked: string[] = []
  p.routes['GET /conversations/1/messages'] = (r) => {
    const q = new URL(r.url).searchParams
    if (q.get('before_seq')) { asked.push('before'); return ok({ items: [raw(49, '更早的')], has_more: false }) }
    if (q.get('after_seq')) { asked.push('after'); return ok({ items: [raw(51, '之后的')], has_more: false }) }
    asked.push('latest')
    return ok({ items: [raw(61, '最新的'), raw(62, '最新一条')], has_more: false })
  }
  p.routes['POST /conversations/1/read'] = () => ok({ read_seq: 62 })
  p.routes['GET /me'] = () => ok({ features: {} })
  const anchor = msg({ clientMsgId: 'c50', seq: 50, from: 'u2', to: 'u1', content: { text: '第二家的报价便宜' } })

  const { container } = render(<GuokitImUi im={im}><ImChat anchor={anchor} /></GuokitImUi>)
  await act(flush)
  await act(flush)
  expect(asked.sort()).toEqual(['after', 'before'])
  expect(container.querySelector('.gkim-msglist--anchored')).not.toBeNull()
  expect(container.querySelector('.gkim-msglist__anchor--hl')?.textContent).toContain('第二家的报价便宜')
  expect(screen.getByText('更早的')).toBeTruthy()
  expect(screen.getByText('之后的')).toBeTruthy()

  fireEvent.click(screen.getByRole('button', { name: '回到最新消息' }))
  await act(flush)
  await act(flush)
  expect(asked.at(-1)).toBe('latest')
  expect(screen.getByText('最新一条')).toBeTruthy()
  expect(screen.queryByText('第二家的报价便宜')).toBeNull()
  expect(screen.queryByRole('button', { name: '回到最新消息' })).toBeNull()
  expect(container.querySelector('.gkim-msglist--anchored')).toBeNull()
  im.dispose()
})
