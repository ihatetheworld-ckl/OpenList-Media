import SwiftUI

struct SyncSettingsView: View {
    @ObservedObject var sync: CloudSyncManager
    let onSyncCompleted: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isRegisterMode = false
    @State private var serverInput = CloudSyncManager.defaultServerURL
    @State private var emailInput = ""
    @State private var passwordInput = ""
    @State private var busy = false
    @State private var localMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                if sync.isSignedIn {
                    signedInSections
                } else {
                    signedOutSections
                }
            }
            .navigationTitle("Cloudflare 云同步")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                serverInput = sync.serverURL
                if sync.isSignedIn {
                    Task { await sync.refreshDevices() }
                }
            }
        }
    }

    @ViewBuilder
    private var signedOutSections: some View {
        Section {
            Picker("操作", selection: $isRegisterMode) {
                Text("登录已有账号").tag(false)
                Text("注册新账号").tag(true)
            }
            .pickerStyle(.segmented)

            TextField("同步服务地址", text: $serverInput)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            TextField("用户名或邮箱（多端统一账号）", text: $emailInput)
                .keyboardType(.asciiCapable)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            SecureField("主密码（本地端到端加密密钥）", text: $passwordInput)
        } header: {
            Text("账号设置")
        } footer: {
            Text("存储源 Cookie 与播放进度会先在本地使用主密码进行 AES-256-GCM 加密，再上传至 Cloudflare D1。服务器无法解密你的数据，请牢记主密码。")
        }

        if let msg = localMessage ?? sync.errorMessage {
            Section {
                Text(msg)
                    .foregroundStyle(.red)
                    .font(.footnote)
            }
        }

        Section {
            Button {
                submitAuth()
            } label: {
                HStack {
                    Spacer()
                    if busy {
                        ProgressView().padding(.trailing, 6)
                    }
                    Text(isRegisterMode ? "注册并立即同步" : "登录并同步")
                        .fontWeight(.semibold)
                    Spacer()
                }
            }
            .disabled(busy || emailInput.trimmingCharacters(in: .whitespaces).count < 3 || passwordInput.count < 6)
        }
    }

    @ViewBuilder
    private var signedInSections: some View {
        Section("同步状态") {
            LabeledContent("同步账号", value: sync.email)
            LabeledContent("服务节点", value: sync.serverURL)
            LabeledContent("云端版本", value: "#\(sync.lastRevision)")
            if let date = sync.lastSyncDate {
                LabeledContent("上次同步", value: date.formatted(date: .abbreviated, time: .standard))
            }
            LabeledContent("状态", value: sync.statusMessage)
        }

        if let msg = localMessage ?? sync.errorMessage {
            Section {
                Text(msg)
                    .foregroundStyle(msg.contains("完成") || msg.contains("成功") ? Color.green : Color.red)
                    .font(.footnote)
            }
        }

        Section("同步操作") {
            Button {
                runSync(.merge, label: "智能合并同步完成")
            } label: {
                Label("立即同步（智能合并存储与进度）", systemImage: "arrow.triangle.2.circlepath")
            }
            .disabled(sync.isSyncing || busy)

            Button {
                runSync(.pushForce, label: "已强制上传本机配置覆盖云端")
            } label: {
                Label("强制上传本机配置到云端", systemImage: "icloud.and.arrow.up")
            }
            .disabled(sync.isSyncing || busy)

            Button {
                runSync(.pullForce, label: "已强制拉取云端配置覆盖本机")
            } label: {
                Label("强制拉取云端配置覆盖本机", systemImage: "icloud.and.arrow.down")
            }
            .disabled(sync.isSyncing || busy)
        }

        if !sync.devices.isEmpty {
            Section("已登录设备 (\(sync.devices.count))") {
                ForEach(sync.devices) { dev in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(dev.device_name)
                                    .font(.body.weight(.medium))
                                if dev.is_current {
                                    Text("本机")
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.15), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            Text(dev.platform.uppercased())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Date(timeIntervalSince1970: TimeInterval(dev.last_seen_at)).formatted(date: .omitted, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }

        Section {
            Button(role: .destructive) {
                Task {
                    await sync.logout()
                }
            } label: {
                HStack {
                    Spacer()
                    Text("退出云同步账号")
                    Spacer()
                }
            }
        }
    }

    private func submitAuth() {
        busy = true
        localMessage = nil
        Task {
            defer { busy = false }
            do {
                if isRegisterMode {
                    try await sync.register(serverURL: serverInput, email: emailInput, password: passwordInput)
                } else {
                    try await sync.login(serverURL: serverInput, email: emailInput, password: passwordInput)
                }
                passwordInput = ""
                onSyncCompleted()
            } catch {
                localMessage = error.localizedDescription
            }
        }
    }

    private func runSync(_ mode: SyncMode, label: String) {
        busy = true
        localMessage = nil
        Task {
            defer { busy = false }
            do {
                try await sync.syncNow(mode: mode)
                await sync.refreshDevices()
                localMessage = label
                onSyncCompleted()
            } catch {
                localMessage = error.localizedDescription
            }
        }
    }
}
