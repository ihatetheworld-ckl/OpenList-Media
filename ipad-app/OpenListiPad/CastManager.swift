import AVFoundation
import AVKit
import Darwin
import Foundation
import Network
import Security
import SwiftUI
import UIKit

// MARK: - Network Helpers

enum CastNetworkUtils {
    static func activeWiFiIPv4Address() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var candidates: [(name: String, ip: String)] = []
        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp, !isLoopback, let addr = interface.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: interface.ifa_name)
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostBuffer)
                    if !ip.hasPrefix("127."), !ip.hasPrefix("169.254.") {
                        candidates.append((name: name, ip: ip))
                    }
                }
            }
            ptr = interface.ifa_next
        }

        for preferred in ["en0", "en1", "en2", "bridge0"] {
            if let hit = candidates.first(where: { $0.name == preferred }) {
                return hit.ip
            }
        }
        return candidates.first(where: { $0.name.hasPrefix("en") })?.ip ?? candidates.first?.ip
    }

    static func makeDirectLANSession(
        requestTimeout: TimeInterval = 8,
        resourceTimeout: TimeInterval = 30
    ) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = requestTimeout
        config.timeoutIntervalForResource = resourceTimeout
        return URLSession(configuration: config)
    }

    static func mimeType(for filename: String) -> String {
        switch (filename as NSString).pathExtension.lowercased() {
        case "mp4", "m4v": return "video/mp4"
        case "mkv": return "video/x-matroska"
        case "mov": return "video/quicktime"
        case "ts", "m2ts": return "video/mp2t"
        case "webm": return "video/webm"
        case "flv": return "video/x-flv"
        case "avi": return "video/x-msvideo"
        case "wmv": return "video/x-ms-wmv"
        case "mpg", "mpeg": return "video/mpeg"
        case "m3u8": return "application/vnd.apple.mpegurl"
        default: return "video/mp4"
        }
    }

    static func subtitleMimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "ass", "ssa": return "text/x-ssa"
        case "vtt": return "text/vtt"
        default: return "application/x-subrip"
        }
    }

    static func normalizedUTF8SubtitleData(from fileURL: URL) -> Data? {
        guard let raw = try? Data(contentsOf: fileURL), !raw.isEmpty else { return nil }
        var text = decodeSubtitleText(raw)
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        text = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if fileURL.pathExtension.lowercased() == "srt",
           let regex = try? NSRegularExpression(pattern: #"(\d{2}:\d{2}:\d{2})\.(\d{3})"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1,$2")
        }
        return Data(text.utf8)
    }

    private static func decodeSubtitleText(_ data: Data) -> String {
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

    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func formatHMS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    static func parseHMS(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":")
        guard parts.count == 3,
              let h = Double(parts[0]),
              let m = Double(parts[1]),
              let s = Double(parts[2]) else {
            return 0
        }
        return max(0, h * 3600 + m * 60 + s)
    }

    enum ByteRangeParseResult {
        case none
        case valid(start: Int64, end: Int64)
        case invalid
    }

    static func parseByteRange(_ rawHeader: String?, fileSize: Int64) -> ByteRangeParseResult {
        guard let rawHeader else { return .none }
        let trimmed = rawHeader.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .none }
        guard fileSize > 0 else { return .invalid }
        guard trimmed.lowercased().hasPrefix("bytes=") else { return .invalid }

        let specList = String(trimmed.dropFirst("bytes=".count))
        let firstSpec = specList.split(separator: ",", maxSplits: 1).first.map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let dash = firstSpec.firstIndex(of: "-") else { return .invalid }

        let startPart = String(firstSpec[..<dash]).trimmingCharacters(in: .whitespacesAndNewlines)
        let endPart = String(firstSpec[firstSpec.index(after: dash)...]).trimmingCharacters(in: .whitespacesAndNewlines)

        if startPart.isEmpty {
            guard !endPart.isEmpty, let suffixLen = Int64(endPart), suffixLen > 0 else { return .invalid }
            let start = max(0, fileSize - suffixLen)
            return .valid(start: start, end: fileSize - 1)
        }

        guard let start = Int64(startPart), start >= 0, start < fileSize else { return .invalid }
        if endPart.isEmpty {
            return .valid(start: start, end: fileSize - 1)
        }
        guard let rawEnd = Int64(endPart), rawEnd >= start else { return .invalid }
        return .valid(start: start, end: min(rawEnd, fileSize - 1))
    }

    static func asciiHTTPReason(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 206: return "Partial Content"
        case 301: return "Moved Permanently"
        case 302: return "Found"
        case 307: return "Temporary Redirect"
        case 308: return "Permanent Redirect"
        case 400: return "Bad Request"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 405: return "Method Not Allowed"
        case 416: return "Range Not Satisfiable"
        case 500: return "Internal Server Error"
        case 502: return "Bad Gateway"
        case 503: return "Service Unavailable"
        default: return "OK"
        }
    }

    static func xmlEscape(_ text: String) -> String {
        var out = text
        out = out.replacingOccurrences(of: "&", with: "&amp;")
        out = out.replacingOccurrences(of: "<", with: "&lt;")
        out = out.replacingOccurrences(of: ">", with: "&gt;")
        out = out.replacingOccurrences(of: "\"", with: "&quot;")
        out = out.replacingOccurrences(of: "'", with: "&apos;")
        return out
    }
}

// MARK: - On-Demand Token-Gated LAN HTTP Range Relay (Direct TCP Loopback Pipe)

final class RelayCounters {
    private let lock = NSLock()
    private var activeCount: Int = 0
    private var bytesWindow: Int64 = 0
    private var totalBytes: Int64 = 0

    func connectionStarted() {
        lock.withLock {
            activeCount += 1
        }
    }

    func connectionEnded() {
        lock.withLock {
            activeCount = max(0, activeCount - 1)
        }
    }

    func addBytes(_ count: Int64) {
        guard count > 0 else { return }
        lock.withLock {
            bytesWindow += count
            totalBytes += count
        }
    }

    func sampleAndResetWindow() -> (active: Int, windowBytes: Int64, totalBytes: Int64) {
        lock.withLock {
            let res = (activeCount, bytesWindow, totalBytes)
            bytesWindow = 0
            return res
        }
    }

    func resetAll() {
        lock.withLock {
            activeCount = 0
            bytesWindow = 0
            totalBytes = 0
        }
    }
}

@MainActor
final class RelayTelemetry: ObservableObject {
    @Published private(set) var activeConnections: Int = 0
    @Published private(set) var bytesPerSecond: Double = 0
    @Published private(set) var totalBytesSent: Int64 = 0
    @Published private(set) var resolvedFileSize: Int64 = 0

    private var sampleTask: Task<Void, Never>?

    var formattedSpeed: String? {
        guard bytesPerSecond >= 1024 else { return nil }
        let mb = bytesPerSecond / 1_048_576.0
        if mb >= 1.0 {
            return String(format: "%.1f MB/s", mb)
        }
        return String(format: "%.0f KB/s", bytesPerSecond / 1024.0)
    }

    func setResolvedFileSize(_ size: Int64) {
        resolvedFileSize = size
    }

    func startSampling(counters: RelayCounters) {
        sampleTask?.cancel()
        sampleTask = Task { [weak self] in
            var lastTick = Date()
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { break }
                let now = Date()
                let elapsed = max(0.25, now.timeIntervalSince(lastTick))
                lastTick = now
                let snap = counters.sampleAndResetWindow()
                self?.activeConnections = snap.active
                self?.bytesPerSecond = Double(snap.windowBytes) / elapsed
                self?.totalBytesSent = snap.totalBytes
            }
        }
    }

    func stopSampling() {
        sampleTask?.cancel()
        sampleTask = nil
        activeConnections = 0
        bytesPerSecond = 0
        totalBytesSent = 0
    }
}

private actor RelayChunkCache {
    static let chunkSize: Int64 = 2_097_152 // 2 MB per chunk
    static let maxCachedChunks: Int = 8     // 16 MB hard cap in RAM (2 pinned + 6 sliding read-ahead)

    let upstreamURL: URL
    let fileSize: Int64
    let lastChunkIndex: Int
    private let pinnedChunks: Set<Int>
    private let session: URLSession

    private var chunks: [Int: Data] = [:]
    private var lruOrder: [Int] = []
    private var inFlight: [Int: Task<Data, Error>] = [:]
    private var isClosed = false

    init(upstreamURL: URL, fileSize: Int64) {
        self.upstreamURL = upstreamURL
        self.fileSize = fileSize
        let lastIdx = max(0, Int((max(1, fileSize) - 1) / Self.chunkSize))
        self.lastChunkIndex = lastIdx
        self.pinnedChunks = lastIdx > 0 ? [0, lastIdx] : [0]

        let cfg = URLSessionConfiguration.ephemeral
        cfg.connectionProxyDictionary = [:]
        cfg.waitsForConnectivity = false
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: cfg)
    }

    func invalidate() {
        isClosed = true
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        chunks.removeAll()
        lruOrder.removeAll()
        session.invalidateAndCancel()
    }

    func prewarmHeadAndTail() {
        guard !isClosed else { return }
        _ = startFetchIfNeeded(index: 0)
        if lastChunkIndex > 0 {
            _ = startFetchIfNeeded(index: lastChunkIndex)
        }
    }

    func prefetchAhead(fromChunk startChunk: Int, count: Int = 3) {
        guard !isClosed, startChunk <= lastChunkIndex else { return }
        let upper = min(lastChunkIndex, startChunk + count - 1)
        for idx in startChunk...upper {
            if chunks[idx] == nil && inFlight[idx] == nil {
                _ = startFetchIfNeeded(index: idx)
            }
        }
    }

    func chunk(index: Int) async throws -> Data {
        guard !isClosed else { throw CancellationError() }
        if let cached = chunks[index] {
            touchLRU(index)
            return cached
        }
        let task = startFetchIfNeeded(index: index)
        return try await task.value
    }

    private func startFetchIfNeeded(index: Int) -> Task<Data, Error> {
        if let existing = inFlight[index] {
            return existing
        }
        let chunkStart = Int64(index) * Self.chunkSize
        let chunkEnd = min(fileSize - 1, chunkStart + Self.chunkSize - 1)
        let upstreamURL = self.upstreamURL
        let session = self.session

        let task = Task<Data, Error> {
            var req = URLRequest(url: upstreamURL, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.setValue("bytes=\(chunkStart)-\(chunkEnd)", forHTTPHeaderField: "Range")

            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 206 || http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? 502
                throw OpenListError("上游分块读取失败 HTTP \(code)")
            }
            let expected = Int(chunkEnd - chunkStart + 1)
            if http.statusCode == 200 && data.count > expected && Int(chunkStart) < data.count {
                let sliceEnd = min(data.count, Int(chunkStart) + expected)
                return data.subdata(in: Int(chunkStart)..<sliceEnd)
            }
            return data
        }

        inFlight[index] = task
        Task {
            do {
                let data = try await task.value
                self.finishFetch(index: index, data: data)
            } catch {
                self.clearInFlight(index: index)
            }
        }
        return task
    }

    private func finishFetch(index: Int, data: Data) {
        inFlight.removeValue(forKey: index)
        guard !isClosed, !data.isEmpty else { return }
        chunks[index] = data
        touchLRU(index)
        evictIfNeeded()
    }

    private func clearInFlight(index: Int) {
        inFlight.removeValue(forKey: index)
    }

    private func touchLRU(_ index: Int) {
        lruOrder.removeAll(where: { $0 == index })
        lruOrder.append(index)
    }

    private func evictIfNeeded() {
        while chunks.count > Self.maxCachedChunks {
            if let victimIdx = lruOrder.firstIndex(where: { !pinnedChunks.contains($0) }) {
                let victim = lruOrder.remove(at: victimIdx)
                chunks.removeValue(forKey: victim)
            } else if let fallback = lruOrder.first {
                lruOrder.removeFirst()
                chunks.removeValue(forKey: fallback)
            } else {
                break
            }
        }
    }
}

private struct RelaySubtitleEntry {
    let data: Data
    let ext: String
    let mime: String
    let label: String
    let lang: String
}

private struct RelayTarget {
    let item: PlaybackItem
    let upstreamPath: String
    let fileSize: Int64
    let extensionHint: String
    let externalRedirectURL: URL?
    let chunkCache: RelayChunkCache?
    let subtitles: [RelaySubtitleEntry]
}

private final class UpstreamProbeDelegate: NSObject, URLSessionTaskDelegate {
    let lock = NSLock()
    var latestLocalURL: URL?
    var externalRedirectURL: URL?

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url else {
            completionHandler(nil)
            return
        }
        if OpenListConstants.isLocal(url) {
            lock.withLock { latestLocalURL = url }
            var req = request
            req.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            completionHandler(req)
        } else {
            lock.withLock { externalRedirectURL = url }
            completionHandler(nil)
        }
    }
}

