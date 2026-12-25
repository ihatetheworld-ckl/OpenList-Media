import AppKit
import CryptoKit
import Foundation
import SwiftUI

struct MacSubtitleTrack: Identifiable, Equatable, Hashable {
    let id = UUID()
    let originalName: String
    let label: String
    let lang: String
    let fileExtension: String
    let mimeType: String
    let localURL: URL
}

struct MacCastItem: Identifiable, Equatable {
    let id = UUID()
    let videoPath: String
    let title: String
    let videoURL: URL
    let subtitles: [MacSubtitleTrack]
    let fileSize: Int64
    let initialPosition: Double
}

private let origin = URL(string: "http://127.0.0.1:5244")!
private let playbackScheme = "openlist-local"
private let playableExtensions: Set<String> = [
    "mkv", "mp4", "avi", "mov", "rmvb", "webm", "flv", "m3u8", "m4v", "ts", "m2ts", "mpg", "mpeg", "wmv", "iso",
]
private let fm = FileManager.default

private struct OpenListError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private struct APIResponse<Value: Decodable>: Decodable {
    let code: Int
    let data: Value?
}

private struct Auth: Decodable { let token: String }

struct Entry: Decodable {
    let name: String
    let size: Int64
    let isDir: Bool
    enum CodingKeys: String, CodingKey {
        case name, size
        case isDir = "is_dir"
    }
}

struct FileDetails: Decodable {
    let name: String
    let size: Int64
    let sign: String?
    let rawURL: URL?
    let related: [Entry]?
    enum CodingKeys: String, CodingKey {
        case name, size, sign, related
        case rawURL = "raw_url"
    }
}

private struct DirectoryPage: Decodable {
    let content: [Entry]?
    let total: Int
}

struct OpenListClient {
    let session: URLSession
    let token: String

    static func connect(_ session: URLSession) async throws -> Self {
        guard let password = MacBackendController.localAdminPassword(), !password.isEmpty else {
            throw OpenListError("本机钥匙串中没有找到 OpenList 管理员登录信息。")
        }
        let auth: Auth = try await post(session, "auth/login", body: ["username": "admin", "password": password])
        return Self(session: session, token: auth.token)
    }

    private static func post<Value: Decodable>(
        _ session: URLSession, _ route: String, body: [String: Any], token: String? = nil
    ) async throws -> Value {
        var request = URLRequest(url: origin.appendingPathComponent("api/\(route)"), timeoutInterval: 18)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue(token, forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OpenListError("本机 OpenList 请求失败。")
        }
        let result = try JSONDecoder().decode(APIResponse<Value>.self, from: data)
        guard result.code == 200, let value = result.data else {
            throw OpenListError("OpenList 无法读取该文件或目录。")
        }
        return value
    }

    func file(at path: String) async throws -> FileDetails {
        try await Self.post(session, "fs/get", body: ["path": path], token: token)
    }

    static func is115Playback(path: String, rawURL: URL?) -> Bool {
        let lowerPath = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowerPath.hasPrefix("/115") || lowerPath.contains("/115-") {
            return true
        }
        if let rawStr = rawURL?.absoluteString.lowercased(),
           rawStr.contains("115cdn.net") || rawStr.contains("115.com") {
            return true
        }
        return false
    }

    func originalURL(for path: String, details: FileDetails) -> URL {
        let is115 = Self.is115Playback(path: path, rawURL: details.rawURL)
        if let rawURL = details.rawURL,
           rawURL.scheme == "http", rawURL.host == origin.host, rawURL.port == origin.port,
           rawURL.path.hasPrefix("/p/") || (!is115 && rawURL.path.hasPrefix("/d/")) {
            return rawURL
        }
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        components.path = (is115 ? "/p" : "/d") + path
        if let sign = details.sign, !sign.isEmpty {
            components.queryItems = [URLQueryItem(name: "sign", value: sign)]
        }
        return components.url!
    }

