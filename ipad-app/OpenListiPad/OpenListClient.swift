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

struct OpenListSearchEntry: Decodable {
    let parent: String?
    let name: String
    let isDir: Bool
    let size: Int64?

    enum CodingKeys: String, CodingKey {
        case parent, name, size
        case isDir = "is_dir"
    }
}

struct OpenListSearchPage: Decodable {
    let content: [OpenListSearchEntry]?
    let total: Int?
}

struct ExternalSubtitleTrack: Identifiable, Equatable, Hashable {
    let id = UUID()
    let originalName: String
    let label: String
    let lang: String
    let fileExtension: String
    let mimeType: String
    let localURL: URL
}

struct PlaybackItem: Identifiable, Equatable {
    let id = UUID()
    let videoPath: String
    let title: String
    let videoURL: URL
    let subtitleURL: URL?
    let subtitles: [ExternalSubtitleTrack]
    let fileSize: Int64
    let initialPosition: Double

    init(
        videoPath: String,
        title: String,
        videoURL: URL,
        subtitleURL: URL?,
        subtitles: [ExternalSubtitleTrack] = [],
        fileSize: Int64,
        initialPosition: Double
    ) {
        self.videoPath = videoPath
        self.title = title
        self.videoURL = videoURL
        self.subtitleURL = subtitleURL
        self.subtitles = subtitles
        self.fileSize = fileSize
        self.initialPosition = initialPosition
    }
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

    func searchFiles(
        keywords: String,
        parent: String = "/",
        page: Int = 1,
        perPage: Int = 60
    ) async throws -> [MediaItem] {
        let pageData: OpenListSearchPage = try await Self.post(
            session,
            "fs/search",
            body: [
                "parent": parent,
                "keywords": keywords,
                "scope": 0,
                "page": page,
                "per_page": perPage,
            ],
            token: token
        )
        return (pageData.content ?? []).map { entry in
            let rawParent = entry.parent?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "/"
            let normalizedParent: String
            if rawParent.isEmpty || rawParent == "/" {
                normalizedParent = ""
            } else {
                let withSlash = rawParent.hasPrefix("/") ? rawParent : "/" + rawParent
                normalizedParent = withSlash.hasSuffix("/") ? String(withSlash.dropLast()) : withSlash
            }
            let fullPath = normalizedParent + "/" + entry.name
            return MediaItem(
                name: entry.name,
                path: fullPath,
                size: entry.size ?? 0,
                isDir: entry.isDir,
                modified: "",
                thumb: ""
            )
        }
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
        try await allSubtitles(for: video, at: path).first?.localURL
    }