final class LANMediaCastRelay {
    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.openlist.cast.relay.listener")
    private let stateLock = NSLock()
    private var activeHandlers: [UUID: DirectTCPRelayHandler] = [:]
    private let counters = RelayCounters()

    struct RelayedSubtitlePayload: Hashable {
        let url: URL
        let ext: String
        let mime: String
        let label: String
        let lang: String
    }

    private(set) var boundPort: UInt16?
    private(set) var hostIP: String?
    private(set) var activeToken: String = ""
    private(set) var subtitleRelayURL: URL?
    private(set) var subtitleExt: String?
    private(set) var relayedSubtitles: [RelayedSubtitlePayload] = []
    private var currentTarget: RelayTarget?

    var relayBaseURL: String? {
        guard let hostIP, let boundPort, !activeToken.isEmpty else { return nil }
        return "http://\(hostIP):\(boundPort)"
    }

    func start(for item: PlaybackItem, telemetry: RelayTelemetry? = nil) async throws -> URL {
        guard let wifiIP = CastNetworkUtils.activeWiFiIPv4Address() else {
            throw OpenListError("未检测到有效的 Wi-Fi 局域网 IP，请先将 iPhone 连接到与电视相同的 Wi-Fi。")
        }

        let probe = await Self.probeAndWarmUpstream(url: item.videoURL, fallbackSize: item.fileSize)
        if let telemetry {
            await telemetry.setResolvedFileSize(probe.fileSize)
            await telemetry.startSampling(counters: counters)
        }

        let rawExt = ((item.videoPath as NSString).pathExtension).lowercased().filter {
            $0.isASCII && ($0.isLetter || $0.isNumber)
        }
        let ext = rawExt.isEmpty ? "mp4" : rawExt
        let comps = URLComponents(url: probe.finalLocalURL, resolvingAgainstBaseURL: false)
        let encodedPath = comps?.percentEncodedPath ?? "/"
        let query = comps?.percentEncodedQuery
        let upstreamPath = (query != nil && !query!.isEmpty) ? "\(encodedPath)?\(query!)" : encodedPath

        var newCache: RelayChunkCache?
        if probe.fileSize > 0 && probe.externalRedirectURL == nil {
            let cache = RelayChunkCache(upstreamURL: probe.finalLocalURL, fileSize: probe.fileSize)
            newCache = cache
            Task.detached(priority: .userInitiated) {
                await cache.prewarmHeadAndTail()
            }
        }

        var loadedSubs: [RelaySubtitleEntry] = []
        if !item.subtitles.isEmpty {
            for track in item.subtitles {
                guard let normalized = CastNetworkUtils.normalizedUTF8SubtitleData(from: track.localURL) else { continue }
                let cleanExt = track.fileExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
                let ext = cleanExt.isEmpty ? "srt" : cleanExt
                loadedSubs.append(
                    RelaySubtitleEntry(
                        data: normalized,
                        ext: ext,
                        mime: CastNetworkUtils.subtitleMimeType(for: ext),
                        label: track.label,
                        lang: track.lang
                    )
                )
            }
        } else if let subURL = item.subtitleURL,
                  let normalizedSub = CastNetworkUtils.normalizedUTF8SubtitleData(from: subURL) {
            let rawSubExt = subURL.pathExtension.lowercased().filter {
                $0.isASCII && ($0.isLetter || $0.isNumber)
            }
            let cleanSubExt = rawSubExt.isEmpty ? "srt" : rawSubExt
            loadedSubs.append(
                RelaySubtitleEntry(
                    data: normalizedSub,
                    ext: cleanSubExt,
                    mime: CastNetworkUtils.subtitleMimeType(for: cleanSubExt),
                    label: "外挂字幕 (.\(cleanSubExt))",
                    lang: "zh"
                )
            )
        }

        let target = RelayTarget(
            item: item,
            upstreamPath: upstreamPath,
            fileSize: probe.fileSize,
            extensionHint: ext,
            externalRedirectURL: probe.externalRedirectURL,
            chunkCache: newCache,
            subtitles: loadedSubs
        )

        let previousCacheToInvalidate: RelayChunkCache? = stateLock.withLock {
            let prev = currentTarget?.chunkCache
            return prev
        }

        if let listener, let port = boundPort, hostIP == wifiIP, listener.state == .ready {
            let newToken = Self.generateToken()
            let payloads = buildRelayedSubtitles(ip: wifiIP, port: port, token: newToken, entries: loadedSubs)
            stateLock.withLock {
                currentTarget = target
                activeToken = newToken
                relayedSubtitles = payloads
                subtitleExt = payloads.first?.ext
                subtitleRelayURL = payloads.first?.url
            }
            if let previousCacheToInvalidate {
                Task { await previousCacheToInvalidate.invalidate() }
            }
            return buildRelayURL(ip: wifiIP, port: port, token: newToken, ext: ext)
        }

        stop()
        if let previousCacheToInvalidate {
            Task { await previousCacheToInvalidate.invalidate() }
        }

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true

        let newListener = try NWListener(using: params, on: .any)
        let newToken = Self.generateToken()

        stateLock.withLock {
            hostIP = wifiIP
            currentTarget = target
            activeToken = newToken
            relayedSubtitles = []
            subtitleExt = loadedSubs.first?.ext
            subtitleRelayURL = nil
        }

        let actualPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            let resumeLock = NSLock()
            let finish: (Result<UInt16, Error>) -> Void = { result in
                resumeLock.withLock {
                    guard !resumed else { return }
                    resumed = true
                    continuation.resume(with: result)
                }
            }

            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let port = newListener.port?.rawValue, port > 0 {
                        finish(.success(port))
                    } else {
                        finish(.failure(OpenListError("局域网投屏服务未能获取监听端口。")))
                    }
                case .failed(let error):
                    finish(.failure(error))
                case .cancelled:
                    finish(.failure(OpenListError("局域网投屏中继服务已取消。")))
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            self.listener = newListener
            newListener.start(queue: self.listenerQueue)
        }

        let payloads = buildRelayedSubtitles(ip: wifiIP, port: actualPort, token: newToken, entries: loadedSubs)
        stateLock.withLock {
            boundPort = actualPort
            relayedSubtitles = payloads
            subtitleExt = payloads.first?.ext
            subtitleRelayURL = payloads.first?.url
        }

        if let telemetry {
            await telemetry.startSampling(counters: counters)
        }

        return buildRelayURL(ip: wifiIP, port: actualPort, token: newToken, ext: ext)
    }

    func stop() {
        listener?.cancel()
        listener = nil

        stateLock.lock()
        let handlers = Array(activeHandlers.values)
        activeHandlers.removeAll()
        let cacheToInvalidate = currentTarget?.chunkCache
        boundPort = nil
        currentTarget = nil
        activeToken = ""
        relayedSubtitles = []
        subtitleRelayURL = nil
        subtitleExt = nil
        stateLock.unlock()

        for handler in handlers {
            handler.cancel()
        }
        if let cacheToInvalidate {
            Task { await cacheToInvalidate.invalidate() }
        }
        counters.resetAll()
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        counters.connectionStarted()
        let handler = DirectTCPRelayHandler(
            id: id,
            clientConn: connection,
            snapshotProvider: { [weak self] in
                guard let self else { return (nil, "") }
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return (self.currentTarget, self.activeToken)
            },
            onBytesSent: { [weak self] bytes in
                self?.counters.addBytes(bytes)
            },
            onFinished: { [weak self] finishedID in
                guard let self else { return }
                self.counters.connectionEnded()
                self.stateLock.lock()
                self.activeHandlers.removeValue(forKey: finishedID)
                self.stateLock.unlock()
            }
        )
        stateLock.lock()
        activeHandlers[id] = handler
        stateLock.unlock()
        handler.start()
    }

    private func buildRelayedSubtitles(
        ip: String,
        port: UInt16,
        token: String,
        entries: [RelaySubtitleEntry]
    ) -> [RelayedSubtitlePayload] {
        entries.enumerated().compactMap { idx, entry in
            guard let u = URL(string: "http://\(ip):\(port)/cast/\(token)/sub_\(idx).\(entry.ext)") else {
                return nil
            }
            return RelayedSubtitlePayload(
                url: u,
                ext: entry.ext,
                mime: entry.mime,
                label: entry.label,
                lang: entry.lang
            )
        }
    }

    private func buildRelayURL(ip: String, port: UInt16, token: String, ext: String) -> URL {
        URL(string: "http://\(ip):\(port)/cast/\(token)/video.\(ext)")!
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    private static func probeAndWarmUpstream(
        url: URL,
        fallbackSize: Int64
    ) async -> (finalLocalURL: URL, fileSize: Int64, externalRedirectURL: URL?) {
        let delegate = UpstreamProbeDelegate()
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        let probeSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { probeSession.invalidateAndCancel() }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "GET"
        req.setValue("bytes=0-0", forHTTPHeaderField: "Range")

        var resolvedSize = fallbackSize
        if let (_, response) = try? await probeSession.data(for: req),
           let http = response as? HTTPURLResponse {
            if let cr = http.value(forHTTPHeaderField: "Content-Range"),
               let slash = cr.lastIndex(of: "/") {
                let tail = cr[cr.index(after: slash)...].trimmingCharacters(in: .whitespacesAndNewlines)
                if let total = Int64(tail), total > 0 {
                    resolvedSize = total
                }
            } else if http.statusCode == 200,
                      let cl = http.value(forHTTPHeaderField: "Content-Length"),
                      let total = Int64(cl), total > 0 {
                resolvedSize = total
            }
        }

        let (localRedirect, externalRedirect) = delegate.lock.withLock {
            (delegate.latestLocalURL, delegate.externalRedirectURL)
        }
        return (localRedirect ?? url, resolvedSize, externalRedirect)
    }
}

private final class DirectTCPRelayHandler {
    let id: UUID
    private let clientConn: NWConnection
    private let snapshotProvider: () -> (RelayTarget?, String)
    private let onBytesSent: (Int64) -> Void
    private let onFinished: (UUID) -> Void

    private let ioQueue: DispatchQueue
    private var upstreamConn: NWConnection?
    private var streamTask: Task<Void, Never>?
    private var pendingSendCompletion: ((Result<Void, Error>) -> Void)?
    private var clientHeaderBuffer = Data()
    private var upstreamHeaderBuffer = Data()
    private var didParseClientRequest = false
    private var isClosed = false
    private var requestMethod = "GET"
    private var targetInfo: RelayTarget?
    private let closeLock = NSLock()

    init(
        id: UUID,
        clientConn: NWConnection,
        snapshotProvider: @escaping () -> (RelayTarget?, String),
        onBytesSent: @escaping (Int64) -> Void,
        onFinished: @escaping (UUID) -> Void
    ) {
        self.id = id
        self.clientConn = clientConn
        self.snapshotProvider = snapshotProvider
        self.onBytesSent = onBytesSent
        self.onFinished = onFinished
        self.ioQueue = DispatchQueue(label: "com.openlist.cast.pipe.\(id.uuidString.prefix(8))")
    }

