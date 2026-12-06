import { forwardRef, useCallback, useEffect, useImperativeHandle, useLayoutEffect, useMemo, useRef, useState, type ChangeEvent, type ClipboardEvent, type KeyboardEvent, type ReactNode } from 'react'
import type { ImFeatures, ImGroupMember } from '@guokit-dev/im'
import { checkSize, classifyFile, type MediaKind } from '../../core/media'
import { MentionEditing, type ImMention } from '../../core/mention'
import { fill } from '../../core/strings'
import { useImUi } from '../context'
import type { ImChatTarget } from '../types'
import { Avatar } from '../widgets/Avatar'
import { useWideEl } from '../layout/useWide'
import { useFeedback } from '../widgets/feedback'
import { Icon } from '../widgets/Icon'
import { Menu } from '../widgets/Menu'
import { EMOJIS } from './emojis'

export interface Attachment {
  id: number
  file: File
  kind: MediaKind
}

export interface ComposerHandle {
  /** 拖进聊天区的文件：先进附件条。 */
  addFiles(files: File[]): void
}

export interface ComposerProps {
  /** 发文字（at 是 userId 列表，`@all` 为所有人）。 */
  onSend: (text: string, at: string[]) => Promise<void>
  /** 逐个发附件，按附件条顺序。 */
  onSendFile: (a: Attachment) => Promise<void>
  onTyping?: () => void
  /** 发送（含宿主「+」菜单项）之前调；返回 false 时不发、输入框与附件条保留（锚点模式先回到最新失败）。 */
  beforeSend?: () => Promise<boolean>
  /** 非 null 时禁用输入区并显示提示（已退群）。 */
  disabledHint?: string | null
  features: ImFeatures | null
  /** 群成员；非 null 时输入「@」弹出选成员。 */
  members: readonly ImGroupMember[] | null
  /** 群主、管理员可以 @所有人。 */
  canAtAll: boolean
  target: ImChatTarget | null
  /** 客服会话：「+」里不出「个人名片」。 */
  service?: boolean
  /** 点「个人名片」（已过 beforeSend）：打开选好友。不传不出这个入口。 */
  onUserCard?: () => void
}

const MAX_ROWS_PX = 6 * 21 + 8
/** 窄屏输入框：5 行（同 Flutter），16px 字免得 iOS 聚焦时放大页面。 */
const MOBILE_MAX_PX = 5 * 22 + 18
let seq = 0

/**
 * 输入区：工具栏（表情、图片 / 视频、文件、「+」）、待发送附件条、@ 选成员、Enter 发送。设计稿 04。
 * 聊天页窄于 768px 时换成手机布局（同 Flutter 设计稿 02 / 05）：一行灰底输入框、表情、「+」（有内容时换成发送），
 * 表情与「+」面板展开在输入栏下面。
 */
