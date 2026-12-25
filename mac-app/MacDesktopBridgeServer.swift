import AppKit
import CoreImage.CIFilterBuiltins
import Foundation
import Network
import SwiftUI
import WebKit

// MARK: - Helper QR Services for Bridge API (Quark & 115 Cloud)

@MainActor
private final class MacBridgeQuarkQrService {
    private let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private var token = ""
    private var mountPath = "/Quark-Web"
    private var qrHtml = ""
    private var phase = "idle"
    private var message = ""
    private var nickname: String?

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 25
        return URLSession(configuration: cfg)
    }()

    func start(mountPath raw: String) async -> [String: Any] {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        self.mountPath = clean.isEmpty ? "/Quark-Web" : (clean.hasPrefix("/") ? clean : "/" + clean)
        phase = "loading"
        message = "正在获取夸克网盘登录二维码…"
        nickname = nil
        qrHtml = ""

        do {
            let reqID = UUID().uuidString.lowercased()
            let url = URL(string: "https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin?client_id=532&v=1.2&request_id=\(reqID)")!
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            req.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
            let (data, _) = try await session.data(for: req)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let status = (json?["status"] as? NSNumber)?.intValue ?? 0
            let dataObj = json?["data"] as? [String: Any]
            let members = dataObj?["members"] as? [String: Any]
            guard status == 2_000_000, let tok = members?["token"] as? String, !tok.isEmpty else {
                phase = "error"
                message = (json?["message"] as? String) ?? "获取夸克二维码失败。"
                return snapshot()
            }
            token = tok
            var comps = URLComponents(string: "https://su.quark.cn/4_eMHBJ")!
            comps.queryItems = [
                URLQueryItem(name: "token", value: tok),
                URLQueryItem(name: "client_id", value: "532"),
                URLQueryItem(name: "ssb", value: "weblogin"),
                URLQueryItem(name: "uc_param_str", value: ""),
                URLQueryItem(name: "uc_biz_str", value: "S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0"),
            ]
            qrHtml = MacBridgeQRRenderer.htmlImgTag(for: comps.url!.absoluteString)
            phase = "waiting"
            message = "请使用手机「夸克 App」扫码并确认登录"
        } catch {
            phase = "error"
            message = error.localizedDescription
        }
        return snapshot()
    }

    func poll() async -> [String: Any] {
        guard phase == "waiting", !token.isEmpty else { return snapshot() }
        do {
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
            let (data, _) = try await session.data(for: req)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let status = (json?["status"] as? NSNumber)?.intValue ?? 0
            if status == 50_004_001 { return snapshot() }
            if status == 50_004_002 {
                phase = "expired"
                message = "二维码已过期，请点击刷新。"
                return snapshot()
            }
            if status == 2_000_000,
               let st = ((json?["data"] as? [String: Any])?["members"] as? [String: Any])?["service_ticket"] as? String,
               !st.isEmpty {
                phase = "exchanging"
                message = "已扫码确认，正在获取 Cookie 并更新 OpenList 存储…"
                let (cookie, nick) = try await exchangeTicket(st)
                nickname = nick
                try await saveQuarkStorage(cookie: cookie)
                phase = "success"
                message = nick.map { "欢迎 \($0)！夸克存储 \(mountPath) 已更新并同步！" } ?? "夸克存储 \(mountPath) 已更新并同步！"
                return snapshot()
            }
            phase = "error"
            message = (json?["message"] as? String) ?? "轮询异常（\(status)）"
        } catch {
            phase = "error"
            message = error.localizedDescription
        }
        return snapshot()
    }

    private func exchangeTicket(_ st: String) async throws -> (String, String?) {
        var cookieMap: [String: String] = [:]
        func merge(_ resp: URLResponse, url: URL) {
            guard let http = resp as? HTTPURLResponse,
                  let fields = http.allHeaderFields as? [String: String] else { return }
            for c in HTTPCookie.cookies(withResponseHeaderFields: fields, for: url) {
                if !c.name.isEmpty { cookieMap[c.name] = c.value }
            }
        }
        func reqGet(_ url: URL) async throws -> Data {
            var r = URLRequest(url: url, timeoutInterval: 20)
            r.setValue(ua, forHTTPHeaderField: "User-Agent")
            r.setValue("https://pan.quark.cn/", forHTTPHeaderField: "Referer")
            r.setValue("https://pan.quark.cn", forHTTPHeaderField: "Origin")
            if !cookieMap.isEmpty {
                r.setValue(cookieMap.map { "\($0.key)=\($0.value)" }.joined(separator: "; "), forHTTPHeaderField: "Cookie")
            }
            let (d, resp) = try await session.data(for: r)
            merge(resp, url: url)
            return d
        }
        _ = try? await reqGet(URL(string: "https://pan.quark.cn/list")!)
        var infoComps = URLComponents(string: "https://pan.quark.cn/account/info")!
        infoComps.queryItems = [URLQueryItem(name: "st", value: st), URLQueryItem(name: "lw", value: "scan")]
        let infoData = try await reqGet(infoComps.url!)
        let infoObj = try? JSONSerialization.jsonObject(with: infoData) as? [String: Any]
        if let success = infoObj?["success"] as? Bool, !success {
            throw NSError(domain: "QuarkQR", code: 2, userInfo: [NSLocalizedDescriptionKey: (infoObj?["msg"] as? String) ?? "夸克票据兑换失败。"])
        }
        let nick = (infoObj?["data"] as? [String: Any])?["nickname"] as? String
        _ = try? await reqGet(URL(string: "https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc&uc_param_str=")!)
        _ = try? await reqGet(URL(string: "https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home")!)
        _ = try? await reqGet(URL(string: "https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid=0&_page=1&_size=1&_fetch_total=1&_fetch_sub_dirs=0&_sort=file_type:asc,updated_at:desc")!)
        guard cookieMap["__pus"] != nil || cookieMap["__puus"] != nil else {
            throw NSError(domain: "QuarkQR", code: 3, userInfo: [NSLocalizedDescriptionKey: "未捕获到夸克 Cookie，请刷新重试。"])
        }
        let finalCookie = cookieMap.keys.sorted().map { "\($0)=\(cookieMap[$0] ?? "")" }.joined(separator: "; ")
        return (finalCookie, nick)
    }

    private func saveQuarkStorage(cookie: String) async throws {
        let store = MacMediaLibraryStore.shared
        await store.loadStorages()
        if let existing = store.storages.first(where: { $0.mountPath == mountPath }) {
            try await store.updateQuarkCookie(existing, newCookie: cookie)
        } else {
            try await store.addQuarkStorage(mountPath: mountPath, cookie: cookie)
        }
    }

    func snapshot() -> [String: Any] {
        [
            "phase": phase,
            "message": message,
            "qrSvg": qrHtml,
            "nickname": nickname ?? NSNull(),
            "mountPath": mountPath,
        ]
    }
}

