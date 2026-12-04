import SwiftUI
import PhotosUI
import GuokitIM

/// 单聊页：消息列表、发文字、发图片、长按撤回、失败点重发；进页与收到新消息时标已读。
struct ChatView: View {
    @EnvironmentObject private var model: AppModel
    let peerId: String
    @State var conversationId: Int?
    let title: String

    @State private var messages: [ImMessage] = []
    @State private var draft = ""
    @State private var picking = false
    @State private var watchers: [Task<Void, Never>] = []

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    // 示例一页 30 条，不用 Lazy：LazyVStack 首次 scrollTo 到没布局的行会落空。
                    VStack(spacing: 10) {
                        ForEach(messages, id: \.clientMsgId) { m in
                            MessageRow(message: m, peerReadSeq: model.conversation(conversationId)?.peerReadSeq,
                                       canRecall: (model.features?.recallMinutes ?? 0) > 0,
                                       onRecall: { recall(m) }, onResend: { resend(m) })
                                .id(m.clientMsgId)
                        }
                    }
                    .padding()
                }
                .onChange(of: messages.last?.clientMsgId) { last in
                    // 等这一轮布局完成再滚，否则首次进页滚不到底。
                    if let last { DispatchQueue.main.async { withAnimation { proxy.scrollTo(last, anchor: .bottom) } } }
                }
            }
            Divider()
            HStack(spacing: 8) {
                Button { picking = true } label: { Image(systemName: "photo").font(.title3) }
                TextField("说点什么", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(sendText)
                Button("发送", action: sendText).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(10)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking) {
            ImagePicker { data in sendImage(data) }
        }
        .task { await start() }
        .onDisappear {
            watchers.forEach { $0.cancel() }
            watchers = []
        }
    }

    private var im: GuokitIM? { model.im }

    /// 这条消息属于本单聊吗（首条消息成功前还没有会话 id，按对方用户号判断）。
    private func belongs(_ m: ImMessage) -> Bool {
        m.groupId == nil && (m.isSelf ? m.to == peerId : m.from == peerId)
    }

    private func start() async {
        guard let im, watchers.isEmpty else { return }
        // 先取流再拉历史，中间到的消息不会漏（按 clientMsgId 去重）。
        let incoming = im.newMessageStream
        let updates = im.messageUpdatedStream
        watchers = [
            Task { for await m in incoming where belongs(m) { upsert(m); await markRead() } },
            Task { for await m in updates where belongs(m) { upsert(m) } },
        ]
        do {
            if conversationId == nil { conversationId = try await im.conversationWith(peerId)?.id }
            if let id = conversationId {
                messages = try await im.messages(id)
            } else {
                messages = try await im.pendingTo(peerId)
            }
            await markRead()
        } catch {
            model.error = "加载消息失败：\(error)"
        }
    }

    private func upsert(_ m: ImMessage) {
        if conversationId == nil, let id = m.conversationId { conversationId = id }
        if let i = messages.firstIndex(where: { $0.clientMsgId == m.clientMsgId }) {
            messages[i] = m
        } else {
            messages.append(m)
        }
    }

    private func markRead() async {
        guard let im, let id = conversationId else { return }
        try? await im.markRead(id)
    }

    private func sendText() {
        let text = draft.trimmingCharacters(in: .whitespaces)
        guard let im, !text.isEmpty else { return }
        draft = ""
        // send* 不因网络失败抛错：失败时返回 status == .failed 的消息，点它重发。
        Task {
            do { upsert(try await im.sendText(to: peerId, text: text)) } catch { model.error = "\(error)" }
        }
    }

    private func sendImage(_ data: Data) {
        guard let im else { return }
        Task {
            do { upsert(try await im.sendImage(to: peerId, data: data, filename: "image.jpg")) } catch { model.error = "\(error)" }
        }
    }

    private func resend(_ m: ImMessage) {
        guard let im, m.status == .failed else { return }
        Task {
            do { upsert(try await im.resend(m)) } catch { model.error = "重发失败：\(error)" }
        }
    }

    private func recall(_ m: ImMessage) {
        guard let im else { return }
        Task {
            // 撤回成功后经 messageUpdatedStream 回来，这里不用手动改列表。
            do { try await im.recall(m) } catch { model.error = "撤回失败：\(error)" }
        }
    }
}

