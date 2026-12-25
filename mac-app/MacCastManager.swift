import AVFoundation
import AVKit
import AppKit
import CoreFoundation
import Darwin
import Foundation
import Network
import SwiftUI

// MARK: - Full-Encoding Subtitle Normalizer

enum MacSubtitleNormalizer {
    static func normalize(data: Data, fileExtension: String) -> Data {
        guard !data.isEmpty else { return data }
        var decoded = decodeToString(data)
        if decoded.hasPrefix("\u{FEFF}") {
            decoded.removeFirst()
        }
        decoded = decoded
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        if fileExtension.lowercased() == "srt" {
            decoded = repairSRTTimestamps(decoded)
        }
        return Data(decoded.utf8)
    }

    private static func decodeToString(_ data: Data) -> String {
        let bytes = [UInt8](data)

        // 1. Explicit BOM detection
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

        // 2. Heuristic UTF-16 without BOM (frequent NUL bytes on odd/even offsets)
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

        // 3. Strict UTF-8 check
        if let utf8 = String(data: data, encoding: .utf8), !utf8.contains("\u{FFFD}") {
            return utf8
        }

        // 4. Suggested legacy encodings via NSString (GB18030 / Big5 / Shift-JIS / EUC-KR / CP1252)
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
        let detectedRaw = NSString.stringEncoding(
            for: data,
            encodingOptions: [
                .suggestedEncodingsKey: suggested,
                .allowLossyKey: false,
            ],
            convertedString: &converted,
            usedLossyConversion: &lossy
        )
        if detectedRaw != 0, let str = converted as String? {
            return str
        }

        for nsNum in suggested {
            let enc = String.Encoding(rawValue: nsNum.uintValue)
            if let str = String(data: data, encoding: enc) {
                return str
            }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func repairSRTTimestamps(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"(\d{2}:\d{2}:\d{2})\.(\d{3})"#, options: []) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1,$2")
    }
}

// MARK: - Network Utilities & Telemetry

enum MacCastNetworkUtils {
    static func localLANIPv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }

        var fallback: String?
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                  let sa = current.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                let name = String(cString: current.pointee.ifa_name)
                if name == "en0" || name == "en1" {
                    return ip
                }
                if fallback == nil, !ip.hasPrefix("169.254.") {
                    fallback = ip
                }
            }
        }
        return fallback
    }

    static func lanSubnetPrefix(from ip: String) -> String? {
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return nil }
        return "\(parts[0]).\(parts[1]).\(parts[2])."
    }

    static func xmlEscape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func xmlTagValue(in xml: String, tag: String) -> String? {
        let pattern = "<(?:[a-zA-Z0-9_]+:)?\(tag)[^>]*>(.*?)</(?:[a-zA-Z0-9_]+:)?\(tag)>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        guard let match = regex.firstMatch(in: xml, options: [], range: range),
              match.numberOfRanges >= 2,
              let inner = Range(match.range(at: 1), in: xml) else {
            return nil
        }
        return String(xml[inner])
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }

    static func formatHMS(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    static func parseHMS(_ raw: String) -> Double {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ":").map(String.init)
        guard parts.count == 3 else { return 0 }
        let h = Double(parts[0]) ?? 0
        let m = Double(parts[1]) ?? 0
        let secToken = parts[2].split(separator: ".").first.map(String.init) ?? "0"
        let s = Double(secToken) ?? 0
        return max(0, h * 3600 + m * 60 + s)
    }

    static func resolveAbsoluteURL(base: URL, pathOrURL: String) -> URL? {
        if let direct = URL(string: pathOrURL), direct.scheme != nil {
            return direct
        }
        return URL(string: pathOrURL, relativeTo: base)?.absoluteURL
    }
}

struct MacRelayTelemetry: Equatable {
    var totalBytesServed: Int64 = 0
    var activeConnections: Int = 0
    var cacheHits: Int = 0
    var cacheMisses: Int = 0
    var bytesPerSecond: Double = 0
}

private final class MacRelayCounters {
    private let lock = NSLock()
    private var totalBytes: Int64 = 0
    private var active: Int = 0
    private var hits: Int = 0
    private var misses: Int = 0
    private var windowBytes: Int64 = 0
    private var windowStart: Date = Date()
    private var lastSpeed: Double = 0

    func connectionOpened() {
        lock.withLock { active += 1 }
    }

    func connectionClosed() {
        lock.withLock { active = max(0, active - 1) }
    }

    func recordServed(bytes: Int) {
        lock.withLock {
            totalBytes += Int64(bytes)
            windowBytes += Int64(bytes)
            let elapsed = Date().timeIntervalSince(windowStart)
            if elapsed >= 1.0 {
                lastSpeed = Double(windowBytes) / elapsed
                windowBytes = 0
                windowStart = Date()
            }
        }
    }

    func recordHit() { lock.withLock { hits += 1 } }
    func recordMiss() { lock.withLock { misses += 1 } }

    func snapshot() -> MacRelayTelemetry {
        lock.withLock {
            let elapsed = Date().timeIntervalSince(windowStart)
            let speed = elapsed >= 0.4 && windowBytes > 0 ? Double(windowBytes) / elapsed : lastSpeed
            return MacRelayTelemetry(
                totalBytesServed: totalBytes,
                activeConnections: active,
                cacheHits: hits,
                cacheMisses: misses,
                bytesPerSecond: speed
            )
        }
    }

    func reset() {
        lock.withLock {
            totalBytes = 0
            active = 0
            hits = 0
            misses = 0
            windowBytes = 0
            windowStart = Date()
            lastSpeed = 0
        }
    }
}

// MARK: - LRU Chunk Cache (Sync State + Async Upstream Fetch)

private final class MacResumeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var resumed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if resumed { return false }
        resumed = true
        return true
    }
}

private final class MacRelayChunkStore: @unchecked Sendable {
    let chunkSize: Int64
    private let maxCachedChunks: Int
    private let lock = NSLock()
    private var chunks: [Int64: Data] = [:]
    private var lruOrder: [Int64] = []
    private var inflight: [Int64: Task<Data, Error>] = [:]
    private var closed = false

    init(chunkSize: Int64 = 4 * 1024 * 1024, maxCachedChunks: Int = 10) {
        self.chunkSize = chunkSize
        self.maxCachedChunks = maxCachedChunks
    }

    func reset() {
        let tasksToCancel: [Task<Data, Error>] = lock.withLock {
            closed = true
            let tasks = Array(inflight.values)
            inflight.removeAll()
            chunks.removeAll()
            lruOrder.removeAll()
            return tasks
        }
        tasksToCancel.forEach { $0.cancel() }
    }

    func reopen() {
        lock.withLock { closed = false }
    }

    func cachedChunk(index: Int64) -> Data? {
        lock.withLock {
            guard let data = chunks[index] else { return nil }
            if let pos = lruOrder.firstIndex(of: index) {
                lruOrder.remove(at: pos)
            }
            lruOrder.append(index)
            return data
        }
    }

    func storeChunk(index: Int64, data: Data) {
        lock.withLock {
            guard !closed else { return }
            chunks[index] = data
            if let pos = lruOrder.firstIndex(of: index) {
                lruOrder.remove(at: pos)
            }
            lruOrder.append(index)
            while lruOrder.count > maxCachedChunks {
                let oldest = lruOrder.removeFirst()
                chunks.removeValue(forKey: oldest)
            }
        }
    }

    func taskForChunk(index: Int64, makeTask: () -> Task<Data, Error>) -> Task<Data, Error>? {
        lock.withLock {
            guard !closed else { return nil }
            if let existing = inflight[index] {
                return existing
            }
            let created = makeTask()
            inflight[index] = created
            return created
        }
    }

    func clearInflight(index: Int64) {
        _ = lock.withLock {
            inflight.removeValue(forKey: index)
        }
    }

    func isClosedOrCached(index: Int64) -> Bool {
        lock.withLock {
            closed || chunks[index] != nil || inflight[index] != nil
        }
    }
}

private final class MacRelayChunkCache: @unchecked Sendable {
    private let store: MacRelayChunkStore
    private let upstreamURL: URL
    private let totalSize: Int64
    private let session: URLSession
    private let counters: MacRelayCounters
    private let prefetchAheadCount: Int

    init(
        upstreamURL: URL,
        totalSize: Int64,
        session: URLSession,
        counters: MacRelayCounters,
        chunkSize: Int64 = 4 * 1024 * 1024,
        maxCachedChunks: Int = 10,
        prefetchAheadCount: Int = 4
    ) {
        self.store = MacRelayChunkStore(chunkSize: chunkSize, maxCachedChunks: maxCachedChunks)
        self.upstreamURL = upstreamURL
        self.totalSize = totalSize
        self.session = session
        self.counters = counters
        self.prefetchAheadCount = prefetchAheadCount
    }

    func stop() {
        store.reset()
    }

