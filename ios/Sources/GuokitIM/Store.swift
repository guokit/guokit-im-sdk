// 对应 Dart：flutter/lib/src/store.dart、store_factory.dart、store_factory_memory.dart、store_factory_sqlite.dart
//
// 本地存储接口（spec §3.4）与两种实现共用的合并规则。
//
// 实现：`StoreSQLite.swift`（默认，每用户一个库文件）、`StoreMemory.swift`（只在内存，接入方可注入）。
//
// 约定：
// - 「已确认消息」= 有 `conversationId` 与 `seq` 的消息（服务端接收过）；
//   「未确认消息」= 本设备发出、`seq` 为空的 sending / failed / rejected 消息。
// - 除 `open` / `deleteAll` 外，所有方法都要求已 open，否则抛 `ImStateError.notOpen`。
//
// 与 Dart 的不可直译处：
// - Dart 的 `abstract class` 改成 `protocol ImStore: Sendable`，方法一律 `async throws`（实现可以是 actor）；
//   同步 getter `userId` 改成 `get async throws`。
// - Dart 的命名可选参数默认值（`messages(limit: 30)`、`setReadSeq(readCseq:)`）由协议扩展补上。
// - Dart 的 record `ImUpsertResult` 改成结构体。
// - Dart 抛的 `StateError` / `UnsupportedError` 改成 `ImStateError`（Errors.swift）。
// - Dart 按平台条件导入选默认存储（`store_factory*.dart`）；iOS 只有 SQLite 一种，见文末 `createDefaultStore()`。
import Foundation

/// `ImStore.upsertMessage` 的结果。
///
/// - `message`：合并后实际落库的那条。
/// - `inserted`：true 表示本地原来没有（按 id、按 `(from, clientMsgId)` 都没匹配上）。
///   同步层处理推送时据此决定发不发 `newMessageStream`：本设备待确认的消息被推送合并时为 false，
///   HTTP 先到、推送后到时推送那次也为 false。补拉 / 翻历史入库的不应发新消息事件，由调用方自己区分。
public struct ImUpsertResult: Sendable, Equatable {
    public let message: ImMessage
    public let inserted: Bool

    public init(message: ImMessage, inserted: Bool) {
        self.message = message
        self.inserted = inserted
    }
}

/// 打开本地库时遗留的 sending 消息改成 failed 用的错误码与说明，与 JS SDK 一致。
let interruptedCode = "UNKNOWN"
let interruptedMessage = "上次退出时没有发完"

/// 本地存储。接入方可在 `ImConfig.store` 注入自己的实现；不注入时用 SDK 自带的 SQLite 存储。
public protocol ImStore: Sendable {
    /// 当前打开的用户；未打开为 nil。
    var userId: String? { get async throws }

    /// 打开 `userId` 的本地库（已打开别的用户时先关掉）。
    ///
    /// 打开时把遗留的 sending 消息改成 failed（`errorCode` 为 `"UNKNOWN"`）：上次被杀进程或登出时
    /// 还在发的，不知道发没发出去，改成失败才能 resend（clientMsgId 不变，服务端去重；其实已收到的对账时合并成 sent）。
    /// 自己实现 ImStore 的请照做，否则这些消息会一直显示发送中。
    func open(_ userId: String) async throws

    /// 关闭当前库，数据保留。未打开时什么也不做。
    func close() async throws

    /// 删除 `userId` 的全部本地数据（登出 `clearCache: true` 用）。是当前打开的用户时先关闭。
    func deleteAll(_ userId: String) async throws

    // MARK: 会话

    /// 写入服务端会话列表的一页。已存在的会话按下面规则合并（`mergeConversation`）：
    /// peer / type / 置顶 / 免打扰取服务端；`maxSeq`、`readSeq`、`clearSeq` 取两边较大值（本地可能已被推送推进）；
    /// `maxCseq`、`readCseq` 服务端为 nil 时取 nil（列表决定口径），否则取较大值，`readSeq >= maxSeq` 时 `readCseq` 跟到 `maxCseq`；
    /// 服务端 `maxSeq` 不小于本地时 `lastMessage` / `lastMsgAt` 取服务端，清空范围内的预览置 nil；
    /// 同一条消息本地预览已是撤回的，不退回旧预览。`peerReadSeq` 两边都有取较大值，服务端没给取 nil。
    /// `syncedSeq` 不动，新会话为 0。`clearSeq` 变大时只改这一行，旧消息由调用方先调 `clearMessages` 清掉。
    func upsertConversations(_ list: [ImConversation]) async throws