private struct MessageRow: View {
    @EnvironmentObject private var model: AppModel
    let message: ImMessage
    let peerReadSeq: Int?
    let canRecall: Bool
    let onRecall: () -> Void
    let onResend: () -> Void

    var body: some View {
        if message.isRecalled {
            Text(message.isSelf ? "你撤回了一条消息" : "对方撤回了一条消息")
                .font(.caption).foregroundColor(.secondary)
        } else {
            HStack(alignment: .bottom, spacing: 6) {
                if message.isSelf { Spacer(minLength: 40); status }
                bubble
                    .contextMenu {
                        if message.isSelf && message.id != nil && canRecall {
                            Button(role: .destructive, action: onRecall) { Label("撤回", systemImage: "arrow.uturn.backward") }
                        }
                    }
                if !message.isSelf { Spacer(minLength: 40) }
            }
        }
    }

    @ViewBuilder private var bubble: some View {
        switch message.type {
        case "text":
            Text(message.content["text"]?.stringValue ?? "")
                .padding(10)
                .foregroundColor(message.isSelf ? .white : .primary)
                .background(RoundedRectangle(cornerRadius: 12).fill(message.isSelf ? Color.accentColor : Color(.secondarySystemBackground)))
        case "image":
            ImageBubble(message: message)
        default:
            Text("[\(message.type)] 示例暂不支持显示").font(.footnote).foregroundColor(.secondary)
        }
    }

    @ViewBuilder private var status: some View {
        switch message.status {
        case .sending:
            ProgressView().scaleEffect(0.7)
        case .failed:
            Button(action: onResend) {
                Image(systemName: "exclamationmark.circle.fill").foregroundColor(.red)
            }
            .accessibilityLabel("发送失败，点按重发")
        case .rejected:
            Text("被拒收").font(.caption2).foregroundColor(.red)
        case .sent:
            if let peerReadSeq, let seq = message.seq {
                Text(seq <= peerReadSeq ? "已读" : "未读").font(.caption2).foregroundColor(.secondary)
            }
        }
    }
}

/// 图片：服务端给的地址会过期，统一经 `imageUrl` 取（过期时 SDK 自动续期）。
private struct ImageBubble: View {
    @EnvironmentObject private var model: AppModel
    let message: ImMessage
    @State private var url: URL?

    var body: some View {
        AsyncImage(url: url) { image in
            image.resizable().scaledToFit()
        } placeholder: {
            ProgressView()
        }
        // 固定尺寸：图片加载完不改行高，否则已滚到底的列表会被顶上去。
        .frame(width: 140, height: 140)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground)))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: message.id) {
            if let path = message.localPath {
                url = URL(fileURLWithPath: path)
            } else if let im = model.im, let s = try? await im.imageUrl(message) {
                url = URL(string: s, relativeTo: im.config.baseURL)?.absoluteURL
            }
        }
    }
}

/// 相册选图（PHPicker 不需要相册权限），转成 JPEG 交给 `sendImage(to:data:)`。
struct ImagePicker: UIViewControllerRepresentable {
    let onPick: (Data) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (Data) -> Void
        init(onPick: @escaping (Data) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider, provider.canLoadObject(ofClass: UIImage.self) else { return }
            let onPick = onPick
            provider.loadObject(ofClass: UIImage.self) { obj, _ in
                guard let data = (obj as? UIImage)?.jpegData(compressionQuality: 0.8) else { return }
                DispatchQueue.main.async { onPick(data) }
            }
        }
    }
}
