import Foundation

struct MediaItem: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let size: Int64
    let isDir: Bool
    let modified: String
    let thumb: String

    var isVideo: Bool { !isDir && OpenListConstants.isVideo(name) }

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
        if !isDir && size > 0 {
            tags.append(formattedSize)
        }
        return Array(tags.prefix(4))
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

struct ManagedStorage: Identifiable, Hashable {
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

struct LibraryFolderSection: Identifiable, Hashable {
    var id: String { folderPath }
    let folderPath: String
    let folderTitle: String
    let items: [MediaItem]
    let error: String?
}

@MainActor
final class MediaLibraryStore: ObservableObject {
    static let shared = MediaLibraryStore()

    @Published var libraryRootPath: String = "/"
    @Published var libraryItems: [MediaItem] = []
    @Published var librarySections: [LibraryFolderSection] = []
    @Published var isUsingCustomLibraryFolders = false
    @Published var isLoadingLibrary = false
    @Published var libraryError: String?

    @Published var storages: [ManagedStorage] = []
    @Published var isLoadingStorages = false

    @Published var isPreparingPlayback = false
    @Published var activePlayback: PlaybackItem?
    @Published var alertMessage: String?

    private var directoryCache: [String: [MediaItem]] = [:]
    private var cachedAdminToken: String?

    private let session: URLSession = OpenListConstants.makeLocalLoopbackSession(
        requestTimeout: 20,
        resourceTimeout: 120
    )

    private init() {}

    // MARK: - Discovery & Directory Listing

    func discoverLibraryRoot(forceRefresh: Bool = false) async {
        isLoadingLibrary = true
        libraryError = nil
        defer { isLoadingLibrary = false }
        do {
            try await OpenListServerManager.shared.ensureRunning()
            let customFolders = CloudSyncManager.shared.libraryFolders
            if !customFolders.isEmpty {
                isUsingCustomLibraryFolders = true
                var sections: [LibraryFolderSection] = []
                var flatItems: [MediaItem] = []
                for folderPath in customFolders {
                    let norm = CloudSyncManager.normalizeLibraryPath(folderPath)
                    let title = (norm as NSString).lastPathComponent
                    let folderTitle = title.isEmpty ? norm : title
                    do {
                        let entries = try await listDirectory(path: norm, forceRefresh: forceRefresh)
                        let sorted = sortMediaItems(entries)
                        sections.append(LibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: sorted, error: nil))
                        flatItems.append(contentsOf: sorted)
                    } catch {
                        sections.append(LibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: [], error: error.localizedDescription))
                    }
                }
                librarySections = sections
                libraryRootPath = customFolders.first ?? "/"
                libraryItems = flatItems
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
            let sorted = sortMediaItems(items)
            libraryItems = sorted
            let last = (chosen as NSString).lastPathComponent
            let title = chosen == "/" ? "默认片源根目录" : (last.isEmpty ? chosen : last)
            librarySections = [LibraryFolderSection(folderPath: chosen, folderTitle: title, items: sorted, error: nil)]
        } catch {
            libraryError = error.localizedDescription
        }
    }

    func listDirectory(path: String, forceRefresh: Bool = false) async throws -> [MediaItem] {
        let normalized = path.isEmpty ? "/" : path
        if !forceRefresh, let cached = directoryCache[normalized] {
            return cached
        }
        var all: [MediaItem] = []
        var page = 1
        let perPage = 200

        struct ListEntry: Decodable {
            let name: String
            let size: Int64
            let is_dir: Bool
            let modified: String?
            let thumb: String?
        }
        struct ListPage: Decodable {
            let content: [ListEntry]?
            let total: Int
        }

        while true {
            let currentPage = page
            let pageData: ListPage = try await withLocalRecovery { token in
                try await post(
                    "fs/list",
                    body: ["path": normalized, "page": currentPage, "per_page": perPage, "refresh": forceRefresh && currentPage == 1],
                    token: token
                )
            }
            for row in pageData.content ?? [] {
                let childPath = (normalized == "/" ? "" : normalized) + "/" + row.name
                all.append(MediaItem(
                    name: row.name,
                    path: childPath,
                    size: row.size,
                    isDir: row.is_dir,
                    modified: row.modified ?? "",
                    thumb: row.thumb ?? ""
                ))
            }
            if page * perPage >= pageData.total { break }
            page += 1
        }
        directoryCache[normalized] = all
        return all
    }

    func sortMediaItems(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir && !b.isDir }
            if a.isVideo != b.isVideo { return a.isVideo && !b.isVideo }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - Search

