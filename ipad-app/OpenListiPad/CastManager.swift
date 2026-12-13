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

// MARK: - On-Demand Token-Gated LAN HTTP Range Relay

final class LANMediaCastRelay {
    private var listener: NWListener?
    private let listenerQueue = DispatchQueue(label: "com.openlist.cast.relay.listener")
    private let stateLock = NSLock()
    private var activeHandlers: [UUID: RelayConnectionHandler] = [:]

    private(set) var boundPort: UInt16?
    private(set) var hostIP: String?
    private(set) var activeToken: String = ""
    private var currentItem: PlaybackItem?

    var relayBaseURL: String? {
        guard let hostIP, let boundPort, !activeToken.isEmpty else { return nil }
        return "http://\(hostIP):\(boundPort)"
    }

    func start(for item: PlaybackItem) async throws -> URL {
        guard let wifiIP = CastNetworkUtils.activeWiFiIPv4Address() else {
            throw OpenListError("未检测到有效的 Wi-Fi 局域网 IP，请先将 iPhone 连接到与电视相同的 Wi-Fi。")
        }

        if let listener, let port = boundPort, hostIP == wifiIP, listener.state == .ready {
            let newToken = Self.generateToken()
            stateLock.withLock {
                currentItem = item
                activeToken = newToken
            }
            return buildRelayURL(ip: wifiIP, port: port, token: newToken, item: item)
        }

        stop()

        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let newListener = try NWListener(using: params, on: .any)
        let newToken = Self.generateToken()

        stateLock.withLock {
            hostIP = wifiIP
            currentItem = item
            activeToken = newToken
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

        stateLock.withLock {
            boundPort = actualPort
        }

        return buildRelayURL(ip: wifiIP, port: actualPort, token: newToken, item: item)
    }

    func stop() {
        listener?.cancel()
        listener = nil

        stateLock.lock()
        let handlers = Array(activeHandlers.values)
        activeHandlers.removeAll()
        boundPort = nil
        currentItem = nil
        activeToken = ""
        stateLock.unlock()

        for handler in handlers {
            handler.cancel()
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = UUID()
        let handler = RelayConnectionHandler(
            id: id,
            connection: connection,
            snapshotProvider: { [weak self] in
                guard let self else { return (nil, "") }
                self.stateLock.lock()
                defer { self.stateLock.unlock() }
                return (self.currentItem, self.activeToken)
            },
            onFinished: { [weak self] finishedID in
                guard let self else { return }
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

    private func buildRelayURL(ip: String, port: UInt16, token: String, item: PlaybackItem) -> URL {
        let rawName = (item.videoPath as NSString).lastPathComponent
        let fileName = rawName.isEmpty ? item.title : rawName
        var comps = URLComponents()
        comps.scheme = "http"
        comps.host = ip
        comps.port = Int(port)
        comps.path = "/cast/\(token)/\(fileName)"
        return comps.url ?? URL(string: "http://\(ip):\(port)/cast/\(token)/video.mp4")!
    }

    private static func generateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }
}

private final class RelayConnectionHandler: NSObject, URLSessionDataDelegate {
    let id: UUID
    private let connection: NWConnection
    private let snapshotProvider: () -> (PlaybackItem?, String)
    private let onFinished: (UUID) -> Void

    private let ioQueue: DispatchQueue
    private let delegateQueue: OperationQueue
    private lazy var upstreamSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.waitsForConnectivity = false
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 7200
        return URLSession(configuration: config, delegate: self, delegateQueue: delegateQueue)
    }()

    private var upstreamTask: URLSessionDataTask?
    private var requestBuffer = Data()
    private var didStartUpstream = false
    private var isClosed = false
    private var requestMethod = "GET"
    private var targetItem: PlaybackItem?
    private var sentResponseHeaders = false
    private let sendSemaphore = DispatchSemaphore(value: 4)
    private var activeSendSlots = 0
    private let closeLock = NSLock()

    init(
        id: UUID,
        connection: NWConnection,
        snapshotProvider: @escaping () -> (PlaybackItem?, String),
        onFinished: @escaping (UUID) -> Void
    ) {
        self.id = id
        self.connection = connection
        self.snapshotProvider = snapshotProvider
        self.onFinished = onFinished
        self.ioQueue = DispatchQueue(label: "com.openlist.cast.conn.\(id.uuidString.prefix(8))")
        let opQueue = OperationQueue()
        opQueue.maxConcurrentOperationCount = 1
        opQueue.qualityOfService = .userInitiated
        self.delegateQueue = opQueue
        super.init()
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.cancel()
            default:
                break
            }
        }
        connection.start(queue: ioQueue)
        receiveNextHeaderChunk()
    }

    func cancel() {
        closeLock.lock()
        let alreadyClosed = isClosed
        isClosed = true
        let task = upstreamTask
        upstreamTask = nil
        let slotsToRelease = max(0, 4 - activeSendSlots)
        closeLock.unlock()

        if alreadyClosed { return }
        task?.cancel()
        for _ in 0..<(slotsToRelease + 8) {
            sendSemaphore.signal()
        }
        connection.cancel()
        upstreamSession.invalidateAndCancel()
        onFinished(id)
    }

    private func checkClosed() -> Bool {
        closeLock.lock()
        defer { closeLock.unlock() }
        return isClosed
    }

    private func receiveNextHeaderChunk() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, isComplete, error in
            guard let self, !self.checkClosed() else { return }
            if let data, !data.isEmpty {
                self.requestBuffer.append(data)
            }
            if let range = self.requestBuffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = self.requestBuffer.subdata(in: 0..<range.lowerBound)
                self.requestBuffer.removeAll(keepingCapacity: false)
                self.handleHTTPRequest(headerData)
                return
            }
            if self.requestBuffer.count > 65_536 {
                self.sendSimpleError(status: 400, reason: "Bad Request")
                return
            }
            if isComplete || error != nil {
                self.cancel()
                return
            }
            self.receiveNextHeaderChunk()
        }
    }

    private func handleHTTPRequest(_ headerData: Data) {
        guard !didStartUpstream else { return }
        didStartUpstream = true

        guard let headerString = String(data: headerData, encoding: .utf8) else {
            sendSimpleError(status: 400, reason: "Bad Request")
            return
        }
        let lines = headerString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimpleError(status: 400, reason: "Bad Request")
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimpleError(status: 400, reason: "Bad Request")
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        requestMethod = method

        guard method == "GET" || method == "HEAD" else {
            sendSimpleError(status: 405, reason: "Method Not Allowed")
            return
        }

        let (item, token) = snapshotProvider()
        guard let item, !token.isEmpty else {
            sendSimpleError(status: 503, reason: "Service Unavailable")
            return
        }

        let reqPath = rawTarget.split(separator: "?").first.map(String.init) ?? rawTarget
        guard reqPath.hasPrefix("/cast/\(token)/") else {
            sendSimpleError(status: 403, reason: "Forbidden")
            return
        }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = val
        }

        targetItem = item
        var upstreamRequest = URLRequest(url: item.videoURL)
        upstreamRequest.httpMethod = method
        upstreamRequest.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        if let rangeHeader = headers["range"] {
            upstreamRequest.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }

        let task = upstreamSession.dataTask(with: upstreamRequest)
        closeLock.lock()
        upstreamTask = task
        closeLock.unlock()
        task.resume()
    }

    private func sendSimpleError(status: Int, reason: String) {
        let body = "\(status) \(reason)\r\n"
        let header = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        connection.send(content: Data(header.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.cancel()
        })
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        var redirected = request
        if redirected.httpMethod == nil || redirected.httpMethod == "GET" && requestMethod == "HEAD" {
            redirected.httpMethod = requestMethod
        }
        completionHandler(redirected)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard !checkClosed() else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            sendSimpleError(status: 502, reason: "Bad Gateway")
            return
        }

        let status = http.statusCode
        let statusText = HTTPURLResponse.localizedString(forStatusCode: status).capitalized
        var headerLines = ["HTTP/1.1 \(status) \(statusText)"]

        let fallbackMime = CastNetworkUtils.mimeType(for: targetItem?.title ?? targetItem?.videoPath ?? "video.mp4")
        let upstreamType = http.value(forHTTPHeaderField: "Content-Type") ?? ""
        let resolvedType: String
        if upstreamType.isEmpty || upstreamType.lowercased().contains("octet-stream") {
            resolvedType = fallbackMime
        } else {
            resolvedType = upstreamType
        }
        headerLines.append("Content-Type: \(resolvedType)")
        headerLines.append("Accept-Ranges: bytes")
        headerLines.append("transferMode.dlna.org: Streaming")
        headerLines.append("contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000")

        if let contentRange = http.value(forHTTPHeaderField: "Content-Range") {
            headerLines.append("Content-Range: \(contentRange)")
        }
        if let contentLengthStr = http.value(forHTTPHeaderField: "Content-Length") {
            headerLines.append("Content-Length: \(contentLengthStr)")
        } else if response.expectedContentLength > 0 {
            headerLines.append("Content-Length: \(response.expectedContentLength)")
        } else if status == 200, let fileSize = targetItem?.fileSize, fileSize > 0 {
            headerLines.append("Content-Length: \(fileSize)")
        }
        headerLines.append("Connection: close")
        headerLines.append("")
        headerLines.append("")

        let headerBytes = Data(headerLines.joined(separator: "\r\n").utf8)
        sentResponseHeaders = true

        sendSemaphore.wait()
        guard !checkClosed() else {
            sendSemaphore.signal()
            completionHandler(.cancel)
            return
        }
        connection.send(content: headerBytes, isComplete: false, completion: .contentProcessed { [weak self] error in
            self?.sendSemaphore.signal()
            if error != nil {
                self?.cancel()
            }
        })

        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !checkClosed(), !data.isEmpty else { return }
        sendSemaphore.wait()
        guard !checkClosed() else {
            sendSemaphore.signal()
            return
        }
        connection.send(content: data, isComplete: false, completion: .contentProcessed { [weak self] error in
            self?.sendSemaphore.signal()
            if error != nil {
                self?.cancel()
            }
        })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !checkClosed() else { return }
        if !sentResponseHeaders, let error {
            let nsErr = error as NSError
            if nsErr.code != NSURLErrorCancelled {
                sendSimpleError(status: 502, reason: "Upstream Error")
            } else {
                cancel()
            }
            return
        }
        connection.send(content: nil, isComplete: true, completion: .contentProcessed { [weak self] _ in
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

            let locations = await Task.detached(priority: .userInitiated) {
                Self.runSSDPSweep(wifiIP: wifiIP, priorityHosts: bonjourHosts + recentHosts)
            }.value

            var resolved: [DLNADevice] = []
            for loc in locations {
                if Task.isCancelled { break }
                if let dev = await fetchAndParseDescription(locationURL: loc) {
                    if !resolved.contains(where: { $0.id == dev.id || $0.avTransportControlURL == dev.avTransportControlURL }) {
                        resolved.append(dev)
                    }
                }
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
        let types = ["_airplay._tcp", "_raop._tcp"]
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
    @Published var errorMessage: String?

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

    func startCasting(
        item: PlaybackItem,
        relayURL: URL,
        to device: DLNADevice,
        startAt: Double
    ) async throws {
        pollTask?.cancel()
        isConnecting = true
        errorMessage = nil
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
        let didl = """
        <DIDL-Lite xmlns="urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:upnp="urn:schemas-upnp-org:metadata-1-0/upnp/" xmlns:dlna="urn:schemas-dlna-org:metadata-1-0/"><item id="0" parentID="-1" restricted="1"><dc:title>\(escapedTitle)</dc:title><upnp:class>object.item.videoItem.movie</upnp:class><res protocolInfo="http-get:*:\(mime):DLNA.ORG_OP=01;DLNA.ORG_FLAGS=01700000000000000000000000000000">\(escapedURI)</res></item></DIDL-Lite>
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
        transportState = "PLAYING"
        isPaused = false

        if startAt >= 5 {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            await seek(to: startAt)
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

    func stop() async {
        pollTask?.cancel()
        pollTask = nil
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

    @State private var relay = LANMediaCastRelay()
    @State private var relayURL: URL?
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
                    dlna: dlna,
                    airplay: airplay,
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
            relayURL = try await relay.start(for: item)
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
        lastCastDeviceForRetry = device
        do {
            try await dlna.startCasting(item: item, relayURL: url, to: device, startAt: startAt)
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
        airplay.stop()
        await dlna.stop()
        relay.stop()
    }
}

// MARK: - Dedicated Cinema Cast Remote Control View

struct CastRemoteControlView: View {
    let item: PlaybackItem
    let relayURL: URL?
    @ObservedObject var dlna: DLNACastController
    @ObservedObject var airplay: AirPlayCastController
    @Binding var showDeviceSwitcher: Bool
    let onRetry: () -> Void
    let onSwitchToLocal: () -> Void
    let onEndCast: () -> Void

    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var pulseActive = false
    @State private var isBusyEnding = false

    private let quickSeekOffsets: [(label: String, seconds: Double)] = [
        ("-30s", -30),
        ("-15s", -15),
        ("+15s", 15),
        ("+30s", 30),
        ("+90s 跳片头", 90),
    ]

    private let airplayRates: [Float] = [0.75, 1.0, 1.25, 1.5, 2.0]

    private var isDLNA: Bool { dlna.activeDevice != nil }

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

    private var fileExt: String {
        ((item.videoPath as NSString).pathExtension).lowercased()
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

    private var fileSubtitle: String? {
        guard let meta = resolvedMetadata, let title = meta.title, !title.isEmpty, title != item.title else {
            return nil
        }
        return item.title
    }

    private var protocolBadgeText: String {
        isDLNA ? "DLNA" : "AirPlay"
    }

    private var deviceDisplayName: String {
        if let dev = dlna.activeDevice {
            return dev.friendlyName
        }
        return airplay.isExternalPlaybackActive ? "AirPlay 电视" : "等待选择 AirPlay 电视"
    }

    private var statusSummaryText: String {
        if let dev = dlna.activeDevice {
            return "\(dlna.statusDisplayText) · \(dev.host)"
        }
        if airplay.isExternalPlaybackActive {
            return isPaused ? "已暂停" : "AirPlay 隔空播放中"
        }
        return "点击卡片右侧 AirPlay 图标选择接收设备"
    }

    private var statusDotColor: Color {
        if isDLNA {
            if dlna.isConnecting { return .yellow }
            return isPaused ? .orange : .green
        }
        return airplay.isExternalPlaybackActive ? (isPaused ? .orange : .green) : .yellow
    }

    var body: some View {
        ZStack {
            atmosphericBackground

            ScrollView(showsIndicators: false) {
                VStack(spacing: 20) {
                    topBar
                    nowPlayingCard

                    if let error = activeError {
                        errorBanner(error)
                    }

                    timelineSection
                    transportSection

                    if let dev = dlna.activeDevice, dev.renderingControlURL != nil {
                        dlnaVolumeCard
                    }

                    bottomDock
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                pulseActive = true
            }
        }
    }

    // MARK: - Background

    private var atmosphericBackground: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.06, green: 0.09, blue: 0.16),
                        Color(red: 0.04, green: 0.05, blue: 0.09),
                        Color.black,
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                if let imagePath = resolvedMetadata?.backdrop_path ?? resolvedMetadata?.poster_path {
                    CachedRemoteImage(relativePath: imagePath, contentMode: .fill) {
                        Color.clear
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .blur(radius: 42)
                    .opacity(0.32)
                    .clipped()
                }

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.45),
                        Color.black.opacity(0.72),
                        Color.black.opacity(0.92),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusDotColor)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulseActive && !isPaused ? 1.25 : 0.9)
                    .opacity(pulseActive && !isPaused ? 1.0 : 0.75)

                Text(protocolBadgeText)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.16), in: Capsule())
                    .foregroundStyle(.white)

                Text(deviceDisplayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.1), in: Capsule())

            Spacer(minLength: 4)

            if isDLNA {
                Button {
                    triggerLightHaptic()
                    Task { await dlna.refreshNow() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
            }

            Button {
                triggerLightHaptic()
                showDeviceSwitcher = true
            } label: {
                Label("切换设备", systemImage: "tv.and.mediabox")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 8)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
        }
    }

    // MARK: - Now Playing Media Card

    private var nowPlayingCard: some View {
        HStack(alignment: .center, spacing: 14) {
            CachedRemoteImage(relativePath: resolvedMetadata?.poster_path, contentMode: .fill) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                    Image(systemName: "film.fill")
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(width: 56, height: 82)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(displayTitle)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)

                if let fileSubtitle {
                    Text(fileSubtitle)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }

                Text(statusSummaryText)
                    .font(.caption)
                    .foregroundStyle(statusDotColor)
                    .lineLimit(1)

                HStack(spacing: 8) {
                    if !fileExt.isEmpty {
                        Text(fileExt.uppercased())
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                    if item.fileSize > 0 {
                        Text(ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                    if let relayURL, let host = relayURL.host, let port = relayURL.port {
                        Label("\(host):\(port)", systemImage: "wifi")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                }
            }

            if !isDLNA {
                Spacer(minLength: 4)
                AirPlayRoutePickerView(tintColor: .white, activeTintColor: .systemGreen)
                    .frame(width: 38, height: 38)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            Text(message)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("重新推送") {
                triggerLightHaptic()
                onRetry()
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.red.opacity(0.22), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.red.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - Timeline & Quick Seek

    private var timelineSection: some View {
        let shownTime = isScrubbing ? scrubTime : currentTime
        let total = max(duration, 1)
        let remaining = max(0, duration - shownTime)

        return VStack(spacing: 12) {
            VStack(spacing: 6) {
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
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.78))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickSeekOffsets, id: \.label) { preset in
                        Button {
                            triggerLightHaptic()
                            seekBy(preset.seconds)
                        } label: {
                            Text(preset.label)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(Color.white.opacity(0.11), in: Capsule())
                        }
                    }
                }
            }
        }
        .padding(16)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Center Tactile Remote Controls

    private var transportSection: some View {
        HStack(spacing: 16) {
            // Restart from beginning
            Button {
                triggerLightHaptic()
                seekAbsolute(0)
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.1), in: Circle())
                    Text("重播")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                }
            }

            // Rewind 15s
            Button {
                triggerLightHaptic()
                seekBy(-15)
            } label: {
                Image(systemName: "gobackward.15")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.white.opacity(0.14), in: Circle())
            }

            // Hero Play / Pause
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                togglePlayPause()
            } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 74, height: 74)
                    .background(Color.white, in: Circle())
                    .shadow(color: .white.opacity(0.22), radius: 14, y: 4)
            }

            // Forward 15s
            Button {
                triggerLightHaptic()
                seekBy(15)
            } label: {
                Image(systemName: "goforward.15")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 54, height: 54)
                    .background(Color.white.opacity(0.14), in: Circle())
            }

            // Secondary right action: DLNA mute / AirPlay rate / Switch device
            if let dev = dlna.activeDevice, dev.renderingControlURL != nil {
                Button {
                    triggerLightHaptic()
                    Task { await dlna.toggleMute() }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: dlna.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(dlna.isMuted ? .orange : .white.opacity(0.88))
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1), in: Circle())
                        Text(dlna.isMuted ? "已静音" : "静音")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.65))
                    }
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
                    VStack(spacing: 4) {
                        Text(String(format: "%.2g×", airplay.playbackRate))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1), in: Circle())
                        Text("倍速")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            } else {
                Button {
                    triggerLightHaptic()
                    showDeviceSwitcher = true
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "tv.and.mediabox")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.1), in: Circle())
                        Text("换设备")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: - DLNA TV Volume Card

    private var dlnaVolumeCard: some View {
        HStack(spacing: 12) {
            Button {
                triggerLightHaptic()
                Task { await dlna.toggleMute() }
            } label: {
                Image(systemName: dlna.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.body)
                    .foregroundStyle(dlna.isMuted ? .orange : .white.opacity(0.85))
                    .frame(width: 28)
            }

            Button {
                triggerLightHaptic()
                Task { await dlna.stepVolume(by: -5) }
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
            }

            Slider(
                value: Binding(
                    get: { Double(dlna.volume) },
                    set: { dlna.volume = Int($0.rounded()) }
                ),
                in: 0...100,
                step: 2,
                onEditingChanged: { editing in
                    if !editing {
                        Task { await dlna.setVolume(dlna.volume) }
                    }
                }
            )
            .tint(.white)

            Button {
                triggerLightHaptic()
                Task { await dlna.stepVolume(by: 5) }
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.85))
            }

            Text("\(dlna.volume)%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 38, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Bottom Action Dock

    private var bottomDock: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    guard !isBusyEnding else { return }
                    isBusyEnding = true
                    triggerLightHaptic()
                    onSwitchToLocal()
                } label: {
                    Label("切回本机继续看", systemImage: "iphone.and.arrow.forward")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.white.opacity(0.18))
                .foregroundStyle(.white)
                .disabled(isBusyEnding)

                Button(role: .destructive) {
                    guard !isBusyEnding else { return }
                    isBusyEnding = true
                    triggerLightHaptic()
                    onEndCast()
                } label: {
                    Label("结束投屏", systemImage: "stop.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(isBusyEnding)
            }

            Text("手机屏幕已防休眠 · 请保持 OpenList 留在前台以维持局域网原画传输")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }

    // MARK: - Actions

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
