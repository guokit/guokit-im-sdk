import type { GuokitIm } from '@guokit-dev/im'
import type { ImMoreItem } from '@guokit-dev/im-react'

const pinIcon = (
  <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    <path d="M12 21s-7-6.2-7-11a7 7 0 0 1 14 0c0 4.8-7 11-7 11z" /><circle cx="12" cy="10" r="2.5" />
  </svg>
)

/**
 * 演示宿主扩展：「+」里的「位置」。组件不内置位置（选点要地图服务与 key，由接入方决定用哪家），
 * 这里只用浏览器定位取当前经纬度发出去；真实项目在 onClick 里打开自己的地图选点，拿到地名、地址再 sendLocation。
 */
export function useLocationItem(im: GuokitIm, notify: (text: string) => void): ImMoreItem {
  return {
    icon: pinIcon,
    label: '位置',
    onClick: (t) => {
      if (!navigator.geolocation) { notify('当前浏览器不支持定位'); return }
      navigator.geolocation.getCurrentPosition(
        async (pos) => {
          const m = await im.sendLocation(t.groupId ? { groupId: t.groupId } : t.to, pos.coords.latitude, pos.coords.longitude, { name: '我的位置' })
          if (m.status === 'rejected') notify(m.errorMessage ?? '消息未能发出')
        },
        (e) => notify(e.code === e.PERMISSION_DENIED ? '没有定位权限，请在浏览器里允许' : '获取位置失败'),
        { enableHighAccuracy: true, timeout: 10000 },
      )
    },
  }
}
