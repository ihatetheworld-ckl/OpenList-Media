import AppKit
import CommonCrypto
import CryptoKit
import Darwin
import Foundation
import Security

struct SyncStorageRecord: Codable, Equatable {
    var mount_path: String
    var driver: String
    var order: Int
    var cache_expiration: Int
    var custom_cache_policies: String
    var addition: String
    var remark: String
    var disabled: Bool
    var disable_index: Bool
    var enable_sign: Bool
    var seed_policy: String
    var order_by: String
    var order_direction: String
    var extract_folder: String
    var web_proxy: Bool
    var webdav_policy: String
    var proxy_range: Bool
    var down_proxy_url: String
    var disable_proxy_sign: Bool
    var modified_ts: Int

    var contentSignature: String {
        [
            mount_path, driver, "\(order)", "\(cache_expiration)", custom_cache_policies,
            addition, remark, "\(disabled)", "\(disable_index)", "\(enable_sign)",
            seed_policy, order_by, order_direction, extract_folder, "\(web_proxy)",
            webdav_policy, "\(proxy_range)", down_proxy_url, "\(disable_proxy_sign)"
        ].joined(separator: "\u{1F}")
    }
}

struct PlaybackProgressEntry: Codable, Equatable {
    var position: Double
    var duration: Double
    var updated_at: Int
    var device: String
}

struct MediaOverride: Codable, Equatable {
    var media_type: String
    var tmdb_id: Int
}

struct SyncPayload: Codable {
    var schema_version: Int
    var updated_at: Int
    var updated_by: String
    var storages: [SyncStorageRecord]
    var deleted_mounts: [String: Int]
    var settings: [String: String]
    var playback_progress: [String: PlaybackProgressEntry]
}

struct SyncDeviceInfo: Codable, Identifiable {
    let device_name: String
    let platform: String
    let last_seen_at: Int
    let created_at: Int
    let is_current: Bool

    var id: String { "\(device_name)-\(platform)-\(created_at)" }
}

enum MacSyncMode {
    case merge
    case pushForce
    case pullForce
}

private struct StoredSyncSession: Codable {
    var serverURL: String
    var email: String
    var token: String
    var encKeyBase64: String
}

private struct LocalSyncState: Codable {
    var lastRevision: Int = 0
    var knownMounts: [String] = []
    var deletedMounts: [String: Int] = [:]
    var playbackProgress: [String: PlaybackProgressEntry] = [:]
    var deletedPlaybackProgress: [String: Int] = [:]
    var lastSyncTime: Int?
    var libraryFolders: [String] = []
    var libraryFoldersUpdatedAt: Int = 0
    var mediaOverrides: [String: MediaOverride] = [:]
    var mediaOverridesUpdatedAt: Int = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lastRevision = try c.decodeIfPresent(Int.self, forKey: .lastRevision) ?? 0
        knownMounts = try c.decodeIfPresent([String].self, forKey: .knownMounts) ?? []
        deletedMounts = try c.decodeIfPresent([String: Int].self, forKey: .deletedMounts) ?? [:]
        playbackProgress = try c.decodeIfPresent([String: PlaybackProgressEntry].self, forKey: .playbackProgress) ?? [:]
        deletedPlaybackProgress = try c.decodeIfPresent([String: Int].self, forKey: .deletedPlaybackProgress) ?? [:]
        lastSyncTime = try c.decodeIfPresent(Int.self, forKey: .lastSyncTime)
        libraryFolders = try c.decodeIfPresent([String].self, forKey: .libraryFolders) ?? []
        libraryFoldersUpdatedAt = try c.decodeIfPresent(Int.self, forKey: .libraryFoldersUpdatedAt) ?? 0
        mediaOverrides = try c.decodeIfPresent([String: MediaOverride].self, forKey: .mediaOverrides) ?? [:]
        mediaOverridesUpdatedAt = try c.decodeIfPresent(Int.self, forKey: .mediaOverridesUpdatedAt) ?? 0
    }
}

@MainActor
final class MacCloudSyncManager: ObservableObject {
    static let shared = MacCloudSyncManager()
    static let defaultServerURL = "https://openlist.ihtw.me"

    @Published private(set) var isSignedIn = false
    @Published private(set) var email = ""
    @Published var serverURL = defaultServerURL
    @Published private(set) var lastRevision = 0
    @Published private(set) var storageSyncRevision = 0
    @Published private(set) var lastSyncDate: Date?
    @Published private(set) var isSyncing = false
    @Published private(set) var statusMessage = "未登录云同步"
    @Published private(set) var devices: [SyncDeviceInfo] = []
    @Published private(set) var progressRevision = 0
    @Published private(set) var playbackProgress: [String: PlaybackProgressEntry] = [:]
    @Published private(set) var libraryFolders: [String] = []
    @Published private(set) var mediaOverrides: [String: MediaOverride] = [:]

    var bearerToken: String { token }

    var onStateChanged: (() -> Void)?

    private let fm = FileManager.default
    private let openListOrigin = URL(string: "http://127.0.0.1:5244")!
    private let keychainService = "org.oplist.sync.account"
    private let keychainAccount = "default"
    private var token = ""
    private var encKey: SymmetricKey?
    private var localState = LocalSyncState()
    private var progressSyncTask: Task<Void, Never>?
    private var pendingMergeSync = false

    private var logoutMarkerURL: URL {
        appSupportRoot.appendingPathComponent(".sync_logged_out")
    }