export const Composer = forwardRef<ComposerHandle, ComposerProps>(function Composer(p, ref) {
  const { im, strings: s, moreItems } = useImUi()
  const { toast } = useFeedback()
  const [text, setText] = useState('')
  const [tray, setTray] = useState<Attachment[]>([])
  /** 展开的面板：宽屏只有表情（浮在上方），窄屏表情与「+」面板（在输入栏下面）。 */
  const [panel, setPanel] = useState<'emoji' | 'more' | null>(null)
  const emoji = panel === 'emoji'
  const [root, setRoot] = useState<HTMLDivElement | null>(null)
  const mobile = !useWideEl(root)
  const [more, setMore] = useState<{ x: number; y: number } | null>(null)
  const [mention, setMention] = useState<{ at: number; q: string; i: number } | null>(null)
  const [busy, setBusy] = useState(false)
  const closeMore = useCallback(() => setMore(null), [])
  const ta = useRef<HTMLTextAreaElement>(null)
  const media = useRef<HTMLInputElement>(null)
  const anyFile = useRef<HTMLInputElement>(null)
  const camera = useRef<HTMLInputElement>(null)
  const mentions = useMemo(() => new MentionEditing(), [])
  const f = p.features
  const canImage = true
  const canVideo = (f?.videoMaxMb ?? 0) > 0
  const canFile = (f?.fileMaxMb ?? 0) > 0

  // 文本框随内容增高，宽屏最多 6 行（有意不同：Flutter 是 5 行，宽屏多一行），窄屏 5 行。
  useLayoutEffect(() => {
    const el = ta.current
    if (!el) return
    el.style.height = 'auto'
    el.style.height = `${Math.min(el.scrollHeight, mobile ? MOBILE_MAX_PX : MAX_ROWS_PX)}px`
  }, [text, mobile])

  // 窄屏面板开着时不把焦点还给输入框：聚焦会弹出软键盘把面板顶掉。
  const refocus = () => !(mobile && panel) && ta.current?.focus()

  const addFiles = (files: File[]) => {
    if (!f) return
    const ok: Attachment[] = []
    for (const file of files) {
      let kind = classifyFile(file)
      // 站点没开视频时视频按文件发。
      if (kind === 'video' && !canVideo) kind = 'file'
      const issue = checkSize(file, kind, f)
      if (issue) { toast(issue.reason === 'disabled' ? s.fileNotAllowed : fill(s.fileTooLarge, { mb: issue.maxMb })); continue }
      ok.push({ id: ++seq, file, kind })
    }
    if (ok.length) setTray((t) => [...t, ...ok])
  }
  useImperativeHandle(ref, () => ({ addFiles }))

  // 附件条里图片的缩略图。
  const thumbs = useMemo(() => new Map<number, string>(), [])
  useEffect(() => {
    for (const [id, url] of thumbs) if (!tray.some((a) => a.id === id)) { URL.revokeObjectURL(url); thumbs.delete(id) }
  }, [tray, thumbs])
  useEffect(() => () => { for (const url of thumbs.values()) URL.revokeObjectURL(url) }, [thumbs])
  const thumb = (a: Attachment) => {
    let u = thumbs.get(a.id)
    if (!u) { u = URL.createObjectURL(a.file); thumbs.set(a.id, u) }
    return u
  }

  const candidates = useMemo(() => {
    if (!mention || !p.members) return []
    const q = mention.q.toLowerCase()
    const me = im.currentUserId
    const list: ImMention[] = []
    if (p.canAtAll && !q) list.push({ userId: '@all', name: s.atAll })
    for (const m of p.members) {
      if (m.userId === me) continue
      if (q && !m.nickname.toLowerCase().includes(q) && !m.userId.toLowerCase().includes(q)) continue
      list.push({ userId: m.userId, name: m.nickname || m.userId })
      if (list.length >= 50) break
    }
    return list
  }, [mention, p.members, p.canAtAll, im, s])

  const pickMention = (m: ImMention) => {
    if (!mention) return
    const el = ta.current
    // 先删掉「@」后面打的筛选词，再把「@」换成「@昵称 」。
    const base = text.slice(0, mention.at + 1) + text.slice(mention.at + 1 + mention.q.length)
    const r = mentions.insert({ text: base, cursor: mention.at + 1 }, mention.at, m)
    setText(r.text)
    setMention(null)
    requestAnimationFrame(() => { el?.focus(); el?.setSelectionRange(r.cursor, r.cursor) })
  }

  const onChange = (value: string, cursor: number) => {
    const fixed = mentions.onChanged(text, { text: value, cursor })
    setText(fixed.text)
    if (fixed.text !== value) requestAnimationFrame(() => ta.current?.setSelectionRange(fixed.cursor, fixed.cursor))
    p.onTyping?.()
    if (!p.members) return
    // 光标前最近一个「@」到光标之间没有空白，就当成在选成员。
    const before = fixed.text.slice(0, fixed.cursor)
    const at = before.lastIndexOf('@')
    if (at >= 0 && !/\s/.test(before.slice(at + 1)) && (mention || fixed.text.length > text.length)) {
      setMention({ at, q: before.slice(at + 1), i: 0 })
    } else if (mention) setMention(null)
  }

  const send = async () => {
    if (busy) return
    const t = text.trim()
    if (!t && !tray.length) return
    setBusy(true)
    if (p.beforeSend && !(await p.beforeSend().catch(() => false))) {
      setBusy(false)
      return
    }
    const files = tray
    const at = mentions.atIds(text)
    setTray([])
    setText('')
    mentions.clear()
    try {
      for (const a of files) await p.onSendFile(a)
      if (t) await p.onSend(t, at)
    } finally {
      setBusy(false)
      refocus()
    }
  }

  const runMore = async (onClick: (t: ImChatTarget) => void) => {
    const target = p.target
    if (!target || (p.beforeSend && !(await p.beforeSend().catch(() => false)))) return
    onClick(target)
  }
  /** 「个人名片」入口：有聊天对象、不是客服会话。 */
  const onCard = p.target && !p.service ? p.onUserCard : undefined
  const runCard = () => { if (onCard) void runMore(() => onCard()) }

  const onKey = (e: KeyboardEvent<HTMLTextAreaElement>) => {
    if (mention && candidates.length) {
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault()
        const d = e.key === 'ArrowDown' ? 1 : -1
        setMention({ ...mention, i: (mention.i + d + candidates.length) % candidates.length })
        return
      }
      if (e.key === 'Enter' && !e.nativeEvent.isComposing) { e.preventDefault(); pickMention(candidates[mention.i]); return }
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setMention(null); return }
    }
    // 输入法组字中的 Enter 是上屏，不发送（Safari 组字结束那一下 keyCode 是 229）。
    if (e.key === 'Enter' && !e.shiftKey && !e.nativeEvent.isComposing && e.keyCode !== 229) {
      e.preventDefault()
      void send()
    }
  }

  const onPaste = (e: ClipboardEvent) => {
    const files = Array.from(e.clipboardData.files)
    if (!files.length) return
    e.preventDefault()
    addFiles(files)
  }

  const insertEmoji = (x: string) => {
    const el = ta.current
    const a = el?.selectionStart ?? text.length, b = el?.selectionEnd ?? text.length
    const next = text.slice(0, a) + x + text.slice(b)
    setText(next)
    requestAnimationFrame(() => { refocus(); el?.setSelectionRange(a + x.length, a + x.length) })
  }

  /** 窄屏：点表情 /「+」开关面板；开面板时收起软键盘，关面板时回到打字。 */
  const toggle = (which: 'emoji' | 'more') => {
    if (panel === which) { setPanel(null); ta.current?.focus() }
    else { ta.current?.blur(); setPanel(which) }
  }

  const pick = (input: HTMLInputElement | null) => { setPanel(null); input?.click() }

  const onEmojiKey = (e: KeyboardEvent<HTMLDivElement>) => {
    const btns = Array.from(e.currentTarget.querySelectorAll<HTMLButtonElement>('button'))
    const i = btns.indexOf(document.activeElement as HTMLButtonElement)
    const step = { ArrowRight: 1, ArrowLeft: -1, ArrowDown: 10, ArrowUp: -10 }[e.key]
    if (step) { e.preventDefault(); btns[Math.min(btns.length - 1, Math.max(0, i + step))]?.focus() }
    if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setPanel(null); ta.current?.focus() }
  }

  if (p.disabledHint) return <div ref={setRoot} className="gkim-composer gkim-composer--disabled">{p.disabledHint}</div>

  const accept = ['image/jpeg', 'image/png', 'image/gif', 'image/webp', ...(canVideo ? ['video/mp4', 'video/quicktime'] : [])].join(',')
  const emojiPanel = emoji && (
    <div className="gkim-emoji" role="dialog" aria-label={s.emoji} onKeyDown={onEmojiKey}>
      {EMOJIS.map((x) => <button key={x} type="button" onClick={() => insertEmoji(x)}>{x}</button>)}
    </div>
  )
  const hasContent = !!text.trim() || tray.length > 0
  const canSend = !busy && hasContent
  const onPicked = (e: ChangeEvent<HTMLInputElement>) => { addFiles(Array.from(e.target.files ?? [])); e.target.value = '' }
  const field = (
    <label className="gkim-composer__field">
      <span className="gkim-sr-only">{s.inputPlaceholder}</span>
      <textarea ref={ta} rows={1} value={text} placeholder={s.inputPlaceholder}
        aria-autocomplete={p.members ? 'list' : undefined} aria-expanded={p.members ? !!mention : undefined}
        onChange={(e) => onChange(e.target.value, e.target.selectionStart ?? e.target.value.length)}
        onClick={() => mobile && setPanel(null)}
        onKeyDown={onKey} onBlur={() => setMention(null)} />
    </label>
  )
  return (
    <div ref={setRoot} className={mobile ? 'gkim-composer gkim-composer--mobile' : 'gkim-composer'} onPaste={onPaste}>
      {!mobile && emojiPanel}
      {mention && candidates.length > 0 && (
        <ul className="gkim-mention-pick" role="listbox" aria-label={s.mentionTitle}>
          {candidates.map((m, i) => (
            <li key={m.userId} role="option" aria-selected={i === mention.i}
              onMouseDown={(e) => { e.preventDefault(); pickMention(m) }}>
              {m.userId === '@all' ? <span className="gkim-mention-pick__all"><Icon name="group" size={16} /></span>
                : <Avatar id={m.userId} name={m.name} url={p.members?.find((x) => x.userId === m.userId)?.avatarUrl} size={28} />}
              <span>{m.name}</span>
            </li>
          ))}
        </ul>
      )}
      {!mobile && <div className="gkim-composer__tools">
        <button type="button" className="gkim-iconbtn" aria-label={s.emoji} aria-expanded={emoji}
          onClick={() => setPanel(emoji ? null : 'emoji')}><Icon name="emoji" /></button>
        {canImage && <button type="button" className="gkim-iconbtn" aria-label={s.sendImageOrVideo} onClick={() => media.current?.click()}><Icon name="image" /></button>}
        {canFile && <button type="button" className="gkim-iconbtn" aria-label={s.sendFile} onClick={() => anyFile.current?.click()}><Icon name="file" /></button>}
        {p.target && (onCard || moreItems.length > 0) && (
          <button type="button" className="gkim-iconbtn" aria-label={s.more} aria-haspopup="menu"
            onClick={(e) => { const r = e.currentTarget.getBoundingClientRect(); setMore({ x: r.left, y: r.top - 8 }) }}><Icon name="plus" /></button>
        )}
      </div>}
      <input ref={media} type="file" hidden multiple accept={accept} onChange={onPicked} />
      <input ref={anyFile} type="file" hidden multiple onChange={onPicked} />
      {mobile && <input ref={camera} type="file" hidden accept={canVideo ? 'image/*,video/*' : 'image/*'} capture="environment" onChange={onPicked} />}
      {tray.length > 0 && (
        <ul className="gkim-tray" aria-label="附件">
          {tray.map((a) => (
            <li key={a.id} className="gkim-tray__item">
              {a.kind === 'image' ? <img src={thumb(a)} alt="" /> : <span className="gkim-tray__file"><Icon name={a.kind === 'video' ? 'play' : 'file'} size={18} /><span>{a.file.name}</span></span>}
              <button type="button" className="gkim-tray__x" aria-label={`${s.removeAttachment} ${a.file.name}`}
                onClick={() => setTray((t) => t.filter((x) => x.id !== a.id))}><Icon name="close" size={12} /></button>
            </li>
          ))}
        </ul>
      )}
      {/* 两种布局输入框在树里同一个位置，跨断点不重挂（焦点、输入法组字都在） */}
      <div className="gkim-composer__row">
        {field}
        {mobile && <>
          <button type="button" className="gkim-iconbtn" aria-label={emoji ? s.keyboard : s.emoji} aria-expanded={emoji}
            onClick={() => toggle('emoji')}><Icon name={emoji ? 'keyboard' : 'emoji'} size={24} /></button>
          {/* 发送中（锚点模式先回到最新）也留着发送按钮，不闪回「+」 */}
          {hasContent || busy
            ? <button type="button" className="gkim-btn gkim-btn--primary gkim-composer__send" disabled={!canSend} onClick={send}>{s.send}</button>
            : <button type="button" className={panel === 'more' ? 'gkim-iconbtn gkim-composer__more--open' : 'gkim-iconbtn'}
                aria-label={s.more} aria-expanded={panel === 'more'} onClick={() => toggle('more')}>
                <Icon name={panel === 'more' ? 'closeCircle' : 'plus'} size={24} /></button>}
        </>}
      </div>
      {!mobile && (
        <div className="gkim-composer__foot">
          <span className="gkim-composer__hint">{s.enterToSend}</span>
          <button type="button" className="gkim-btn gkim-btn--primary gkim-composer__send"
            disabled={!canSend} onClick={send}>{s.send}</button>
        </div>
      )}
      {mobile && emojiPanel}
      {mobile && panel === 'more' && (
        <div className="gkim-morepanel" role="group" aria-label={s.more}
          onKeyDown={(e) => { if (e.key === 'Escape') { e.stopPropagation(); setPanel(null); ta.current?.focus() } }}>
          <PanelItem icon={<Icon name="image" size={26} />} label={s.album} onClick={() => pick(media.current)} />
          <PanelItem icon={<Icon name="camera" size={26} />} label={s.camera} onClick={() => pick(camera.current)} />
          {canFile && <PanelItem icon={<Icon name="folder" size={26} />} label={s.fileItem} onClick={() => pick(anyFile.current)} />}
          {onCard && <PanelItem icon={<Icon name="idCard" size={26} />} label={s.userCardLabel} onClick={() => { setPanel(null); runCard() }} />}
          {p.target && moreItems.map((it, i) => (
            <PanelItem key={i} icon={it.icon ?? <Icon name="more" size={26} />} label={it.label}
              onClick={() => { setPanel(null); void runMore(it.onClick) }} />
          ))}
        </div>
      )}
      {more && p.target && (
        <Menu x={more.x} y={more.y} onClose={closeMore} label={s.more}
          entries={[
            ...(onCard ? [{ label: s.userCardLabel, icon: <Icon name="idCard" size={16} />, onSelect: runCard }] : []),
            ...moreItems.map((it) => ({ label: it.label, icon: it.icon, onSelect: () => void runMore(it.onClick) })),
          ]} />
      )}
    </div>
  )
})

function PanelItem({ icon, label, onClick }: { icon: ReactNode; label: string; onClick: () => void }) {
  return (
    <button type="button" className="gkim-morepanel__item" onClick={onClick}>
      <span className="gkim-morepanel__icon">{icon}</span>
      <span className="gkim-morepanel__label">{label}</span>
    </button>
  )
}