    func start() {
        clientConn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.cancel()
            default:
                break
            }
        }
        clientConn.start(queue: ioQueue)
        receiveClientRequestChunk()
    }

    func cancel() {
        closeLock.lock()
        let alreadyClosed = isClosed
        isClosed = true
        let up = upstreamConn
        upstreamConn = nil
        let task = streamTask
        streamTask = nil
        let pendingSend = pendingSendCompletion
        pendingSendCompletion = nil
        closeLock.unlock()

        if alreadyClosed { return }
        pendingSend?(.failure(CancellationError()))
        task?.cancel()
        up?.cancel()
        clientConn.cancel()
        onFinished(id)
    }

    private func checkClosed() -> Bool {
        closeLock.lock()
        defer { closeLock.unlock() }
        return isClosed
    }

    private func receiveClientRequestChunk() {
        clientConn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self, !self.checkClosed() else { return }
            if let data, !data.isEmpty {
                self.clientHeaderBuffer.append(data)
            }
            if let range = self.clientHeaderBuffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = self.clientHeaderBuffer.subdata(in: 0..<range.lowerBound)
                self.clientHeaderBuffer.removeAll(keepingCapacity: false)
                self.handleClientHTTPRequest(headerData)
                return
            }
            if self.clientHeaderBuffer.count > 65_536 {
                self.sendSimpleError(status: 400)
                return
            }
            if isComplete || error != nil {
                self.cancel()
                return
            }
            self.receiveClientRequestChunk()
        }
    }

    private func watchClientDisconnect() {
        clientConn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] _, _, isComplete, error in
            guard let self, !self.checkClosed() else { return }
            if isComplete || error != nil {
                self.cancel()
                return
            }
            self.watchClientDisconnect()
        }
    }

    private func handleClientHTTPRequest(_ headerData: Data) {
        guard !didParseClientRequest else { return }
        didParseClientRequest = true

        guard let headerString = String(data: headerData, encoding: .utf8) else {
            sendSimpleError(status: 400)
            return
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleError(status: 400)
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleError(status: 400)
            return
        }

        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        requestMethod = method

        if method == "OPTIONS" {
            let header =
                "HTTP/1.1 200 OK\r\n" +
                "Allow: GET, HEAD, OPTIONS\r\n" +
                "Accept-Ranges: bytes\r\n" +
                "Content-Length: 0\r\n" +
                "Connection: close\r\n\r\n"
            clientConn.send(content: Data(header.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.cancel()
            })
            return
        }

        guard method == "GET" || method == "HEAD" else {
            sendSimpleError(status: 405)
            return
        }

        let (target, token) = snapshotProvider()
        guard let target, !token.isEmpty else {
            sendSimpleError(status: 503)
            return
        }

        let reqPath = rawTarget.split(separator: "?").first.map(String.init) ?? rawTarget
        guard reqPath.hasPrefix("/cast/\(token)/") else {
            sendSimpleError(status: 403)
            return
        }

        let prefix = "/cast/\(token)/"
        let leaf = String(reqPath.dropFirst(prefix.count))
        var matchedSub: RelaySubtitleEntry?
        if leaf.hasPrefix("sub_"), let dot = leaf.firstIndex(of: ".") {
            let idxStr = String(leaf[leaf.index(leaf.startIndex, offsetBy: 4)..<dot])
            if let idx = Int(idxStr), target.subtitles.indices.contains(idx) {
                matchedSub = target.subtitles[idx]
            }
        } else if let first = target.subtitles.first, leaf == "subtitle.\(first.ext)" {
            matchedSub = first
        }
        if let matchedSub {
            let header =
                "HTTP/1.1 200 OK\r\n" +
                "Content-Type: \(matchedSub.mime); charset=utf-8\r\n" +
                "Content-Length: \(matchedSub.data.count)\r\n" +
                "Access-Control-Allow-Origin: *\r\n" +
                "Connection: close\r\n\r\n"
            var packet = Data(header.utf8)
            if method == "GET" {
                packet.append(matchedSub.data)
            }
            clientConn.send(content: packet, isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.cancel()
            })
            return
        }

        if let redirectURL = target.externalRedirectURL {
            let header =
                "HTTP/1.1 302 Found\r\n" +
                "Location: \(redirectURL.absoluteString)\r\n" +
                "Content-Length: 0\r\n" +
                "Connection: close\r\n\r\n"
            clientConn.send(content: Data(header.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.cancel()
            })
            return
        }

        var clientHeaders: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            clientHeaders[key] = val
        }

        targetInfo = target
        let mimeType = CastNetworkUtils.mimeType(for: "video.\(target.extensionHint)")

        // Always serve HEAD locally when fileSize is known (OpenList /p/ rejects HEAD with HTTP 500!)
        if method == "HEAD", target.fileSize > 0 {
            let rangeResult = CastNetworkUtils.parseByteRange(clientHeaders["range"], fileSize: target.fileSize)
            switch rangeResult {
            case .invalid:
                sendRangeNotSatisfiable(fileSize: target.fileSize)
            case .none:
                let header = buildDLNAHeaders(
                    statusCode: 200,
                    contentType: mimeType,
                    contentLength: target.fileSize,
                    contentRange: nil
                )
                clientConn.send(content: header, isComplete: true, completion: .contentProcessed { [weak self] _ in
                    self?.cancel()
                })
            case .valid(let start, let end):
                let len = end - start + 1
                let header = buildDLNAHeaders(
                    statusCode: 206,
                    contentType: mimeType,
                    contentLength: len,
                    contentRange: "bytes \(start)-\(end)/\(target.fileSize)"
                )
                clientConn.send(content: header, isComplete: true, completion: .contentProcessed { [weak self] _ in
                    self?.cancel()
                })
            }
            return
        }

        watchClientDisconnect()

        // Serve GET via 16 MB parallel read-ahead RelayChunkCache whenever fileSize is known
        if method == "GET", let cache = target.chunkCache, target.fileSize > 0 {
            let rangeResult = CastNetworkUtils.parseByteRange(clientHeaders["range"], fileSize: target.fileSize)
            let rangeStart: Int64
            let rangeEnd: Int64
            let statusCode: Int
            let contentRange: String?

            switch rangeResult {
            case .invalid:
                sendRangeNotSatisfiable(fileSize: target.fileSize)
                return
            case .none:
                statusCode = 200
                rangeStart = 0
                rangeEnd = target.fileSize - 1
                contentRange = nil
            case .valid(let start, let end):
                statusCode = 206
                rangeStart = start
                rangeEnd = end
                contentRange = "bytes \(start)-\(end)/\(target.fileSize)"
            }

            let responseLength = rangeEnd - rangeStart + 1
            let headerData = buildDLNAHeaders(
                statusCode: statusCode,
                contentType: mimeType,
                contentLength: responseLength,
                contentRange: contentRange
            )

            let task = Task { [weak self] in
                guard let self else { return }
                await self.streamUsingChunkCache(
                    cache: cache,
                    headerData: headerData,
                    rangeStart: rangeStart,
                    rangeEnd: rangeEnd
                )
            }
            closeLock.lock()
            if isClosed {
                closeLock.unlock()
                task.cancel()
                return
            }
            streamTask = task
            closeLock.unlock()
            return
        }

        // Fallback raw TCP pipe (when fileSize <= 0)
        var upstreamRequestLines = [
            "\(method) \(target.upstreamPath) HTTP/1.1",
            "Host: 127.0.0.1:5244",
            "User-Agent: OpenList-CastRelay/1.0",
            "Accept: */*",
        ]
        if let rangeHeader = clientHeaders["range"], !rangeHeader.isEmpty {
            upstreamRequestLines.append("Range: \(rangeHeader)")
        }
        upstreamRequestLines.append("Connection: close")
        upstreamRequestLines.append("")
        upstreamRequestLines.append("")
        let upstreamRequestData = Data(upstreamRequestLines.joined(separator: "\r\n").utf8)

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        let upstream = NWConnection(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: 5244)!,
            using: params
        )

        closeLock.lock()
        if isClosed {
            closeLock.unlock()
            upstream.cancel()
            return
        }
        upstreamConn = upstream
        closeLock.unlock()

        upstream.stateUpdateHandler = { [weak self] state in
            guard let self, !self.checkClosed() else { return }
            switch state {
            case .ready:
                upstream.send(content: upstreamRequestData, isComplete: false, completion: .contentProcessed { [weak self] err in
                    guard let self, !self.checkClosed() else { return }
                    if err != nil {
                        self.sendSimpleError(status: 502)
                        return
                    }
                    self.receiveUpstreamHeaders(from: upstream)
                })
            case .failed:
                self.sendSimpleError(status: 502)
            case .cancelled:
                self.cancel()
            default:
                break
            }
        }
        upstream.start(queue: ioQueue)
    }

    private func buildDLNAHeaders(
        statusCode: Int,
        contentType: String,
        contentLength: Int64,
        contentRange: String?
    ) -> Data {
        var lines = [
            "HTTP/1.1 \(statusCode) \(CastNetworkUtils.asciiHTTPReason(for: statusCode))",
            "Content-Type: \(contentType)",
            "Accept-Ranges: bytes",
            "transferMode.dlna.org: Streaming",
            "contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000",
        ]
        if let contentRange {
            lines.append("Content-Range: \(contentRange)")
        }
        lines.append("Content-Length: \(contentLength)")
        lines.append("Connection: close")
        lines.append("")
        lines.append("")
        return Data(lines.joined(separator: "\r\n").utf8)
    }

    private func sendRangeNotSatisfiable(fileSize: Int64) {
        let header =
            "HTTP/1.1 416 Range Not Satisfiable\r\n" +
            "Content-Range: bytes */\(fileSize)\r\n" +
            "Accept-Ranges: bytes\r\n" +
            "Content-Length: 0\r\n" +
            "Connection: close\r\n\r\n"
        clientConn.send(content: Data(header.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }

    private func streamUsingChunkCache(
        cache: RelayChunkCache,
        headerData: Data,
        rangeStart: Int64,
        rangeEnd: Int64
    ) async {
        do {
            try await sendDataAsync(headerData, isComplete: false)
            var cursor = rangeStart
            let sliceSize = 262_144

            while cursor <= rangeEnd {
                if checkClosed() || Task.isCancelled { return }
                let chunkIdx = Int(cursor / RelayChunkCache.chunkSize)
                await cache.prefetchAhead(fromChunk: chunkIdx + 1, count: 3)
                let chunkData = try await cache.chunk(index: chunkIdx)
                if checkClosed() || Task.isCancelled { return }

                let chunkStartByte = Int64(chunkIdx) * RelayChunkCache.chunkSize
                let localStart = Int(cursor - chunkStartByte)
                guard localStart >= 0, localStart < chunkData.count else {
                    cancel()
                    return
                }
                let availableEndByte = min(rangeEnd, chunkStartByte + Int64(chunkData.count) - 1)
                let localEndExclusive = Int(availableEndByte - chunkStartByte) + 1
                guard localEndExclusive > localStart, localEndExclusive <= chunkData.count else {
                    cancel()
                    return
                }

                var offset = localStart
                while offset < localEndExclusive {
                    if checkClosed() || Task.isCancelled { return }
                    let stepEnd = min(localEndExclusive, offset + sliceSize)
                    let subSlice = chunkData.subdata(in: offset..<stepEnd)
                    let nextBytePos = chunkStartByte + Int64(stepEnd)
                    let isFinalSlice = (nextBytePos > rangeEnd)
                    onBytesSent(Int64(subSlice.count))
                    try await sendDataAsync(subSlice, isComplete: isFinalSlice)
                    offset = stepEnd
                }
                cursor += Int64(localEndExclusive - localStart)
            }
            cancel()
        } catch {
            cancel()
        }
    }

    private func registerPendingSend(_ completion: @escaping (Result<Void, Error>) -> Void) -> Bool {
        closeLock.withLock {
            if isClosed { return false }
            pendingSendCompletion = completion
            return true
        }
    }

    private func clearPendingSend() {
        closeLock.withLock {
            pendingSendCompletion = nil
        }
    }

    private func sendDataAsync(_ data: Data, isComplete: Bool) async throws {
        if checkClosed() || Task.isCancelled {
            throw CancellationError()
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let finishLock = NSLock()
            var didFinish = false
            let finish: (Result<Void, Error>) -> Void = { result in
                finishLock.withLock {
                    guard !didFinish else { return }
                    didFinish = true
                    continuation.resume(with: result)
                }
            }

            guard registerPendingSend(finish) else {
                finish(.failure(CancellationError()))
                return
            }

            clientConn.send(content: data, isComplete: isComplete, completion: .contentProcessed { [weak self] err in
                self?.clearPendingSend()
                if let err {
                    finish(.failure(err))
                } else {
                    finish(.success(()))
                }
            })
        }
    }

    private func receiveUpstreamHeaders(from upstream: NWConnection) {
        upstream.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self, !self.checkClosed() else { return }
            if let data, !data.isEmpty {
                self.upstreamHeaderBuffer.append(data)
            }

            if let range = self.upstreamHeaderBuffer.range(of: Data("\r\n\r\n".utf8)) {
                let rawHeaderData = self.upstreamHeaderBuffer.subdata(in: 0..<range.lowerBound)
                let initialBody = self.upstreamHeaderBuffer.subdata(in: range.upperBound..<self.upstreamHeaderBuffer.count)
                self.upstreamHeaderBuffer.removeAll(keepingCapacity: false)
                self.forwardUpstreamResponse(
                    rawHeaderData: rawHeaderData,
                    initialBody: initialBody,
                    upstreamEnded: isComplete,
                    upstream: upstream
                )
                return
            }

            if self.upstreamHeaderBuffer.count > 65_536 {
                self.sendSimpleError(status: 502)
                return
            }
            if isComplete || error != nil {
                self.sendSimpleError(status: 502)
                return
            }
            self.receiveUpstreamHeaders(from: upstream)
        }
    }

    private func forwardUpstreamResponse(
        rawHeaderData: Data,
        initialBody: Data,
        upstreamEnded: Bool,
        upstream: NWConnection
    ) {
        guard let headerString = String(data: rawHeaderData, encoding: .utf8) else {
            sendSimpleError(status: 502)
            return
        }
        let rawLines = headerString.components(separatedBy: "\r\n")
        guard let statusLine = rawLines.first else {
            sendSimpleError(status: 502)
            return
        }
        let statusParts = statusLine.split(separator: " ", maxSplits: 2)
        let statusCode = statusParts.count >= 2 ? (Int(statusParts[1]) ?? 200) : 200

        var headers: [String: String] = [:]
        for line in rawLines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
            headers[key] = val
        }

        let ext = targetInfo?.extensionHint ?? "mp4"
        let fallbackMime = CastNetworkUtils.mimeType(for: "video.\(ext)")
        let upstreamType = headers["content-type"] ?? ""
        let resolvedType: String
        if upstreamType.isEmpty || upstreamType.lowercased().contains("octet-stream") {
            resolvedType = fallbackMime
        } else {
            resolvedType = upstreamType
        }

        var outLines = [
            "HTTP/1.1 \(statusCode) \(CastNetworkUtils.asciiHTTPReason(for: statusCode))",
            "Content-Type: \(resolvedType)",
            "Accept-Ranges: bytes",
            "transferMode.dlna.org: Streaming",
            "contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000",
        ]

        if let location = headers["location"] {
            outLines.append("Location: \(location)")
        }
        if let contentRange = headers["content-range"] {
            outLines.append("Content-Range: \(contentRange)")
        }
        if let transferEncoding = headers["transfer-encoding"] {
            outLines.append("Transfer-Encoding: \(transferEncoding)")
        } else if let contentLength = headers["content-length"] {
            outLines.append("Content-Length: \(contentLength)")
        } else if statusCode == 200, let fileSize = targetInfo?.fileSize, fileSize > 0 {
            outLines.append("Content-Length: \(fileSize)")
        }

        outLines.append("Connection: close")
        outLines.append("")
        outLines.append("")

        let outHeaderData = Data(outLines.joined(separator: "\r\n").utf8)

        if requestMethod == "HEAD" {
            clientConn.send(content: outHeaderData, isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.cancel()
            })
            return
        }

        var firstPacket = outHeaderData
        if !initialBody.isEmpty {
            firstPacket.append(initialBody)
            onBytesSent(Int64(initialBody.count))
        }

        let finishImmediately = upstreamEnded
        clientConn.send(content: firstPacket, isComplete: finishImmediately, completion: .contentProcessed { [weak self] error in
            guard let self, !self.checkClosed() else { return }
            if error != nil || finishImmediately {
                self.cancel()
            } else {
                self.pumpUpstreamBody(from: upstream)
            }
        })
    }

    private func pumpUpstreamBody(from upstream: NWConnection) {
        upstream.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self, !self.checkClosed() else { return }
            if let data, !data.isEmpty {
                self.onBytesSent(Int64(data.count))
                self.clientConn.send(content: data, isComplete: isComplete, completion: .contentProcessed { [weak self] sendErr in
                    guard let self, !self.checkClosed() else { return }
                    if sendErr != nil || isComplete {
                        self.cancel()
                    } else {
                        self.pumpUpstreamBody(from: upstream)
                    }
                })
                return
            }

            if isComplete || error != nil {
                self.clientConn.send(content: nil, isComplete: true, completion: .contentProcessed { [weak self] _ in
                    self?.cancel()
                })
            } else {
                self.pumpUpstreamBody(from: upstream)
            }
        }
    }

    private func sendSimpleError(status: Int) {
        let reason = CastNetworkUtils.asciiHTTPReason(for: status)
        let body = "\(status) \(reason)\r\n"
        let header =
            "HTTP/1.1 \(status) \(reason)\r\n" +
            "Content-Type: text/plain; charset=utf-8\r\n" +
            "Content-Length: \(body.utf8.count)\r\n" +
            "Connection: close\r\n\r\n\(body)"
        clientConn.send(content: Data(header.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }
}

// MARK: - DLNA Device & XML Parser

struct DLNADevice: Identifiable, Hashable, Codable {
    let id: String
    let friendlyName: String
    let modelName: String
    let manufacturer: String
    let host: String
    let locationURL: URL
    let avTransportControlURL: URL
    let renderingControlURL: URL?

    var subtitle: String {
        let parts = [manufacturer, modelName, host].filter { !$0.isEmpty }
        return parts.joined(separator: " · ")
    }
}

private final class UPnPDescriptionParser: NSObject, XMLParserDelegate {
    private var currentPath: [String] = []
    private var textBuffer = ""

    private var udn = ""
    private var friendlyName = ""
    private var modelName = ""
    private var manufacturer = ""

    private struct ServiceEntry {
        var serviceType = ""
        var controlURL = ""
    }

    private var inService = false
    private var currentService = ServiceEntry()
    private var services: [ServiceEntry] = []

    func parse(data: Data, locationURL: URL) -> DLNADevice? {
        let parser = XMLParser(data: data)
        parser.delegate = self
        guard parser.parse() else { return nil }

        guard let avService = services.first(where: {
            $0.serviceType.localizedCaseInsensitiveContains("AVTransport")
        }),
              let avURL = Self.resolve(controlPath: avService.controlURL, relativeTo: locationURL) else {
            return nil
        }

        let rcURL = services.first(where: {
            $0.serviceType.localizedCaseInsensitiveContains("RenderingControl")
        }).flatMap { Self.resolve(controlPath: $0.controlURL, relativeTo: locationURL) }

        let host = locationURL.host ?? ""
        let id = udn.isEmpty ? locationURL.absoluteString : udn
        let name = friendlyName.isEmpty ? (host.isEmpty ? "DLNA 电视" : "电视 (\(host))") : friendlyName

        return DLNADevice(
            id: id,
            friendlyName: name,
            modelName: modelName,
            manufacturer: manufacturer,
            host: host,
            locationURL: locationURL,
            avTransportControlURL: avURL,
            renderingControlURL: rcURL
        )
    }

    private static func resolve(controlPath: String, relativeTo base: URL) -> URL? {
        let trimmed = controlPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        currentPath.append(local)
        textBuffer = ""
        if local == "service" {
            inService = true
            currentService = ServiceEntry()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let local = elementName.components(separatedBy: ":").last ?? elementName
        let value = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if inService {
            if local == "serviceType" {
                currentService.serviceType = value
            } else if local == "controlURL" {
                currentService.controlURL = value
            } else if local == "service" {
                services.append(currentService)
                inService = false
            }
        } else if currentPath.contains("device") {
            switch local {
            case "UDN":
                if udn.isEmpty { udn = value }
            case "friendlyName":
                if friendlyName.isEmpty { friendlyName = value }
            case "modelName":
                if modelName.isEmpty { modelName = value }
            case "manufacturer":
                if manufacturer.isEmpty { manufacturer = value }
            default:
                break
            }
        }

        if !currentPath.isEmpty {
            currentPath.removeLast()
        }
        textBuffer = ""
    }
}

// MARK: - DLNA Discovery Engine (Zero-Entitlement: Bonjour + Unicast SSDP Sweep)

@MainActor
final class DLNADiscoveryEngine: ObservableObject {
    @Published private(set) var devices: [DLNADevice] = []
    @Published private(set) var isScanning = false
    @Published var lastStatus: String?

    private let recentKey = "openlist.cast.recent_dlna_v1"
    private let lanSession = CastNetworkUtils.makeDirectLANSession(requestTimeout: 4, resourceTimeout: 10)
    private var activeBrowsers: [NWBrowser] = []
    private var scanTask: Task<Void, Never>?

    init() {
        loadRecentDevices()
    }

    private func loadRecentDevices() {
        guard let data = UserDefaults.standard.data(forKey: recentKey),
              let saved = try? JSONDecoder().decode([DLNADevice].self, from: data) else {
            return
        }
        devices = saved
    }

    private func saveRecentDevices(_ list: [DLNADevice]) {
        guard let data = try? JSONEncoder().encode(Array(list.prefix(8))) else { return }
        UserDefaults.standard.set(data, forKey: recentKey)
    }

    func startScan() {
        scanTask?.cancel()
        stopBrowsers()
        isScanning = true
        lastStatus = "正在扫描局域网电视（DLNA / AirPlay）…"

        scanTask = Task {
            guard let wifiIP = CastNetworkUtils.activeWiFiIPv4Address() else {
                await MainActor.run {
                    self.isScanning = false
                    self.lastStatus = "未连接 Wi-Fi，无法扫描局域网设备。"
                }
                return
            }

            let bonjourTask = Task { await self.collectBonjourHosts(timeout: 1.5) }
            let recentHosts = self.devices.map(\.host).filter { !$0.isEmpty }
            let bonjourHosts = await bonjourTask.value

            let ssdpLocations = await Task.detached(priority: .userInitiated) {
                Self.runSSDPSweep(wifiIP: wifiIP, priorityHosts: bonjourHosts + recentHosts)
            }.value

            var candidateHosts = Set<String>()
            for h in bonjourHosts + recentHosts where !h.isEmpty {
                candidateHosts.insert(h)
            }
            for loc in ssdpLocations {
                if let host = loc.host, !host.isEmpty {
                    candidateHosts.insert(host)
                }
            }

            var candidateURLs: [URL] = []
            for host in candidateHosts {
                if let tvReceiverURL = URL(string: "http://\(host):5249/description.xml") {
                    candidateURLs.append(tvReceiverURL)
                }
            }
            for loc in ssdpLocations {
                if !candidateURLs.contains(loc) {
                    candidateURLs.append(loc)
                }
            }

            var resolved: [DLNADevice] = []
            await withTaskGroup(of: DLNADevice?.self) { group in
                for loc in candidateURLs {
                    group.addTask {
                        await self.fetchAndParseDescription(locationURL: loc)
                    }
                }
                for await maybeDev in group {
                    guard let dev = maybeDev else { continue }
                    if !resolved.contains(where: { $0.id == dev.id || $0.avTransportControlURL == dev.avTransportControlURL }) {
                        resolved.append(dev)
                    }
                }
            }

            resolved.sort { lhs, rhs in
                let lhsOpenList = (lhs.manufacturer == "OpenList" || lhs.friendlyName.contains("OpenList"))
                let rhsOpenList = (rhs.manufacturer == "OpenList" || rhs.friendlyName.contains("OpenList"))
                if lhsOpenList != rhsOpenList {
                    return lhsOpenList && !rhsOpenList
                }
                return lhs.friendlyName < rhs.friendlyName
            }

            if Task.isCancelled { return }
            self.isScanning = false
            if !resolved.isEmpty {
                self.devices = resolved
                self.saveRecentDevices(resolved)
                self.lastStatus = "已发现 \(resolved.count) 台支持 DLNA 投屏的电视设备"
            } else {
                self.lastStatus = "暂未扫描到 DLNA 设备，可尝试下方的 AirPlay 或手动输入电视 IP。"
            }
        }
    }

    func stopScan() {
        scanTask?.cancel()
        scanTask = nil
        stopBrowsers()
        isScanning = false
    }

    func probeManual(input: String) async throws -> DLNADevice {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw OpenListError("请输入电视的局域网 IP 或 DLNA 描述 XML 地址。")
        }

        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            if let device = await fetchAndParseDescription(locationURL: url) {
                addOrUpdateDevice(device)
                return device
            }
            throw OpenListError("无法从该地址解析 DLNA AVTransport 服务。")
        }

        let hostPart = trimmed.split(separator: ":").first.map(String.init) ?? trimmed
        if let openListURL = URL(string: "http://\(hostPart):5249/description.xml"),
           let directDev = await fetchAndParseDescription(locationURL: openListURL) {
            addOrUpdateDevice(directDev)
            return directDev
        }

        let locations = await Task.detached(priority: .userInitiated) {
            Self.runSSDPSweep(wifiIP: CastNetworkUtils.activeWiFiIPv4Address() ?? "0.0.0.0", singleHost: hostPart)
        }.value

        for loc in locations {
            if let dev = await fetchAndParseDescription(locationURL: loc) {
                addOrUpdateDevice(dev)
                return dev
            }
        }
        throw OpenListError("未能在 \(hostPart) 探测到 DLNA 服务，请确认电视端已开启投屏接收或与手机处于同一 Wi-Fi。")
    }

    private func addOrUpdateDevice(_ device: DLNADevice) {
        var next = devices.filter { $0.id != device.id && $0.avTransportControlURL != device.avTransportControlURL }
        next.insert(device, at: 0)
        devices = next
        saveRecentDevices(next)
        lastStatus = "已添加 \(device.friendlyName)"
    }

    private func stopBrowsers() {
        for browser in activeBrowsers {
            browser.cancel()
        }
        activeBrowsers.removeAll()
    }

    private func collectBonjourHosts(timeout: TimeInterval) async -> [String] {
        let collector = BonjourHostCollector()
        let types = ["_openlist-cast._tcp", "_airplay._tcp", "_raop._tcp"]
        var browsers: [NWBrowser] = []

        for serviceType in types {
            let params = NWParameters()
            params.includePeerToPeer = false
            let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: params)
            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    collector.resolve(endpoint: result.endpoint)
                }
            }
            browser.start(queue: .global(qos: .userInitiated))
            browsers.append(browser)
        }
        activeBrowsers = browsers

        try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
        stopBrowsers()
        return collector.snapshotAndStop()
    }

    private func fetchAndParseDescription(locationURL: URL) async -> DLNADevice? {
        do {
            var request = URLRequest(url: locationURL, timeoutInterval: 4)
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let (data, response) = try await lanSession.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return UPnPDescriptionParser().parse(data: data, locationURL: locationURL)
        } catch {
            return nil
        }
    }

    private nonisolated static func runSSDPSweep(
        wifiIP: String,
        priorityHosts: [String] = [],
        singleHost: String? = nil
    ) -> [URL] {
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { Darwin.close(fd) }

        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

        var rcvTimeout = timeval(tv_sec: 0, tv_usec: 250_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &rcvTimeout, socklen_t(MemoryLayout<timeval>.size))

        var bindAddr = sockaddr_in()
        bindAddr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        bindAddr.sin_family = sa_family_t(AF_INET)
        bindAddr.sin_port = 0
        if inet_pton(AF_INET, wifiIP, &bindAddr.sin_addr) != 1 {
            bindAddr.sin_addr.s_addr = INADDR_ANY.bigEndian
        }
        let bindRes = withUnsafePointer(to: &bindAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if bindRes != 0 {
            return []
        }

        let targets: [String]
        if let singleHost, !singleHost.isEmpty {
            targets = [singleHost]
        } else {
            var list: [String] = []
            var seenHost = Set<String>()
            for host in priorityHosts where !host.isEmpty && host != wifiIP {
                if seenHost.insert(host).inserted {
                    list.append(host)
                }
            }
            let octets = wifiIP.split(separator: ".")
            if octets.count == 4 {
                let prefix = "\(octets[0]).\(octets[1]).\(octets[2])"
                for last in 1...254 {
                    let host = "\(prefix).\(last)"
                    if host != wifiIP && seenHost.insert(host).inserted {
                        list.append(host)
                    }
                }
            }
            list.append("239.255.255.250")
            targets = list
        }

        let searchTargets = [
            "urn:schemas-upnp-org:service:AVTransport:1",
            "urn:schemas-upnp-org:device:MediaRenderer:1",
        ]

        for st in searchTargets {
            let payload =
                "M-SEARCH * HTTP/1.1\r\n" +
                "HOST: 239.255.255.250:1900\r\n" +
                "MAN: \"ssdp:discover\"\r\n" +
                "MX: 2\r\n" +
                "ST: \(st)\r\n\r\n"
            let bytes = Array(payload.utf8)

            for host in targets {
                var dst = sockaddr_in()
                dst.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                dst.sin_family = sa_family_t(AF_INET)
                dst.sin_port = UInt16(1900).bigEndian
                guard inet_pton(AF_INET, host, &dst.sin_addr) == 1 else { continue }
                _ = bytes.withUnsafeBytes { buf in
                    withUnsafePointer(to: &dst) {
                        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            Darwin.sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }
        }

        var foundLocations: [URL] = []
        var seenStrings = Set<String>()
        let deadline = Date().addingTimeInterval(singleHost != nil ? 1.8 : 2.3)
        var recvBuffer = [UInt8](repeating: 0, count: 4096)

        while Date() < deadline {
            var sender = sockaddr_in()
            var senderLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let count = withUnsafeMutablePointer(to: &sender) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.recvfrom(fd, &recvBuffer, recvBuffer.count, 0, $0, &senderLen)
                }
            }
            if count <= 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    continue
                }
                break
            }
            let text = String(decoding: recvBuffer[0..<count], as: UTF8.self)
            for line in text.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.lowercased().hasPrefix("location:") {
                    let rawURL = trimmed.dropFirst("location:".count).trimmingCharacters(in: .whitespaces)
                    if seenStrings.insert(rawURL).inserted, let url = URL(string: rawURL) {
                        foundLocations.append(url)
                    }
                }
            }
            if singleHost != nil && !foundLocations.isEmpty {
                break
            }
        }

        return foundLocations
    }
}

