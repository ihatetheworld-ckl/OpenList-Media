import CryptoKit
import Foundation

struct OpenListAPIResponse<Value: Decodable>: Decodable {
    let code: Int
    let message: String?
    let data: Value?
}

struct OpenListAuth: Decodable {
    let token: String
}

struct OpenListEntry: Decodable {
    let name: String
    let size: Int64
    let isDir: Bool

    enum CodingKeys: String, CodingKey {
        case name, size
        case isDir = "is_dir"
    }
}

struct OpenListFileDetails: Decodable {
    let name: String
    let size: Int64
    let sign: String?
    let rawURL: URL?
    let related: [OpenListEntry]?

    enum CodingKeys: String, CodingKey {
        case name, size, sign, related
        case rawURL = "raw_url"
    }
}

struct OpenListDirectoryPage: Decodable {
    let content: [OpenListEntry]?
    let total: Int
}

struct PlaybackItem: Identifiable, Equatable {
    let id = UUID()
    let videoPath: String
    let title: String
    let videoURL: URL
    let subtitleURL: URL?
    let fileSize: Int64
    let initialPosition: Double
}

struct OpenListClient {
    let session: URLSession
    let token: String

    static func connect(_ session: URLSession, password: String?) async throws -> Self {
        guard let password, !password.isEmpty else {
            throw OpenListError("未找到已迁移的 OpenList 管理员密码。")
        }
        let auth: OpenListAuth = try await post(session, "auth/login", body: ["username": "admin", "password": password])
        return Self(session: session, token: auth.token)
    }

