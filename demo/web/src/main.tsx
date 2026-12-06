import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
// 组件样式放在宿主 CSS（含 Tailwind）之后引入
import '@guokit-dev/im-react/style.css'
import { App } from './App'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
