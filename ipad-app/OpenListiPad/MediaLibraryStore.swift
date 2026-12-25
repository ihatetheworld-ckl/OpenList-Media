import CryptoKit
import Foundation
import UIKit

struct MediaItem: Identifiable, Hashable, Codable {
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

struct LibraryFolderSection: Identifiable, Hashable, Codable {
    var id: String { folderPath }
    let folderPath: String
    let folderTitle: String
    let items: [MediaItem]
    let error: String?
}

struct SearchIndexEntry: Codable, Hashable {
    let path: String
    let name: String
    let isDir: Bool
    let size: Int64
}

private struct LibrarySectionsSnapshot: Codable {
    let rootPath: String
    let usingCustomFolders: Bool
    let sections: [LibraryFolderSection]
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
    private var searchIndex: [String: SearchIndexEntry] = [:]
    private var searchIndexSaveTask: Task<Void, Never>?
    private var indexWarmTask: Task<Void, Never>?
    private var didWarmSearchIndex = false
    private var cachedAdminToken: String?

    private let session: URLSession = OpenListConstants.makeLocalLoopbackSession(
        requestTimeout: 20,
        resourceTimeout: 120
    )

    private var cachesRootURL: URL {
        let base = try! FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("OpenList", isDirectory: true)
    }

    private var libraryCacheURL: URL {
        cachesRootURL.appendingPathComponent("library_sections_cache_v1.json")
    }

    private var searchIndexURL: URL {
        cachesRootURL.appendingPathComponent("search_index_v1.json")
    }

    private init() {
        loadLibrarySectionsCache()
        loadSearchIndex()
    }

    // MARK: - Discovery & Directory Listing

    private static func isCancellationError(_ error: Error) -> Bool {
        if Task.isCancelled || error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }

    func refreshLibraryUserInitiated() async {
        await Task { @MainActor in
            await CloudSyncManager.shared.syncIfSignedIn()
            await self.discoverLibraryRoot(forceRefresh: true)
        }.value
    }

