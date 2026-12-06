import { useState } from 'react'

/** 白字对比度都 ≥ 4.5:1 的底色，与 Flutter `ImAvatar` 同一组、同一算法，两端同一个人颜色一致。 */
const PALETTE = ['#0F766E', '#B45309', '#7C3AED', '#BE185D', '#4D7C0F', '#0369A1', '#9A3412', '#475569']

export function avatarColor(id: string): string {
  let h = 0
  for (let i = 0; i < id.length; i++) h = (h * 31 + id.charCodeAt(i)) & 0x7fffffff
  return PALETTE[h % PALETTE.length]
}

export function avatarInitial(name: string, id: string): string {
  const s = name.trim() || id
  if (!s) return '?'
  return String.fromCodePoint(s.codePointAt(0)!).toUpperCase()
}

export interface AvatarProps {
  /** 取底色的稳定标识（userId 或 groupId）。 */
  id: string
  /** 显示名，取第一个字作占位。 */
  name: string
  url?: string
  /** 边长 px；不传时用 `--gkim-avatar-size`。 */
  size?: number
  /** group 时用 `--gkim-group-avatar-radius`。 */
  group?: boolean
  onClick?: () => void
}

/** 头像：有图显示图，没图或加载失败显示名字首字。 */
export function Avatar({ id, name, url, size, group, onClick }: AvatarProps) {
  const [broken, setBroken] = useState<string | null>(null)
  const label = name || id
  const style = size ? { ['--gkim-av' as string]: `${size}px` } : undefined
  const cls = `gkim-avatar${group ? ' gkim-avatar--group' : ''}`
  const inner = url && broken !== url
    ? <img src={url} alt="" onError={() => setBroken(url)} />
    : <span style={{ background: avatarColor(id) }}>{avatarInitial(name, id)}</span>
  if (onClick) {
    return <button type="button" className={cls} style={style} aria-label={label} onClick={onClick}>{inner}</button>
  }
  return <span className={cls} style={style} role="img" aria-label={label}>{inner}</span>
}
