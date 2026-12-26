import SwiftUI
import UIKit

@MainActor
final class AppOrientationManager {
    static let shared = AppOrientationManager()

    private(set) var allowedMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .phone ? .portrait : .all
    private var isPlayerActive = false
    private var userToggledOrientation = false

    private init() {}

    var isCurrentSceneLandscape: Bool {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .interfaceOrientation
            .isLandscape ?? false
    }

    func allowPlayerRotations() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        allowedMask = [.portrait, .landscapeLeft, .landscapeRight]
        notifySupportedOrientationsChanged()
    }

    func enterPlayerLandscape() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        if isPlayerActive && allowedMask == [.landscapeLeft, .landscapeRight] {
            return
        }
        isPlayerActive = true
        userToggledOrientation = false
        allowedMask = [.landscapeLeft, .landscapeRight]
        notifySupportedOrientationsChanged()
        requestOrientation(.landscapeRight)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self,
                  self.isPlayerActive,
                  !self.userToggledOrientation,
                  !self.isCurrentSceneLandscape else { return }
            self.notifySupportedOrientationsChanged()
            self.requestOrientation(.landscapeRight)
        }
    }

    func togglePlayerOrientation(currentlyLandscape: Bool) {
        userToggledOrientation = true
        if UIDevice.current.userInterfaceIdiom == .phone {
            allowedMask = currentlyLandscape ? .portrait : [.landscapeLeft, .landscapeRight]
            notifySupportedOrientationsChanged()
        }
        requestOrientation(currentlyLandscape ? .portrait : .landscapeRight)
    }

    func lockToDefaultPortrait() {
        isPlayerActive = false
        userToggledOrientation = false
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        guard allowedMask != .portrait || isCurrentSceneLandscape else { return }
        allowedMask = .portrait
        notifySupportedOrientationsChanged()
        requestOrientation(.portrait)
    }

    private func requestOrientation(_ mask: UIInterfaceOrientationMask) {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            windowScene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { err in
                print("[Orientation] requestGeometryUpdate error: \(err)")
            }
        }
    }

    private func notifySupportedOrientationsChanged() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                var vc = window.rootViewController
                while let current = vc {
                    current.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = current.presentedViewController
                }
            }
        }
    }
}

final class OpenListAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated {
            AppOrientationManager.shared.allowedMask
        }
    }
}

@main
struct OpenListiPadApp: App {
    @UIApplicationDelegateAdaptor(OpenListAppDelegate.self) private var appDelegate
    @StateObject private var server = OpenListServerManager.shared
    @StateObject private var store = MediaLibraryStore.shared
    @StateObject private var sync = CloudSyncManager.shared

    init() {
        Task {
            try? await OpenListServerManager.shared.ensureRunning()
        }
    }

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
    @State private var didKickStartup = false

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if server.isReady || !store.librarySections.isEmpty {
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

                if !server.isReady && !store.librarySections.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("内核启动中…")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .allowsHitTesting(store.activePlayback == nil)
            .accessibilityHidden(store.activePlayback != nil)

            if let item = store.activePlayback {
                MPVPlayerScreen(item: item) {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        store.activePlayback = nil
                    }
                    Task { await sync.syncIfSignedIn() }
                }
                .id(item.id)
                .zIndex(100)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: store.activePlayback?.id)
        .task {
            guard !didKickStartup else { return }
            didKickStartup = true
            await startupAndSync()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active && server.isReady {
                Task {
                    try? await server.ensureHealthyOnForeground()
                    let beforeRev = sync.storageSyncRevision
                    await sync.syncIfSignedIn()
                    if sync.storageSyncRevision != beforeRev {
                        store.invalidateCachesForSync()
                    }
                    await store.loadStorages(silentIfCached: true)
                }
            }
        }
        .onChange(of: sync.storageSyncRevision) { _ in
            store.invalidateCachesForSync()
            Task {
                await store.loadStorages(silentIfCached: true)
                await store.discoverLibraryRoot(forceRefresh: true)
                store.warmSearchIndexIfNeeded()
            }
        }
        .onChange(of: store.activePlayback?.id) { newID in
            if newID != nil {
                AppOrientationManager.shared.enterPlayerLandscape()
            }
        }
    }

    private func startupAndSync() async {
        do {
            try await server.ensureRunning()
            let initialFolders = sync.libraryFolders
            let initialStorageRev = sync.storageSyncRevision
            async let libTask: Void = store.discoverLibraryRoot()
            async let storageTask: Void = store.loadStorages(silentIfCached: true)
            let syncHandle = Task {
                await sync.syncIfSignedIn()
            }
            _ = await (libTask, storageTask)
            store.warmSearchIndexIfNeeded()
            await syncHandle.value
            if sync.storageSyncRevision != initialStorageRev || sync.libraryFolders != initialFolders {
                store.invalidateCachesForSync()
                await store.loadStorages(silentIfCached: true)
                await store.discoverLibraryRoot(forceRefresh: true)
                store.warmSearchIndexIfNeeded()
            }
        } catch {}
    }
}