    func getConversation(_ conversationId: Int) async throws -> ImConversation?

    /// 按对方 user_id 查会话（单聊每对用户只有一条会话）。`peerId` 为空串返回 nil（群会话的占位 peer 是空串）。
    func conversationByPeer(_ peerId: String) async throws -> ImConversation?

    /// 按群号查群会话，大小写不敏感（同服务端）。
    func conversationByGroup(_ groupId: String) async throws -> ImConversation?

    /// 全部会话：置顶在前，按 `pinnedAt` 倒序；其余（及同时置顶的）按 `lastMsgAt` 倒序，再按 id 倒序。
    func listConversations() async throws -> [ImConversation]

    /// 已读位置只进不退：`readSeq`、`readCseq` 各自只进不退，`readCseq` 为 nil（老服务端）时不动它。
    /// 返回更新后的会话；会话不存在返回 nil。
    func setReadSeq(_ conversationId: Int, readSeq: Int, readCseq: Int?) async throws -> ImConversation?

    /// 所有会话 `readSeq = maxSeq`，`maxCseq` 非 nil 的 `readCseq = maxCseq`（`read_all` 推送 / 一键清未读）。
    func markAllRead() async throws

    /// 各**非免打扰**会话 `ImConversation.unread` 之和：`maxCseq`、`readCseq` 都非 nil 时按 `maxCseq − readCseq`，
    /// 否则按 `maxSeq − readSeq`（都不小于 0）。
    func totalUnread() async throws -> Int

    /// 清空到 `clearSeq`：删掉该会话本地 `seq <= clearSeq` 的消息，`clearSeq` / `maxSeq` / `readSeq` / `syncedSeq`
    /// 都不低于它，`readCseq` 按 `clearedConversation` 推进（要在删消息之前取本地 `seq <= clearSeq` 最近一条的 `cseq`），
    /// 落在清空范围内的会话预览置 nil。未确认消息不动。
    /// 会话不存在、或 `clearSeq` 不比本地大时什么也不做。须是原子的：清到一半会留下再也没人清的旧消息。
    func clearMessages(_ conversationId: Int, clearSeq: Int) async throws

    /// 删除会话行及其全部消息，含发给该会话对方的未确认消息。会话不存在时也删掉该会话的消息。
    /// 消息必须一起删：否则会话因新消息重新出现后，旧消息会跟着显示出来。
    func deleteConversation(_ conversationId: Int) async throws

    /// 会话设置增量补齐的游标（`GET /conversations/changes` 的 `next_cursor`），没存过为 nil。
    func changesCursor() async throws -> String?

    func setChangesCursor(_ cursor: String) async throws

    /// 撤回增量补齐的游标（`GET /recalls` 的 `next_cursor`），没存过为 nil。
    func recallsCursor() async throws -> String?

    func setRecallsCursor(_ cursor: String) async throws

    /// 对方已读位置，只进不退（本地为 nil 时直接写入）。返回更新后的会话；会话不存在返回 nil。
    func setPeerReadSeq(_ conversationId: Int, peerReadSeq: Int) async throws -> ImConversation?

    /// 本地已连续持有到的 seq；0 表示从没拉过这个会话的消息（或会话不存在）。
    func syncedSeq(_ conversationId: Int) async throws -> Int

    /// 设置 `syncedSeq`（如打开会话拉完最新一页后设为该页最大 seq），随后自动沿本地已有的连续消息往后推进。
    /// 返回推进后的值。会话不存在时什么也不做，返回 0。
    ///
    /// 另外 `upsertMessage` 入库 `seq == syncedSeq + 1` 的消息时也会自动推进（`syncedSeq > 0` 时），
    /// 所以对账补拉、推送顺序到达都不必手动维护；只有「从 0 开始」与「明确知道断档」时才需要调本方法。
    func setSyncedSeq(_ conversationId: Int, seq: Int) async throws -> Int