    func discoverLibraryRoot(forceRefresh: Bool = false) async {
        isLoadingLibrary = true
        libraryError = nil
        defer { isLoadingLibrary = false }
        let previousByPath = Dictionary(
            librarySections.map { ($0.folderPath, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        do {
            try await OpenListServerManager.shared.ensureRunning()
            let customFolders = CloudSyncManager.shared.libraryFolders
            if !customFolders.isEmpty {
                isUsingCustomLibraryFolders = true
                var sections: [LibraryFolderSection] = []
                var flatItems: [MediaItem] = []
                var transientError: String?
                for folderPath in customFolders {
                    if Task.isCancelled { return }
                    let norm = CloudSyncManager.normalizeLibraryPath(folderPath)
                    let title = (norm as NSString).lastPathComponent
                    let folderTitle = customFolders.count > 1 ? norm : (title.isEmpty ? norm : title)
                    do {
                        let entries = try await listDirectory(path: norm, forceRefresh: forceRefresh)
                        if Task.isCancelled { return }
                        let sorted = sortMediaItems(entries)
                        if sorted.isEmpty, let prev = previousByPath[norm], !prev.items.isEmpty, forceRefresh {
                            // Avoid blanking out previously loaded items if a refresh returned unexpectedly empty
                            sections.append(prev)
                            flatItems.append(contentsOf: prev.items)
                        } else {
                            sections.append(LibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: sorted, error: nil))
                            flatItems.append(contentsOf: sorted)
                        }
                    } catch {
                        if Self.isCancellationError(error) { return }
                        transientError = error.localizedDescription
                        if let prev = previousByPath[norm], !prev.items.isEmpty {
                            sections.append(LibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: prev.items, error: error.localizedDescription))
                            flatItems.append(contentsOf: prev.items)
                        } else {
                            sections.append(LibraryFolderSection(folderPath: norm, folderTitle: folderTitle, items: [], error: error.localizedDescription))
                        }
                    }
                }
                if Task.isCancelled { return }
                librarySections = sections
                libraryRootPath = customFolders.first ?? "/"
                libraryItems = flatItems
                if flatItems.isEmpty, let transientError {
                    libraryError = transientError
                }
                if !flatItems.isEmpty {
                    saveLibrarySectionsCache()
                }
                return
            }

            isUsingCustomLibraryFolders = false
            let rootEntries = try await listDirectory(path: "/", forceRefresh: forceRefresh)
            if Task.isCancelled { return }
            var chosen = "/"

            if let quark = rootEntries.first(where: { $0.isDir && $0.name == "Quark-Web" }) ?? rootEntries.first(where: { $0.isDir && $0.name == "115-Cloud" }) ?? rootEntries.first(where: { $0.isDir }) {
                chosen = quark.path
                let sub = (try? await listDirectory(path: quark.path, forceRefresh: forceRefresh)) ?? []
                if Task.isCancelled { return }
                if let mediaDir = sub.first(where: {
                    $0.isDir && ($0.name.contains("媒体") || $0.name.contains("电影") || $0.name.contains("影视") || $0.name.lowercased().contains("video"))
                }) {
                    chosen = mediaDir.path
                }
            }

            libraryRootPath = chosen
            let items = try await listDirectory(path: chosen, forceRefresh: forceRefresh)
            if Task.isCancelled { return }
            let sorted = sortMediaItems(items)
            let last = (chosen as NSString).lastPathComponent
            let title = chosen == "/" ? "默认片源根目录" : (last.isEmpty ? chosen : last)
            if sorted.isEmpty, let prev = previousByPath[chosen], !prev.items.isEmpty, forceRefresh {
                libraryItems = prev.items
                librarySections = [prev]
            } else {
                libraryItems = sorted
                librarySections = [LibraryFolderSection(folderPath: chosen, folderTitle: title, items: sorted, error: nil)]
                if !sorted.isEmpty {
                    saveLibrarySectionsCache()
                }
            }
        } catch {
            if Self.isCancellationError(error) { return }
            if librarySections.isEmpty {
                libraryError = error.localizedDescription
            }
        }
    }

    func invalidateCachesForSync() {
        directoryCache.removeAll()
        didWarmSearchIndex = false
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
        ingestIntoSearchIndex(all)
        return all
    }

    func sortMediaItems(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir && !b.isDir }
            if a.isVideo != b.isVideo { return a.isVideo && !b.isVideo }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - Persistent Library Cache & Multi-Tier Search

    private func loadLibrarySectionsCache() {
        guard let data = try? Data(contentsOf: libraryCacheURL),
              let snap = try? JSONDecoder().decode(LibrarySectionsSnapshot.self, from: data),
              !snap.sections.isEmpty else {
            return
        }
        libraryRootPath = snap.rootPath
        isUsingCustomLibraryFolders = snap.usingCustomFolders
        librarySections = snap.sections
        libraryItems = snap.sections.flatMap(\.items)
        ingestIntoSearchIndex(libraryItems)
    }

    private func saveLibrarySectionsCache() {
        let snap = LibrarySectionsSnapshot(
            rootPath: libraryRootPath,
            usingCustomFolders: isUsingCustomLibraryFolders,
            sections: librarySections
        )
        let url = libraryCacheURL
        let dir = cachesRootURL
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func loadSearchIndex() {
        guard let data = try? Data(contentsOf: searchIndexURL),
              let dict = try? JSONDecoder().decode([String: SearchIndexEntry].self, from: data) else {
            return
        }
        searchIndex = dict
    }

    private func ingestIntoSearchIndex(_ items: [MediaItem]) {
        guard !items.isEmpty else { return }
        var changed = false
        for item in items {
            let norm = CloudSyncManager.normalizeLibraryPath(item.path)
            let entry = SearchIndexEntry(path: norm, name: item.name, isDir: item.isDir, size: item.size)
            if searchIndex[norm] != entry {
                searchIndex[norm] = entry
                changed = true
            }
        }
        if changed {
            scheduleSearchIndexSave()
        }
    }

    private func scheduleSearchIndexSave() {
        searchIndexSaveTask?.cancel()
        let snapshot = searchIndex
        let url = searchIndexURL
        let dir = cachesRootURL
        searchIndexSaveTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    func warmSearchIndexIfNeeded() {
        guard !didWarmSearchIndex else { return }
        didWarmSearchIndex = true
        indexWarmTask?.cancel()
        indexWarmTask = Task { [weak self] in
            guard let self else { return }
            var roots = CloudSyncManager.shared.libraryFolders.map(CloudSyncManager.normalizeLibraryPath)
            if roots.isEmpty {
                roots = [self.libraryRootPath]
            }
            var seen = Set(roots)
            var currentLevel = roots
            for _ in 0..<2 {
                guard !Task.isCancelled, !currentLevel.isEmpty else { return }
                let levelTargets = Array(currentLevel.prefix(24))
                var nextLevel: [String] = []
                let chunks = stride(from: 0, to: levelTargets.count, by: 4).map {
                    Array(levelTargets[$0..<min($0 + 4, levelTargets.count)])
                }
                for batch in chunks {
                    guard !Task.isCancelled else { return }
                    let collected = await withTaskGroup(of: [MediaItem].self) { group -> [MediaItem] in
                        for dir in batch {
                            group.addTask { [weak self] in
                                guard let self else { return [] }
                                return (try? await self.listDirectory(path: dir, forceRefresh: false)) ?? []
                            }
                        }
                        var out: [MediaItem] = []
                        for await res in group { out.append(contentsOf: res) }
                        return out
                    }
                    for item in collected where item.isDir {
                        let norm = CloudSyncManager.normalizeLibraryPath(item.path)
                        if !seen.contains(norm) {
                            seen.insert(norm)
                            nextLevel.append(norm)
                        }
                    }
                }
                currentLevel = nextLevel
            }
        }
    }

    private func searchScore(
        queryLower: String,
        item: MediaItem,
        meta: MediaMetadata?
    ) -> Int {
        let nameLower = item.name.lowercased()
        let titleLower = item.displayTitle.lowercased()
        let pathLower = item.path.lowercased()
        let metaTitle = (meta?.title ?? "").lowercased()
        let metaOrig = (meta?.original_title ?? "").lowercased()

        var score = 0
        if metaTitle == queryLower || titleLower == queryLower || nameLower == queryLower {
            score = 1000
        } else if !metaTitle.isEmpty && metaTitle.hasPrefix(queryLower) {
            score = 880
        } else if titleLower.hasPrefix(queryLower) || nameLower.hasPrefix(queryLower) {
            score = 820
        } else if !metaTitle.isEmpty && metaTitle.contains(queryLower) {
            score = 720
        } else if !metaOrig.isEmpty && metaOrig.contains(queryLower) {
            score = 660
        } else if titleLower.contains(queryLower) || nameLower.contains(queryLower) {
            score = 600
        } else if let cast = meta?.cast, cast.contains(where: { $0.name.lowercased().contains(queryLower) }) {
            score = 500
        } else if let director = meta?.director?.lowercased(), director.contains(queryLower) {
            score = 460
        } else if let year = meta?.year?.lowercased(), year.contains(queryLower) {
            score = 420
        } else if let overview = meta?.overview?.lowercased(), overview.contains(queryLower) {
            score = 360
        } else if pathLower.contains(queryLower) {
            score = 220
        }

        if score > 0 {
            if item.isDir { score += 40 }
            if item.isVideo { score += 25 }
            if meta?.matched == true { score += 30 }
        }
        return score
    }

    func instantLocalSearch(query: String) -> [MediaItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let queryLower = trimmed.lowercased()
        let metaMap = MediaMetadataStore.shared.itemsByPath

        var scored: [(score: Int, item: MediaItem)] = []
        var seen: Set<String> = []

        for (normPath, entry) in searchIndex {
            let item = MediaItem(
                name: entry.name,
                path: normPath,
                size: entry.size,
                isDir: entry.isDir,
                modified: "",
                thumb: ""
            )
            let meta = metaMap[normPath]
            let s = searchScore(queryLower: queryLower, item: item, meta: meta)
            if s > 0 && seen.insert(normPath).inserted {
                scored.append((s, item))
            }
        }

        // Also match items present only in TMDB metadata cache
        for (normPath, meta) in metaMap where !seen.contains(normPath) {
            let name = (normPath as NSString).lastPathComponent
            let item = MediaItem(
                name: name.isEmpty ? normPath : name,
                path: normPath,
                size: 0,
                isDir: true,
                modified: "",
                thumb: ""
            )
            let s = searchScore(queryLower: queryLower, item: item, meta: meta)
            if s > 0 && seen.insert(normPath).inserted {
                scored.append((s, item))
            }
        }

        scored.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            return a.item.displayTitle.localizedStandardCompare(b.item.displayTitle) == .orderedAscending
        }
        return Array(scored.prefix(100).map(\.item))
    }

    func streamRemoteSearch(
        query: String,
        onBatch: @MainActor @escaping ([MediaItem]) -> Void
    ) async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !Task.isCancelled else { return }
        let queryLower = trimmed.lowercased()
        let metaMap = MediaMetadataStore.shared.itemsByPath

        var collectedByPath: [String: (score: Int, item: MediaItem)] = [:]
        func mergeAndEmit(_ items: [MediaItem]) {
            var updated = false
            for item in items {
                let norm = CloudSyncManager.normalizeLibraryPath(item.path)
                let meta = metaMap[norm]
                let s = max(searchScore(queryLower: queryLower, item: item, meta: meta), 180)
                if let existing = collectedByPath[norm] {
                    if s > existing.score {
                        collectedByPath[norm] = (s, item)
                        updated = true
                    }
                } else {
                    collectedByPath[norm] = (s, item)
                    updated = true
                }
            }
            if updated {
                let sorted = collectedByPath.values
                    .sorted {
                        if $0.score != $1.score { return $0.score > $1.score }
                        return $0.item.displayTitle.localizedStandardCompare($1.item.displayTitle) == .orderedAscending
                    }
                    .prefix(120)
                    .map(\.item)
                onBatch(Array(sorted))
            }
        }

        // Seed with instant local hits
        mergeAndEmit(instantLocalSearch(query: trimmed))

        // Tier 2a: Try native OpenList /api/fs/search (fast when server index is enabled)
        if let password = OpenListServerManager.shared.adminPassword(),
           let client = try? await OpenListClient.connect(session, password: password),
           !Task.isCancelled {
            if let serverHits = try? await client.searchFiles(keywords: trimmed, parent: "/", page: 1, perPage: 60),
               !serverHits.isEmpty,
               !Task.isCancelled {
                ingestIntoSearchIndex(serverHits)
                mergeAndEmit(serverHits)
            }
        }

        guard !Task.isCancelled else { return }

        // Tier 2b: Bounded concurrent BFS (6 workers, max 40 dirs prioritized from library roots)
        var queue: [(path: String, depth: Int)] = CloudSyncManager.shared.libraryFolders.map {
            (CloudSyncManager.normalizeLibraryPath($0), 0)
        }
        let normRoot = CloudSyncManager.normalizeLibraryPath(libraryRootPath)
        if !queue.contains(where: { $0.path == normRoot }) {
            queue.append((normRoot, 0))
        }
        if normRoot != "/" && !queue.contains(where: { $0.path == "/" }) {
            queue.append(("/", 0))
        }

        var visitedDirs: Set<String> = []
        let maxDirs = 40
        let concurrency = 6

        while !queue.isEmpty && visitedDirs.count < maxDirs && !Task.isCancelled {
            var batch: [(path: String, depth: Int)] = []
            while batch.count < concurrency && !queue.isEmpty && (visitedDirs.count + batch.count) < maxDirs {
                let candidate = queue.removeFirst()
                if visitedDirs.insert(candidate.path).inserted {
                    batch.append(candidate)
                }
            }
            guard !batch.isEmpty else { break }

            let responses = await withTaskGroup(of: (Int, [MediaItem]).self) { group -> [(Int, [MediaItem])] in
                for node in batch {
                    group.addTask { [weak self] in
                        guard let self, !Task.isCancelled else { return (node.depth, []) }
                        let items = (try? await self.listDirectory(path: node.path, forceRefresh: false)) ?? []
                        return (node.depth, items)
                    }
                }
                var out: [(Int, [MediaItem])] = []
                for await pair in group { out.append(pair) }
                return out
            }

            guard !Task.isCancelled else { return }
            var matchedNow: [MediaItem] = []
            for (depth, items) in responses {
                for item in items {
                    let norm = CloudSyncManager.normalizeLibraryPath(item.path)
                    let s = searchScore(queryLower: queryLower, item: item, meta: metaMap[norm])
                    if s > 0 {
                        matchedNow.append(item)
                    }
                    if item.isDir && depth < 3 && !visitedDirs.contains(norm) {
                        if s > 0 {
                            queue.insert((norm, depth + 1), at: 0)
                        } else {
                            queue.append((norm, depth + 1))
                        }
                    }
                }
            }
            if !matchedNow.isEmpty {
                mergeAndEmit(matchedNow)
            }
        }
    }

    func search(query: String) async -> [MediaItem] {
        var latest: [MediaItem] = []
        await streamRemoteSearch(query: query) { batch in
            latest = batch
        }
        return latest
    }

    // MARK: - Playback

    func resolvePlaybackItem(at path: String, authorizedURL: URL? = nil) async throws -> PlaybackItem {
        try await OpenListServerManager.shared.ensureRunning()
        let password = OpenListServerManager.shared.adminPassword()
        let client = try await OpenListClient.connect(session, password: password)
        let details = try await client.file(at: path)
        let videoURL = authorizedURL ?? client.originalURL(for: path, details: details)
        let subtitles = (try? await client.allSubtitles(for: details, at: path)) ?? []
        let resumePos = CloudSyncManager.shared.savedProgress(for: path)?.position ?? 0
        return PlaybackItem(
            videoPath: path,
            title: details.name,
            videoURL: videoURL,
            subtitleURL: subtitles.first?.localURL,
            subtitles: subtitles,
            fileSize: details.size,
            initialPosition: resumePos
        )
    }

    func resolveDirectoryPrimaryPlaybackItem(at dirPath: String) async throws -> PlaybackItem {
        let entries = try await listDirectory(path: dirPath, forceRefresh: false)
        guard let biggest = entries.filter(\.isVideo).max(by: { $0.size < $1.size }) else {
            throw OpenListError("该目录下暂未找到可播放视频文件。")
        }
        return try await resolvePlaybackItem(at: biggest.path)
    }

    func playVideo(at path: String, authorizedURL: URL? = nil) {
        guard !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                activePlayback = try await resolvePlaybackItem(at: path, authorizedURL: authorizedURL)
            } catch {
                alertMessage = "无法打开原画视频：\(error.localizedDescription)"
            }
        }
    }