private final class BonjourHostCollector {
    private let lock = NSLock()
    private var connections: [NWConnection] = []
    private var hosts = Set<String>()

    func resolve(endpoint: NWEndpoint) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        lock.lock()
        connections.append(conn)
        lock.unlock()

        conn.stateUpdateHandler = { [weak self, weak conn] state in
            guard let self, let conn else { return }
            if case .ready = state {
                if let remote = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(host, _) = remote {
                    let raw = "\(host)"
                    let cleaned = raw.split(separator: "%").first.map(String.init) ?? raw
                    if !cleaned.contains(":"), !cleaned.hasPrefix("127.") {
                        self.lock.lock()
                        self.hosts.insert(cleaned)
                        self.lock.unlock()
                    }
                }
                conn.cancel()
            } else if case .failed = state {
                conn.cancel()
            }
        }
        conn.start(queue: .global(qos: .utility))
    }

    func snapshotAndStop() -> [String] {
        lock.lock()
        let active = connections
        connections.removeAll()
        let result = Array(hosts)
        lock.unlock()
        for c in active {
            c.cancel()
        }
        return result
    }
}

// MARK: - DLNA SOAP Controller

struct RemoteTrackOption: Identifiable, Hashable, Decodable {
    let index: Int
    let label: String
    let selected: Bool
    var id: Int { index }
}