    func prewarmInitialRegions() {
        store.reopen()
        guard totalSize > 0 else { return }
        let totalChunks = (totalSize + store.chunkSize - 1) / store.chunkSize
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            _ = try? await self.chunk(index: 0)
            if totalChunks > 1 {
                _ = try? await self.chunk(index: totalChunks - 1)
            }
        }
    }

    func readSlice(offset: Int64, maxLength: Int) async throws -> Data {
        guard totalSize <= 0 || offset < totalSize else { return Data() }
        let chunkSize = store.chunkSize
        let chunkIdx = offset / chunkSize
        let offsetInChunk = Int(offset % chunkSize)
        let data = try await chunk(index: chunkIdx)
        schedulePrefetch(after: chunkIdx)
        guard offsetInChunk < data.count else { return Data() }
        let end = min(data.count, offsetInChunk + maxLength)
        return data.subdata(in: offsetInChunk..<end)
    }

    private func schedulePrefetch(after index: Int64) {
        guard totalSize > 0, prefetchAheadCount > 0 else { return }
        let totalChunks = (totalSize + store.chunkSize - 1) / store.chunkSize
        for delta in 1...prefetchAheadCount {
            let nextIdx = index + Int64(delta)
            guard nextIdx < totalChunks else { break }
            if store.isClosedOrCached(index: nextIdx) { continue }
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = try? await self.chunk(index: nextIdx)
            }
        }
    }

    private func chunk(index: Int64) async throws -> Data {
        if let cached = store.cachedChunk(index: index) {
            counters.recordHit()
            return cached
        }
        counters.recordMiss()

        let start = index * store.chunkSize
        let end = totalSize > 0 ? min(totalSize - 1, start + store.chunkSize - 1) : (start + store.chunkSize - 1)
        let upstream = upstreamURL
        let sess = session
        let task = store.taskForChunk(index: index) {
            Task.detached(priority: .userInitiated) {
                let backoffsNs: [UInt64] = [0, 200_000_000, 500_000_000]
                var lastError: Error = URLError(.unknown)
                for delayNs in backoffsNs {
                    if Task.isCancelled { throw CancellationError() }
                    if delayNs > 0 {
                        try? await Task.sleep(nanoseconds: delayNs)
                    }
                    if Task.isCancelled { throw CancellationError() }
                    do {
                        var req = URLRequest(url: upstream, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                        let (data, resp) = try await sess.data(for: req)
                        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                            throw NSError(domain: "MacRelayChunkCache", code: http.statusCode, userInfo: [
                                NSLocalizedDescriptionKey: "上游视频流响应异常 HTTP \(http.statusCode)"
                            ])
                        }
                        if !data.isEmpty {
                            return data
                        }
                        throw URLError(.badServerResponse)
                    } catch {
                        if error is CancellationError { throw error }
                        lastError = error
                    }
                }
                throw lastError
            }
        }
        guard let task else {
            throw CancellationError()
        }
        do {
            let data = try await task.value
            store.storeChunk(index: index, data: data)
            store.clearInflight(index: index)
            return data
        } catch {
            store.clearInflight(index: index)
            throw error
        }
    }
}

// MARK: - Direct TCP Loopback Pipe + Multi-Subtitle HTTP Relay

final class MacLANMediaCastRelay {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.openlist.macos.cast-relay", qos: .userInitiated)
    private let counters = MacRelayCounters()
    private let handlersLock = NSLock()
    private var activeHandlers: [UUID: MacDirectTCPRelayHandler] = [:]

    private(set) var port: UInt16 = 0
    private var token: String = ""
    private var videoExt: String = "mp4"
    private var videoSize: Int64 = 0
    private var chunkCache: MacRelayChunkCache?
    private var subtitlePayloads: [(ext: String, contentType: String, data: Data, track: MacSubtitleTrack)] = []

    struct RelayedSubtitle {
        let url: URL
        let label: String
        let lang: String
        let mime: String
    }

    private lazy var relaySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }()

    func telemetry() -> MacRelayTelemetry {
        counters.snapshot()
    }

    func start(
        item: MacCastItem
    ) async throws -> (videoURL: URL, subtitles: [RelayedSubtitle]) {
        stop()

        guard let lanIP = MacCastNetworkUtils.localLANIPv4() else {
            throw NSError(domain: "MacCastRelay", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "未获取到本机局域网 IPv4 地址，请检查 Wi-Fi/以太网连接。"
            ])
        }

        let newToken = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)
        self.token = String(newToken)
        let ext = (item.title as NSString).pathExtension.lowercased()
        self.videoExt = ext.isEmpty ? "mp4" : ext
        self.videoSize = max(0, item.fileSize)
        self.counters.reset()

        var loadedSubs: [(ext: String, contentType: String, data: Data, track: MacSubtitleTrack)] = []
        for sub in item.subtitles {
            guard let raw = try? Data(contentsOf: sub.localURL), !raw.isEmpty else { continue }
            let normalized = MacSubtitleNormalizer.normalize(data: raw, fileExtension: sub.fileExtension)
            let ctype: String
            switch sub.fileExtension.lowercased() {
            case "vtt": ctype = "text/vtt; charset=utf-8"
            default: ctype = "text/plain; charset=utf-8"
            }
            loadedSubs.append((ext: sub.fileExtension.lowercased(), contentType: ctype, data: normalized, track: sub))
        }
        self.subtitlePayloads = loadedSubs

        let upstream = loopbackUpstreamURL(from: item.videoURL)
        let cache = MacRelayChunkCache(
            upstreamURL: upstream,
            totalSize: self.videoSize,
            session: relaySession,
            counters: counters
        )
        self.chunkCache = cache

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let listener = try NWListener(using: params, on: .any)
        self.listener = listener

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let flag = MacResumeFlag()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = listener.port?.rawValue, flag.claim() {
                        cont.resume(returning: p)
                    }
                case .failed(let err):
                    if flag.claim() {
                        cont.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleIncomingConnection(conn)
            }
            listener.start(queue: self.queue)
        }

        self.port = boundPort
        cache.prewarmInitialRegions()

        let base = "http://\(lanIP):\(boundPort)/cast/\(self.token)"
        let videoURL = URL(string: "\(base)/video.\(self.videoExt)")!
        var relayedSubs: [RelayedSubtitle] = []
        for (idx, payload) in loadedSubs.enumerated() {
            if let subURL = URL(string: "\(base)/sub_\(idx).\(payload.ext)") {
                relayedSubs.append(
                    RelayedSubtitle(
                        url: subURL,
                        label: payload.track.label,
                        lang: payload.track.lang,
                        mime: payload.track.mimeType
                    )
                )
            }
        }
        return (videoURL, relayedSubs)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        let handlers = handlersLock.withLock { () -> [MacDirectTCPRelayHandler] in
            let list = Array(activeHandlers.values)
            activeHandlers.removeAll()
            return list
        }
        handlers.forEach { $0.cancel() }
        chunkCache?.stop()
        chunkCache = nil
        subtitlePayloads.removeAll()
        port = 0
        counters.reset()
    }

    private func loopbackUpstreamURL(from url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.host == "localhost" || comps.host == "127.0.0.1" else {
            return url
        }
        comps.host = "127.0.0.1"
        return comps.url ?? url
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        let handler = MacDirectTCPRelayHandler(
            connection: conn,
            token: token,
            videoExt: videoExt,
            videoSize: videoSize,
            chunkCache: chunkCache,
            subtitlePayloads: subtitlePayloads,
            counters: counters,
            queue: queue,
            onFinished: { [weak self] finishedID in
                guard let self else { return }
                _ = self.handlersLock.withLock {
                    self.activeHandlers.removeValue(forKey: finishedID)
                }
            }
        )
        handlersLock.withLock {
            activeHandlers[handler.id] = handler
        }
        handler.start()
    }
}

private final class MacDirectTCPRelayHandler: @unchecked Sendable {
    let id = UUID()
    private let connection: NWConnection
    private let token: String
    private let videoExt: String
    private let videoSize: Int64
    private let chunkCache: MacRelayChunkCache?
    private let subtitlePayloads: [(ext: String, contentType: String, data: Data, track: MacSubtitleTrack)]
    private let counters: MacRelayCounters
    private let queue: DispatchQueue
    private let pathPrefix: String
    private let onFinished: (UUID) -> Void

    private var headerBuffer = Data()
    private var streamTask: Task<Void, Never>?
    private var finished = false
    private var countedConnection = false

