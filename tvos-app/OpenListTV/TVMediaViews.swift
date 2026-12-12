import CoreImage.CIFilterBuiltins
import SwiftUI

enum TVTab: Hashable {
    case library
    case files
    case search
    case account
}

struct TVFolderDestination: Hashable {
    let title: String
    let path: String
}

struct TVDetailDestination: Hashable {
    let item: MediaItem
}

// MARK: - Remote Image Cache Helper

struct TVCachedRemoteImage<Placeholder: View>: View {
    let relativePath: String?
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: () -> Placeholder

    @ObservedObject private var sync = CloudSyncManager.shared
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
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
            image = await PosterImageCache.shared.load(relativePath: path, baseURL: sync.serverURL)
        }
    }
}

// MARK: - Root TabView

struct TVMainRootView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var selectedTab: TVTab = .library
    @State private var libraryPath = NavigationPath()
    @State private var filesPath = NavigationPath()
    @State private var searchPath = NavigationPath()
    @State private var accountPath = NavigationPath()
    @State private var searchQuery = ""

    var body: some View {
        ZStack {
            TabView(selection: $selectedTab) {
                NavigationStack(path: $libraryPath) {
                    TVLibraryTabView(store: store, sync: sync)
                        .navigationDestination(for: TVFolderDestination.self) { dest in
                            TVDirectoryBrowserView(title: dest.title, path: dest.path, store: store, sync: sync)
                        }
                        .navigationDestination(for: TVDetailDestination.self) { dest in
                            TVMediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("媒体库", systemImage: "film.stack") }
                .tag(TVTab.library)

                NavigationStack(path: $filesPath) {
                    TVDirectoryBrowserView(title: "全部文件", path: "/", store: store, sync: sync)
                        .navigationDestination(for: TVFolderDestination.self) { dest in
                            TVDirectoryBrowserView(title: dest.title, path: dest.path, store: store, sync: sync)
                        }
                        .navigationDestination(for: TVDetailDestination.self) { dest in
                            TVMediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(TVTab.files)

                NavigationStack(path: $searchPath) {
                    TVSearchTabView(store: store, sync: sync, query: $searchQuery)
                        .navigationDestination(for: TVFolderDestination.self) { dest in
                            TVDirectoryBrowserView(title: dest.title, path: dest.path, store: store, sync: sync)
                        }
                        .navigationDestination(for: TVDetailDestination.self) { dest in
                            TVMediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(TVTab.search)

                NavigationStack(path: $accountPath) {
                    TVAccountTabView(store: store, sync: sync)
                }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(TVTab.account)
            }

            if store.isPreparingPlayback {
                HStack(spacing: 14) {
                    ProgressView()
                    Text("正在解析原画直链…")
                        .font(.headline)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
                .background(.ultraThickMaterial, in: Capsule())
            }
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
}

// MARK: - Library Tab

struct TVLibraryTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @ObservedObject private var metaStore = MediaMetadataStore.shared

    @State private var selectedSectionFilter: String? = nil

    private let gridColumns = [GridItem(.adaptive(minimum: 220, maximum: 260), spacing: 36)]

    private var visibleSections: [LibraryFolderSection] {
        guard let filter = selectedSectionFilter else { return store.librarySections }
        let matched = store.librarySections.filter { $0.folderPath == filter }
        return matched.isEmpty ? store.librarySections : matched
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 38) {
                HStack(spacing: 18) {
                    Text("我的媒体库")
                        .font(.largeTitle.bold())
                    Spacer()
                    Button {
                        Task {
                            await sync.syncIfSignedIn()
                            await store.discoverLibraryRoot(forceRefresh: true)
                            await metaStore.scrapeItems(store.libraryItems, store: store, force: true)
                        }
                    } label: {
                        Label("刷新与重刮削", systemImage: "arrow.clockwise")
                    }
                }
                .padding(.horizontal, 60)

                let history = sync.allPlaybackProgressSorted
                if !history.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("继续观看")
                            .font(.title2.bold())
                            .padding(.horizontal, 60)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 28) {
                                ForEach(history, id: \.path) { item in
                                    let parentDir = (item.path as NSString).deletingLastPathComponent
                                    let meta = metaStore.metadata(for: item.path) ?? metaStore.metadata(for: parentDir)
                                    Button {
                                        store.playVideo(at: item.path)
                                    } label: {
                                        TVContinueCard(path: item.path, entry: item.entry, metadata: meta)
                                    }
                                    .buttonStyle(.card)
                                }
                            }
                            .padding(.horizontal, 60)
                            .padding(.vertical, 14)
                        }
                    }
                }

                if store.librarySections.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 16) {
                            filterButton("全部 (\(store.librarySections.count))", active: selectedSectionFilter == nil) {
                                selectedSectionFilter = nil
                            }
                            ForEach(store.librarySections) { section in
                                filterButton(section.folderTitle, active: selectedSectionFilter == section.folderPath) {
                                    selectedSectionFilter = section.folderPath
                                }
                            }
                        }
                        .padding(.horizontal, 60)
                    }
                }

                if let err = store.libraryError, store.librarySections.isEmpty && store.libraryItems.isEmpty {
                    VStack(spacing: 18) {
                        Text("加载媒体库失败：\(err)")
                            .foregroundStyle(.secondary)
                        Button("重新加载") {
                            Task { await store.discoverLibraryRoot(forceRefresh: true) }
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 60)
                } else {
                    ForEach(visibleSections) { section in
                        VStack(alignment: .leading, spacing: 20) {
                            HStack(spacing: 12) {
                                Text(section.folderTitle)
                                    .font(.title2.bold())
                                Text("(\(section.items.count))")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                if store.isLoadingLibrary || metaStore.isScraping {
                                    ProgressView()
                                }
                            }
                            .padding(.horizontal, 60)

                            if let secErr = section.error {
                                Text("读取失败：\(secErr)")
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 60)
                            } else if section.items.isEmpty {
                                Text("该目录下暂无媒体文件")
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 60)
                            } else {
                                LazyVGrid(columns: gridColumns, spacing: 44) {
                                    ForEach(section.items) { item in
                                        NavigationLink(value: TVDetailDestination(item: item)) {
                                            TVPosterGridCard(item: item, metadata: metaStore.metadata(for: item.path))
                                        }
                                        .buttonStyle(.card)
                                    }
                                }
                                .padding(.horizontal, 60)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 36)
        }
        .task(id: store.libraryItems.map(\.path).joined(separator: "|")) {
            await metaStore.scrapeItems(store.libraryItems, store: store, force: false)
        }
        .onChange(of: sync.mediaOverrides) { _ in
            Task {
                await metaStore.scrapeItems(store.libraryItems, store: store, force: false)
            }
        }
    }

    private func filterButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(active ? .bold : .medium))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(active ? Color.accentColor : Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct TVPosterGridCard: View {
    let item: MediaItem
    let metadata: MediaMetadata?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                TVCachedRemoteImage(relativePath: metadata?.poster_path, contentMode: .fill) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.24, blue: 0.42), Color(red: 0.08, green: 0.11, blue: 0.20)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Image(systemName: item.isDir ? "film.stack.fill" : "play.rectangle.fill")
                            .font(.system(size: 40))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(18)
                    }
                }

                VStack {
                    HStack {
                        if let rating = metadata?.displayRating {
                            Label(rating, systemImage: "star.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.68), in: Capsule())
                                .foregroundStyle(.yellow)
                        }
                        Spacer()
                        if metadata?.is_collection == true || metadata?.media_type == "collection" {
                            Text("合集")
                                .font(.caption2.bold())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Color.accentColor.opacity(0.88), in: Capsule())
                                .foregroundStyle(.white)
                        } else if let tag = item.badges.first {
                            Text(tag)
                                .font(.caption2.bold())
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(.black.opacity(0.68), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                }
                .padding(10)
            }
            .frame(height: 330)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(metadata?.matched == true ? (metadata?.title ?? item.displayTitle) : item.displayTitle)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if let year = metadata?.year, metadata?.matched == true, !year.isEmpty {
                    Text(year)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 6)
        }
        .frame(width: 220)
    }
}

