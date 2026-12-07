// 产物：index.mjs / index.cjs（Node 18+，零运行时依赖）、types/。
import { execFileSync } from 'node:child_process'
import { copyFileSync, rmSync } from 'node:fs'
import { build } from 'esbuild'

rmSync('dist', { recursive: true, force: true })
const base = { entryPoints: ['src/index.ts'], bundle: true, platform: 'node', target: 'node18', charset: 'utf8', legalComments: 'none' }
await Promise.all([
  build({ ...base, format: 'esm', outfile: 'dist/index.mjs' }),
  build({ ...base, format: 'cjs', outfile: 'dist/index.cjs' }),
])
execFileSync('npx', ['tsc', '-p', 'tsconfig.json'], { stdio: 'inherit' })
copyFileSync('../LICENSE', 'LICENSE')
