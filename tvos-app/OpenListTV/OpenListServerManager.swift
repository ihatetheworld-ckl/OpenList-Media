import Foundation
import Security

enum OpenListConstants {
    static let origin = URL(string: "http://127.0.0.1:5244")!
    static let playbackScheme = "openlist-local"
    static let keychainService = "org.oplist.local.admin"
    static let keychainAccount = "admin"
    static let playableExtensions: Set<String> = [
        "mkv", "mp4", "avi", "mov", "rmvb", "webm", "flv", "m3u8", "m4v", "ts", "m2ts", "mpg", "mpeg", "wmv", "iso",
    ]

    static func isLocal(_ url: URL?) -> Bool {
        url?.scheme == "http" && url?.host == origin.host && url?.port == origin.port
    }

    static func webURL(for path: String) -> URL {
        var components = URLComponents(url: origin, resolvingAgainstBaseURL: false)!
        components.path = path
        return components.url!
    }

    static func isVideo(_ path: String) -> Bool {
        playableExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    static func makeLocalLoopbackSession(
        requestTimeout: TimeInterval = 20,
        resourceTimeout: TimeInterval = 120
    ) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        return URLSession(configuration: config)
    }
}

struct OpenListError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { self.errorDescription = message }
}

@MainActor
final class OpenListServerManager: ObservableObject {
    static let shared = OpenListServerManager()

    @Published private(set) var isReady = false
    @Published private(set) var statusMessage = "正在启动本地 OpenList 服务…"
    @Published var startupError: String?

    private let fm = FileManager.default
    private let session: URLSession = OpenListConstants.makeLocalLoopbackSession(
        requestTimeout: 5,
        resourceTimeout: 15
    )
    private var startTask: Task<Void, Error>?
    private var hasStartedOnce = false

    // tvOS stores local writable runtime files under Caches directory (Application Support is not writable on tvOS).
    var appSupportRoot: URL {
        let base = try! fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return base.appendingPathComponent("OpenList", isDirectory: true)
    }

    var dataDirectory: URL {
        appSupportRoot.appendingPathComponent("data", isDirectory: true)
    }

    func adminPassword() -> String? {
        if let kc = readKeychainPassword(), !kc.isEmpty {
            return kc
        }
        let fallback = appSupportRoot.appendingPathComponent(".admin_password")
        if let text = try? String(contentsOf: fallback, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if let seedURL = seedFileURL("admin_password.txt"),
           let text = try? String(contentsOf: seedURL, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return nil
    }

    func ensureRunning(forceRestart: Bool = false) async throws {
        if !forceRestart {
            if await ping() {
                isReady = true
                startupError = nil
                return
            }
        }
        if let existing = startTask {
            try await existing.value
            if !forceRestart {
                return
            }
            if await ping() {
                return
            }
        }
        let task = Task { @MainActor in
            if !forceRestart {
                if await ping() {
                    isReady = true
                    startupError = nil
                    return
                }
            }
            if hasStartedOnce || OpenListIsRunning() != 0 {
                statusMessage = "正在恢复本地媒体引擎…"
                await withCheckedContinuation { continuation in
                    DispatchQueue.global(qos: .userInitiated).async {
                        OpenListShutdown()
                        continuation.resume()
                    }
                }
                try? await Task.sleep(nanoseconds: 250_000_000)
            }

            statusMessage = "正在准备 OpenList 已有数据…"
            try prepareSeedDataIfNeeded()
            try rewriteConfigPathsForCurrentContainer()

            statusMessage = "正在启动内嵌 OpenList 服务…"
            let dataPath = dataDirectory.path
            let startCode: Int32 = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let result = dataPath.withCString { cStr in
                        OpenListStart(UnsafeMutablePointer(mutating: cStr))
                    }
                    continuation.resume(returning: result)
                }
            }
            guard startCode == 0 else {
                throw OpenListError("内嵌 OpenList 服务启动失败（错误码 \(startCode)）。")
            }
            hasStartedOnce = true

            for _ in 0..<80 {
                if await ping() {
                    isReady = true
                    startupError = nil
                    statusMessage = "OpenList 已就绪"
                    return
                }
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            throw OpenListError("本地 OpenList 服务在 127.0.0.1:5244 启动超时。")
        }
        startTask = task
        defer { startTask = nil }
        do {
            try await task.value
        } catch {
            startupError = error.localizedDescription
            throw error
        }
    }

    func ping() async -> Bool {
        let url = OpenListConstants.origin.appendingPathComponent("ping")
        var req = URLRequest(url: url, timeoutInterval: 1.0)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        guard let (data, response) = try? await session.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200 else {
            return false
        }
        return String(data: data, encoding: .utf8) == "pong"
    }

    private func seedFileURL(_ name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "SeedData") {
            return url
        }
        return Bundle.main.url(forResource: name, withExtension: nil)
    }