    // MARK: 消息

    /// 写入一条消息并返回合并结果。匹配顺序：先按 `id`（非空时），再按 `(from, clientMsgId)`，都没有才插入。
    /// 合并规则见 `mergeMessage`，要点：
    /// - 服务端版本（有 id）覆盖本地字段，`status` 变 sent、错误码清空，但保留本地 `localPath`；
    ///   `to` 为空串时保留本地的 `to`；`urlFetchedAt` 为空时保留本地的；
    /// - 撤回不可逆：本地已撤回的不会被旧版本覆盖（翻历史、迟到的发送响应都会带旧版本来）；变成撤回时清空 `localPath`、`urlFetchedAt`；
    /// - 已确认（sent）的消息不会被本地版本（无 id）降级——推送先到、HTTP 后超时也不会把它标成 failed。
    ///
    /// 会话存在且 `seq <= clearSeq` 的消息（清空前发出、清空后才到）不入库，已有的本地版本一并删掉，
    /// 返回 `inserted: false`。
    ///
    /// 已确认消息入库后的副作用（`bumpConversation`）：
    /// - 会话存在：`seq > maxSeq` 时推进 `maxSeq` / `lastMessage` / `lastMsgAt`，按 cseq 算未读的会话 `cseq > maxCseq` 时推进 `maxCseq`；
    ///   撤回的正是 `lastMessage` 那条时换预览；本人发的消息把 `readSeq`（及 `readCseq`）推到该条，群变动消息（`group_tip`）除外；
    /// - 会话不存在：按对方 id 建一条占位会话（peer 昵称头像为空串，等下次会话列表对齐），对方 id 为空串时不建；
    /// - `syncedSeq > 0` 且 `seq == syncedSeq + 1` 时推进 `syncedSeq`。
    ///
    /// 发送层的用法：插入 sending → 失败时 `upsertMessage(m.copyWith(status: .failed, errorCode: …))`
    /// → 成功时 `upsertMessage(ImMessage.fromServer(…))`；重拉图片链接后同样直接 upsert 服务端版本。
    func upsertMessage(_ message: ImMessage) async throws -> ImUpsertResult

    /// 批量 `upsertMessage`（SQLite 在一个事务里），结果与入参一一对应。补拉 / 翻历史用。
    func upsertMessages(_ messages: [ImMessage]) async throws -> [ImUpsertResult]

    func getMessageById(_ id: Int) async throws -> ImMessage?

    func getMessageByClientMsgId(_ from: String, clientMsgId: String) async throws -> ImMessage?

    /// 已确认消息：`seq < beforeSeq`（nil 则不限）的最近 `limit` 条，按 seq 升序。不含未确认消息。
    func messages(_ conversationId: Int, beforeSeq: Int?, limit: Int) async throws -> [ImMessage]

    /// 已确认消息：`seq > afterSeq` 的最早 `limit` 条，按 seq 升序。不含未确认消息。门面 `messages(after:)` 往后翻页用。
    func messagesAfter(_ conversationId: Int, afterSeq: Int, limit: Int) async throws -> [ImMessage]

    /// 本地已有的最大 seq，没有为 0。
    func maxLocalSeq(_ conversationId: Int) async throws -> Int

    /// 本地是否完整持有 `[fromSeq, toSeq]` 闭区间内的每一条消息。`fromSeq > toSeq` 时为 true。
    func isContiguous(_ conversationId: Int, fromSeq: Int, toSeq: Int) async throws -> Bool

    /// 发给 `peerId` 的未确认消息（sending / failed / rejected），按本地插入顺序。
    /// 首条消息发送成功前还没有会话 id，所以按对方 id 查，不按会话查。
    func unconfirmedMessages(_ peerId: String) async throws -> [ImMessage]

