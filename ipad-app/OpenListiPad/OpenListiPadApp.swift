import SwiftUI

@main
struct OpenListiPadApp: App {
    @StateObject private var server = OpenListServerManager.shared
    @StateObject private var store = MediaLibraryStore.shared
    @StateObject private var sync = CloudSyncManager.shared

    var body: some Scene {
        WindowGroup {
            AppBootstrapRootView(server: server, store: store, sync: sync)
                .onOpenURL { url in
                    store.handleCustomURL(url)
                }
        }
    }
}

struct AppBootstrapRootView: View {
    @ObservedObject var server: OpenListServerManager
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if server.isReady {
                MainMediaRootView(store: store, sync: sync)
            } else if let error = server.startupError {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text("媒体引擎启动失败")
                        .font(.title3.bold())
                    Text(error)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    Button("重试启动") {
                        Task { await startupAndSync() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(32)
            } else {
                VStack(spacing: 16) {
                    ProgressView()
                        .scaleEffect(1.3)
                    Text("正在准备您的私人影院…")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await startupAndSync()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && server.isReady {
                Task {
                    try? await server.ensureRunning()
                    await sync.syncIfSignedIn()
                    await store.loadStorages(silentIfCached: true)
                }
            }
        }
        .fullScreenCover(item: $store.activePlayback) { item in
            MPVPlayerScreen(item: item) {
                store.activePlayback = nil
                Task { await sync.syncIfSignedIn() }
            }
        }
    }

    private func startupAndSync() async {
        do {
            try await server.ensureRunning()
            await sync.syncIfSignedIn()
            await store.discoverLibraryRoot()
            await store.loadStorages()
        } catch {}
    }
}