    init(
        connection: NWConnection,
        token: String,
        videoExt: String,
        videoSize: Int64,
        chunkCache: MacRelayChunkCache?,
        subtitlePayloads: [(ext: String, contentType: String, data: Data, track: MacSubtitleTrack)],
        counters: MacRelayCounters,
        queue: DispatchQueue,
        pathPrefix: String? = nil,
        onFinished: @escaping (UUID) -> Void = { _ in }
    ) {
        self.connection = connection
        self.token = token
        self.videoExt = videoExt
        self.videoSize = videoSize
        self.chunkCache = chunkCache
        self.subtitlePayloads = subtitlePayloads
        self.counters = counters
        self.queue = queue
        self.pathPrefix = pathPrefix ?? "/cast/\(token)/"
        self.onFinished = onFinished
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.countedConnection = true
                self.counters.connectionOpened()
                self.readHTTPHeader()
            case .failed, .cancelled:
                self.cleanup()
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    func cancel() {
        queue.async { [self] in
            cleanup()
        }
    }

    private func cleanup() {
        guard !finished else { return }
        finished = true
        streamTask?.cancel()
        streamTask = nil
        if countedConnection {
            countedConnection = false
            counters.connectionClosed()
        }
        connection.cancel()
        onFinished(id)
    }

    private func readHTTPHeader() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let error {
                _ = error
                self.cleanup()
                return
            }
            if let data, !data.isEmpty {
                self.headerBuffer.append(data)
            }
            if let headerEnd = self.headerBuffer.range(of: Data("\r\n\r\n".utf8)) {
                let reqData = self.headerBuffer.subdata(in: 0..<headerEnd.lowerBound)
                self.handleRequest(reqData)
                return
            }
            if self.headerBuffer.count > 65_536 || isComplete {
                self.sendSimpleResponse(code: 400, reason: "Bad Request")
                return
            }
            self.readHTTPHeader()
        }
    }

    private func watchForClientDisconnect() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, isComplete, error in
            guard let self, !self.finished else { return }
            if isComplete || error != nil {
                self.cleanup()
                return
            }
            self.watchForClientDisconnect()
        }
    }

    private func handleRequest(_ reqData: Data) {
        let text = String(decoding: reqData, as: UTF8.self)
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleResponse(code: 400, reason: "Bad Request")
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleResponse(code: 400, reason: "Bad Request")
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let pathOnly = rawTarget.split(separator: "?").first.map(String.init) ?? rawTarget

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }

        if method == "OPTIONS" {
            let hdr = [
                "HTTP/1.1 200 OK",
                "Allow: GET, HEAD, OPTIONS",
                "Accept-Ranges: bytes",
                "Content-Length: 0",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            sendRawAndClose(Data(hdr.utf8))
            return
        }

        guard method == "GET" || method == "HEAD" else {
            sendSimpleResponse(code: 405, reason: "Method Not Allowed")
            return
        }

        let prefix = self.pathPrefix
        guard pathOnly.hasPrefix(prefix) else {
            sendSimpleResponse(code: 404, reason: "Not Found")
            return
        }
        let leaf = String(pathOnly.dropFirst(prefix.count))

        if leaf.hasPrefix("video.") {
            serveVideo(method: method, rangeHeader: headers["range"])
            return
        }
        if leaf.hasPrefix("sub_"), let dot = leaf.firstIndex(of: ".") {
            let idxStr = String(leaf[leaf.index(leaf.startIndex, offsetBy: 4)..<dot])
            if let idx = Int(idxStr), subtitlePayloads.indices.contains(idx) {
                serveStaticBytes(
                    method: method,
                    data: subtitlePayloads[idx].data,
                    contentType: subtitlePayloads[idx].contentType,
                    rangeHeader: headers["range"]
                )
                return
            }
        }
        if leaf.hasPrefix("subtitle."), let first = subtitlePayloads.first {
            serveStaticBytes(
                method: method,
                data: first.data,
                contentType: first.contentType,
                rangeHeader: headers["range"]
            )
            return
        }
        sendSimpleResponse(code: 404, reason: "Not Found")
    }

    private func serveStaticBytes(method: String, data: Data, contentType: String, rangeHeader: String?) {
        let total = Int64(data.count)
        let resolved = parseByteRange(rangeHeader, total: total)
        guard let (statusCode, reason, start, end) = resolved else {
            let hdr = [
                "HTTP/1.1 416 Range Not Satisfiable",
                "Content-Range: bytes */\(total)",
                "Content-Length: 0",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            sendRawAndClose(Data(hdr.utf8))
            return
        }
        let len = end - start + 1
        var lines = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Type: \(contentType)",
            "Accept-Ranges: bytes",
            "Content-Length: \(len)",
            "Access-Control-Allow-Origin: *",
            "Connection: close",
        ]
        if statusCode == 206 {
            lines.append("Content-Range: bytes \(start)-\(end)/\(total)")
        }
        lines.append("")
        lines.append("")
        var payload = Data(lines.joined(separator: "\r\n").utf8)
        if method == "GET", len > 0 {
            payload.append(data.subdata(in: Int(start)..<Int(end + 1)))
        }
        sendRawAndClose(payload)
    }

    private func serveVideo(method: String, rangeHeader: String?) {
        guard videoSize > 0, let cache = chunkCache else {
            sendSimpleResponse(code: 503, reason: "Service Unavailable")
            return
        }
        let total = videoSize
        guard let (statusCode, reason, start, end) = parseByteRange(rangeHeader, total: total) else {
            let hdr = [
                "HTTP/1.1 416 Range Not Satisfiable",
                "Content-Range: bytes */\(total)",
                "Content-Length: 0",
                "Connection: close",
                "",
                "",
            ].joined(separator: "\r\n")
            sendRawAndClose(Data(hdr.utf8))
            return
        }

        let len = end - start + 1
        var lines = [
            "HTTP/1.1 \(statusCode) \(reason)",
            "Content-Type: \(videoMimeType(for: videoExt))",
            "Accept-Ranges: bytes",
            "Content-Length: \(len)",
            "transferMode.dlna.org: Streaming",
            "contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000",
            "Connection: close",
        ]
        if statusCode == 206 {
            lines.append("Content-Range: bytes \(start)-\(end)/\(total)")
        }
        lines.append("")
        lines.append("")
        let headerBytes = Data(lines.joined(separator: "\r\n").utf8)

        if method == "HEAD" {
            sendRawAndClose(headerBytes)
            return
        }

        watchForClientDisconnect()
        streamTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else { return }
            do {
                try await self.sendChunk(headerBytes)
                var cursor = start
                let blockMax = 256 * 1024
                while cursor <= end, !Task.isCancelled, !self.finished {
                    let want = Int(min(Int64(blockMax), end - cursor + 1))
                    let slice = try await cache.readSlice(offset: cursor, maxLength: want)
                    if slice.isEmpty { break }
                    try await self.sendChunk(slice)
                    self.counters.recordServed(bytes: slice.count)
                    cursor += Int64(slice.count)
                }
                await self.finishOnQueue()
            } catch {
                await self.finishOnQueue()
            }
        }
    }

    private func sendChunk(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { err in
                if let err {
                    cont.resume(throwing: err)
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func finishOnQueue() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [weak self] in
                self?.cleanup()
                cont.resume()
            }
        }
    }

    private func sendSimpleResponse(code: Int, reason: String) {
        let hdr = [
            "HTTP/1.1 \(code) \(reason)",
            "Content-Length: 0",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        sendRawAndClose(Data(hdr.utf8))
    }

    private func sendRawAndClose(_ data: Data) {
        connection.send(content: data, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cleanup()
        })
    }

    private func parseByteRange(_ header: String?, total: Int64) -> (Int, String, Int64, Int64)? {
        guard let header, !header.isEmpty else {
            return (200, "OK", 0, max(0, total - 1))
        }
        let cleaned = header.trimmingCharacters(in: .whitespaces).lowercased()
        guard cleaned.hasPrefix("bytes=") else {
            return (200, "OK", 0, max(0, total - 1))
        }
        let spec = String(cleaned.dropFirst(6)).split(separator: ",").first.map(String.init) ?? ""
        let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        guard bounds.count == 2 else {
            return nil
        }
        if bounds[0].isEmpty, let suffix = Int64(bounds[1]), suffix > 0 {
            let start = max(0, total - suffix)
            return (206, "Partial Content", start, max(0, total - 1))
        }
        guard let start = Int64(bounds[0]), start >= 0, start < total else {
            return nil
        }
        let end: Int64
        if bounds[1].isEmpty {
            end = total - 1
        } else if let requestedEnd = Int64(bounds[1]) {
            end = min(total - 1, requestedEnd)
        } else {
            return nil
        }
        guard end >= start else { return nil }
        return (206, "Partial Content", start, end)
    }

    private func videoMimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "mkv": return "video/x-matroska"
        case "mp4", "m4v": return "video/mp4"
        case "mov": return "video/quicktime"
        case "ts", "m2ts": return "video/mp2t"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        default: return "video/mp4"
        }
    }
}

// MARK: - DLNA / OpenList TV Discovery

enum MacCastProtocolMode: String, CaseIterable, Identifiable {
    case dlna = "Xiaomi TV / DLNA"
    case airplay = "Apple TV / AirPlay"

    var id: String { rawValue }
}

struct MacDLNARenderer: Identifiable, Hashable {
    let id: String
    let friendlyName: String
    let modelName: String
    let manufacturer: String
    let locationURL: URL
    let avTransportControlURL: URL
    let renderingControlURL: URL?
    let host: String
    let port: Int

    var isOpenListTVReceiver: Bool {
        friendlyName.localizedCaseInsensitiveContains("OpenList") || port == 5249
    }
}