    private func prepareSeedDataIfNeeded() throws {
        try fm.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: dataDirectory.appendingPathComponent("temp", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: dataDirectory.appendingPathComponent("bleve", isDirectory: true), withIntermediateDirectories: true)
        try fm.createDirectory(at: dataDirectory.appendingPathComponent("log", isDirectory: true), withIntermediateDirectories: true)

        let destDB = dataDirectory.appendingPathComponent("data.db")
        if !fm.fileExists(atPath: destDB.path), let seedDB = seedFileURL("data.db") {
            try fm.copyItem(at: seedDB, to: destDB)
        }

        let destConfig = dataDirectory.appendingPathComponent("config.json")
        if !fm.fileExists(atPath: destConfig.path), let seedConfig = seedFileURL("config.json") {
            try fm.copyItem(at: seedConfig, to: destConfig)
        }

        if let seedPassURL = seedFileURL("admin_password.txt"),
           let rawPass = try? String(contentsOf: seedPassURL, encoding: .utf8) {
            let trimmed = rawPass.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                if readKeychainPassword() == nil {
                    saveKeychainPassword(trimmed)
                }
                let fallback = appSupportRoot.appendingPathComponent(".admin_password")
                if !fm.fileExists(atPath: fallback.path) {
                    try? trimmed.write(to: fallback, atomically: true, encoding: .utf8)
                }
            }
        }
    }

    private func rewriteConfigPathsForCurrentContainer() throws {
        let configURL = dataDirectory.appendingPathComponent("config.json")
        guard fm.fileExists(atPath: configURL.path) else { return }
        let raw = try Data(contentsOf: configURL)
        guard var json = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else { return }

        let profile = TVDeviceProfile.current
        json["site_url"] = OpenListConstants.origin.absoluteString
        json["temp_dir"] = dataDirectory.appendingPathComponent("temp").path
        json["bleve_dir"] = dataDirectory.appendingPathComponent("bleve").path
        json["auto_memory_limit"] = profile.openListMemoryLimitMB
        json["max_concurrency"] = profile.openListMaxConcurrency

        if var db = json["database"] as? [String: Any] {
            db["type"] = "sqlite3"
            db["db_file"] = dataDirectory.appendingPathComponent("data.db").path
            json["database"] = db
        }
        if var scheme = json["scheme"] as? [String: Any] {
            scheme["address"] = "127.0.0.1"
            scheme["http_port"] = 5244
            scheme["https_port"] = -1
            json["scheme"] = scheme
        }
        if var log = json["log"] as? [String: Any] {
            log["enable"] = false
            log["name"] = dataDirectory.appendingPathComponent("log/log.log").path
            json["log"] = log
        }

        let updated = try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        try updated.write(to: configURL, options: .atomic)
    }

    private func readKeychainPassword() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: OpenListConstants.keychainService,
            kSecAttrAccount as String: OpenListConstants.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func saveKeychainPassword(_ password: String) {
        guard let data = password.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: OpenListConstants.keychainService,
            kSecAttrAccount as String: OpenListConstants.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attrs = query
        attrs[kSecValueData as String] = data
        attrs[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attrs as CFDictionary, nil)
    }
}
