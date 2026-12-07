import { expect, test } from 'vitest'
import { callbackAck, callbackAllow, callbackReject, verifyCallback } from '../src/index.js'

// 三门语言共用的固定向量（spec 第 4 节）
const SECRET = 's3cret'
const TS = '1700000000'
const BODY = '{"event":"before_send","data":{"from":"u1","to":"u2"}}'
const SIG = '5875f644ee21d2b48c6b85c0e89d675b8cb522edc45884eaa7f8442b392b6917'
const now = 1700000100

const invalid = (f: () => unknown) => expect(f).toThrow(expect.objectContaining({ code: 'CALLBACK_INVALID' }))

test('通过：字符串与 Buffer 都行', () => {
  expect(verifyCallback(BODY, TS, SIG, SECRET, { now })).toEqual({ name: 'before_send', data: { from: 'u1', to: 'u2' } })
  expect(verifyCallback(Buffer.from(BODY), TS, SIG, SECRET, { now }).name).toBe('before_send')
})

test('不通过：改一个字节、过期、非数字或缺失时间戳、签名大写', () => {
  invalid(() => verifyCallback(BODY.replace('u2', 'u3'), TS, SIG, SECRET, { now }))
  invalid(() => verifyCallback(BODY, TS, SIG, SECRET, { now: 1700000301 }))
  expect(verifyCallback(BODY, TS, SIG, SECRET, { now: 1700000500, windowSeconds: 600 }).name).toBe('before_send')
  invalid(() => verifyCallback(BODY, '17e8', SIG, SECRET, { now }))
  invalid(() => verifyCallback(BODY, undefined, SIG, SECRET, { now }))
  invalid(() => verifyCallback(BODY, TS, SIG.toUpperCase(), SECRET, { now }))
})

test('应答串与 PHP 字节一致', () => {
  expect(callbackAllow()).toBe('{"code":0,"data":{"allow":true}}')
  expect(callbackReject('含中文/斜杠')).toBe('{"code":0,"data":{"allow":false,"reason":"含中文/斜杠"}}')
  expect(callbackAck()).toBe('{"code":0}')
})