private struct RemoteTracksPayload: Decodable {
    let subtitles: [RemoteTrackOption]
    let audio: [RemoteTrackOption]
}

@MainActor
final class DLNACastController: ObservableObject {
    @Published private(set) var activeDevice: DLNADevice?
    @Published private(set) var isConnecting = false
    @Published private(set) var transportState = "STOPPED"
    @Published private(set) var isPaused = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var volume: Int = 50
    @Published var isMuted: Bool = false
    @Published private(set) var remoteSubtitles: [RemoteTrackOption] = []
    @Published private(set) var remoteAudioTracks: [RemoteTrackOption] = []
    @Published var errorMessage: String?

    var supportsRemoteTrackControl: Bool {
        guard let dev = activeDevice else { return false }
        return dev.manufacturer == "OpenList" || dev.avTransportControlURL.port == 5249
    }

    var statusDisplayText: String {
        switch transportState.uppercased() {
        case "PLAYING": return "电视端播放中"
        case "PAUSED_PLAYBACK": return "已暂停"
        case "TRANSITIONING": return "电视缓冲中…"
        case "STOPPED": return "已停止"
        default: return transportState
        }
    }

    private let lanSession = CastNetworkUtils.makeDirectLANSession(requestTimeout: 6, resourceTimeout: 15)
    private var pollTask: Task<Void, Never>?
    private var currentVideoPath: String = ""
    private var lastCloudPushAt: Date = .distantPast
    private var pendingResumeTime: Double?

    func startCasting(
        item: PlaybackItem,
        relayURL: URL,
        to device: DLNADevice,
        startAt: Double,
        fileSize: Int64 = 0,
        subtitleURL: URL? = nil,
        subtitleExt: String? = nil,
        subtitles: [LANMediaCastRelay.RelayedSubtitlePayload] = []
    ) async throws {
        pollTask?.cancel()
        isConnecting = true
        errorMessage = nil
        pendingResumeTime = nil
        remoteSubtitles = []
        remoteAudioTracks = []
        currentVideoPath = item.videoPath
        defer { isConnecting = false }

        _ = try? await sendAVTransportSOAP(
            to: device.avTransportControlURL,
            action: "Stop",
            bodyInner: "<InstanceID>0</InstanceID>"
        )

        let mime = CastNetworkUtils.mimeType(for: item.title)
        let escapedURI = CastNetworkUtils.xmlEscape(relayURL.absoluteString)
        let escapedTitle = CastNetworkUtils.xmlEscape(item.title)
        let effectiveSize = fileSize > 0 ? fileSize : item.fileSize
        let sizeAttr = effectiveSize > 0 ? " size=\"\(effectiveSize)\"" : ""
        var subtitleTag = ""
        let effectiveFirstURL = subtitles.first?.url ?? subtitleURL
        let effectiveFirstExt = subtitles.first?.ext ?? subtitleExt
        if let firstSub = effectiveFirstURL {
            let escapedSub = CastNetworkUtils.xmlEscape(firstSub.absoluteString)
            let extAttr = (effectiveFirstExt ?? "srt").lowercased()
            subtitleTag += "<sec:CaptionInfoEx sec:type=\"\(extAttr)\">\(escapedSub)</sec:CaptionInfoEx><openlist:subtitleURL>\(escapedSub)</openlist:subtitleURL>"
        }
        if !subtitles.isEmpty {
            let jsonArr: [[String: String]] = subtitles.map {
                [
                    "url": $0.url.absoluteString,
                    "label": $0.label,
                    "lang": $0.lang,
                    "mime": $0.mime,
                ]
            }
            if let data = try? JSONSerialization.data(withJSONObject: jsonArr),
               let jsonText = String(data: data, encoding: .utf8) {
                subtitleTag += "<openlist:subtitles>\(CastNetworkUtils.xmlEscape(jsonText))</openlist:subtitles>"
            }
        }
        let didl = """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:dlna="urn:schemas-dlna-org:metadata-1-0/" xmlns:sec="http://www.sec.co.kr/" xmlns:openlist="urn:openlist:cast:1"><item id="0" parentID="-1" restricted="1"><dc:title>\(escapedTitle)</dc:title><upnp:class>object.item.videoItem.movie</upnp:class><res\(sizeAttr) protocolInfo="http-get:*:\(mime):DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000">\(escapedURI)</res>\(subtitleTag)</item></DIDL-Lite>
        """
        let escapedMeta = CastNetworkUtils.xmlEscape(didl)

        _ = try await sendAVTransportSOAP(
            to: device.avTransportControlURL,
            action: "SetAVTransportURI",
            bodyInner: """
            <InstanceID>0</InstanceID>
            <CurrentURI>\(escapedURI)</CurrentURI>
            <CurrentURIMetaData>\(escapedMeta)</CurrentURIMetaData>
            """
        )

        _ = try await sendAVTransportSOAP(
            to: device.avTransportControlURL,
            action: "Play",
            bodyInner: "<InstanceID>0</InstanceID><Speed>1</Speed>"
        )

        activeDevice = device
        transportState = "TRANSITIONING"
        isPaused = false

        if startAt >= 5 {
            pendingResumeTime = startAt
        }

        if let rcURL = device.renderingControlURL,
           let volXML = try? await sendSOAP(
            to: rcURL,
            serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "GetVolume",
            bodyInner: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
           ),
           let parsedVol = Int(Self.extractXMLTag("CurrentVolume", from: volXML) ?? "") {
            volume = max(0, min(100, parsedVol))
        }

        if let rcURL = device.renderingControlURL,
           let muteXML = try? await sendSOAP(
            to: rcURL,
            serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "GetMute",
            bodyInner: "<InstanceID>0</InstanceID><Channel>Master</Channel>"
           ),
           let rawMute = Self.extractXMLTag("CurrentMute", from: muteXML) {
            let normalized = rawMute.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            isMuted = (normalized == "1" || normalized == "true")
        }

        startPolling()
    }

    func togglePlayPause() async {
        guard let device = activeDevice else { return }
        do {
            if isPaused {
                _ = try await sendAVTransportSOAP(
                    to: device.avTransportControlURL,
                    action: "Play",
                    bodyInner: "<InstanceID>0</InstanceID><Speed>1</Speed>"
                )
                isPaused = false
                transportState = "PLAYING"
            } else {
                _ = try await sendAVTransportSOAP(
                    to: device.avTransportControlURL,
                    action: "Pause",
                    bodyInner: "<InstanceID>0</InstanceID>"
                )
                isPaused = true
                transportState = "PAUSED_PLAYBACK"
            }
        } catch {
            errorMessage = "控制失败：\(error.localizedDescription)"
        }
    }

    func seek(to seconds: Double) async {
        guard let device = activeDevice else { return }
        pendingResumeTime = nil
        let clamped = max(0, seconds)
        let target = CastNetworkUtils.formatHMS(clamped)
        do {
            _ = try await sendAVTransportSOAP(
                to: device.avTransportControlURL,
                action: "Seek",
                bodyInner: """
                <InstanceID>0</InstanceID>
                <Unit>REL_TIME</Unit>
                <Target>\(target)</Target>
                """
            )
            currentTime = clamped
            recordProgress(pushImmediately: false)
        } catch {
            errorMessage = "跳转进度失败：\(error.localizedDescription)"
        }
    }

    func setVolume(_ percent: Int) async {
        guard let rcURL = activeDevice?.renderingControlURL else { return }
        let clamped = max(0, min(100, percent))
        volume = clamped
        do {
            _ = try await sendSOAP(
                to: rcURL,
                serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
                action: "SetVolume",
                bodyInner: """
                <InstanceID>0</InstanceID>
                <Channel>Master</Channel>
                <DesiredVolume>\(clamped)</DesiredVolume>
                """
            )
        } catch {
            // Non-fatal if TV ignores RenderingControl volume
        }
    }

    func seekRelative(_ delta: Double) async {
        let upper = max(duration, currentTime + delta)
        let target = max(0, min(upper, currentTime + delta))
        await seek(to: target)
    }

    func stepVolume(by delta: Int) async {
        await setVolume(volume + delta)
    }