struct MacRemoteTrackItem: Identifiable, Hashable, Decodable {
    let index: Int
    let label: String
    let selected: Bool
    var id: Int { index }
}

private struct MacTracksResponse: Decodable {
    let subtitles: [MacRemoteTrackItem]?
    let audio: [MacRemoteTrackItem]?
}

private final class MacSeenLocationSet: @unchecked Sendable {
    private let lock = NSLock()
    private var values = Set<String>()

    func insertIfNew(_ key: String) -> Bool {
        lock.withLock { values.insert(key).inserted }
    }
}

@MainActor
final class MacDLNADiscoveryEngine: ObservableObject {
    @Published private(set) var devices: [MacDLNARenderer] = []
    @Published private(set) var isScanning = false
    @Published var scanHint: String?

    private var scanTask: Task<Void, Never>?
    private var browser: NWBrowser?

    private let recentIPsKey = "openlist.mac.cast.recentTVIPs"

    func startDiscovery() {
        scanTask?.cancel()
        browser?.cancel()
        isScanning = true
        scanHint = "正在扫描局域网电视 / OpenList TV 接收端…"

        let seenLocations = MacSeenLocationSet()
        let addDevice: @Sendable (MacDLNARenderer) -> Void = { [weak self] renderer in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let idx = self.devices.firstIndex(where: { $0.id == renderer.id || ($0.host == renderer.host && $0.port == renderer.port) }) {
                    self.devices[idx] = renderer
                } else {
                    self.devices.append(renderer)
                }
                self.devices.sort { lhs, rhs in
                    if lhs.isOpenListTVReceiver != rhs.isOpenListTVReceiver {
                        return lhs.isOpenListTVReceiver
                    }
                    return lhs.friendlyName.localizedStandardCompare(rhs.friendlyName) == .orderedAscending
                }
                if renderer.isOpenListTVReceiver {
                    self.rememberRecentIP(renderer.host)
                }
                self.scanHint = "已发现 \(self.devices.count) 台投屏设备"
            }
        }

        let probeLocation: @Sendable (URL) async -> Void = { [weak self] url in
            guard seenLocations.insertIfNew(url.absoluteString) else { return }
            if let renderer = await self?.fetchDeviceDescription(from: url) {
                addDevice(renderer)
            }
        }

        // 1. Bonjour NSD browser for _openlist-cast._tcp
        let nwBrowser = NWBrowser(for: .bonjour(type: "_openlist-cast._tcp", domain: nil), using: .tcp)
        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                let conn = NWConnection(to: result.endpoint, using: .tcp)
                conn.stateUpdateHandler = { state in
                    if case .ready = state {
                        if let remote = conn.currentPath?.remoteEndpoint,
                           case .hostPort(let host, let port) = remote {
                            let hostStr: String
                            switch host {
                            case .ipv4(let v4):
                                hostStr = "\(v4)".split(separator: "%").first.map(String.init) ?? "\(v4)"
                            case .ipv6(let v6):
                                hostStr = "[\(v6)]"
                            case .name(let name, _):
                                hostStr = name
                            @unknown default:
                                hostStr = ""
                            }
                            if !hostStr.isEmpty,
                               let url = URL(string: "http://\(hostStr):\(port.rawValue)/description.xml") {
                                Task { await probeLocation(url) }
                            }
                        }
                        conn.cancel()
                    } else if case .failed = state {
                        conn.cancel()
                    }
                }
                conn.start(queue: .global(qos: .utility))
            }
            _ = self
        }
        self.browser = nwBrowser
        nwBrowser.start(queue: .global(qos: .utility))

        scanTask = Task { [weak self] in
            guard let self else { return }

            var seedIPs = self.loadRecentIPs()
            if !seedIPs.contains("192.168.1.57") {
                seedIPs.append("192.168.1.57")
            }

            // 2. Fast-path known / recent TV IPs on port 5249 + common UPnP ports
            await withTaskGroup(of: Void.self) { group in
                for ip in seedIPs {
                    if let url = URL(string: "http://\(ip):5249/description.xml") {
                        group.addTask { await probeLocation(url) }
                    }
                }
            }

            // 3. SSDP M-SEARCH multicast + unicast
            let ssdpURLs = await self.performSSDPSearch()
            await withTaskGroup(of: Void.self) { group in
                for url in ssdpURLs {
                    group.addTask { await probeLocation(url) }
                }
            }

            // 4. Direct /24 subnet sweep on port 5249 (finds OpenList TV Receiver even if multicast/NSD is filtered)
            if let myIP = MacCastNetworkUtils.localLANIPv4(),
               let prefix = MacCastNetworkUtils.lanSubnetPrefix(from: myIP) {
                let candidateHosts = (1...254).map { "\(prefix)\($0)" }.filter { $0 != myIP }
                let batchSize = 32
                var idx = 0
                while idx < candidateHosts.count, !Task.isCancelled {
                    let end = min(candidateHosts.count, idx + batchSize)
                    let slice = candidateHosts[idx..<end]
                    await withTaskGroup(of: Void.self) { group in
                        for host in slice {
                            if let url = URL(string: "http://\(host):5249/description.xml") {
                                group.addTask {
                                    if let renderer = await self.fetchDeviceDescription(from: url, timeout: 0.75) {
                                        addDevice(renderer)
                                    }
                                }
                            }
                        }
                    }
                    idx = end
                }
            }

            if !Task.isCancelled {
                await MainActor.run {
                    self.isScanning = false
                    if self.devices.isEmpty {
                        self.scanHint = "暂未自动扫到电视，可确认电视已安装打开「OpenList 投屏接收端」或输入电视 IP"
                    } else {
                        self.scanHint = "已发现 \(self.devices.count) 台投屏设备"
                    }
                }
            }
        }
    }

    func connectDirectHost(_ input: String) async -> MacDLNARenderer? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let urlString: String
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            urlString = trimmed.hasSuffix("/description.xml") ? trimmed : "\(trimmed)/description.xml"
        } else if trimmed.contains(":") {
            urlString = "http://\(trimmed)/description.xml"
        } else {
            urlString = "http://\(trimmed):5249/description.xml"
        }
        guard let url = URL(string: urlString),
              let renderer = await fetchDeviceDescription(from: url, timeout: 3.0) else {
            scanHint = "无法连接到 \(trimmed)（请确认电视与 Mac 在同一局域网并已打开接收端）"
            return nil
        }
        rememberRecentIP(renderer.host)
        if let idx = devices.firstIndex(where: { $0.id == renderer.id || ($0.host == renderer.host && $0.port == renderer.port) }) {
            devices[idx] = renderer
        } else {
            devices.insert(renderer, at: 0)
        }
        scanHint = "已连接 \(renderer.friendlyName)"
        return renderer
    }

    func stopDiscovery() {
        scanTask?.cancel()
        scanTask = nil
        browser?.cancel()
        browser = nil
        isScanning = false
    }

    private func loadRecentIPs() -> [String] {
        UserDefaults.standard.stringArray(forKey: recentIPsKey) ?? []
    }

    private func rememberRecentIP(_ ip: String) {
        var existing = loadRecentIPs().filter { $0 != ip }
        existing.insert(ip, at: 0)
        UserDefaults.standard.set(Array(existing.prefix(5)), forKey: recentIPsKey)
    }

    nonisolated private func performSSDPSearch() async -> [URL] {
        await Task.detached(priority: .utility) {
            var found: [URL] = []
            var seen = Set<String>()
            let fd = Darwin.socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return found }
            defer { Darwin.close(fd) }

            var reuse: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))

            var tv = timeval(tv_sec: 1, tv_usec: 400_000)
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            let targets = [
                "urn:schemas-upnp-org:device:MediaRenderer:1",
                "urn:schemas-upnp-org:service:AVTransport:1",
                "ssdp:all",
            ]
            for st in targets {
                let query = [
                    "M-SEARCH * HTTP/1.1",
                    "HOST: 239.255.255.250:1900",
                    "MAN: \"ssdp:discover\"",
                    "MX: 2",
                    "ST: \(st)",
                    "",
                    "",
                ].joined(separator: "\r\n")
                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = CFSwapInt16HostToBig(1900)
                inet_pton(AF_INET, "239.255.255.250", &addr.sin_addr)

                let bytes = Array(query.utf8)
                bytes.withUnsafeBytes { rawBuf in
                    withUnsafePointer(to: &addr) { addrPtr in
                        addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                            _ = Darwin.sendto(fd, rawBuf.baseAddress, bytes.count, 0, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                        }
                    }
                }
            }

            let deadline = Date().addingTimeInterval(1.8)
            var buf = [UInt8](repeating: 0, count: 4096)
            while Date() < deadline {
                let n = Darwin.recv(fd, &buf, buf.count, 0)
                if n <= 0 { break }
                let msg = String(decoding: buf.prefix(n), as: UTF8.self)
                for line in msg.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("location:") {
                        let raw = String(line.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
                        if let u = URL(string: raw), seen.insert(u.absoluteString).inserted {
                            found.append(u)
                        }
                    }
                }
            }
            return found
        }.value
    }

    nonisolated private func fetchDeviceDescription(from url: URL, timeout: TimeInterval = 2.0) async -> MacDLNARenderer? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            return nil
        }
        let xml = String(decoding: data, as: UTF8.self)
        guard xml.contains("AVTransport") else { return nil }

        let friendly = MacCastNetworkUtils.xmlTagValue(in: xml, tag: "friendlyName") ?? url.host ?? "DLNA 设备"
        let model = MacCastNetworkUtils.xmlTagValue(in: xml, tag: "modelName") ?? ""
        let manufacturer = MacCastNetworkUtils.xmlTagValue(in: xml, tag: "manufacturer") ?? ""
        let udn = MacCastNetworkUtils.xmlTagValue(in: xml, tag: "UDN") ?? url.absoluteString

        guard let avControl = extractServiceControlURL(in: xml, serviceMarker: "AVTransport", baseURL: url) else {
            return nil
        }
        let rcControl = extractServiceControlURL(in: xml, serviceMarker: "RenderingControl", baseURL: url)

        return MacDLNARenderer(
            id: udn,
            friendlyName: friendly,
            modelName: model,
            manufacturer: manufacturer,
            locationURL: url,
            avTransportControlURL: avControl,
            renderingControlURL: rcControl,
            host: url.host ?? "",
            port: url.port ?? 80
        )
    }

    nonisolated private func extractServiceControlURL(in xml: String, serviceMarker: String, baseURL: URL) -> URL? {
        guard let serviceRegex = try? NSRegularExpression(pattern: #"<service>(.*?)</service>"#, options: [.dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(xml.startIndex..<xml.endIndex, in: xml)
        for match in serviceRegex.matches(in: xml, options: [], range: range) {
            guard let blockRange = Range(match.range(at: 1), in: xml) else { continue }
            let block = String(xml[blockRange])
            if block.contains(serviceMarker),
               let ctrlPath = MacCastNetworkUtils.xmlTagValue(in: block, tag: "controlURL") {
                return MacCastNetworkUtils.resolveAbsoluteURL(base: baseURL, pathOrURL: ctrlPath)
            }
        }
        return nil
    }
}

