import SwiftUI

enum AppTab: Hashable {
    case library
    case files
    case account
    case search
}

struct FolderDestination: Hashable {
    let title: String
    let path: String
}

struct MainMediaRootView: View {
    @ObservedObject var store: MediaLibraryStore
    @ObservedObject var sync: CloudSyncManager

    @State private var selectedTab: AppTab = .library
    @State private var libraryPath = NavigationPath()
    @State private var filesPath = NavigationPath()
    @State private var searchPath = NavigationPath()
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
                        LibraryTabView(store: store, sync: sync)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: AppTab.files) {
                    NavigationStack(path: $filesPath) {
                        DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("我的", systemImage: "person.crop.circle", value: AppTab.account) {
                    NavigationStack(path: $accountPath) {
                        AccountAndStorageTabView(store: store, sync: sync)
                    }
                }
                Tab(value: AppTab.search, role: .search) {
                    NavigationStack(path: $searchPath) {
                        SearchTabView(store: store, query: $searchQuery)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
            }
            .tabViewStyle(.sidebarAdaptable)
            .tabBarMinimizeBehavior(.onScrollDown)
        } else if #available(iOS 18.0, *) {
            TabView(selection: $selectedTab) {
                Tab("媒体库", systemImage: "film.stack", value: AppTab.library) {
                    NavigationStack(path: $libraryPath) {
                        LibraryTabView(store: store, sync: sync)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("文件", systemImage: "folder", value: AppTab.files) {
                    NavigationStack(path: $filesPath) {
                        DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                            }
                    }
                }
                Tab("搜索", systemImage: "magnifyingglass", value: AppTab.search) {
                    NavigationStack(path: $searchPath) {
                        SearchTabView(store: store, query: $searchQuery)
                            .navigationDestination(for: FolderDestination.self) { dest in
                                DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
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
                    LibraryTabView(store: store, sync: sync)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                }
                .tabItem { Label("媒体库", systemImage: "film.stack") }
                .tag(AppTab.library)

                NavigationStack(path: $filesPath) {
                    DirectoryBrowserView(title: "全部文件", path: "/", store: store)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                }
                .tabItem { Label("文件", systemImage: "folder") }
                .tag(AppTab.files)

                NavigationStack(path: $searchPath) {
                    SearchTabView(store: store, query: $searchQuery)
                        .navigationDestination(for: FolderDestination.self) { dest in
                            DirectoryBrowserView(title: dest.title, path: dest.path, store: store)
                        }
                }
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
                .tag(AppTab.search)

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
            Text("正在解析原画流与字幕…")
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
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @State private var showLibraryManager = false
    @State private var selectedSectionFilter: String? = nil

    private var columns: [GridItem] {
        if hSizeClass == .compact {
            return [GridItem(.adaptive(minimum: 156, maximum: 220), spacing: 14)]
        }
        return [GridItem(.adaptive(minimum: 220, maximum: 290), spacing: 18)]
    }

    private var visibleSections: [LibraryFolderSection] {
        guard let filter = selectedSectionFilter else { return store.librarySections }
        let matched = store.librarySections.filter { $0.folderPath == filter }
        return matched.isEmpty ? store.librarySections : matched
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                let history = sync.allPlaybackProgressSorted
                if !history.isEmpty {
                    continueWatchingSection(history)
                }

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
                                Text("读取失败：\(secErr)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal)
                            } else if section.items.isEmpty {
                                Text("该收藏文件夹暂无内容")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal)
                            } else {
                                LazyVGrid(columns: columns, spacing: 16) {
                                    ForEach(section.items) { item in
                                        if item.isDir {
                                            NavigationLink(value: FolderDestination(title: item.displayTitle, path: item.path)) {
                                                MediaGridCard(item: item)
                                            }
                                            .buttonStyle(.plain)
                                            .contextMenu {
                                                Button {
                                                    store.playDirectoryPrimaryVideo(at: item.path)
                                                } label: {
                                                    Label("直接播放主影片", systemImage: "play.fill")
                                                }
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
                                                MediaGridCard(item: item)
                                            }
                                            .buttonStyle(.plain)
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
        .background(Color(.systemGroupedBackground))
        .navigationTitle("媒体库")
        .refreshable {
            await sync.syncIfSignedIn()
            await store.discoverLibraryRoot(forceRefresh: true)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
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
        .onChange(of: sync.libraryFolders) { _ in
            if let filter = selectedSectionFilter, !sync.libraryFolders.contains(filter) {
                selectedSectionFilter = nil
            }
            Task { await store.discoverLibraryRoot(forceRefresh: false) }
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

    private func continueWatchingSection(_ history: [(path: String, entry: PlaybackProgressEntry)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("继续观看")
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(history, id: \.path) { item in
                        Button {
                            store.playVideo(at: item.path)
                        } label: {
                            ContinueWatchingCard(path: item.path, entry: item.entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

private struct ContinueWatchingCard: View {
    let path: String
    let entry: PlaybackProgressEntry

    private var fileName: String {
        (path as NSString).lastPathComponent
    }

    private var cleanName: String {
        MediaItem(name: fileName, path: path, size: 0, isDir: false, modified: "", thumb: "").displayTitle
    }

    private var progressRatio: Double {
        guard entry.duration > 0 else { return 0 }
        return min(max(entry.position / entry.duration, 0), 1)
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
                    .lineLimit(1)
            }

            Text(cleanName)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            Spacer(minLength: 0)

            ProgressView(value: progressRatio)
                .tint(Color.accentColor)

            Text("\(formatDuration(entry.position)) / \(formatDuration(entry.duration))")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 224, height: 128)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(cardGradient)
                    .frame(height: 112)

                HStack {
                    Image(systemName: item.isDir ? "film.stack.fill" : (item.isVideo ? "play.rectangle.fill" : "doc.fill"))
                        .font(.system(size: 28))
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
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)

            if !item.badges.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(item.badges, id: \.self) { badge in
                            Text(badge)
                                .font(.caption2.weight(.medium))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
            } else {
                Text(item.isDir ? "文件夹" : item.formattedSize)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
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
        .refreshable {
            await load(force: true)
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

struct SearchTabView: View {
    @ObservedObject var store: MediaLibraryStore
    @Binding var query: String

    @State private var results: [MediaItem] = []
    @State private var isSearching = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                EmptyStateLabel(
                    title: "搜索媒体库",
                    systemImage: "magnifyingglass",
                    subtitle: "输入影片名称或文件夹关键字，直接原画播放"
                )
            } else if isSearching && results.isEmpty {
                HStack {
                    Spacer()
                    ProgressView("正在搜索…")
                    Spacer()
                }
                .padding(.vertical, 30)
            } else if results.isEmpty {
                EmptyStateLabel(title: "未找到结果", systemImage: "magnifyingglass", subtitle: "没有匹配「\(query)」的影片或文件")
            } else {
                ForEach(results) { item in
                    if item.isDir {
                        NavigationLink(value: FolderDestination(title: item.displayTitle, path: item.path)) {
                            DirectoryRow(item: item)
                        }
                    } else {
                        Button {
                            if item.isVideo { store.playVideo(at: item.path) }
                        } label: {
                            DirectoryRow(item: item)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("搜索")
        .searchable(text: $query, prompt: "搜索 4K 影片、剧集或文件")
        .onChange(of: query) { newValue in
            searchTask?.cancel()
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                results = []
                isSearching = false
                return
            }
            isSearching = true
            searchTask = Task {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                let found = await store.search(query: trimmed)
                guard !Task.isCancelled else { return }
                results = found
                isSearching = false
            }
        }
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
                            Text("驱动：\(st.driver)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                            if st.driver == "Quark" {
                                Button("更新夸克 Cookie") { editingStorage = st }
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
            await store.loadStorages()
            await sync.refreshDevices()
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

private struct AddStorageSheet: View {
    enum Kind: String, CaseIterable {
        case quark = "夸克网盘"
        case webdav = "WebDAV"
    }

    @ObservedObject var store: MediaLibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var kind: Kind = .quark
    @State private var mountPath = "/Quark-New"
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

                TextField("挂载路径（例如 /Quark-4K）", text: $mountPath)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                if kind == .quark {
                    TextField("粘贴夸克网页版 Cookie", text: $cookie, axis: .vertical)
                        .lineLimit(3...6)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField("WebDAV 地址（https://...）", text: $webdavURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("用户名", text: $webdavUser)
                        .textInputAutocapitalization(.never)
                    SecureField("密码", text: $webdavPass)
                }

                if let errMsg {
                    Text(errMsg).foregroundStyle(.red).font(.footnote)
                }

                Button {
                    save()
                } label: {
                    HStack {
                        Spacer()
                        if busy { ProgressView().padding(.trailing, 6) }
                        Text("保存并自动云同步").fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(busy || mountPath.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .navigationTitle("添加云盘片源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func save() {
        busy = true
        errMsg = nil
        Task {
            defer { busy = false }
            do {
                if kind == .quark {
                    try await store.addQuarkStorage(mountPath: mountPath, cookie: cookie)
                } else {
                    try await store.addWebDAVStorage(mountPath: mountPath, address: webdavURL, username: webdavUser, password: webdavPass)
                }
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
    @Environment(\.dismiss) private var dismiss

    @State private var cookie = ""
    @State private var busy = false
    @State private var errMsg: String?

    var body: some View {
        NavigationStack {
            Form {
                LabeledContent("挂载路径", value: storage.mountPath)
                TextField("新的夸克 Cookie", text: $cookie, axis: .vertical)
                    .lineLimit(4...8)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if let errMsg { Text(errMsg).foregroundStyle(.red).font(.footnote) }
                Button {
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
            .navigationTitle("更新夸克 Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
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
