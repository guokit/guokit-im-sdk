import { defineConfig } from 'vitest/config'

// core 单测跑在 node；组件测试（test/ui）文件头写 `// @vitest-environment jsdom`。
export default defineConfig({
  test: {
    environment: 'node',
    include: ['test/**/*.test.{ts,tsx}'],
  },
})