// MARK: - DLNA / OpenList TV Cast Controller

@MainActor
final class MacDLNACastController: ObservableObject {
    @Published private(set) var activeDevice: MacDLNARenderer?
    @Published private(set) var transportState: String = "STOPPED"
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var volume: Double = 50
    @Published private(set) var isMuted = false
    @Published private(set) var subtitleTracks: [MacRemoteTrackItem] = []
    @Published private(set) var audioTracks: [MacRemoteTrackItem] = []
    @Published private(set) var relayTelemetry = MacRelayTelemetry()
    @Published var errorMessage: String?

    private let relay = MacLANMediaCastRelay()
    private var pollTask: Task<Void, Never>?
    private var currentItem: MacCastItem?
    private var pendingSeekTime: Double?
    private var hasAppliedInitialSeek = false
    private var lastCloudSyncAt: Date = .distantPast
    private var lastTrackPollAt: Date = .distantPast

    func startCasting(item: MacCastItem, to device: MacDLNARenderer) async {
        stopPoll()
        errorMessage = nil
        activeDevice = device
        currentItem = item
        transportState = "TRANSITIONING"
        isBuffering = true
        isPlaying = false
        currentTime = item.initialPosition
        duration = 0
        subtitleTracks = []
        audioTracks = []
        hasAppliedInitialSeek = false
        pendingSeekTime = item.initialPosition >= 3 ? item.initialPosition : nil

        do {
            let started = try await relay.start(item: item)
            let metadata = buildDIDLMetaData(item: item, relayedSubtitles: started.subtitles)
            try await sendSetAVTransportURI(
                to: device.avTransportControlURL,
                mediaURI: started.videoURL.absoluteString,
                metadata: metadata
            )
            try await sendAVTransportAction(to: device.avTransportControlURL, action: "Play", innerXML: "<Speed>1</Speed>")
            if let rc = device.renderingControlURL {
                if let vol = try? await queryVolume(at: rc) {
                    volume = vol
                }
            }
            startPolling(device: device)
        } catch {
            isBuffering = false
            transportState = "STOPPED"
            errorMessage = "投屏启动失败：\(error.localizedDescription)"
        }
    }

    func togglePlayPause() {
        guard let device = activeDevice else { return }
        Task {
            do {
                if isPlaying {
                    try await sendAVTransportAction(to: device.avTransportControlURL, action: "Pause", innerXML: "")
                    isPlaying = false
                    transportState = "PAUSED_PLAYBACK"
                } else {
                    try await sendAVTransportAction(to: device.avTransportControlURL, action: "Play", innerXML: "<Speed>1</Speed>")
                    isPlaying = true
                    transportState = "PLAYING"
                }
            } catch {
                errorMessage = "控制失败：\(error.localizedDescription)"
            }
        }
    }

    func seek(to seconds: Double) {
        guard let device = activeDevice else { return }
        let upper = duration > 0 ? duration : max(seconds, currentTime + 3600)
        let target = max(0, min(upper, seconds))
        currentTime = target
        Task {
            do {
                let hms = MacCastNetworkUtils.formatHMS(target)
                try await sendAVTransportAction(
                    to: device.avTransportControlURL,
                    action: "Seek",
                    innerXML: "<Unit>REL_TIME</Unit><Target>\(hms)</Target>"
                )
            } catch {
                errorMessage = "跳转失败：\(error.localizedDescription)"
            }
        }
    }

