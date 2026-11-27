import SwiftUI
import UIKit
import WebKit

@MainActor
final class BrowserController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var currentURL: URL?
    @Published var pageTitle = "OpenList"
    @Published var isLoading = false
    @Published var isPreparingPlayback = false
    @Published var activePlayback: PlaybackItem?
    @Published var alertMessage: String?
    @Published var downloadedFileURL: URL?

    weak var webView: WKWebView?
    private var urlObs: NSKeyValueObservation?
    private var backObs: NSKeyValueObservation?
    private var fwdObs: NSKeyValueObservation?
    private var titleObs: NSKeyValueObservation?
    private var loadingObs: NSKeyValueObservation?

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    private var lastWasManageStorages = false

    var selectedVideoPath: String? {
        guard let url = currentURL,
              OpenListConstants.isLocal(url),
              !url.path.hasPrefix("/@"),
              OpenListConstants.isVideo(url.path) else {
            return nil
        }
        return url.path
    }

    func attach(_ webView: WKWebView) {
        self.webView = webView
        urlObs = webView.observe(\.url, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                guard let self else { return }
                let newURL = wv.url
                self.currentURL = newURL
                let isManageStorages = newURL?.path.hasPrefix("/@manage/storages") == true
                if self.lastWasManageStorages && !isManageStorages {
                    Task { await CloudSyncManager.shared.syncIfSignedIn() }
                }
                self.lastWasManageStorages = isManageStorages
            }
        }
        backObs = webView.observe(\.canGoBack, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.canGoBack = wv.canGoBack }
        }
        fwdObs = webView.observe(\.canGoForward, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.canGoForward = wv.canGoForward }
        }
        titleObs = webView.observe(\.title, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in
                let t = wv.title ?? ""
                self?.pageTitle = t.isEmpty ? "OpenList" : t
            }
        }
        loadingObs = webView.observe(\.isLoading, options: [.new]) { [weak self] wv, _ in
            Task { @MainActor in self?.isLoading = wv.isLoading }
        }
    }

    func loadHome() {
        webView?.load(URLRequest(url: OpenListConstants.webURL(for: "/")))
    }

    func goBack() { webView?.goBack() }
    func goForward() { webView?.goForward() }
    func reload() { webView?.reload() }

    func playCurrentVideo() {
        guard let path = selectedVideoPath else { return }
        launchVideo(path: path)
    }

    func handleCustomURL(_ url: URL) {
        guard url.scheme == OpenListConstants.playbackScheme,
              url.host == "play",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let value = components.queryItems?.first(where: { $0.name == "file" })?.value,
              let fileURL = URL(string: value),
              OpenListConstants.isLocal(fileURL),
              fileURL.path.hasPrefix("/d/") || fileURL.path.hasPrefix("/p/") else {
            return
        }
        let path = String(fileURL.path.dropFirst(2))
        guard OpenListConstants.isVideo(path) else { return }
        launchVideo(path: path, authorizedURL: fileURL)
    }

    private func launchVideo(path: String, authorizedURL: URL? = nil) {
        guard !isPreparingPlayback else { return }
        isPreparingPlayback = true
        Task {
            defer { isPreparingPlayback = false }
            do {
                try await OpenListServerManager.shared.ensureRunning()
                let password = OpenListServerManager.shared.adminPassword()
                let client = try await OpenListClient.connect(session, password: password)
                let details = try await client.file(at: path)
                let videoURL = authorizedURL ?? client.originalURL(for: path, details: details)
                let subtitleURL = try? await client.subtitle(for: details, at: path)
                // Pause any HTML5 media in WebView before presenting native MPV player.
                _ = try? await webView?.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(e => { try { e.pause(); } catch {} });")
                let resumePos = CloudSyncManager.shared.savedProgress(for: path)?.position ?? 0
                activePlayback = PlaybackItem(
                    videoPath: path,
                    title: details.name,
                    videoURL: videoURL,
                    subtitleURL: subtitleURL,
                    fileSize: details.size,
                    initialPosition: resumePos
                )
            } catch {
                alertMessage = "无法打开原画视频：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        if url?.scheme == OpenListConstants.playbackScheme {
            if let url { handleCustomURL(url) }
            decisionHandler(.cancel)
        } else if OpenListConstants.isLocal(url) {
            decisionHandler(action.shouldPerformDownload ? .download : .allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let response = navigationResponse.response as? HTTPURLResponse
        let attachment = response?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        decisionHandler(attachment || !navigationResponse.canShowMIMEType ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.scheme == OpenListConstants.playbackScheme {
                handleCustomURL(url)
            } else if OpenListConstants.isLocal(url) {
                webView.load(action.request)
            }
        }
        return nil
    }

    // MARK: - WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        let dest = docs.appendingPathComponent(suggestedFilename)
        try? fm.removeItem(at: dest)
        completionHandler(dest)
        Task { @MainActor in
            self.downloadedFileURL = dest
        }
    }
}

struct OpenListWebView: UIViewRepresentable {
    @ObservedObject var controller: BrowserController
    let adminPassword: String?

    func makeUIView(context: Context) -> WKWebView {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .default()
        conf.allowsInlineMediaPlayback = true

        if let password = adminPassword,
           let literal = try? JSONEncoder().encode(password),
           let json = String(data: literal, encoding: .utf8) {
            conf.userContentController.addUserScript(WKUserScript(source: """
            (() => {
              if (location.origin !== 'http://127.0.0.1:5244') return;
              let attempts = 0;
              const timer = setInterval(() => {
                if (++attempts > 120) clearInterval(timer);
                if (location.pathname !== '/@login') return;
                const user = document.querySelector('input[name=username]');
                const password = document.querySelector('input[name=password]');
                if (!user || !password) return;
                clearInterval(timer);
                user.value = 'admin';
                password.value = \(json);
                for (const field of [user, password]) field.dispatchEvent(new Event('input', {bubbles:true}));
                password.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true}));
                const submit = document.querySelector('button[type=submit]');
                if (submit) submit.click();
              }, 150);
            })();
            """, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }

        let webView = WKWebView(frame: .zero, configuration: conf)
        webView.navigationDelegate = controller
        webView.uiDelegate = controller
        webView.allowsBackForwardNavigationGestures = true
        controller.attach(webView)
        webView.load(URLRequest(url: OpenListConstants.webURL(for: "/")))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
