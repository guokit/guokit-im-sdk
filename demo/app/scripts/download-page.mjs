#!/usr/bin/env node
// 生成 im.guokit.com/download/ 的静态 index.html：应用名、版本、大小、更新日期、下载按钮与安装说明。
//
//   node demo/app/scripts/download-page.mjs <APK 路径> <版本号> [输出路径]
//
// 输出路径默认是 APK 同目录下的 index.html；下载按钮指向同目录的 APK 文件名，两者一起拷到 /opt/imsite/download/。
// 只用 Node 自带模块。
import { statSync, writeFileSync } from 'node:fs'
import { basename, dirname, join } from 'node:path'

const [apk, version, out = apk && join(dirname(apk), 'index.html')] = process.argv.slice(2)
if (!apk || !version) {
  console.error('用法：node download-page.mjs <APK 路径> <版本号> [输出路径]')
  process.exit(1)
}

const st = statSync(apk)
if (!st.isFile()) {
  console.error(`不是文件：${apk}`)
  process.exit(1)
}

const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c])
const size = st.size >= 1024 * 1024 ? `${(st.size / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(st.size / 1024))} KB`
// 产品时区固定 Asia/Shanghai；用 APK 文件的修改时间当更新日期
const date = new Intl.DateTimeFormat('zh-CN', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit' })
  .format(st.mtime).replaceAll('/', '-')
const file = basename(apk)
const name = 'guokit IM 演示'

const html = `<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>${esc(name)} · 下载</title>
<style>
  :root { --primary: #2563EB; --text: #0f172a; --muted: #64748b; --line: #e2e8f0; }
  * { box-sizing: border-box; }
  body { margin: 0; font: 16px/1.6 -apple-system, BlinkMacSystemFont, "PingFang SC", "Microsoft YaHei", sans-serif; color: var(--text); background: #f8fafc; }
  main { max-width: 480px; margin: 0 auto; padding: 32px 20px 48px; }
  .card { background: #fff; border: 1px solid var(--line); border-radius: 16px; padding: 24px; }
  h1 { margin: 0 0 4px; font-size: 24px; }
  .meta { margin: 0; color: var(--muted); font-size: 14px; }
  .btn { display: block; margin: 20px 0 0; padding: 14px; border-radius: 12px; background: var(--primary); color: #fff; text-align: center; font-size: 17px; font-weight: 600; text-decoration: none; }
  .btn:active { opacity: .85; }
  h2 { margin: 28px 0 8px; font-size: 17px; }
  ol, ul { margin: 0; padding-left: 1.3em; }
  li { margin: 4px 0; }
  .note { color: var(--muted); font-size: 14px; }
  a { color: var(--primary); }
  footer { margin-top: 28px; text-align: center; font-size: 14px; }
</style>
</head>
<body>
<main>
  <div class="card">
    <h1>${esc(name)}</h1>
    <p class="meta">Android 版 · 版本 ${esc(version)} · ${esc(size)} · 更新于 ${esc(date)}</p>
    <a class="btn" href="${esc(encodeURIComponent(file))}" download>下载安装包（APK）</a>
  </div>

  <h2>安装说明</h2>
  <ol>
    <li>点上面的按钮下载 APK。在微信里打开本页时下载不了，请点右上角「…」选择「在浏览器打开」。</li>
    <li>下载完成后点开安装包。系统提示「禁止安装未知来源应用」时，按提示允许当前浏览器或文件管理器安装未知应用，再返回继续安装。</li>
    <li>安装后打开「${esc(name)}」，选一个演示账号登录；换一台手机或打开网页版登录另一个账号，就能互发消息。</li>
  </ol>

  <h2>说明</h2>
  <ul class="note">
    <li>演示账号所有人共用，请勿发送真实的个人信息；演示数据每天凌晨清空。</li>
    <li>iOS 暂不提供安装包，可以先看官网上的截图，或直接用<a href="https://demo.im.guokit.cn/try/">网页版体验</a>。</li>
  </ul>

  <footer><a href="https://im.guokit.com">← 返回 im.guokit.com</a></footer>
</main>
</body>
</html>
`

writeFileSync(out, html)
console.log(`已生成 ${out}（${file}，${size}，${date}）`)