@MainActor
private final class MacBridge115QrService {
    private let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private let allowedSources: Set<String> = ["tv", "alipaymini", "wechatmini", "linux", "web"]
    private var pollTask: Task<Void, Never>?
    private var sessionSeq: Int64 = 0
    private var mountPath = "/115-Cloud"
    private var source = "tv"
    private var qrHtml = ""
    private var phase = "idle"
    private var message = ""
    private var nickname: String?

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 40
        cfg.timeoutIntervalForResource = 50
        return URLSession(configuration: cfg)
    }()

    func start(mountPath rawMount: String, source rawSource: String) async -> [String: Any] {
        stop()
        sessionSeq += 1
        let mySeq = sessionSeq
        let cleanMount = normalizeMount(rawMount)
        let cleanSource = normalizeSource(rawSource)
        self.mountPath = cleanMount
        self.source = cleanSource
        self.qrHtml = ""
        self.phase = "loading"
        self.message = "正在获取 115 网盘登录二维码…"
        self.nickname = nil

        do {
            var req = URLRequest(url: URL(string: "https://qrcodeapi.115.com/api/1.0/web/1.0/token")!, timeoutInterval: 15)
            req.setValue(ua, forHTTPHeaderField: "User-Agent")
            let (data, _) = try await session.data(for: req)
            guard sessionSeq == mySeq else { return snapshot() }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  isStateOK(json),
                  let body = json["data"] as? [String: Any],
                  let uid = body["uid"] as? String, !uid.isEmpty,
                  let sign = body["sign"] as? String, !sign.isEmpty,
                  let qrcode = body["qrcode"] as? String, !qrcode.isEmpty else {
                phase = "error"
                message = "获取 115 登录二维码失败。"
                return snapshot()
            }
            let timeStr = (body["time"] as? String) ?? (body["time"] as? NSNumber)?.stringValue ?? ""
            guard !timeStr.isEmpty else {
                phase = "error"
                message = "115 二维码缺少时间戳。"
                return snapshot()
            }
            qrHtml = MacBridgeQRRenderer.htmlImgTag(for: qrcode)
            phase = "qr"
            message = "请使用 115 App 扫描二维码"

            pollTask = Task { [weak self] in
                await self?.runPollLoop(seq: mySeq, uid: uid, time: timeStr, sign: sign, mountPath: cleanMount, source: cleanSource)
            }
        } catch {
            if sessionSeq == mySeq {
                phase = "error"
                message = "获取 115 二维码失败：\(error.localizedDescription)"
            }
        }
        return snapshot()
    }

    func stop() {
        sessionSeq += 1
        pollTask?.cancel()
        pollTask = nil
    }

    func saveManual(mountPath rawMount: String, cookie rawCookie: String, source rawSource: String) async throws -> [String: Any] {
        let cleanMount = normalizeMount(rawMount)
        let cleanSource = normalizeSource(rawSource)
        let cleanCookie = rawCookie.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: ";"))
        guard !cleanCookie.isEmpty else {
            throw NSError(domain: "OneOneFiveQR", code: 1, userInfo: [NSLocalizedDescriptionKey: "请先粘贴有效的 115 Cookie。"])
        }
        try await persist115Storage(mountPath: cleanMount, cookie: cleanCookie, source: cleanSource)
        mountPath = cleanMount
        source = cleanSource
        phase = "success"
        message = "115 存储 \(cleanMount) 已通过 Cookie 更新并同步！"
        return snapshot()
    }

    private func runPollLoop(seq: Int64, uid: String, time: String, sign: String, mountPath: String, source: String) async {
        var comps = URLComponents(string: "https://qrcodeapi.115.com/get/status/")!
        comps.queryItems = [
            URLQueryItem(name: "uid", value: uid),
            URLQueryItem(name: "time", value: time),
            URLQueryItem(name: "sign", value: sign),
        ]
        let deadline = Date().addingTimeInterval(300)
        while !Task.isCancelled && sessionSeq == seq && Date() < deadline {
            do {
                var req = URLRequest(url: comps.url!, timeoutInterval: 35)
                req.setValue(ua, forHTTPHeaderField: "User-Agent")
                req.setValue("https://115.com/", forHTTPHeaderField: "Referer")
                let data: Data
                do {
                    (data, _) = try await session.data(for: req)
                } catch let urlErr as URLError where urlErr.code == .timedOut {
                    continue
                }
                guard sessionSeq == seq && !Task.isCancelled else { return }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let code = (json["code"] as? NSNumber)?.intValue ?? 0
                if !isStateOK(json) || code == 40199002 {
                    phase = "expired"
                    message = "二维码已过期或已取消，请点击刷新重试。"
                    return
                }
                let body = json["data"] as? [String: Any]
                let status = (body?["status"] as? NSNumber)?.intValue
                guard let status else {
                    phase = "qr"
                    message = "请使用 115 App 扫描二维码"
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                if status == 0 {
                    phase = "qr"
                    message = "请使用 115 App 扫描二维码"
                    try? await Task.sleep(nanoseconds: 500_000_000)
                } else if status == 1 {
                    phase = "scanned"
                    message = "已扫码，请在 115 App 上点击确认登录"
                    try? await Task.sleep(nanoseconds: 800_000_000)
                } else if status == 2 {
                    phase = "exchanging"
                    message = "已确认登录，正在获取凭证并保存存储…"
                    let (cookie, nick) = try await exchangeCookie(uid: uid, source: source)
                    guard sessionSeq == seq && !Task.isCancelled else { return }
                    try await persist115Storage(mountPath: mountPath, cookie: cookie, source: source)
                    nickname = nick
                    phase = "success"
                    message = nick.map { "欢迎 \($0)！115 存储 \(mountPath) 已更新并同步！" } ?? "115 存储 \(mountPath) 已更新并同步！"
                    return
                } else if status == -1 || status == -2 {
                    phase = "expired"
                    message = "二维码已过期或已取消，请点击刷新重试。"
                    return
                } else {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            } catch {
                if sessionSeq == seq && !Task.isCancelled {
                    phase = "error"
                    message = "115 登录轮询异常：\(error.localizedDescription)"
                }
                return
            }
        }
        if sessionSeq == seq && !Task.isCancelled {
            phase = "expired"
            message = "二维码已超时过期，请点击刷新重试。"
        }
    }

    private func exchangeCookie(uid: String, source: String) async throws -> (String, String?) {
        let url = URL(string: "https://passportapi.115.com/app/1.0/\(source)/1.0/login/qrcode")!
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        req.setValue("https://115.com", forHTTPHeaderField: "Origin")
        req.setValue("https://115.com/", forHTTPHeaderField: "Referer")
        let enc = uid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? uid
        req.httpBody = Data("account=\(enc)".utf8)

        let (data, response) = try await session.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], isStateOK(json) else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            throw NSError(domain: "OneOneFiveQR", code: 2, userInfo: [NSLocalizedDescriptionKey: msg ?? "115 登录票据兑换失败。"])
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
        if cookieMap.isEmpty, let httpResp = response as? HTTPURLResponse,
           let fields = httpResp.allHeaderFields as? [String: String], let respURL = httpResp.url {
            for c in HTTPCookie.cookies(withResponseHeaderFields: fields, for: respURL) {
                if !c.name.isEmpty && !c.value.isEmpty { cookieMap[c.name] = c.value }
            }
        }
        let upper = Set(cookieMap.keys.map { $0.uppercased() })
        guard upper.contains("UID"), upper.contains("CID"), upper.contains("SEID") else {
            throw NSError(domain: "OneOneFiveQR", code: 3, userInfo: [NSLocalizedDescriptionKey: "未获取到完整的 115 Cookie（缺少 UID/CID/SEID）。"])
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

    private func persist115Storage(mountPath: String, cookie: String, source: String) async throws {
        let store = MacMediaLibraryStore.shared
        await store.loadStorages()
        if let existing = store.storages.first(where: { $0.mountPath == mountPath }) {
            try await store.update115Cookie(existing, newCookie: cookie, source: source)
        } else {
            try await store.add115Storage(mountPath: mountPath, cookie: cookie, source: source)
        }
    }

    private func isStateOK(_ obj: [String: Any]) -> Bool {
        if let b = obj["state"] as? Bool { return b }
        if let i = obj["state"] as? Int { return i == 1 }
        if let n = obj["state"] as? NSNumber { return n.intValue == 1 }
        if let s = obj["state"] as? String { return s == "1" || s.lowercased() == "true" }
        return false
    }

    private func normalizeMount(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "/115-Cloud" }
        let s = t.hasPrefix("/") ? t : "/" + t
        return s.count > 1 ? s.trimmingCharacters(in: CharacterSet(charactersIn: "/")).precomposedStringWithCanonicalMapping.replacingOccurrences(of: "", with: "").isEmpty ? "/" : "/" + s.trimmingCharacters(in: CharacterSet(charactersIn: "/")) : s
    }

    private func normalizeSource(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allowedSources.contains(s) ? s : "tv"
    }

    func snapshot() -> [String: Any] {
        [
            "phase": phase,
            "message": message,
            "qrSvg": qrHtml,
            "nickname": nickname ?? NSNull(),
            "mountPath": mountPath,
            "source": source,
        ]
    }
}

private enum MacBridgeQRRenderer {
    static func htmlImgTag(for content: String) -> String {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return "" }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let ctx = CIContext()
        guard let cg = ctx.createCGImage(scaled, from: scaled.extent) else { return "" }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let png = rep.representation(using: .png, properties: [:]) else { return "" }
        return "<img src=\"data:image/png;base64,\(png.base64EncodedString())\" alt=\"QR\" />"
    }
}

