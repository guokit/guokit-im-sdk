import Foundation
import GuokitIM

/// 全局状态：持有一个 `GuokitIM`，把事件流转成界面能直接用的属性。
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var im: GuokitIM?
    @Published private(set) var me: String?
    @Published private(set) var connection: ImConnectionState = .disconnected
    @Published private(set) var conversations: [ImConversation] = []
    @Published private(set) var totalUnread = 0
    @Published private(set) var features: ImFeatures?
    @Published var error: String?

    private var watchers: [Task<Void, Never>] = []

    /// 登录：令牌由接入方后端签发，示例里手填。正式 App 在 tokenProvider 里调自家后端。
    func login(baseURL: URL, userId: String, token: String) async {
        await logout()
        let im = GuokitIM(config: ImConfig(
            baseURL: baseURL,
            // 示例没有后端可调，手填的令牌一直用到它过期；过期后服务端断开（3500），回登录页换一个即可。
            tokenProvider: { ImToken(token: token, expiresAt: Date().addingTimeInterval(7 * 24 * 3600)) }
        ))
        self.im = im
        watch(im)
        do {
            try await im.login(userId)
            me = userId
            conversations = try await im.conversations()
            features = try? await im.features()
        } catch {
            self.error = "登录失败：\(error)"
            await logout()
        }
    }

    func logout() async {
        watchers.forEach { $0.cancel() }
        watchers = []
        if let im {
            try? await im.logout()
            await im.dispose()
        }
        im = nil
        me = nil
        conversations = []
        totalUnread = 0
        connection = .disconnected
        features = nil
    }

    func conversation(_ id: Int?) -> ImConversation? {
        guard let id else { return nil }
        return conversations.first { $0.id == id }
    }

    private func watch(_ im: GuokitIM) {
        // 流在登录前取好：连上、首个快照都不会漏。每次访问 xxxStream 都是一条新流。
        let conns = im.connectionStream
        let convs = im.conversationsChangedStream
        let unread = im.totalUnreadStream
        let kicked = im.kickedOutStream
        watchers = [
            Task { [weak self] in for await s in conns { self?.connection = s } },
            Task { [weak self] in for await l in convs { self?.conversations = l } },
            Task { [weak self] in for await n in unread { self?.totalUnread = n } },
            Task { [weak self] in
                for await _ in kicked {
                    self?.error = "账号已在别处登录或被封禁"
                    await self?.logout()
                }
            },
        ]
    }
}

extension ImConnectionState {
    var label: String {
        switch self {
        case .connected: "已连接"
        case .connecting: "连接中…"
        case .disconnected: "未连接"
        }
    }
}

extension ImConversation {
    var title: String {
        if let g = group { return g.name.isEmpty ? "群聊 \(g.groupId)" : g.name }
        if !peer.remark.isEmpty { return peer.remark }
        return peer.nickname.isEmpty ? peer.userId : peer.nickname
    }
}
