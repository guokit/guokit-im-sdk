// core 层公开 API：不依赖 React，除 media 的 readVideoMeta / ObjectUrlRegistry 外不碰 DOM。
export { ListenerSet, type ExternalStore } from './externalStore'
export { conversationsStore, totalUnreadStore, connectionStore, friendsStore } from './imStore'
export { cachedFeatures } from './features'
export { ChatController, anchorTarget, type ChatTarget, type ChatSnapshot, type ChatTargetInfo } from './chatController'
export { MemberCache } from './memberCache'
export { MentionEditing, mentionToken, type ImMention, type TextEdit } from './mention'
export {
  conversationTitle,
  conversationSummary,
  formatUnread,
  formatConversationTime,
  formatMessageTime,
  isTipMessage,
  tipText,
} from './format'
export {
  classifyFile,
  checkSize,
  readVideoMeta,
  ObjectUrlRegistry,
  type MediaKind,
  type SizeIssue,
  type VideoMeta,
} from './media'
export { defaultStrings, mergeStrings, fill, type ImUiStrings } from './strings'
export { indexLetterOf, indexSections, indexLetters, type IndexLetter, type IndexSection } from './pinyinIndex'
export { GroupAvatarCache } from './groupAvatarCache'
export { searchSource, searchSnippet, highlightParts, indexOfKeyword } from './searchSnippet'