    func search(query: String) async -> [MediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [MediaItem] = []
        var seenPaths: Set<String> = []
        var queue: [(path: String, depth: Int)] = CloudSyncManager.shared.libraryFolders.map { ($0, 0) }
        if !queue.contains(where: { $0.path == libraryRootPath }) {
            queue.append((libraryRootPath, 0))
        }
        if libraryRootPath != "/" && !queue.contains(where: { $0.path == "/" }) {
            queue.append(("/", 0))
        }
        var visitedDirs = 0
        let maxDirs = 80

        while !queue.isEmpty && visitedDirs < maxDirs && results.count < 80 {
            let (dir, depth) = queue.removeFirst()
            visitedDirs += 1
            guard let items = try? await listDirectory(path: dir, forceRefresh: false) else { continue }
            for item in items {
                let matched = item.name.localizedCaseInsensitiveContains(trimmed) || item.displayTitle.localizedCaseInsensitiveContains(trimmed)
                if matched && !seenPaths.contains(item.path) {
                    seenPaths.insert(item.path)
                    results.append(item)
                }
                if item.isDir && depth < 3 {
                    if matched {
                        queue.insert((item.path, depth + 1), at: 0)
                    } else {
                        queue.append((item.path, depth + 1))
                    }
                }
            }
        }
        return results
    }

    // MARK: - Playback

