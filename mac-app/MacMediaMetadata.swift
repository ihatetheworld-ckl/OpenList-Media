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
        return base.appendingPathComponent("OpenList", isDirectory: true).appendingPathComponent("media_meta_cache_v3.json")
    }

    private init() {
        loadCache()
    }

    func metadata(for path: String) -> MediaMetadata? {
        itemsByPath[MacCloudSyncManager.normalizeLibraryPath(path)]
    }

    func scrapeItems(_ items: [MacMediaItem], store: MacMediaLibraryStore, force: Bool = false) async {
        let sync = MacCloudSyncManager.shared
        guard sync.isSignedIn, !sync.bearerToken.isEmpty else { return }

        let targets = items.filter { item in
            let norm = MacCloudSyncManager.normalizeLibraryPath(item.path)
            guard item.isDir || item.isVideo else { return false }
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
                        await self?.scrapeSingle(item: item, normalizedPath: norm, store: store, force: force)
                    }
                }
            }
        }
        saveCache()
    }

    private func scrapeSingle(item: MacMediaItem, normalizedPath: String, store: MacMediaLibraryStore, force: Bool) async {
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
            "children": childrenNames,
            "force": force,
        ]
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

struct MacMediaDetailView: View {
    let item: MacMediaItem
    @ObservedObject var store: MacMediaLibraryStore
    @ObservedObject var sync: MacCloudSyncManager
    @ObservedObject private var metaStore = MacMediaMetadataStore.shared

    @State private var childItems: [MacMediaItem] = []
    @State private var isLoadingChildren = false
    @State private var showRematchSheet = false

    private var meta: MediaMetadata? {
        metaStore.metadata(for: item.path)
    }

    private var playableVideos: [MacMediaItem] {
        if item.isVideo { return [item] }
        return childItems.filter(\.isVideo)
    }

    private var primaryPlayable: MacMediaItem? {
        if item.isVideo { return item }
        return playableVideos.sorted { $0.size > $1.size }.first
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
            await metaStore.scrapeItems([item], store: store, force: false)
            if item.isDir {
                isLoadingChildren = true
                if let entries = try? await store.listDirectory(path: item.path, forceRefresh: false) {
                    childItems = store.sortItems(entries)
                    await metaStore.scrapeItems(childItems, store: store, force: false)
                }
                isLoadingChildren = false
            }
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

    private var isCollectionItem: Bool {
        meta?.is_collection == true || meta?.media_type == "collection"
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
                } else if item.isDir {
                    Button {
                        store.playDirectoryPrimaryVideo(at: item.path)
                    } label: {
                        Label("播放主影片", systemImage: "play.fill")
                            .font(.headline)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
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

    private var directoryContentsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(isCollectionItem ? "合集影片 (\(childItems.count))" : "片源内容 (\(childItems.count))")
                    .font(.title3.bold())
                if isLoadingChildren {
                    ProgressView().controlSize(.small)
                }
            }

            if childItems.isEmpty && !isLoadingChildren {
                Text("目录下暂无可读文件")
                    .foregroundStyle(.secondary)
            } else if isCollectionItem {
                LazyVGrid(columns: collectionColumns, spacing: 18) {
                    ForEach(childItems) { child in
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
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(childItems) { child in
                        if child.isDir {
                            NavigationLink(value: MacDetailDestination(item: child)) {
                                childRow(child)
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                if child.isVideo {
                                    store.playVideo(at: child.path)
                                }
                            } label: {
                                childRow(child)
                            }
                            .buttonStyle(.plain)
                        }
                    }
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