private struct TVContinueCard: View {
    let path: String
    let entry: PlaybackProgressEntry
    let metadata: MediaMetadata?

    private var fileName: String {
        (path as NSString).lastPathComponent
    }

    private var titleText: String {
        if let t = metadata?.title, metadata?.matched == true, !t.isEmpty {
            return t
        }
        let stem = (fileName as NSString).deletingPathExtension
        return stem.isEmpty ? fileName : stem
    }

    private var ratio: Double {
        guard entry.duration > 0 else { return 0 }
        return min(1.0, max(0.0, entry.position / entry.duration))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                TVCachedRemoteImage(relativePath: metadata?.backdrop_path ?? metadata?.poster_path, contentMode: .fill) {
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.25, blue: 0.44), Color(red: 0.08, green: 0.11, blue: 0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "play.circle.fill")
                            .font(.title3)
                        Spacer()
                        Text(formatTime(entry.position) + " / " + formatTime(entry.duration))
                            .font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(.white)

                    ProgressView(value: ratio)
                        .tint(.white)
                }
                .padding(14)
            }
            .frame(width: 340, height: 192)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(titleText)
                .font(.callout.weight(.semibold))
                .lineLimit(1)
            Text(fileName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(width: 340)
    }

    private func formatTime(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Media Detail View (with Collection Tabs + Auto-Tuned TV Quality Switcher + Natural Episode Sort)

struct TVCollectionGroupTab: Identifiable, Hashable {
    let id: String
    let label: String
    let items: [MediaItem]
}

struct TVMediaDetailView: View {
    let item: MediaItem
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @ObservedObject private var metaStore = MediaMetadataStore.shared

    @State private var childItems: [MediaItem] = []
    @State private var collectionGroups: [TVCollectionGroupTab] = []
    @State private var selectedGroupId: String = "__all__"
    @State private var versionDirs: [MediaItem] = []
    @State private var selectedVersionPath: String? = nil
    @State private var versionItemsByPath: [String: [MediaItem]] = [:]
    @State private var isLoadingVersionItems = false
    @State private var isLoadingChildren = false
    @State private var showRematchSheet = false

    private var meta: MediaMetadata? {
        metaStore.metadata(for: item.path)
    }

    private var isCollectionItem: Bool {
        meta?.is_collection == true || meta?.media_type == "collection"
    }

    private var activeVersionItems: [MediaItem] {
        guard let vPath = selectedVersionPath else { return [] }
        return versionItemsByPath[vPath] ?? []
    }

    private var playableVideos: [MediaItem] {
        if item.isVideo { return [item] }
        if !versionDirs.isEmpty {
            let fromSelected = activeVersionItems.filter(\.isVideo)
            if !fromSelected.isEmpty { return fromSelected }
            return versionDirs.compactMap { versionItemsByPath[$0.path] }.flatMap { $0 }.filter(\.isVideo)
        }
        return childItems.filter(\.isVideo)
    }

    private var primaryPlayable: MediaItem? {
        if item.isVideo { return item }
        let videos = playableVideos
        guard !videos.isEmpty else { return nil }
        if meta?.media_type == "tv" || videos.count >= 3 || !versionDirs.isEmpty {
            if let inProgress = videos.compactMap({ v -> (MediaItem, Int)? in
                guard let s = sync.savedProgress(for: v.path),
                      s.position >= 3,
                      (s.duration <= 0 || s.position < s.duration - 30) else { return nil }
                return (v, s.updated_at)
            }).max(by: { $0.1 < $1.1 })?.0 {
                return inProgress
            }
            return MediaClassifier.sortEpisodes(videos).first ?? videos.first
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

    private var displayedCollectionItems: [MediaItem] {
        if collectionGroups.isEmpty { return childItems }
        if selectedGroupId == "__all__" { return collectionGroups.flatMap(\.items) }
        return collectionGroups.first(where: { $0.id == selectedGroupId })?.items ?? childItems
    }

    private let collectionColumns = [GridItem(.adaptive(minimum: 210, maximum: 250), spacing: 32)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                heroSection

                if let overview = meta?.overview, !overview.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("剧情简介")
                            .font(.title3.bold())
                        Text(overview)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 60)
                }

                if let cast = meta?.cast, !cast.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("演职员表")
                            .font(.title3.bold())
                            .padding(.horizontal, 60)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 22) {
                                ForEach(cast) { person in
                                    Button {} label: {
                                        VStack(alignment: .leading, spacing: 8) {
                                            TVCachedRemoteImage(relativePath: person.profile_path, contentMode: .fill) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.1))
                                                    Image(systemName: "person.fill").font(.title2).foregroundStyle(.secondary)
                                                }
                                            }
                                            .frame(width: 130, height: 165)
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
                                        .frame(width: 130, alignment: .leading)
                                    }
                                    .buttonStyle(.card)
                                }
                            }
                            .padding(.horizontal, 60)
                            .padding(.vertical, 10)
                        }
                    }
                }

                if item.isDir {
                    directorySection
                }
            }
            .padding(.bottom, 60)
        }
        .sheet(isPresented: $showRematchSheet) {
            TVRematchSheet(item: item, metaStore: metaStore)
        }
        .task(id: item.path) {
            await loadDetailContents()
        }
    }

    private var heroSection: some View {
        ZStack(alignment: .bottomLeading) {
            TVCachedRemoteImage(relativePath: meta?.backdrop_path ?? meta?.poster_path, contentMode: .fill) {
                LinearGradient(
                    colors: [Color(red: 0.14, green: 0.22, blue: 0.36), Color(red: 0.08, green: 0.10, blue: 0.18)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .frame(height: 460)
            .frame(maxWidth: .infinity)
            .clipped()
            .overlay(
                LinearGradient(
                    colors: [.clear, .black.opacity(0.5), .black.opacity(0.92)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )

            HStack(alignment: .bottom, spacing: 32) {
                TVCachedRemoteImage(relativePath: meta?.poster_path, contentMode: .fill) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16).fill(Color.white.opacity(0.12))
                        Image(systemName: item.isDir ? "film.stack.fill" : "play.rectangle.fill")
                            .font(.system(size: 54))
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: 190, height: 285)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 8)

                VStack(alignment: .leading, spacing: 12) {
                    Text(meta?.matched == true ? (meta?.title ?? item.displayTitle) : item.displayTitle)
                        .font(.largeTitle.bold())
                        .lineLimit(2)

                    if let orig = meta?.original_title, !orig.isEmpty, orig != meta?.title {
                        Text(orig)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 16) {
                        if let r = meta?.displayRating {
                            Label(r, systemImage: "star.fill")
                                .font(.headline)
                                .foregroundStyle(.orange)
                        }
                        if let y = meta?.year, !y.isEmpty {
                            Text(y).font(.callout).foregroundStyle(.secondary)
                        }
                        if let rt = meta?.displayRuntime {
                            Text(rt).font(.callout).foregroundStyle(.secondary)
                        }
                        if let dir = meta?.director, !dir.isEmpty {
                            Text("导演：\(dir)").font(.callout).foregroundStyle(.secondary)
                        }
                    }

                    if let genres = meta?.genres, !genres.isEmpty {
                        HStack(spacing: 10) {
                            ForEach(genres.prefix(5), id: \.self) { g in
                                Text(g)
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background(Color.white.opacity(0.16), in: Capsule())
                            }
                        }
                    }

                    HStack(spacing: 18) {
                        if !isCollectionItem {
                            if let primary = primaryPlayable {
                                Button {
                                    store.playVideo(at: primary.path)
                                } label: {
                                    if let resume = savedResumeEntry {
                                        Label("继续观看 \(formatSeconds(resume.position))", systemImage: "play.fill")
                                    } else {
                                        Label("立即播放", systemImage: "play.fill")
                                    }
                                }
                            } else if item.isDir {
                                Button {
                                    store.playDirectoryPrimaryVideo(at: item.path)
                                } label: {
                                    Label("播放主影片", systemImage: "play.fill")
                                }
                            }
                        }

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
                    .padding(.top, 6)
                }
                Spacer()
            }
            .padding(.horizontal, 60)
            .padding(.bottom, 26)
        }
    }

    private var directorySection: some View {
        VStack(alignment: .leading, spacing: 20) {
            if isCollectionItem {
                HStack(spacing: 12) {
                    Text("合集影片 (\(displayedCollectionItems.count))")
                        .font(.title2.bold())
                    if isLoadingChildren { ProgressView() }
                }
                .padding(.horizontal, 60)

                if !collectionGroups.isEmpty {
                    let totalCount = collectionGroups.reduce(0) { $0 + $1.items.count }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 14) {
                            chipButton("全部 (\(totalCount))", active: selectedGroupId == "__all__") {
                                selectedGroupId = "__all__"
                            }
                            ForEach(collectionGroups) { grp in
                                chipButton("\(grp.label) (\(grp.items.count))", active: selectedGroupId == grp.id) {
                                    selectedGroupId = grp.id
                                }
                            }
                        }
                        .padding(.horizontal, 60)
                    }
                }

                LazyVGrid(columns: collectionColumns, spacing: 40) {
                    ForEach(displayedCollectionItems) { child in
                        NavigationLink(value: TVDetailDestination(item: child)) {
                            TVPosterGridCard(item: child, metadata: metaStore.metadata(for: child.path))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, 60)
            } else if !versionDirs.isEmpty {
                HStack(spacing: 12) {
                    Text("版本与剧集 (\(activeVersionItems.count))")
                        .font(.title2.bold())
                    if isLoadingChildren || isLoadingVersionItems { ProgressView() }
                }
                .padding(.horizontal, 60)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(versionDirs) { dir in
                            chipButton(MediaClassifier.qualityVersionLabel(dir.name), active: selectedVersionPath == dir.path) {
                                selectedVersionPath = dir.path
                                Task { await loadVersionFolder(dir) }
                            }
                        }
                    }
                    .padding(.horizontal, 60)
                }

                LazyVStack(spacing: 14) {
                    ForEach(activeVersionItems) { entry in
                        childNavigationOrPlayRow(entry)
                    }
                }
                .padding(.horizontal, 60)

                if !childItems.isEmpty {
                    Text("其他片源 (\(childItems.count))")
                        .font(.title3.bold())
                        .padding(.horizontal, 60)
                    LazyVStack(spacing: 14) {
                        ForEach(childItems) { child in
                            childNavigationOrPlayRow(child)
                        }
                    }
                    .padding(.horizontal, 60)
                }
            } else {
                HStack(spacing: 12) {
                    Text(meta?.media_type == "tv" ? "选集列表 (\(childItems.count))" : "片源内容 (\(childItems.count))")
                        .font(.title2.bold())
                    if isLoadingChildren { ProgressView() }
                }
                .padding(.horizontal, 60)

                LazyVStack(spacing: 14) {
                    ForEach(childItems) { child in
                        childNavigationOrPlayRow(child)
                    }
                }
                .padding(.horizontal, 60)
            }
        }
    }

    private func chipButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(active ? .bold : .medium))
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(active ? Color.accentColor : Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func childNavigationOrPlayRow(_ child: MediaItem) -> some View {
        if child.isDir {
            NavigationLink(value: TVDetailDestination(item: child)) {
                childRowContent(child)
            }
        } else {
            Button {
                if child.isVideo || MediaClassifier.isAudioFile(child.name) {
                    store.playVideo(at: child.path)
                }
            } label: {
                childRowContent(child)
            }
        }
    }

    private func childRowContent(_ child: MediaItem) -> some View {
        let childMeta = metaStore.metadata(for: child.path)
        let prog = sync.savedProgress(for: child.path)
        return HStack(spacing: 18) {
            if let poster = childMeta?.poster_path, childMeta?.matched == true, !poster.isEmpty {
                TVCachedRemoteImage(relativePath: poster, contentMode: .fill) { Color.clear }
                    .frame(width: 56, height: 80)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: child.isDir ? "folder.fill" : (child.isVideo ? "play.circle.fill" : "doc.fill"))
                    .font(.title2)
                    .foregroundStyle(child.isVideo ? Color.accentColor : Color.secondary)
                    .frame(width: 44)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(childMeta?.matched == true ? (childMeta?.title ?? child.displayTitle) : child.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                HStack(spacing: 12) {
                    Text(child.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if let prog, prog.position >= 3, prog.duration > 0 {
                        Text("已看 \(formatSeconds(prog.position))")
                            .font(.caption.weight(.semibold))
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
            Image(systemName: child.isDir ? "chevron.right" : "play.fill")
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func loadDetailContents() async {
        await metaStore.scrapeItems([item], store: store, force: false)
        guard item.isDir else { return }

        isLoadingChildren = true
        defer { isLoadingChildren = false }

        guard let rawEntries = try? await store.listDirectory(path: item.path, forceRefresh: false) else {
            return
        }
        let filtered = rawEntries.filter { MediaClassifier.isDisplayableMedia($0, allowAudio: false) }
        let sortedBase = store.sortMediaItems(filtered)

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

            var builtGroups: [TVCollectionGroupTab] = []
            var groupedPaths: Set<String> = []
            var flattened: [MediaItem] = []

            for sub in sortedBase where sub.isDir && MediaClassifier.isCollectionGroupFolderName(sub.name) {
                if let subRaw = try? await store.listDirectory(path: sub.path, forceRefresh: false) {
                    let subMedia = store.sortMediaItems(subRaw.filter { MediaClassifier.isDisplayableMedia($0, allowAudio: false) })
                    if subMedia.count >= 2 {
                        builtGroups.append(TVCollectionGroupTab(
                            id: sub.path,
                            label: MediaClassifier.collectionGroupLabel(sub.name),
                            items: subMedia
                        ))
                        groupedPaths.insert(sub.path)
                        flattened.append(contentsOf: subMedia)
                    }
                }
            }

            if !builtGroups.isEmpty {
                let remaining = sortedBase.filter { !groupedPaths.contains($0.path) }
                if !remaining.isEmpty {
                    builtGroups.append(TVCollectionGroupTab(id: "__direct__", label: "正片/其他", items: remaining))
                    flattened.append(contentsOf: remaining)
                }
                collectionGroups = builtGroups
                selectedGroupId = "__all__"
                await metaStore.scrapeItems(flattened, store: store, force: false, parentContext: parentCtx)
            } else {
                collectionGroups = []
                await metaStore.scrapeItems(sortedBase, store: store, force: false, parentContext: parentCtx)
            }
            return
        }

        collectionGroups = []
        let qDirs = sortedBase
            .filter { $0.isDir && MediaClassifier.isQualityVersionFolderName($0.name) }
            .sorted { a, b in
                let pa = MediaClassifier.qualityVersionPriority(a.name)
                let pb = MediaClassifier.qualityVersionPriority(b.name)
                if pa != pb { return pa < pb }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }

        if !qDirs.isEmpty {
            versionDirs = qDirs
            let nonVersionItems = sortedBase.filter { child in
                !qDirs.contains(where: { $0.path == child.path })
            }
            childItems = MediaClassifier.sortEpisodes(nonVersionItems)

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
            childItems = MediaClassifier.sortEpisodes(sortedBase)

            let subDirsToScrape = childItems.filter(\.isDir)
            if !subDirsToScrape.isEmpty {
                await metaStore.scrapeItems(subDirsToScrape, store: store, force: false, parentContext: parentCtx)
            }
        }
    }

    private func loadVersionFolder(_ dir: MediaItem) async {
        if versionItemsByPath[dir.path] != nil { return }
        isLoadingVersionItems = true
        defer { isLoadingVersionItems = false }
        let allowAudio = dir.name.contains("有声剧")
        if let raw = try? await store.listDirectory(path: dir.path, forceRefresh: false) {
            let filtered = raw.filter { MediaClassifier.isDisplayableMedia($0, allowAudio: allowAudio) }
            versionItemsByPath[dir.path] = MediaClassifier.sortEpisodes(filtered)
        } else {
            versionItemsByPath[dir.path] = []
        }
    }

    private func formatSeconds(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Rematch Sheet

struct TVRematchSheet: View {
    let item: MediaItem
    @ObservedObject var metaStore: MediaMetadataStore
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [MediaSearchCandidate] = []
    @State private var isSearching = false
    @State private var isApplying = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                HStack(spacing: 16) {
                    TextField("输入真实片名（如：寒战、星际穿越）", text: $query)
                        .onSubmit { Task { await runSearch() } }
                    Button("搜索 TMDB") {
                        Task { await runSearch() }
                    }
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let errorText {
                    Text(errorText).foregroundStyle(.red)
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
                            HStack(spacing: 18) {
                                TVCachedRemoteImage(relativePath: cand.poster_path, contentMode: .fill) {
                                    RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1))
                                }
                                .frame(width: 68, height: 100)
                                .clipShape(RoundedRectangle(cornerRadius: 8))

                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 10) {
                                        Text(cand.title).font(.headline)
                                        if !cand.year.isEmpty {
                                            Text("(\(cand.year))").foregroundStyle(.secondary)
                                        }
                                        Text(cand.media_type == "tv" ? "剧集" : "电影")
                                            .font(.caption)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 3)
                                            .background(Color.accentColor.opacity(0.25), in: Capsule())
                                    }
                                    if !cand.overview.isEmpty {
                                        Text(cand.overview)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(40)
            .navigationTitle("修正影片匹配")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                query = item.displayTitle
                Task { await runSearch() }
            }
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

// MARK: - Files Browser Tab

struct TVDirectoryBrowserView: View {
    let title: String
    let path: String
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var items: [MediaItem] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    var body: some View {
        List {
            if path != "/" {
                Section {
                    Button {
                        sync.toggleLibraryFolder(path)
                    } label: {
                        Label(
                            sync.isInLibrary(path) ? "已加入媒体库（点击移除）" : "加入媒体库首页",
                            systemImage: sync.isInLibrary(path) ? "star.fill" : "star"
                        )
                    }
                }
            }

            if let errorMessage {
                Section {
                    Text(errorMessage).foregroundStyle(.red)
                    Button("重试") { Task { await load(force: true) } }
                }
            }

            Section("目录内容 (\(items.count))") {
                ForEach(items) { item in
                    if item.isDir {
                        NavigationLink(value: TVFolderDestination(title: item.name, path: item.path)) {
                            fileRow(item)
                        }
                    } else {
                        Button {
                            if item.isVideo || MediaClassifier.isAudioFile(item.name) {
                                store.playVideo(at: item.path)
                            }
                        } label: {
                            fileRow(item)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView("正在读取目录…")
            }
        }
        .task(id: path) {
            await load(force: false)
        }
    }

    private func fileRow(_ item: MediaItem) -> some View {
        HStack(spacing: 18) {
            Image(systemName: item.isDir ? "folder.fill" : (item.isVideo ? "play.rectangle.fill" : "doc"))
                .foregroundStyle(item.isVideo ? Color.accentColor : Color.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle).font(.headline).lineLimit(1)
                if item.name != item.displayTitle {
                    Text(item.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer()
            if !item.isDir && item.size > 0 {
                Text(item.formattedSize).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func load(force: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let list = try await store.listDirectory(path: path, forceRefresh: force)
            items = store.sortMediaItems(list)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Search Tab

struct TVSearchTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @Binding var query: String

    @State private var results: [MediaItem] = []
    @State private var isSearching = false

    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 18) {
                TextField("搜索电影、剧集或文件夹关键词…", text: $query)
                    .onSubmit { Task { await runSearch() } }
                Button("搜索") {
                    Task { await runSearch() }
                }
            }
            .padding(.horizontal, 60)
            .padding(.top, 28)

            if isSearching {
                Spacer()
                ProgressView("正在全库搜索…")
                Spacer()
            } else {
                List(results) { item in
                    if item.isDir {
                        NavigationLink(value: TVDetailDestination(item: item)) {
                            searchRow(item)
                        }
                    } else {
                        Button {
                            if item.isVideo {
                                store.playVideo(at: item.path)
                            }
                        } label: {
                            searchRow(item)
                        }
                    }
                }
            }
        }
        .navigationTitle("全库搜索")
    }

    private func searchRow(_ item: MediaItem) -> some View {
        HStack(spacing: 16) {
            Image(systemName: item.isDir ? "folder.fill" : "play.circle.fill")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle).font(.headline).lineLimit(1)
                Text(item.path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if !item.isDir && item.size > 0 {
                Text(item.formattedSize).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }

    private func runSearch() async {
        isSearching = true
        defer { isSearching = false }
        results = await store.search(query: query)
    }
}

// MARK: - Account & Adaptive Hardware Profile + TV Quark QR Login

struct TVAccountTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var showSyncSheet = false
    @State private var showQuarkQR = false

    var body: some View {
        let profile = TVDeviceProfile.current
        List {
            Section("硬件探测与自动调优") {
                LabeledContent("识别机型", value: profile.summaryLine)
                LabeledContent("运行档位", value: profile.tier.rawValue)
                LabeledContent("自动策略", value: profile.tuningDetails)
            }

            Section("云端加密同步") {
                LabeledContent("同步状态", value: sync.isSignedIn ? "\(sync.email) (#\(sync.lastRevision))" : "未登录")
                Button {
                    showSyncSheet = true
                } label: {
                    Label("管理云同步账号与设备", systemImage: "icloud")
                }
                if sync.isSignedIn {
                    Button {
                        Task {
                            try? await sync.syncNow(mode: .merge)
                            await store.discoverLibraryRoot(forceRefresh: true)
                        }
                    } label: {
                        Label(sync.isSyncing ? "同步中…" : "立即同步配置与播放进度", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
            }

            Section("网盘片源管理 (\(store.storages.count))") {
                Button {
                    showQuarkQR = true
                } label: {
                    Label("夸克网盘电视扫码登录", systemImage: "qrcode.viewfinder")
                }

                ForEach(store.storages) { st in
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(st.mountPath).font(.headline)
                            Text("\(st.driver) · \(st.disabled ? "已禁用" : (st.status.isEmpty ? "就绪" : st.status))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(st.disabled ? "启用" : "禁用") {
                            Task { await store.toggleStorage(st) }
                        }
                    }
                }
            }
        }
        .navigationTitle("我的与设置")
        .sheet(isPresented: $showSyncSheet) {
            TVSyncSettingsView(sync: sync)
        }
        .sheet(isPresented: $showQuarkQR) {
            TVQuarkQRView(store: store)
        }
    }
}

@MainActor
private final class TVQuarkQRController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loadingQR
        case waitingScan
        case exchangingCookie
        case succeeded(String?)
        case expired
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var qrImage: UIImage?

    private var pollTask: Task<Void, Never>?
    private let ciContext = CIContext()
    private let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private let qrSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 15
        return URLSession(configuration: cfg)
    }()

    func start(onCookie: @escaping @MainActor (String) async -> Void) {
        stop()
        phase = .loadingQR
        qrImage = nil
        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await self.fetchQRToken()
                var comps = URLComponents(string: "https://su.quark.cn/4_eMHBJ")!
                comps.queryItems = [
                    URLQueryItem(name: "token", value: token),
                    URLQueryItem(name: "client_id", value: "532"),
                    URLQueryItem(name: "ssb", value: "weblogin"),
                ]
                guard let url = comps.url else { throw OpenListError("生成二维码失败") }
                self.qrImage = self.renderQR(url.absoluteString)
                self.phase = .waitingScan

                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    let poll = try await self.pollTicket(token: token)
                    switch poll {
                    case .waiting: continue
                    case .expired:
                        self.phase = .expired
                        return
                    case .ticket(let st):
                        self.phase = .exchangingCookie
                        let (cookie, nick) = try await self.exchangeTicket(serviceTicket: st)
                        self.phase = .succeeded(nick)
                        await onCookie(cookie)
                        return
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                self.phase = .failed(error.localizedDescription)
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private enum PollOutcome { case waiting, expired, ticket(String) }

    private func fetchQRToken() async throws -> String {
        let reqID = UUID().uuidString.lowercased()
        let url = URL(string: "https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin?client_id=532&v=1.2&request_id=\(reqID)")!
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
        let (data, _) = try await qrSession.data(for: req)
        struct Resp: Decodable {
            let status: Int
            let message: String?
            let data: Body?
            struct Body: Decodable { let members: Members?; struct Members: Decodable { let token: String? } }
        }
        let d = try JSONDecoder().decode(Resp.self, from: data)
        guard d.status == 2_000_000, let t = d.data?.members?.token, !t.isEmpty else {
            throw OpenListError(d.message ?? "获取二维码失败")
        }
        return t
    }

    private func pollTicket(token: String) async throws -> PollOutcome {
        let reqID = UUID().uuidString.lowercased()
        var comps = URLComponents(string: "https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: "532"),
            URLQueryItem(name: "v", value: "1.2"),
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "request_id", value: reqID),
        ]
        var req = URLRequest(url: comps.url!, timeoutInterval: 15)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
        let (data, _) = try await qrSession.data(for: req)
        struct Resp: Decodable {
            let status: Int
            let message: String?
            let data: Body?
            struct Body: Decodable { let members: Members?; struct Members: Decodable { let service_ticket: String? } }
        }
        let d = try JSONDecoder().decode(Resp.self, from: data)
        if d.status == 2_000_000, let st = d.data?.members?.service_ticket, !st.isEmpty { return .ticket(st) }
        if d.status == 50_004_002 { return .expired }
        if d.status == 50_004_001 { return .waiting }
        throw OpenListError(d.message ?? "查询扫码状态异常")
    }

    private func exchangeTicket(serviceTicket: String) async throws -> (String, String?) {
        var cookieMap: [String: String] = [:]
        func merge(_ resp: URLResponse, _ url: URL) {
            guard let http = resp as? HTTPURLResponse else { return }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
            }
            for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url) {
                cookieMap[c.name] = c.value
            }
        }
        func req(_ url: URL) async throws -> Data {
            var r = URLRequest(url: url, timeoutInterval: 20)
            r.setValue(ua, forHTTPHeaderField: "User-Agent")
            r.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
            if !cookieMap.isEmpty {
                r.setValue(cookieMap.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            }
            let (data, resp) = try await qrSession.data(for: r)
            merge(resp, url)
            return data
        }
        _ = try? await req(URL(string: "https://pan.quark.cn/list")!)
        var infoComps = URLComponents(string: "https://pan.quark.cn/account/info")!
        infoComps.queryItems = [URLQueryItem(name: "st", value: serviceTicket), URLQueryItem(name: "lw", value: "scan")]
        let infoData = try await req(infoComps.url!)
        struct AccountResp: Decodable { let data: D?; struct D: Decodable { let nickname: String? } }
        let nick = (try? JSONDecoder().decode(AccountResp.self, from: infoData))?.data?.nickname
        _ = try? await req(URL(string: "https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc&uc_param_str=")!)
        _ = try? await req(URL(string: "https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home")!)
        guard cookieMap["__pus"] != nil || cookieMap["__puus"] != nil else {
            throw OpenListError("未获取到有效夸克 Cookie，请刷新重试")
        }
        let cookieStr = cookieMap.keys.sorted().map { "\($0)=\(cookieMap[$0] ?? "")" }.joined(separator: "; ")
        return (cookieStr, nick)
    }

    private func renderQR(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = ciContext.createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

private struct TVQuarkQRView: View {
    @ObservedObject var store: MediaLibraryStore
    @StateObject private var qr = TVQuarkQRController()
    @Environment(\.dismiss) private var dismiss
    @State private var mountPath = "/Quark-Web"

    var body: some View {
        NavigationStack {
            VStack(spacing: 28) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(.white).frame(width: 340, height: 340)
                    if let img = qr.qrImage {
                        Image(uiImage: img)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 300, height: 300)
                    } else {
                        ProgressView()
                    }
                }

                Group {
                    switch qr.phase {
                    case .loadingQR: Text("正在请求夸克登录二维码…")
                    case .waitingScan: Text("请用手机「夸克 App」扫描屏幕二维码并确认登录")
                    case .exchangingCookie: Text("已扫码，正在提取网盘凭证并更新挂载…")
                    case .succeeded(let nick): Text("登录成功\(nick.map { "（\($0)）" } ?? "")！")
                    case .expired: Text("二维码已过期，请点击下方刷新")
                    case .failed(let msg): Text(msg).foregroundStyle(.red)
                    case .idle: Text("准备扫码…")
                    }
                }
                .font(.title3)

                HStack(spacing: 20) {
                    Button("刷新二维码") { startFlow() }
                    Button("关闭") { dismiss() }
                }
            }
            .padding(48)
            .navigationTitle("夸克网盘扫码授权")
        }
        .onAppear { startFlow() }
        .onDisappear { qr.stop() }
    }

    private func startFlow() {
        qr.start { cookie in
            if let existing = store.storages.first(where: { $0.driver.lowercased().contains("quark") }) {
                try? await store.updateQuarkCookie(existing, newCookie: cookie)
            } else {
                try? await store.addQuarkStorage(mountPath: mountPath, cookie: cookie)
            }
        }
    }
}
