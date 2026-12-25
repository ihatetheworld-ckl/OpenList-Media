import SwiftUI

@main
struct OpenListTVApp: App {
    @StateObject private var server = OpenListServerManager.shared
    @StateObject private var store = MediaLibraryStore.shared
    @StateObject private var sync = CloudSyncManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TVRootGateView(server: server, store: store, sync: sync)
                .fullScreenCover(item: $store.activePlayback) { item in
                    TVPlayerScreen(item: item) { pos, dur, force in
                        sync.recordPlaybackProgress(
                            path: item.videoPath,
                            position: pos,
                            duration: dur,
                            pushImmediately: force
                        )
                    }
                }
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active {
                Task {
                    try? await server.ensureRunning()
                    let beforeRev = sync.storageSyncRevision
                    await sync.syncIfSignedIn()
                    if sync.storageSyncRevision != beforeRev || store.libraryItems.isEmpty {
                        await store.discoverLibraryRoot(forceRefresh: sync.storageSyncRevision != beforeRev)
                        await store.loadStorages(silentIfCached: true)
                    }
                }
            }
        }
        .onChange(of: sync.storageSyncRevision) { _ in
            Task {
                await store.loadStorages(silentIfCached: true)
                await store.discoverLibraryRoot(forceRefresh: true)
            }
        }
    }
}

private struct TVRootGateView: View {
    @ObservedObject var server: OpenListServerManager
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    var body: some View {
        Group {
            if server.isReady {
                TVMainRootView(store: store, sync: sync)
            } else if let error = server.startupError {
                VStack(spacing: 24) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 64))
                        .foregroundStyle(.orange)
                    Text("本地媒体内核启动失败")
                        .font(.title2.bold())
                    Text(error)
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 680)
                    Button("重试启动") {
                        Task { await boot() }
                    }
                }
                .padding(48)
            } else {
                VStack(spacing: 24) {
                    ProgressView()
                        .scaleEffect(1.5)
                    Text(server.statusMessage)
                        .font(.title3.weight(.semibold))
                    Text(TVDeviceProfile.current.summaryLine)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(48)
            }
        }
        .task {
            await boot()
        }
    }

    private func boot() async {
        do {
            try await server.ensureRunning()
            await sync.syncIfSignedIn()
            await store.discoverLibraryRoot()
            await store.loadStorages(silentIfCached: true)
        } catch {}
    }
}