    func subtitle(for video: FileDetails, at path: String) async throws -> URL? {
        try await allSubtitles(for: video, at: path).first?.localURL
    }

    func allSubtitles(for video: FileDetails, at path: String) async throws -> [MacSubtitleTrack] {
        let supportedExts: Set<String> = ["ass", "ssa", "srt", "vtt"]
        let directory = (path as NSString).deletingLastPathComponent
        let basename = ((video.name as NSString).deletingPathExtension).precomposedStringWithCanonicalMapping.lowercased()

        func stem(_ entry: Entry) -> String {
            (entry.name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        }

        func score(_ entry: Entry, exactTier: Int) -> Int {
            let lower = entry.name.lowercased()
            let ext = (entry.name as NSString).pathExtension.lowercased()
            var s = exactTier * 1000
            if ["chs", "zh-cn", "zh_cn", "zh-hans", "hans", "简体", "简中", "简繁", "双语"].contains(where: { lower.contains($0) }) {
                s += 300
            } else if ["cht", "zh-tw", "zh-hk", "zh-hant", "hant", "繁体", "繁中"].contains(where: { lower.contains($0) }) {
                s += 240
            } else if ["zh", "chi", "zho", "中文", "中字"].contains(where: { lower.contains($0) }) {
                s += 180
            } else if lower.contains(".sc.") || lower.hasSuffix(".sc.\(ext)") {
                s += 260
            } else if lower.contains(".tc.") || lower.hasSuffix(".tc.\(ext)") {
                s += 220
            } else if lower.contains(".en.") || lower.contains("eng") {
                s += 90
            }
            if ext == "ass" || ext == "ssa" { s += 40 }
            else if ext == "srt" { s += 25 }
            else if ext == "vtt" { s += 10 }
            return s
        }

        func collectCandidates(_ entries: [Entry], onlyVideo: Bool) -> [Entry] {
            let subs = entries.filter { !$0.isDir && supportedExts.contains(($0.name as NSString).pathExtension.lowercased()) }
            var scored: [(Entry, Int)] = []
            for sub in subs {
                let st = stem(sub)
                if st == basename {
                    scored.append((sub, score(sub, exactTier: 3)))
                } else if st.hasPrefix(basename + ".") || st.hasPrefix(basename + "_") || st.hasPrefix(basename + "-") {
                    scored.append((sub, score(sub, exactTier: 2)))
                } else if onlyVideo {
                    scored.append((sub, score(sub, exactTier: 1)))
                }
            }
            return scored
                .sorted { lhs, rhs in
                    if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                    return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
                }
                .map(\.0)
        }

        var chosen = collectCandidates(video.related ?? [], onlyVideo: false)
        if chosen.isEmpty {
            let perPage = 100
            var siblings: [Entry] = []
            var page = 1
            while true {
                let listing: DirectoryPage = try await Self.post(
                    session, "fs/list", body: ["path": directory, "page": page, "per_page": perPage], token: token
                )
                siblings += listing.content ?? []
                if page * perPage >= listing.total { break }
                page += 1
            }
            let videos = siblings.filter { !$0.isDir && MacBackendController.isVideo($0.name) }
            chosen = collectCandidates(siblings, onlyVideo: videos.count == 1)
        }

        var seenNames = Set<String>()
        var tracks: [MacSubtitleTrack] = []
        for choice in chosen where seenNames.insert(choice.name).inserted {
            if tracks.count >= 6 { break }
            let subtitlePath = (directory == "/" ? "" : directory) + "/" + choice.name
            guard let detail = try? await file(at: subtitlePath) else { continue }
            guard let (download, response) = try? await session.download(from: originalURL(for: subtitlePath, details: detail)) else {
                continue
            }
            let rawData = (try? Data(contentsOf: download)) ?? Data()
            try? fm.removeItem(at: download)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
                  !rawData.isEmpty, Int64(rawData.count) == detail.size else {
                continue
            }

            let ext = (choice.name as NSString).pathExtension.lowercased()
            let normalizedData = MacSubtitleNormalizer.normalize(data: rawData, fileExtension: ext)
            let key = SHA256.hash(data: Data(subtitlePath.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
            guard let cacheRoot = try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else {
                continue
            }
            let folder = cacheRoot.appendingPathComponent("local.openlist.macos/Subtitles/\(key)", isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let safeName = (choice.name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "：")
            let destination = folder.appendingPathComponent(safeName)
            try? normalizedData.write(to: destination, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)

            let meta = Self.describeSubtitleTrack(name: choice.name, videoBasename: basename, ext: ext, index: tracks.count)
            tracks.append(
                MacSubtitleTrack(
                    originalName: choice.name,
                    label: meta.label,
                    lang: meta.lang,
                    fileExtension: ext,
                    mimeType: meta.mimeType,
                    localURL: destination
                )
            )
        }
        return tracks
    }

    private static func describeSubtitleTrack(
        name: String,
        videoBasename: String,
        ext: String,
        index: Int
    ) -> (label: String, lang: String, mimeType: String) {
        let lower = name.lowercased()
        let stem = ((name as NSString).deletingPathExtension).precomposedStringWithCanonicalMapping
        let stemLower = stem.lowercased()
        var suffix = ""
        if stemLower.hasPrefix(videoBasename) {
            suffix = String(stem.dropFirst(videoBasename.count)).trimmingCharacters(in: CharacterSet(charactersIn: "._- "))
        }
        let lang: String
        let friendlyTag: String
        if ["chs", "zh-cn", "zh_cn", "zh-hans", "hans", "简体", "简中", "简繁", "双语"].contains(where: { lower.contains($0) }) || lower.contains(".sc.") {
            lang = "zh"
            friendlyTag = lower.contains("双语") || lower.contains("eng") ? "中英双语/简体" : "简体中文"
        } else if ["cht", "zh-tw", "zh-hk", "zh-hant", "hant", "繁体", "繁中"].contains(where: { lower.contains($0) }) || lower.contains(".tc.") {
            lang = "zh-Hant"
            friendlyTag = "繁体中文"
        } else if ["zh", "chi", "zho", "中文", "中字"].contains(where: { lower.contains($0) }) {
            lang = "zh"
            friendlyTag = "中文字幕"
        } else if lower.contains("jpn") || lower.contains("ja.") || lower.contains("日语") {
            lang = "ja"
            friendlyTag = "日语字幕"
        } else if lower.contains("eng") || lower.contains(".en.") || lower.contains("英文") {
            lang = "en"
            friendlyTag = "英文字幕"
        } else if !suffix.isEmpty {
            lang = "zh"
            friendlyTag = suffix
        } else {
            lang = "zh"
            friendlyTag = "外挂字幕 #\(index + 1)"
        }
        let mime: String
        switch ext {
        case "ass", "ssa": mime = "text/x-ssa"
        case "vtt": mime = "text/vtt"
        default: mime = "application/x-subrip"
        }
        return ("\(friendlyTag) (.\(ext))", lang, mime)
    }
}

@MainActor
final class MacBackendController: ObservableObject {
    static let shared = MacBackendController()

    @Published private(set) var isReady = false
    @Published var startupError: String?

    let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()
    private var backend: Process?
    private var starting: Task<Void, Error>?

    private init() {}

    nonisolated static func isVideo(_ path: String) -> Bool {
        playableExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    nonisolated static func localAdminPassword() -> String? {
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
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines)
        } catch {
            return nil
        }
    }

    func ensureBackend() async throws {
        if await isRunning() {
            isReady = true
            startupError = nil
            return
        }
        if let starting { return try await starting.value }
        let task = Task { @MainActor in
            if await isRunning() {
                isReady = true
                startupError = nil
                return
            }
            let directory = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false)
                .appendingPathComponent("OpenList", isDirectory: true)
            let data = directory.appendingPathComponent("data", isDirectory: true)
            guard fm.fileExists(atPath: data.appendingPathComponent("config.json").path),
                  let binary = Bundle.main.url(forResource: "openlist", withExtension: nil) else {
                throw OpenListError("找不到现有的本机 OpenList 配置或应用内服务。")
            }
            let process = Process()
            process.executableURL = binary
            process.currentDirectoryURL = directory
            process.environment = ProcessInfo.processInfo.environment.filter {
                !$0.key.hasPrefix("OPENLIST_") && !$0.key.hasPrefix("ALIST_")
            }
            process.arguments = ["--data", data.path, "server"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            backend = process
            for _ in 0..<45 {
                if await isRunning() {
                    isReady = true
                    startupError = nil
                    return
                }
                if !process.isRunning { break }
                try await Task.sleep(nanoseconds: 220_000_000)
            }
            throw OpenListError("服务没有在 127.0.0.1:5244 就绪，请检查端口是否已被占用。")
        }
        starting = task
        defer { starting = nil }
        do {
            try await task.value
        } catch {
            startupError = error.localizedDescription
            throw error
        }
    }

    func terminateBackend() {
        if let backend, backend.isRunning {
            backend.terminate()
        }
    }

    private func isRunning() async -> Bool {
        let url = origin.appendingPathComponent("ping")
        guard let (data, response) = try? await session.data(for: URLRequest(url: url, timeoutInterval: 1.0)),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        return String(data: data, encoding: .utf8) == "pong"
    }

    func handlePlayerURL(_ url: URL) {
        guard url.scheme == playbackScheme, url.host == "play",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "file" })?.value,
              let fileURL = URL(string: value),
              fileURL.scheme == "http", fileURL.host == origin.host, fileURL.port == origin.port,
              fileURL.path.hasPrefix("/d/") || fileURL.path.hasPrefix("/p/") else { return }
        let path = String(fileURL.path.dropFirst(2))
        guard Self.isVideo(path) else { return }
        Task {
            try? await launchVideoInIINA(path: path, authorizedURL: fileURL)
        }
    }

    func launchVideoInIINA(path: String, authorizedURL: URL? = nil, startAt: Double? = nil) async throws {
        try await ensureBackend()
        if let authorizedURL {
            var check = URLRequest(url: authorizedURL, timeoutInterval: 8)
            check.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            let (bytes, response) = try await session.bytes(for: check)
            defer { bytes.task.cancel() }
            guard (response as? HTTPURLResponse)?.statusCode == 206 else {
                throw OpenListError("播放链接已失效，请刷新后重试。")
            }
        }
        let client = try await OpenListClient.connect(session)
        let video = try await client.file(at: path)
        let subtitles = (try? await client.allSubtitles(for: video, at: path)) ?? []
        let original = client.originalURL(for: path, details: video)
        let is115 = OpenListClient.is115Playback(path: path, rawURL: video.rawURL)
        var playbackURL = original
        if video.size > 0 {
            if let proxied = try? await MacLocalPlaybackProxy.shared.start(
                upstreamURL: original,
                fileSize: video.size,
                fileName: video.name,
                prefetchAheadCount: is115 ? 2 : 4
            ) {
                playbackURL = proxied
            }
        }
        try openIINA(playbackURL, path: path, title: video.name, subtitles: subtitles, startAt: startAt)
    }

    func resolveCastItem(at path: String, authorizedURL: URL? = nil) async throws -> MacCastItem {
        try await ensureBackend()
        if let authorizedURL {
            var check = URLRequest(url: authorizedURL, timeoutInterval: 8)
            check.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            let (bytes, response) = try await session.bytes(for: check)
            defer { bytes.task.cancel() }
            guard (response as? HTTPURLResponse)?.statusCode == 206 else {
                throw OpenListError("投屏链接已失效，请刷新后重试。")
            }
        }
        let client = try await OpenListClient.connect(session)
        let video = try await client.file(at: path)
        let subtitles = (try? await client.allSubtitles(for: video, at: path)) ?? []
        var initialPos: Double = 0
        if let saved = MacCloudSyncManager.shared.savedProgress(for: path),
           saved.position >= 3,
           (saved.duration <= 0 || saved.position < saved.duration - 30) {
            initialPos = saved.position
        }
        return MacCastItem(
            videoPath: path,
            title: video.name,
            videoURL: client.originalURL(for: path, details: video),
            subtitles: subtitles,
            fileSize: max(0, video.size),
            initialPosition: initialPos
        )
    }

    private func openIINA(_ url: URL, path: String, title: String, subtitles: [MacSubtitleTrack], startAt: Double? = nil) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.colliderli.iina") else {
            throw OpenListError("请先安装 IINA。")
        }
        let helper = app.appendingPathComponent("Contents/MacOS/iina-cli")
        guard fm.isExecutableFile(atPath: helper.path) else {
            throw OpenListError("这份 IINA 缺少播放启动程序。")
        }
        var args = [
            "--no-stdin",
            "--mpv-force-media-title=\(title)",
            "--mpv-cache=yes",
            "--mpv-cache-secs=120",
            "--mpv-demuxer-readahead-secs=60",
            "--mpv-demuxer-max-bytes=512MiB",
            "--mpv-demuxer-max-back-bytes=128MiB",
            "--mpv-stream-buffer-size=4MiB",
            "--mpv-cache-pause=yes",
            "--mpv-cache-pause-initial=yes",
            "--mpv-cache-pause-wait=5",
            "--mpv-demuxer-hysteresis-secs=10",
            "--mpv-network-timeout=30",
            "--mpv-stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,tcp_nodelay=1",
        ]
        if !subtitles.isEmpty {
            let paths = subtitles.map(\.localURL.path).joined(separator: ":")
            args += ["--mpv-sub-files=\(paths)", "--mpv-sid=auto"]
        }
        if let startAt, startAt >= 3 {
            args += ["--mpv-start=\(Int(startAt))"]
        } else if let saved = MacCloudSyncManager.shared.savedProgress(for: path),
                  saved.position >= 3,
                  (saved.duration <= 0 || saved.position < saved.duration - 30) {
            args += ["--mpv-start=\(Int(saved.position))"]
        }
        var trackedSocket: String?
#if DEBUG
        let command = CommandLine.arguments
        if let index = command.firstIndex(of: "--verify-playback"), command.indices.contains(index + 2) {
            args += ["--mpv-input-ipc-server=\(command[index + 2])", "--mpv-volume=25"]
        } else {
            let sock = "/tmp/openlist-iina-\(UUID().uuidString).sock"
            args += ["--mpv-input-ipc-server=\(sock)"]
            trackedSocket = sock
        }
#else
        let sock = "/tmp/openlist-iina-\(UUID().uuidString).sock"
        args += ["--mpv-input-ipc-server=\(sock)"]
        trackedSocket = sock
#endif
        let process = Process()
        process.executableURL = helper
        process.arguments = args + [url.absoluteString]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        if let trackedSocket {
            IINAProgressTracker.track(socketPath: trackedSocket, videoPath: path)
        }
    }
}

final class MacAppLifecycleDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
#if DEBUG
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--verify-playback"), args.indices.contains(index + 2) {
            let videoPath = args[index + 1]
            Task { @MainActor in
                try? await MacBackendController.shared.launchVideoInIINA(path: videoPath)
            }
        }
#endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        MacDesktopBridgeServer.shared.stop()
        MacLocalPlaybackProxy.shared.stop()
        Task { @MainActor in
            MacBackendController.shared.terminateBackend()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                MacBackendController.shared.handlePlayerURL(url)
            }
        }
    }
}

@main
struct OpenListMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppLifecycleDelegate.self) private var appDelegate
    @StateObject private var backend = MacBackendController.shared
    @StateObject private var store = MacMediaLibraryStore.shared
    @StateObject private var sync = MacCloudSyncManager.shared

    var body: some Scene {
        WindowGroup("OpenList") {
            MacObsidianRootView()
                .frame(minWidth: 960, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
    }
}