// MARK: - Loopback HTTP Server Bridging Obsidian Cinema Frontend to Native Mac Engines

@MainActor
final class MacDesktopBridgeServer: ObservableObject {
    static let shared = MacDesktopBridgeServer()

    @Published private(set) var baseURL: URL?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "local.openlist.macos.ui-bridge", qos: .userInitiated)
    private let openListOrigin = URL(string: "http://127.0.0.1:5244")!
    private let discovery = MacDLNADiscoveryEngine()
    private let castController = MacDLNACastController()
    private let quarkQr = MacBridgeQuarkQrService()
    private let oofQr = MacBridge115QrService()
    private var activeCastTitle = ""
    private var activeCastItem: MacCastItem?
    private var cachedDirItems: [String: [[String: Any]]] = [:]

    private init() {}

    private var wwwRootURL: URL {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("wwwroot"),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("index.html").path) {
            return res
        }
        return URL(fileURLWithPath: "/Users/ihatetheworld/Documents/Codex/2026-11-19/w/work/openlist-setup/windows-app/wwwroot")
    }

    func start() async throws -> URL {
        if let baseURL, listener != nil { return baseURL }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let newListener = try NWListener(using: params)
        self.listener = newListener

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            let resumed = MacBridgeResumeOnce()
            newListener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if let p = newListener.port?.rawValue, resumed.claim() {
                        cont.resume(returning: p)
                    }
                case .failed(let err):
                    if resumed.claim() { cont.resume(throwing: err) }
                default:
                    break
                }
            }
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            newListener.start(queue: self.queue)
        }
        let url = URL(string: "http://127.0.0.1:\(port)")!
        self.baseURL = url
        return url
    }

    func stop() {
        oofQr.stop()
        castController.stopCasting()
        discovery.stopDiscovery()
        listener?.cancel()
        listener = nil
        baseURL = nil
    }

    nonisolated private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTPRequest(conn, buffer: Data())
    }

    nonisolated private func receiveHTTPRequest(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { conn.cancel(); return }
            if let error {
                _ = error
                conn.cancel()
                return
            }
            var acc = buffer
            if let data, !data.isEmpty {
                acc.append(data)
            }
            if let sep = acc.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = acc[..<sep.lowerBound]
                let headerStr = String(data: headerData, encoding: .utf8) ?? ""
                var contentLength = 0
                for line in headerStr.split(separator: "\r\n").dropFirst() {
                    let parts = line.split(separator: ":", maxSplits: 1)
                    if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces).lowercased() == "content-length" {
                        contentLength = Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0
                    }
                }
                let bodyStart = sep.upperBound
                if acc.count - bodyStart >= contentLength || isComplete {
                    let bodyData = acc[bodyStart..<min(acc.count, bodyStart + contentLength)]
                    let req = ParsedHTTPRequest.parse(headerStr: headerStr, body: Data(bodyData))
                    Task { @MainActor in
                        let resp = await self.routeRequest(req)
                        self.sendHTTPResponse(conn, response: resp)
                    }
                    return
                }
            } else if isComplete {
                conn.cancel()
                return
            }
            self.receiveHTTPRequest(conn, buffer: acc)
        }
    }

    nonisolated private func sendHTTPResponse(_ conn: NWConnection, response: HTTPResponseData) {
        var header = "HTTP/1.1 \(response.status) \(response.reason)\r\n"
        header += "Content-Type: \(response.contentType)\r\n"
        header += "Cache-Control: \(response.cacheControl)\r\n"
        header += "Content-Length: \(response.body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        var out = Data(header.utf8)
        out.append(response.body)
        conn.send(content: out, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    private func routeRequest(_ req: ParsedHTTPRequest) async -> HTTPResponseData {
        do {
            if req.path.lowercased().hasPrefix("/api/win/") {
                return try await handleAPI(req)
            }
            return serveStatic(req.path)
        } catch {
            return .json(500, ["error": error.localizedDescription])
        }
    }

    private func handleAPI(_ req: ParsedHTTPRequest) async throws -> HTTPResponseData {
        let route = req.path.lowercased()
        let method = req.method
        let backend = MacBackendController.shared
        let store = MacMediaLibraryStore.shared
        let sync = MacCloudSyncManager.shared
        let metaStore = MacMediaMetadataStore.shared

        switch route {
        case "/api/win/status":
            let iinaReady = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.colliderli.iina") != nil
            return .json(200, [
                "platform": "macos",
                "playerName": "IINA",
                "backendReady": backend.isReady,
                "backendError": backend.startupError ?? NSNull(),
                "openlistUrl": openListOrigin.absoluteString,
                "mpvReady": iinaReady,
                "sync": sync.localStateSnapshotForBridge(),
                "cast": castStateSnapshot(),
            ])

        case "/api/win/list":
            let dir = req.query["path"] ?? "/"
            let refresh = req.query["refresh"]?.lowercased() == "true"
            let entries = try await store.listDirectory(path: dir, forceRefresh: refresh)
            let items: [[String: Any]] = entries.map { e in
                [
                    "name": e.name,
                    "path": e.path,
                    "size": e.size,
                    "isDir": e.isDir,
                    "isVideo": e.isVideo,
                    "modified": e.modified,
                ]
            }
            cachedDirItems[MacCloudSyncManager.normalizeLibraryPath(dir)] = items
            return .json(200, ["path": dir, "items": items])

        case "/api/win/search":
            let kw = (req.query["q"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let parent = req.query["parent"] ?? "/"
            let deep = req.query["deep"]?.lowercased() == "true"
            let results = await multiTierSearch(keyword: kw, parent: parent, deep: deep)
            return .json(200, ["results": results])

        case "/api/win/history/delete" where method == "POST":
            let body = req.jsonBody()
            sync.removePlaybackProgress(path: body["path"] as? String ?? "")
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/history/clear" where method == "POST":
            sync.clearAllPlaybackProgress()
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/meta/cache":
            var dict: [String: Any] = [:]
            for (k, v) in metaStore.itemsByPath {
                if let obj = Self.encodableToJSONObject(v) {
                    dict[k] = obj
                }
            }
            return .json(200, dict)

        case "/api/win/meta/scrape" where method == "POST":
            let body = req.jsonBody()
            let itemPath = body["path"] as? String ?? ""
            let name = body["name"] as? String ?? ""
            let isDir = body["isDir"] as? Bool ?? false
            let force = body["force"] as? Bool ?? false
            let parentName = body["parentName"] as? String
            let parentType = body["parentType"] as? String
            let parentCid = body["parentCollectionId"] as? Int

            var children: [String] = []
            if isDir, let entries = try? await store.listDirectory(path: itemPath, forceRefresh: false) {
                children.append(contentsOf: entries.prefix(8).map(\.name))
                let subDirs = entries.filter(\.isDir)
                if entries.count <= 2, subDirs.count == 1,
                   let grand = try? await store.listDirectory(path: subDirs[0].path, forceRefresh: false) {
                    children.append(contentsOf: grand.prefix(4).map(\.name))
                }
            }
            let meta = await metaStore.scrapeForBridge(
                path: itemPath,
                name: name,
                isDir: isDir,
                children: children,
                force: force,
                parentName: parentName,
                parentType: parentType,
                parentCollectionId: parentCid
            )
            return .json(200, [
                "path": MacCloudSyncManager.normalizeLibraryPath(itemPath),
                "meta": meta.flatMap(Self.encodableToJSONObject) ?? NSNull(),
            ])

        case "/api/win/meta/search":
            let q = req.query["q"] ?? ""
            let list = (try? await metaStore.searchCandidates(query: q)) ?? []
            let encoded = list.compactMap(Self.encodableToJSONObject)
            return .json(200, ["results": encoded])

        case "/api/win/meta/rematch" where method == "POST":
            let body = req.jsonBody()
            let itemPath = body["path"] as? String ?? ""
            let mediaType = body["mediaType"] as? String ?? "movie"
            let tmdbId = (body["tmdbId"] as? NSNumber)?.intValue ?? 0
            try await metaStore.rematch(path: itemPath, mediaType: mediaType, tmdbId: tmdbId)
            let updated = metaStore.metadata(for: itemPath)
            return .json(200, [
                "ok": updated != nil,
                "meta": updated.flatMap(Self.encodableToJSONObject) ?? NSNull(),
            ])

        case "/api/win/poster":
            let rel = req.query["path"] ?? ""
            guard let (bytes, ct) = await MacPosterImageCache.shared.loadData(relativePath: rel, baseURL: sync.serverURL) else {
                return HTTPResponseData(status: 404, reason: "Not Found", contentType: "text/plain", cacheControl: "no-store", body: Data())
            }
            return HTTPResponseData(status: 200, reason: "OK", contentType: ct, cacheControl: "public, max-age=86400", body: bytes)

        case "/api/win/play" where method == "POST":
            let body = req.jsonBody()
            var itemPath = body["path"] as? String ?? ""
            let isDir = body["isDir"] as? Bool ?? false
            if isDir {
                let entries = try await store.listDirectory(path: itemPath, forceRefresh: false)
                guard let biggest = entries.filter(\.isVideo).max(by: { $0.size < $1.size }) else {
                    return .json(400, ["error": "该目录下未找到可播放视频文件。"])
                }
                itemPath = biggest.path
            }
            try await backend.launchVideoInIINA(path: itemPath)
            return .json(200, [
                "ok": true,
                "title": (itemPath as NSString).lastPathComponent,
                "subtitleCount": 0,
            ])

        case "/api/win/library-folders" where method == "POST":
            let body = req.jsonBody()
            let folders = body["folders"] as? [String] ?? []
            sync.setLibraryFolders(folders)
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/sync/now" where method == "POST":
            try await sync.syncNow(mode: .merge)
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/sync/login" where method == "POST":
            let body = req.jsonBody()
            let srv = body["serverURL"] as? String ?? MacCloudSyncManager.defaultServerURL
            let em = body["email"] as? String ?? ""
            let pw = body["password"] as? String ?? ""
            let reg = body["register"] as? Bool ?? false
            if reg {
                try await sync.register(serverURL: srv, email: em, password: pw)
            } else {
                try await sync.login(serverURL: srv, email: em, password: pw)
            }
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/sync/logout" where method == "POST":
            await sync.logout()
            return .json(200, sync.localStateSnapshotForBridge())

        case "/api/win/sync/devices":
            await sync.refreshDevices()
            let arr = sync.devices.compactMap(Self.encodableToJSONObject)
            return .json(200, ["devices": arr])

        case "/api/win/storages":
            let data = try await fetchOpenListStoragesJSON()
            return .json(200, data)

        case "/api/win/quark/start" where method == "POST":
            let body = req.jsonBody()
            return .json(200, await quarkQr.start(mountPath: body["mountPath"] as? String ?? "/Quark-Web"))

        case "/api/win/quark/poll":
            return .json(200, await quarkQr.poll())

        case "/api/win/115/start" where method == "POST":
            let body = req.jsonBody()
            let res = await oofQr.start(
                mountPath: body["mountPath"] as? String ?? "/115-Cloud",
                source: body["source"] as? String ?? "tv"
            )
            return .json(200, res)

        case "/api/win/115/poll":
            return .json(200, oofQr.snapshot())

        case "/api/win/115/stop" where method == "POST":
            oofQr.stop()
            return .json(200, oofQr.snapshot())

        case "/api/win/115/cookie" where method == "POST":
            let body = req.jsonBody()
            let res = try await oofQr.saveManual(
                mountPath: body["mountPath"] as? String ?? "/115-Cloud",
                cookie: body["cookie"] as? String ?? "",
                source: body["source"] as? String ?? "tv"
            )
            return .json(200, res)

        case "/api/win/cast/state":
            return .json(200, castStateSnapshot())

        case "/api/win/cast/scan" where method == "POST":
            discovery.startDiscovery()
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            return .json(200, ["devices": serializedCastDevices(), "state": castStateSnapshot()])

        case "/api/win/cast/manual" where method == "POST":
            let body = req.jsonBody()
            let host = body["host"] as? String ?? ""
            let dev = await discovery.connectDirectHost(host)
            let devDict: Any = dev.map { Self.castDeviceDict($0) } ?? NSNull()
            return .json(200, ["device": devDict, "state": castStateSnapshot()])

        case "/api/win/cast/start" where method == "POST":
            let body = req.jsonBody()
            var itemPath = body["path"] as? String ?? ""
            let isDir = body["isDir"] as? Bool ?? false
            let devId = body["deviceId"] as? String ?? ""
            if isDir {
                let entries = try await store.listDirectory(path: itemPath, forceRefresh: false)
                guard let biggest = entries.filter(\.isVideo).max(by: { $0.size < $1.size }) else {
                    return .json(400, ["error": "该目录下未找到可投屏视频文件。"])
                }
                itemPath = biggest.path
            }
            guard let dev = discovery.devices.first(where: { $0.id == devId }) else {
                return .json(404, ["error": "未找到所选投屏设备。"])
            }
            let item = try await backend.resolveCastItem(at: itemPath)
            activeCastItem = item
            activeCastTitle = item.title
            await castController.startCasting(item: item, to: dev)
            return .json(200, castStateSnapshot())

        case "/api/win/cast/control" where method == "POST":
            let body = req.jsonBody()
            let action = body["action"] as? String ?? ""
            switch action {
            case "toggle": castController.togglePlayPause()
            case "seek": castController.seek(to: (body["seconds"] as? NSNumber)?.doubleValue ?? 0)
            case "volume": castController.setVolume((body["volume"] as? NSNumber)?.doubleValue ?? 50)
            case "mute": castController.setVolume(castController.isMuted ? max(15, castController.volume) : 0)
            case "track":
                castController.selectTrack(
                    type: body["type"] as? String ?? "text",
                    index: (body["index"] as? NSNumber)?.intValue ?? -1
                )
            case "stop":
                castController.stopCasting()
                activeCastItem = nil
                activeCastTitle = ""
            case "switchLocal":
                let pos = castController.currentTime
                let path = activeCastItem?.videoPath ?? ""
                castController.stopCasting()
                activeCastItem = nil
                activeCastTitle = ""
                if !path.isEmpty {
                    try await backend.launchVideoInIINA(path: path, startAt: pos >= 3 ? pos : nil)
                }
                return .json(200, ["ok": true, "position": pos])
            default: break
            }
            return .json(200, castStateSnapshot())

        case "/api/win/open-external" where method == "POST":
            let body = req.jsonBody()
            if let str = body["url"] as? String, let url = URL(string: str) {
                NSWorkspace.shared.open(url)
            } else {
                NSWorkspace.shared.open(openListOrigin)
            }
            return .json(200, ["ok": true])

        default:
            return .json(404, ["error": "Unknown route: \(req.path)"])
        }
    }

    private func multiTierSearch(keyword: String, parent: String, deep: Bool) async -> [[String: Any]] {
        let kw = keyword.lowercased()
        guard !kw.isEmpty else { return [] }
        var hits: [String: (Int, [String: Any])] = [:]

        func upsert(_ path: String, name: String, isDir: Bool, size: Int64, score: Int) {
            let norm = MacCloudSyncManager.normalizeLibraryPath(path)
            if let cur = hits[norm], cur.0 >= score { return }
            hits[norm] = (score, [
                "path": norm,
                "name": name,
                "is_dir": isDir,
                "isVideo": !isDir && MacBackendController.isVideo(name),
                "size": size,
            ])
        }

        for (normPath, meta) in MacMediaMetadataStore.shared.itemsByPath {
            let name = (normPath as NSString).lastPathComponent
            let t = (meta.title ?? "").lowercased()
            let o = (meta.original_title ?? "").lowercased()
            let y = (meta.year ?? "").lowercased()
            let d = (meta.director ?? "").lowercased()
            let ov = (meta.overview ?? "").lowercased()
            let castHit = (meta.cast ?? []).contains { $0.name.lowercased().contains(kw) }
            var score = 0
            if t == kw || name.lowercased() == kw { score = 1000 }
            else if t.hasPrefix(kw) { score = 880 }
            else if t.contains(kw) { score = 740 }
            else if o.contains(kw) { score = 660 }
            else if name.lowercased().contains(kw) { score = 620 }
            else if castHit { score = 520 }
            else if d.contains(kw) { score = 480 }
            else if y.contains(kw) { score = 440 }
            else if ov.contains(kw) { score = 360 }
            else if normPath.lowercased().contains(kw) { score = 260 }
            if score > 0 { upsert(normPath, name: name, isDir: true, size: 0, score: score) }
        }

        for items in cachedDirItems.values {
            for it in items {
                guard let name = it["name"] as? String, let path = it["path"] as? String else { continue }
                if name.lowercased().contains(kw) {
                    upsert(
                        path,
                        name: name,
                        isDir: it["isDir"] as? Bool ?? false,
                        size: (it["size"] as? NSNumber)?.int64Value ?? 0,
                        score: 560
                    )
                }
            }
        }

        if deep, let client = try? await OpenListClient.connect(MacBackendController.shared.session) {
            if let remote = try? await searchOpenListFS(token: client.token, keywords: keyword, parent: parent) {
                for r in remote {
                    let rp = r.parent.trimmingCharacters(in: .whitespacesAndNewlines)
                    let base = (rp.isEmpty || rp == "/") ? "" : (rp.hasPrefix("/") ? rp : "/" + rp).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let full = (base.isEmpty ? "" : "/" + base) + "/" + r.name
                    upsert(full, name: r.name, isDir: r.is_dir, size: r.size ?? 0, score: r.name.lowercased().contains(kw) ? 600 : 400)
                }
            }
        }

        return hits.values.sorted { $0.0 > $1.0 }.prefix(40).map(\.1)
    }

    private struct SearchRow: Decodable {
        let parent: String
        let name: String
        let is_dir: Bool
        let size: Int64?
    }

    private func searchOpenListFS(token: String, keywords: String, parent: String) async throws -> [SearchRow] {
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/fs/search"), timeoutInterval: 10)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(token, forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "parent": parent.isEmpty ? "/" : parent,
            "keywords": keywords,
            "scope": 0,
            "page": 1,
            "per_page": 60,
            "password": "",
        ])
        let (data, _) = try await MacBackendController.shared.session.data(for: req)
        struct Resp: Decodable { let data: Page?; struct Page: Decodable { let content: [SearchRow]? } }
        return (try? JSONDecoder().decode(Resp.self, from: data).data?.content) ?? []
    }

    private func fetchOpenListStoragesJSON() async throws -> [String: Any] {
        let client = try await OpenListClient.connect(MacBackendController.shared.session)
        var req = URLRequest(url: openListOrigin.appendingPathComponent("api/admin/storage/list"), timeoutInterval: 15)
        req.httpMethod = "GET"
        req.setValue(client.token, forHTTPHeaderField: "Authorization")
        let (data, _) = try await MacBackendController.shared.session.data(for: req)
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (root?["data"] as? [String: Any]) ?? [:]
    }

    private func serializedCastDevices() -> [[String: Any]] {
        discovery.devices.map(Self.castDeviceDict)
    }

    private static func castDeviceDict(_ d: MacDLNARenderer) -> [String: Any] {
        [
            "id": d.id,
            "name": d.friendlyName,
            "host": d.host,
            "type": d.isOpenListTVReceiver ? "OpenList TV" : "DLNA",
        ]
    }

    private func castStateSnapshot() -> [String: Any] {
        let tel = castController.relayTelemetry
        let rateMBps = tel.bytesPerSecond / (1024.0 * 1024.0)
        let mbps = rateMBps > 0 ? String(format: "%.1f MB/s · 命中 %d", rateMBps, tel.cacheHits) : ""
        let activeDict: Any = castController.activeDevice.map(Self.castDeviceDict) ?? NSNull()
        return [
            "isCasting": castController.activeDevice != nil,
            "isPaused": !castController.isPlaying && castController.activeDevice != nil,
            "mediaTitle": activeCastTitle,
            "statusText": castController.isBuffering ? "电视缓冲中…" : (castController.activeDevice != nil ? (castController.isPlaying ? "正在播放" : "已暂停") : "等待投屏"),
            "position": castController.currentTime,
            "duration": castController.duration,
            "volume": castController.volume,
            "isMuted": castController.isMuted,
            "activeDevice": activeDict,
            "devices": serializedCastDevices(),
            "telemetry": mbps,
            "error": castController.errorMessage ?? NSNull(),
        ]
    }

    private func serveStatic(_ rawPath: String) -> HTTPResponseData {
        var clean = rawPath == "/" ? "/index.html" : rawPath
        if clean.hasPrefix("/") { clean.removeFirst() }
        if clean.contains("..") {
            return HTTPResponseData(status: 403, reason: "Forbidden", contentType: "text/plain", cacheControl: "no-store", body: Data())
        }
        let fileURL = wwwRootURL.appendingPathComponent(clean)
        guard let data = try? Data(contentsOf: fileURL) else {
            return HTTPResponseData(status: 404, reason: "Not Found", contentType: "text/plain", cacheControl: "no-store", body: Data())
        }
        let ext = fileURL.pathExtension.lowercased()
        let mime: String
        switch ext {
        case "html": mime = "text/html; charset=utf-8"
        case "css": mime = "text/css; charset=utf-8"
        case "js": mime = "application/javascript; charset=utf-8"
        case "png": mime = "image/png"
        case "svg": mime = "image/svg+xml"
        case "ico": mime = "image/x-icon"
        case "json": mime = "application/json; charset=utf-8"
        default: mime = "application/octet-stream"
        }
        return HTTPResponseData(status: 200, reason: "OK", contentType: mime, cacheControl: "no-store", body: data)
    }

    private static func encodableToJSONObject<T: Encodable>(_ value: T) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }
}

