import SwiftUI

@main
struct ExampleApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            Group {
                if model.me == nil {
                    LoginView()
                } else {
                    ConversationListView()
                }
            }
            .environmentObject(model)
            .alert("出错了", isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
                Button("好", role: .cancel) {}
            } message: {
                Text(model.error ?? "")
            }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject private var model: AppModel
    // 启动参数 -IM_BASE / -IM_USER / -IM_TOKEN 预填（会进 UserDefaults 的参数域）；-IM_AUTOLOGIN YES 启动即登录。
    @State private var base = UserDefaults.standard.string(forKey: "IM_BASE") ?? "http://127.0.0.1:8080"
    @State private var user = UserDefaults.standard.string(forKey: "IM_USER") ?? ""
    @State private var token = UserDefaults.standard.string(forKey: "IM_TOKEN") ?? ""
    @State private var busy = false

    var body: some View {
        NavigationView {
            Form {
                Section {
                    TextField("http://192.168.1.10:8080", text: $base)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("IM 服务地址")
                } footer: {
                    Text("模拟器可填 127.0.0.1；真机填同一局域网里 Mac 的 IP。")
                }
                Section("用户号") {
                    TextField("user_id", text: $user)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                Section {
                    TextEditor(text: $token)
                        .frame(minHeight: 90)
                        .font(.system(.footnote, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("IM 令牌")
                } footer: {
                    Text("由接入方后端调 POST /api/im/v1/server/users/{user_id}/token 签发，这里直接粘贴。")
                }
                Section {
                    Button(busy ? "登录中…" : "登录") { Task { await login() } }
                        .disabled(busy || user.isEmpty || token.isEmpty || URL(string: base) == nil)
                }
            }
            .navigationTitle("guokit IM 示例")
        }
        .navigationViewStyle(.stack)
        .task {
            if UserDefaults.standard.bool(forKey: "IM_AUTOLOGIN"), !user.isEmpty, !token.isEmpty {
                await login()
            }
        }
    }

    private func login() async {
        guard let url = URL(string: base.trimmingCharacters(in: .whitespaces)) else { return }
        busy = true
        await model.login(
            baseURL: url,
            userId: user.trimmingCharacters(in: .whitespaces),
            token: token.trimmingCharacters(in: .whitespacesAndNewlines))
        busy = false
    }
}
