import { useEffect, useState, type ReactNode } from 'react'
import { messageCard, userCardOf, type ImCard, type ImMessage, type ImUserCard } from '@guokit-dev/im'
import { useImUi } from '../context'
import { openUserCard } from '../contacts/shared'
import { useNavContext } from '../navigator'
import { Avatar } from '../widgets/Avatar'
import { Icon } from '../widgets/Icon'
import { RatingCard, ratingSessionId } from './cs/RatingCard'

export interface BubbleProps {
  message: ImMessage
  /** 本设备刚发的附件的 objectURL，上传完成前做占位。 */
  localUrl?: string | null
  /** 上传进度 0–1；null 表示没在上传。 */
  progress?: number | null
  /** 这条语音正在播放。 */
  playing?: boolean
  onImageClick?: (m: ImMessage) => void
  onVideoClick?: (m: ImMessage) => void
  onVoiceClick?: (m: ImMessage) => void
}

/** 异步取现签地址；组件存活期间只取一次，失败当没有。 */
function useAsyncUrl(load: (() => Promise<string | null>) | null): string | null {
  const [url, setUrl] = useState<string | null>(null)
  const enabled = load !== null
  useEffect(() => {
    if (!load) return
    let alive = true
    Promise.resolve().then(load).then((u) => { if (alive) setUrl(u) }, () => {})
    return () => { alive = false }
    // 只在可取时取一次（发送中 → 已发出时再取）。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [enabled])
  return url
}

/** 按宽高等比缩进 max 见方，最小 min（同 Flutter `_fit`）。 */
function fit(w: unknown, h: unknown, max = 180, min = 80) {
  const ww = typeof w === 'number' && w > 0 ? w : max
  const hh = typeof h === 'number' && h > 0 ? h : max
  const scale = max / Math.max(ww, hh)
  const clamp = (v: number) => Math.min(max, Math.max(min, v))
  return { width: clamp(ww * scale), height: clamp(hh * scale) }
}

export function formatFileSize(bytes: number | null): string {
  if (bytes == null) return ''
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`
}

export function formatDuration(sec: number | null): string {
  if (sec == null) return ''
  const s = Math.round(sec)
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`
}

/** 新标签页打开；跨域时 `<a download>` 会被浏览器忽略，所以文件也走新标签页。 */
export function openExternal(url: string) {
  window.open(url, '_blank', 'noopener')
}

const MENTION = /@[^\s@]+/g

/** 带底色的文字气泡。群消息里 `@昵称` 高亮。 */
export function TextBubble({ message: m, text, children }: { message: ImMessage; text?: string; children?: ReactNode }) {
  const raw = text ?? (typeof m.content.text === 'string' ? m.content.text : '')
  let body: ReactNode = children ?? raw
  if (!children && m.groupId && Array.isArray(m.content.at)) {
    const out: ReactNode[] = []
    let i = 0
    for (const x of raw.matchAll(MENTION)) {
      if (x.index! > i) out.push(raw.slice(i, x.index))
      out.push(<span key={x.index} className="gkim-mention">{x[0]}</span>)
      i = x.index! + x[0].length
    }
    if (i < raw.length) out.push(raw.slice(i))
    body = out
  }
  return <div className={`gkim-bubble gkim-bubble--text${m.isSelf ? ' gkim-bubble--self' : ''}`}>{body}</div>
}

function ProgressMask({ p }: { p: number | null | undefined }) {
  if (p == null) return null
  return <span className="gkim-media__mask">{Math.round(p * 100)}%</span>
}

function ImageBubble({ message: m, localUrl, progress, onImageClick }: BubbleProps) {
  const { im, strings: s } = useImUi()
  const sent = m.status === 'sent'
  const remote = useAsyncUrl(sent && !localUrl ? () => im.imageUrl(m) : null)
  const [broken, setBroken] = useState(false)
  const src = localUrl ?? remote
  const size = fit(m.content.width, m.content.height)
  const img = src && !broken
    ? <img src={src} alt={s.image} onError={() => setBroken(true)} />
    : <span className="gkim-media__ph"><Icon name="image" /></span>
  const style = { width: size.width, height: size.height }
  if (sent && onImageClick) {
    return <button type="button" className="gkim-media" style={style} aria-label={s.image} onClick={() => onImageClick(m)}>{img}<ProgressMask p={progress} /></button>
  }
  return <span className="gkim-media" style={style}>{img}<ProgressMask p={progress} /></span>
}

function VideoBubble({ message: m, progress, onVideoClick }: BubbleProps) {
  const { im, strings: s } = useImUi()
  const sent = m.status === 'sent'
  const cover = useAsyncUrl(sent ? () => im.videoCoverUrl(m) : null)
  const size = fit(m.content.width, m.content.height, 200)
  const inner = (
    <>
      {cover ? <img src={cover} alt="" /> : <span className="gkim-media__dark" />}
      {progress == null && <span className="gkim-media__play"><Icon name="play" size={28} /></span>}
      <ProgressMask p={progress} />
      <span className="gkim-media__dur">{formatDuration(m.duration)}</span>
    </>
  )
  const style = { width: size.width, height: size.height }
  if (sent && onVideoClick) {
    return <button type="button" className="gkim-media" style={style} aria-label={s.video} onClick={() => onVideoClick(m)}>{inner}</button>
  }
  return <span className="gkim-media" style={style}>{inner}</span>
}

function VoiceBubble({ message: m, playing, onVoiceClick }: BubbleProps) {
  const { strings: s } = useImUi()
  const sec = m.duration ?? 0
  // 宽度随时长变长，60 秒封顶，同 Flutter。
  const width = 80 + Math.min(sec, 60) * 2
  return (
    <button type="button" className={`gkim-bubble gkim-bubble--voice${m.isSelf ? ' gkim-bubble--self' : ''}`}
      style={{ width }} aria-label={`${s.voice} ${formatDuration(m.duration)}`} aria-pressed={playing}
      disabled={m.status !== 'sent'} onClick={() => onVoiceClick?.(m)}>
      <Icon name={playing ? 'pause' : 'play'} size={16} />
      <span>{Math.round(sec)}″</span>
    </button>
  )
}

function FileBubble({ message: m, progress }: BubbleProps) {
  const { im, strings: s } = useImUi()
  const name = m.fileName ?? s.file
  const dot = name.lastIndexOf('.')
  const ext = dot > 0 && dot < name.length - 1 ? name.slice(dot + 1).toUpperCase().slice(0, 4) : '?'
  const open = async () => {
    const url = await im.fileUrl(m).catch(() => null)
    if (url) openExternal(url)
  }
  return (
    <button type="button" className="gkim-framed gkim-file" disabled={m.status !== 'sent'} onClick={open}>
      <span className="gkim-file__info">
        <span className="gkim-file__name">{name}</span>
        <span className="gkim-file__size">{formatFileSize(m.fileSize)}</span>
        {progress != null && <span className="gkim-progress"><span style={{ width: `${Math.round(progress * 100)}%` }} /></span>}
      </span>
      <span className="gkim-file__ext">{ext}</span>
    </button>
  )
}

function LocationBubble({ message: m }: BubbleProps) {
  const { strings: s, callbacks } = useImUi()
  const name = typeof m.content.name === 'string' ? m.content.name.trim() : ''
  const address = typeof m.content.address === 'string' ? m.content.address.trim() : ''
  const inner = (
    <>
      <span className="gkim-location__text">
        <span className="gkim-location__name">{name || s.location}</span>
        {address && <span className="gkim-location__addr">{address}</span>}
      </span>
      <span className="gkim-location__map"><Icon name="location" size={32} /></span>
    </>
  )
  const onTap = callbacks.onLocationTap
  // 宿主没接 onLocationTap 时不可点。
  if (!onTap) return <div className="gkim-framed gkim-location">{inner}</div>
  return <button type="button" className="gkim-framed gkim-location" onClick={() => onTap(m)}>{inner}</button>
}

function CardBubble({ message: m, card }: { message: ImMessage; card: ImCard }) {
  const { strings: s, callbacks } = useImUi()
  const link = card.webLink ?? card.appLink
  const onClick = callbacks.onCardTap ? () => callbacks.onCardTap!(card, m) : link ? () => openExternal(link) : undefined
  const inner = (
    <>
      {card.kind != null && <span className="gkim-card__kind">{s.cardKinds[card.kind] ?? s.cardKindOther}</span>}
      <span className="gkim-card__main">
        {card.image && <img className="gkim-card__img" src={card.image} alt="" />}
        <span className="gkim-card__text">
          <span className="gkim-card__title">{card.title}</span>
          {card.subtitle && <span className="gkim-card__sub">{card.subtitle}</span>}
        </span>
      </span>
      {card.fields.length > 0 && (
        <span className="gkim-card__fields">
          {card.fields.slice(0, 4).map((f, i) => (
            <span key={i} className="gkim-card__field"><span>{f.label}</span><span>{f.value}</span></span>
          ))}
        </span>
      )}
    </>
  )
  if (!onClick) return <div className="gkim-framed gkim-card">{inner}</div>
  return <button type="button" className="gkim-framed gkim-card" onClick={onClick}>{inner}</button>
}

/** 个人名片：头像 + 昵称，分隔线下小字「个人名片」。点开资料卡并带上这条消息的 id（陌生人加好友时记推荐人）；点自己的不响应。 */
function UserCardBubble({ message: m, card }: { message: ImMessage; card: ImUserCard }) {
  const { im, strings: s, callbacks } = useImUi()
  const nav = useNavContext()
  const name = card.nickname || card.userId
  const open = () => openUserCard({ im, callbacks, nav }, card.userId, { nickname: card.nickname, avatarUrl: card.avatarUrl },
    'userCard', m.id ?? undefined)
  return (
    <button type="button" className="gkim-framed gkim-ucard" aria-label={`${s.userCardLabel} ${name}`} onClick={open}>
      <span className="gkim-ucard__main">
        <Avatar id={card.userId} name={name} url={card.avatarUrl || undefined} size={40} />
        <span className="gkim-ucard__name">{name}</span>
      </span>
      <span className="gkim-ucard__label">{s.userCardLabel}</span>
    </button>
  )
}

/** 气泡内容：宿主 messageRenderers 优先，返回 null 走默认。 */
export function MessageContent(props: BubbleProps) {
  const { messageRenderers, strings: s } = useImUi()
  const m = props.message
  const custom = messageRenderers[m.type]?.(m)
  if (custom != null) return <>{custom}</>
  switch (m.type) {
    case 'text': return <TextBubble message={m} />
    case 'image': return <ImageBubble {...props} />
    case 'file': return <FileBubble {...props} />
    case 'location': return <LocationBubble {...props} />
    case 'video': return <VideoBubble {...props} />
    case 'voice': return <VoiceBubble {...props} />
    case 'custom': {
      // 客服评价邀请在业务卡片之前判（宿主 messageRenderers.custom 更先，见上）。
      const sid = ratingSessionId(m)
      if (sid !== null) return <RatingCard message={m} sessionId={sid} />
      const card = messageCard(m)
      if (card) return <CardBubble message={m} card={card} />
      const desc = m.content.desc
      return <TextBubble message={m} text={typeof desc === 'string' && desc ? desc : s.unsupported} />
    }
    case 'user_card': {
      const card = userCardOf(m)
      return card ? <UserCardBubble message={m} card={card} /> : <TextBubble message={m} text={s.unsupported} />
    }
    default: return <TextBubble message={m} text={s.unsupported} />
  }
}
