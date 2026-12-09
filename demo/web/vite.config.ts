import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

export default defineConfig({
  // 部署在 demo.im.guokit.cn/try/ 下：构建产物里的资源路径都带这个前缀；接口不受影响（同域 /demo/...）
  base: '/try/',
  plugins: [react(), tailwindcss()],
  // 组件包以 file: 链进来，它自己的 node_modules 里也有一份 React：去重，否则 hooks 报两份 React
  resolve: { dedupe: ['react', 'react-dom', '@guokit-dev/im'] },
  server: { port: 5174, host: '127.0.0.1' },
})