private final class MacBridgeResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

private struct ParsedHTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let body: Data

    static func parse(headerStr: String, body: Data) -> ParsedHTTPRequest {
        let lines = headerStr.components(separatedBy: "\r\n")
        let reqLine = (lines.first ?? "GET / HTTP/1.1").split(separator: " ")
        let method = reqLine.count > 0 ? String(reqLine[0]).uppercased() : "GET"
        let target = reqLine.count > 1 ? String(reqLine[1]) : "/"
        let comps = URLComponents(string: "http://localhost" + target)
        var q: [String: String] = [:]
        for item in comps?.queryItems ?? [] {
            q[item.name] = item.value ?? ""
        }
        let path = comps?.path ?? "/"
        return ParsedHTTPRequest(method: method, path: path, query: q, body: body)
    }

    func jsonBody() -> [String: Any] {
        guard !body.isEmpty, let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return [:]
        }
        return obj
    }
}

private struct HTTPResponseData {
    let status: Int
    let reason: String
    let contentType: String
    let cacheControl: String
    let body: Data

    static func json(_ status: Int, _ obj: Any) -> HTTPResponseData {
        let reason = status == 200 ? "OK" : (status == 404 ? "Not Found" : (status == 400 ? "Bad Request" : "Error"))
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return HTTPResponseData(status: status, reason: reason, contentType: "application/json; charset=utf-8", cacheControl: "no-store", body: data)
    }
}

