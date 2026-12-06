// 产物：index.mjs / index.cjs（react、react-dom、@guokit-dev/im 外置）、style.css（整体包在 @layer gkim 里）、types/。
import { execFileSync } from 'node:child_process'
import { copyFileSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { build } from 'esbuild'

rmSync('dist', { recursive: true, force: true })
const base = {
  entryPoints: ['src/index.ts'], bundle: true, target: 'es2020', charset: 'utf8', legalComments: 'none',
  jsx: 'automatic', external: ['react', 'react-dom', 'react/jsx-runtime', '@guokit-dev/im'],
  // Next.js App Router 等 RSC 宿主：整个包都是客户端组件。
  banner: { js: "'use client';" },
}
await Promise.all([
  build({ ...base, format: 'esm', outfile: 'dist/index.mjs' }),
  build({ ...base, format: 'cjs', outfile: 'dist/index.cjs' }),
])
const css = readdirSync('src/styles').filter((f) => f.endsWith('.css')).sort()
  .map((f) => readFileSync(`src/styles/${f}`, 'utf8')).join('\n')
writeFileSync('dist/style.css', `@layer gkim {\n${css}\n}\n`)
execFileSync('npx', ['tsc', '-p', 'tsconfig.json'], { stdio: 'inherit' })
copyFileSync('../LICENSE', 'LICENSE')