    /// 发到群 `groupId` 的未确认消息，按本地插入顺序；群号大小写不敏感。
    func unconfirmedGroupMessages(_ groupId: String) async throws -> [ImMessage]
}

// Dart 命名参数的默认值。
extension ImStore {
    public func setReadSeq(_ conversationId: Int, readSeq: Int) async throws -> ImConversation? {
        try await setReadSeq(conversationId, readSeq: readSeq, readCseq: nil)
    }

    // 签名与协议要求不同：同签名的扩展会变成默认实现，自定义存储漏写时自调自无限递归。
    public func messages(_ conversationId: Int) async throws -> [ImMessage] {
        try await messages(conversationId, beforeSeq: nil, limit: 30)
    }

    public func messages(_ conversationId: Int, beforeSeq: Int?) async throws -> [ImMessage] {
        try await messages(conversationId, beforeSeq: beforeSeq, limit: 30)
    }

    public func messages(_ conversationId: Int, limit: Int) async throws -> [ImMessage] {
        try await messages(conversationId, beforeSeq: nil, limit: limit)
    }
}

// MARK: - 两种实现共用的规则

/// 已确认：有会话 id 与 seq。
func isConfirmed(_ m: ImMessage) -> Bool { m.conversationId != nil && m.seq != nil }

/// 消息合并规则，见 `ImStore.upsertMessage`。
func mergeMessage(_ existing: ImMessage, _ incoming: ImMessage) -> ImMessage {
    if existing.status == .sent && incoming.id == nil {
        return existing
    }
    let to = incoming.to.isEmpty ? existing.to : incoming.to
    if existing.isRecalled && !incoming.isRecalled {
        return existing.copyWith(to: existing.to.isEmpty ? to : existing.to)
    }
    let recalled = incoming.isRecalled
    return incoming.copyWith(
        to: to,
        localPath: .some(recalled ? nil : incoming.localPath ?? existing.localPath),
        urlFetchedAt: .some(recalled ? nil : incoming.urlFetchedAt ?? existing.urlFetchedAt),
        senderRole: .some(incoming.senderRole ?? existing.senderRole),
        groupId: .some(incoming.groupId ?? existing.groupId)
    )
}

/// 会话合并规则，见 `ImStore.upsertConversations`。
func mergeConversation(_ local: ImConversation?, _ incoming: ImConversation) -> ImConversation {
    guard let local else { return incoming }
    let newer = incoming.maxSeq >= local.maxSeq
    let clearSeq = max(local.clearSeq, incoming.clearSeq)
    var last = newer ? (incoming.lastMessage ?? local.lastMessage) : local.lastMessage
    if let mine = local.lastMessage, mine.type == "recalled", let l = last, l.seq == mine.seq {
        last = mine // 撤回不可逆：在途的旧列表不能把原文预览写回来
    }
    let peerRead = incoming.peerReadSeq
    let maxSeq = max(local.maxSeq, incoming.maxSeq)
    let readSeq = max(local.readSeq, incoming.readSeq)
    // cseq 口径由列表决定：服务端为 nil（老服务端）就取 nil；不能把 nil 当 0 取较大值
    let inMax = incoming.maxCseq, inRead = incoming.readCseq
    let maxCseq: Int? = inMax.map { max(local.maxCseq ?? $0, $0) }
    var readCseq: Int? = inRead.map { max(local.readCseq ?? $0, $0) }
    // 已读到最新：挡住在途旧列表带来的旧 read_cseq
    if readSeq >= maxSeq, let mc = maxCseq, let rc = readCseq {
        readCseq = max(rc, mc)
    }
    return incoming.copyWith(
        // 清空后服务端返回 nil，不能退回本地的旧预览。
        lastMessage: .some(last.flatMap { $0.seq > clearSeq ? $0 : nil }),
        maxSeq: maxSeq,
        readSeq: readSeq,
        maxCseq: .some(maxCseq),
        readCseq: .some(readCseq),
        lastMsgAt: newer ? incoming.lastMsgAt : local.lastMsgAt,
        clearSeq: clearSeq,
        peerReadSeq: .some(peerRead.map { max($0, local.peerReadSeq ?? 0) })
    )
}

