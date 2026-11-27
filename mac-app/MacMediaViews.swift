import AppKit
import CryptoKit
import Foundation
import SwiftUI
import WebKit

struct MacMediaItem: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let size: Int64
    let isDir: Bool
    let modified: String

    var isVideo: Bool { !isDir && MacBackendController.isVideo(name) }

    var displayTitle: String {
        let base = isDir ? name : (name as NSString).deletingPathExtension
        let cleaned = base
            .replacingOccurrences(of: #"(?i)\b(2160p|1080p|720p|UHD|Blu-?ray|REMUX|HEVC|H\.?265|AVC|H\.?264|HDR10\+?|HDR|DV|Dolby\.?Vision|DTS-HD\.?MA(\.\d\.\d)?|TrueHD(\.\d\.\d)?|Atmos|AAC|DDP5\.1|IMAX|WEB-DL)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? name : cleaned
    }

    var badges: [String] {
        let upper = name.uppercased()
        var tags: [String] = []
        if upper.contains("2160P") || upper.contains("4K") || upper.contains("UHD") { tags.append("4K") }
        else if upper.contains("1080P") { tags.append("1080P") }
        if upper.contains("REMUX") || upper.contains("原盘") { tags.append("原盘") }
        if upper.contains("DOLBY") || upper.contains("DV") || upper.contains("杜比") { tags.append("DV") }
        else if upper.contains("HDR") { tags.append("HDR") }
        if upper.contains("IMAX") { tags.append("IMAX") }
        if upper.contains("DTS") { tags.append("DTS-HD") }
        else if upper.contains("ATMOS") || upper.contains("TRUEHD") { tags.append("Atmos") }
        if !isDir && size > 0 { tags.append(formattedSize) }
        return Array(tags.prefix(4))
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct MacManagedStorage: Identifiable, Hashable {
    let id: Int
    let mountPath: String
    let driver: String
    let status: String
    let disabled: Bool
    let addition: String
    let remark: String
    let order: Int
    let cacheExpiration: Int
    let webProxy: Bool
    let webdavPolicy: String
}

struct MacLibraryFolderSection: Identifiable, Hashable {
    var id: String { folderPath }
    let folderPath: String
    let folderTitle: String
    let items: [MacMediaItem]
    let error: String?
}

@MainActor
final class MacMediaLibraryStore: ObservableObject {
    static let shared = MacMediaLibraryStore()

    @Published var libraryRootPath: String = "/"
    @Published var libraryItems: [MacMediaItem] = []
    @Published var librarySections: [MacLibraryFolderSection] = []
    @Published var isUsingCustomLibraryFolders = false
    @Published var isLoadingLibrary = false
    @Published var libraryError: String?

    @Published var storages: [MacManagedStorage] = []
    @Published var isLoadingStorages = false
    @Published var isPreparingPlayback = false
    @Published var alertMessage: String?

    private var directoryCache: [String: [MacMediaItem]] = [:]
    private var cachedAdminToken: String?

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func sortItems(_ items: [MacMediaItem]) -> [MacMediaItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir && !b.isDir }
            if a.isVideo != b.isVideo { return a.isVideo && !b.isVideo }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func discoverLibraryRoot(forceRefresh: Bool = false) async {
        isLoadingLibrary = true
        libraryError = nil
        defer { isLoadingLibrary = false }
        do {
            try await MacBackendController.shared.ensureBackend()
            let customFolders = MacCloudSyncManager.shared.libraryFolders
            if !customFolders.isEmpty {
                isUsingCustomLibraryFolders = true
                var sections: [MacLibraryFolderSection] = []
                var flat: [MacMediaItem] = []
                for folderPath in customFolders {
                    let norm = MacCloudSyncManager.normalizeLibraryPath(folderPath)
                    let last = (norm as NSString).lastPathComponent
                    let folderTitle = last.isEmpty ? norm : last
                    do {
                        let entries = try await listDirectory(path: norm, forceRefresh: forceRefresh)
                        let sorted = sortItems(entries)
                        sections.append(MacLibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: sorted, error: nil))
                        flat.append(contentsOf: sorted)
                    } catch {
                        sections.append(MacLibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: [], error: error.localizedDescription))
                    }
                }
                librarySections = sections
                libraryRootPath = customFolders.first ?? "/"
                libraryItems = flat
                return
            }

            isUsingCustomLibraryFolders = false
            let rootEntries = try await listDirectory(path: "/", forceRefresh: forceRefresh)
            var chosen = "/"
            if let quark = rootEntries.first(where: { $0.isDir && $0.name == "Quark-Web" }) ?? rootEntries.first(where: { $0.isDir }) {
                chosen = quark.path
                let sub = (try? await listDirectory(path: quark.path, forceRefresh: forceRefresh)) ?? []
                if let mediaDir = sub.first(where: {
                    $0.isDir && ($0.name.contains("媒体") || $0.name.contains("电影") || $0.name.contains("影视") || $0.name.lowercased().contains("video"))
                }) {
                    chosen = mediaDir.path
                }
            }
            libraryRootPath = chosen
            let items = try await listDirectory(path: chosen, forceRefresh: forceRefresh)
            let sorted = sortItems(items)
            libraryItems = sorted
            let last = (chosen as NSString).lastPathComponent
            let title = chosen == "/" ? "默认片源根目录" : (last.isEmpty ? chosen : last)
            librarySections = [MacLibraryFolderSection(folderPath: chosen, folderTitle: title, items: sorted, error: nil)]
        } catch {
            libraryError = error.localizedDescription
        }
    }

    func listDirectory(path: String, forceRefresh: Bool = false) async throws -> [MacMediaItem] {
        let normalized = path.isEmpty ? "/" : path
        if !forceRefresh, let cached = directoryCache[normalized] {
            return cached
        }
        let token = try await adminToken()
        var all: [MacMediaItem] = []
        var page = 1
        let perPage = 200

        struct ListEntry: Decodable {
            let name: String
            let size: Int64
            let is_dir: Bool
            let modified: String?
        }
        struct ListPage: Decodable {
            let content: [ListEntry]?
            let total: Int
        }

        while true {
            let pageData: ListPage
            do {
                pageData = try await post("fs/list", body: ["path": normalized, "page": page, "per_page": perPage, "refresh": forceRefresh && page == 1], token: token)
            } catch {
                cachedAdminToken = nil
                let fresh = try await adminToken()
                pageData = try await post("fs/list", body: ["path": normalized, "page": page, "per_page": perPage, "refresh": forceRefresh && page == 1], token: fresh)
            }
            for row in pageData.content ?? [] {
                let childPath = (normalized == "/" ? "" : normalized) + "/" + row.name
                all.append(MacMediaItem(name: row.name, path: childPath, size: row.size, isDir: row.is_dir, modified: row.modified ?? ""))
            }
            if page * perPage >= pageData.total { break }
            page += 1
        }
        directoryCache[normalized] = all
        return all
    }

    func search(query: String) async -> [MacMediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var results: [MacMediaItem] = []
        var seen: Set<String> = []
        var queue: [(String, Int)] = MacCloudSyncManager.shared.libraryFolders.map { ($0, 0) }
        if !queue.contains(where: { $0.0 == libraryRootPath }) {
            queue.append((libraryRootPath, 0))
        }
        if libraryRootPath != "/" && !queue.contains(where: { $0.0 == "/" }) {
            queue.append(("/", 0))
        }
        var visited = 0

        while !queue.isEmpty && visited < 80 && results.count < 80 {
            let (dir, depth) = queue.removeFirst()
            visited += 1
            guard let items = try? await listDirectory(path: dir, forceRefresh: false) else { continue }
            for item in items {
                let matched = item.name.localizedCaseInsensitiveContains(trimmed) || item.displayTitle.localizedCaseInsensitiveContains(trimmed)
                if matched && !seen.contains(item.path) {
                    seen.insert(item.path)
                    results.append(item)
                }
                if item.isDir && depth < 3 {
                    if matched { queue.insert((item.path, depth + 1), at: 0) }
                    else { queue.append((item.path, depth + 1)) }
                }
            }
        }
        return results
    }

    func playVideo(at path: String, authorizedURL: URL? = nil) {
        guard !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                try await MacBackendController.shared.launchVideoInIINA(path: path, authorizedURL: authorizedURL)
            } catch {
                alertMessage = "无法在 IINA 中打开：\(error.localizedDescription)"
            }
        }
    }

    func playDirectoryPrimaryVideo(at dirPath: String) {
        Task {
            do {
                let entries = try await listDirectory(path: dirPath, forceRefresh: false)
                if let biggest = entries.filter(\.isVideo).max(by: { $0.size < $1.size }) {
                    playVideo(at: biggest.path)
                } else {
                    alertMessage = "该目录下暂未找到可播放视频文件。"
                }
            } catch {
                alertMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Storage Management

    func loadStorages() async {
        isLoadingStorages = true
        defer { isLoadingStorages = false }
        do {
            let token = try await adminToken()
            struct StorageRow: Decodable {
                let id: Int
                let mount_path: String
                let driver: String
                let status: String?
                let disabled: Bool?
                let addition: String?
                let remark: String?
                let order: Int?
                let cache_expiration: Int?
                let web_proxy: Bool?
                let webdav_policy: String?
            }
            struct Page: Decodable { let content: [StorageRow]? }
            let page: Page = try await get("admin/storage/list", token: token)
            storages = (page.content ?? []).map {
                MacManagedStorage(
                    id: $0.id,
                    mountPath: $0.mount_path,
                    driver: $0.driver,
                    status: $0.status ?? "",
                    disabled: $0.disabled ?? false,
                    addition: $0.addition ?? "{}",
                    remark: $0.remark ?? "",
                    order: $0.order ?? 0,
                    cacheExpiration: $0.cache_expiration ?? 30,
                    webProxy: $0.web_proxy ?? true,
                    webdavPolicy: $0.webdav_policy ?? "native_proxy"
                )
            }
        } catch {
            alertMessage = "读取云盘片源失败：\(error.localizedDescription)"
        }
    }

    func addQuarkStorage(mountPath: String, cookie: String) async throws {
        let normalizedMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        let additionObj: [String: Any] = [
            "cookie": cookie.trimmingCharacters(in: .whitespacesAndNewlines),
            "root_folder_id": "0",
            "order_by": "file_name",
            "order_direction": "asc",
        ]
        let additionStr = String(data: try JSONSerialization.data(withJSONObject: additionObj), encoding: .utf8) ?? "{}"
        let body: [String: Any] = [
            "mount_path": normalizedMount,
            "order": storages.count,
            "driver": "Quark",
            "cache_expiration": 30,
            "addition": additionStr,
            "web_proxy": true,
            "webdav_policy": "native_proxy",
            "disabled": false,
        ]
        let token = try await adminToken()
        try await postVoid("admin/storage/create", body: body, token: token)
        directoryCache.removeAll()
        await loadStorages()
        await discoverLibraryRoot(forceRefresh: true)
        await MacCloudSyncManager.shared.syncIfSignedIn()
    }

    func addWebDAVStorage(mountPath: String, address: String, username: String, password: String) async throws {
        let normalizedMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        let additionObj: [String: Any] = [
            "vendor": "other",
            "address": address.trimmingCharacters(in: .whitespacesAndNewlines),
            "username": username,
            "password": password,
            "root_folder_path": "/",
        ]
        let additionStr = String(data: try JSONSerialization.data(withJSONObject: additionObj), encoding: .utf8) ?? "{}"
        let body: [String: Any] = [
            "mount_path": normalizedMount,
            "order": storages.count,
            "driver": "WebDav",
            "cache_expiration": 30,
            "addition": additionStr,
            "web_proxy": true,
            "webdav_policy": "native_proxy",
            "disabled": false,
        ]
        let token = try await adminToken()
        try await postVoid("admin/storage/create", body: body, token: token)
        directoryCache.removeAll()
        await loadStorages()
        await discoverLibraryRoot(forceRefresh: true)
        await MacCloudSyncManager.shared.syncIfSignedIn()
    }

    func updateQuarkCookie(_ storage: MacManagedStorage, newCookie: String) async throws {
        var additionDict: [String: Any] = [:]
        if let raw = storage.addition.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            additionDict = parsed
        }
        additionDict["cookie"] = newCookie.trimmingCharacters(in: .whitespacesAndNewlines)
        let additionStr = String(data: try JSONSerialization.data(withJSONObject: additionDict), encoding: .utf8) ?? storage.addition
        let body: [String: Any] = [
            "id": storage.id,
            "mount_path": storage.mountPath,
            "order": storage.order,
            "driver": storage.driver,
            "cache_expiration": storage.cacheExpiration,
            "addition": additionStr,
            "remark": storage.remark,
            "disabled": storage.disabled,
            "web_proxy": storage.webProxy,
            "webdav_policy": storage.webdavPolicy,
        ]
        let token = try await adminToken()
        try await postVoid("admin/storage/update", body: body, token: token)
        directoryCache.removeAll()
        await loadStorages()
        await MacCloudSyncManager.shared.syncIfSignedIn()
    }

    func toggleStorage(_ storage: MacManagedStorage) async {
        do {
            let token = try await adminToken()
            let action = storage.disabled ? "enable" : "disable"
            try await postVoid("admin/storage/\(action)?id=\(storage.id)", body: [:], token: token)
            directoryCache.removeAll()
            await loadStorages()
            await discoverLibraryRoot(forceRefresh: true)
            await MacCloudSyncManager.shared.syncIfSignedIn()
        } catch {
            alertMessage = "切换片源状态失败：\(error.localizedDescription)"
        }
    }

    func deleteStorage(_ storage: MacManagedStorage) async {
        do {
            let token = try await adminToken()
            try await postVoid("admin/storage/delete?id=\(storage.id)", body: [:], token: token)
            directoryCache.removeAll()
            await loadStorages()
            await discoverLibraryRoot(forceRefresh: true)
            await MacCloudSyncManager.shared.syncIfSignedIn()
        } catch {
            alertMessage = "删除片源失败：\(error.localizedDescription)"
        }
    }

    private func adminToken() async throws -> String {
        if let cachedAdminToken { return cachedAdminToken }
        guard let password = MacBackendController.localAdminPassword(), !password.isEmpty else {
            throw NSError(domain: "OpenList", code: 1, userInfo: [NSLocalizedDescriptionKey: "本机钥匙串中没有找到 OpenList 管理员登录信息。"])
        }
        struct AuthResp: Decodable { let token: String }
        let auth: AuthResp = try await post("auth/login", body: ["username": "admin", "password": password], token: nil)
        cachedAdminToken = auth.token
        return auth.token
    }

    private struct MacAPIEnvelope<T: Decodable>: Decodable {
        let code: Int
        let message: String?
        let data: T?
    }

    private func get<Value: Decodable>(_ route: String, token: String) async throws -> Value {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:5244/api/\(route)")!, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue(token, forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        let decoded = try JSONDecoder().decode(MacAPIEnvelope<Value>.self, from: data)
        guard decoded.code == 200, let value = decoded.data else {
            throw NSError(domain: "OpenList", code: decoded.code, userInfo: [NSLocalizedDescriptionKey: decoded.message ?? "请求失败"])
        }
        return value
    }

    private func post<Value: Decodable>(_ route: String, body: [String: Any], token: String?) async throws -> Value {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:5244/api/\(route)")!, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue(token, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        let decoded = try JSONDecoder().decode(MacAPIEnvelope<Value>.self, from: data)
        guard decoded.code == 200, let value = decoded.data else {
            throw NSError(domain: "OpenList", code: decoded.code, userInfo: [NSLocalizedDescriptionKey: decoded.message ?? "请求失败"])
        }
        return value
    }

    private func postVoid(_ route: String, body: [String: Any], token: String) async throws {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:5244/api/\(route)")!, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        struct EmptyResp: Decodable { let code: Int; let message: String? }
        let decoded = try JSONDecoder().decode(EmptyResp.self, from: data)
        guard decoded.code == 200 else {
            throw NSError(domain: "OpenList", code: decoded.code, userInfo: [NSLocalizedDescriptionKey: decoded.message ?? "操作失败"])
        }
    }
}

// MARK: - SwiftUI Views with Native Liquid Glass Sidebar / TabView

enum MacTab: Hashable {
    case library
    case files
    case account
    case search
}

struct MacFolderDestination: Hashable {
    let title: String
    let path: String
}

struct MacMainMediaRootView: View {
    @ObservedObject var backend: MacBackendController
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager

    @State private var selectedTab: MacTab = .library
    @State private var libraryPath = NavigationPath()
    @State private var filesPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var accountPath = NavigationPath()
    @State private var searchQuery = ""

    var body: some View {
        Group {
            if backend.isReady {
                ZStack {
                    tabContent
                    if store.isPreparingPlayback {
                        preparingPill
                    }
                }
            } else if let error = backend.startupError {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.orange)
                    Text("媒体引擎启动失败")
                        .font(.title3.bold())
                    Text(error)
                        .foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await startup() }
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    ProgressView().scaleEffect(1.2)
                    Text("正在准备您的私人影院…")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            await startup()
        }
        .alert("提示", isPresented: Binding(
            get: { store.alertMessage != nil },
            set: { if !$0 { store.alertMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(store.alertMessage ?? "")
        }
    }

    private func startup() async {
        do {
            try await backend.ensureBackend()
            await sync.syncIfSignedIn()
            await store.discoverLibraryRoot()
            await store.loadStorages()
        } catch {}
    }

    @ViewBuilder
    private var tabContent: some View {
        if #available(macOS 26.0, *) {
            TabView(selection: $selectedTab) {
                Tab("媒体库", systemImage: "film.stack", value: MacTab.library) {
                    NavigationStack(path: $libraryPath) {
                        MacLibraryTabView(store: store, sync: sync)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: MacTab.files) {
                    NavigationStack(path: $filesPath) {
                        MacDirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("我的", systemImage: "person.crop.circle", value: MacTab.account) {
                    NavigationStack(path: $accountPath) {
                        MacAccountTabView(store: store, sync: sync)
                    }
                }
                Tab(value: MacTab.search, role: .search) {
                    NavigationStack(path: $searchPath) {
                        MacSearchTabView(store: store, query: $searchQuery)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: $selectedTab) {
                Tab("媒体库", systemImage: "film.stack", value: MacTab.library) {
                    NavigationStack(path: $libraryPath) {
                        MacLibraryTabView(store: store, sync: sync)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: MacTab.files) {
                    NavigationStack(path: $filesPath) {
                        MacDirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("搜索", systemImage: "magnifyingglass", value: MacTab.search) {
                    NavigationStack(path: $searchPath) {
                        MacSearchTabView(store: store, query: $searchQuery)
                            .navigationDestination(for: MacFolderDestination.self) { dest in
                                MacDirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("我的", systemImage: "person.crop.circle", value: MacTab.account) {
                    NavigationStack(path: $accountPath) {
                        MacAccountTabView(store: store, sync: sync)
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        }
    }

    @ViewBuilder
    private var preparingPill: some View {
        let pill = HStack(spacing: 10) {
            ProgressView().controlSize(.small)
            Text("正在启动 IINA 原画播放…")
                .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)

        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                pill.glassEffect(.regular.interactive(), in: Capsule())
            }
        } else {
            pill.background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        }
    }
}

struct MacLibraryTabView: View {
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager

    @State private var showLibraryManager = false
    @State private var selectedSectionFilter: String? = nil

    private let columns = [GridItem(.adaptive(minimum: 210, maximum: 280), spacing: 18)]

    private var visibleSections: [MacLibraryFolderSection] {
        guard let filter = selectedSectionFilter else { return store.librarySections }
        let matched = store.librarySections.filter { $0.folderPath == filter }
        return matched.isEmpty ? store.librarySections : matched
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                let history = sync.allPlaybackProgressSorted
                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("继续观看")
                            .font(.title3.bold())
                            .padding(.horizontal, 24)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(history, id: \.path) { item in
                                    Button {
                                        store.playVideo(at: item.path)
                                    } label: {
                                        MacContinueCard(path: item.path, entry: item.entry)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 24)
                        }
                    }
                }

                if store.librarySections.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterButton("全部 (\(store.librarySections.count))", active: selectedSectionFilter == nil) {
                                selectedSectionFilter = nil
                            }
                            ForEach(store.librarySections) { section in
                                filterButton(section.folderTitle, active: selectedSectionFilter == section.folderPath) {
                                    selectedSectionFilter = section.folderPath
                                }
                            }
                        }
                        .padding(.horizontal, 24)
                    }
                }

                if let err = store.libraryError, store.librarySections.isEmpty && store.libraryItems.isEmpty {
                    VStack(spacing: 10) {
                        Text("加载媒体库失败：\(err)").foregroundStyle(.secondary)
                        Button("重新加载") {
                            Task { await store.discoverLibraryRoot(forceRefresh: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    ForEach(visibleSections) { section in
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(section.folderTitle)
                                            .font(.title3.bold())
                                        Text("(\(section.items.count))")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(section.folderPath == "/" ? "默认根目录" : section.folderPath)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if store.isLoadingLibrary {
                                    ProgressView().controlSize(.small)
                                } else if !store.isUsingCustomLibraryFolders {
                                    Button {
                                        showLibraryManager = true
                                    } label: {
                                        Label("选择文件夹", systemImage: "folder.badge.plus")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 24)

                            if let secErr = section.error {
                                Text("读取失败：\(secErr)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 24)
                            } else if section.items.isEmpty {
                                Text("该收藏文件夹暂无内容")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 24)
                            } else {
                                LazyVGrid(columns: columns, spacing: 18) {
                                    ForEach(section.items) { item in
                                        if item.isDir {
                                            NavigationLink(value: MacFolderDestination(title: item.displayTitle, path: item.path)) {
                                                MacMediaCard(item: item)
                                            }
                                            .buttonStyle(.plain)
                                            .contextMenu {
                                                Button("在 IINA 中播放主影片") {
                                                    store.playDirectoryPrimaryVideo(at: item.path)
                                                }
                                                Button(sync.isInLibrary(item.path) ? "移出媒体库" : "加入媒体库") {
                                                    sync.toggleLibraryFolder(item.path)
                                                }
                                            }
                                        } else {
                                            Button {
                                                if item.isVideo { store.playVideo(at: item.path) }
                                            } label: {
                                                MacMediaCard(item: item)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .padding(.horizontal, 24)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 20)
        }
        .navigationTitle("媒体库")
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    showLibraryManager = true
                } label: {
                    Label("媒体库管理", systemImage: "folder.badge.gearshape")
                }
                Button {
                    Task {
                        await sync.syncIfSignedIn()
                        await store.discoverLibraryRoot(forceRefresh: true)
                    }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showLibraryManager) {
            MacLibraryManagementSheet(store: store, sync: sync)
        }
        .onChange(of: sync.libraryFolders) { _, newValue in
            if let filter = selectedSectionFilter, !newValue.contains(filter) {
                selectedSectionFilter = nil
            }
            Task { await store.discoverLibraryRoot(forceRefresh: false) }
        }
    }

    private func filterButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.16), in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct MacContinueCard: View {
    let path: String
    let entry: PlaybackProgressEntry

    private var cleanName: String {
        let fileName = (path as NSString).lastPathComponent
        return MacMediaItem(name: fileName, path: path, size: 0, isDir: false, modified: "").displayTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Text(entry.device)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text(cleanName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            Spacer(minLength: 0)
            ProgressView(value: entry.duration > 0 ? min(max(entry.position / entry.duration, 0), 1) : 0)
            Text("\(fmt(entry.position)) / \(fmt(entry.duration))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 230, height: 126)
        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func fmt(_ sec: Double) -> String {
        let t = max(0, Int(sec))
        let h = t / 3600
        let m = (t % 3600) / 60
        let s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

private struct MacMediaCard: View {
    let item: MacMediaItem

    private var gradient: LinearGradient {
        let palettes: [[Color]] = [
            [Color(red: 0.14, green: 0.24, blue: 0.42), Color(red: 0.08, green: 0.12, blue: 0.24)],
            [Color(red: 0.28, green: 0.17, blue: 0.36), Color(red: 0.12, green: 0.09, blue: 0.20)],
            [Color(red: 0.13, green: 0.30, blue: 0.31), Color(red: 0.07, green: 0.15, blue: 0.18)],
            [Color(red: 0.33, green: 0.21, blue: 0.16), Color(red: 0.15, green: 0.10, blue: 0.09)],
        ]
        return LinearGradient(colors: palettes[abs(item.name.hashValue) % palettes.count], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(gradient)
                    .frame(height: 112)

                HStack {
                    Image(systemName: item.isDir ? "film.stack.fill" : (item.isVideo ? "play.rectangle.fill" : "doc.fill"))
                        .font(.system(size: 26))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer()
                    if item.badges.contains("4K") {
                        Text("4K")
                            .font(.caption2.bold())
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(.white.opacity(0.22), in: Capsule())
                            .foregroundStyle(.white)
                    }
                }
                .padding(12)
            }

            Text(item.displayTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)

            HStack(spacing: 5) {
                ForEach(item.badges.prefix(3), id: \.self) { badge in
                    Text(badge)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct MacDirectoryBrowserView: View {
    let title: String
    let path: String
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject private var sync = MacCloudSyncManager.shared

    @State private var items: [MacMediaItem] = []
    @State private var isLoading = false
    @State private var errorText: String?

    var body: some View {
        List {
            if let errorText, items.isEmpty {
                Text(errorText).foregroundStyle(.secondary)
            } else {
                ForEach(items) { item in
                    if item.isDir {
                        NavigationLink(value: MacFolderDestination(title: item.displayTitle, path: item.path)) {
                            MacDirRow(
                                item: item,
                                isFavorited: sync.isInLibrary(item.path),
                                onToggleFavorite: { sync.toggleLibraryFolder(item.path) }
                            )
                        }
                        .contextMenu {
                            Button(sync.isInLibrary(item.path) ? "移出媒体库" : "加入媒体库") {
                                sync.toggleLibraryFolder(item.path)
                            }
                        }
                    } else {
                        Button {
                            if item.isVideo { store.playVideo(at: item.path) }
                        } label: {
                            MacDirRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                if MacCloudSyncManager.normalizeLibraryPath(path) != "/" {
                    Button {
                        sync.toggleLibraryFolder(path)
                    } label: {
                        Label(
                            sync.isInLibrary(path) ? "已加入媒体库" : "加入媒体库",
                            systemImage: sync.isInLibrary(path) ? "star.fill" : "star"
                        )
                    }
                }
                Button {
                    Task { await load(force: true) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
        }
        .overlay {
            if isLoading && items.isEmpty { ProgressView("加载目录…") }
        }
        .task(id: path) { await load(force: false) }
    }

    private func load(force: Bool) async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            let loaded = try await store.listDirectory(path: path, forceRefresh: force)
            items = loaded.sorted { a, b in
                if a.isDir != b.isDir { return a.isDir && !b.isDir }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct MacDirRow: View {
    let item: MacMediaItem
    var isFavorited: Bool = false
    var onToggleFavorite: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDir ? "folder.fill" : (item.isVideo ? "play.circle.fill" : "doc.text"))
                .font(.title3)
                .foregroundStyle(item.isDir ? Color.accentColor : (item.isVideo ? Color.pink : Color.secondary))
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).lineLimit(1)
                if item.isDir && isFavorited {
                    Text("已在媒体库").font(.caption).foregroundStyle(Color.accentColor)
                } else if !item.isDir {
                    Text(item.formattedSize).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let onToggleFavorite, item.isDir {
                Button(action: onToggleFavorite) {
                    Image(systemName: isFavorited ? "star.fill" : "star")
                        .foregroundStyle(isFavorited ? Color.yellow : Color.secondary)
                }
                .buttonStyle(.borderless)
                .help(isFavorited ? "移出媒体库" : "加入媒体库")
            } else if item.isVideo {
                Text("IINA 原画播放")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 3)
    }
}

struct MacSearchTabView: View {
    @ObservedObject var store: MacMediaLibraryStore
    @Binding var query: String

    @State private var results: [MacMediaItem] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("输入片名或目录名搜索全部挂载片源")
                    .foregroundStyle(.secondary)
            } else if isSearching && results.isEmpty {
                ProgressView("正在搜索…")
            } else if results.isEmpty {
                Text("未找到与「\(query)」相关的资源")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(results) { item in
                    if item.isDir {
                        NavigationLink(value: MacFolderDestination(title: item.displayTitle, path: item.path)) {
                            MacDirRow(item: item)
                        }
                    } else {
                        Button {
                            if item.isVideo { store.playVideo(at: item.path) }
                        } label: {
                            MacDirRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "搜索 4K 影片、剧集或文件")
        .onChange(of: query) { _, newValue in
            searchTask?.cancel()
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                results = []
                isSearching = false
                return
            }
            isSearching = true
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 280_000_000)
                guard !Task.isCancelled else { return }
                let found = await store.search(query: trimmed)
                guard !Task.isCancelled else { return }
                results = found
                isSearching = false
            }
        }
    }
}

struct MacAccountTabView: View {
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager

    @State private var showAuthSheet = false
    @State private var showLibraryManager = false
    @State private var showAddStorage = false
    @State private var editingStorage: MacManagedStorage?
    @State private var showAdvancedConsole = false

    var body: some View {
        Form {
            Section("Cloudflare 云端同步") {
                HStack {
                    Image(systemName: sync.isSignedIn ? "icloud.fill" : "icloud.slash")
                        .font(.title2)
                        .foregroundStyle(sync.isSignedIn ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sync.isSignedIn ? sync.email : "未登录云同步")
                            .font(.headline)
                        Text(sync.isSignedIn ? "\(sync.statusMessage) · \(sync.serverURL)" : "登录即可跨 Mac / iPad / iPhone / Pixel 同步")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if sync.isSignedIn {
                        Button("立即同步") {
                            Task {
                                try? await sync.syncNow(mode: .merge)
                                await sync.refreshDevices()
                                await store.loadStorages()
                                await store.discoverLibraryRoot(forceRefresh: true)
                            }
                        }
                        .disabled(sync.isSyncing)
                        Button("退出") {
                            Task { await sync.logout() }
                        }
                    } else {
                        Button("登录 / 注册") {
                            showAuthSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section("媒体库管理 (\(sync.libraryFolders.count))") {
                if sync.libraryFolders.isEmpty {
                    Text("当前未自定义，媒体库将自动展示默认片源目录。点击下方可选择任意文件夹加入媒体库。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sync.libraryFolders, id: \.self) { folderPath in
                        HStack {
                            Image(systemName: "star.fill").foregroundStyle(.yellow)
                            VStack(alignment: .leading, spacing: 2) {
                                let name = (folderPath as NSString).lastPathComponent
                                Text(name.isEmpty ? folderPath : name).font(.headline)
                                Text(folderPath).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("移除", role: .destructive) {
                                sync.removeLibraryFolder(folderPath)
                            }
                        }
                    }
                }
                Button("管理媒体库文件夹") {
                    showLibraryManager = true
                }
            }

            Section("云盘片源管理") {
                ForEach(store.storages) { st in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(st.mountPath).font(.headline)
                            Text("驱动：\(st.driver) · 状态：\(st.disabled ? "已停用" : st.status)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if st.driver == "Quark" {
                            Button("更新 Cookie") { editingStorage = st }
                        }
                        Button(st.disabled ? "启用" : "停用") {
                            Task { await store.toggleStorage(st) }
                        }
                        Button("删除", role: .destructive) {
                            Task { await store.deleteStorage(st) }
                        }
                    }
                }
                Button("添加云盘片源") {
                    showAddStorage = true
                }
            }

            if !sync.devices.isEmpty {
                Section("已同步设备 (\(sync.devices.count))") {
                    ForEach(sync.devices) { dev in
                        HStack {
                            Text(dev.device_name)
                            if dev.is_current {
                                Text("本机")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                            }
                            Spacer()
                            Text(dev.platform.uppercased())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("高级") {
                Button("打开底层服务控制台（高级）") {
                    showAdvancedConsole = true
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("我的")
        .task {
            await store.loadStorages()
            await sync.refreshDevices()
        }
        .sheet(isPresented: $showAuthSheet) {
            MacAuthSheet(sync: sync) {
                Task {
                    await store.loadStorages()
                    await store.discoverLibraryRoot(forceRefresh: true)
                }
            }
        }
        .sheet(isPresented: $showLibraryManager) {
            MacLibraryManagementSheet(store: store, sync: sync)
        }
        .sheet(isPresented: $showAddStorage) {
            MacAddStorageSheet(store: store)
        }
        .sheet(item: $editingStorage) { st in
            MacEditCookieSheet(storage: st, store: store)
        }
        .sheet(isPresented: $showAdvancedConsole) {
            MacAdvancedConsoleSheet(store: store)
        }
    }
}

private struct MacAuthSheet: View {
    @ObservedObject var sync: MacCloudSyncManager
    let onDone: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isRegister = false
    @State private var serverURL = MacCloudSyncManager.defaultServerURL
    @State private var account = ""
    @State private var password = ""
    @State private var busy = false
    @State private var errMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Cloudflare 端到端云同步").font(.title3.bold())
            Picker("模式", selection: $isRegister) {
                Text("登录已有账号").tag(false)
                Text("注册新账号").tag(true)
            }
            .pickerStyle(.segmented)
            TextField("同步服务地址", text: $serverURL)
            TextField("用户名或邮箱", text: $account)
            SecureField("主密码（本地 AES-256-GCM 加密）", text: $password)
            if let errMsg { Text(errMsg).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button(isRegister ? "注册并同步" : "登录并同步") {
                    busy = true
                    errMsg = nil
                    Task {
                        defer { busy = false }
                        do {
                            if isRegister {
                                try await sync.register(serverURL: serverURL, email: account, password: password)
                            } else {
                                try await sync.login(serverURL: serverURL, email: account, password: password)
                            }
                            onDone()
                            dismiss()
                        } catch {
                            errMsg = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || account.count < 3 || password.count < 6)
            }
        }
        .padding(22)
        .frame(width: 420)
    }
}

private struct MacAddStorageSheet: View {
    @ObservedObject var store: MacMediaLibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var isWebDAV = false
    @State private var mountPath = "/Quark-New"
    @State private var cookie = ""
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var busy = false
    @State private var errMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加云盘片源").font(.title3.bold())
            Picker("类型", selection: $isWebDAV) {
                Text("夸克网盘").tag(false)
                Text("WebDAV").tag(true)
            }
            .pickerStyle(.segmented)
            TextField("挂载路径（例如 /Quark-4K）", text: $mountPath)
            if !isWebDAV {
                TextField("粘贴夸克网页版 Cookie", text: $cookie)
            } else {
                TextField("WebDAV 地址", text: $url)
                TextField("用户名", text: $user)
                SecureField("密码", text: $pass)
            }
            if let errMsg { Text(errMsg).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("保存并同步") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            if !isWebDAV {
                                try await store.addQuarkStorage(mountPath: mountPath, cookie: cookie)
                            } else {
                                try await store.addWebDAVStorage(mountPath: mountPath, address: url, username: user, password: pass)
                            }
                            dismiss()
                        } catch {
                            errMsg = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || mountPath.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

private struct MacEditCookieSheet: View {
    let storage: MacManagedStorage
    @ObservedObject var store: MacMediaLibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var cookie = ""
    @State private var busy = false
    @State private var errMsg: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("更新夸克 Cookie · \(storage.mountPath)").font(.title3.bold())
            TextField("粘贴新的夸克 Cookie", text: $cookie)
            if let errMsg { Text(errMsg).foregroundStyle(.red).font(.caption) }
            HStack {
                Button("取消") { dismiss() }
                Spacer()
                Button("更新并同步") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do {
                            try await store.updateQuarkCookie(storage, newCookie: cookie)
                            dismiss()
                        } catch {
                            errMsg = error.localizedDescription
                        }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy || cookie.isEmpty)
            }
        }
        .padding(22)
        .frame(width: 440)
    }
}

private struct MacWebConsoleRepresentable: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .nonPersistent()
        if let password = MacBackendController.localAdminPassword(),
           let literal = try? JSONEncoder().encode(password),
           let json = String(data: literal, encoding: .utf8) {
            conf.userContentController.addUserScript(WKUserScript(source: """
            (() => {
              if (location.origin !== 'http://127.0.0.1:5244') return;
              let attempts = 0;
              const timer = setInterval(() => {
                if (++attempts > 100) clearInterval(timer);
                if (location.pathname !== '/@login') return;
                const user = document.querySelector('input[name=username]');
                const password = document.querySelector('input[name=password]');
                if (!user || !password) return;
                clearInterval(timer);
                user.value = 'admin';
                password.value = \(json);
                for (const field of [user, password]) field.dispatchEvent(new Event('input', {bubbles:true}));
                password.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
              }, 150);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let web = WKWebView(frame: .zero, configuration: conf)
        web.load(URLRequest(url: URL(string: "http://127.0.0.1:5244/")!))
        return web
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

private struct MacAdvancedConsoleSheet: View {
    @ObservedObject var store: MacMediaLibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("底层服务控制台（高级）").font(.headline)
                Spacer()
                Button("关闭") {
                    Task {
                        await store.loadStorages()
                        await store.discoverLibraryRoot(forceRefresh: true)
                        await MacCloudSyncManager.shared.syncIfSignedIn()
                    }
                    dismiss()
                }
            }
            .padding(12)
            Divider()
            MacWebConsoleRepresentable()
        }
        .frame(minWidth: 920, minHeight: 620)
    }
}

struct MacLibraryManagementSheet: View {
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager
    @Environment(\.dismiss) private var dismiss

    @State private var pathStack: [String] = ["/"]
    @State private var entries: [MacMediaItem] = []
    @State private var isLoading = false
    @State private var errText: String?

    private var currentPath: String {
        pathStack.last ?? "/"
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("媒体库管理").font(.title3.bold())
                    Text("选中的收藏文件夹会展示在「媒体库」中，并通过 Cloudflare 同步到所有设备")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") {
                    Task { await store.discoverLibraryRoot(forceRefresh: false) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(18)

            Divider()

            Form {
                Section("已加入媒体库的文件夹 (\(sync.libraryFolders.count))") {
                    if sync.libraryFolders.isEmpty {
                        Text("未自定义，当前自动显示默认片源目录")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sync.libraryFolders, id: \.self) { folderPath in
                            HStack {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                                VStack(alignment: .leading, spacing: 2) {
                                    let name = (folderPath as NSString).lastPathComponent
                                    Text(name.isEmpty ? folderPath : name).font(.headline)
                                    Text(folderPath).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("移除", role: .destructive) {
                                    sync.removeLibraryFolder(folderPath)
                                }
                            }
                        }
                    }
                }

                Section("浏览并选择文件夹 · \(currentPath)") {
                    if pathStack.count > 1 {
                        HStack {
                            Button {
                                pathStack.removeLast()
                                Task { await loadCurrent() }
                            } label: {
                                Label("返回上一级", systemImage: "arrow.uturn.backward")
                            }
                            Spacer()
                            let added = sync.isInLibrary(currentPath)
                            Button(added ? "将当前目录移出媒体库" : "将当前目录加入媒体库") {
                                sync.toggleLibraryFolder(currentPath)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if isLoading && entries.isEmpty {
                        ProgressView("正在读取目录…")
                    } else if let errText, entries.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(errText).foregroundStyle(.secondary)
                            Button("重试") { Task { await loadCurrent(force: true) } }
                        }
                    } else if entries.filter(\.isDir).isEmpty {
                        Text("当前目录下没有子文件夹").foregroundStyle(.secondary)
                    } else {
                        ForEach(entries.filter(\.isDir)) { folder in
                            HStack {
                                Button {
                                    pathStack.append(folder.path)
                                    Task { await loadCurrent() }
                                } label: {
                                    HStack {
                                        Image(systemName: "folder.fill").foregroundStyle(Color.accentColor)
                                        Text(folder.name)
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                let added = sync.isInLibrary(folder.path)
                                Button(added ? "已加入" : "加入") {
                                    sync.toggleLibraryFolder(folder.path)
                                }
                                .buttonStyle(.bordered)
                                .tint(added ? .accentColor : .secondary)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 600, height: 540)
        .task {
            await loadCurrent()
        }
    }

    private func loadCurrent(force: Bool = false) async {
        isLoading = true
        errText = nil
        defer { isLoading = false }
        do {
            let loaded = try await store.listDirectory(path: currentPath, forceRefresh: force)
            entries = store.sortItems(loaded)
        } catch {
            errText = error.localizedDescription
        }
    }
}