// MARK: - Native Dark WKWebView Hosting Obsidian Cinema Desktop UI

private final class MacObsidianWKWebView: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
    }
}

private struct MacObsidianWebViewRepresentable: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let webView = MacObsidianWKWebView(frame: .zero, configuration: cfg)
        webView.setValue(false, forKey: "drawsBackground")
        webView.wantsLayer = true
        webView.layer?.backgroundColor = NSColor(calibratedRed: 0.035, green: 0.035, blue: 0.043, alpha: 1).cgColor
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {
        if nsView.url == nil {
            nsView.load(URLRequest(url: url))
        }
    }
}

private struct MacWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let win = v.window else { return }
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.styleMask.insert(.fullSizeContentView)
            win.isOpaque = true
            win.backgroundColor = NSColor(calibratedRed: 0.035, green: 0.035, blue: 0.043, alpha: 1)
            win.appearance = NSAppearance(named: .darkAqua)
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct MacObsidianRootView: View {
    @StateObject private var bridge = MacDesktopBridgeServer.shared
    @StateObject private var backend = MacBackendController.shared
    @StateObject private var sync = MacCloudSyncManager.shared
    @State private var lastForegroundSync: Date = .distantPast
    @State private var bootError: String?

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.035, blue: 0.043)
                .ignoresSafeArea()

            if let url = bridge.baseURL {
                MacObsidianWebViewRepresentable(url: url)
                    .ignoresSafeArea()
            } else if let bootError {
                VStack(spacing: 12) {
                    Text("界面服务启动失败")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(bootError)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .controlSize(.large)
            }

            MacWindowConfigurator()
                .frame(width: 0, height: 0)
        }
        .preferredColorScheme(.dark)
        .task {
            do {
                _ = try await bridge.start()
            } catch {
                bootError = error.localizedDescription
            }
            Task {
                try? await backend.ensureBackend()
                await sync.syncIfSignedIn()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard backend.isReady, sync.isSignedIn, Date().timeIntervalSince(lastForegroundSync) >= 12 else { return }
            lastForegroundSync = Date()
            Task {
                await sync.syncIfSignedIn()
            }
        }
    }
}
