import AppKit
import CryptoKit
import Foundation
import SwiftUI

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

private struct Entry: Decodable {
    let name: String
    let size: Int64
    let isDir: Bool
    enum CodingKeys: String, CodingKey {
        case name, size
        case isDir = "is_dir"
    }
}

private struct FileDetails: Decodable {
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

private struct OpenListClient {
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

    func originalURL(for path: String, details: FileDetails) -> URL {
        if let rawURL = details.rawURL,
           rawURL.scheme == "http", rawURL.host == origin.host, rawURL.port == origin.port,
           rawURL.path.hasPrefix("/p/") || rawURL.path.hasPrefix("/d/") {
            return rawURL
        }
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        components.path = "/d" + path
        if let sign = details.sign, !sign.isEmpty {
            components.queryItems = [URLQueryItem(name: "sign", value: sign)]
        }
        return components.url!
    }

    func subtitle(for video: FileDetails, at path: String) async throws -> URL? {
        let directory = (path as NSString).deletingLastPathComponent
        let basename = ((video.name as NSString).deletingPathExtension).precomposedStringWithCanonicalMapping.lowercased()

        func match(_ entries: [Entry], onlyVideo: Bool) -> Entry? {
            let subs = entries.filter { !$0.isDir && ($0.name as NSString).pathExtension.lowercased() == "ass" }
            func stem(_ entry: Entry) -> String {
                (entry.name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
            }
            if let same = subs.first(where: { stem($0) == basename }) { return same }
            let variants = subs.filter { stem($0).hasPrefix(basename + ".") }
            if variants.count == 1 { return variants[0] }
            return onlyVideo && subs.count == 1 ? subs[0] : nil
        }

        var choice = match(video.related ?? [], onlyVideo: false)
        if choice == nil {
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
            choice = match(siblings, onlyVideo: videos.count == 1)
        }
        guard let choice else { return nil }
        let subtitlePath = (directory == "/" ? "" : directory) + "/" + choice.name
        let detail = try await file(at: subtitlePath)
        let (download, response) = try await session.download(from: originalURL(for: subtitlePath, details: detail))
        defer { try? fm.removeItem(at: download) }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let bytes = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0, Int64(bytes) == detail.size else {
            throw OpenListError("同目录 ASS 字幕下载不完整。")
        }
        let key = SHA256.hash(data: Data(subtitlePath.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let folder = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("local.openlist.macos/Subtitles/\(key)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let name = (choice.name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "：")
        let destination = folder.appendingPathComponent(name)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: download)
        } else {
            try fm.moveItem(at: download, to: destination)
        }
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
        return destination
    }
}

@MainActor
final class MacBackendController: ObservableObject {
    static let shared = MacBackendController()

    @Published private(set) var isReady = false
    @Published var startupError: String?

    private let session: URLSession = {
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

    func launchVideoInIINA(path: String, authorizedURL: URL? = nil) async throws {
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
        let subtitle = try? await client.subtitle(for: video, at: path)
        try openIINA(client.originalURL(for: path, details: video), path: path, title: video.name, subtitle: subtitle)
    }

    private func openIINA(_ url: URL, path: String, title: String, subtitle: URL?) throws {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.colliderli.iina") else {
            throw OpenListError("请先安装 IINA。")
        }
        let helper = app.appendingPathComponent("Contents/MacOS/iina-cli")
        guard fm.isExecutableFile(atPath: helper.path) else {
            throw OpenListError("这份 IINA 缺少播放启动程序。")
        }
        var args = ["--no-stdin", "--mpv-force-media-title=\(title)"]
        if let subtitle { args += ["--mpv-sub-files=\(subtitle.path)", "--mpv-sid=auto"] }
        if let saved = MacCloudSyncManager.shared.savedProgress(for: path),
           saved.position > 15,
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
            MacMainMediaRootView(backend: backend, store: store, sync: sync)
                .frame(minWidth: 820, minHeight: 540)
        }
        .windowToolbarStyle(.unified)
    }
}