    func seekRelative(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    func setVolume(_ newVolume: Double) {
        let clamped = max(0, min(100, newVolume.rounded()))
        volume = clamped
        guard let rc = activeDevice?.renderingControlURL else { return }
        Task {
            try? await sendRenderingAction(
                to: rc,
                action: "SetVolume",
                innerXML: "<Channel>Master</Channel><DesiredVolume>\(Int(clamped))</DesiredVolume>"
            )
        }
    }

    func toggleMute() {
        let target = !isMuted
        isMuted = target
        guard let rc = activeDevice?.renderingControlURL else { return }
        Task {
            try? await sendRenderingAction(
                to: rc,
                action: "SetMute",
                innerXML: "<Channel>Master</Channel><DesiredMute>\(target ? 1 : 0)</DesiredMute>"
            )
        }
    }

    func selectTrack(type: String, index: Int) {
        guard let device = activeDevice, device.isOpenListTVReceiver else { return }
        Task {
            guard let url = URL(string: "http://\(device.host):\(device.port)/tracks/select") else { return }
            var req = URLRequest(url: url, timeoutInterval: 4)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": type, "index": index])
            _ = try? await URLSession.shared.data(for: req)
            await pollRemoteTracks(device: device)
        }
    }

    func stopCasting() {
        syncProgressToCloud(pushImmediately: true)
        let dev = activeDevice
        stopPoll()
        relay.stop()
        activeDevice = nil
        isPlaying = false
        isBuffering = false
        transportState = "STOPPED"
        subtitleTracks = []
        audioTracks = []
        if let dev {
            Task.detached {
                try? await self.sendAVTransportAction(to: dev.avTransportControlURL, action: "Stop", innerXML: "")
            }
        }
    }

    private func stopPoll() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func startPolling(device: MacDLNARenderer) {
        stopPoll()
        pollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.pollOnce(device: device)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func pollOnce(device: MacDLNARenderer) async {
        relayTelemetry = relay.telemetry()

        if let info = try? await queryTransportState(at: device.avTransportControlURL) {
            transportState = info
            isBuffering = (info == "TRANSITIONING")
            isPlaying = (info == "PLAYING")
        }

        if let pos = try? await queryPositionInfo(at: device.avTransportControlURL) {
            if pos.duration > 0 { duration = pos.duration }
            if pos.position >= 0 { currentTime = pos.position }
            if !hasAppliedInitialSeek, let resume = pendingSeekTime, pos.duration > 0, (isPlaying || !isBuffering) {
                hasAppliedInitialSeek = true
                pendingSeekTime = nil
                seek(to: resume)
            }
        }

        if device.isOpenListTVReceiver, Date().timeIntervalSince(lastTrackPollAt) >= 2.0 {
            lastTrackPollAt = Date()
            await pollRemoteTracks(device: device)
        }

        if Date().timeIntervalSince(lastCloudSyncAt) >= 12 {
            syncProgressToCloud(pushImmediately: false)
        }
    }

    private func pollRemoteTracks(device: MacDLNARenderer) async {
        guard let url = URL(string: "http://\(device.host):\(device.port)/tracks") else { return }
        let req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3)
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let decoded = try? JSONDecoder().decode(MacTracksResponse.self, from: data) else {
            return
        }
        subtitleTracks = decoded.subtitles ?? []
        audioTracks = decoded.audio ?? []
    }

    private func syncProgressToCloud(pushImmediately: Bool) {
        guard let item = currentItem, duration > 30, currentTime > 0 else { return }
        lastCloudSyncAt = Date()
        MacCloudSyncManager.shared.recordPlaybackProgress(
            path: item.videoPath,
            position: currentTime,
            duration: duration,
            pushImmediately: pushImmediately
        )
    }

    private func buildDIDLMetaData(
        item: MacCastItem,
        relayedSubtitles: [MacLANMediaCastRelay.RelayedSubtitle]
    ) -> String {
        let escapedTitle = MacCastNetworkUtils.xmlEscape(item.title)
        var extraSubXML = ""
        if let first = relayedSubtitles.first {
            let extType = (first.url.pathExtension).lowercased()
            let secType = extType.isEmpty ? "srt" : extType
            let escapedURL = MacCastNetworkUtils.xmlEscape(first.url.absoluteString)
            extraSubXML += "<sec:CaptionInfoEx sec:type=\"\(secType)\">\(escapedURL)</sec:CaptionInfoEx>"
            extraSubXML += "<openlist:subtitleURL>\(escapedURL)</openlist:subtitleURL>"
        }
        if !relayedSubtitles.isEmpty {
            let payload: [[String: String]] = relayedSubtitles.map {
                [
                    "url": $0.url.absoluteString,
                    "label": $0.label,
                    "lang": $0.lang,
                    "mime": $0.mime,
                ]
            }
            if let jsonData = try? JSONSerialization.data(withJSONObject: payload),
               let jsonString = String(data: jsonData, encoding: .utf8) {
                extraSubXML += "<openlist:subtitles>\(MacCastNetworkUtils.xmlEscape(jsonString))</openlist:subtitles>"
            }
        }
        return """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:sec="http://www.sec.co.kr/" xmlns:openlist="https://openlist.local/cast">
          <item id="0" parentID="-1" restricted="1">
            <dc:title>\(escapedTitle)</dc:title>
            <upnp:class>object.item.videoItem.movie</upnp:class>
            \(extraSubXML)
          </item>
        </DIDL-Lite>
        """
    }

    private func sendSetAVTransportURI(to controlURL: URL, mediaURI: String, metadata: String) async throws {
        let inner = """
        <CurrentURI>\(MacCastNetworkUtils.xmlEscape(mediaURI))</CurrentURI>
        <CurrentURIMetaData>\(MacCastNetworkUtils.xmlEscape(metadata))</CurrentURIMetaData>
        """
        try await sendAVTransportAction(to: controlURL, action: "SetAVTransportURI", innerXML: inner)
    }

    nonisolated private func sendAVTransportAction(to controlURL: URL, action: String, innerXML: String) async throws {
        let serviceType = "urn:schemas-upnp-org:service:AVTransport:1"
        _ = try await sendSOAP(to: controlURL, serviceType: serviceType, action: action, innerXML: innerXML)
    }

    nonisolated private func sendRenderingAction(to controlURL: URL, action: String, innerXML: String) async throws {
        let serviceType = "urn:schemas-upnp-org:service:RenderingControl:1"
        _ = try await sendSOAP(to: controlURL, serviceType: serviceType, action: action, innerXML: innerXML)
    }

    nonisolated private func queryTransportState(at controlURL: URL) async throws -> String? {
        let xml = try await sendSOAP(
            to: controlURL,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: "GetTransportInfo",
            innerXML: ""
        )
        return MacCastNetworkUtils.xmlTagValue(in: xml, tag: "CurrentTransportState")
    }

    nonisolated private func queryPositionInfo(at controlURL: URL) async throws -> (position: Double, duration: Double) {
        let xml = try await sendSOAP(
            to: controlURL,
            serviceType: "urn:schemas-upnp-org:service:AVTransport:1",
            action: "GetPositionInfo",
            innerXML: ""
        )
        let dur = MacCastNetworkUtils.parseHMS(MacCastNetworkUtils.xmlTagValue(in: xml, tag: "TrackDuration") ?? "")
        let rel = MacCastNetworkUtils.parseHMS(MacCastNetworkUtils.xmlTagValue(in: xml, tag: "RelTime") ?? "")
        return (rel, dur)
    }

    nonisolated private func queryVolume(at controlURL: URL) async throws -> Double? {
        let xml = try await sendSOAP(
            to: controlURL,
            serviceType: "urn:schemas-upnp-org:service:RenderingControl:1",
            action: "GetVolume",
            innerXML: "<Channel>Master</Channel>"
        )
        if let raw = MacCastNetworkUtils.xmlTagValue(in: xml, tag: "CurrentVolume"), let val = Double(raw) {
            return val
        }
        return nil
    }

    nonisolated private func sendSOAP(to url: URL, serviceType: String, action: String, innerXML: String) async throws -> String {
        let envelope = """
        <?xml version="1.0" encoding="utf-8"?>
        <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
          <s:Body>
            <u:\(action) xmlns:u="\(serviceType)">
              <InstanceID>0</InstanceID>
              \(innerXML)
            </u:\(action)>
          </s:Body>
        </s:Envelope>
        """
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
        req.setValue("\"\(serviceType)#\(action)\"", forHTTPHeaderField: "SOAPACTION")
        req.httpBody = Data(envelope.utf8)

        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            throw NSError(domain: "DLNASOAP", code: http.statusCode, userInfo: [
                NSLocalizedDescriptionKey: "电视响应错误 HTTP \(http.statusCode)"
            ])
        }
        return String(decoding: data, as: UTF8.self)
    }
}

// MARK: - AirPlay Controller & Picker

@MainActor
final class MacAirPlayCastController: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var isPlaying = false
    @Published private(set) var isExternalPlaybackActive = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var volume: Double = 80 {
        didSet { player?.volume = Float(volume / 100.0) }
    }

    private var currentItem: MacCastItem?
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var extObservation: NSKeyValueObservation?
    private var rateObservation: NSKeyValueObservation?

    func prepare(item: MacCastItem) {
        stop()
        currentItem = item

        let avItem = AVPlayerItem(url: item.videoURL)
        let avPlayer = AVPlayer(playerItem: avItem)
        avPlayer.allowsExternalPlayback = true
        avPlayer.volume = Float(volume / 100.0)
        self.player = avPlayer

        extObservation = avPlayer.observe(\.isExternalPlaybackActive, options: [.new]) { [weak self] pl, _ in
            Task { @MainActor [weak self] in
                self?.isExternalPlaybackActive = pl.isExternalPlaybackActive
            }
        }
        rateObservation = avPlayer.observe(\.rate, options: [.new]) { [weak self] pl, _ in
            Task { @MainActor [weak self] in
                self?.isPlaying = pl.rate > 0
            }
        }
        statusObservation = avItem.observe(\.status, options: [.new]) { [weak self] it, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if it.status == .readyToPlay {
                    let dur = it.duration.seconds
                    if dur.isFinite, dur > 0 { self.duration = dur }
                    if item.initialPosition >= 3 {
                        await avPlayer.seek(to: CMTime(seconds: item.initialPosition, preferredTimescale: 1))
                    }
                    avPlayer.play()
                }
            }
        }

        let interval = CMTime(seconds: 1, preferredTimescale: 1)
        timeObserver = avPlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let sec = time.seconds
                if sec.isFinite { self.currentTime = max(0, sec) }
                if let dur = avPlayer.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    self.duration = dur
                }
            }
        }
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.rate > 0 { player.pause() } else { player.play() }
    }

    func seek(to seconds: Double) {
        guard let player else { return }
        let clamped = max(0, duration > 0 ? min(duration, seconds) : seconds)
        currentTime = clamped
        player.seek(to: CMTime(seconds: clamped, preferredTimescale: 1))
    }

    func seekRelative(_ delta: Double) {
        seek(to: currentTime + delta)
    }

    func stop() {
        if let item = currentItem, duration > 30, currentTime > 0 {
            MacCloudSyncManager.shared.recordPlaybackProgress(
                path: item.videoPath,
                position: currentTime,
                duration: duration,
                pushImmediately: true
            )
        }
        if let observer = timeObserver, let player {
            player.removeTimeObserver(observer)
        }
        timeObserver = nil
        statusObservation = nil
        extObservation = nil
        rateObservation = nil
        player?.pause()
        player = nil
        isPlaying = false
        isExternalPlaybackActive = false
    }
}

struct MacAirPlayRoutePickerView: NSViewRepresentable {
    let player: AVPlayer?

    func makeNSView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.isRoutePickerButtonBordered = false
        picker.player = player
        return picker
    }

    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {
        nsView.player = player
    }
}

// MARK: - Cast Sheet & Desktop Apple TV Remote Control View

struct MacCastControlSheet: View {
    let item: MacCastItem
    let posterRelativePath: String?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var discovery = MacDLNADiscoveryEngine()
    @StateObject private var dlna = MacDLNACastController()
    @StateObject private var airplay = MacAirPlayCastController()

    @State private var protocolMode: MacCastProtocolMode = .dlna
    @State private var manualHostInput: String = ""
    @State private var sleepAssertion: NSObjectProtocol?