    private static func post<Value: Decodable>(
        _ session: URLSession, _ route: String, body: [String: Any], token: String? = nil
    ) async throws -> Value {
        var request = URLRequest(url: OpenListConstants.origin.appendingPathComponent("api/\(route)"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token {
            request.setValue(token, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw OpenListError("本地 OpenList 接口请求失败。")
        }
        let result = try JSONDecoder().decode(OpenListAPIResponse<Value>.self, from: data)
        guard result.code == 200, let value = result.data else {
            throw OpenListError(result.message ?? "OpenList 无法读取该文件或目录。")
        }
        return value
    }

    func file(at path: String) async throws -> OpenListFileDetails {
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

    func originalURL(for path: String, details: OpenListFileDetails) -> URL {
        let is115 = Self.is115Playback(path: path, rawURL: details.rawURL)
        if let rawURL = details.rawURL {
            if OpenListConstants.isLocal(rawURL),
               rawURL.path.hasPrefix("/p/") || (!is115 && rawURL.path.hasPrefix("/d/")) {
                return rawURL
            }
            if rawURL.scheme == "https" || rawURL.scheme == "http" {
                if let host = rawURL.host, host == "127.0.0.1",
                   rawURL.path.hasPrefix("/p/") || !is115 {
                    return rawURL
                }
            }
        }
        var components = URLComponents(url: OpenListConstants.origin, resolvingAgainstBaseURL: false)!
        components.path = (is115 ? "/p" : "/d") + path
        if let sign = details.sign, !sign.isEmpty {
            components.queryItems = [URLQueryItem(name: "sign", value: sign)]
        }
        return components.url!
    }

    func subtitle(for video: OpenListFileDetails, at path: String) async throws -> URL? {
        let fm = FileManager.default
        let directory = (path as NSString).deletingLastPathComponent
        let basename = ((video.name as NSString).deletingPathExtension).precomposedStringWithCanonicalMapping.lowercased()
        let subtitlePriority = ["ass", "ssa", "srt", "vtt"]

        func match(_ entries: [OpenListEntry], onlyVideo: Bool) -> OpenListEntry? {
            for ext in subtitlePriority {
                let subs = entries.filter { !$0.isDir && ($0.name as NSString).pathExtension.lowercased() == ext }
                if subs.isEmpty { continue }
                func stem(_ entry: OpenListEntry) -> String {
                    (entry.name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
                }
                if let same = subs.first(where: { stem($0) == basename }) { return same }
                let variants = subs.filter { stem($0).hasPrefix(basename + ".") }
                if variants.count == 1 { return variants[0] }
                if onlyVideo && subs.count == 1 { return subs[0] }
            }
            return nil
        }

        var choice = match(video.related ?? [], onlyVideo: false)
        if choice == nil {
            let perPage = 100
            var siblings: [OpenListEntry] = []
            var page = 1
            while true {
                let listing: OpenListDirectoryPage = try await Self.post(
                    session, "fs/list", body: ["path": directory, "page": page, "per_page": perPage], token: token
                )
                siblings += listing.content ?? []
                if page * perPage >= listing.total { break }
                page += 1
            }
            let videos = siblings.filter { !$0.isDir && OpenListConstants.isVideo($0.name) }
            choice = match(siblings, onlyVideo: videos.count == 1)
        }
        guard let choice else { return nil }

        let subtitlePath = (directory == "/" ? "" : directory) + "/" + choice.name
        let detail = try await file(at: subtitlePath)
        let (download, response) = try await session.download(from: originalURL(for: subtitlePath, details: detail))
        defer { try? fm.removeItem(at: download) }
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
              let bytes = try download.resourceValues(forKeys: [.fileSizeKey]).fileSize,
              bytes > 0, (detail.size <= 0 || Int64(bytes) == detail.size) else {
            throw OpenListError("同目录字幕下载不完整。")
        }

        let key = SHA256.hash(data: Data(subtitlePath.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let folder = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OpenListSubtitles/\(key)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = (choice.name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "：")
        let destination = folder.appendingPathComponent(name)
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "ass" || ext == "ssa" {
            let rawData = try Data(contentsOf: download)
            let normalized = Self.normalizeASSSubtitle(rawData, fallbackFont: "STHeiti")
            try normalized.write(to: destination, options: .atomic)
        } else if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: download)
        } else {
            try fm.moveItem(at: download, to: destination)
        }
        return destination
    }

    private static func normalizeASSSubtitle(_ data: Data, fallbackFont: String) -> Data {
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let utf16 = String(data: data, encoding: .utf16) {
            text = utf16
        } else {
            let gbEncoding = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
            if let gb = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) {
                text = gb
            } else {
                return data
            }
        }

        // Rewrite unavailable desktop/Windows font names in [V4+ Styles] and inline \fn overrides
        // to the bundled CJK font while preserving all sizes, colors, borders, italics, and positions.
        var inStyles = false
        var fontColIndex = 1
        let lines = text.components(separatedBy: .newlines)
        var output: [String] = []
        output.reserveCapacity(lines.count)

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("[") && trimmed.hasSuffix("]") {
                let lower = trimmed.lowercased()
                inStyles = (lower == "[v4+ styles]" || lower == "[v4 styles]")
                output.append(rawLine)
                continue
            }
            if inStyles && trimmed.lowercased().hasPrefix("format:") {
                let cols = trimmed.dropFirst("format:".count)
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                if let idx = cols.firstIndex(of: "fontname") {
                    fontColIndex = idx
                }
                output.append(rawLine)
                continue
            }
            if inStyles && trimmed.lowercased().hasPrefix("style:") {
                let prefixEnd = rawLine.range(of: ":")!.upperBound
                let prefix = rawLine[..<prefixEnd]
                let rest = rawLine[prefixEnd...].trimmingCharacters(in: .whitespaces)
                var parts = rest.components(separatedBy: ",")
                if parts.indices.contains(fontColIndex) {
                    parts[fontColIndex] = fallbackFont
                    output.append("\(prefix) \(parts.joined(separator: ","))")
                    continue
                }
            }
            // Replace inline {\fn...} overrides with our bundled CJK font as well.
            if rawLine.contains("\\fn") {
                if let regex = try? NSRegularExpression(pattern: #"\\fn[^\\}]+"#) {
                    let range = NSRange(rawLine.startIndex..., in: rawLine)
                    let replaced = regex.stringByReplacingMatches(
                        in: rawLine,
                        range: range,
                        withTemplate: "\\\\fn\(fallbackFont)"
                    )
                    output.append(replaced)
                    continue
                }
            }
            output.append(rawLine)
        }
        return Data(output.joined(separator: "\n").utf8)
    }
}
