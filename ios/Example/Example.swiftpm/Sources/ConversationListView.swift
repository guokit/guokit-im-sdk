import SwiftUI
import GuokitIM

struct ConversationListView: View {
    @EnvironmentObject private var model: AppModel
    @State private var newPeer = ""
    @State private var askPeer = false
    @State private var openPeer: String?

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack {
                        Circle()
                            .fill(model.connection == .connected ? Color.green : model.connection == .connecting ? .orange : .red)
                            .frame(width: 8, height: 8)
                        Text(model.connection.label)
                        Spacer()
                        Text("我：\(model.me ?? "")").foregroundColor(.secondary)
                    }
                    .font(.footnote)
                }
                Section("会话（总未读 \(model.totalUnread)）") {
                    if model.conversations.isEmpty {
                        Text("还没有会话，点右上角 + 输入对方用户号开始聊天").foregroundColor(.secondary)
                    }
                    ForEach(model.conversations) { c in
                        NavigationLink {
                            ChatView(peerId: c.peer.userId, conversationId: c.id, title: c.title)
                        } label: {
                            ConversationRow(conversation: c)
                        }
                        .disabled(c.group != nil)  // 示例只演示单聊
                    }
                }
            }
            .navigationTitle("消息")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("退出") { Task { await model.logout() } }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { askPeer = true } label: { Image(systemName: "plus") }
                }
            }
            .background(
                NavigationLink(
                    isActive: Binding(get: { openPeer != nil }, set: { if !$0 { openPeer = nil } }),
                    destination: { ChatView(peerId: openPeer ?? "", conversationId: nil, title: openPeer ?? "") },
                    label: { EmptyView() })
            )
            .alert("和谁聊", isPresented: $askPeer) {
                TextField("对方用户号", text: $newPeer)
                    .textInputAutocapitalization(.never)
                Button("取消", role: .cancel) {}
                Button("开始") {
                    let p = newPeer.trimmingCharacters(in: .whitespaces)
                    newPeer = ""
                    if !p.isEmpty { openPeer = p }
                }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct ConversationRow: View {
    let conversation: ImConversation

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(conversation.title).font(.headline)
                Text(conversation.lastMessage?.preview ?? "").font(.subheadline).foregroundColor(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(conversation.lastMsgAt, style: .time).font(.caption).foregroundColor(.secondary)
                if conversation.unread > 0 {
                    Text("\(conversation.unread)")
                        .font(.caption2.bold())
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(conversation.muted ? Color.gray : Color.red))
                }
            }
        }
    }
}