    func allSubtitles(for video: OpenListFileDetails, at path: String) async throws -> [ExternalSubtitleTrack] {
        let fm = FileManager.default
        let directory = (path as NSString).deletingLastPathComponent
        let basename = ((video.name as NSString).deletingPathExtension).precomposedStringWithCanonicalMapping.lowercased()
        let supportedExts: Set<String> = ["ass", "ssa", "srt", "vtt"]

        func stem(_ entry: OpenListEntry) -> String {
            (entry.name as NSString).deletingPathExtension.precomposedStringWithCanonicalMapping.lowercased()
        }

        func score(_ entry: OpenListEntry, exactTier: Int) -> Int {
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

        func collectCandidates(_ entries: [OpenListEntry], onlyVideo: Bool) -> [OpenListEntry] {
            let subs = entries.filter { !$0.isDir && supportedExts.contains(($0.name as NSString).pathExtension.lowercased()) }
            var scored: [(OpenListEntry, Int)] = []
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
            chosen = collectCandidates(siblings, onlyVideo: videos.count == 1)
        }

        var seenNames = Set<String>()
        var tracks: [ExternalSubtitleTrack] = []
        for choice in chosen where seenNames.insert(choice.name).inserted {
            if tracks.count >= 6 { break }
            let subtitlePath = (directory == "/" ? "" : directory) + "/" + choice.name
            guard let detail = try? await file(at: subtitlePath),
                  let (download, response) = try? await session.download(from: originalURL(for: subtitlePath, details: detail)) else {
                continue
            }
            let rawData = (try? Data(contentsOf: download)) ?? Data()
            try? fm.removeItem(at: download)
            guard let status = (response as? HTTPURLResponse)?.statusCode, (200..<300).contains(status),
                  !rawData.isEmpty, (detail.size <= 0 || Int64(rawData.count) == detail.size) else {
                continue
            }

            let key = SHA256.hash(data: Data(subtitlePath.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
            guard let folder = try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("OpenListSubtitles/\(key)", isDirectory: true) else {
                continue
            }
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = (choice.name as NSString).lastPathComponent.replacingOccurrences(of: ":", with: "：")
            let destination = folder.appendingPathComponent(name)
            let ext = (name as NSString).pathExtension.lowercased()
            let normalized = Self.normalizeSubtitleData(rawData, ext: ext, fallbackFont: "STHeiti")
            try? normalized.write(to: destination, options: .atomic)

            let meta = Self.describeSubtitleTrack(name: choice.name, videoBasename: basename, ext: ext, index: tracks.count)
            tracks.append(
                ExternalSubtitleTrack(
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

    private static func decodeSubtitleString(_ data: Data) -> String {
        let bytes = [UInt8](data)
        if bytes.count >= 4 {
            if bytes[0] == 0xFF, bytes[1] == 0xFE, bytes[2] == 0x00, bytes[3] == 0x00,
               let s = String(data: Data(bytes.dropFirst(4)), encoding: .utf32LittleEndian) {
                return s
            }
            if bytes[0] == 0x00, bytes[1] == 0x00, bytes[2] == 0xFE, bytes[3] == 0xFF,
               let s = String(data: Data(bytes.dropFirst(4)), encoding: .utf32BigEndian) {
                return s
            }
        }
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF,
           let s = String(data: Data(bytes.dropFirst(3)), encoding: .utf8) {
            return s
        }
        if bytes.count >= 2 {
            if bytes[0] == 0xFF, bytes[1] == 0xFE,
               let s = String(data: Data(bytes.dropFirst(2)), encoding: .utf16LittleEndian) {
                return s
            }
            if bytes[0] == 0xFE, bytes[1] == 0xFF,
               let s = String(data: Data(bytes.dropFirst(2)), encoding: .utf16BigEndian) {
                return s
            }
        }
        let sampleLen = min(bytes.count, 512)
        if sampleLen >= 16 {
            var evenNulls = 0
            var oddNulls = 0
            for idx in 0..<sampleLen where bytes[idx] == 0 {
                if idx % 2 == 0 { evenNulls += 1 } else { oddNulls += 1 }
            }
            if oddNulls > sampleLen / 8 && evenNulls < sampleLen / 16,
               let s = String(data: data, encoding: .utf16LittleEndian) {
                return s
            }
            if evenNulls > sampleLen / 8 && oddNulls < sampleLen / 16,
               let s = String(data: data, encoding: .utf16BigEndian) {
                return s
            }
        }
        if let utf8 = String(data: data, encoding: .utf8), !utf8.contains("\u{FFFD}") {
            return utf8
        }
        let candidateCFEncodings: [CFStringEncodings] = [
            .GB_18030_2000,
            .big5_HKSCS_1999,
            .big5,
            .shiftJIS,
            .EUC_JP,
            .EUC_KR,
        ]
        var suggested: [NSNumber] = candidateCFEncodings.map {
            NSNumber(value: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue)))
        }
        suggested.append(NSNumber(value: String.Encoding.windowsCP1252.rawValue))
        suggested.append(NSNumber(value: String.Encoding.isoLatin1.rawValue))

        var converted: NSString?
        var lossy: ObjCBool = false
        let detected = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: suggested,
                .allowLossyKey: false,
            ],
            convertedString: &converted,
            usedLossyConversion: &lossy
        )
        if detected != 0, let str = converted as String? {
            return str
        }
        for num in suggested {
            if let str = String(data: data, encoding: String.Encoding(rawValue: num.uintValue)) {
                return str
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func normalizeSubtitleData(_ data: Data, ext: String, fallbackFont: String) -> Data {
        var text = decodeSubtitleString(data)
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        text = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if ext == "ass" || ext == "ssa" {
            return normalizeASSSubtitleText(text, fallbackFont: fallbackFont)
        }
        if ext == "srt", let regex = try? NSRegularExpression(pattern: #"(\d{2}:\d{2}:\d{2})\.(\d{3})"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1,$2")
        }
        return Data(text.utf8)
    }

    private static func normalizeASSSubtitleText(_ text: String, fallbackFont: String) -> Data {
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