    var body: some View {
        HStack(spacing: 0) {
            leftSidebar
                .frame(width: 340)
                .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            rightRemoteStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, idealWidth: 900, minHeight: 560, idealHeight: 620)
        .onAppear {
            discovery.startDiscovery()
            beginSleepPrevention()
        }
        .onDisappear {
            discovery.stopDiscovery()
            dlna.stopCasting()
            airplay.stop()
            endSleepPrevention()
        }
    }

    private var leftSidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                MacRemoteImage(relativePath: posterRelativePath, contentMode: .fill) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.14))
                        .overlay {
                            Image(systemName: "tv")
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                        }
                }
                .frame(width: 58, height: 82)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(item.title)
                        .font(.headline)
                        .lineLimit(2)
                    if item.subtitles.isEmpty {
                        Label("未发现同目录外挂字幕", systemImage: "captions.bubble")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Label("已准备 \(item.subtitles.count) 条 UTF-8 字幕", systemImage: "captions.bubble.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                    if item.initialPosition >= 3 {
                        Text("断点续播：\(MacCastNetworkUtils.formatClock(item.initialPosition))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Picker("投屏协议", selection: $protocolMode) {
                ForEach(MacCastProtocolMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: protocolMode) { _, mode in
                if mode == .airplay, airplay.player == nil {
                    airplay.prepare(item: item)
                }
            }

            if protocolMode == .dlna {
                dlnaDevicePickerSection
            } else {
                airPlayPickerSection
            }

            Spacer(minLength: 0)

            HStack {
                if dlna.activeDevice != nil {
                    let mbps = dlna.relayTelemetry.bytesPerSecond / (1024 * 1024)
                    Text(String(format: "中继速率 %.1f MB/s · 缓存命中 %d", mbps, dlna.relayTelemetry.cacheHits))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("关闭窗口") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
    }

    private var dlnaDevicePickerSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("局域网设备")
                    .font(.subheadline.weight(.semibold))
                if discovery.isScanning {
                    ProgressView().controlSize(.small)
                }
                Spacer()
                Button {
                    discovery.startDiscovery()
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let hint = discovery.scanHint {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(discovery.devices) { dev in
                        let isSelected = dlna.activeDevice?.id == dev.id
                        Button {
                            Task {
                                await dlna.startCasting(item: item, to: dev)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: dev.isOpenListTVReceiver ? "tv.fill" : "tv")
                                    .font(.title3)
                                    .foregroundStyle(isSelected ? .white : (dev.isOpenListTVReceiver ? Color.accentColor : .secondary))
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(dev.friendlyName)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(1)
                                        if dev.isOpenListTVReceiver {
                                            Text("原生直放")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(isSelected ? Color.white.opacity(0.22) : Color.accentColor.opacity(0.16))
                                                .clipShape(Capsule())
                                        }
                                    }
                                    Text("\(dev.host):\(dev.port) \(dev.modelName.isEmpty ? "" : "· \(dev.modelName)")")
                                        .font(.caption2)
                                        .opacity(0.75)
                                }
                                Spacer()
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(isSelected ? Color.accentColor : Color.secondary.opacity(0.1))
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 240)

            HStack(spacing: 6) {
                TextField("手动输入电视 IP (如 192.168.1.57)", text: $manualHostInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.caption)
                Button("直连") {
                    Task {
                        if let dev = await discovery.connectDirectHost(manualHostInput) {
                            await dlna.startCasting(item: item, to: dev)
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(manualHostInput.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var airPlayPickerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("AirPlay 隔空播放")
                .font(.subheadline.weight(.semibold))
            Text("点击下方按钮选择 Apple TV 或兼容 AirPlay 的电视进行投放。")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                MacAirPlayRoutePickerView(player: airplay.player)
                    .frame(width: 36, height: 36)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(airplay.isExternalPlaybackActive ? "AirPlay 外接屏幕投放中" : "等待选择 AirPlay 目标设备")
                        .font(.subheadline)
                    Text("提示：AirPlay 主要适用于 MP4/MOV 原生容器；MKV 原画多字幕建议选「Xiaomi TV / DLNA」")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .background(Color.secondary.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
    }

    private var rightRemoteStage: some View {
        MacCastRemoteControlView(
            item: item,
            protocolMode: protocolMode,
            dlna: dlna,
            airplay: airplay,
            onSwitchToIINA: switchBackToIINA
        )
    }

    private func switchBackToIINA() {
        let resumeSec = protocolMode == .dlna ? dlna.currentTime : airplay.currentTime
        dlna.stopCasting()
        airplay.stop()
        dismiss()
        Task {
            try? await MacBackendController.shared.launchVideoInIINA(
                path: item.videoPath,
                authorizedURL: nil,
                startAt: resumeSec >= 3 ? resumeSec : nil
            )
        }
    }

    private func beginSleepPrevention() {
        guard sleepAssertion == nil else { return }
        sleepAssertion = ProcessInfo.processInfo.beginActivity(
            options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
            reason: "OpenList Mac 局域网原画投屏保活"
        )
    }

    private func endSleepPrevention() {
        if let token = sleepAssertion {
            ProcessInfo.processInfo.endActivity(token)
            sleepAssertion = nil
        }
    }
}

struct MacCastRemoteControlView: View {
    let item: MacCastItem
    let protocolMode: MacCastProtocolMode
    @ObservedObject var dlna: MacDLNACastController
    @ObservedObject var airplay: MacAirPlayCastController
    let onSwitchToIINA: () -> Void

    @State private var isDraggingScrubber = false
    @State private var dragSeconds: Double = 0

    private var isConnected: Bool {
        protocolMode == .dlna ? dlna.activeDevice != nil : airplay.player != nil
    }

    private var isPlaying: Bool {
        protocolMode == .dlna ? dlna.isPlaying : airplay.isPlaying
    }

    private var isBuffering: Bool {
        protocolMode == .dlna ? dlna.isBuffering : false
    }

    private var currentTime: Double {
        protocolMode == .dlna ? dlna.currentTime : airplay.currentTime
    }

    private var duration: Double {
        protocolMode == .dlna ? dlna.duration : airplay.duration
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.08, green: 0.09, blue: 0.12), Color(red: 0.04, green: 0.05, blue: 0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 18) {
                headerStatusBar

                if !isConnected {
                    emptyPromptView
                } else {
                    scrubberSection
                    clickpadAndControls
                    trackSwitchersSection
                }

                if let err = dlna.errorMessage, protocolMode == .dlna {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 12)
                }
            }
            .padding(24)
        }
        .foregroundStyle(.white)
    }

    private var headerStatusBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(headerTitle)
                    .font(.headline)
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    Text(statusText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Spacer()

            Button {
                onSwitchToIINA()
            } label: {
                Label("切回 IINA 播放", systemImage: "arrow.uturn.backward.circle.fill")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
    }

    private var headerTitle: String {
        if protocolMode == .dlna {
            return dlna.activeDevice?.friendlyName ?? "投屏遥控器"
        }
        return "AirPlay 投屏遥控器"
    }

    private var statusDotColor: Color {
        if !isConnected { return .gray }
        if isBuffering { return .orange }
        return isPlaying ? .green : .yellow
    }

    private var statusText: String {
        if !isConnected { return "请在左侧选择电视或设备开始投屏" }
        if isBuffering { return "电视正在缓冲原画视频流…" }
        return isPlaying ? "正在原画播放中" : "已暂停"
    }

    private var emptyPromptView: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "appletvremote.gen4")
                .font(.system(size: 54))
                .foregroundStyle(.white.opacity(0.35))
            Text("点击左侧设备即可一键原生投屏")
                .font(.title3.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
            Text("支持百兆级局域网零转码直放、全编码外挂字幕同步与实时音轨/字幕切换")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
        }
    }

    private var scrubberSection: some View {
        let shownCurrent = isDraggingScrubber ? dragSeconds : currentTime
        let upper = max(1.0, duration)
        return VStack(spacing: 6) {
            Slider(
                value: Binding(
                    get: { min(upper, shownCurrent) },
                    set: { val in
                        isDraggingScrubber = true
                        dragSeconds = val
                    }
                ),
                in: 0...upper,
                onEditingChanged: { editing in
                    if !editing {
                        isDraggingScrubber = false
                        performSeek(to: dragSeconds)
                    }
                }
            )
            .tint(.white)

            HStack {
                Text(MacCastNetworkUtils.formatClock(shownCurrent))
                Spacer()
                Text(duration > 0 ? MacCastNetworkUtils.formatClock(duration) : "--:--")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.white.opacity(0.7))
        }
    }

    private var clickpadAndControls: some View {
        HStack(spacing: 32) {
            // Apple TV Style Circular Clickpad
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)],
                            center: .center,
                            startRadius: 16,
                            endRadius: 96
                        )
                    )
                    .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 1))
                    .frame(width: 184, height: 184)

                VStack {
                    Button { adjustVolume(by: 5) } label: {
                        Image(systemName: "speaker.plus.fill")
                            .frame(width: 48, height: 34)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button { adjustVolume(by: -5) } label: {
                        Image(systemName: "speaker.minus.fill")
                            .frame(width: 48, height: 34)
                    }
                    .buttonStyle(.plain)
                }
                .frame(height: 158)

                HStack {
                    Button { performRelativeSeek(-15) } label: {
                        Image(systemName: "gobackward.15")
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button { performRelativeSeek(15) } label: {
                        Image(systemName: "goforward.15")
                            .frame(width: 42, height: 42)
                    }
                    .buttonStyle(.plain)
                }
                .frame(width: 158)

                Button {
                    togglePlayPause()
                } label: {
                    Circle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 74, height: 74)
                        .overlay {
                            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2)
                        }
                }
                .buttonStyle(.plain)
            }

            // Side action column: -30s / Stop / +30s + Volume bar
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    remoteButton(icon: "gobackward.30", title: "后退 30s") {
                        performRelativeSeek(-30)
                    }
                    remoteButton(icon: "goforward.30", title: "快进 30s") {
                        performRelativeSeek(30)
                    }
                }

                HStack(spacing: 12) {
                    remoteButton(
                        icon: (protocolMode == .dlna && dlna.isMuted) ? "speaker.slash.fill" : "speaker.wave.2.fill",
                        title: (protocolMode == .dlna && dlna.isMuted) ? "取消静音" : "静音"
                    ) {
                        if protocolMode == .dlna { dlna.toggleMute() }
                    }

                    Button {
                        if protocolMode == .dlna { dlna.stopCasting() } else { airplay.stop() }
                    } label: {
                        Label("停止投屏", systemImage: "stop.fill")
                            .font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(Color.red.opacity(0.28))
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Image(systemName: "speaker.fill")
                        Text("音量 \(Int(protocolMode == .dlna ? dlna.volume : airplay.volume))%")
                        Spacer()
                    }
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.7))

                    Slider(
                        value: Binding(
                            get: { protocolMode == .dlna ? dlna.volume : airplay.volume },
                            set: { newVal in
                                if protocolMode == .dlna {
                                    dlna.setVolume(newVal)
                                } else {
                                    airplay.volume = newVal
                                }
                            }
                        ),
                        in: 0...100
                    )
                    .tint(.white)
                }
                .frame(width: 220)
            }
        }
    }

    @ViewBuilder
    private var trackSwitchersSection: some View {
        if protocolMode == .dlna, dlna.activeDevice?.isOpenListTVReceiver == true {
            HStack(spacing: 12) {
                Menu {
                    Button("关闭字幕") {
                        dlna.selectTrack(type: "text", index: -1)
                    }
                    if !dlna.subtitleTracks.isEmpty {
                        Divider()
                        ForEach(dlna.subtitleTracks) { track in
                            Button {
                                dlna.selectTrack(type: "text", index: track.index)
                            } label: {
                                if track.selected {
                                    Label(track.label, systemImage: "checkmark")
                                } else {
                                    Text(track.label)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "captions.bubble")
                        Text(selectedSubtitleTitle)
                            .lineLimit(1)
                    }
                    .font(.caption)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .menuStyle(.borderlessButton)

                if !dlna.audioTracks.isEmpty {
                    Menu {
                        ForEach(dlna.audioTracks) { track in
                            Button {
                                dlna.selectTrack(type: "audio", index: track.index)
                            } label: {
                                if track.selected {
                                    Label(track.label, systemImage: "checkmark")
                                } else {
                                    Text(track.label)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform")
                            Text(selectedAudioTitle)
                                .lineLimit(1)
                        }
                        .font(.caption)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                }

                Spacer()
            }
        }
    }

    private var selectedSubtitleTitle: String {
        if let active = dlna.subtitleTracks.first(where: \.selected) {
            return "字幕：\(active.label)"
        }
        return dlna.subtitleTracks.isEmpty ? "字幕加载中/自动" : "字幕：已关闭"
    }

    private var selectedAudioTitle: String {
        if let active = dlna.audioTracks.first(where: \.selected) {
            return "音轨：\(active.label)"
        }
        return "音轨选择"
    }

    private func remoteButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.medium))
                .frame(minWidth: 102)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func togglePlayPause() {
        if protocolMode == .dlna { dlna.togglePlayPause() } else { airplay.togglePlayPause() }
    }

    private func performSeek(to seconds: Double) {
        if protocolMode == .dlna { dlna.seek(to: seconds) } else { airplay.seek(to: seconds) }
    }

    private func performRelativeSeek(_ delta: Double) {
        if protocolMode == .dlna { dlna.seekRelative(delta) } else { airplay.seekRelative(delta) }
    }

    private func adjustVolume(by delta: Double) {
        if protocolMode == .dlna {
            dlna.setVolume(dlna.volume + delta)
        } else {
            airplay.volume = max(0, min(100, airplay.volume + delta))
        }
    }
}

// MARK: - Loopback Concurrent Prefetch Proxy for Local IINA Playback

final class MacLocalPlaybackProxy: @unchecked Sendable {
    static let shared = MacLocalPlaybackProxy()

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "local.openlist.macos.playback-proxy", qos: .userInitiated)
    private let counters = MacRelayCounters()

    private var listener: NWListener?
    private var chunkCache: MacRelayChunkCache?
    private var token: String = ""
    private var videoExt: String = "mp4"
    private var videoSize: Int64 = 0
    private var activeHandlers: [UUID: MacDirectTCPRelayHandler] = [:]

    private lazy var proxySession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        cfg.httpMaximumConnectionsPerHost = 8
        return URLSession(configuration: cfg)
    }()

    private init() {}

    func start(upstreamURL: URL, fileSize: Int64, fileName: String, prefetchAheadCount: Int = 4) async throws -> URL {
        stop()
        guard fileSize > 0 else { return upstreamURL }

        let newToken = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
        let rawExt = (fileName as NSString).pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let ext = rawExt.isEmpty ? "mp4" : rawExt
        let upstream = loopbackURL(upstreamURL)

        let cache = MacRelayChunkCache(
            upstreamURL: upstream,
            totalSize: fileSize,
            session: proxySession,
            counters: counters,
            chunkSize: 4 * 1024 * 1024,
            maxCachedChunks: 12, // 48 MB LRU
            prefetchAheadCount: max(1, prefetchAheadCount)
        )

        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)

        let newListener = try NWListener(using: params)

        setState(listener: newListener, cache: cache, token: newToken, ext: ext, size: fileSize)
        counters.reset()

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { cont in
            let flag = MacResumeFlag()
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = newListener.port?.rawValue, flag.claim() {
                        cont.resume(returning: p)
                    }
                case .failed(let err):
                    if flag.claim() {
                        cont.resume(throwing: err)
                    }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleIncoming(conn)
            }
            newListener.start(queue: self.queue)
        }

        cache.prewarmInitialRegions()
        guard let url = URL(string: "http://127.0.0.1:\(boundPort)/stream/\(newToken)/video.\(ext)") else {
            stop()
            return upstreamURL
        }
        return url
    }

    func stop() {
        let old = takeState()
        old.listener?.cancel()
        old.handlers.forEach { $0.cancel() }
        old.cache?.stop()
        counters.reset()
    }

    private func setState(listener: NWListener, cache: MacRelayChunkCache, token: String, ext: String, size: Int64) {
        lock.withLock {
            self.listener = listener
            self.chunkCache = cache
            self.token = token
            self.videoExt = ext
            self.videoSize = size
        }
    }

    private func takeState() -> (listener: NWListener?, cache: MacRelayChunkCache?, handlers: [MacDirectTCPRelayHandler]) {
        lock.withLock {
            let handlers = Array(self.activeHandlers.values)
            self.activeHandlers.removeAll()
            let old = (self.listener, self.chunkCache, handlers)
            self.listener = nil
            self.chunkCache = nil
            self.token = ""
            self.videoSize = 0
            return old
        }
    }

    private func snapshot() -> (cache: MacRelayChunkCache?, token: String, ext: String, size: Int64) {
        lock.withLock {
            (chunkCache, token, videoExt, videoSize)
        }
    }

    private func loopbackURL(_ url: URL) -> URL {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              comps.host == "localhost" || comps.host == "127.0.0.1" else {
            return url
        }
        comps.host = "127.0.0.1"
        return comps.url ?? url
    }

    private func handleIncoming(_ conn: NWConnection) {
        let snap = snapshot()
        let handler = MacDirectTCPRelayHandler(
            connection: conn,
            token: snap.token,
            videoExt: snap.ext,
            videoSize: snap.size,
            chunkCache: snap.cache,
            subtitlePayloads: [],
            counters: counters,
            queue: queue,
            pathPrefix: "/stream/\(snap.token)/",
            onFinished: { [weak self] finishedID in
                guard let self else { return }
                _ = self.lock.withLock {
                    self.activeHandlers.removeValue(forKey: finishedID)
                }
            }
        )
        lock.withLock {
            activeHandlers[handler.id] = handler
        }
        handler.start()
    }
}
