// 示例工程用的「接入方后端」：只在本机联调时跑，演示 tokenProvider 该向谁要令牌。真实项目里这件事由你自己的后端做，
// 而且要先校验登录态、只给当前用户签——这里为了演示，任何 user 都签。
//
//   GUOKIT_IM_API_KEY=<IM 应用 Key> node dev-token-server.mjs
// 或者把 Key 存进同目录的 .im-api-key（已 gitignore），直接 node dev-token-server.mjs。
//
// 可选：GUOKIT_IM_BASE（默认 http://127.0.0.1:8080）、PORT（默认 8097）。Node 18+，无依赖。
//   GET  /token?user=ux1   导入（或更新）该用户并签令牌，原样返回 { token, expires_at }
//   POST /kick?user=ux1    踢下线（示例自检用）
//   GET  /logo.png         一张图片，示例用 uni.downloadFile 拿到本地路径再发图
// App 真机 / 模拟器访问本机：Android 模拟器先 adb reverse tcp:8080 tcp:8080 与 tcp:8097 tcp:8097。
import { createServer } from 'node:http'
import { readFile } from 'node:fs/promises'
import { readFileSync } from 'node:fs'

const base = (process.env.GUOKIT_IM_BASE || 'http://127.0.0.1:8080').replace(/\/$/, '')
let key = process.env.GUOKIT_IM_API_KEY
if (!key) {
	try {
		key = readFileSync(new URL('./.im-api-key', import.meta.url), 'utf8').trim()
	} catch {}
}
const port = Number(process.env.PORT || 8097)
if (!key) {
	console.error('先设 GUOKIT_IM_API_KEY 或写 .im-api-key（后台「IM → 应用」里建一个应用拿 Key）')
	process.exit(1)
}

async function server(method, path, body) {
	const r = await fetch(base + '/api/im/v1/server' + path, {
		method,
		headers: { 'X-Api-Key': key, 'Content-Type': 'application/json' },
		body: body ? JSON.stringify(body) : undefined,
	})
	const d = await r.json()
	if (d.code !== 0) throw new Error(`${path}: ${d.code} ${d.message}`)
	return d.data
}

createServer(async (req, res) => {
	const url = new URL(req.url, 'http://x')
	const user = url.searchParams.get('user') || ''
	const send = (status, body, type = 'application/json') => {
		res.writeHead(status, { 'Content-Type': type, 'Access-Control-Allow-Origin': '*' })
		res.end(body)
	}
	if (req.method === 'OPTIONS') {
		res.writeHead(204, { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Methods': 'GET, POST', 'Access-Control-Allow-Headers': '*' })
		res.end()
		return
	}
	try {
		if (url.pathname === '/token' && /^[\w@.-]{1,64}$/.test(user)) {
			await server('PUT', `/users/${encodeURIComponent(user)}`, { nickname: user, avatar_url: '' })
			send(200, JSON.stringify(await server('POST', `/users/${encodeURIComponent(user)}/token`)))
		} else if (url.pathname === '/kick' && req.method === 'POST' && user) {
			await server('POST', `/users/${encodeURIComponent(user)}/kick`)
			send(200, '{}')
		} else if (url.pathname === '/logo.png') {
			send(200, await readFile(new URL('./static/logo.png', import.meta.url)), 'image/png')
		} else {
			send(404, '{}')
		}
	} catch (e) {
		send(500, JSON.stringify({ message: String(e.message || e) }))
	}
}).listen(port, () => console.log(`dev token server: http://127.0.0.1:${port} → ${base}`))
