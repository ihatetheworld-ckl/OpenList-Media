import SwiftUI

struct TVSyncSettingsView: View {
    @ObservedObject var sync: CloudSyncManager
    @Environment(\.dismiss) private var dismiss

    @State private var serverURL: String = CloudSyncManager.defaultServerURL
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var isRegisterMode = false
    @State private var isWorking = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            Form {
                if sync.isSignedIn {
                    Section("当前云同步账号") {
                        LabeledContent("服务器", value: sync.serverURL)
                        LabeledContent("账号", value: sync.email)
                        LabeledContent("设备名称", value: sync.deviceDisplayName)
                        LabeledContent("云端版本", value: "#\(sync.lastRevision)")
                        LabeledContent("状态", value: sync.statusMessage)
                        Button {
                            Task { try? await sync.syncNow(mode: .merge) }
                        } label: {
                            Label(sync.isSyncing ? "同步中…" : "立即双向同步", systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(sync.isSyncing)

                        Button(role: .destructive) {
                            Task { await sync.logout() }
                        } label: {
                            Label("退出登录", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    }

                    if !sync.devices.isEmpty {
                        Section("已连接设备 (\(sync.devices.count))") {
                            ForEach(sync.devices) { dev in
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(dev.device_name + (dev.is_current ? "（本机）" : ""))
                                            .font(.headline)
                                        Text(dev.platform.uppercased())
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                } else {
                    Section(isRegisterMode ? "注册云同步账号" : "登录云同步账号") {
                        TextField("同步服务地址", text: $serverURL)
                        TextField("邮箱或用户名", text: $email)
                        SecureField("主密码（同时用于本地加密）", text: $password)

                        if let errorText {
                            Text(errorText)
                                .foregroundStyle(.red)
                        }

                        Button(isWorking ? "提交中…" : (isRegisterMode ? "注册并加密同步" : "登录并恢复配置")) {
                            Task { await submitAuth() }
                        }
                        .disabled(isWorking || email.isEmpty || password.isEmpty)

                        Button(isRegisterMode ? "已有账号？切换到登录" : "没有账号？注册新账号") {
                            isRegisterMode.toggle()
                            errorText = nil
                        }
                    }
                }
            }
            .navigationTitle("云端端到端同步")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                serverURL = sync.serverURL
                email = sync.email
            }
        }
    }

    private func submitAuth() async {
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            if isRegisterMode {
                try await sync.register(serverURL: serverURL, email: email, password: password)
            } else {
                try await sync.login(serverURL: serverURL, email: email, password: password)
            }
            password = ""
            await MediaLibraryStore.shared.discoverLibraryRoot(forceRefresh: true)
        } catch {
            errorText = error.localizedDescription
        }
    }
}