/// 清空到 `clearSeq` 对会话行的影响，见 `ImStore.clearMessages`。
///
/// `cseqAtClear` 是本地 `seq <= clearSeq` 最近一条（有 cseq 的）消息的 `cseq`，没有传 nil。
/// `readCseq`：清到最新（`clearSeq >= maxSeq`）推到 `maxCseq`；否则推到 `cseqAtClear`，没有就不动。
/// 不能一律推到 `maxCseq`：清空推送晚于新消息推送时会吞掉新消息的未读（合并只取较大值，服务端改不回来）。
func clearedConversation(_ c: ImConversation, _ clearSeq: Int, cseqAtClear: Int? = nil) -> ImConversation {
    let target = clearSeq >= c.maxSeq ? c.maxCseq : cseqAtClear
    let cur = c.readCseq
    return c.copyWith(
        lastMessage: .some(c.lastMessage.flatMap { $0.seq > clearSeq ? $0 : nil }),
        maxSeq: max(c.maxSeq, clearSeq),
        readSeq: max(c.readSeq, clearSeq),
        readCseq: .some(target.map { max(cur ?? $0, $0) } ?? cur),
        clearSeq: clearSeq
    )
}

/// 会话预览文字，口径同服务端：text 前 50 字，image `[图片]`，voice `[语音]`，
/// file `[文件] 名字`（共 50 字以内），video `[视频]`，location `[位置]`，
/// user_card `[个人名片] 昵称`（共 50 字以内，昵称取快照），custom 取 desc。
func previewOf(_ m: ImMessage) -> String {
    switch m.type {
    case "text":
        return first50(m.content["text"]?.stringValue ?? "")
    case "image":
        return "[图片]"
    case "voice":
        return "[语音]"
    case "file":
        return first50("[文件] \(m.content["name"]?.stringValue ?? "")")
    case "video":
        return "[视频]"
    case "recalled":
        return "[消息已撤回]"
    case "location":
        return "[位置]"
    case "user_card":
        return first50("[个人名片] \(m.content["nickname"]?.stringValue ?? "")")
    case "custom":
        return m.content["desc"]?.stringValue ?? ""
    case "group_tip":
        return groupTipPreview(m.content)
    default:
        return ""
    }
}

/// 群变动消息的预览，口径同服务端：人名取 content 的昵称快照 `names`，没有时用 user_id。
private func groupTipPreview(_ c: [String: JSONValue]) -> String {
    let names = c["names"]?.objectValue
    func name(_ v: JSONValue?, orEmpty: Bool = false) -> String {
        let id = dartString(v, orEmpty: orEmpty)
        if let n = names?[id]?.stringValue, !n.isEmpty { return n }
        return id
    }
    let op = c["operator"] == .string("@system") ? "系统" : name(c["operator"], orEmpty: true)
    let targets = c["targets"]?.arrayValue.map { $0.map { name($0) }.joined(separator: "、") } ?? ""
    let fields = c["fields"]
    let s: String
    switch c["action"]?.stringValue {
    case "create": s = "\(op) 创建了群聊"
    case "join": s = "\(op) 邀请 \(targets) 加入了群聊"
    case "quit": s = "\(targets) 退出了群聊"
    case "kick": s = "\(op) 将 \(targets) 移出了群聊"
    case "dismiss": s = "群聊已解散"
    case "update":
        if let name = fields?.objectValue?["name"]?.stringValue {
            s = "\(op) 将群名改为「\(name)」"
        } else {
            s = "\(op) 修改了群资料"
        }
    case "notice": s = "\(op) 更新了群公告"
    case "role": s = c["role"] == .number(1) ? "\(targets) 成为管理员" : "\(targets) 不再是管理员"
    case "transfer": s = "\(targets) 成为新群主"
    case "mute": s = (c["until"] ?? .null).isNull ? "\(targets) 被解除禁言" : "\(targets) 被禁言"
    default: s = "[群通知]"
    }
    return first50(s)
}

