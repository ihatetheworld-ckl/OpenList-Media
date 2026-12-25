import AppKit
import CryptoKit
import Foundation
import SwiftUI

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

// MARK: - Disk & Memory Poster Image Cache

final class MacPosterImageCache {
    static let shared = MacPosterImageCache()

    private let memory = NSCache<NSString, NSImage>()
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
        memory.countLimit = 300
        try? fm.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    private func diskFileURL(for relativePath: String) -> URL {
        let digest = SHA256.hash(data: Data(relativePath.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return diskDir.appendingPathComponent("\(name).img")
    }

    func loadData(relativePath: String, baseURL: String) async -> (Data, String)? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let diskURL = diskFileURL(for: trimmed)
        if let data = try? Data(contentsOf: diskURL), !data.isEmpty {
            return (data, "image/jpeg")
        }
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = trimmed.hasPrefix("http") ? trimmed : "\(cleanBase)\(trimmed.hasPrefix("/") ? "" : "/")\(trimmed)"
        guard let url = URL(string: urlStr) else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else {
                return nil
            }
            try? data.write(to: diskURL, options: .atomic)
            let ct = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "image/jpeg"
            return (data, ct)
        } catch {
            return nil
        }
    }

    func load(relativePath: String, baseURL: String) async -> NSImage? {
        let trimmed = relativePath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let key = trimmed as NSString
        if let hit = memory.object(forKey: key) {
            return hit
        }
        let diskURL = diskFileURL(for: trimmed)
        if let data = try? Data(contentsOf: diskURL), let img = NSImage(data: data) {
            memory.setObject(img, forKey: key)
            return img
        }
        let cleanBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let urlStr = trimmed.hasPrefix("http") ? trimmed : "\(cleanBase)\(trimmed.hasPrefix("/") ? "" : "/")\(trimmed)"
        guard let url = URL(string: urlStr) else { return nil }
        do {
            let (data, resp) = try await session.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, let img = NSImage(data: data) else {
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

struct MacRemoteImage<Placeholder: View>: View {
    let relativePath: String?
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @ObservedObject private var sync = MacCloudSyncManager.shared
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: "\(sync.serverURL)|\(relativePath ?? "")") {
            guard let path = relativePath, !path.isEmpty else {
                image = nil
                return
            }
            image = await MacPosterImageCache.shared.load(relativePath: path, baseURL: sync.serverURL)
        }
    }
}

// MARK: - Media Classification & Natural Episode Sorting

struct ScrapeParentContext {
    let name: String
    let collectionId: Int?
    let mediaType: String
}

enum MacMediaClassifier {
    private static let audioExtensions: Set<String> = ["mp3", "m4a", "flac", "wav", "aac", "ogg", "wma", "opus"]

    static func isAudioFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return audioExtensions.contains(ext)
    }

    static func isDisplayableMedia(_ item: MacMediaItem, allowAudio: Bool = false) -> Bool {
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

    static func sortEpisodes(_ items: [MacMediaItem]) -> [MacMediaItem] {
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

// MARK: - Metadata Store

@MainActor
final class MacMediaMetadataStore: ObservableObject {
    static let shared = MacMediaMetadataStore()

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
        itemsByPath[MacCloudSyncManager.normalizeLibraryPath(path)]
    }

    func scrapeItems(
        _ items: [MacMediaItem],
        store: MacMediaLibraryStore,
        force: Bool = false,
        parentContext: ScrapeParentContext? = nil
    ) async {
        let sync = MacCloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return }

        let targets = items.filter { item in
            let norm = MacCloudSyncManager.normalizeLibraryPath(item.path)
            guard item.isDir || item.isVideo else { return false }
            if parentContext?.mediaType == "tv" {
                if !item.isDir || MacMediaClassifier.isQualityVersionFolderName(item.name) {
                    return false
                }
            }
            if !item.isDir && MacMediaClassifier.isEpisodeFile(item.name) {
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
                    let norm = MacCloudSyncManager.normalizeLibraryPath(item.path)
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
        item: MacMediaItem,
        normalizedPath: String,
        store: MacMediaLibraryStore,
        force: Bool,
        parentContext: ScrapeParentContext?
    ) async {
        defer { inFlightPaths.remove(normalizedPath) }
        let sync = MacCloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return }

        var childrenNames: [String] = []
        if item.isDir {
            if let children = try? await store.listDirectory(path: item.path, forceRefresh: false) {
                childrenNames = children.prefix(8).map(\.name)
                let dirs = children.filter(\.isDir)
                if children.count <= 2, dirs.count == 1, let onlySub = dirs.first,
                   let grand = try? await store.listDirectory(path: onlySub.path, forceRefresh: false) {
                    childrenNames.append(contentsOf: grand.prefix(4).map(\.name))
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
        let norm = MacCloudSyncManager.normalizeLibraryPath(path)
        MacCloudSyncManager.shared.setMediaOverride(path: norm, mediaType: mediaType, tmdbId: tmdbId)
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

    func scrapeForBridge(
        path: String,
        name: String,
        isDir: Bool,
        children: [String],
        force: Bool,
        parentName: String?,
        parentType: String?,
        parentCollectionId: Int?
    ) async -> MediaMetadata? {
        let norm = MacCloudSyncManager.normalizeLibraryPath(path)
        if !force, let cached = itemsByPath[norm] {
            return cached
        }
        let sync = MacCloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return nil }

        var body: [String: Any] = [
            "name": name,
            "is_dir": isDir,
            "children": Array(children.prefix(8)),
            "force": force,
        ]
        if let parentName, !parentName.isEmpty { body["parent_name"] = parentName }
        if let parentType, !parentType.isEmpty { body["parent_type"] = parentType }
        if let cid = parentCollectionId, cid > 0 { body["parent_collection_id"] = cid }
        if let ov = sync.mediaOverrides[norm] {
            body["override"] = ["media_type": ov.media_type, "tmdb_id": ov.tmdb_id]
        }
        do {
            let meta: MediaMetadata = try await workerJSON(method: "POST", path: "/v1/meta/scrape", body: body)
            itemsByPath[norm] = meta
            saveCache()
            return meta
        } catch {
            return nil
        }
    }

    private func workerJSON<T: Decodable>(method: String, path: String, body: [String: Any]?) async throws -> T {
        let sync = MacCloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else {
            throw NSError(domain: "MediaMeta", code: 401, userInfo: [NSLocalizedDescriptionKey: "请先登录云同步账号"])
        }
        let cleanBase = sync.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(cleanBase)\(path)") else {
            throw NSError(domain: "MediaMeta", code: 400, userInfo: [NSLocalizedDescriptionKey: "无效请求地址"])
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
            throw NSError(domain: "MediaMeta", code: status, userInfo: [NSLocalizedDescriptionKey: "刮削请求失败（HTTP \(status)）"])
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

// MARK: - Destinations & Detail View

struct MacDetailDestination: Hashable {
    let item: MacMediaItem
}

struct MacCollectionGroupTab: Identifiable, Hashable {
    let id: String
    let label: String
    let items: [MacMediaItem]
}

struct MacMediaDetailView: View {
    let item: MacMediaItem
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager
    @ObservedObject private var metaStore = MacMediaMetadataStore.shared

    @State private var childItems: [MacMediaItem] = []
    @State private var collectionGroups: [MacCollectionGroupTab] = []
    @State private var selectedGroupId: String = "__all__"
    @State private var versionDirs: [MacMediaItem] = []
    @State private var selectedVersionPath: String? = nil
    @State private var versionItemsByPath: [String: [MacMediaItem]] = [:]
    @State private var isLoadingVersionItems = false
    @State private var isLoadingChildren = false
    @State private var showRematchSheet = false

    private var meta: MediaMetadata? {
        metaStore.metadata(for: item.path)
    }

    private var isCollectionItem: Bool {
        meta?.is_collection == true || meta?.media_type == "collection"
    }

    private var activeVersionItems: [MacMediaItem] {
        guard let vPath = selectedVersionPath else { return [] }
        return versionItemsByPath[vPath] ?? []
    }

    private var playableVideos: [MacMediaItem] {
        if item.isVideo { return [item] }
        if !versionDirs.isEmpty {
            let fromSelected = activeVersionItems.filter(\.isVideo)
            if !fromSelected.isEmpty { return fromSelected }
            return versionDirs.compactMap { versionItemsByPath[$0.path] }.flatMap { $0 }.filter(\.isVideo)
        }
        return childItems.filter(\.isVideo)
    }

    private var primaryPlayable: MacMediaItem? {
        if item.isVideo { return item }
        let videos = playableVideos
        guard !videos.isEmpty else { return nil }
        if meta?.media_type == "tv" || videos.count >= 3 || !versionDirs.isEmpty {
            if let inProgress = videos.compactMap({ v -> (MacMediaItem, Int)? in
                guard let s = sync.savedProgress(for: v.path),
                      s.position >= 3,
                      (s.duration <= 0 || s.position < s.duration - 30) else { return nil }
                return (v, s.updated_at)
            }).max(by: { $0.1 < $1.1 })?.0 {
                return inProgress
            }
            return MacMediaClassifier.sortEpisodes(videos).first ?? videos.first
        }
        return videos.sorted { $0.size > $1.size }.first
    }

    private var savedResumeEntry: PlaybackProgressEntry? {
        guard let primary = primaryPlayable,
              let saved = sync.savedProgress(for: primary.path),
              saved.position >= 3,
              (saved.duration <= 0 || saved.position < saved.duration - 30) else {
            return nil
        }
        return saved
    }

    private var displayedCollectionItems: [MacMediaItem] {
        if collectionGroups.isEmpty {
            return childItems
        }
        if selectedGroupId == "__all__" {
            return collectionGroups.flatMap(\.items)
        }
        return collectionGroups.first(where: { $0.id == selectedGroupId })?.items ?? childItems
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroHeader

                VStack(alignment: .leading, spacing: 22) {
                    actionButtonsRow

                    if let overview = meta?.overview, !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("剧情简介")
                                .font(.title3.bold())
                            Text(overview)
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }

                    if let cast = meta?.cast, !cast.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("演职员表")
                                .font(.title3.bold())
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(cast) { person in
                                        VStack(alignment: .leading, spacing: 6) {
                                            MacRemoteImage(relativePath: person.profile_path, contentMode: .fill) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                        .fill(.quaternary.opacity(0.6))
                                                    Image(systemName: "person.fill")
                                                        .font(.title2)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .frame(width: 88, height: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                            Text(person.name)
                                                .font(.caption.weight(.semibold))
                                                .lineLimit(1)
                                            if !person.character.isEmpty {
                                                Text(person.character)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .frame(width: 88, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }

                    if item.isDir {
                        directoryContentsSection
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 32)
            }
        }
        .navigationTitle(meta?.matched == true ? (meta?.title ?? item.displayTitle) : item.displayTitle)
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    showRematchSheet = true
                } label: {
                    Label("修正匹配", systemImage: "wand.and.stars")
                }
                if item.isDir {
                    Button {
                        sync.toggleLibraryFolder(item.path)
                    } label: {
                        Label(
                            sync.isInLibrary(item.path) ? "已加入媒体库" : "加入媒体库",
                            systemImage: sync.isInLibrary(item.path) ? "star.fill" : "star"
                        )
                    }
                }
            }
        }
        .sheet(isPresented: $showRematchSheet) {
            MacRematchSheet(item: item, metaStore: metaStore)
        }
        .task(id: item.path) {
            await loadDetailContents()
        }
    }

    private func loadDetailContents() async {
        await metaStore.scrapeItems([item], store: store, force: false)
        guard item.isDir else { return }

        isLoadingChildren = true
        defer { isLoadingChildren = false }

        guard let rawEntries = try? await store.listDirectory(path: item.path, forceRefresh: false) else {
            return
        }
        let filtered = rawEntries.filter { MacMediaClassifier.isDisplayableMedia($0, allowAudio: false) }
        let sortedBase = store.sortItems(filtered)

        let currentMeta = metaStore.metadata(for: item.path)
        let isColl = currentMeta?.is_collection == true || currentMeta?.media_type == "collection"
        let parentCtx = ScrapeParentContext(
            name: item.name,
            collectionId: currentMeta?.is_tmdb_collection == true ? currentMeta?.tmdb_id : nil,
            mediaType: currentMeta?.media_type ?? (isColl ? "collection" : "")
        )

        if isColl {
            versionDirs = []
            selectedVersionPath = nil
            versionItemsByPath = [:]
            childItems = sortedBase

            // Inspect whether this collection contains format/category group subfolders (e.g. DVD-REMUX / 蓝光REMUX / 真人 / 动漫)
            var builtGroups: [MacCollectionGroupTab] = []
            var groupedSourcePaths: Set<String> = []
            var flattenedForScrape: [MacMediaItem] = []

            for sub in sortedBase where sub.isDir && MacMediaClassifier.isCollectionGroupFolderName(sub.name) {
                if let subRaw = try? await store.listDirectory(path: sub.path, forceRefresh: false) {
                    let subMedia = store.sortItems(subRaw.filter { MacMediaClassifier.isDisplayableMedia($0, allowAudio: false) })
                    if subMedia.count >= 2 {
                        builtGroups.append(MacCollectionGroupTab(
                            id: sub.path,
                            label: MacMediaClassifier.collectionGroupLabel(sub.name),
                            items: subMedia
                        ))
                        groupedSourcePaths.insert(sub.path)
                        flattenedForScrape.append(contentsOf: subMedia)
                    }
                }
            }

            if !builtGroups.isEmpty {
                let remaining = sortedBase.filter { !groupedSourcePaths.contains($0.path) }
                if !remaining.isEmpty {
                    builtGroups.append(MacCollectionGroupTab(id: "__direct__", label: "正片/其他", items: remaining))
                    flattenedForScrape.append(contentsOf: remaining)
                }
                collectionGroups = builtGroups
                selectedGroupId = "__all__"
                await metaStore.scrapeItems(flattenedForScrape, store: store, force: false, parentContext: parentCtx)
            } else {
                collectionGroups = []
                await metaStore.scrapeItems(sortedBase, store: store, force: false, parentContext: parentCtx)
            }
            return
        }

        // Single TV show or movie folder: detect quality/version subfolders (e.g. 4K, 1080P, 1080P版 完整39集, 有声剧)
        collectionGroups = []
        let qDirs = sortedBase
            .filter { $0.isDir && MacMediaClassifier.isQualityVersionFolderName($0.name) }
            .sorted { a, b in
                let pa = MacMediaClassifier.qualityVersionPriority(a.name)
                let pb = MacMediaClassifier.qualityVersionPriority(b.name)
                if pa != pb { return pa < pb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }

        if !qDirs.isEmpty {
            versionDirs = qDirs
            let nonVersionItems = sortedBase.filter { child in
                !qDirs.contains(where: { $0.path == child.path })
            }
            childItems = MacMediaClassifier.sortEpisodes(nonVersionItems)

            if let firstDir = qDirs.first {
                selectedVersionPath = firstDir.path
                await loadVersionFolder(firstDir)
            }

            let subFoldersToScrape = nonVersionItems.filter(\.isDir)
            if !subFoldersToScrape.isEmpty {
                await metaStore.scrapeItems(subFoldersToScrape, store: store, force: false, parentContext: parentCtx)
            }
        } else {
            versionDirs = []
            selectedVersionPath = nil
            versionItemsByPath = [:]
            childItems = MacMediaClassifier.sortEpisodes(sortedBase)

            let subDirsToScrape = childItems.filter(\.isDir)
            if !subDirsToScrape.isEmpty {
                await metaStore.scrapeItems(subDirsToScrape, store: store, force: false, parentContext: parentCtx)
            }
        }
    }

    private func loadVersionFolder(_ dir: MacMediaItem) async {
        if versionItemsByPath[dir.path] != nil { return }
        isLoadingVersionItems = true
        defer { isLoadingVersionItems = false }
        let allowAudio = dir.name.contains("有声剧")
        if let raw = try? await store.listDirectory(path: dir.path, forceRefresh: false) {
            let filtered = raw.filter { MacMediaClassifier.isDisplayableMedia($0, allowAudio: allowAudio) }
            versionItemsByPath[dir.path] = MacMediaClassifier.sortEpisodes(filtered)
        } else {
            versionItemsByPath[dir.path] = []
        }
    }

    private var heroHeader: some View {
        ZStack(alignment: .bottomLeading) {
            MacRemoteImage(relativePath: meta?.backdrop_path ?? meta?.poster_path, contentMode: .fill) {
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.22, blue: 0.36), Color(red: 0.08, green: 0.10, blue: 0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .frame(height: 310)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(
                LinearGradient(
                    colors: [.clear, Color.black.opacity(0.45), Color(nsColor: .windowBackgroundColor)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            HStack(alignment: .bottom, spacing: 20) {
                MacRemoteImage(relativePath: meta?.poster_path, contentMode: .fill) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.quaternary.opacity(0.6))
                        Image(systemName: item.isDir ? "film.stack.fill" : "play.rectangle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 132, height: 196)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 8) {
                    Text(meta?.matched == true ? (meta?.title ?? item.displayTitle) : item.displayTitle)
                        .font(.system(size: 28, weight: .bold))
                        .lineLimit(2)

                    if let orig = meta?.original_title, !orig.isEmpty, orig != meta?.title {
                        Text(orig)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 10) {
                        if let r = meta?.displayRating {
                            Label(r, systemImage: "star.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                        if let y = meta?.year, !y.isEmpty {
                            Text(y).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let rt = meta?.displayRuntime {
                            Text(rt).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let dir = meta?.director, !dir.isEmpty {
                            Text("导演：\(dir)").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }

                    if let genres = meta?.genres, !genres.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(genres.prefix(5), id: \.self) { g in
                                Text(g)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 3)
                                    .background(.quaternary.opacity(0.65), in: Capsule())
                            }
                        }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
        }
    }

    private var actionButtonsRow: some View {
        HStack(spacing: 12) {
            if !isCollectionItem {
                if let primary = primaryPlayable {
                    Button {
                        store.playVideo(at: primary.path)
                    } label: {
                        if let resume = savedResumeEntry {
                            Label("继续观看 \(formatSeconds(resume.position))", systemImage: "play.fill")
                                .font(.headline)
                        } else {
                            Label("立即播放", systemImage: "play.fill")
                                .font(.headline)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        store.castVideo(at: primary.path, posterPath: metaStore.metadata(for: item.path)?.poster_path)
                    } label: {
                        Label(store.isPreparingCast ? "准备投屏…" : "投屏", systemImage: "tv")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(store.isPreparingCast)
                } else if item.isDir {
                    Button {
                        store.playDirectoryPrimaryVideo(at: item.path)
                    } label: {
                        Label("播放主影片", systemImage: "play.fill")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)

                    Button {
                        store.castDirectoryPrimaryVideo(at: item.path, posterPath: metaStore.metadata(for: item.path)?.poster_path)
                    } label: {
                        Label(store.isPreparingCast ? "准备投屏…" : "投屏", systemImage: "tv")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(store.isPreparingCast)
                }
            }

            Button {
                showRematchSheet = true
            } label: {
                Label("修正匹配", systemImage: "wand.and.stars")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)

            Spacer()
        }
    }

    private let collectionColumns = [GridItem(.adaptive(minimum: 145, maximum: 180), spacing: 16)]

    private func filterChipButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private var directoryContentsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            if isCollectionItem {
                HStack {
                    Text("合集影片 (\(displayedCollectionItems.count))")
                        .font(.title3.bold())
                    if isLoadingChildren {
                        ProgressView().controlSize(.small)
                    }
                }

                if !collectionGroups.isEmpty {
                    let totalCount = collectionGroups.reduce(0) { $0 + $1.items.count }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChipButton("全部 (\(totalCount))", active: selectedGroupId == "__all__") {
                                selectedGroupId = "__all__"
                            }
                            ForEach(collectionGroups) { grp in
                                filterChipButton("\(grp.label) (\(grp.items.count))", active: selectedGroupId == grp.id) {
                                    selectedGroupId = grp.id
                                }
                            }
                        }
                    }
                }

                if displayedCollectionItems.isEmpty && !isLoadingChildren {
                    Text("目录下暂无可读影片")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: collectionColumns, spacing: 18) {
                        ForEach(displayedCollectionItems) { child in
                            let cMeta = metaStore.metadata(for: child.path)
                            NavigationLink(value: MacDetailDestination(item: child)) {
                                VStack(alignment: .leading, spacing: 6) {
                                    ZStack {
                                        MacRemoteImage(relativePath: cMeta?.poster_path, contentMode: .fill) {
                                            ZStack(alignment: .bottomLeading) {
                                                LinearGradient(
                                                    colors: [Color(red: 0.16, green: 0.24, blue: 0.40), Color(red: 0.08, green: 0.12, blue: 0.22)],
                                                    startPoint: .topLeading,
                                                    endPoint: .bottomTrailing
                                                )
                                                Image(systemName: child.isDir ? "film.stack.fill" : "play.rectangle.fill")
                                                    .font(.title2)
                                                    .foregroundStyle(.white.opacity(0.88))
                                                    .padding(10)
                                            }
                                        }
                                        VStack {
                                            HStack {
                                                if let r = cMeta?.displayRating {
                                                    Label(r, systemImage: "star.fill")
                                                        .font(.caption2.bold())
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(.black.opacity(0.62), in: Capsule())
                                                        .foregroundStyle(.yellow)
                                                }
                                                Spacer()
                                            }
                                            Spacer()
                                        }
                                        .padding(6)
                                    }
                                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    Text(cMeta?.matched == true ? (cMeta?.title ?? child.displayTitle) : child.displayTitle)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(.primary)
                                    if let y = cMeta?.year, cMeta?.matched == true, !y.isEmpty {
                                        Text(y).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            } else if !versionDirs.isEmpty {
                HStack {
                    Text("版本与剧集 (\(activeVersionItems.count))")
                        .font(.title3.bold())
                    if isLoadingChildren || isLoadingVersionItems {
                        ProgressView().controlSize(.small)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(versionDirs) { dir in
                            filterChipButton(MacMediaClassifier.qualityVersionLabel(dir.name), active: selectedVersionPath == dir.path) {
                                selectedVersionPath = dir.path
                                Task { await loadVersionFolder(dir) }
                            }
                        }
                    }
                }

                if activeVersionItems.isEmpty && !isLoadingVersionItems {
                    Text("该版本目录下暂无可读媒体文件")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(activeVersionItems) { entry in
                            childNavigationOrPlayRow(entry)
                        }
                    }
                }

                if !childItems.isEmpty {
                    Text("其他片源 (\(childItems.count))")
                        .font(.headline)
                        .padding(.top, 6)
                    LazyVStack(spacing: 8) {
                        ForEach(childItems) { child in
                            childNavigationOrPlayRow(child)
                        }
                    }
                }
            } else {
                HStack {
                    Text(meta?.media_type == "tv" ? "选集列表 (\(childItems.count))" : "片源内容 (\(childItems.count))")
                        .font(.title3.bold())
                    if isLoadingChildren {
                        ProgressView().controlSize(.small)
                    }
                }

                if childItems.isEmpty && !isLoadingChildren {
                    Text("目录下暂无可读文件")
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(spacing: 8) {
                        ForEach(childItems) { child in
                            childNavigationOrPlayRow(child)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func childNavigationOrPlayRow(_ child: MacMediaItem) -> some View {
        if child.isDir {
            NavigationLink(value: MacDetailDestination(item: child)) {
                childRow(child)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                Button {
                    if child.isVideo || MacMediaClassifier.isAudioFile(child.name) {
                        store.playVideo(at: child.path)
                    }
                } label: {
                    childRow(child)
                }
                .buttonStyle(.plain)

                if child.isVideo {
                    let poster = metaStore.metadata(for: child.path)?.poster_path ?? metaStore.metadata(for: item.path)?.poster_path
                    Button {
                        store.castVideo(at: child.path, posterPath: poster)
                    } label: {
                        Image(systemName: "tv")
                            .font(.body)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 36, height: 36)
                            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("投屏此视频")
                    .disabled(store.isPreparingCast)
                }
            }
        }
    }

    private func childRow(_ child: MacMediaItem) -> some View {
        let childMeta = metaStore.metadata(for: child.path)
        let prog = sync.savedProgress(for: child.path)
        return HStack(spacing: 12) {
            if let poster = childMeta?.poster_path, !poster.isEmpty {
                MacRemoteImage(relativePath: poster, contentMode: .fill) { Color.clear }
                    .frame(width: 42, height: 60)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: child.isDir ? "folder.fill" : (child.isVideo ? "play.circle.fill" : "doc.text.fill"))
                    .font(.title3)
                    .foregroundStyle(child.isVideo ? Color.accentColor : Color.secondary)
                    .frame(width: 32)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(childMeta?.matched == true ? (childMeta?.title ?? child.displayTitle) : child.displayTitle)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(child.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let prog, prog.position >= 3, prog.duration > 0 {
                        Text("已看 \(formatSeconds(prog.position))")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
            Spacer()
            if !child.isDir && child.size > 0 {
                Text(child.formattedSize)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: child.isDir ? "chevron.right" : (child.isVideo ? "play.fill" : "doc"))
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func formatSeconds(_ sec: Double) -> String {
        let t = max(0, Int(sec))
        let h = t / 3600
        let m = (t % 3600) / 60
        let s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

struct MacRematchSheet: View {
    let item: MacMediaItem
    @ObservedObject var metaStore: MacMediaMetadataStore
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [MediaSearchCandidate] = []
    @State private var isSearching = false
    @State private var isApplying = false
    @State private var errorText: String?

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text("修正影片匹配")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
            }

            HStack(spacing: 8) {
                TextField("输入片名搜索 TMDB（如：寒战、星际穿越）", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await runSearch() } }
                Button("搜索") {
                    Task { await runSearch() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }

            if isSearching || isApplying {
                Spacer()
                ProgressView(isApplying ? "正在同步匹配结果…" : "正在搜索 TMDB…")
                Spacer()
            } else {
                List(results) { cand in
                    Button {
                        apply(cand)
                    } label: {
                        HStack(spacing: 12) {
                            MacRemoteImage(relativePath: cand.poster_path, contentMode: .fill) {
                                RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                            }
                            .frame(width: 48, height: 70)
                            .clipShape(RoundedRectangle(cornerRadius: 6))

                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(cand.title)
                                        .font(.subheadline.weight(.semibold))
                                    if !cand.year.isEmpty {
                                        Text("(\(cand.year))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(cand.media_type == "tv" ? "剧集" : "电影")
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                                        .foregroundStyle(Color.accentColor)
                                }
                                if !cand.overview.isEmpty {
                                    Text(cand.overview)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .frame(width: 540, height: 480)
        .onAppear {
            query = item.displayTitle
            Task { await runSearch() }
        }
    }

    private func runSearch() async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        errorText = nil
        defer { isSearching = false }
        do {
            results = try await metaStore.searchCandidates(query: q)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func apply(_ cand: MediaSearchCandidate) {
        isApplying = true
        errorText = nil
        Task {
            do {
                try await metaStore.rematch(path: item.path, mediaType: cand.media_type, tmdbId: cand.tmdb_id)
                dismiss()
            } catch {
                errorText = error.localizedDescription
                isApplying = false
            }
        }
    }
}