    func playDirectoryPrimaryVideo(at dirPath: String) {
        guard !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                activePlayback = try await resolveDirectoryPrimaryPlaybackItem(at: dirPath)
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
        try Task.checkCancellation()
        try await OpenListServerManager.shared.ensureRunning()
        do {
            let token = try await adminToken()
            return try await operation(token)
        } catch {
            if Self.isCancellationError(error) {
                throw error
            }
            cachedAdminToken = nil
            try Task.checkCancellation()
            if await OpenListServerManager.shared.ping() {
                try await OpenListServerManager.shared.ensureRunning()
            } else {
                try Task.checkCancellation()
                try await OpenListServerManager.shared.ensureRunning(forceRestart: true)
            }
            try Task.checkCancellation()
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

    func add115Storage(mountPath: String, cookie: String, source: String = "tv") async throws {
        let rawMount = mountPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedMount = rawMount.isEmpty ? "/115-Cloud" : (rawMount.hasPrefix("/") ? rawMount : "/\(rawMount)")
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "tv" : source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let additionObj: [String: Any] = [
            "cookie": cookie.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ";")),
            "qrcode_token": "",
            "qrcode_source": cleanSource,
            "page_size": 1000,
            "limit_rate": 2,
            "root_folder_id": "0",
        ]
        let additionData = try JSONSerialization.data(withJSONObject: additionObj)
        let additionStr = String(data: additionData, encoding: .utf8) ?? "{}"
        let body: [String: Any] = [
            "mount_path": normalizedMount,
            "order": storages.count,
            "driver": "115 Cloud",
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

    func update115Cookie(_ storage: ManagedStorage, newCookie: String, source: String? = nil) async throws {
        var additionDict: [String: Any] = [:]
        if let raw = storage.addition.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] {
            additionDict = parsed
        }
        additionDict["cookie"] = newCookie.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ";"))
        additionDict["qrcode_token"] = ""
        if let source, !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            additionDict["qrcode_source"] = source.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        } else if additionDict["qrcode_source"] == nil {
            additionDict["qrcode_source"] = "tv"
        }
        if additionDict["page_size"] == nil { additionDict["page_size"] = 1000 }
        if additionDict["limit_rate"] == nil { additionDict["limit_rate"] = 2 }
        if additionDict["root_folder_id"] == nil { additionDict["root_folder_id"] = "0" }
        let additionStr = String(data: try JSONSerialization.data(withJSONObject: additionDict), encoding: .utf8) ?? storage.addition
        let body: [String: Any] = [
            "id": storage.id,
            "mount_path": storage.mountPath,
            "order": storage.order,
            "driver": storage.driver,
            "cache_expiration": 30,
            "addition": additionStr,
            "remark": storage.remark,
            "disabled": false,
            "web_proxy": true,
            "webdav_policy": "native_proxy",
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

// MARK: - Media Metadata & Poster Wall Support

struct MediaCastMember: Codable, Hashable, Identifiable {
    let id: Int
    let name: String
    let character: String
    let profile_path: String
}

struct MediaMetadata: Codable, Hashable {
    let matched: Bool
    let tmdb_id: Int?
    let media_type: String?
    let title: String?
    let original_title: String?
    let year: String?
    let rating: Double?
    let runtime: Int?
    let tagline: String?
    let overview: String?
    let genres: [String]?
    let poster_path: String?
    let backdrop_path: String?
    let director: String?
    let cast: [MediaCastMember]?
    let seasons_count: Int?
    let episodes_count: Int?
    let is_collection: Bool?
    let is_tmdb_collection: Bool?
    let is_group_folder: Bool?

    var displayRating: String? {
        guard let r = rating, r > 0 else { return nil }
        return String(format: "%.1f", r)
    }

    var displayRuntime: String? {
        if let rt = runtime, rt > 0 {
            let h = rt / 60
            let m = rt % 60
            return h > 0 ? "\(h)小时\(m)分钟" : "\(m)分钟"
        }
        if media_type == "tv", let s = seasons_count, s > 0 {
            if let e = episodes_count, e > 0 {
                return "\(s)季 · \(e)集"
            }
            return "\(s)季"
        }
        return nil
    }
}

struct MediaSearchCandidate: Codable, Hashable, Identifiable {
    var id: String { "\(media_type)-\(tmdb_id)" }
    let tmdb_id: Int
    let media_type: String
    let title: String
    let original_title: String
    let year: String
    let rating: Double?
    let overview: String
    let poster_path: String
    let backdrop_path: String
}

final class PosterImageCache {
    static let shared = PosterImageCache()

    private let memory = NSCache<NSString, UIImage>()
    private let fm = FileManager.default
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }()

    private var diskDir: URL {
        let base = try! fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("OpenListPosters", isDirectory: true)
    }

    private init() {
        memory.countLimit = 260
        try? fm.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    private func diskFileURL(for relativePath: String) -> URL {
        let digest = SHA256.hash(data: Data(relativePath.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent("\(name).img")
    }

    func load(relativePath: String, baseURL: String) async -> UIImage? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed as NSString
        if let hit = memory.object(forKey: key) {
            return hit
        }
        let diskURL = diskFileURL(for: trimmed)
        if let data = try? Data(contentsOf: diskURL), let img = UIImage(data: data) {
            memory.setObject(img, forKey: key)
            return img
        }
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = trimmed.hasPrefix("http") ? trimmed : "\(cleanBase)\(trimmed.hasPrefix("/") ? "" : "/")\(trimmed)"
        guard let url = URL(string: urlStr) else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, let img = UIImage(data: data) else {
                return nil
            }
            memory.setObject(img, forKey: key)
            try? data.write(to: diskURL, options: .atomic)
            return img
        } catch {
            return nil
        }
    }
}

struct ScrapeParentContext {
    let name: String
    let collectionId: Int?
    let mediaType: String
}

enum MediaClassifier {
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "flac", "wav", "aac", "ogg", "wma", "opus"]

    static func isAudioFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return audioExtensions.contains(ext)
    }

    static func isDisplayableMedia(_ item: MediaItem, allowAudio: Bool = false) -> Bool {
        if item.isDir || item.isVideo { return true }
        return allowAudio && isAudioFile(item.name)
    }

    static func isEpisodeFile(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"^\d{1,3}(?:\.\d+)?[.\s_-]"#,
            #"(?i)^\d{1,3}\.(?:mp4|mkv|ts|avi|mov|flv|webm|m2ts)$"#,
            #"^第\s*\d+(?:\.\d+)?\s*[集话]"#,
            #"(?i)^(?:EP?|S\d+E)\d+"#
        ]
        return patterns.contains { trimmed.range(of: $0, options: .regularExpression) != nil }
    }

    static func episodeSortNumber(_ name: String) -> Double? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let patterns = [
            #"^第\s*(\d+(?:\.\d+)?)\s*[集话]"#,
            #"(?i)^S\d+E(\d+(?:\.\d+)?)"#,
            #"(?i)^EP?(\d+(?:\.\d+)?)"#,
            #"^(\d{1,3}(?:\.\d+)?)(?:[.\s_-]|$)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               m.numberOfRanges > 1,
               let range = Range(m.range(at: 1), in: trimmed),
               let num = Double(trimmed[range]) {
                return num
            }
        }
        return nil
    }

    static func sortEpisodes(_ items: [MediaItem]) -> [MediaItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir && !b.isDir }
            switch (episodeSortNumber(a.name), episodeSortNumber(b.name)) {
            case let (na?, nb?) where na != nb:
                return na < nb
            case (_?, nil):
                return true
            case (nil, _?):
                return false
            default:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
    }

    static func isCollectionGroupFolderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let exactPattern = #"(?i)^(?:4k|2160p|1080p|720p|remux|blu-?ray|web-?dl|dvd(?:[-_\s]*remux)?|蓝光(?:[-_\s]*remux|原盘)?|国语\d*p?|粤语\d*p?|中字|前两部|前三部)$"#
        if trimmed.range(of: exactPattern, options: .regularExpression) != nil { return true }
        return trimmed.range(of: #"[（(](?:真人|动漫|动画|剧场版|TV版|电影版)[)）]\s*$"#, options: .regularExpression) != nil
    }

    static func collectionGroupLabel(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let regex = try? NSRegularExpression(pattern: #"[（(](真人|动漫|动画|剧场版|TV版|电影版)[)）]\s*$"#),
           let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           m.numberOfRanges > 1,
           let r = Range(m.range(at: 1), in: trimmed) {
            return String(trimmed[r])
        }
        return trimmed
    }

    static func isQualityVersionFolderName(_ name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(
            of: #"(?i)(?:^|[\s（(\[【._-])(?:4k|2160p|1080p|720p|480p|hdr|dv|remux|蓝光|高码|完整\d+集|1080p版|4k版|有声剧|番外|特别篇)(?:$|[\s）)\]】._-]|版)"#,
            options: .regularExpression
        ) != nil
    }

    static func qualityVersionLabel(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        if trimmed.contains("有声剧") { return "有声剧" }
        var tags: [String] = []
        if upper.contains("4K") || upper.contains("2160P") { tags.append("4K") }
        else if upper.contains("1080P") { tags.append("1080P") }
        else if upper.contains("720P") { tags.append("720P") }
        if upper.contains("REMUX") { tags.append("REMUX") }
        if let regex = try? NSRegularExpression(pattern: #"完整\s*\d+\s*集"#),
           let m = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r = Range(m.range, in: trimmed) {
            tags.append(String(trimmed[r]))
        }
        return tags.isEmpty ? trimmed : tags.joined(separator: " ")
    }

    static func qualityVersionPriority(_ name: String) -> Int {
        let upper = name.uppercased()
        if name.contains("有声剧") || name.contains("花絮") { return 90 }
        if upper.contains("4K") || upper.contains("2160P") { return 10 }
        if name.contains("完整") && upper.contains("1080P") { return 20 }
        if upper.contains("1080P") { return 30 }
        if upper.contains("720P") { return 40 }
        return 50
    }
}

@MainActor
final class MediaMetadataStore: ObservableObject {
    static let shared = MediaMetadataStore()

    @Published private(set) var itemsByPath: [String: MediaMetadata] = [:]
    @Published private(set) var isScraping = false

    private let fm = FileManager.default
    private var inFlightPaths: Set<String> = []
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 45
        return URLSession(configuration: cfg)
    }()

    private var cacheFileURL: URL {
        let base = try! fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("OpenList", isDirectory: true).appendingPathComponent("media_meta_cache_v4.json")
    }

    private init() {
        loadCache()
    }

    func metadata(for path: String) -> MediaMetadata? {
        itemsByPath[CloudSyncManager.normalizeLibraryPath(path)]
    }

    func scrapeItems(
        _ items: [MediaItem],
        store: MediaLibraryStore,
        force: Bool = false,
        parentContext: ScrapeParentContext? = nil
    ) async {
        let sync = CloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return }

        let targets = items.filter { item in
            let norm = CloudSyncManager.normalizeLibraryPath(item.path)
            guard item.isDir || item.isVideo else { return false }
            if parentContext?.mediaType == "tv" {
                if !item.isDir || MediaClassifier.isQualityVersionFolderName(item.name) {
                    return false
                }
            }
            if !item.isDir && MediaClassifier.isEpisodeFile(item.name) {
                return false
            }
            guard !inFlightPaths.contains(norm) else { return false }
            if force { return true }
            if let existing = itemsByPath[norm] {
                if let ov = sync.mediaOverrides[norm], existing.tmdb_id != ov.tmdb_id {
                    return true
                }
                return false
            }
            return true
        }
        guard !targets.isEmpty else { return }

        isScraping = true
        defer { isScraping = false }

        let chunks = stride(from: 0, to: targets.count, by: 4).map {
            Array(targets[$0..<min($0 + 4, targets.count)])
        }
        for batch in chunks {
            await withTaskGroup(of: Void.self) { group in
                for item in batch {
                    let norm = CloudSyncManager.normalizeLibraryPath(item.path)
                    inFlightPaths.insert(norm)
                    group.addTask { [weak self] in
                        await self?.scrapeSingle(
                            item: item,
                            normalizedPath: norm,
                            store: store,
                            force: force,
                            parentContext: parentContext
                        )
                    }
                }
            }
        }
        saveCache()
    }

    private func scrapeSingle(
        item: MediaItem,
        normalizedPath: String,
        store: MediaLibraryStore,
        force: Bool,
        parentContext: ScrapeParentContext?
    ) async {
        defer { inFlightPaths.remove(normalizedPath) }
        let sync = CloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return }

        var childrenNames: [String] = []
        if item.isDir {
            if let children = try? await store.listDirectory(path: item.path, forceRefresh: false) {
                childrenNames = children.prefix(8).map(\.name)
                let dirs = children.filter(\.isDir)
                if children.count <= 2 && dirs.count == 1, let onlySub = dirs.first {
                    if let grand = try? await store.listDirectory(path: onlySub.path, forceRefresh: false) {
                        childrenNames.append(contentsOf: grand.prefix(4).map(\.name))
                    }
                }
            }
        }

        var body: [String: Any] = [
            "name": item.name,
            "is_dir": item.isDir,
            "children": childrenNames,
            "force": force,
        ]
        if let parentContext {
            body["parent_name"] = parentContext.name
            body["parent_type"] = parentContext.mediaType
            if let cid = parentContext.collectionId, cid > 0 {
                body["parent_collection_id"] = cid
            }
        }
        if let ov = sync.mediaOverrides[normalizedPath] {
            body["override"] = [
                "media_type": ov.media_type,
                "tmdb_id": ov.tmdb_id,
            ]
        }

        do {
            let meta: MediaMetadata = try await workerJSON(method: "POST", path: "/v1/meta/scrape", body: body)
            itemsByPath[normalizedPath] = meta
        } catch {}
    }

    func rematch(path: String, mediaType: String, tmdbId: Int) async throws {
        let norm = CloudSyncManager.normalizeLibraryPath(path)
        CloudSyncManager.shared.setMediaOverride(path: norm, mediaType: mediaType, tmdbId: tmdbId)
        let meta: MediaMetadata = try await workerJSON(
            method: "GET",
            path: "/v1/meta/detail?type=\(mediaType)&id=\(tmdbId)",
            body: nil
        )
        itemsByPath[norm] = meta
        saveCache()
    }

    func searchCandidates(query: String) async throws -> [MediaSearchCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return []
        }
        struct Resp: Decodable { let results: [MediaSearchCandidate] }
        let resp: Resp = try await workerJSON(method: "GET", path: "/v1/meta/search?q=\(encoded)", body: nil)
        return resp.results
    }

    private func workerJSON<T: Decodable>(method: String, path: String, body: [String: Any]?) async throws -> T {
        let sync = CloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else {
            throw OpenListError("请先登录云同步账号")
        }
        let cleanBase = sync.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)\(path)") else {
            throw OpenListError("无效请求地址")
        }
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.httpMethod = method
        req.setValue("Bearer \(sync.bearerToken)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw OpenListError("刮削请求失败（HTTP \(status)）")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func loadCache() {
        guard let data = try? Data(contentsOf: cacheFileURL),
              let dict = try? JSONDecoder().decode([String: MediaMetadata].self, from: data) else {
            return
        }
        itemsByPath = dict
    }

    private func saveCache() {
        let dir = cacheFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(itemsByPath) {
            try? data.write(to: cacheFileURL, options: .atomic)
        }
    }
}