    func playVideo(at path: String, authorizedURL: URL? = nil) {
        guard !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                try await OpenListServerManager.shared.ensureRunning()
                let password = OpenListServerManager.shared.adminPassword()
                let client = try await OpenListClient.connect(session, password: password)
                let details = try await client.file(at: path)
                let videoURL = authorizedURL ?? client.originalURL(for: path, details: details)
                let subtitleURL = try? await client.subtitle(for: details, at: path)
                let resumePos = CloudSyncManager.shared.savedProgress(for: path)?.position ?? 0
                activePlayback = PlaybackItem(
                    videoPath: path,
                    title: details.name,
                    videoURL: videoURL,
                    subtitleURL: subtitleURL,
                    fileSize: details.size,
                    initialPosition: resumePos
                )
            } catch {
                alertMessage = "无法打开原画视频：\(error.localizedDescription)"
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

    func handleCustomURL(_ url: URL) {
        guard url.scheme == OpenListConstants.playbackScheme,
              url.host == "play",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "file" })?.value,
              let fileURL = URL(string: value),
              OpenListConstants.isLocal(fileURL),
              fileURL.path.hasPrefix("/d/") || fileURL.path.hasPrefix("/p/") else {
            return
        }
        let path = String(fileURL.path.dropFirst(2))
        guard OpenListConstants.isVideo(path) else { return }
        playVideo(at: path, authorizedURL: fileURL)
    }

    // MARK: - Native Cloud Drive Storage Management

    private func withLocalRecovery<T>(_ operation: (String) async throws -> T) async throws -> T {
        try await OpenListServerManager.shared.ensureRunning()
        do {
            let token = try await adminToken()
            return try await operation(token)
        } catch {
            cachedAdminToken = nil
            if await OpenListServerManager.shared.ping() {
                try await OpenListServerManager.shared.ensureRunning()
            } else {
                try await OpenListServerManager.shared.ensureRunning(forceRestart: true)
            }
            let freshToken = try await adminToken()
            return try await operation(freshToken)
        }
    }

    func loadStorages(silentIfCached: Bool = false) async {
        isLoadingStorages = true
        defer { isLoadingStorages = false }
        do {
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
            let page: Page = try await withLocalRecovery { token in
                try await get("admin/storage/list", token: token)
            }
            storages = (page.content ?? []).map {
                ManagedStorage(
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
            if !silentIfCached || storages.isEmpty {
                alertMessage = "读取云盘片源失败：\(error.localizedDescription)"
            }
        }
    }

    func addQuarkStorage(mountPath: String, cookie: String) async throws {
        let normalizedMount = mountPath.hasPrefix("/") ? mountPath : "/\(mountPath)"
        let additionObj: [String: Any] = [
            "cookie": cookie.trimmingCharacters(in: .whitespacesAndNewlines),
            "root_folder_id": "0",
            "order_by": "file_name",
            "order_direction": "asc",
            "use_transcoding_address": false,
            "only_list_video_file": false,
        ]
        let additionData = try JSONSerialization.data(withJSONObject: additionObj)
        let additionStr = String(data: additionData, encoding: .utf8) ?? "{}"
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
        try await withLocalRecovery { token in
            try await postVoid("admin/storage/create", body: body, token: token)
        }
        directoryCache.removeAll()
        await loadStorages()
        await discoverLibraryRoot(forceRefresh: true)
        await CloudSyncManager.shared.syncIfSignedIn()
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
        let additionData = try JSONSerialization.data(withJSONObject: additionObj)
        let additionStr = String(data: additionData, encoding: .utf8) ?? "{}"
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
        try await withLocalRecovery { token in
            try await postVoid("admin/storage/create", body: body, token: token)
        }
        directoryCache.removeAll()
        await loadStorages()
        await discoverLibraryRoot(forceRefresh: true)
        await CloudSyncManager.shared.syncIfSignedIn()
    }

    func updateQuarkCookie(_ storage: ManagedStorage, newCookie: String) async throws {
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
            "disabled": false,
            "web_proxy": storage.webProxy,
            "webdav_policy": storage.webdavPolicy,
        ]
        try await withLocalRecovery { token in
            try await postVoid("admin/storage/update", body: body, token: token)
            if storage.disabled {
                try? await postVoid("admin/storage/enable?id=\(storage.id)", body: [:], token: token)
            }
        }
        directoryCache.removeAll()
        await loadStorages()
        await discoverLibraryRoot(forceRefresh: true)
        await CloudSyncManager.shared.syncIfSignedIn()
    }

    func toggleStorage(_ storage: ManagedStorage) async {
        do {
            let action = storage.disabled ? "enable" : "disable"
            try await withLocalRecovery { token in
                try await postVoid("admin/storage/\(action)?id=\(storage.id)", body: [:], token: token)
            }
            directoryCache.removeAll()
            await loadStorages()
            await discoverLibraryRoot(forceRefresh: true)
            await CloudSyncManager.shared.syncIfSignedIn()
        } catch {
            alertMessage = "切换片源状态失败：\(error.localizedDescription)"
        }
    }

    func deleteStorage(_ storage: ManagedStorage) async {
        do {
            try await withLocalRecovery { token in
                try await postVoid("admin/storage/delete?id=\(storage.id)", body: [:], token: token)
            }
            directoryCache.removeAll()
            await loadStorages()
            await discoverLibraryRoot(forceRefresh: true)
            await CloudSyncManager.shared.syncIfSignedIn()
        } catch {
            alertMessage = "删除片源失败：\(error.localizedDescription)"
        }
    }

    // MARK: - HTTP Helpers

    private func adminToken() async throws -> String {
        if let cachedAdminToken { return cachedAdminToken }
        let password = OpenListServerManager.shared.adminPassword() ?? ""
        struct AuthResp: Decodable { let token: String }
        let auth: AuthResp = try await post("auth/login", body: ["username": "admin", "password": password], token: nil)
        cachedAdminToken = auth.token
        return auth.token
    }

    private func get<Value: Decodable>(_ route: String, token: String) async throws -> Value {
        var req = URLRequest(url: URL(string: "\(OpenListConstants.origin.absoluteString)/api/\(route)")!, timeoutInterval: 20)
        req.httpMethod = "GET"
        req.setValue(token, forHTTPHeaderField: "Authorization")
        let (data, _) = try await session.data(for: req)
        let decoded = try JSONDecoder().decode(OpenListAPIResponse<Value>.self, from: data)
        guard decoded.code == 200, let value = decoded.data else {
            throw OpenListError(decoded.message ?? "请求失败")
        }
        return value
    }

    private func post<Value: Decodable>(_ route: String, body: [String: Any], token: String?) async throws -> Value {
        var req = URLRequest(url: OpenListConstants.origin.appendingPathComponent("api/\(route)"), timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { req.setValue(token, forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        let decoded = try JSONDecoder().decode(OpenListAPIResponse<Value>.self, from: data)
        guard decoded.code == 200, let value = decoded.data else {
            throw OpenListError(decoded.message ?? "请求失败")
        }
        return value
    }

    private func postVoid(_ route: String, body: [String: Any], token: String) async throws {
        var req = URLRequest(url: URL(string: "\(OpenListConstants.origin.absoluteString)/api/\(route)")!, timeoutInterval: 25)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await session.data(for: req)
        struct EmptyResp: Decodable { let code: Int; let message: String? }
        let decoded = try JSONDecoder().decode(EmptyResp.self, from: data)
        guard decoded.code == 200 else {
            throw OpenListError(decoded.message ?? "操作失败")
        }
    }
}
