import CoreImage.CIFilterBuiltins
import SwiftUI

enum AppTab: Hashable {
    case library
    case history
    case files
    case account
}

struct FolderDestination: Hashable {
    let title: String
    let path: String
}

struct MediaDetailDestination: Hashable {
    let item: MediaItem
}

struct MainMediaRootView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var selectedTab: AppTab = .library
    @State private var libraryPath = NavigationPath()
    @State private var historyPath = NavigationPath()
    @State private var filesPath = NavigationPath()
    @State private var accountPath = NavigationPath()
    @State private var searchQuery = ""

    var body: some View {
        ZStack {
            tabRoot
            if store.isPreparingPlayback {
                preparingOverlay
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

    @ViewBuilder
    private var tabRoot: some View {
        if #available(iOS 26.0, *) {
            TabView(selection: $selectedTab) {
                Tab("媒体库", systemImage: "film.stack", value: AppTab.library) {
                    NavigationStack(path: $libraryPath) {
                        LibraryTabView(store: store, sync: sync, searchQuery: $searchQuery)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("历史", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                    NavigationStack(path: $historyPath) {
                        HistoryTabView(store: store, sync: sync)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: AppTab.files) {
                    NavigationStack(path: $filesPath) {
                        DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("我的", systemImage: "person.crop.circle", value: AppTab.account) {
                    NavigationStack(path: $accountPath) {
                        AccountAndStorageTabView(store: store, sync: sync)
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabBarMinimizeBehavior(.onScrollDown)
        } else if #available(iOS 18.0, *) {
            TabView(selection: $selectedTab) {
                Tab("媒体库", systemImage: "film.stack", value: AppTab.library) {
                    NavigationStack(path: $libraryPath) {
                        LibraryTabView(store: store, sync: sync, searchQuery: $searchQuery)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("历史", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                    NavigationStack(path: $historyPath) {
                        HistoryTabView(store: store, sync: sync)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: AppTab.files) {
                    NavigationStack(path: $filesPath) {
                        DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                            .navigationDestination(for: MediaDetailDestination.self) { dest in
                                MediaDetailView(item: dest.item, store: store, sync: sync)
                            }
                    }
                }
                Tab("我的", systemImage: "person.crop.circle", value: AppTab.account) {
                    NavigationStack(path: $accountPath) {
                        AccountAndStorageTabView(store: store, sync: sync)
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
        } else {
            TabView(selection: $selectedTab) {
                NavigationStack(path: $libraryPath) {
                    LibraryTabView(store: store, sync: sync, searchQuery: $searchQuery)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                        .navigationDestination(for: MediaDetailDestination.self) { dest in
                            MediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("媒体库", systemImage: "film.stack") }
                .tag(AppTab.library)

                NavigationStack(path: $historyPath) {
                    HistoryTabView(store: store, sync: sync)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                        .navigationDestination(for: MediaDetailDestination.self) { dest in
                            MediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("历史", systemImage: "clock.arrow.circlepath") }
                .tag(AppTab.history)

                NavigationStack(path: $filesPath) {
                    DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                        .navigationDestination(for: MediaDetailDestination.self) { dest in
                            MediaDetailView(item: dest.item, store: store, sync: sync)
                        }
                }
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(AppTab.files)

                NavigationStack(path: $accountPath) {
                    AccountAndStorageTabView(store: store, sync: sync)
                }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
                .tag(AppTab.account)
            }
        }
    }

    @ViewBuilder
    private var preparingOverlay: some View {
        let pill = HStack(spacing: 10) {
            ProgressView()
            Text("正在加载")
                .font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)

        if #available(iOS 26.0, *) {
            GlassEffectContainer {
                pill.glassEffect(.regular.interactive(), in: Capsule())
            }
        } else {
            pill.background(.ultraThinMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.18), radius: 12, y: 4)
        }
    }
}

// MARK: - 1. 媒体库

struct LibraryTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @Binding var searchQuery: String
    @ObservedObject private var metaStore = MediaMetadataStore.shared
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @State private var showLibraryManager = false
    @State private var rematchItem: MediaItem?
    @State private var selectedSectionFilter: String? = nil

    private var columns: [GridItem] {
        if hSizeClass == .compact {
            return [GridItem(.adaptive(minimum: 112, maximum: 156), spacing: 12)]
        }
        return [GridItem(.adaptive(minimum: 156, maximum: 205), spacing: 18)]
    }

    private var visibleSections: [LibraryFolderSection] {
        guard let filter = selectedSectionFilter else { return store.librarySections }
        let matched = store.librarySections.filter { $0.folderPath == filter }
        return matched.isEmpty ? store.librarySections : matched
    }

    var body: some View {
        LibrarySearchContainer(store: store, searchQuery: $searchQuery) {
            libraryContent
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("媒体库")
        .searchable(
            text: $searchQuery,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: "搜索片名、演员、年份或文件"
        )
        .onSubmit(of: .search) {
            let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            var updated = (UserDefaults.standard.stringArray(forKey: "openlist.recentSearches") ?? [])
                .filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
            updated.insert(trimmed, at: 0)
            UserDefaults.standard.set(Array(updated.prefix(10)), forKey: "openlist.recentSearches")
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task {
                        await metaStore.scrapeItems(store.libraryItems, store: store, force: true)
                    }
                } label: {
                    if metaStore.isScraping {
                        ProgressView()
                    } else {
                        Image(systemName: "sparkles")
                    }
                }
                .accessibilityLabel("重新刮削海报")
                .disabled(metaStore.isScraping || store.libraryItems.isEmpty)

                Button {
                    showLibraryManager = true
                } label: {
                    Image(systemName: "folder.badge.gearshape")
                }
                .accessibilityLabel("媒体库管理")

                Button {
                    Task {
                        await sync.syncIfSignedIn()
                        await store.discoverLibraryRoot(forceRefresh: true)
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
            }
        }
        .sheet(isPresented: $showLibraryManager) {
            LibraryManagementSheet(store: store, sync: sync)
        }
        .sheet(item: $rematchItem) { target in
            MediaRematchSheet(item: target, metaStore: metaStore)
        }
        .task(id: store.libraryItems.map(\.path).joined(separator: "|")) {
            await metaStore.scrapeItems(store.libraryItems, store: store, force: false)
        }
        .onChange(of: sync.mediaOverrides) { _ in
            Task {
                await metaStore.scrapeItems(store.libraryItems, store: store, force: false)
            }
        }
        .onChange(of: sync.libraryFolders) { _ in
            if let filter = selectedSectionFilter, !sync.libraryFolders.contains(filter) {
                selectedSectionFilter = nil
            }
            Task { await store.discoverLibraryRoot(forceRefresh: false) }
        }
    }

    private var libraryContent: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if store.librarySections.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            filterChip(title: "全部 (\(store.librarySections.count))", isSelected: selectedSectionFilter == nil) {
                                selectedSectionFilter = nil
                            }
                            ForEach(store.librarySections) { section in
                                filterChip(title: section.folderTitle, isSelected: selectedSectionFilter == section.folderPath) {
                                    selectedSectionFilter = section.folderPath
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }

                if let err = store.libraryError, store.librarySections.isEmpty && store.libraryItems.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "externaldrive.badge.exclamationmark")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("重新加载") {
                            Task { await store.discoverLibraryRoot(forceRefresh: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 48)
                } else if store.isLoadingLibrary && store.librarySections.isEmpty {
                    HStack {
                        Spacer()
                        ProgressView("正在加载媒体库…")
                        Spacer()
                    }
                    .padding(.vertical, 48)
                } else {
                    ForEach(visibleSections) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(alignment: .center) {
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
                                    ProgressView()
                                } else if !store.isUsingCustomLibraryFolders {
                                    Button {
                                        showLibraryManager = true
                                    } label: {
                                        Label("选择文件夹", systemImage: "folder.badge.plus")
                                            .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                            .padding(.horizontal)

                            if let secErr = section.error {
                                Text("刷新失败：\(secErr)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal)
                            }
                            if section.items.isEmpty {
                                if section.error == nil {
                                    Text("该收藏文件夹暂无内容")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal)
                                }
                            } else {
                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(section.items) { item in
                                        NavigationLink(value: MediaDetailDestination(item: item)) {
                                            MediaGridCard(item: item, metadata: metaStore.metadata(for: item.path))
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            Button {
                                                if item.isDir {
                                                    store.playDirectoryPrimaryVideo(at: item.path)
                                                } else if item.isVideo {
                                                    store.playVideo(at: item.path)
                                                }
                                            } label: {
                                                Label(item.isDir ? "直接播放主影片" : "立即播放", systemImage: "play.fill")
                                            }
                                            Button {
                                                rematchItem = item
                                            } label: {
                                                Label("修正海报匹配", systemImage: "wand.and.stars")
                                            }
                                            if item.isDir {
                                                Button {
                                                    sync.toggleLibraryFolder(item.path)
                                                } label: {
                                                    Label(
                                                        sync.isInLibrary(item.path) ? "移出媒体库" : "加入媒体库",
                                                        systemImage: sync.isInLibrary(item.path) ? "star.slash" : "star.fill"
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 14)
        }
        .refreshable {
            await store.refreshLibraryUserInitiated()
        }
    }

    private func filterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    isSelected ? Color.accentColor : Color(.secondarySystemGroupedBackground),
                    in: Capsule()
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }
}

private struct LibrarySearchContainer<Content: View>: View {
    @ObservedObject var store: MediaLibraryStore
    @Binding var searchQuery: String
    @Environment(\.isSearching) private var isSearching
    @ViewBuilder let content: () -> Content

    var body: some View {
        let hasQuery = !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isSearching || hasQuery {
            SearchTabView(store: store, query: $searchQuery, embeddedInLibrary: true)
        } else {
            content()
        }
    }
}

private struct OptionalSearchNavigationModifier: ViewModifier {
    let enabled: Bool
    @Binding var query: String
    let onSubmit: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .navigationTitle("搜索")
                .searchable(text: $query, prompt: "搜索片名、演员、年份或文件")
        } else {
            content
        }
    }
}

struct CachedRemoteImage<Placeholder: View>: View {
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

// MARK: - 1.5 播放历史

private enum HistoryFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case inProgress = "未看完"
    case completed = "已看完"

    var id: String { rawValue }
}

private struct HistoryGroup: Identifiable {
    let id: String
    let title: String
    let items: [(path: String, entry: PlaybackProgressEntry)]
}

struct HistoryTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @ObservedObject private var metaStore = MediaMetadataStore.shared

    @State private var filter: HistoryFilter = .all
    @State private var showClearConfirm = false

    private var filteredEntries: [(path: String, entry: PlaybackProgressEntry)] {
        sync.allHistoryEntriesSorted.filter { _, entry in
            let ratio = entry.duration > 0 ? (entry.position / entry.duration) : 0
            let isDone = entry.position <= 0 || ratio >= 0.95
            switch filter {
            case .all:
                return true
            case .inProgress:
                return !isDone
            case .completed:
                return isDone
            }
        }
    }

    private var groupedEntries: [HistoryGroup] {
        let cal = Calendar.current
        let now = Date()
        var today: [(path: String, entry: PlaybackProgressEntry)] = []
        var yesterday: [(path: String, entry: PlaybackProgressEntry)] = []
        var week: [(path: String, entry: PlaybackProgressEntry)] = []
        var earlier: [(path: String, entry: PlaybackProgressEntry)] = []

        for pair in filteredEntries {
            let date = Date(timeIntervalSince1970: TimeInterval(pair.entry.updated_at))
            if cal.isDateInToday(date) {
                today.append(pair)
            } else if cal.isDateInYesterday(date) {
                yesterday.append(pair)
            } else if let diff = cal.dateComponents([.day], from: date, to: now).day, diff < 7 {
                week.append(pair)
            } else {
                earlier.append(pair)
            }
        }

        var groups: [HistoryGroup] = []
        if !today.isEmpty { groups.append(HistoryGroup(id: "today", title: "今天", items: today)) }
        if !yesterday.isEmpty { groups.append(HistoryGroup(id: "yesterday", title: "昨天", items: yesterday)) }
        if !week.isEmpty { groups.append(HistoryGroup(id: "week", title: "最近 7 天", items: week)) }
        if !earlier.isEmpty { groups.append(HistoryGroup(id: "earlier", title: "更早", items: earlier)) }
        return groups
    }

    var body: some View {
        List {
            Section {
                Picker("筛选", selection: $filter) {
                    ForEach(HistoryFilter.allCases) { f in
                        Text(f.rawValue).tag(f)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
            }

            if groupedEntries.isEmpty {
                Section {
                    EmptyStateLabel(
                        title: filter == .all ? "暂无观看历史" : "该分类下暂无记录",
                        systemImage: "clock.arrow.circlepath",
                        subtitle: sync.isSignedIn ? "播放影片后将自动记录并多端同步" : "登录后可同步各设备的播放进度"
                    )
                    .listRowBackground(Color.clear)
                }
            } else {
                ForEach(groupedEntries) { group in
                    Section(group.title) {
                        ForEach(group.items, id: \.path) { item in
                            let parentDir = (item.path as NSString).deletingLastPathComponent
                            let meta = metaStore.metadata(for: item.path) ?? metaStore.metadata(for: parentDir)
                            Button {
                                store.playVideo(at: item.path)
                            } label: {
                                HistoryRowCard(path: item.path, entry: item.entry, metadata: meta)
                            }
                            .buttonStyle(.plain)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) {
                                    sync.removePlaybackProgress(path: item.path)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    store.playVideo(at: item.path)
                                } label: {
                                    Label(isCompleted(item.entry) ? "重新播放" : "继续播放", systemImage: "play.fill")
                                }
                                if !parentDir.isEmpty && parentDir != "/" {
                                    let parentName = (parentDir as NSString).lastPathComponent
                                    NavigationLink(value: MediaDetailDestination(item: MediaItem(
                                        name: parentName,
                                        path: parentDir,
                                        size: 0,
                                        isDir: true,
                                        modified: "",
                                        thumb: ""
                                    ))) {
                                        Label("查看详情", systemImage: "info.circle")
                                    }
                                }
                                Divider()
                                Button(role: .destructive) {
                                    sync.removePlaybackProgress(path: item.path)
                                } label: {
                                    Label("删除记录", systemImage: "trash")
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("历史")
        .refreshable {
            await Task { @MainActor in
                await sync.syncIfSignedIn()
            }.value
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await sync.syncIfSignedIn() }
                    } label: {
                        Label("立即同步云端", systemImage: "arrow.triangle.2.circlepath")
                    }
                    Button(role: .destructive) {
                        showClearConfirm = true
                    } label: {
                        Label("清空全部历史", systemImage: "trash")
                    }
                    .disabled(sync.allHistoryEntriesSorted.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .confirmationDialog("确定清空全部播放历史吗？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                sync.clearAllPlaybackProgress()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("清空后将同步删除云端记录。")
        }
    }

    private func isCompleted(_ entry: PlaybackProgressEntry) -> Bool {
        entry.position <= 0 || (entry.duration > 0 && entry.position / entry.duration >= 0.95)
    }
}

private struct HistoryRowCard: View {
    let path: String
    let entry: PlaybackProgressEntry
    let metadata: MediaMetadata?

    private var fileName: String {
        (path as NSString).lastPathComponent
    }

    private var cleanTitle: String {
        if let m = metadata, m.matched, let t = m.title, !t.isEmpty {
            return t
        }
        return MediaItem(name: fileName, path: path, size: 0, isDir: false, modified: "", thumb: "").displayTitle
    }

    private var episodeSubtitle: String? {
        guard let m = metadata, m.matched, let t = m.title, !t.isEmpty else { return nil }
        let fileDisplay = MediaItem(name: fileName, path: path, size: 0, isDir: false, modified: "", thumb: "").displayTitle
        if fileDisplay.lowercased() == t.lowercased() { return nil }
        return fileDisplay
    }

    private var isCompleted: Bool {
        entry.position <= 0 || (entry.duration > 0 && entry.position / entry.duration >= 0.95)
    }

    private var progressRatio: Double {
        if isCompleted { return 1.0 }
        guard entry.duration > 0 else { return 0 }
        return min(max(entry.position / entry.duration, 0), 1)
    }

    private var statusText: String {
        if isCompleted { return "已看完" }
        let remaining = max(0, entry.duration - entry.position)
        let percent = Int((progressRatio * 100).rounded())
        return "\(percent)% · 剩余 \(formatDuration(remaining))"
    }

    private var relativeTimeText: String {
        let date = Date(timeIntervalSince1970: TimeInterval(entry.updated_at))
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_Hans")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                CachedRemoteImage(relativePath: metadata?.backdrop_path ?? metadata?.poster_path, contentMode: .fill) {
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.22, blue: 0.36), Color(red: 0.08, green: 0.11, blue: 0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
                .frame(width: 112, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                Image(systemName: isCompleted ? "checkmark.circle.fill" : "play.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(isCompleted ? Color.green : Color.white)
                    .shadow(radius: 2)
                    .padding(5)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(cleanTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                if let sub = episodeSubtitle {
                    Text(sub)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                ProgressView(value: progressRatio)
                    .tint(isCompleted ? .green : .accentColor)

                HStack(spacing: 6) {
                    Text(statusText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isCompleted ? .green : .secondary)
                    Spacer(minLength: 4)
                    Text("\(entry.device) · \(relativeTimeText)")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func formatDuration(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

private struct MediaGridCard: View {
    let item: MediaItem
    let metadata: MediaMetadata?

    private var cardGradient: LinearGradient {
        let hash = abs(item.name.hashValue)
        let palettes: [[Color]] = [
            [Color(red: 0.14, green: 0.24, blue: 0.42), Color(red: 0.08, green: 0.12, blue: 0.24)],
            [Color(red: 0.28, green: 0.17, blue: 0.36), Color(red: 0.12, green: 0.09, blue: 0.20)],
            [Color(red: 0.13, green: 0.30, blue: 0.31), Color(red: 0.07, green: 0.15, blue: 0.18)],
            [Color(red: 0.33, green: 0.21, blue: 0.16), Color(red: 0.15, green: 0.10, blue: 0.09)],
        ]
        let colors = palettes[hash % palettes.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var shownTitle: String {
        if let m = metadata, m.matched, let t = m.title, !t.isEmpty {
            return t
        }
        return item.displayTitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack {
                CachedRemoteImage(relativePath: metadata?.poster_path, contentMode: .fill) {
                    ZStack(alignment: .bottomLeading) {
                        cardGradient
                        Image(systemName: item.isDir ? "film.stack.fill" : (item.isVideo ? "play.rectangle.fill" : "doc.fill"))
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(12)
                    }
                }

                VStack {
                    HStack(spacing: 6) {
                        if metadata?.is_collection == true || metadata?.media_type == "collection" {
                            Text("合集")
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.9), in: Capsule())
                                .foregroundStyle(.white)
                        } else if let rating = metadata?.displayRating {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.yellow)
                                Text(rating)
                                    .font(.caption2.bold())
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.62), in: Capsule())
                            .foregroundStyle(.white)
                        }
                        Spacer()
                        if let topTag = item.badges.first(where: { $0 == "4K" || $0 == "HDR" || $0 == "DV" }) {
                            Text(topTag)
                                .font(.caption2.bold())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(.black.opacity(0.62), in: Capsule())
                                .foregroundStyle(.white)
                        }
                    }
                    Spacer()
                }
                .padding(7)
            }
            .aspectRatio(2.0 / 3.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: .black.opacity(0.14), radius: 5, y: 2)

            Text(shownTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(.primary)

            HStack(spacing: 5) {
                if let y = metadata?.year, metadata?.matched == true, !y.isEmpty {
                    Text(y)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let g = metadata?.genres?.first, metadata?.matched == true {
                    Text("· \(g)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else if let b = item.badges.first {
                    Text(b)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.14), in: Capsule())
                        .foregroundStyle(Color.accentColor)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CollectionGroupTab: Identifiable, Hashable {
    let id: String
    let label: String
    let items: [MediaItem]
}

struct MediaDetailView: View {
    let item: MediaItem
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @ObservedObject private var metaStore = MediaMetadataStore.shared

    @State private var childItems: [MediaItem] = []
    @State private var collectionGroups: [CollectionGroupTab] = []
    @State private var selectedGroupId: String = "__all__"
    @State private var versionDirs: [MediaItem] = []
    @State private var selectedVersionPath: String? = nil
    @State private var versionItemsByPath: [String: [MediaItem]] = [:]
    @State private var isLoadingVersionItems = false
    @State private var isLoadingChildren = false
    @State private var showRematchSheet = false
    @State private var castItem: PlaybackItem?
    @State private var isPreparingCast = false

    private var meta: MediaMetadata? {
        metaStore.metadata(for: item.path)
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

    private var isCollectionItem: Bool {
        meta?.is_collection == true || meta?.media_type == "collection"
    }

    private var displayedCollectionItems: [MediaItem] {
        if collectionGroups.isEmpty { return childItems }
        if selectedGroupId == "__all__" { return collectionGroups.flatMap(\.items) }
        return collectionGroups.first(where: { $0.id == selectedGroupId })?.items ?? childItems
    }

    private let collectionColumns = [GridItem(.adaptive(minimum: 112, maximum: 165), spacing: 14)]

    private func filterChipButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: Capsule())
                .foregroundStyle(active ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ZStack(alignment: .bottomLeading) {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 270)
                        .overlay {
                            CachedRemoteImage(relativePath: meta?.backdrop_path ?? meta?.poster_path, contentMode: .fill) {
                                LinearGradient(
                                    colors: [Color(red: 0.14, green: 0.22, blue: 0.36), Color(red: 0.08, green: 0.10, blue: 0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            }
                            .allowsHitTesting(false)
                        }
                        .clipped()
                        .overlay(
                            LinearGradient(
                                colors: [.clear, .black.opacity(0.45), Color(.systemGroupedBackground)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )

                    HStack(alignment: .bottom, spacing: 14) {
                        CachedRemoteImage(relativePath: meta?.poster_path, contentMode: .fill) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                                Image(systemName: item.isDir ? "film.stack.fill" : "play.rectangle.fill")
                                    .font(.title)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 102, height: 152)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.32), radius: 10, y: 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(meta?.matched == true ? (meta?.title ?? item.displayTitle) : item.displayTitle)
                                .font(.title2.bold())
                                .lineLimit(2)

                            if let orig = meta?.original_title, !orig.isEmpty, orig != meta?.title {
                                Text(orig)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            HStack(spacing: 8) {
                                if let r = meta?.displayRating {
                                    Label(r, systemImage: "star.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.orange)
                                }
                                if let y = meta?.year, !y.isEmpty {
                                    Text(y).font(.caption).foregroundStyle(.secondary)
                                }
                                if let rt = meta?.displayRuntime {
                                    Text(rt).font(.caption).foregroundStyle(.secondary)
                                }
                            }

                            if let dir = meta?.director, !dir.isEmpty {
                                Text("导演：\(dir)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 18) {
                    if let genres = meta?.genres, !genres.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(genres.prefix(5), id: \.self) { g in
                                    Text(g)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                                }
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if !isCollectionItem {
                            if let primary = primaryPlayable {
                                Button {
                                    store.playVideo(at: primary.path)
                                } label: {
                                    if let resume = savedResumeEntry {
                                        Label("继续观看 \(formatSeconds(resume.position))", systemImage: "play.fill")
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                            .frame(maxWidth: .infinity)
                                    } else {
                                        Label("立即播放", systemImage: "play.fill")
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.8)
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)

                                Button {
                                    prepareCast(path: primary.path, isDirectory: false)
                                } label: {
                                    if isPreparingCast {
                                        ProgressView()
                                    } else {
                                        Label("投屏", systemImage: "airplayvideo")
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(isPreparingCast)
                            } else if item.isDir {
                                Button {
                                    store.playDirectoryPrimaryVideo(at: item.path)
                                } label: {
                                    Label("播放主影片", systemImage: "play.fill")
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)

                                Button {
                                    prepareCast(path: item.path, isDirectory: true)
                                } label: {
                                    if isPreparingCast {
                                        ProgressView()
                                    } else {
                                        Label("投屏", systemImage: "airplayvideo")
                                            .lineLimit(1)
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.large)
                                .fixedSize(horizontal: true, vertical: false)
                                .disabled(isPreparingCast)
                            }
                        }

                        Button {
                            showRematchSheet = true
                        } label: {
                            Label("修正匹配", systemImage: "wand.and.stars")
                                .lineLimit(1)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    if let overview = meta?.overview, !overview.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("剧情简介")
                                .font(.headline)
                            Text(overview)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let cast = meta?.cast, !cast.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("演职员表")
                                .font(.headline)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 12) {
                                    ForEach(cast) { person in
                                        VStack(alignment: .leading, spacing: 5) {
                                            CachedRemoteImage(relativePath: person.profile_path, contentMode: .fill) {
                                                ZStack {
                                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                        .fill(Color(.secondarySystemGroupedBackground))
                                                    Image(systemName: "person.fill")
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                            .frame(width: 74, height: 96)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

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
                                        .frame(width: 74, alignment: .leading)
                                    }
                                }
                            }
                        }
                    }

                    if item.isDir {
                        VStack(alignment: .leading, spacing: 12) {
                            if isCollectionItem {
                                HStack {
                                    Text("合集影片 (\(displayedCollectionItems.count))")
                                        .font(.headline)
                                    if isLoadingChildren {
                                        ProgressView()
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

                                LazyVGrid(columns: collectionColumns, spacing: 16) {
                                    ForEach(displayedCollectionItems) { child in
                                        NavigationLink(value: MediaDetailDestination(item: child)) {
                                            MediaGridCard(item: child, metadata: metaStore.metadata(for: child.path))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            } else if !versionDirs.isEmpty {
                                HStack {
                                    Text("版本与剧集 (\(activeVersionItems.count))")
                                        .font(.headline)
                                    if isLoadingChildren || isLoadingVersionItems {
                                        ProgressView()
                                    }
                                }

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(versionDirs) { dir in
                                            filterChipButton(MediaClassifier.qualityVersionLabel(dir.name), active: selectedVersionPath == dir.path) {
                                                selectedVersionPath = dir.path
                                                Task { await loadVersionFolder(dir) }
                                            }
                                        }
                                    }
                                }

                                ForEach(activeVersionItems) { entry in
                                    detailNavigationOrPlayRow(entry)
                                }

                                if !childItems.isEmpty {
                                    Text("其他片源 (\(childItems.count))")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.top, 4)
                                    ForEach(childItems) { child in
                                        detailNavigationOrPlayRow(child)
                                    }
                                }
                            } else {
                                HStack {
                                    Text(meta?.media_type == "tv" ? "选集列表 (\(childItems.count))" : "片源内容 (\(childItems.count))")
                                        .font(.headline)
                                    if isLoadingChildren {
                                        ProgressView()
                                    }
                                }
                                ForEach(childItems) { child in
                                    detailNavigationOrPlayRow(child)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 28)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(meta?.matched == true ? (meta?.title ?? item.displayTitle) : item.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item.isDir {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        sync.toggleLibraryFolder(item.path)
                    } label: {
                        Image(systemName: sync.isInLibrary(item.path) ? "star.fill" : "star")
                    }
                }
            }
        }
        .sheet(isPresented: $showRematchSheet) {
            MediaRematchSheet(item: item, metaStore: metaStore)
        }
        .sheet(item: $castItem) { playback in
            CastControlSheet(item: playback, initialTime: playback.initialPosition) { _ in
                castItem = nil
            }
        }
        .task(id: item.path) {
            await loadDetailContents()
        }
    }

    private func prepareCast(path: String, isDirectory: Bool) {
        guard !isPreparingCast else { return }
        isPreparingCast = true
        Task {
            defer { isPreparingCast = false }
            do {
                if isDirectory {
                    castItem = try await store.resolveDirectoryPrimaryPlaybackItem(at: path)
                } else {
                    castItem = try await store.resolvePlaybackItem(at: path)
                }
            } catch {
                store.alertMessage = "准备投屏失败：\(error.localizedDescription)"
            }
        }
    }

    @ViewBuilder
    private func detailNavigationOrPlayRow(_ child: MediaItem) -> some View {
        if child.isDir {
            NavigationLink(value: MediaDetailDestination(item: child)) {
                detailChildRow(child)
            }
            .buttonStyle(.plain)
        } else {
            Button {
                if child.isVideo || MediaClassifier.isAudioFile(child.name) {
                    store.playVideo(at: child.path)
                }
            } label: {
                detailChildRow(child)
            }
            .buttonStyle(.plain)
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

            var builtGroups: [CollectionGroupTab] = []
            var groupedPaths: Set<String> = []
            var flattenedForScrape: [MediaItem] = []

            for sub in sortedBase where sub.isDir && MediaClassifier.isCollectionGroupFolderName(sub.name) {
                if let subRaw = try? await store.listDirectory(path: sub.path, forceRefresh: false) {
                    let subMedia = store.sortMediaItems(subRaw.filter { MediaClassifier.isDisplayableMedia($0, allowAudio: false) })
                    if subMedia.count >= 2 {
                        builtGroups.append(CollectionGroupTab(
                            id: sub.path,
                            label: MediaClassifier.collectionGroupLabel(sub.name),
                            items: subMedia
                        ))
                        groupedPaths.insert(sub.path)
                        flattenedForScrape.append(contentsOf: subMedia)
                    }
                }
            }

            if !builtGroups.isEmpty {
                let remaining = sortedBase.filter { !groupedPaths.contains($0.path) }
                if !remaining.isEmpty {
                    builtGroups.append(CollectionGroupTab(id: "__direct__", label: "正片/其他", items: remaining))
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

    private func detailChildRow(_ child: MediaItem) -> some View {
        let childMeta = metaStore.metadata(for: child.path)
        let prog = sync.savedProgress(for: child.path)
        return HStack(spacing: 12) {
            if let poster = childMeta?.poster_path, !poster.isEmpty {
                CachedRemoteImage(relativePath: poster, contentMode: .fill) { Color.clear }
                    .frame(width: 40, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: child.isDir ? "folder.fill" : (child.isVideo ? "play.circle.fill" : "doc.text.fill"))
                    .font(.title3)
                    .foregroundStyle(child.isVideo ? Color.accentColor : Color.secondary)
                    .frame(width: 32)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(childMeta?.matched == true ? (childMeta?.title ?? child.displayTitle) : child.displayTitle)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Text(child.name)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let prog, prog.position >= 3, prog.duration > 0 {
                    Text("已看 \(formatSeconds(prog.position))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            if !child.isDir && child.size > 0 {
                Text(child.formattedSize)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func formatSeconds(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}

struct MediaRematchSheet: View {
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
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    TextField("输入片名搜索 TMDB", text: $query)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.search)
                        .onSubmit { Task { await runSearch() } }
                    Button("搜索") {
                        Task { await runSearch() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isSearching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.horizontal)

                if let errorText {
                    Text(errorText).font(.caption).foregroundStyle(.red).padding(.horizontal)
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
                                CachedRemoteImage(relativePath: cand.poster_path, contentMode: .fill) {
                                    RoundedRectangle(cornerRadius: 6).fill(Color(.secondarySystemGroupedBackground))
                                }
                                .frame(width: 48, height: 70)
                                .clipShape(RoundedRectangle(cornerRadius: 6))

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(cand.title).font(.subheadline.weight(.semibold))
                                        if !cand.year.isEmpty {
                                            Text("(\(cand.year))").font(.caption).foregroundStyle(.secondary)
                                        }
                                        Text(cand.media_type == "tv" ? "剧集" : "电影")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    if !cand.overview.isEmpty {
                                        Text(cand.overview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("修正影片匹配")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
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

// MARK: - 2. 文件浏览

struct DirectoryBrowserView: View {
    enum SortMode: String, CaseIterable {
        case name = "名称"
        case size = "大小"
    }

    let title: String
    let path: String
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject private var sync = CloudSyncManager.shared

    @State private var items: [MediaItem] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var sortMode: SortMode = .name

    private var sortedItems: [MediaItem] {
        items.sorted { a, b in
            if a.isDir != b.isDir { return a.isDir && !b.isDir }
            switch sortMode {
            case .name:
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .size:
                return a.size > b.size
            }
        }
    }

    var body: some View {
        List {
            if let errorText, items.isEmpty {
                Section {
                    VStack(spacing: 10) {
                        Text(errorText).foregroundStyle(.secondary)
                        Button("重试") { Task { await load(force: true) } }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
            } else if items.isEmpty && !isLoading {
                EmptyStateLabel(title: "空目录", systemImage: "folder", subtitle: "当前目录下没有文件")
            } else {
                ForEach(sortedItems) { item in
                    if item.isDir {
                        NavigationLink(value: FolderDestination(title: item.displayTitle, path: item.path)) {
                            DirectoryRow(item: item, isFavorited: sync.isInLibrary(item.path))
                        }
                        .contextMenu {
                            Button {
                                sync.toggleLibraryFolder(item.path)
                            } label: {
                                Label(
                                    sync.isInLibrary(item.path) ? "移出媒体库" : "加入媒体库",
                                    systemImage: sync.isInLibrary(item.path) ? "star.slash" : "star.fill"
                                )
                            }
                        }
                    } else {
                        Button {
                            if item.isVideo {
                                store.playVideo(at: item.path)
                            }
                        } label: {
                            DirectoryRow(item: item, isFavorited: false)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if CloudSyncManager.normalizeLibraryPath(path) != "/" {
                    Button {
                        sync.toggleLibraryFolder(path)
                    } label: {
                        Image(systemName: sync.isInLibrary(path) ? "star.fill" : "star")
                            .foregroundStyle(sync.isInLibrary(path) ? Color.yellow : Color.accentColor)
                    }
                    .accessibilityLabel(sync.isInLibrary(path) ? "移出媒体库" : "加入媒体库")
                }
                Menu {
                    Picker("排序", selection: $sortMode) {
                        ForEach(SortMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    Button {
                        Task { await load(force: true) }
                    } label: {
                        Label("强制刷新目录", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .overlay {
            if isLoading && items.isEmpty {
                ProgressView("加载目录…")
            }
        }
        .task(id: path) {
            await load(force: false)
        }
        .onChange(of: sync.storageSyncRevision) { _ in
            Task { await load(force: true) }
        }
        .refreshable {
            await Task { @MainActor in
                await load(force: true)
            }.value
        }
    }

    private func load(force: Bool) async {
        isLoading = true
        errorText = nil
        defer { isLoading = false }
        do {
            items = try await store.listDirectory(path: path, forceRefresh: force)
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private struct EmptyStateLabel: View {
    let title: String
    let systemImage: String
    let subtitle: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 36))
                .foregroundStyle(.secondary)
            Text(title)
                .font(.headline)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }
}

private struct DirectoryRow: View {
    let item: MediaItem
    var isFavorited: Bool = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: item.isDir ? "folder.fill" : (item.isVideo ? "play.circle.fill" : "doc.text"))
                .font(.title2)
                .foregroundStyle(item.isDir ? Color.accentColor : (item.isVideo ? Color.pink : Color.secondary))
                .frame(width: 32)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if item.isDir {
                        Text(isFavorited ? "文件夹 · 已在媒体库" : "文件夹")
                            .font(.caption)
                            .foregroundStyle(isFavorited ? Color.accentColor : Color.secondary)
                    } else {
                        Text(item.formattedSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(item.badges.filter { $0 != item.formattedSize }.prefix(3), id: \.self) { tag in
                            Text(tag)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.12), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            }

            Spacer(minLength: 4)

            if isFavorited {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
            } else if item.isVideo {
                Text("原画")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - 3. 搜索

private enum SearchResultFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case media = "影视"
    case files = "文件"

    var id: String { rawValue }
}

struct SearchTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject private var metaStore = MediaMetadataStore.shared
    @Binding var query: String
    var embeddedInLibrary: Bool = false

    @State private var results: [MediaItem] = []
    @State private var isRemoteSearching = false
    @State private var searchTask: Task<Void, Never>?
    @State private var filter: SearchResultFilter = .all
    @State private var recentQueries: [String] = UserDefaults.standard.stringArray(forKey: "openlist.recentSearches") ?? []

    private let recentKey = "openlist.recentSearches"

    private var filteredResults: [MediaItem] {
        switch filter {
        case .all:
            return results
        case .media:
            return results.filter { item in
                let meta = metaStore.metadata(for: item.path)
                return item.isVideo || (meta?.matched == true) || item.isDir
            }
        case .files:
            return results.filter { !$0.isDir }
        }
    }

    var body: some View {
        List {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                if !recentQueries.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recentQueries, id: \.self) { recent in
                                    Button {
                                        query = recent
                                    } label: {
                                        Text(recent)
                                            .font(.caption.weight(.medium))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                    } header: {
                        HStack {
                            Text("最近搜索")
                            Spacer()
                            Button("清空") {
                                recentQueries = []
                                UserDefaults.standard.removeObject(forKey: recentKey)
                            }
                            .font(.caption)
                        }
                    }
                }

                EmptyStateLabel(
                    title: "秒搜媒体库",
                    systemImage: "magnifyingglass",
                    subtitle: "支持片名、中文译名、演员、年份与文件名即时检索"
                )
                .listRowBackground(Color.clear)
            } else {
                if !results.isEmpty {
                    Section {
                        Picker("类型", selection: $filter) {
                            ForEach(SearchResultFilter.allCases) { f in
                                Text(f.rawValue).tag(f)
                            }
                        }
                        .pickerStyle(.segmented)
                        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        .listRowBackground(Color.clear)
                    }
                }

                if filteredResults.isEmpty && isRemoteSearching {
                    HStack {
                        Spacer()
                        ProgressView("正在检索网盘与索引…")
                        Spacer()
                    }
                    .padding(.vertical, 30)
                    .listRowBackground(Color.clear)
                } else if filteredResults.isEmpty {
                    EmptyStateLabel(
                        title: "未找到结果",
                        systemImage: "magnifyingglass",
                        subtitle: "没有匹配「\(trimmed)」的影片或文件"
                    )
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(filteredResults) { item in
                        let meta = metaStore.metadata(for: item.path)
                        if item.isDir {
                            if meta?.matched == true {
                                NavigationLink(value: MediaDetailDestination(item: item)) {
                                    SearchResultRow(item: item, metadata: meta)
                                }
                            } else {
                                NavigationLink(value: FolderDestination(title: item.displayTitle, path: item.path)) {
                                    SearchResultRow(item: item, metadata: meta)
                                }
                            }
                        } else {
                            Button {
                                saveRecentQuery(trimmed)
                                if item.isVideo { store.playVideo(at: item.path) }
                            } label: {
                                SearchResultRow(item: item, metadata: meta)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if isRemoteSearching {
                        HStack(spacing: 8) {
                            Spacer()
                            ProgressView()
                                .controlSize(.small)
                            Text("正在深度检索网盘…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                        }
                        .listRowBackground(Color.clear)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .modifier(OptionalSearchNavigationModifier(enabled: !embeddedInLibrary, query: $query, onSubmit: {
            saveRecentQuery(query)
        }))
        .onAppear {
            if embeddedInLibrary {
                runSearch(for: query)
            }
        }
        .onSubmit(of: .search) {
            saveRecentQuery(query)
        }
        .onChange(of: query) { newValue in
            runSearch(for: newValue)
        }
    }

    private func runSearch(for rawValue: String) {
        searchTask?.cancel()
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            results = []
            isRemoteSearching = false
            return
        }

        // Tier 1: instant local index + TMDB metadata search (<10ms)
        let localHits = store.instantLocalSearch(query: trimmed)
        results = localHits
        isRemoteSearching = true

        // Tier 2: debounced native /api/fs/search + bounded concurrent BFS streaming
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 260_000_000)
            guard !Task.isCancelled else { return }
            await store.streamRemoteSearch(query: trimmed) { batch in
                guard !Task.isCancelled else { return }
                results = batch
            }
            guard !Task.isCancelled else { return }
            isRemoteSearching = false
        }
    }

    private func saveRecentQuery(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = recentQueries.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        updated.insert(trimmed, at: 0)
        recentQueries = Array(updated.prefix(10))
        UserDefaults.standard.set(recentQueries, forKey: recentKey)
    }
}

private struct SearchResultRow: View {
    let item: MediaItem
    let metadata: MediaMetadata?

    private var parentPath: String {
        let p = (item.path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    private var displayTitle: String {
        if let m = metadata, m.matched, let t = m.title, !t.isEmpty { return t }
        return item.displayTitle
    }

    var body: some View {
        HStack(spacing: 12) {
            if let poster = metadata?.poster_path, !poster.isEmpty {
                CachedRemoteImage(relativePath: poster, contentMode: .fill) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color(.tertiarySystemFill))
                }
                .frame(width: 42, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: item.isDir ? "folder.fill" : (item.isVideo ? "film" : "doc"))
                    .font(.system(size: 20))
                    .foregroundStyle(item.isDir ? Color.accentColor : Color.secondary)
                    .frame(width: 42, height: 42)
                    .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    if let year = metadata?.year, !year.isEmpty {
                        Text(year)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    if let rating = metadata?.displayRating {
                        HStack(spacing: 2) {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.yellow)
                            Text(rating)
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    if !item.isDir && item.size > 0 {
                        Text(item.formattedSize)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(parentPath)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 4. 我的与云盘管理

struct AccountAndStorageTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var showSyncSheet = false
    @State private var showLibraryManager = false
    @State private var showAddStorageSheet = false
    @State private var editingStorage: ManagedStorage?
    @State private var showAdvancedConsole = false

    var body: some View {
        List {
            Section("云端同步账户") {
                HStack(spacing: 12) {
                    Image(systemName: sync.isSignedIn ? "icloud.fill" : "icloud.slash")
                        .font(.title2)
                        .foregroundStyle(sync.isSignedIn ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sync.isSignedIn ? sync.email : "未登录")
                            .font(.headline)
                        Text(sync.isSignedIn ? "\(sync.statusMessage) · \(sync.serverURL)" : "登录即可跨 Mac / iPad / iPhone / Pixel 同步片源与进度")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(sync.isSignedIn ? "管理" : "登录") {
                        showSyncSheet = true
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }

                if sync.isSignedIn {
                    Button {
                        Task {
                            try? await sync.syncNow(mode: .merge)
                            store.invalidateCachesForSync()
                            await store.loadStorages()
                            await store.discoverLibraryRoot(forceRefresh: true)
                        }
                    } label: {
                        HStack {
                            Label("立即同步云端存储与续播进度", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            if sync.isSyncing { ProgressView().controlSize(.small) }
                        }
                    }
                    .disabled(sync.isSyncing)
                }
            }

            Section {
                if sync.libraryFolders.isEmpty {
                    Text("当前未自定义，媒体库将自动展示默认片源目录。点击下方可选择任意文件夹加入媒体库。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(sync.libraryFolders, id: \.self) { folderPath in
                        HStack {
                            Image(systemName: "star.fill")
                                .foregroundStyle(.yellow)
                            VStack(alignment: .leading, spacing: 2) {
                                let name = (folderPath as NSString).lastPathComponent
                                Text(name.isEmpty ? folderPath : name)
                                    .font(.headline)
                                Text(folderPath)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                sync.removeLibraryFolder(folderPath)
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onDelete { offsets in
                        for idx in offsets {
                            sync.removeLibraryFolder(sync.libraryFolders[idx])
                        }
                    }
                }

                Button {
                    showLibraryManager = true
                } label: {
                    Label("管理媒体库文件夹", systemImage: "folder.badge.gearshape")
                }
            } header: {
                Text("媒体库管理 (\(sync.libraryFolders.count))")
            } footer: {
                Text("选中的文件夹内容将直接展示在「媒体库」首页，并通过 Cloudflare 自动同步到 Mac 与 Pixel。")
            }

            Section {
                if store.storages.isEmpty && store.isLoadingStorages {
                    ProgressView("正在读取云盘片源…")
                } else if store.storages.isEmpty {
                    Text("暂无云盘片源，点击下方添加即可同步到所有设备。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.storages) { st in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(st.mountPath)
                                    .font(.headline)
                                Spacer()
                                Text(st.disabled ? "已停用" : (st.status == "work" ? "正常" : st.status))
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background((st.disabled ? Color.secondary : (st.status == "work" ? Color.green : Color.orange)).opacity(0.15), in: Capsule())
                                    .foregroundStyle(st.disabled ? Color.secondary : (st.status == "work" ? Color.green : Color.orange))
                            }
                            HStack {
                                Text("驱动：\(st.driver)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if st.driver == "Quark" || st.driver == "115 Cloud" {
                                    Button {
                                        editingStorage = st
                                    } label: {
                                        Label("扫码更新", systemImage: "qrcode.viewfinder")
                                            .font(.caption.weight(.medium))
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                Task { await store.deleteStorage(st) }
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                Task { await store.toggleStorage(st) }
                            } label: {
                                Label(st.disabled ? "启用" : "停用", systemImage: st.disabled ? "play" : "pause")
                            }
                            .tint(.orange)
                        }
                        .contextMenu {
                            if st.driver == "Quark" || st.driver == "115 Cloud" {
                                Button {
                                    editingStorage = st
                                } label: {
                                    Label(st.driver == "115 Cloud" ? "扫码更新 115 授权" : "扫码更新夸克授权", systemImage: "qrcode.viewfinder")
                                }
                            }
                            Button(st.disabled ? "启用片源" : "停用片源") {
                                Task { await store.toggleStorage(st) }
                            }
                            Button("删除片源", role: .destructive) {
                                Task { await store.deleteStorage(st) }
                            }
                        }
                    }
                }

                Button {
                    showAddStorageSheet = true
                } label: {
                    Label("添加云盘片源", systemImage: "plus.circle.fill")
                }
            } header: {
                Text("云盘片源管理")
            } footer: {
                Text("新增或修改的云盘配置会自动加密并同步至 Cloudflare，Mac 与 Pixel 无需再次配置。")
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
                Button("底层服务控制台（高级）") {
                    showAdvancedConsole = true
                }
                .foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("我的")
        .task {
            await store.loadStorages()
            await sync.refreshDevices()
        }
        .refreshable {
            await Task { @MainActor in
                await sync.syncIfSignedIn()
                store.invalidateCachesForSync()
                await store.loadStorages()
                await sync.refreshDevices()
            }.value
        }
        .sheet(isPresented: $showSyncSheet) {
            SyncSettingsView(sync: sync) {
                Task {
                    await store.loadStorages()
                    await store.discoverLibraryRoot(forceRefresh: true)
                }
            }
        }
        .sheet(isPresented: $showLibraryManager) {
            LibraryManagementSheet(store: store, sync: sync)
        }
        .sheet(isPresented: $showAddStorageSheet) {
            AddStorageSheet(store: store)
        }
        .sheet(item: $editingStorage) { st in
            EditQuarkCookieSheet(storage: st, store: store)
        }
        .sheet(isPresented: $showAdvancedConsole) {
            AdvancedOpenListConsoleSheet(store: store)
        }
    }
}

@MainActor
final class QuarkQRLoginController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loadingQR
        case waitingScan
        case exchangingCookie
        case succeeded(nickname: String?)
        case expired
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var qrImage: UIImage?
    @Published var qrURL: URL?

    private var pollTask: Task<Void, Never>?
    private let ciContext = CIContext()
    private let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private let qrSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 30
        return URLSession(configuration: cfg)
    }()

    func start(onCookieCaptured: @escaping @MainActor (String, String?) async -> Void) {
        stop()
        phase = .loadingQR
        qrImage = nil
        qrURL = nil

        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await self.fetchQRToken()
                guard !Task.isCancelled else { return }

                var comps = URLComponents(string: "https://su.quark.cn/4_eMHBJ")!
                comps.queryItems = [
                    URLQueryItem(name: "token", value: token),
                    URLQueryItem(name: "client_id", value: "532"),
                    URLQueryItem(name: "ssb", value: "weblogin"),
                    URLQueryItem(name: "uc_param_str", value: ""),
                    URLQueryItem(name: "uc_biz_str", value: "S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0"),
                ]
                guard let url = comps.url else {
                    throw OpenListError("无法生成夸克登录二维码地址。")
                }
                self.qrURL = url
                self.qrImage = self.renderQRImage(url.absoluteString)
                self.phase = .waitingScan

                while !Task.isCancelled {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    let poll = try await self.pollTicket(token: token)
                    switch poll {
                    case .waiting:
                        continue
                    case .expired:
                        self.phase = .expired
                        return
                    case .ticket(let st):
                        self.phase = .exchangingCookie
                        let (cookie, nickname) = try await self.exchangeTicketForCookies(serviceTicket: st)
                        guard !Task.isCancelled else { return }
                        self.phase = .succeeded(nickname: nickname)
                        await onCookieCaptured(cookie, nickname)
                        return
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private enum PollOutcome {
        case waiting
        case expired
        case ticket(String)
    }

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
            struct Body: Decodable {
                let members: Members?
                struct Members: Decodable { let token: String? }
            }
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        guard decoded.status == 2_000_000, let token = decoded.data?.members?.token, !token.isEmpty else {
            throw OpenListError(decoded.message ?? "获取夸克登录二维码失败（\(decoded.status)）。")
        }
        return token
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
            struct Body: Decodable {
                let members: Members?
                struct Members: Decodable { let service_ticket: String? }
            }
        }
        let decoded = try JSONDecoder().decode(Resp.self, from: data)
        if decoded.status == 2_000_000, let st = decoded.data?.members?.service_ticket, !st.isEmpty {
            return .ticket(st)
        }
        if decoded.status == 50_004_002 {
            return .expired
        }
        if decoded.status == 50_004_001 {
            return .waiting
        }
        throw OpenListError(decoded.message ?? "扫码状态查询异常（\(decoded.status)）。")
    }

    private func exchangeTicketForCookies(serviceTicket: String) async throws -> (cookie: String, nickname: String?) {
        var cookieMap: [String: String] = [:]

        func mergeCookies(_ response: URLResponse, url: URL) {
            guard let http = response as? HTTPURLResponse else { return }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields {
                if let ks = k as? String, let vs = v as? String {
                    headers[ks] = vs
                }
            }
            for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: url) {
                cookieMap[c.name] = c.value
            }
        }

        func request(_ url: URL, referer: String) async throws -> Data {
            var req = URLRequest(url: url, timeoutInterval: 20)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue(referer, forHTTPHeaderField: "Referer")
            req.setValue("https://pan.quark.cn", forHTTPHeaderField: "Origin")
            if !cookieMap.isEmpty {
                let header = cookieMap.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
                req.setValue(header, forHTTPHeaderField: "Cookie")
            }
            let (data, resp) = try await qrSession.data(for: req)
            mergeCookies(resp, url: url)
            return data
        }

        // 4a. Seed ctoken on pan.quark.cn
        _ = try? await request(URL(string: "https://pan.quark.cn/list")!, referer: "https://pan.quark.cn/")

        // 4b. Verify service_ticket at /account/info -> issues __pus, __kp, __kps, __ktd, __uid
        var infoComps = URLComponents(string: "https://pan.quark.cn/account/info")!
        infoComps.queryItems = [
            URLQueryItem(name: "st", value: serviceTicket),
            URLQueryItem(name: "lw", value: "scan"),
        ]
        let infoData = try await request(infoComps.url!, referer: "https://pan.quark.cn/")
        struct AccountResp: Decodable {
            let success: Bool?
            let msg: String?
            let data: AccountData?
            struct AccountData: Decodable { let nickname: String? }
        }
        let info = try? JSONDecoder().decode(AccountResp.self, from: infoData)
        if let info, info.success == false {
            throw OpenListError(info.msg ?? "夸克账号票据兑换失败。")
        }

        // 4c–4e. Touch drive-pc.quark.cn endpoints to obtain and refresh __puus
        _ = try? await request(URL(string: "https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc&uc_param_str=")!, referer: "https://pan.quark.cn/")
        _ = try? await request(URL(string: "https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home")!, referer: "https://pan.quark.cn/")
        _ = try? await request(URL(string: "https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid=0&_page=1&_size=1&_fetch_total=1&_fetch_sub_dirs=0&_sort=file_type:asc,updated_at:desc")!, referer: "https://pan.quark.cn/")

        guard cookieMap["__pus"] != nil || cookieMap["__puus"] != nil else {
            throw OpenListError("已确认登录，但未收到夸克网盘 Cookie（__pus/__puus），请刷新二维码重试。")
        }
        let finalCookie = cookieMap.keys.sorted().map { "\($0)=\(cookieMap[$0] ?? "")" }.joined(separator: "; ")
        return (finalCookie, info?.data?.nickname)
    }

    private func renderQRImage(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private struct QuarkQRCodePanel: View {
    @ObservedObject var qr: QuarkQRLoginController
    let onRefresh: () -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 210, height: 210)
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)

                if let image = qr.qrImage {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 184, height: 184)
                        .opacity(qr.phase == .expired ? 0.15 : 1.0)
                } else if qr.phase == .loadingQR {
                    ProgressView("生成二维码中…")
                        .tint(.gray)
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 56))
                        .foregroundStyle(.gray.opacity(0.5))
                }

                if qr.phase == .expired {
                    Button {
                        onRefresh()
                    } label: {
                        Label("点击刷新", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            statusLabel

            HStack(spacing: 12) {
                Button {
                    onRefresh()
                } label: {
                    Label("刷新二维码", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                if let url = qr.qrURL {
                    Button {
                        openURL(url)
                    } label: {
                        Label("本机打开夸克授权", systemImage: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var statusLabel: some View {
        switch qr.phase {
        case .idle, .loadingQR:
            Text("正在连接夸克官方登录服务…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .waitingScan:
            Text("请使用手机夸克 App 扫一扫上方二维码")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        case .exchangingCookie:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("已确认扫码，正在自动获取登录态并保存…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.accentColor)
            }
        case .succeeded(let nick):
            Label(
                nick.map { "已授权账号「\($0)」，正在同步片源…" } ?? "授权成功，正在保存并同步…",
                systemImage: "checkmark.circle.fill"
            )
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.green)
        case .expired:
            Text("二维码已过期，请点击刷新后重新扫码")
                .font(.footnote)
                .foregroundStyle(.orange)
        case .failed(let msg):
            Text(msg)
                .font(.footnote)
                .foregroundStyle(.red)
                .multilineTextAlignment(.center)
        }
    }
}

private enum OneOneFiveLoginSource: String, CaseIterable, Identifiable {
    case tv
    case alipaymini
    case wechatmini
    case linux
    case web

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tv: return "电视端 (TV · 推荐)"
        case .alipaymini: return "支付宝小程序"
        case .wechatmini: return "微信小程序"
        case .linux: return "Linux 端"
        case .web: return "网页端"
        }
    }
}

@MainActor
private final class OneOneFiveQRLoginController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case loadingQR
        case waitingScan
        case scannedWaitingConfirm
        case exchangingCookie
        case succeeded(nickname: String?)
        case expired
        case failed(String)
    }

    @Published var phase: Phase = .idle
    @Published var qrImage: UIImage?
    @Published var qrText: String?

    private var pollTask: Task<Void, Never>?
    private let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    private let qrSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 40
        cfg.timeoutIntervalForResource = 50
        return URLSession(configuration: cfg)
    }()

    func start(source: OneOneFiveLoginSource, onCookieCaptured: @escaping @MainActor (String, String?) async -> Void) {
        stop()
        phase = .loadingQR
        qrImage = nil
        qrText = nil

        pollTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await self.fetchToken()
                guard !Task.isCancelled else { return }
                self.qrText = token.qrcode
                self.qrImage = self.renderQRImage(token.qrcode)
                self.phase = .waitingScan

                let deadline = Date().addingTimeInterval(300)
                while !Task.isCancelled && Date() < deadline {
                    let poll = try await self.pollStatus(token: token)
                    guard !Task.isCancelled else { return }
                    switch poll {
                    case .waiting:
                        self.phase = .waitingScan
                        try await Task.sleep(nanoseconds: 500_000_000)
                    case .scanned:
                        self.phase = .scannedWaitingConfirm
                        try await Task.sleep(nanoseconds: 800_000_000)
                    case .expired:
                        self.phase = .expired
                        return
                    case .confirmed:
                        self.phase = .exchangingCookie
                        let (cookie, nickname) = try await self.exchangeCookie(uid: token.uid, source: source)
                        guard !Task.isCancelled else { return }
                        self.phase = .succeeded(nickname: nickname)
                        await onCookieCaptured(cookie, nickname)
                        return
                    }
                }
                if !Task.isCancelled {
                    self.phase = .expired
                }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    self.phase = .failed(error.localizedDescription)
                }
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    private struct TokenInfo {
        let uid: String
        let time: String
        let sign: String
        let qrcode: String
    }

    private enum PollOutcome {
        case waiting
        case scanned
        case confirmed
        case expired
    }

    private func isStateOK(_ obj: [String: Any]) -> Bool {
        if let b = obj["state"] as? Bool { return b }
        if let i = obj["state"] as? Int { return i == 1 }
        if let n = obj["state"] as? NSNumber { return n.intValue == 1 }
        if let s = obj["state"] as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    private func fetchToken() async throws -> TokenInfo {
        let url = URL(string: "https://qrcodeapi.115.com/api/1.0/web/1.0/token")!
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        let (data, _) = try await qrSession.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              isStateOK(json),
              let body = json["data"] as? [String: Any],
              let uid = body["uid"] as? String, !uid.isEmpty,
              let sign = body["sign"] as? String, !sign.isEmpty,
              let qrcode = body["qrcode"] as? String, !qrcode.isEmpty else {
            throw OpenListError("获取 115 登录二维码失败，请稍后重试。")
        }
        let timeStr: String
        if let t = body["time"] as? String { timeStr = t }
        else if let n = body["time"] as? NSNumber { timeStr = n.stringValue }
        else { throw OpenListError("115 二维码缺少时间戳。") }
        return TokenInfo(uid: uid, time: timeStr, sign: sign, qrcode: qrcode)
    }

    private func pollStatus(token: TokenInfo) async throws -> PollOutcome {
        var comps = URLComponents(string: "https://qrcodeapi.115.com/get/status/")!
        comps.queryItems = [
            URLQueryItem(name: "uid", value: token.uid),
            URLQueryItem(name: "time", value: token.time),
            URLQueryItem(name: "sign", value: token.sign),
        ]
        var req = URLRequest(url: comps.url!, timeoutInterval: 35)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://115.com/", forHTTPHeaderField: "Referer")

        let data: Data
        do {
            (data, _) = try await qrSession.data(for: req)
        } catch let urlErr as URLError where urlErr.code == .timedOut {
            // Long-poll endpoint naturally times out when nobody scanned yet.
            return .waiting
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .waiting
        }
        let code = (json["code"] as? NSNumber)?.intValue ?? 0
        if !isStateOK(json) || code == 40199002 {
            return .expired
        }
        guard let body = json["data"] as? [String: Any] else {
            return .waiting
        }
        let status = (body["status"] as? NSNumber)?.intValue
        guard let status else { return .waiting }
        switch status {
        case 0: return .waiting
        case 1: return .scanned
        case 2: return .confirmed
        case -1, -2: return .expired
        default: return .waiting
        }
    }

    private func exchangeCookie(uid: String, source: OneOneFiveLoginSource) async throws -> (String, String?) {
        let url = URL(string: "https://passportapi.115.com/app/1.0/\(source.rawValue)/1.0/login/qrcode")!
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://115.com", forHTTPHeaderField: "Origin")
        req.setValue("https://115.com/", forHTTPHeaderField: "Referer")
        let encoded = uid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? uid
        req.httpBody = Data("account=\(encoded)".utf8)

        let (data, response) = try await qrSession.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              isStateOK(json) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw OpenListError(msg ?? "115 登录票据兑换失败。")
        }
        let body = json["data"] as? [String: Any]
        let nick = (body?["user_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }

        var cookieMap: [String: String] = [:]
        if let ckDict = body?["cookie"] as? [String: Any] {
            for (k, v) in ckDict {
                let s = String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
                if !k.isEmpty && !s.isEmpty { cookieMap[k] = s }
            }
        }
        if cookieMap.isEmpty,
           let httpResp = response as? HTTPURLResponse,
           let headerFields = httpResp.allHeaderFields as? [String: String],
           let respURL = httpResp.url {
            for c in HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: respURL) {
                if !c.name.isEmpty && !c.value.isEmpty { cookieMap[c.name] = c.value }
            }
        }
        let upperKeys = Set(cookieMap.keys.map { $0.uppercased() })
        guard upperKeys.contains("UID"), upperKeys.contains("CID"), upperKeys.contains("SEID") else {
            throw OpenListError("未获取到完整的 115 Cookie（缺少 UID/CID/SEID），请刷新重试。")
        }

        let priority = ["UID", "CID", "SEID", "KID"]
        var parts: [String] = []
        var used: Set<String> = []
        for pk in priority {
            if let hit = cookieMap.first(where: { $0.key.uppercased() == pk }) {
                parts.append("\(pk)=\(hit.value)")
                used.insert(hit.key)
            }
        }
        for (k, v) in cookieMap.sorted(by: { $0.key < $1.key }) where !used.contains(k) {
            parts.append("\(k)=\(v)")
        }
        return (parts.joined(separator: "; "), nick)
    }

    private func renderQRImage(_ string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

private struct OneOneFiveQRCodePanel: View {
    @ObservedObject var qr: OneOneFiveQRLoginController
    @Binding var source: OneOneFiveLoginSource
    let onRefresh: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Picker("防互踢通道", selection: $source) {
                ForEach(OneOneFiveLoginSource.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.menu)

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.white)
                    .frame(width: 210, height: 210)
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)

                if let image = qr.qrImage {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 184, height: 184)
                        .opacity(qr.phase == .expired ? 0.15 : 1.0)
                } else if qr.phase == .loadingQR {
                    ProgressView("生成二维码中…").tint(.gray)
                } else {
                    Image(systemName: "qrcode")
                        .font(.system(size: 56))
                        .foregroundStyle(.gray.opacity(0.5))
                }

                if qr.phase == .expired {
                    Button {
                        onRefresh()
                    } label: {
                        Label("点击刷新", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                }
            }

            switch qr.phase {
            case .idle, .loadingQR:
                Text("正在连接 115 登录服务…").font(.footnote).foregroundStyle(.secondary)
            case .waitingScan:
                Text("请使用 115 App 扫描上方二维码").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
            case .scannedWaitingConfirm:
                Text("已扫码，请在 115 App 上点击确认登录").font(.footnote.weight(.semibold)).foregroundStyle(Color.accentColor)
            case .exchangingCookie:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("已确认扫码，正在自动获取登录态并保存…").font(.footnote.weight(.medium)).foregroundStyle(Color.accentColor)
                }
            case .succeeded(let nick):
                Label(nick.map { "已授权账号「\($0)」，正在同步片源…" } ?? "授权成功，正在保存并同步…", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.green)
            case .expired:
                Text("二维码已过期，请点击刷新后重新扫码").font(.footnote).foregroundStyle(.orange)
            case .failed(let msg):
                Text(msg).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
            }

            Button {
                onRefresh()
            } label: {
                Label("刷新二维码", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

private struct AddStorageSheet: View {
    enum Kind: String, CaseIterable {
        case quark = "夸克网盘"
        case cloud115 = "115 网盘"
        case webdav = "WebDAV"
    }

    @ObservedObject var store: MediaLibraryStore
    @StateObject private var qr = QuarkQRLoginController()
    @StateObject private var qr115 = OneOneFiveQRLoginController()
    @Environment(\.dismiss) private var dismiss

    @State private var kind: Kind = .quark
    @State private var source115: OneOneFiveLoginSource = .tv
    @State private var mountPath = "/Quark-Web"
    @State private var showManualCookie = false
    @State private var cookie = ""
    @State private var webdavURL = ""
    @State private var webdavUser = ""
    @State private var webdavPass = ""
    @State private var busy = false
    @State private var errMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("片源类型", selection: $kind) {
                    ForEach(Kind.allCases, id: \.self) { k in
                        Text(k.rawValue).tag(k)
                    }
                }
                .pickerStyle(.segmented)

                TextField("挂载路径（例如 /Quark-Web 或 /115-Cloud）", text: $mountPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if kind == .quark {
                    Section {
                        QuarkQRCodePanel(qr: qr) {
                            startQRFlow()
                        }
                    } header: {
                        Text("扫码登录夸克网盘")
                    } footer: {
                        Text("扫码确认后会自动完成鉴权、挂载到片源并加密同步至其他设备，无需手动复制 Cookie。")
                    }

                    DisclosureGroup("高级：手动粘贴 Cookie", isExpanded: $showManualCookie) {
                        TextField("粘贴夸克网页版 Cookie", text: $cookie, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            saveManualQuark()
                        } label: {
                            HStack {
                                Spacer()
                                if busy { ProgressView().padding(.trailing, 6) }
                                Text("使用 Cookie 保存并同步").fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(busy || mountPath.trimmingCharacters(in: .whitespaces).isEmpty || cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else if kind == .cloud115 {
                    Section {
                        OneOneFiveQRCodePanel(qr: qr115, source: $source115) {
                            start115QRFlow()
                        }
                    } header: {
                        Text("扫码登录 115 网盘")
                    } footer: {
                        Text("默认使用 TV 通道避免踢掉手机 115 App 或网页端登录；扫码后会自动开启本地代理防 403 并同步到全部设备。")
                    }

                    DisclosureGroup("高级：手动粘贴 Cookie", isExpanded: $showManualCookie) {
                        TextField("UID=...; CID=...; SEID=...; KID=...", text: $cookie, axis: .vertical)
                            .lineLimit(3...6)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            saveManual115()
                        } label: {
                            HStack {
                                Spacer()
                                if busy { ProgressView().padding(.trailing, 6) }
                                Text("使用 Cookie 保存并同步").fontWeight(.semibold)
                                Spacer()
                            }
                        }
                        .disabled(busy || mountPath.trimmingCharacters(in: .whitespaces).isEmpty || cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    TextField("WebDAV 地址（https://...）", text: $webdavURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("用户名", text: $webdavUser)
                        .textInputAutocapitalization(.never)
                    SecureField("密码", text: $webdavPass)

                    Button {
                        saveWebDAV()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text("保存并自动云同步").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(busy || mountPath.trimmingCharacters(in: .whitespaces).isEmpty || webdavURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let errMsg {
                    Text(errMsg).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle("添加云盘片源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        qr.stop()
                        qr115.stop()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if store.storages.contains(where: { $0.mountPath == "/Quark-Web" }) {
                    mountPath = "/Quark-2"
                }
                if kind == .quark {
                    startQRFlow()
                }
            }
            .onChange(of: kind) { newKind in
                cookie = ""
                errMsg = nil
                switch newKind {
                case .quark:
                    qr115.stop()
                    if mountPath.hasPrefix("/115") || mountPath == "/WebDAV" {
                        mountPath = store.storages.contains(where: { $0.mountPath == "/Quark-Web" }) ? "/Quark-2" : "/Quark-Web"
                    }
                    startQRFlow()
                case .cloud115:
                    qr.stop()
                    if mountPath.hasPrefix("/Quark") || mountPath == "/WebDAV" {
                        mountPath = store.storages.contains(where: { $0.mountPath == "/115-Cloud" }) ? "/115-Cloud-2" : "/115-Cloud"
                    }
                    start115QRFlow()
                case .webdav:
                    qr.stop()
                    qr115.stop()
                    if mountPath.hasPrefix("/Quark") || mountPath.hasPrefix("/115") {
                        mountPath = "/WebDAV"
                    }
                }
            }
            .onChange(of: source115) { _ in
                if kind == .cloud115 {
                    start115QRFlow()
                }
            }
            .onDisappear {
                qr.stop()
                qr115.stop()
            }
        }
    }

    private func startQRFlow() {
        errMsg = nil
        qr.start { capturedCookie, _ in
            busy = true
            defer { busy = false }
            do {
                try await store.addQuarkStorage(mountPath: mountPath, cookie: capturedCookie)
                dismiss()
            } catch {
                errMsg = error.localizedDescription
            }
        }
    }

    private func start115QRFlow() {
        errMsg = nil
        let chosenSource = source115
        qr115.start(source: chosenSource) { capturedCookie, _ in
            busy = true
            defer { busy = false }
            do {
                try await store.add115Storage(mountPath: mountPath, cookie: capturedCookie, source: chosenSource.rawValue)
                dismiss()
            } catch {
                errMsg = error.localizedDescription
            }
        }
    }

    private func saveManualQuark() {
        busy = true
        errMsg = nil
        Task {
            defer { busy = false }
            do {
                try await store.addQuarkStorage(mountPath: mountPath, cookie: cookie)
                qr.stop()
                dismiss()
            } catch {
                errMsg = error.localizedDescription
            }
        }
    }

    private func saveManual115() {
        busy = true
        errMsg = nil
        let chosenSource = source115
        Task {
            defer { busy = false }
            do {
                try await store.add115Storage(mountPath: mountPath, cookie: cookie, source: chosenSource.rawValue)
                qr115.stop()
                dismiss()
            } catch {
                errMsg = error.localizedDescription
            }
        }
    }

    private func saveWebDAV() {
        busy = true
        errMsg = nil
        Task {
            defer { busy = false }
            do {
                try await store.addWebDAVStorage(mountPath: mountPath, address: webdavURL, username: webdavUser, password: webdavPass)
                dismiss()
            } catch {
                errMsg = error.localizedDescription
            }
        }
    }
}

private struct EditQuarkCookieSheet: View {
    let storage: ManagedStorage
    @ObservedObject var store: MediaLibraryStore
    @StateObject private var qr = QuarkQRLoginController()
    @StateObject private var qr115 = OneOneFiveQRLoginController()
    @Environment(\.dismiss) private var dismiss

    @State private var source115: OneOneFiveLoginSource = .tv
    @State private var showManualCookie = false
    @State private var cookie = ""
    @State private var busy = false
    @State private var errMsg: String?

    private var is115: Bool { storage.driver == "115 Cloud" }

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("挂载路径", value: storage.mountPath)

                if is115 {
                    Section {
                        OneOneFiveQRCodePanel(qr: qr115, source: $source115) {
                            startQRFlow()
                        }
                    } header: {
                        Text("扫码重新授权 115 网盘")
                    } footer: {
                        Text("默认使用 TV 通道防互踢；扫码后会自动更新凭证并同步到全部设备。")
                    }
                } else {
                    Section {
                        QuarkQRCodePanel(qr: qr) {
                            startQRFlow()
                        }
                    } header: {
                        Text("扫码重新授权夸克网盘")
                    } footer: {
                        Text("当夸克登录过期或需要切换账号时，直接扫码即可自动替换凭证并同步到全部设备。")
                    }
                }

                if let errMsg {
                    Text(errMsg).foregroundStyle(.red).font(.footnote)
                }

                DisclosureGroup("高级：手动粘贴 Cookie", isExpanded: $showManualCookie) {
                    TextField(is115 ? "新的 115 Cookie" : "新的夸克 Cookie", text: $cookie, axis: .vertical)
                        .lineLimit(4...8)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        busy = true
                        errMsg = nil
                        Task {
                            defer { busy = false }
                            do {
                                if is115 {
                                    try await store.update115Cookie(storage, newCookie: cookie, source: source115.rawValue)
                                    qr115.stop()
                                } else {
                                    try await store.updateQuarkCookie(storage, newCookie: cookie)
                                    qr.stop()
                                }
                                dismiss()
                            } catch {
                                errMsg = error.localizedDescription
                            }
                        }
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Text("更新并同步到所有设备").fontWeight(.semibold)
                            Spacer()
                        }
                    }
                    .disabled(busy || cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle(is115 ? "更新 115 授权" : "更新夸克授权")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        qr.stop()
                        qr115.stop()
                        dismiss()
                    }
                }
            }
            .onAppear {
                startQRFlow()
            }
            .onChange(of: source115) { _ in
                if is115 {
                    startQRFlow()
                }
            }
            .onDisappear {
                qr.stop()
                qr115.stop()
            }
        }
    }

    private func startQRFlow() {
        errMsg = nil
        if is115 {
            let chosenSource = source115
            qr115.start(source: chosenSource) { capturedCookie, _ in
                busy = true
                defer { busy = false }
                do {
                    try await store.update115Cookie(storage, newCookie: capturedCookie, source: chosenSource.rawValue)
                    dismiss()
                } catch {
                    errMsg = error.localizedDescription
                }
            }
        } else {
            qr.start { capturedCookie, _ in
                busy = true
                defer { busy = false }
                do {
                    try await store.updateQuarkCookie(storage, newCookie: capturedCookie)
                    dismiss()
                } catch {
                    errMsg = error.localizedDescription
                }
            }
        }
    }
}

private struct AdvancedOpenListConsoleSheet: View {
    @ObservedObject var store: MediaLibraryStore
    @StateObject private var browser = BrowserController()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            OpenListWebView(controller: browser, adminPassword: OpenListServerManager.shared.adminPassword())
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("底层控制台")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                        Button("关闭") {
                            Task {
                                await store.loadStorages()
                                await store.discoverLibraryRoot(forceRefresh: true)
                                await CloudSyncManager.shared.syncIfSignedIn()
                            }
                            dismiss()
                        }
                    }
                }
        }
    }
}

struct LibraryManagementSheet: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager
    @Environment(\.dismiss) private var dismiss

    @State private var pathStack: [String] = ["/"]
    @State private var entries: [MediaItem] = []
    @State private var isLoading = false
    @State private var errText: String?

    private var currentPath: String {
        pathStack.last ?? "/"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if sync.libraryFolders.isEmpty {
                        Text("未选择自定义文件夹，当前默认自动显示片源目录。在下方勾选任意文件夹即可固定至「媒体库」。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sync.libraryFolders, id: \.self) { folderPath in
                            HStack(spacing: 10) {
                                Image(systemName: "star.fill")
                                    .foregroundStyle(.yellow)
                                VStack(alignment: .leading, spacing: 2) {
                                    let name = (folderPath as NSString).lastPathComponent
                                    Text(name.isEmpty ? folderPath : name)
                                        .font(.body.weight(.medium))
                                    Text(folderPath)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("移除") {
                                    sync.removeLibraryFolder(folderPath)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.red)
                            }
                        }
                    }
                } header: {
                    Text("已加入媒体库的文件夹 (\(sync.libraryFolders.count))")
                }

                Section {
                    if pathStack.count > 1 {
                        Button {
                            pathStack.removeLast()
                            Task { await loadCurrent() }
                        } label: {
                            Label("返回上一级 (\(pathStack.dropLast().last ?? "/"))", systemImage: "arrow.uturn.backward")
                        }

                        Button {
                            sync.toggleLibraryFolder(currentPath)
                        } label: {
                            let added = sync.isInLibrary(currentPath)
                            Label(
                                added ? "将当前目录「\(currentPath)」移出媒体库" : "将当前目录「\(currentPath)」加入媒体库",
                                systemImage: added ? "star.slash" : "star.fill"
                            )
                            .foregroundStyle(added ? Color.orange : Color.accentColor)
                        }
                    }

                    if isLoading && entries.isEmpty {
                        HStack {
                            Spacer()
                            ProgressView("正在读取目录…")
                            Spacer()
                        }
                        .padding(.vertical, 16)
                    } else if let errText, entries.isEmpty {
                        VStack(spacing: 8) {
                            Text(errText).foregroundStyle(.secondary).font(.subheadline)
                            Button("重试") { Task { await loadCurrent(force: true) } }
                        }
                        .frame(maxWidth: .infinity)
                    } else if entries.filter(\.isDir).isEmpty {
                        Text("当前目录下没有子文件夹")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(entries.filter(\.isDir)) { folder in
                            HStack(spacing: 12) {
                                Button {
                                    pathStack.append(folder.path)
                                    Task { await loadCurrent() }
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "folder.fill")
                                            .foregroundStyle(Color.accentColor)
                                        Text(folder.name)
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    sync.toggleLibraryFolder(folder.path)
                                } label: {
                                    let added = sync.isInLibrary(folder.path)
                                    Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                                        .font(.title3)
                                        .foregroundStyle(added ? Color.accentColor : Color.secondary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel(sync.isInLibrary(folder.path) ? "移出媒体库" : "加入媒体库")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                } header: {
                    HStack {
                        Text("浏览并选择文件夹")
                        Spacer()
                        Text(currentPath)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("点击文件夹名可进入下一级目录；点击右侧 + / ✓ 可直接加入或移出媒体库，修改会云同步至所有设备。")
                }
            }
            .navigationTitle("媒体库管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        Task { await store.discoverLibraryRoot(forceRefresh: false) }
                        dismiss()
                    }
                }
            }
            .task {
                await loadCurrent()
            }
        }
    }

    private func loadCurrent(force: Bool = false) async {
        isLoading = true
        errText = nil
        defer { isLoading = false }
        do {
            let loaded = try await store.listDirectory(path: currentPath, forceRefresh: force)
            entries = store.sortMediaItems(loaded)
        } catch {
            errText = error.localizedDescription
        }
    }
}