    var allPlaybackProgressSorted: [(path: String, entry: PlaybackProgressEntry)] {
        playbackProgress
            .filter { $0.value.position >= 3 && $0.value.duration > 30 }
            .sorted { $0.value.updated_at > $1.value.updated_at }
            .map { (path: $0.key, entry: $0.value) }
    }

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 45
        return URLSession(configuration: cfg)
    }()

    private var appSupportRoot: URL {
        let base = try! fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("OpenList", isDirectory: true)
    }

    private var stateFileURL: URL {
        appSupportRoot.appendingPathComponent("sync_state.json")
    }

    private var sessionFallbackURL: URL {
        appSupportRoot.appendingPathComponent("sync_session.json")
    }

    private init() {
        loadPersistedState()
        loadPersistedSession()
    }

    var deviceDisplayName: String {
        let name = (Host.current().localizedName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Mac" : name
    }

    // MARK: - Auth

    func register(serverURL rawURL: String, email rawEmail: String, password: String) async throws {
        try await authenticate(endpoint: "/v1/auth/register", serverURL: rawURL, email: rawEmail, password: password)
    }

    func login(serverURL rawURL: String, email rawEmail: String, password: String) async throws {
        try await authenticate(endpoint: "/v1/auth/login", serverURL: rawURL, email: rawEmail, password: password)
    }

    private func authenticate(endpoint: String, serverURL rawURL: String, email rawEmail: String, password: String) async throws {
        let normalizedURL = normalizeServerURL(rawURL)
        let normalizedEmail = rawEmail.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard normalizedEmail.count >= 3 else {
            throw NSError(domain: "OpenListSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "请输入有效的用户名（至少 3 位）或邮箱。"])
        }
        guard password.count >= 6 else {
            throw NSError(domain: "OpenListSync", code: 2, userInfo: [NSLocalizedDescriptionKey: "主密码长度至少 6 位。"])
        }

        let (authKeyHex, derivedEncKey) = try Self.deriveKeys(email: normalizedEmail, password: password)
        let body: [String: Any] = [
            "email": normalizedEmail,
            "auth_key": authKeyHex,
            "device_name": deviceDisplayName,
            "platform": "macos",
        ]
        let (data, status) = try await workerRequest(baseURL: normalizedURL, method: "POST", path: endpoint, body: body, bearer: nil)
        guard (200..<300).contains(status) else {
            throw NSError(domain: "OpenListSync", code: status, userInfo: [NSLocalizedDescriptionKey: Self.extractWorkerError(data) ?? "认证失败（HTTP \(status)）。"])
        }

        struct AuthResponse: Decodable {
            let token: String
            let email: String
        }
        let decoded = try JSONDecoder().decode(AuthResponse.self, from: data)
        self.serverURL = normalizedURL
        self.email = decoded.email
        self.token = decoded.token
        self.encKey = derivedEncKey
        self.isSignedIn = true
        self.lastRevision = 0
        try? fm.removeItem(at: logoutMarkerURL)
        savePersistedSession()
        onStateChanged?()

        try await syncNow(mode: .merge)
        await refreshDevices()
    }

    func logout() async {
        if isSignedIn && !token.isEmpty {
            _ = try? await workerRequest(baseURL: serverURL, method: "POST", path: "/v1/auth/logout", body: [:], bearer: token)
        }
        try? fm.createDirectory(at: appSupportRoot, withIntermediateDirectories: true)
        try? Data("1".utf8).write(to: logoutMarkerURL, options: .atomic)
        clearSession()
    }

    private func clearSession() {
        isSignedIn = false
        email = ""
        token = ""
        encKey = nil
        devices = []
        lastRevision = 0
        lastSyncDate = nil
        statusMessage = "未登录云同步"
        deletePersistedSession()
        onStateChanged?()
    }

    func refreshDevices() async {
        guard isSignedIn, !token.isEmpty else { return }
        guard let (data, status) = try? await workerRequest(baseURL: serverURL, method: "GET", path: "/v1/devices", body: nil, bearer: token),
              status == 200 else {
            return
        }
        struct DevicesResponse: Decodable { let devices: [SyncDeviceInfo] }
        if let decoded = try? JSONDecoder().decode(DevicesResponse.self, from: data) {
            self.devices = decoded.devices
            onStateChanged?()
        }
    }

    // MARK: - Playback Progress

    func savedProgress(for path: String) -> PlaybackProgressEntry? {
        guard !path.isEmpty else { return nil }
        return localState.playbackProgress[path]
    }

    func recordPlaybackProgress(path: String, position: Double, duration: Double, pushImmediately: Bool) {
        guard !path.isEmpty, duration > 30, position >= 0 else { return }
        let now = Int(Date().timeIntervalSince1970)
        let storedPos = (duration - position < 30) ? 0 : position
        localState.deletedPlaybackProgress.removeValue(forKey: path)
        localState.playbackProgress[path] = PlaybackProgressEntry(
            position: storedPos,
            duration: duration,
            updated_at: now,
            device: deviceDisplayName
        )
        playbackProgress = localState.playbackProgress
        progressRevision += 1
        savePersistedState()

        if pushImmediately && isSignedIn {
            progressSyncTask?.cancel()
            progressSyncTask = Task { [weak self] in
                try? await self?.syncNow(mode: .merge)
            }
        }
    }

    func removePlaybackProgress(path: String) {
        guard !path.isEmpty else { return }
        let now = Int(Date().timeIntervalSince1970)
        localState.playbackProgress.removeValue(forKey: path)
        localState.deletedPlaybackProgress[path] = now
        playbackProgress = localState.playbackProgress
        progressRevision += 1
        savePersistedState()
        onStateChanged?()
        if isSignedIn {
            progressSyncTask?.cancel()
            progressSyncTask = Task { [weak self] in
                try? await self?.syncNow(mode: .merge)
            }
        }
    }

    func clearAllPlaybackProgress() {
        let now = Int(Date().timeIntervalSince1970)
        for key in localState.playbackProgress.keys {
            localState.deletedPlaybackProgress[key] = now
        }
        localState.playbackProgress.removeAll()
        playbackProgress = [:]
        progressRevision += 1
        savePersistedState()
        onStateChanged?()
        if isSignedIn {
            progressSyncTask?.cancel()
            progressSyncTask = Task { [weak self] in
                try? await self?.syncNow(mode: .merge)
            }
        }
    }

    func setLibraryFolders(_ folders: [String]) {
        var seen: Set<String> = []
        var clean: [String] = []
        for f in folders {
            let norm = Self.normalizeLibraryPath(f)
            if norm != "/", !seen.contains(norm) {
                seen.insert(norm)
                clean.append(norm)
            }
        }
        localState.libraryFolders = clean
        localState.libraryFoldersUpdatedAt = Int(Date().timeIntervalSince1970)
        libraryFolders = clean
        savePersistedState()
        onStateChanged?()
        if isSignedIn {
            Task { [weak self] in await self?.syncIfSignedIn() }
        }
    }

    func localStateSnapshotForBridge() -> [String: Any] {
        var progDict: [String: Any] = [:]
        for (k, v) in playbackProgress {
            progDict[k] = [
                "position": v.position,
                "duration": v.duration,
                "updated_at": v.updated_at,
                "device": v.device,
            ]
        }
        var ovDict: [String: Any] = [:]
        for (k, v) in mediaOverrides {
            ovDict[k] = [
                "media_type": v.media_type,
                "tmdb_id": v.tmdb_id,
            ]
        }
        var snap: [String: Any] = [
            "isSignedIn": isSignedIn,
            "email": email,
            "serverURL": serverURL,
            "lastRevision": lastRevision,
            "storageSyncRevision": storageSyncRevision,
            "isSyncing": isSyncing,
            "statusMessage": statusMessage,
            "libraryFolders": libraryFolders,
            "playbackProgress": progDict,
            "mediaOverrides": ovDict,
        ]
        if let ts = localState.lastSyncTime {
            snap["lastSyncTime"] = ts
        } else {
            snap["lastSyncTime"] = NSNull()
        }
        return snap
    }

    // MARK: - Custom Media Library Folders

    static func normalizeLibraryPath(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "/" }
        if !trimmed.hasPrefix("/") { trimmed = "/" + trimmed }
        while trimmed.count > 1 && trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    func isInLibrary(_ path: String) -> Bool {
        let norm = Self.normalizeLibraryPath(path)
        return libraryFolders.contains(norm)
    }

    func addLibraryFolder(_ path: String) {
        let norm = Self.normalizeLibraryPath(path)
        guard norm != "/", !localState.libraryFolders.contains(norm) else { return }
        localState.libraryFolders.append(norm)
        localState.libraryFoldersUpdatedAt = Int(Date().timeIntervalSince1970)
        libraryFolders = localState.libraryFolders
        savePersistedState()
        onStateChanged?()
        if isSignedIn {
            Task { [weak self] in
                await self?.syncIfSignedIn()
            }
        }
    }

    func removeLibraryFolder(_ path: String) {
        let norm = Self.normalizeLibraryPath(path)
        guard localState.libraryFolders.contains(norm) else { return }
        localState.libraryFolders.removeAll { $0 == norm }
        localState.libraryFoldersUpdatedAt = Int(Date().timeIntervalSince1970)
        libraryFolders = localState.libraryFolders
        savePersistedState()
        onStateChanged?()
        if isSignedIn {
            Task { [weak self] in
                await self?.syncIfSignedIn()
            }
        }
    }

    func toggleLibraryFolder(_ path: String) {
        if isInLibrary(path) {
            removeLibraryFolder(path)
        } else {
            addLibraryFolder(path)
        }
    }

    private static func encodeLibraryFoldersJSON(_ folders: [String]) -> String {
        guard let data = try? JSONEncoder().encode(folders),
              let str = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return str
    }

    private static func decodeLibraryFoldersJSON(_ raw: String?) -> [String]? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let arr = try? JSONDecoder().decode([String].self, from: data) else {
            return nil
        }
        var seen: Set<String> = []
        var clean: [String] = []
        for item in arr {
            let norm = normalizeLibraryPath(item)
            if norm != "/", !seen.contains(norm) {
                seen.insert(norm)
                clean.append(norm)
            }
        }
        return clean
    }

    private func applySyncedLibrarySettings(_ settings: [String: String], fallbackTs: Int) {
        if let decoded = Self.decodeLibraryFoldersJSON(settings["library_folders"]) {
            let ts = Int(settings["library_folders_ts"] ?? "") ?? fallbackTs
            localState.libraryFolders = decoded
            localState.libraryFoldersUpdatedAt = max(localState.libraryFoldersUpdatedAt, ts)
            libraryFolders = decoded
        }
        if let decodedOverrides = Self.decodeMediaOverridesJSON(settings["media_overrides"]) {
            let ts = Int(settings["media_overrides_ts"] ?? "") ?? fallbackTs
            localState.mediaOverrides = decodedOverrides
            localState.mediaOverridesUpdatedAt = max(localState.mediaOverridesUpdatedAt, ts)
            mediaOverrides = decodedOverrides
        }
        if let rawDel = settings["deleted_playback_progress"], !rawDel.isEmpty,
           let data = rawDel.data(using: .utf8),
           let remoteDel = try? JSONDecoder().decode([String: Int].self, from: data) {
            for (k, ts) in remoteDel {
                localState.deletedPlaybackProgress[k] = max(localState.deletedPlaybackProgress[k] ?? 0, ts)
            }
        }
    }

    private func injectLocalLibrarySettings(into settings: inout [String: String]) {
        if localState.libraryFoldersUpdatedAt > 0 || !localState.libraryFolders.isEmpty {
            settings["library_folders"] = Self.encodeLibraryFoldersJSON(localState.libraryFolders)
            settings["library_folders_ts"] = "\(localState.libraryFoldersUpdatedAt)"
        }
        if localState.mediaOverridesUpdatedAt > 0 || !localState.mediaOverrides.isEmpty {
            settings["media_overrides"] = Self.encodeMediaOverridesJSON(localState.mediaOverrides)
            settings["media_overrides_ts"] = "\(localState.mediaOverridesUpdatedAt)"
        }
        if !localState.deletedPlaybackProgress.isEmpty,
           let data = try? JSONEncoder().encode(localState.deletedPlaybackProgress),
           let str = String(data: data, encoding: .utf8) {
            settings["deleted_playback_progress"] = str
        }
    }

    func setMediaOverride(path: String, mediaType: String, tmdbId: Int) {
        let norm = Self.normalizeLibraryPath(path)
        localState.mediaOverrides[norm] = MediaOverride(media_type: mediaType, tmdb_id: tmdbId)
        localState.mediaOverridesUpdatedAt = Int(Date().timeIntervalSince1970)
        mediaOverrides = localState.mediaOverrides
        savePersistedState()
        if isSignedIn {
            Task { [weak self] in await self?.syncIfSignedIn() }
        }
    }

    func clearMediaOverride(path: String) {
        let norm = Self.normalizeLibraryPath(path)
        guard localState.mediaOverrides.removeValue(forKey: norm) != nil else { return }
        localState.mediaOverridesUpdatedAt = Int(Date().timeIntervalSince1970)
        mediaOverrides = localState.mediaOverrides
        savePersistedState()
        if isSignedIn {
            Task { [weak self] in await self?.syncIfSignedIn() }
        }
    }

    private static func encodeMediaOverridesJSON(_ map: [String: MediaOverride]) -> String {
        guard let data = try? JSONEncoder().encode(map),
              let str = String(data: data, encoding: .utf8) else { return "{}" }
        return str
    }

    private static func decodeMediaOverridesJSON(_ raw: String?) -> [String: MediaOverride]? {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: MediaOverride].self, from: data) else {
            return nil
        }
        return dict
    }

    // MARK: - Sync Engine

    func syncIfSignedIn() async {
        guard isSignedIn else { return }
        try? await syncNow(mode: .merge)
    }

    func syncNow(mode: MacSyncMode) async throws {
        guard isSignedIn, let encKey else { return }
        if isSyncing {
            pendingMergeSync = true
            return
        }
        isSyncing = true
        statusMessage = "正在同步云端配置…"
        onStateChanged?()
        defer {
            isSyncing = false
            onStateChanged?()
            if pendingMergeSync {
                pendingMergeSync = false
                Task { [weak self] in
                    try? await self?.syncNow(mode: .merge)
                }
            }
        }

        do {
            let adminToken = try await loginLocalAdmin()
            let remote = try await fetchRemoteSnapshot()
            let remotePayload: SyncPayload?
            if !remote.ciphertext.isEmpty {
                do {
                    remotePayload = try Self.decryptPayload(remote.ciphertext, key: encKey)
                } catch {
                    throw NSError(domain: "OpenListSync", code: 3, userInfo: [NSLocalizedDescriptionKey: "主密码解密云端配置失败，请确认各端使用同一主密码。"])
                }
            } else {
                remotePayload = nil
            }

            let localStorages = try await fetchLocalStorages(adminToken: adminToken)
            let localSignAll = (try? await fetchLocalSetting(key: "sign_all", adminToken: adminToken)) ?? "true"
            let now = Int(Date().timeIntervalSince1970)

            let merged: SyncPayload
            switch mode {
            case .pullForce:
                guard let remotePayload else {
                    throw NSError(domain: "OpenListSync", code: 4, userInfo: [NSLocalizedDescriptionKey: "云端暂无配置快照可拉取。"])
                }
                merged = remotePayload
                let didMutatePull = try await applyStoragesToLocal(desired: merged.storages, current: localStorages, adminToken: adminToken)
                if let signAll = merged.settings["sign_all"] {
                    try? await saveLocalSetting(key: "sign_all", value: signAll, adminToken: adminToken)
                }
                applySyncedLibrarySettings(merged.settings, fallbackTs: remote.updated_at)
                localState.playbackProgress = merged.playback_progress
                playbackProgress = merged.playback_progress
                progressRevision += 1
                let verifiedPull = (try? await fetchLocalStorages(adminToken: adminToken))?.map(\.record.mount_path)
                localState.knownMounts = verifiedPull ?? merged.storages.map(\.mount_path)
                localState.deletedMounts = merged.deleted_mounts
                localState.lastRevision = remote.revision
                localState.lastSyncTime = now
                savePersistedState()
                lastRevision = remote.revision
                if didMutatePull {
                    storageSyncRevision += 1
                }
                lastSyncDate = Date(timeIntervalSince1970: TimeInterval(now))
                statusMessage = "已拉取云端配置 (#\(remote.revision))"
                return

            case .pushForce:
                var pushSettings: [String: String] = ["sign_all": localSignAll]
                injectLocalLibrarySettings(into: &pushSettings)
                merged = SyncPayload(
                    schema_version: 1,
                    updated_at: now,
                    updated_by: deviceDisplayName,
                    storages: localStorages.map(\.record),
                    deleted_mounts: localState.deletedMounts,
                    settings: pushSettings,
                    playback_progress: localState.playbackProgress
                )

            case .merge:
                let currentPaths = Set(localStorages.map(\.record.mount_path))
                for prev in localState.knownMounts where !currentPaths.contains(prev) {
                    if (localState.deletedMounts[prev] ?? 0) == 0 {
                        localState.deletedMounts[prev] = now
                    }
                }
                for path in currentPaths {
                    if let ts = localState.deletedMounts[path] {
                        let localMod = localStorages.first(where: { $0.record.mount_path == path })?.record.modified_ts ?? now
                        if localMod > ts {
                            localState.deletedMounts.removeValue(forKey: path)
                        }
                    }
                }
                merged = mergePayloads(
                    localStorages: localStorages.map(\.record),
                    localSignAll: localSignAll,
                    localDeleted: localState.deletedMounts,
                    localProgress: localState.playbackProgress,
                    remote: remotePayload,
                    now: now
                )
            }

            var didMutate = try await applyStoragesToLocal(desired: merged.storages, current: localStorages, adminToken: adminToken)
            if let signAll = merged.settings["sign_all"], signAll != localSignAll {
                try? await saveLocalSetting(key: "sign_all", value: signAll, adminToken: adminToken)
            }

            let shouldPush: Bool
            if mode == .pushForce || remotePayload == nil {
                shouldPush = !merged.storages.isEmpty || !merged.playback_progress.isEmpty || !localState.libraryFolders.isEmpty
            } else if let remotePayload {
                shouldPush = !Self.payloadsEquivalent(merged, remotePayload)
            } else {
                shouldPush = false
            }

            var finalRevision = remote.revision
            var finalPayload = merged
            if shouldPush {
                let cipher = try Self.encryptPayload(merged, key: encKey)
                let pushed = try await pushWithRetry(baseRevision: remote.revision, payload: merged, ciphertext: cipher, localStorages: localStorages, localSignAll: localSignAll, adminToken: adminToken, mode: mode, encKey: encKey)
                finalRevision = pushed.revision
                finalPayload = pushed.payload
                if pushed.didMutateLocal { didMutate = true }
            }

            applySyncedLibrarySettings(finalPayload.settings, fallbackTs: now)
            localState.playbackProgress = finalPayload.playback_progress
            playbackProgress = finalPayload.playback_progress
            progressRevision += 1
            if didMutate, let verified = try? await fetchLocalStorages(adminToken: adminToken) {
                localState.knownMounts = verified.map(\.record.mount_path)
            } else {
                localState.knownMounts = finalPayload.storages.map(\.mount_path)
            }
            localState.deletedMounts = finalPayload.deleted_mounts
            localState.lastRevision = finalRevision
            localState.lastSyncTime = now
            savePersistedState()

            lastRevision = finalRevision
            if didMutate {
                storageSyncRevision += 1
            }
            lastSyncDate = Date(timeIntervalSince1970: TimeInterval(now))
            statusMessage = "已同步 (#\(finalRevision))"
        } catch {
            statusMessage = "同步失败：\(error.localizedDescription)"
            throw error
        }
    }

    private func pushWithRetry(
        baseRevision: Int,
        payload: SyncPayload,
        ciphertext: String,
        localStorages: [LocalStorageItem],
        localSignAll: String,
        adminToken: String,
        mode: MacSyncMode,
        encKey: SymmetricKey
    ) async throws -> (revision: Int, payload: SyncPayload, didMutateLocal: Bool) {
        let first = try await putRemoteSnapshot(baseRevision: baseRevision, ciphertext: ciphertext)
        if let rev = first.newRevision { return (rev, payload, false) }
        guard let conflictRemote = first.conflictLatest else {
            throw NSError(domain: "OpenListSync", code: 409, userInfo: [NSLocalizedDescriptionKey: "云端同步版本冲突。"])
        }
        let now = Int(Date().timeIntervalSince1970)
        let latestPayload = conflictRemote.ciphertext.isEmpty ? nil : try? Self.decryptPayload(conflictRemote.ciphertext, key: encKey)
        let retriedPayload: SyncPayload
        var mutated = false
        if mode == .pushForce || latestPayload == nil {
            var pushSettings: [String: String] = ["sign_all": localSignAll]
            injectLocalLibrarySettings(into: &pushSettings)
            retriedPayload = SyncPayload(
                schema_version: 1,
                updated_at: now,
                updated_by: deviceDisplayName,
                storages: localStorages.map(\.record),
                deleted_mounts: localState.deletedMounts,
                settings: pushSettings,
                playback_progress: localState.playbackProgress
            )
        } else {
            retriedPayload = mergePayloads(
                localStorages: localStorages.map(\.record),
                localSignAll: localSignAll,
                localDeleted: localState.deletedMounts,
                localProgress: localState.playbackProgress,
                remote: latestPayload,
                now: now
            )
            mutated = try await applyStoragesToLocal(desired: retriedPayload.storages, current: localStorages, adminToken: adminToken)
        }
        let newCipher = try Self.encryptPayload(retriedPayload, key: encKey)
        let second = try await putRemoteSnapshot(baseRevision: conflictRemote.revision, ciphertext: newCipher)
        guard let rev = second.newRevision else {
            throw NSError(domain: "OpenListSync", code: 409, userInfo: [NSLocalizedDescriptionKey: "云端并发冲突，请稍后重试。"])
        }
        return (rev, retriedPayload, mutated)
    }

    private func mergePayloads(
        localStorages: [SyncStorageRecord],
        localSignAll: String,
        localDeleted: [String: Int],
        localProgress: [String: PlaybackProgressEntry],
        remote: SyncPayload?,
        now: Int
    ) -> SyncPayload {
        guard let remote else {
            var initSettings: [String: String] = ["sign_all": localSignAll]
            injectLocalLibrarySettings(into: &initSettings)
            return SyncPayload(
                schema_version: 1,
                updated_at: now,
                updated_by: deviceDisplayName,
                storages: localStorages,
                deleted_mounts: localDeleted,
                settings: initSettings,
                playback_progress: localProgress
            )
        }

        var mergedDeleted = localDeleted
        for (path, ts) in remote.deleted_mounts {
            mergedDeleted[path] = max(mergedDeleted[path] ?? 0, ts)
        }

        var localMap: [String: SyncStorageRecord] = [:]
        for item in localStorages { localMap[item.mount_path] = item }
        var remoteMap: [String: SyncStorageRecord] = [:]
        for item in remote.storages { remoteMap[item.mount_path] = item }

        var mergedStorages: [SyncStorageRecord] = []
        for path in Set(localMap.keys).union(remoteMap.keys).sorted() {
            let l = localMap[path]
            let r = remoteMap[path]
            let delTs = mergedDeleted[path] ?? 0
            let winner: SyncStorageRecord?
            switch (l, r) {
            case let (.some(lv), .some(rv)):
                winner = lv.modified_ts >= rv.modified_ts ? lv : rv
            case let (.some(lv), .none):
                winner = (delTs > lv.modified_ts) ? nil : lv
            case let (.none, .some(rv)):
                winner = (delTs > rv.modified_ts) ? nil : rv
            case (.none, .none):
                winner = nil
            }
            if let winner, winner.modified_ts >= delTs {
                mergedStorages.append(winner)
                if mergedDeleted[path] != nil && winner.modified_ts > delTs {
                    mergedDeleted.removeValue(forKey: path)
                }
            }
        }

        var mergedSettings = remote.settings
        if mergedSettings["sign_all"] == nil {
            mergedSettings["sign_all"] = localSignAll
        }
        let remoteLibTs = Int(remote.settings["library_folders_ts"] ?? "") ?? 0
        if localState.libraryFoldersUpdatedAt > remoteLibTs {
            mergedSettings["library_folders"] = Self.encodeLibraryFoldersJSON(localState.libraryFolders)
            mergedSettings["library_folders_ts"] = "\(localState.libraryFoldersUpdatedAt)"
        } else if remoteLibTs > localState.libraryFoldersUpdatedAt, let remoteRaw = remote.settings["library_folders"] {
            mergedSettings["library_folders"] = remoteRaw
            mergedSettings["library_folders_ts"] = "\(remoteLibTs)"
        } else if mergedSettings["library_folders"] == nil && !localState.libraryFolders.isEmpty {
            mergedSettings["library_folders"] = Self.encodeLibraryFoldersJSON(localState.libraryFolders)
            mergedSettings["library_folders_ts"] = "\(localState.libraryFoldersUpdatedAt)"
        }
        let remoteOverrideTs = Int(remote.settings["media_overrides_ts"] ?? "") ?? 0
        if localState.mediaOverridesUpdatedAt > remoteOverrideTs {
            mergedSettings["media_overrides"] = Self.encodeMediaOverridesJSON(localState.mediaOverrides)
            mergedSettings["media_overrides_ts"] = "\(localState.mediaOverridesUpdatedAt)"
        } else if remoteOverrideTs > localState.mediaOverridesUpdatedAt, let remoteOv = remote.settings["media_overrides"] {
            mergedSettings["media_overrides"] = remoteOv
            mergedSettings["media_overrides_ts"] = "\(remoteOverrideTs)"
        } else if mergedSettings["media_overrides"] == nil && !localState.mediaOverrides.isEmpty {
            mergedSettings["media_overrides"] = Self.encodeMediaOverridesJSON(localState.mediaOverrides)
            mergedSettings["media_overrides_ts"] = "\(localState.mediaOverridesUpdatedAt)"
        }

        var mergedDeletedProgress = localState.deletedPlaybackProgress
        if let rawDel = remote.settings["deleted_playback_progress"], !rawDel.isEmpty,
           let data = rawDel.data(using: .utf8),
           let remoteDel = try? JSONDecoder().decode([String: Int].self, from: data) {
            for (k, ts) in remoteDel {
                mergedDeletedProgress[k] = max(mergedDeletedProgress[k] ?? 0, ts)
            }
        }
        var mergedProgress = localProgress
        for (path, entry) in remote.playback_progress where entry.duration > 0 {
            if let existing = mergedProgress[path] {
                if entry.updated_at > existing.updated_at {
                    mergedProgress[path] = entry
                }
            } else {
                mergedProgress[path] = entry
            }
        }
        for (path, delTs) in Array(mergedDeletedProgress) {
            if let entry = mergedProgress[path] {
                if entry.updated_at <= delTs {
                    mergedProgress.removeValue(forKey: path)
                } else {
                    mergedDeletedProgress.removeValue(forKey: path)
                }
            }
        }
        localState.deletedPlaybackProgress = mergedDeletedProgress
        if !mergedDeletedProgress.isEmpty,
           let data = try? JSONEncoder().encode(mergedDeletedProgress),
           let str = String(data: data, encoding: .utf8) {
            mergedSettings["deleted_playback_progress"] = str
        } else {
            mergedSettings.removeValue(forKey: "deleted_playback_progress")
        }

        return SyncPayload(
            schema_version: 1,
            updated_at: now,
            updated_by: deviceDisplayName,
            storages: mergedStorages,
            deleted_mounts: mergedDeleted,
            settings: mergedSettings,
            playback_progress: mergedProgress
        )
    }

    private static func payloadsEquivalent(_ a: SyncPayload, _ b: SyncPayload) -> Bool {
        let aStorages = a.storages.sorted { $0.mount_path < $1.mount_path }.map(\.contentSignature)
        let bStorages = b.storages.sorted { $0.mount_path < $1.mount_path }.map(\.contentSignature)
        return aStorages == bStorages
            && a.deleted_mounts == b.deleted_mounts
            && a.settings == b.settings
            && a.playback_progress == b.playback_progress
    }

    // MARK: - Local OpenList Admin API

    private struct LocalStorageItem {
        let id: Int
        let record: SyncStorageRecord
    }

    private func readLocalAdminPassword() -> String? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", "org.oplist.local.admin", "-w"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
    }

    private func loginLocalAdmin() async throws -> String {
        guard let password = readLocalAdminPassword(), !password.isEmpty else {
            throw NSError(domain: "OpenListSync", code: 10, userInfo: [NSLocalizedDescriptionKey: "本机钥匙串中没有找到 OpenList 管理员登录信息。"])
        }
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/auth/login"), timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["username": "admin", "password": password])
        let (data, _) = try await session.data(for: req)
        struct AuthResp: Decodable {
            let code: Int
            let data: TokenData?
            struct TokenData: Decodable { let token: String }
        }
        let decoded = try JSONDecoder().decode(AuthResp.self, from: data)
        guard decoded.code == 200, let t = decoded.data?.token else {
            throw NSError(domain: "OpenListSync", code: 11, userInfo: [NSLocalizedDescriptionKey: "本机 OpenList 管理员登录失败。"])
        }
        return t
    }

    private func fetchLocalStorages(adminToken: String) async throws -> [LocalStorageItem] {
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/admin/storage/list"), timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        struct RawListResponse: Decodable {
            let code: Int
            let data: Page?
            struct Page: Decodable { let content: [RawStorage]? }
        }
        struct RawStorage: Decodable {
            let id: Int
            let mount_path: String
            let order: Int?
            let driver: String
            let cache_expiration: Int?
            let custom_cache_policies: String?
            let addition: String?
            let remark: String?
            let modified: String?
            let disabled: Bool?
            let disable_index: Bool?
            let enable_sign: Bool?
            let seed_policy: String?
            let order_by: String?
            let order_direction: String?
            let extract_folder: String?
            let web_proxy: Bool?
            let webdav_policy: String?
            let proxy_range: Bool?
            let down_proxy_url: String?
            let disable_proxy_sign: Bool?
        }
        let decoded = try JSONDecoder().decode(RawListResponse.self, from: data)
        guard decoded.code == 200 else {
            throw NSError(domain: "OpenListSync", code: 12, userInfo: [NSLocalizedDescriptionKey: "读取本机存储列表失败。"])
        }
        return (decoded.data?.content ?? []).map { row in
            let ts = Self.parseISO8601(row.modified) ?? Int(Date().timeIntervalSince1970)
            let rec = SyncStorageRecord(
                mount_path: row.mount_path,
                driver: row.driver,
                order: row.order ?? 0,
                cache_expiration: row.cache_expiration ?? 30,
                custom_cache_policies: row.custom_cache_policies ?? "",
                addition: row.addition ?? "{}",
                remark: row.remark ?? "",
                disabled: row.disabled ?? false,
                disable_index: row.disable_index ?? false,
                enable_sign: row.enable_sign ?? false,
                seed_policy: row.seed_policy ?? "inherit",
                order_by: row.order_by ?? "",
                order_direction: row.order_direction ?? "",
                extract_folder: row.extract_folder ?? "",
                web_proxy: row.web_proxy ?? false,
                webdav_policy: row.webdav_policy ?? "302_redirect",
                proxy_range: row.proxy_range ?? false,
                down_proxy_url: row.down_proxy_url ?? "",
                disable_proxy_sign: row.disable_proxy_sign ?? false,
                modified_ts: ts
            )
            return LocalStorageItem(id: row.id, record: rec)
        }
    }

    private func applyStoragesToLocal(desired: [SyncStorageRecord], current: [LocalStorageItem], adminToken: String) async throws -> Bool {
        var currentByPath: [String: LocalStorageItem] = [:]
        for item in current { currentByPath[item.record.mount_path] = item }
        let desiredPaths = Set(desired.map(\.mount_path))
        var mutated = false

        for item in current where !desiredPaths.contains(item.record.mount_path) {
            var comps = URLComponents(url: openListOrigin.appendingPathComponent("api/admin/storage/delete"), resolvingAgainstBaseURL: false)!
            comps.queryItems = [URLQueryItem(name: "id", value: "\(item.id)")]
            var req = URLRequest(url: comps.url!, timeoutInterval: 15)
            req.httpMethod = "POST"
            req.setValue(adminToken, forHTTPHeaderField: "Authorization")
            if let (data, resp) = try? await session.data(for: req),
               Self.isOpenListSuccess(data: data, response: resp) {
                mutated = true
            }
        }

        for target in desired {
            if let existing = currentByPath[target.mount_path] {
                if existing.record.contentSignature != target.contentSignature {
                    let payload = Self.storageBody(target, id: existing.id)
                    if let ok = try? await localAdminPostChecked("admin/storage/update", body: payload, adminToken: adminToken), ok {
                        mutated = true
                    }
                    if existing.record.disabled != target.disabled {
                        let action = target.disabled ? "disable" : "enable"
                        var comps = URLComponents(url: openListOrigin.appendingPathComponent("api/admin/storage/\(action)"), resolvingAgainstBaseURL: false)!
                        comps.queryItems = [URLQueryItem(name: "id", value: "\(existing.id)")]
                        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
                        req.httpMethod = "POST"
                        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
                        if let (data, resp) = try? await session.data(for: req),
                           Self.isOpenListSuccess(data: data, response: resp) {
                            mutated = true
                        }
                    }
                }
            } else {
                let payload = Self.storageBody(target, id: 0)
                if let ok = try? await localAdminPostChecked("admin/storage/create", body: payload, adminToken: adminToken), ok {
                    mutated = true
                }
            }
        }
        return mutated
    }

    private static func isOpenListSuccess(data: Data, response: URLResponse) -> Bool {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let code = obj["code"] as? Int else {
            return false
        }
        return code == 200
    }

    private func localAdminPostChecked(_ route: String, body: Any, adminToken: String) async throws -> Bool {
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/\(route)"), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await session.data(for: req)
        return Self.isOpenListSuccess(data: data, response: resp)
    }

    private static func storageBody(_ s: SyncStorageRecord, id: Int) -> [String: Any] {
        [
            "id": id,
            "mount_path": s.mount_path,
            "order": s.order,
            "driver": s.driver,
            "cache_expiration": s.cache_expiration,
            "custom_cache_policies": s.custom_cache_policies,
            "addition": s.addition,
            "remark": s.remark,
            "disabled": s.disabled,
            "disable_index": s.disable_index,
            "enable_sign": s.enable_sign,
            "seed_policy": s.seed_policy,
            "order_by": s.order_by,
            "order_direction": s.order_direction,
            "extract_folder": s.extract_folder,
            "web_proxy": s.web_proxy,
            "webdav_policy": s.webdav_policy,
            "proxy_range": s.proxy_range,
            "down_proxy_url": s.down_proxy_url,
            "disable_proxy_sign": s.disable_proxy_sign,
        ]
    }

    private func localAdminPost(_ route: String, body: Any, adminToken: String) async throws -> Data {
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/\(route)"), timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        return data
    }

    private func fetchLocalSetting(key: String, adminToken: String) async throws -> String? {
        var comps = URLComponents(url: openListOrigin.appendingPathComponent("api/admin/setting/get"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "key", value: key)]
        var req = URLRequest(url: comps.url!, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        struct Resp: Decodable {
            let data: Item?
            struct Item: Decodable { let value: String }
        }
        return try JSONDecoder().decode(Resp.self, from: data).data?.value
    }

    private func saveLocalSetting(key: String, value: String, adminToken: String) async throws {
        var comps = URLComponents(url: openListOrigin.appendingPathComponent("api/admin/setting/get"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "key", value: key)]
        var req = URLRequest(url: comps.url!, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue(adminToken, forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var item = root["data"] as? [String: Any] else { return }
        item["value"] = value
        _ = try await localAdminPost("admin/setting/save", body: [item], adminToken: adminToken)
    }

    // MARK: - Remote Worker API

    private struct RemoteSnapshot {
        let revision: Int
        let ciphertext: String
        let updated_at: Int
        let updated_by: String
    }

    private struct PutResult {
        let newRevision: Int?
        let conflictLatest: RemoteSnapshot?
    }

    private func fetchRemoteSnapshot() async throws -> RemoteSnapshot {
        let (data, status) = try await workerRequest(baseURL: serverURL, method: "GET", path: "/v1/sync", body: nil, bearer: token)
        if status == 401 {
            clearSession()
            throw NSError(domain: "OpenListSync", code: 401, userInfo: [NSLocalizedDescriptionKey: "云同步登录已过期，请重新登录。"])
        }
        guard status == 200 else {
            throw NSError(domain: "OpenListSync", code: status, userInfo: [NSLocalizedDescriptionKey: Self.extractWorkerError(data) ?? "获取云端快照失败（HTTP \(status)）。"])
        }
        struct SyncGetResp: Decodable {
            let revision: Int
            let ciphertext: String
            let updated_at: Int
            let updated_by: String
        }
        let d = try JSONDecoder().decode(SyncGetResp.self, from: data)
        return RemoteSnapshot(revision: d.revision, ciphertext: d.ciphertext, updated_at: d.updated_at, updated_by: d.updated_by)
    }

    private func putRemoteSnapshot(baseRevision: Int, ciphertext: String) async throws -> PutResult {
        let body: [String: Any] = [
            "base_revision": baseRevision,
            "ciphertext": ciphertext,
            "device_name": deviceDisplayName,
        ]
        let (data, status) = try await workerRequest(baseURL: serverURL, method: "PUT", path: "/v1/sync", body: body, bearer: token)
        if status == 401 {
            clearSession()
            throw NSError(domain: "OpenListSync", code: 401, userInfo: [NSLocalizedDescriptionKey: "云同步登录已过期，请重新登录。"])
        }
        if status == 200 {
            struct PutOk: Decodable { let revision: Int }
            let ok = try JSONDecoder().decode(PutOk.self, from: data)
            return PutResult(newRevision: ok.revision, conflictLatest: nil)
        }
        if status == 409 {
            struct ConflictResp: Decodable {
                let latest: Latest
                struct Latest: Decodable {
                    let revision: Int
                    let ciphertext: String
                    let updated_at: Int
                    let updated_by: String
                }
            }
            let c = try JSONDecoder().decode(ConflictResp.self, from: data)
            return PutResult(
                newRevision: nil,
                conflictLatest: RemoteSnapshot(
                    revision: c.latest.revision,
                    ciphertext: c.latest.ciphertext,
                    updated_at: c.latest.updated_at,
                    updated_by: c.latest.updated_by
                )
            )
        }
        throw NSError(domain: "OpenListSync", code: status, userInfo: [NSLocalizedDescriptionKey: Self.extractWorkerError(data) ?? "上传云端快照失败（HTTP \(status)）。"])
    }

    private func workerRequest(baseURL: String, method: String, path: String, body: [String: Any]?, bearer: String?) async throws -> (Data, Int) {
        guard let url = URL(string: normalizeServerURL(baseURL) + path) else {
            throw NSError(domain: "OpenListSync", code: 20, userInfo: [NSLocalizedDescriptionKey: "云同步服务器地址无效。"])
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer, !bearer.isEmpty {
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func normalizeServerURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.hasPrefix("http://") && !trimmed.hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        return trimmed
    }

    private static func extractWorkerError(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (obj["message"] as? String) ?? (obj["error"] as? String)
    }

    // MARK: - E2EE Crypto

    static func deriveKeys(email: String, password: String) throws -> (authKeyHex: String, encKey: SymmetricKey) {
        let normEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let authBytes = try pbkdf2(password: password, salt: "openlist-sync:auth:v1:\(normEmail)", iterations: 100_000, keyLength: 32)
        let encBytes = try pbkdf2(password: password, salt: "openlist-sync:enc:v1:\(normEmail)", iterations: 100_000, keyLength: 32)
        let authHex = authBytes.map { String(format: "%02x", $0) }.joined()
        return (authHex, SymmetricKey(data: encBytes))
    }

    private static func pbkdf2(password: String, salt: String, iterations: UInt32, keyLength: Int) throws -> Data {
        let passwordData = Array(password.utf8)
        let saltData = Array(salt.utf8)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status = derived.withUnsafeMutableBytes { derivedPtr in
            saltData.withUnsafeBytes { saltPtr in
                passwordData.withUnsafeBytes { passPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        saltData.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw NSError(domain: "OpenListSync", code: Int(status), userInfo: [NSLocalizedDescriptionKey: "密钥派生失败。"])
        }
        return Data(derived)
    }

    static func encryptPayload(_ payload: SyncPayload, key: SymmetricKey) throws -> String {
        let plain = try JSONEncoder().encode(payload)
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else {
            throw NSError(domain: "OpenListSync", code: 30, userInfo: [NSLocalizedDescriptionKey: "无法生成加密数据包。"])
        }
        return combined.base64EncodedString()
    }

    static func decryptPayload(_ base64: String, key: SymmetricKey) throws -> SyncPayload {
        guard let raw = Data(base64Encoded: base64) else {
            throw NSError(domain: "OpenListSync", code: 31, userInfo: [NSLocalizedDescriptionKey: "云端密文格式无效。"])
        }
        let box = try AES.GCM.SealedBox(combined: raw)
        let plain = try AES.GCM.open(box, using: key)
        return try JSONDecoder().decode(SyncPayload.self, from: plain)
    }

    private static func parseISO8601(_ str: String?) -> Int? {
        guard let str, !str.isEmpty else { return nil }
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: str) { return Int(d.timeIntervalSince1970) }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        if let d = f2.date(from: str) { return Int(d.timeIntervalSince1970) }
        return nil
    }

    // MARK: - Persistence

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: stateFileURL),
              let decoded = try? JSONDecoder().decode(LocalSyncState.self, from: data) else { return }
        localState = decoded
        lastRevision = decoded.lastRevision
        playbackProgress = decoded.playbackProgress
        progressRevision += 1
        libraryFolders = decoded.libraryFolders
        mediaOverrides = decoded.mediaOverrides
        if let ts = decoded.lastSyncTime {
            lastSyncDate = Date(timeIntervalSince1970: TimeInterval(ts))
        }
    }

    private func savePersistedState() {
        try? fm.createDirectory(at: appSupportRoot, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(localState) {
            try? data.write(to: stateFileURL, options: .atomic)
        }
    }

    private func loadPersistedSession() {
        if fm.fileExists(atPath: logoutMarkerURL.path) { return }
        let data: Data?
        if let fileData = try? Data(contentsOf: sessionFallbackURL) {
            data = fileData
        } else if let kc = readKeychainData() {
            data = kc
        } else {
            data = nil
        }
        guard let data,
              let stored = try? JSONDecoder().decode(StoredSyncSession.self, from: data),
              let keyData = Data(base64Encoded: stored.encKeyBase64),
              keyData.count == 32,
              !stored.token.isEmpty else {
            return
        }
        serverURL = stored.serverURL
        email = stored.email
        token = stored.token
        encKey = SymmetricKey(data: keyData)
        isSignedIn = true
        statusMessage = lastRevision > 0 ? "已连接 (#\(lastRevision))" : "已连接云同步"
    }

    private func savePersistedSession() {
        guard let encKey else { return }
        let keyData = encKey.withUnsafeBytes { Data($0) }
        let stored = StoredSyncSession(
            serverURL: serverURL,
            email: email,
            token: token,
            encKeyBase64: keyData.base64EncodedString()
        )
        guard let data = try? JSONEncoder().encode(stored) else { return }
        saveKeychainData(data)
        try? fm.createDirectory(at: appSupportRoot, withIntermediateDirectories: true)
        try? data.write(to: sessionFallbackURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sessionFallbackURL.path)
    }

    private func deletePersistedSession() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        try? fm.removeItem(at: sessionFallbackURL)
    }

    private func readKeychainData() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess else { return nil }
        return item as? Data
    }

    private func saveKeychainData(_ data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        SecItemAdd(attrs as CFDictionary, nil)
    }
}

// MARK: - Native AppKit Sync Sheet

@MainActor
final class MacSyncSheetController: NSObject {
    private let sync = MacCloudSyncManager.shared
    private weak var parentWindow: NSWindow?
    private var sheetWindow: NSWindow?
    private var onReloadWeb: (() -> Void)?

    private let modeSegment = NSSegmentedControl(labels: ["登录已有账号", "注册新账号"], trackingMode: .selectOne, target: nil, action: nil)
    private let serverField = NSTextField(string: MacCloudSyncManager.defaultServerURL)
    private let emailField = NSTextField(string: "")
    private let passwordField = NSSecureTextField(string: "")
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let infoLabel = NSTextField(wrappingLabelWithString: "")
    private let devicesText = NSTextView()
    private let contentStack = NSStackView()

    func present(over window: NSWindow, onReloadWeb: @escaping () -> Void) {
        self.parentWindow = window
        self.onReloadWeb = onReloadWeb

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 390),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Cloudflare 云同步"
        self.sheetWindow = panel

        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        panel.contentView?.addSubview(contentStack)
        if let cv = panel.contentView {
            NSLayoutConstraint.activate([
                contentStack.topAnchor.constraint(equalTo: cv.topAnchor, constant: 20),
                contentStack.leadingAnchor.constraint(equalTo: cv.leadingAnchor, constant: 22),
                contentStack.trailingAnchor.constraint(equalTo: cv.trailingAnchor, constant: -22),
                contentStack.bottomAnchor.constraint(lessThanOrEqualTo: cv.bottomAnchor, constant: -20),
            ])
        }

        rebuildUI()
        if sync.isSignedIn {
            Task {
                await sync.refreshDevices()
                rebuildUI()
            }
        }
        window.beginSheet(panel)
    }

    private func rebuildUI() {
        for view in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        if sync.isSignedIn {
            let title = NSTextField(labelWithString: "已开启端到端加密云同步")
            title.font = .systemFont(ofSize: 15, weight: .semibold)
            contentStack.addArrangedSubview(title)

            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .medium
            let timeStr = sync.lastSyncDate.map { formatter.string(from: $0) } ?? "尚未同步"
            infoLabel.stringValue = "账号：\(sync.email)\n节点：\(sync.serverURL)\n云端版本：#\(sync.lastRevision)   上次同步：\(timeStr)\n状态：\(sync.statusMessage)"
            infoLabel.font = .systemFont(ofSize: 12)
            infoLabel.textColor = .secondaryLabelColor
            contentStack.addArrangedSubview(infoLabel)

            let row1 = NSStackView(views: [
                NSButton(title: "立即同步", target: self, action: #selector(syncMerge)),
                NSButton(title: "强制上传本机", target: self, action: #selector(syncPush)),
                NSButton(title: "强制拉取云端", target: self, action: #selector(syncPull)),
            ])
            row1.orientation = .horizontal
            row1.spacing = 8
            contentStack.addArrangedSubview(row1)

            let devHeader = NSTextField(labelWithString: "已登录设备 (\(sync.devices.count))")
            devHeader.font = .systemFont(ofSize: 12, weight: .medium)
            contentStack.addArrangedSubview(devHeader)

            let scroll = NSScrollView()
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
            scroll.widthAnchor.constraint(equalToConstant: 416).isActive = true
            devicesText.isEditable = false
            devicesText.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            let df = DateFormatter()
            df.dateFormat = "MM-dd HH:mm"
            let lines = sync.devices.map { d in
                let mark = d.is_current ? " [本机]" : ""
                let seen = df.string(from: Date(timeIntervalSince1970: TimeInterval(d.last_seen_at)))
                return "• \(d.device_name) (\(d.platform))\(mark) — \(seen)"
            }
            devicesText.string = lines.isEmpty ? "正在读取设备列表…" : lines.joined(separator: "\n")
            scroll.documentView = devicesText
            contentStack.addArrangedSubview(scroll)

            statusLabel.font = .systemFont(ofSize: 12)
            contentStack.addArrangedSubview(statusLabel)

            let spacer = NSView()
            let logoutBtn = NSButton(title: "退出登录", target: self, action: #selector(doLogout))
            let closeBtn = NSButton(title: "完成", target: self, action: #selector(closeSheet))
            closeBtn.keyEquivalent = "\r"
            let bottom = NSStackView(views: [logoutBtn, spacer, closeBtn])
            bottom.orientation = .horizontal
            bottom.widthAnchor.constraint(equalToConstant: 416).isActive = true
            contentStack.addArrangedSubview(bottom)
        } else {
            modeSegment.selectedSegment = 0
            contentStack.addArrangedSubview(modeSegment)

            serverField.stringValue = sync.serverURL
            serverField.placeholderString = "https://openlist.ihtw.me"
            emailField.placeholderString = "输入邮箱（多端统一账号）"
            passwordField.placeholderString = "输入主密码（至少 6 位，用于本地加密）"
            for field in [serverField, emailField, passwordField] {
                field.translatesAutoresizingMaskIntoConstraints = false
                field.widthAnchor.constraint(equalToConstant: 416).isActive = true
            }

            contentStack.addArrangedSubview(NSTextField(labelWithString: "同步服务地址"))
            contentStack.addArrangedSubview(serverField)
            contentStack.addArrangedSubview(NSTextField(labelWithString: "账号邮箱"))
            contentStack.addArrangedSubview(emailField)
            contentStack.addArrangedSubview(NSTextField(labelWithString: "主密码（仅本地派生密钥，不上传明文）"))
            contentStack.addArrangedSubview(passwordField)

            statusLabel.stringValue = "存储源 Cookie 与播放进度将在本地使用 AES-256-GCM 加密后同步。"
            statusLabel.font = .systemFont(ofSize: 11)
            statusLabel.textColor = .secondaryLabelColor
            contentStack.addArrangedSubview(statusLabel)

            let spacer = NSView()
            let cancelBtn = NSButton(title: "取消", target: self, action: #selector(closeSheet))
            let submitBtn = NSButton(title: "登录 / 注册并同步", target: self, action: #selector(submitAuth))
            submitBtn.bezelStyle = .rounded
            submitBtn.keyEquivalent = "\r"
            let bottom = NSStackView(views: [cancelBtn, spacer, submitBtn])
            bottom.orientation = .horizontal
            bottom.widthAnchor.constraint(equalToConstant: 416).isActive = true
            contentStack.addArrangedSubview(bottom)
        }
    }

    @objc private func submitAuth() {
        let url = serverField.stringValue
        let mail = emailField.stringValue
        let pass = passwordField.stringValue
        let isReg = modeSegment.selectedSegment == 1
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "正在派生加密密钥并连接同步…"
        Task {
            do {
                if isReg {
                    try await sync.register(serverURL: url, email: mail, password: pass)
                } else {
                    try await sync.login(serverURL: url, email: mail, password: pass)
                }
                passwordField.stringValue = ""
                onReloadWeb?()
                rebuildUI()
            } catch {
                statusLabel.textColor = .systemRed
                statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func syncMerge() { runSync(.merge, message: "智能合并同步完成") }
    @objc private func syncPush() { runSync(.pushForce, message: "已强制上传本机配置覆盖云端") }
    @objc private func syncPull() { runSync(.pullForce, message: "已强制拉取云端配置覆盖本机") }

    private func runSync(_ mode: MacSyncMode, message: String) {
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.stringValue = "正在同步…"
        Task {
            do {
                try await sync.syncNow(mode: mode)
                await sync.refreshDevices()
                onReloadWeb?()
                rebuildUI()
                statusLabel.textColor = .systemGreen
                statusLabel.stringValue = message
            } catch {
                statusLabel.textColor = .systemRed
                statusLabel.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func doLogout() {
        Task {
            await sync.logout()
            rebuildUI()
        }
    }

    @objc private func closeSheet() {
        if let parentWindow, let sheetWindow {
            parentWindow.endSheet(sheetWindow)
        }
        sheetWindow = nil
    }
}

// MARK: - IINA MPV IPC Progress Tracker

final class IINAProgressTracker {
    private enum IPCQueryResult {
        case value(Double)
        case unavailable
        case disconnected
    }

    static func track(socketPath: String, videoPath: String) {
        DispatchQueue.global(qos: .utility).async {
            let deadline = Date().addingTimeInterval(25)
            var fd: Int32 = -1
            while Date() < deadline {
                fd = connectUnixSocket(socketPath)
                if fd >= 0 { break }
                Thread.sleep(forTimeInterval: 0.4)
            }
            guard fd >= 0 else { return }
            defer {
                close(fd)
                try? FileManager.default.removeItem(atPath: socketPath)
            }

            var reqId = 1
            var lastPos: Double = 0
            var lastDur: Double = 0
            var lastLocalSaveTime: TimeInterval = 0
            var lastCloudPushTime: TimeInterval = 0
            var lastCloudPushPos: Double = -1

            while true {
                switch queryDouble(fd: fd, property: "time-pos", reqId: &reqId) {
                case .disconnected:
                    break
                case .unavailable:
                    Thread.sleep(forTimeInterval: 1.0)
                    continue
                case let .value(pos):
                    lastPos = pos
                    switch queryDouble(fd: fd, property: "duration", reqId: &reqId) {
                    case .disconnected:
                        break
                    case let .value(dur):
                        lastDur = dur
                    case .unavailable:
                        break
                    }
                    let now = Date().timeIntervalSince1970
                    if lastDur > 30 && lastPos >= 3 {
                        if now - lastLocalSaveTime >= 10 {
                            lastLocalSaveTime = now
                            let posCopy = lastPos
                            let durCopy = lastDur
                            Task { @MainActor in
                                MacCloudSyncManager.shared.recordPlaybackProgress(path: videoPath, position: posCopy, duration: durCopy, pushImmediately: false)
                            }
                        }
                        if now - lastCloudPushTime >= 60 && abs(lastPos - lastCloudPushPos) >= 5 {
                            lastCloudPushTime = now
                            lastCloudPushPos = lastPos
                            let posCopy = lastPos
                            let durCopy = lastDur
                            Task { @MainActor in
                                MacCloudSyncManager.shared.recordPlaybackProgress(path: videoPath, position: posCopy, duration: durCopy, pushImmediately: true)
                            }
                        }
                    }
                    Thread.sleep(forTimeInterval: 2.0)
                    continue
                }
                break
            }

            if lastDur > 30 && lastPos >= 3 {
                let pos = lastPos
                let dur = lastDur
                Task { @MainActor in
                    MacCloudSyncManager.shared.recordPlaybackProgress(path: videoPath, position: pos, duration: dur, pushImmediately: true)
                }
            }
        }
    }

    private static func connectUnixSocket(_ path: String) -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }
        var tv = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard bytes.count < maxLen else {
            close(fd)
            return -1
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, b) in bytes.enumerated() { dst[i] = CChar(bitPattern: b) }
                dst[bytes.count] = 0
            }
        }
        let len = socklen_t(MemoryLayout<sa_family_t>.size + bytes.count + 1)
        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, len)
            }
        }
        if res != 0 {
            close(fd)
            return -1
        }
        return fd
    }

    private static func queryDouble(fd: Int32, property: String, reqId: inout Int) -> IPCQueryResult {
        let currentId = reqId
        reqId += 1
        let cmd = "{\"command\":[\"get_property\",\"\(property)\"],\"request_id\":\(currentId)}\n"
        let sent = cmd.withCString { ptr -> Int in
            Darwin.send(fd, ptr, strlen(ptr), 0)
        }
        guard sent > 0 else { return .disconnected }

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.recv(fd, &chunk, chunk.count, 0)
            if n <= 0 { return .disconnected }
            buffer.append(chunk, count: n)
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer.subdata(in: 0..<nl)
                buffer.removeSubrange(0...nl)
                guard let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let rid = obj["request_id"] as? Int, rid == currentId else {
                    continue
                }
                if (obj["error"] as? String) == "success",
                   let num = obj["data"] as? NSNumber {
                    return .value(num.doubleValue)
                }
                return .unavailable
            }
        }
    }
}
