import { useState } from 'react'
import type { GuokitIm } from '@guokit-dev/im'
import type { ImChatTarget, ImMoreItem } from '@guokit-dev/im-react'

interface Product {
  id: string
  title: string
  subtitle: string
  price: string
  stock: string
}

const products: Product[] = [
  { id: 'p1001', title: '无线降噪耳机', subtitle: '40 小时续航，支持双设备连接', price: '399', stock: '充足' },
  { id: 'p1002', title: '机械键盘 87 键', subtitle: '热插拔轴体，白色背光', price: '269', stock: '仅剩 12 件' },
  { id: 'p1003', title: '便携咖啡杯', subtitle: '316 不锈钢，保温 6 小时', price: '89', stock: '充足' },
]

/** 业务卡片外壳，字段上限见接入文档 §5.9。 */
function cardData(p: Product) {
  return {
    im_card: {
      kind: 'product',
      title: p.title,
      subtitle: p.subtitle,
      fields: [
        { label: '价格', value: `¥${p.price}` },
        { label: '库存', value: p.stock },
      ],
      web_link: `https://example.com/products/${p.id}`,
    },
  }
}

const bagIcon = (
  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M6 7h12l1 13H5L6 7z" /><path d="M9 7a3 3 0 0 1 6 0" />
  </svg>
)

/** 演示宿主扩展：「+」菜单里的「发商品」，选一件商品用 sendCustom 发业务卡片。 */
export function useProductItem(im: GuokitIm, notify: (text: string) => void) {
  const [target, setTarget] = useState<ImChatTarget | null>(null)

  const item: ImMoreItem = { icon: bagIcon, label: '发商品', onClick: setTarget }

  const send = async (p: Product) => {
    const t = target!
    setTarget(null)
    const m = await im.sendCustom(t.groupId ? { groupId: t.groupId } : t.to, cardData(p), `[商品] ${p.title}`)
    if (m.status === 'rejected') notify(m.errorMessage ?? '消息未能发出')
  }

  const picker = target && (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/40" onClick={() => setTarget(null)}>
      <div role="dialog" aria-modal="true" aria-label="选择商品" className="w-80 rounded-xl bg-white p-2 shadow-xl" onClick={(e) => e.stopPropagation()}>
        <h2 className="px-3 py-2 text-base font-semibold">选择商品</h2>
        {products.map((p) => (
          <button key={p.id} className="block w-full rounded-lg px-3 py-2 text-left hover:bg-gray-100" onClick={() => void send(p)}>
            <div className="text-sm font-medium">{p.title}</div>
            <div className="text-xs text-gray-500">{p.subtitle} · ¥{p.price}</div>
          </button>
        ))}
      </div>
    </div>
  )

  return { item, picker }
}