/// 对应 Dart 的字符串插值 `'$v'`（`toString()`）。`orEmpty` 对应 `'${v ?? ''}'`：缺省或 null 给空串。
private func dartString(_ v: JSONValue?, orEmpty: Bool = false) -> String {
    switch v {
    case nil, .some(.null): return orEmpty ? "" : "null"
    case .some(.string(let s)): return s
    case .some(.bool(let b)): return b ? "true" : "false"
    case .some(.number(let d)):
        if d == d.rounded(), abs(d) < 9.0e15 { return String(Int(d)) }
        return String(d)
    case .some(.array(let a)): return "[" + a.map { dartString($0) }.joined(separator: ", ") + "]"
    case .some(.object(let o)): return "{" + o.map { "\($0.key): \(dartString($0.value))" }.joined(separator: ", ") + "}"
    }
}

/// 前 50 个 Unicode 码点（对应 Dart `runes.take(50)`）。
private func first50(_ s: String) -> String {
    var v = String.UnicodeScalarView()
    v.append(contentsOf: s.unicodeScalars.prefix(50))
    return String(v)
}

/// 已确认消息对会话的影响，见 `ImStore.upsertMessage`。
///
/// `conv` 为 nil 时返回占位会话（对方 id 为空串则返回 nil）；无变化时原样返回 `conv`。
func bumpConversation(_ conv: ImConversation?, _ m: ImMessage) -> ImConversation? {
    let seq = m.seq!
    let preview = ImMessagePreview(seq: seq, from: m.from, type: m.type, preview: previewOf(m), createdAt: m.createdAt)
    guard var c = conv else {
        // 群消息不建占位：没有群资料，等会话列表带出来（同步层会拉）
        if m.groupId != nil { return nil }
        let peerId = m.isSelf ? m.to : m.from
        if peerId.isEmpty { return nil }
        return ImConversation(
            id: m.conversationId!,
            type: csServiceId(peerId) == nil ? "c2c" : "service",
            peer: ImPeer(userId: peerId, nickname: "", avatarUrl: ""),
            lastMessage: preview,
            maxSeq: seq,
            // 别人发来的只算这一条未读；本人发的不计未读。
            readSeq: m.isSelf ? seq : seq - 1,
            // 单聊、客服的 cseq 等于 seq，两种口径数值相同不跳变；cseq 为 nil（老服务端）都设 nil。
            maxCseq: m.cseq,
            readCseq: m.cseq.map { m.isSelf ? $0 : $0 - 1 },
            lastMsgAt: m.createdAt
        )
    }
    if seq > c.maxSeq {
        c = c.copyWith(lastMessage: preview, maxSeq: seq, lastMsgAt: m.createdAt)
    }
    if m.isRecalled && c.lastMessage?.seq == seq && c.lastMessage?.type != "recalled" {
        c = c.copyWith(lastMessage: preview)
    }
    let cseq = c.hasCseq ? m.cseq : nil
    if let cs = cseq, cs > c.maxCseq! { c = c.copyWith(maxCseq: cs) }
    // 本人发的推进已读；群变动消息除外（服务端也不推进操作人的已读）
    if m.isSelf && m.type != "group_tip" {
        if seq > c.readSeq { c = c.copyWith(readSeq: seq) }
        if let cs = cseq, cs > c.readCseq! { c = c.copyWith(readCseq: cs) }
    }
    return c
}

/// 从 `synced` 起沿升序的 `seqsAfter`（都大于 synced）找连续段的末尾。
func advanceSynced<S: Sequence>(_ synced: Int, _ seqsAfter: S) -> Int where S.Element == Int {
    var s = synced
    for q in seqsAfter {
        if q == s + 1 {
            s = q
        } else if q > s + 1 {
            break
        }
    }
    return s
}

// MARK: - 默认存储（对应 store_factory*.dart）

/// 创建默认存储（未打开，调用方再 `open(userId)`）。Dart 在有 dart:io 的平台（iOS / Android）用 SQLite、
/// Web 用内存；iOS 上恒为 SQLite。
func createDefaultStore() -> any ImStore { SqliteImStore() }