    func toggleMute() async {
        guard let rcURL = activeDevice?.renderingControlURL else { return }
        let next = !isMuted
        isMuted = next
        do {
            _ = try await sendSOAP(
                to: rcURL,
                serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
                action: "SetMute",
                bodyInner: """
                <InstanceID>0</InstanceID>
                <Channel>Master</Channel>
                <DesiredMute>\(next ? 1 : 0)</DesiredMute>
                """
            )
        } catch {
            // Non-fatal if TV ignores RenderingControl mute
        }
    }

    func refreshNow() async {
        await refreshPositionAndState()
    }

    func refreshRemoteTracks() async {
        guard supportsRemoteTrackControl,
              let dev = activeDevice,
              let tracksURL = URL(string: "/tracks", relativeTo: dev.locationURL)?.absoluteURL else {
            return
        }
        do {
            var req = URLRequest(url: tracksURL, timeoutInterval: 4)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            let (data, response) = try await lanSession.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let payload = try JSONDecoder().decode(RemoteTracksPayload.self, from: data)
            remoteSubtitles = payload.subtitles
            remoteAudioTracks = payload.audio
        } catch {
            // Non-fatal while TV player is still initializing tracks
        }
    }

    func selectRemoteTrack(type: String, index: Int) async {
        guard supportsRemoteTrackControl,
              let dev = activeDevice,
              let selectURL = URL(string: "/tracks/select", relativeTo: dev.locationURL)?.absoluteURL else {
            return
        }
        do {
            var req = URLRequest(url: selectURL, timeoutInterval: 4)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["type": type, "index": index])
            _ = try await lanSession.data(for: req)
            try? await Task.sleep(nanoseconds: 250_000_000)
            await refreshRemoteTracks()
        } catch {
            errorMessage = "切换轨道失败：\(error.localizedDescription)"
        }
    }

    func stop() async {
        pollTask?.cancel()
        pollTask = nil
        pendingResumeTime = nil
        remoteSubtitles = []
        remoteAudioTracks = []
        recordProgress(pushImmediately: true)
        if let device = activeDevice {
            _ = try? await sendAVTransportSOAP(
                to: device.avTransportControlURL,
                action: "Stop",
                bodyInner: "<InstanceID>0</InstanceID>"
            )
        }
        activeDevice = nil
        transportState = "STOPPED"
        isPaused = false
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { break }
                await refreshPositionAndState()
            }
        }
    }

    private func refreshPositionAndState() async {
        guard let device = activeDevice else { return }
        if let posXML = try? await sendAVTransportSOAP(
            to: device.avTransportControlURL,
            action: "GetPositionInfo",
            bodyInner: "<InstanceID>0</InstanceID>"
        ) {
            if let relStr = Self.extractXMLTag("RelTime", from: posXML) {
                let parsed = CastNetworkUtils.parseHMS(relStr)
                if parsed > 0 || transportState == "PLAYING" {
                    currentTime = parsed
                }
            }
            if let durStr = Self.extractXMLTag("TrackDuration", from: posXML) {
                let parsedDur = CastNetworkUtils.parseHMS(durStr)
                if parsedDur > 0 {
                    duration = parsedDur
                }
            }
        }

        if let infoXML = try? await sendAVTransportSOAP(
            to: device.avTransportControlURL,
            action: "GetTransportInfo",
            bodyInner: "<InstanceID>0</InstanceID>"
        ), let state = Self.extractXMLTag("CurrentTransportState", from: infoXML) {
            transportState = state
            isPaused = (state == "PAUSED_PLAYBACK" || state == "STOPPED")

            if let resumeAt = pendingResumeTime,
               state.uppercased() == "PLAYING",
               duration > 0 {
                pendingResumeTime = nil
                await seek(to: resumeAt)
            }
        }

        if supportsRemoteTrackControl {
            await refreshRemoteTracks()
        }

        recordProgress(pushImmediately: false)
    }

    private func recordProgress(pushImmediately: Bool) {
        guard !currentVideoPath.isEmpty, duration > 30 else { return }
        let now = Date()
        let shouldPush = pushImmediately || now.timeIntervalSince(lastCloudPushAt) >= 15
        if shouldPush {
            lastCloudPushAt = now
        }
        CloudSyncManager.shared.recordPlaybackProgress(
            path: currentVideoPath,
            position: currentTime,
            duration: duration,
            pushImmediately: shouldPush
        )
    }

    private func sendAVTransportSOAP(to url: URL, action: String, bodyInner: String) async throws -> String {
        try await sendSOAP(
            to: url,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: action,
            bodyInner: bodyInner
        )
    }

    private func sendSOAP(
        to url: URL,
        serviceType: String,
        action: String,
        bodyInner: String
    ) async throws -> String {
        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action) xmlns:u="\(serviceType)">
              \(bodyInner)
            </u:\(action)>
          </s:Body>
        </s:Envelope>
        """
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.httpMethod = "POST"
        request.httpBody = Data(envelope.utf8)
        request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        request.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPACTION")

        let (data, response) = try await lanSession.data(for: request)
        let text = String(data: data, encoding: .utf8) ?? ""
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let errDesc = Self.extractXMLTag("errorDescription", from: text) ?? "HTTP \(http.statusCode)"
            throw OpenListError(errDesc)
        }
        return text
    }

    private static func extractXMLTag(_ tag: String, from xml: String) -> String? {
        let pattern = "<(?:[a-zA-Z0-9_]+:)?\(tag)[^>]*>(.*?)</(?:[a-zA-Z0-9_]+:)?\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml)),
              let range = Range(match.range(at: 1), in: xml) else {
            return nil
        }
        return String(xml[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - AirPlay Controller (AVPlayer + AVRoutePickerView)

struct AirPlayRoutePickerView: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = .systemBlue

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

@MainActor
final class AirPlayCastController: ObservableObject {
    @Published private(set) var isActive = false
    @Published private(set) var isPaused = false
    @Published private(set) var isExternalPlaybackActive = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var playbackRate: Float = 1.0
    @Published var errorMessage: String?

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var externalObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?
    private var currentVideoPath: String = ""
    private var lastCloudPushAt: Date = .distantPast

    func start(item: PlaybackItem, relayURL: URL, startAt: Double) {
        stop()
        errorMessage = nil
        currentVideoPath = item.videoPath

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: [])
            try session.setActive(true)
        } catch {
            // Best-effort audio session activation
        }

        let playerItem = AVPlayerItem(url: relayURL)
        let avPlayer = AVPlayer(playerItem: playerItem)
        avPlayer.allowsExternalPlayback = true
        avPlayer.usesExternalPlaybackWhileExternalScreenIsActive = true
        self.player = avPlayer
        self.isActive = true

        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    let dur = item.duration.seconds
                    if dur.isFinite && dur > 0 {
                        self.duration = dur
                    }
                    if startAt >= 3 {
                        let cm = CMTime(seconds: startAt, preferredTimescale: 600)
                        await avPlayer.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
                    }
                    avPlayer.rate = self.playbackRate
                case .failed:
                    self.errorMessage = item.error?.localizedDescription ?? "AirPlay 播放器加载失败（若为 MKV 封装格式，建议使用上方 DLNA 投屏）。"
                default:
                    break
                }
            }
        }

        externalObservation = avPlayer.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isExternalPlaybackActive = player.isExternalPlaybackActive
            }
        }

        rateObservation = avPlayer.observe(\.rate, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isPaused = (player.rate == 0)
            }
        }

        let interval = CMTime(seconds: 1.0, preferredTimescale: 600)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] cmTime in
            Task { @MainActor in
                guard let self else { return }
                let sec = cmTime.seconds
                if sec.isFinite && sec >= 0 {
                    self.currentTime = sec
                }
                if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite && dur > 0 {
                    self.duration = dur
                }
                self.recordProgress(pushImmediately: false)
            }
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.rate == 0 {
            player.rate = playbackRate
        } else {
            player.pause()
        }
    }

    func setRate(_ rate: Float) {
        playbackRate = rate
        if let player, player.rate != 0 {
            player.rate = rate
        }
    }

    func seekRelative(_ delta: Double) {
        let upper = max(duration, currentTime + delta)
        let target = max(0, min(upper, currentTime + delta))
        seek(to: target)
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = max(0, seconds)
        let cm = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cm, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    func stop() {
        recordProgress(pushImmediately: true)
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        statusObservation?.invalidate()
        statusObservation = nil
        externalObservation?.invalidate()
        externalObservation = nil
        rateObservation?.invalidate()
        rateObservation = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        isActive = false
        isExternalPlaybackActive = false
        isPaused = false
    }

    private func recordProgress(pushImmediately: Bool) {
        guard !currentVideoPath.isEmpty, duration > 30 else { return }
        let now = Date()
        let shouldPush = pushImmediately || now.timeIntervalSince(lastCloudPushAt) >= 15
        if shouldPush {
            lastCloudPushAt = now
        }
        CloudSyncManager.shared.recordPlaybackProgress(
            path: currentVideoPath,
            position: currentTime,
            duration: duration,
            pushImmediately: shouldPush
        )
    }
}

// MARK: - Unified Cast Control Sheet & Dedicated Remote Control Page

struct CastControlSheet: View {
    let item: PlaybackItem
    let initialTime: Double
    let onDismiss: (_ latestCastTime: Double?) -> Void

    @StateObject private var discovery = DLNADiscoveryEngine()
    @StateObject private var dlna = DLNACastController()
    @StateObject private var airplay = AirPlayCastController()
    @StateObject private var telemetry = RelayTelemetry()

    @State private var relay = LANMediaCastRelay()
    @State private var relayURL: URL?
    @State private var subtitleRelayURL: URL?
    @State private var relayError: String?
    @State private var manualHostInput = ""
    @State private var showManualInput = false
    @State private var isProbingManual = false
    @State private var copiedLink = false
    @State private var showDeviceSwitcher = false
    @State private var lastCastDeviceForRetry: DLNADevice?

    private var fileExt: String {
        ((item.videoPath as NSString).pathExtension).lowercased()
    }

    private var isMKVOrNonNativeContainer: Bool {
        ["mkv", "avi", "flv", "rmvb", "wmv", "iso"].contains(fileExt)
    }

    private var isCastingActive: Bool {
        dlna.activeDevice != nil || airplay.isActive
    }

    private var activeCastTime: Double? {
        if dlna.activeDevice != nil { return dlna.currentTime }
        if airplay.isActive { return airplay.currentTime }
        return nil
    }

    var body: some View {
        Group {
            if isCastingActive {
                CastRemoteControlView(
                    item: item,
                    relayURL: relayURL,
                    hasSyncedSubtitle: subtitleRelayURL != nil,
                    dlna: dlna,
                    airplay: airplay,
                    telemetry: telemetry,
                    showDeviceSwitcher: $showDeviceSwitcher,
                    onRetry: {
                        Task { await retryCasting() }
                    },
                    onSwitchToLocal: {
                        let latestTime = activeCastTime
                        Task {
                            await stopAllCasting()
                            onDismiss(latestTime)
                        }
                    },
                    onEndCast: {
                        Task {
                            await stopAllCasting()
                            onDismiss(nil)
                        }
                    }
                )
                .preferredColorScheme(.dark)
                .transition(.opacity)
            } else {
                devicePickerNavigation
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isCastingActive)
        .interactiveDismissDisabled(isCastingActive)
        .sheet(isPresented: $showDeviceSwitcher) {
            NavigationStack {
                List {
                    dlnaDevicesSection
                    airplaySection
                    directLinkSection
                }
                .navigationTitle("切换投屏设备")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("完成") {
                            showDeviceSwitcher = false
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if discovery.isScanning {
                            ProgressView()
                        } else {
                            Button {
                                discovery.startScan()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                        }
                    }
                }
            }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            Task {
                await prepareRelay()
                discovery.startScan()
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            discovery.stopScan()
            telemetry.stopSampling()
            if dlna.activeDevice != nil || airplay.isActive {
                airplay.stop()
                Task { await dlna.stop() }
            }
            relay.stop()
        }
    }

    private var devicePickerNavigation: some View {
        NavigationStack {
            List {
                mediaHeaderSection
                dlnaDevicesSection
                airplaySection
                directLinkSection
            }
            .navigationTitle("电视投屏")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        Task {
                            await stopAllCasting()
                            onDismiss(nil)
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if discovery.isScanning {
                        ProgressView()
                    } else {
                        Button {
                            discovery.startScan()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
            }
        }
    }

    private var mediaHeaderSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(2)

                HStack(spacing: 10) {
                    if !fileExt.isEmpty {
                        Text(fileExt.uppercased())
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(Color.accentColor)
                    }
                    if item.fileSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if initialTime >= 3 {
                        Text("起点 \(CastNetworkUtils.formatTime(initialTime))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let relayURL {
                    Label("局域网中继就绪：\(relayURL.host ?? "Wi-Fi"):\(relayURL.port ?? 0)", systemImage: "wifi")
                        .font(.caption)
                        .foregroundStyle(.green)
                } else if let relayError {
                    Label(relayError, systemImage: "wifi.exclamationmark")
                        .font(.caption)
                        .foregroundStyle(.red)
                } else {
                    Label("正在启动局域网流媒体中继…", systemImage: "network")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let dlnaErr = dlna.errorMessage {
                    Text(dlnaErr)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var dlnaDevicesSection: some View {
        Section {
            if let status = discovery.lastStatus {
                Text(status)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if discovery.devices.isEmpty && !discovery.isScanning {
                Text("未自动发现 DLNA 设备。请确保电视与 iPhone 在同一 Wi-Fi，或尝试手动输入电视 IP。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(discovery.devices) { device in
                Button {
                    Task {
                        await castToDLNA(device)
                        if dlna.activeDevice != nil {
                            showDeviceSwitcher = false
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "tv")
                            .font(.title3)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(device.friendlyName)
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)
                            if !device.subtitle.isEmpty {
                                Text(device.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Spacer()
                        if dlna.isConnecting && dlna.activeDevice?.id == device.id {
                            ProgressView()
                        } else if dlna.activeDevice?.id == device.id {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        } else {
                            Text("投屏")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.accentColor.opacity(0.14), in: Capsule())
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .disabled(relayURL == nil || dlna.isConnecting)
            }

            DisclosureGroup("手动输入电视 IP 或 DLNA 地址", isExpanded: $showManualInput) {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("例如：192.168.1.57 或 XML 地址", text: $manualHostInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .textFieldStyle(.roundedBorder)

                    Button {
                        Task { await probeManualHost() }
                    } label: {
                        HStack {
                            if isProbingManual {
                                ProgressView()
                            }
                            Text(isProbingManual ? "正在探测…" : "探测并投屏到此设备")
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isProbingManual || manualHostInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("DLNA / 智能电视投屏（推荐原画 / MKV）")
        }
    }

    private var airplaySection: some View {
        Section {
            HStack(spacing: 12) {
                Button {
                    Task {
                        await startAirPlayCast()
                        if airplay.isActive {
                            showDeviceSwitcher = false
                        }
                    }
                } label: {
                    Label(
                        airplay.isActive ? "重新加载 AirPlay 流" : "启动 AirPlay 隔空投屏",
                        systemImage: "airplayvideo"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .disabled(relayURL == nil)

                AirPlayRoutePickerView(tintColor: .systemBlue, activeTintColor: .systemGreen)
                    .frame(width: 34, height: 34)
            }

            if isMKVOrNonNativeContainer {
                Text("提示：当前视频为 .\(fileExt.uppercased()) 封装，Apple 原生 AirPlay 对 MKV 支持有限；若无法出画面，请使用上方「DLNA 智能电视投屏」或 Apple TV 上的 OpenList TV。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text("点击「启动 AirPlay 隔空投屏」后，将进入专属投屏遥控器界面并可选择 Apple TV 或 AirPlay 电视。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("AirPlay 隔空投屏（MP4 / MOV / M4V 原生支持）")
        }
    }

    private var directLinkSection: some View {
        Section {
            if let relayURL {
                Text(relayURL.absoluteString)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(2)

                Button {
                    UIPasteboard.general.string = relayURL.absoluteString
                    copiedLink = true
                } label: {
                    Label(copiedLink ? "已复制局域网播放链接" : "复制局域网播放直链", systemImage: copiedLink ? "checkmark" : "doc.on.doc")
                }
            }
            Text("投屏期间本地流媒体中继正在通过手机转发网盘原画流，请保持 OpenList 留在前台并防止锁屏。")
                .font(.caption)
                .foregroundStyle(.secondary)
        } header: {
            Text("局域网原画直链（供电视第三方播放器使用）")
        }
    }

    private func prepareRelay() async {
        do {
            relayURL = try await relay.start(for: item, telemetry: telemetry)
            subtitleRelayURL = relay.subtitleRelayURL
            relayError = nil
        } catch {
            relayError = error.localizedDescription
        }
    }

    private func castToDLNA(_ device: DLNADevice) async {
        if relayURL == nil {
            await prepareRelay()
        }
        guard let url = relayURL else { return }
        if airplay.isActive {
            airplay.stop()
        }
        let startAt = activeCastTime ?? initialTime
        let effectiveSize = telemetry.resolvedFileSize > 0 ? telemetry.resolvedFileSize : item.fileSize
        lastCastDeviceForRetry = device
        do {
            try await dlna.startCasting(
                item: item,
                relayURL: url,
                to: device,
                startAt: startAt,
                fileSize: effectiveSize,
                subtitleURL: subtitleRelayURL,
                subtitleExt: relay.subtitleExt,
                subtitles: relay.relayedSubtitles
            )
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            dlna.errorMessage = "投屏失败：\(error.localizedDescription)"
        }
    }

    private func startAirPlayCast() async {
        if relayURL == nil {
            await prepareRelay()
        }
        guard let url = relayURL else { return }
        let startAt = dlna.activeDevice != nil ? dlna.currentTime : initialTime
        if dlna.activeDevice != nil {
            await dlna.stop()
        }
        airplay.start(item: item, relayURL: url, startAt: startAt)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    private func retryCasting() async {
        if let device = dlna.activeDevice ?? lastCastDeviceForRetry {
            await castToDLNA(device)
        } else if airplay.isActive {
            await startAirPlayCast()
        }
    }

    private func probeManualHost() async {
        isProbingManual = true
        defer { isProbingManual = false }
        do {
            let device = try await discovery.probeManual(input: manualHostInput)
            showManualInput = false
            await castToDLNA(device)
            if dlna.activeDevice != nil {
                showDeviceSwitcher = false
            }
        } catch {
            dlna.errorMessage = error.localizedDescription
        }
    }

    private func stopAllCasting() async {
        telemetry.stopSampling()
        airplay.stop()
        await dlna.stop()
        relay.stop()
    }
}

// MARK: - Apple TV-Inspired Dedicated Cast Remote Control Page

private enum RemotePadDragAxis {
    case horizontalSeek
    case verticalVolume
}

struct CastRemoteControlView: View {
    let item: PlaybackItem
    let relayURL: URL?
    let hasSyncedSubtitle: Bool
    @ObservedObject var dlna: DLNACastController
    @ObservedObject var airplay: AirPlayCastController
    @ObservedObject var telemetry: RelayTelemetry
    @Binding var showDeviceSwitcher: Bool
    let onRetry: () -> Void
    let onSwitchToLocal: () -> Void
    let onEndCast: () -> Void

    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var pulseActive = false
    @State private var isBusyEnding = false

    // Touchpad interaction state
    @State private var padDragAxis: RemotePadDragAxis?
    @State private var padStartTime: Double = 0
    @State private var padStartVolume: Double = 50
    @State private var padHUDText: String?
    @State private var padHUDIcon: String?
    @State private var padClearTask: Task<Void, Never>?

    private let airplayRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var isDLNA: Bool { dlna.activeDevice != nil }

    private var supportsDLNAVolume: Bool {
        dlna.activeDevice?.renderingControlURL != nil
    }

    private var currentTime: Double {
        isDLNA ? dlna.currentTime : airplay.currentTime
    }

    private var duration: Double {
        isDLNA ? dlna.duration : airplay.duration
    }

    private var isPaused: Bool {
        isDLNA ? dlna.isPaused : airplay.isPaused
    }

    private var activeError: String? {
        isDLNA ? dlna.errorMessage : airplay.errorMessage
    }

    private var resolvedMetadata: MediaMetadata? {
        let nsPath = item.videoPath as NSString
        let parent = nsPath.deletingLastPathComponent
        let grandParent = (parent as NSString).deletingLastPathComponent
        for path in [item.videoPath, parent, grandParent] where !path.isEmpty && path != "/" {
            if let meta = MediaMetadataStore.shared.metadata(for: path), meta.matched {
                return meta
            }
        }
        return nil
    }

    private var displayTitle: String {
        if let meta = resolvedMetadata, let title = meta.title, !title.isEmpty {
            return title
        }
        return item.title
    }

    private var deviceDisplayName: String {
        if let dev = dlna.activeDevice {
            return dev.friendlyName
        }
        return airplay.isExternalPlaybackActive ? "AirPlay 电视" : "AirPlay 设备"
    }

    private var statusDotColor: Color {
        if isDLNA {
            if dlna.isConnecting || dlna.transportState.uppercased() == "TRANSITIONING" {
                return .yellow
            }
            return isPaused ? .orange : .green
        }
        return airplay.isExternalPlaybackActive ? (isPaused ? .orange : .green) : .yellow
    }

    private var statusPillText: String {
        let stateLabel: String
        if isDLNA {
            stateLabel = dlna.statusDisplayText
        } else if airplay.isExternalPlaybackActive {
            stateLabel = isPaused ? "已暂停" : "隔空播放中"
        } else {
            stateLabel = "等待连接电视"
        }

        if let speed = telemetry.formattedSpeed {
            let subTag = hasSyncedSubtitle ? " · 字幕同步" : ""
            return "\(isDLNA ? "DLNA" : "AirPlay") · \(stateLabel) · \(speed)\(subTag)"
        }
        if telemetry.activeConnections > 0 && !isPaused {
            return "\(isDLNA ? "DLNA" : "AirPlay") · \(stateLabel) · 缓冲传输中…"
        }
        let subTag = (isDLNA && hasSyncedSubtitle) ? " · 含外挂字幕" : ""
        return "\(isDLNA ? "DLNA" : "AirPlay") · \(stateLabel)\(subTag)"
    }

    private var effectiveFileSize: Int64 {
        telemetry.resolvedFileSize > 0 ? telemetry.resolvedFileSize : item.fileSize
    }

    private var showRemuxBufferingAdvisory: Bool {
        isDLNA && effectiveFileSize >= 25_000_000_000 && dlna.transportState.uppercased() == "TRANSITIONING"
    }

    var body: some View {
        ZStack {
            hardwareBackground

            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    topBar
                    nowPlayingStrip
                    slimTimeline

                    if let err = activeError {
                        errorBanner(err)
                    } else if showRemuxBufferingAdvisory {
                        remuxAdvisoryBanner
                    }

                    touchpadCard
                    buttonCluster
                    footerBar
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: 460)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
            if dlna.supportsRemoteTrackControl {
                Task { await dlna.refreshRemoteTracks() }
            }
        }
        .onDisappear {
            padClearTask?.cancel()
        }
    }

    // MARK: - Background

    private var hardwareBackground: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                Color(red: 0.055, green: 0.058, blue: 0.072)

                if let imagePath = resolvedMetadata?.backdrop_path ?? resolvedMetadata?.poster_path {
                    CachedRemoteImage(relativePath: imagePath, contentMode: .fill) {
                        Color.clear
                    }
                    .frame(width: geo.size.width, height: min(geo.size.height * 0.42, 320))
                    .blur(radius: 44)
                    .opacity(0.24)
                    .clipped()
                    .mask(
                        LinearGradient(
                            colors: [.white, .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Apple TV Style Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Button {
                triggerLightHaptic()
                showDeviceSwitcher = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                        .scaleEffect(pulseActive && !isPaused ? 1.2 : 0.9)
                    Text(deviceDisplayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(white: 0.16), in: Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
            }

            Spacer()

            Button {
                guard !isBusyEnding else { return }
                isBusyEnding = true
                triggerLightHaptic()
                onSwitchToLocal()
            } label: {
                Image(systemName: "iphone.and.arrow.forward")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 38, height: 38)
                    .background(Color(white: 0.16), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
            }
            .disabled(isBusyEnding)

            Button {
                guard !isBusyEnding else { return }
                isBusyEnding = true
                triggerLightHaptic()
                onEndCast()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.36))
                    .frame(width: 38, height: 38)
                    .background(Color(white: 0.16), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
            }
            .disabled(isBusyEnding)
        }
    }

    // MARK: - Compact Now Playing Strip

    private var nowPlayingStrip: some View {
        HStack(spacing: 12) {
            CachedRemoteImage(relativePath: resolvedMetadata?.poster_path, contentMode: .fill) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color(white: 0.14))
                    Image(systemName: "film.fill")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .frame(width: 36, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Text(statusPillText)
                    .font(.caption)
                    .foregroundStyle(telemetry.formattedSpeed != nil ? .white.opacity(0.72) : statusDotColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isDLNA {
                Button {
                    triggerLightHaptic()
                    Task { await dlna.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.75))
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.08), in: Circle())
                }
            } else {
                AirPlayRoutePickerView(tintColor: .white, activeTintColor: .systemGreen)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.1), in: Circle())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(white: 0.11).opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.07), lineWidth: 1)
        )
    }

    // MARK: - Slim Timeline

    private var slimTimeline: some View {
        let shownTime = isScrubbing ? scrubTime : currentTime
        let total = max(duration, 1)
        let remaining = max(0, duration - shownTime)

        return VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { min(shownTime, total) },
                    set: { scrubTime = $0 }
                ),
                in: 0...total,
                onEditingChanged: { editing in
                    isScrubbing = editing
                    if !editing {
                        triggerLightHaptic()
                        seekAbsolute(scrubTime)
                    }
                }
            )
            .tint(.white)

            HStack {
                Text(CastNetworkUtils.formatTime(shownTime))
                Spacer()
                if duration > 0 {
                    Text("-\(CastNetworkUtils.formatTime(remaining))")
                        .foregroundStyle(.white.opacity(0.55))
                    Spacer()
                }
                Text(CastNetworkUtils.formatTime(duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.yellow)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("重推") {
                triggerLightHaptic()
                onRetry()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.red.opacity(0.45), lineWidth: 1)
        )
    }

    private var remuxAdvisoryBanner: some View {
        let sizeText = ByteCountFormatter.string(fromByteCount: effectiveFileSize, countStyle: .file)
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                .font(.caption)
                .foregroundStyle(.orange)
                .padding(.top, 2)
            Text("当前片源为超大体积原盘（\(sizeText)），Wi-Fi 经手机中继双跳可能受路由器或电视解码性能限制；若持续缓冲建议改选 1080p/普通 4K 版本，或直接在 Apple TV 版 OpenList TV 播放。")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.84))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.orange.opacity(0.36), lineWidth: 1)
        )
    }

    // MARK: - Apple TV Style Interactive Clickpad / Touchpad

    private var touchpadCard: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        RadialGradient(
                            colors: [Color(white: 0.21), Color(white: 0.135)],
                            center: .center,
                            startRadius: 10,
                            endRadius: 210
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.55), radius: 16, y: 8)

                // Subtle directional chevrons matching Apple TV Remote clickpad
                VStack {
                    Image(systemName: supportsDLNAVolume ? "speaker.plus" : "chevron.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(supportsDLNAVolume ? 0.28 : 0.14))
                        .padding(.top, 12)
                    Spacer()
                    Image(systemName: supportsDLNAVolume ? "speaker.minus" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(supportsDLNAVolume ? 0.28 : 0.14))
                        .padding(.bottom, 26)
                }

                HStack {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.26))
                        .padding(.leading, 14)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.26))
                        .padding(.trailing, 14)
                }

                // Center tactile ring / live HUD
                if let hudText = padHUDText {
                    VStack(spacing: 8) {
                        if let hudIcon = padHUDIcon {
                            Image(systemName: hudIcon)
                                .font(.system(size: 28, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        Text(hudText)
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                } else {
                    Circle()
                        .fill(Color.white.opacity(0.045))
                        .frame(width: 72, height: 72)
                        .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
                        .overlay(
                            Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.68))
                        )
                }

                VStack {
                    Spacer()
                    Text(supportsDLNAVolume ? "轻点播放/暂停 · 左右滑快进退 · 上下滑动调音量" : "轻点播放/暂停 · 左右滑动快进退")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.36))
                        .padding(.bottom, 10)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .gesture(
                SpatialTapGesture()
                    .onEnded { value in
                        let width = max(geo.size.width, 1)
                        let ratio = value.location.x / width
                        if ratio < 0.26 {
                            triggerLightHaptic()
                            seekBy(-15)
                            flashPadHUD(icon: "gobackward.15", text: "-15 秒")
                        } else if ratio > 0.74 {
                            triggerLightHaptic()
                            seekBy(15)
                            flashPadHUD(icon: "goforward.15", text: "+15 秒")
                        } else {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            togglePlayPause()
                            flashPadHUD(
                                icon: isPaused ? "play.fill" : "pause.fill",
                                text: isPaused ? "继续播放" : "已暂停"
                            )
                        }
                    }
            )
            .gesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        handleTouchpadDragChanged(value, size: geo.size)
                    }
                    .onEnded { value in
                        handleTouchpadDragEnded(value, size: geo.size)
                    }
            )
        }
        .frame(minHeight: 205, maxHeight: 235)
    }

    // MARK: - Iconic Apple TV 3-Column Button Cluster

    private var buttonCluster: some View {
        HStack(spacing: 24) {
            // Left column: -15s & +90s Skip Intro
            VStack(spacing: 14) {
                remoteCircleButton(
                    icon: "gobackward.15",
                    caption: "-15s"
                ) {
                    seekBy(-15)
                    flashPadHUD(icon: "gobackward.15", text: "-15 秒")
                }

                remoteCircleButton(
                    icon: "forward.end.fill",
                    caption: "跳片头"
                ) {
                    seekBy(90)
                    flashPadHUD(icon: "forward.end.fill", text: "+90 秒")
                }
            }

            // Center column: Hero Play/Pause & Mute / Playback Rate
            VStack(spacing: 14) {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    togglePlayPause()
                } label: {
                    Image(systemName: isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 26, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 64, height: 64)
                        .background(Color.white.opacity(0.94), in: Circle())
                        .shadow(color: .white.opacity(0.18), radius: 12, y: 4)
                }

                if supportsDLNAVolume {
                    remoteCircleButton(
                        icon: dlna.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        tint: dlna.isMuted ? .orange : .white,
                        caption: dlna.isMuted ? "已静音" : "静音"
                    ) {
                        Task { await dlna.toggleMute() }
                    }
                } else if !isDLNA {
                    Menu {
                        ForEach(airplayRates, id: \.self) { rate in
                            Button {
                                triggerLightHaptic()
                                airplay.setRate(rate)
                            } label: {
                                HStack {
                                    Text(String(format: "%.2g×", rate))
                                    if abs(airplay.playbackRate - rate) < 0.01 {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Text(String(format: "%.2g×", airplay.playbackRate))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                            Text("倍速")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .frame(width: 60, height: 60)
                        .background(Color(white: 0.16), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
                    }
                } else {
                    remoteCircleButton(
                        icon: "tv.and.mediabox",
                        caption: "换设备"
                    ) {
                        showDeviceSwitcher = true
                    }
                }
            }

            // Right column: Apple TV style tall Volume Rocker (for DLNA) or +15s & Restart
            if supportsDLNAVolume {
                volumeRocker
            } else {
                VStack(spacing: 14) {
                    remoteCircleButton(
                        icon: "goforward.15",
                        caption: "+15s"
                    ) {
                        seekBy(15)
                        flashPadHUD(icon: "goforward.15", text: "+15 秒")
                    }

                    remoteCircleButton(
                        icon: "arrow.counterclockwise",
                        caption: "重播"
                    ) {
                        seekAbsolute(0)
                        flashPadHUD(icon: "arrow.counterclockwise", text: "从头播放")
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var volumeRocker: some View {
        VStack(spacing: 0) {
            Button {
                triggerLightHaptic()
                Task { await dlna.stepVolume(by: 5) }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 52)
                    .contentShape(Rectangle())
            }

            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 36, height: 1)

            Text("\(dlna.volume)%")
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.62))
                .frame(height: 28)

            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 36, height: 1)

            Button {
                triggerLightHaptic()
                Task { await dlna.stepVolume(by: -5) }
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 60, height: 52)
                    .contentShape(Rectangle())
            }
        }
        .frame(width: 60, height: 134)
        .background(Color(white: 0.16), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func remoteCircleButton(
        icon: String,
        tint: Color = .white,
        caption: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            triggerLightHaptic()
            action()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tint)
                if let caption {
                    Text(caption)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .frame(width: 60, height: 60)
            .background(Color(white: 0.16), in: Circle())
            .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
    }

    // MARK: - Footer Bar

    private var footerBar: some View {
        VStack(spacing: 10) {
            if dlna.supportsRemoteTrackControl {
                HStack(spacing: 10) {
                    Menu {
                        Button {
                            triggerLightHaptic()
                            Task { await dlna.selectRemoteTrack(type: "text", index: -1) }
                        } label: {
                            HStack {
                                Text("关闭字幕")
                                if !dlna.remoteSubtitles.contains(where: \.selected) {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        ForEach(dlna.remoteSubtitles) { track in
                            Button {
                                triggerLightHaptic()
                                Task { await dlna.selectRemoteTrack(type: "text", index: track.index) }
                            } label: {
                                HStack {
                                    Text(track.label)
                                    if track.selected {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        Label(
                            dlna.remoteSubtitles.first(where: \.selected)?.label ?? "字幕",
                            systemImage: "captions.bubble"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(Color(white: 0.16), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
                    }

                    if !dlna.remoteAudioTracks.isEmpty {
                        Menu {
                            ForEach(dlna.remoteAudioTracks) { track in
                                Button {
                                    triggerLightHaptic()
                                    Task { await dlna.selectRemoteTrack(type: "audio", index: track.index) }
                                } label: {
                                    HStack {
                                        Text(track.label)
                                        if track.selected {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(
                                dlna.remoteAudioTracks.first(where: \.selected)?.label ?? "音轨",
                                systemImage: "waveform"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color(white: 0.16), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                if supportsDLNAVolume {
                    Button {
                        triggerLightHaptic()
                        seekAbsolute(0)
                        flashPadHUD(icon: "arrow.counterclockwise", text: "从头播放")
                    } label: {
                        Label("从头播放", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(Color(white: 0.14), in: Capsule())
                    }
                }

                Button {
                    guard !isBusyEnding else { return }
                    isBusyEnding = true
                    triggerLightHaptic()
                    onSwitchToLocal()
                } label: {
                    Label("切回手机继续看", systemImage: "iphone.and.arrow.forward")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Color(white: 0.18), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
                }
                .disabled(isBusyEnding)
            }

            Text("屏幕常亮防休眠已开启 · 请保持 OpenList 在前台以高速直传")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.42))
                .multilineTextAlignment(.center)
        }
    }

    // MARK: - Touchpad Gesture Handling

    private func handleTouchpadDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if padDragAxis == nil {
            let dx = abs(value.translation.width)
            let dy = abs(value.translation.height)
            if dx >= dy {
                padDragAxis = .horizontalSeek
                padStartTime = currentTime
                isScrubbing = true
            } else if supportsDLNAVolume {
                padDragAxis = .verticalVolume
                padStartVolume = Double(dlna.volume)
            } else {
                padDragAxis = .horizontalSeek
                padStartTime = currentTime
                isScrubbing = true
            }
        }

        switch padDragAxis {
        case .horizontalSeek:
            let span = max(size.width, 200)
            let delta = (Double(value.translation.width) / Double(span)) * 180.0
            let upper = max(duration, padStartTime + max(delta, 0))
            let target = max(0, min(upper, padStartTime + delta))
            scrubTime = target
            let signedDelta = Int((target - padStartTime).rounded())
            let signPrefix = signedDelta >= 0 ? "+" : ""
            padHUDIcon = signedDelta >= 0 ? "goforward" : "gobackward"
            padHUDText = "\(CastNetworkUtils.formatTime(target)) (\(signPrefix)\(signedDelta)s)"
        case .verticalVolume:
            let span = max(size.height, 160)
            let delta = (Double(-value.translation.height) / Double(span)) * 60.0
            let nextVol = Int(max(0, min(100, (padStartVolume + delta).rounded())))
            dlna.volume = nextVol
            padHUDIcon = nextVol == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill"
            padHUDText = "音量 \(nextVol)%"
        case .none:
            break
        }
    }

    private func handleTouchpadDragEnded(_ value: DragGesture.Value, size: CGSize) {
        switch padDragAxis {
        case .horizontalSeek:
            triggerLightHaptic()
            seekAbsolute(scrubTime)
            isScrubbing = false
        case .verticalVolume:
            triggerLightHaptic()
            Task { await dlna.setVolume(dlna.volume) }
        case .none:
            break
        }
        padDragAxis = nil
        schedulePadHUDClear(delayNs: 850_000_000)
    }

    private func flashPadHUD(icon: String, text: String) {
        withAnimation(.easeOut(duration: 0.12)) {
            padHUDIcon = icon
            padHUDText = text
        }
        schedulePadHUDClear(delayNs: 850_000_000)
    }

    private func schedulePadHUDClear(delayNs: UInt64) {
        padClearTask?.cancel()
        padClearTask = Task {
            try? await Task.sleep(nanoseconds: delayNs)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeOut(duration: 0.2)) {
                    padHUDText = nil
                    padHUDIcon = nil
                }
            }
        }
    }

    // MARK: - Transport Actions

    private func togglePlayPause() {
        if isDLNA {
            Task { await dlna.togglePlayPause() }
        } else {
            airplay.togglePlayPause()
        }
    }

    private func seekAbsolute(_ seconds: Double) {
        if isDLNA {
            Task { await dlna.seek(to: seconds) }
        } else {
            airplay.seek(to: seconds)
        }
    }

    private func seekBy(_ delta: Double) {
        if isDLNA {
            Task { await dlna.seekRelative(delta) }
        } else {
            airplay.seekRelative(delta)
        }
    }

    private func triggerLightHaptic() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
