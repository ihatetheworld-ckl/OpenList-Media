import AVFoundation
import CoreText
import Foundation
import Libmpv
import QuartzCore
import SwiftUI
import UIKit

struct MPVTrack: Identifiable, Hashable {
    let id: Int
    let type: String
    let title: String?
    let lang: String?
    let codec: String?
    let isSelected: Bool
    let isExternal: Bool

    var displayName: String {
        var parts: [String] = []
        if let title, !title.isEmpty {
            parts.append(title)
        }
        if let lang, !lang.isEmpty {
            parts.append(lang.uppercased())
        }
        if let codec, !codec.isEmpty {
            parts.append(codec.uppercased())
        }
        if isExternal {
            parts.append("外挂")
        }
        if parts.isEmpty {
            return "轨道 #\(id)"
        }
        return parts.joined(separator: " · ")
    }
}

@MainActor
final class MPVPlayerState: ObservableObject {
    @Published var isPaused = false
    @Published var isBuffering = true
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var cacheDuration: Double = 0
    @Published var cacheSpeedBytesPerSec: Double = 0
    @Published var playbackSpeed: Double = 1.0
    @Published var isFillScreen = false
    @Published var videoBadge = "正在加载原画流…"
    @Published var audioTracks: [MPVTrack] = []
    @Published var subtitleTracks: [MPVTrack] = []
    @Published var selectedAudioID: Int?
    @Published var selectedSubtitleID: Int?
    @Published var errorMessage: String?

    weak var controller: MPVMetalViewController?
    var onProgressUpdate: ((Double, Double, Bool) -> Void)?

    var formattedSpeed: String? {
        guard cacheSpeedBytesPerSec > 1024 else { return nil }
        let mb = cacheSpeedBytesPerSec / 1_048_576.0
        if mb >= 1.0 {
            return String(format: "%.1f MB/s", mb)
        }
        return String(format: "%.0f KB/s", cacheSpeedBytesPerSec / 1024.0)
    }

    func togglePlayPause() {
        controller?.togglePause()
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        controller?.setPaused(paused)
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(duration > 0 ? duration : seconds, seconds))
        currentTime = clamped
        controller?.seek(to: clamped)
    }

    func seekRelative(_ delta: Double) {
        controller?.seekRelative(delta)
    }

    func setSpeed(_ speed: Double) {
        playbackSpeed = speed
        controller?.setSpeed(speed)
    }

    func selectAudio(_ id: Int) {
        selectedAudioID = id
        controller?.setAudioTrack(id)
    }

    func selectSubtitle(_ id: Int?) {
        selectedSubtitleID = id
        controller?.setSubtitleTrack(id)
    }

    func toggleAspectFill() {
        isFillScreen.toggle()
        controller?.setAspectFill(isFillScreen)
    }

    func shutdown() {
        controller?.teardown()
    }
}

final class MPVMetalViewController: UIViewController {
    private static var fontsRegistered = false

    private var metalLayer = MetalLayer()
    private var mpv: OpaquePointer?
    private let queue = DispatchQueue(label: "com.openlist.mpv.queue", qos: .userInitiated)
    private var isDestroyed = false

    let item: PlaybackItem
    let state: MPVPlayerState

    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var videoCodec: String = ""
    private var audioCodec: String = ""
    private var hwdecCurrent: String = ""
    private var isHDR = false

    private var latestPos: Double = 0
    private var latestDuration: Double = 0
    private var lastTimePublish: CFTimeInterval = 0
    private var lastCachePublish: CFTimeInterval = 0
    private var lastSpeedPublish: CFTimeInterval = 0
    private var lastProgressEmit: CFTimeInterval = 0

    init(item: PlaybackItem, state: MPVPlayerState) {
        self.item = item
        self.state = state
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        Self.registerBundledFontsIfNeeded()
        configureAudioSession()

        metalLayer.frame = view.bounds
        metalLayer.contentsScale = UIScreen.main.nativeScale
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        view.layer.addSublayer(metalLayer)

        Task { @MainActor [weak self] in
            self?.state.controller = self
            UIApplication.shared.isIdleTimerDisabled = true
        }

        setupMPV()
        loadMedia()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = view.bounds
        CATransaction.commit()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed {
            teardown()
        }
    }

    deinit {
        teardown()
    }

    private static func registerBundledFontsIfNeeded() {
        guard !fontsRegistered else { return }
        fontsRegistered = true
        if let fontURL = Bundle.main.url(forResource: "STHEITI", withExtension: "ttf", subdirectory: "Fonts")
            ?? Bundle.main.url(forResource: "STHEITI", withExtension: "ttf") {
            var err: Unmanaged<CFError>?
            CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, &err)
        }
    }

    private func bundledFontsDirPath() -> String? {
        if let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true),
           FileManager.default.fileExists(atPath: dir.path) {
            return dir.path
        }
        return nil
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback, options: [.allowAirPlay])
        try? session.setActive(true)
    }

    private func setupMPV() {
        guard let handle = mpv_create() else {
            DispatchQueue.main.async {
                self.state.errorMessage = "无法初始化 MPV 播放引擎。"
            }
            return
        }
        mpv = handle

        checkError(mpv_request_log_messages(handle, "warn"))
        checkError(mpv_set_option(handle, "wid", MPV_FORMAT_INT64, &metalLayer))

        // Fast 4K HDR hardware-accelerated MoltenVK + VideoToolbox pipeline
        checkError(mpv_set_option_string(handle, "profile", "fast"))
        checkError(mpv_set_option_string(handle, "vo", "gpu-next"))
        checkError(mpv_set_option_string(handle, "gpu-api", "vulkan"))
        checkError(mpv_set_option_string(handle, "gpu-context", "moltenvk"))
        checkError(mpv_set_option_string(handle, "hwdec", "videotoolbox"))
        checkError(mpv_set_option_string(handle, "hwdec-codecs", "all"))
        checkError(mpv_set_option_string(handle, "target-colorspace-hint", "yes"))
        checkError(mpv_set_option_string(handle, "hdr-compute-peak", "no"))
        checkError(mpv_set_option_string(handle, "scale", "bilinear"))
        checkError(mpv_set_option_string(handle, "dscale", "bilinear"))
        checkError(mpv_set_option_string(handle, "cscale", "bilinear"))
        checkError(mpv_set_option_string(handle, "dither-depth", "no"))
        checkError(mpv_set_option_string(handle, "deband", "no"))
        checkError(mpv_set_option_string(handle, "correct-downscaling", "no"))
        checkError(mpv_set_option_string(handle, "linear-downscaling", "no"))
        checkError(mpv_set_option_string(handle, "sigmoid-upscaling", "no"))
        checkError(mpv_set_option_string(handle, "video-sync", "audio"))
        checkError(mpv_set_option_string(handle, "video-rotate", "no"))
        checkError(mpv_set_option_string(handle, "vd-lavc-threads", "4"))
        checkError(mpv_set_option_string(handle, "audio-buffer", "0.5"))
        checkError(mpv_set_option_string(handle, "keep-open", "yes"))

        // High-bitrate 80GB+ UHD Remux streaming & cache tuning
        checkError(mpv_set_option_string(handle, "cache", "yes"))
        checkError(mpv_set_option_string(handle, "cache-secs", "30"))
        checkError(mpv_set_option_string(handle, "demuxer-readahead-secs", "30"))
        checkError(mpv_set_option_string(handle, "demuxer-max-bytes", "256MiB"))
        checkError(mpv_set_option_string(handle, "demuxer-max-back-bytes", "64MiB"))
        checkError(mpv_set_option_string(handle, "stream-buffer-size", "4MiB"))
        checkError(mpv_set_option_string(handle, "cache-pause", "yes"))
        checkError(mpv_set_option_string(handle, "cache-pause-initial", "yes"))
        checkError(mpv_set_option_string(handle, "cache-pause-wait", "3"))
        checkError(mpv_set_option_string(handle, "demuxer-hysteresis-secs", "5"))
        checkError(mpv_set_option_string(handle, "network-timeout", "30"))
        checkError(mpv_set_option_string(handle, "stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,tcp_nodelay=1"))

        if item.initialPosition >= 3 {
            checkError(mpv_set_option_string(handle, "start", String(format: "%.1f", item.initialPosition)))
        }

        // Bundled CJK font for libass so Chinese ASS subtitles never render as tofu boxes
        if let fontsDir = bundledFontsDirPath() {
            checkError(mpv_set_option_string(handle, "sub-fonts-dir", fontsDir))
        }
        checkError(mpv_set_option_string(handle, "sub-font-provider", "auto"))
        checkError(mpv_set_option_string(handle, "sub-font", "STHeiti"))
        checkError(mpv_set_option_string(handle, "sub-ass-style-overrides", "FontName=STHeiti"))
        checkError(mpv_set_option_string(handle, "sub-codepage", "utf-8"))
        checkError(mpv_set_option_string(handle, "subs-match-os-language", "yes"))
        checkError(mpv_set_option_string(handle, "subs-fallback", "yes"))
        checkError(mpv_set_option_string(handle, "force-media-title", item.title))

        if let subURL = item.subtitleURL {
            checkError(mpv_set_option_string(handle, "sub-files", subURL.path))
            checkError(mpv_set_option_string(handle, "sid", "auto"))
        }

        let initStatus = mpv_initialize(handle)
        if initStatus < 0 {
            let err = String(cString: mpv_error_string(initStatus))
            DispatchQueue.main.async {
                self.state.errorMessage = "MPV 初始化失败：\(err)"
            }
            return
        }

        mpv_observe_property(handle, 1, "pause", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 2, "paused-for-cache", MPV_FORMAT_FLAG)
        mpv_observe_property(handle, 3, "time-pos", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 4, "duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 5, "demuxer-cache-duration", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 6, "video-params/sig-peak", MPV_FORMAT_DOUBLE)
        mpv_observe_property(handle, 7, "video-params/w", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 8, "video-params/h", MPV_FORMAT_INT64)
        mpv_observe_property(handle, 9, "video-codec", MPV_FORMAT_STRING)
        mpv_observe_property(handle, 10, "audio-codec-name", MPV_FORMAT_STRING)
        mpv_observe_property(handle, 11, "track-list", MPV_FORMAT_STRING)
        mpv_observe_property(handle, 12, "hwdec-current", MPV_FORMAT_STRING)
        mpv_observe_property(handle, 13, "cache-speed", MPV_FORMAT_INT64)

        mpv_set_wakeup_callback(handle, { ctx in
            guard let ctx else { return }
            let vc = Unmanaged<MPVMetalViewController>.fromOpaque(ctx).takeUnretainedValue()
            vc.readEvents()
        }, Unmanaged.passUnretained(self).toOpaque())
    }

    private func loadMedia() {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.runCommand(handle, "loadfile", [self.item.videoURL.absoluteString, "replace"])
        }
    }

    func togglePause() {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.runCommand(handle, "cycle", ["pause"])
        }
    }

    func setPaused(_ paused: Bool) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(handle, "pause", paused ? "yes" : "no")
        }
    }

    func seek(to seconds: Double) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.runCommand(handle, "seek", [String(format: "%.3f", seconds), "absolute"])
        }
    }

    func seekRelative(_ delta: Double) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.runCommand(handle, "seek", [String(format: "%.2f", delta), "relative"])
        }
    }

    func setSpeed(_ speed: Double) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            var value = speed
            mpv_set_property(handle, "speed", MPV_FORMAT_DOUBLE, &value)
        }
    }

    func setAudioTrack(_ id: Int) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(handle, "aid", "\(id)")
        }
    }

    func setSubtitleTrack(_ id: Int?) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            if let id {
                mpv_set_property_string(handle, "sid", "\(id)")
            } else {
                mpv_set_property_string(handle, "sid", "no")
            }
        }
    }

    func setAspectFill(_ fill: Bool) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(handle, "panscan", fill ? "1.0" : "0.0")
        }
    }

    func teardown() {
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        var finalPos: Double = 0
        var finalDur: Double = 0
        var didTearDown = false
        queue.sync {
            guard !isDestroyed, let handle = mpv else { return }
            isDestroyed = true
            didTearDown = true
            finalPos = latestPos
            finalDur = latestDuration
            mpv_set_wakeup_callback(handle, nil, nil)
            mpv = nil
            mpv_terminate_destroy(handle)
        }
        if didTearDown && finalDur > 30 && finalPos >= 3 {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self.state.onProgressUpdate?(finalPos, finalDur, true)
                }
            } else {
                DispatchQueue.main.async {
                    self.state.onProgressUpdate?(finalPos, finalDur, true)
                }
            }
        }
    }

    private func runCommand(_ handle: OpaquePointer, _ command: String, _ args: [String]) {
        let all: [String?] = [command] + args + [nil]
        var cargs = all.map { $0.flatMap { UnsafePointer<CChar>(strdup($0)) } }
        defer {
            for ptr in cargs where ptr != nil {
                free(UnsafeMutablePointer(mutating: ptr!))
            }
        }
        checkError(mpv_command(handle, &cargs))
    }

    private func readEvents() {
        queue.async { [weak self] in
            guard let self else { return }
            while !self.isDestroyed, let handle = self.mpv {
                guard let event = mpv_wait_event(handle, 0) else { break }
                if event.pointee.event_id == MPV_EVENT_NONE { break }
                switch event.pointee.event_id {
                case MPV_EVENT_FILE_LOADED:
                    self.refreshTracks(handle)
                    DispatchQueue.main.async {
                        self.state.isBuffering = false
                    }
                case MPV_EVENT_END_FILE:
                    if let endInfo = UnsafePointer<mpv_event_end_file>(OpaquePointer(event.pointee.data))?.pointee,
                       endInfo.reason == MPV_END_FILE_REASON_ERROR {
                        let msg = String(cString: mpv_error_string(endInfo.error))
                        DispatchQueue.main.async {
                            self.state.isBuffering = false
                            self.state.errorMessage = "原画流播放失败：\(msg)"
                        }
                    }
                case MPV_EVENT_PROPERTY_CHANGE:
                    if let prop = UnsafePointer<mpv_event_property>(OpaquePointer(event.pointee.data))?.pointee {
                        self.handlePropertyChange(handle, prop)
                    }
                case MPV_EVENT_LOG_MESSAGE:
                    if let msg = UnsafePointer<mpv_event_log_message>(OpaquePointer(event.pointee.data))?.pointee,
                       let prefix = msg.prefix, let text = msg.text {
                        print("[MPV/\(String(cString: prefix))] \(String(cString: text))", terminator: "")
                    }
                case MPV_EVENT_SHUTDOWN:
                    if !self.isDestroyed {
                        self.isDestroyed = true
                        self.mpv = nil
                        mpv_terminate_destroy(handle)
                    }
                    return
                default:
                    break
                }
            }
        }
    }

    private func handlePropertyChange(_ handle: OpaquePointer, _ prop: mpv_event_property) {
        let name = String(cString: prop.name)
        guard let data = prop.data else { return }
        let now = CACurrentMediaTime()
        switch name {
        case "pause":
            let paused = UnsafePointer<Int32>(OpaquePointer(data)).pointee != 0
            let pos = latestPos
            let dur = latestDuration
            DispatchQueue.main.async {
                self.state.isPaused = paused
                if paused && dur > 30 && pos >= 3 {
                    self.state.onProgressUpdate?(pos, dur, true)
                }
            }
        case "paused-for-cache":
            let buffering = UnsafePointer<Int32>(OpaquePointer(data)).pointee != 0
            DispatchQueue.main.async { self.state.isBuffering = buffering }
        case "time-pos":
            let pos = UnsafePointer<Double>(OpaquePointer(data)).pointee
            latestPos = pos
            if now - lastProgressEmit >= 15.0 && pos >= 3 && latestDuration > 30 {
                lastProgressEmit = now
                let dur = latestDuration
                DispatchQueue.main.async {
                    self.state.onProgressUpdate?(pos, dur, false)
                }
            }
            guard now - lastTimePublish >= 0.5 else { return }
            lastTimePublish = now
            DispatchQueue.main.async { self.state.currentTime = pos }
        case "duration":
            let dur = UnsafePointer<Double>(OpaquePointer(data)).pointee
            latestDuration = dur
            DispatchQueue.main.async { self.state.duration = dur }
        case "demuxer-cache-duration":
            guard now - lastCachePublish >= 0.75 else { return }
            lastCachePublish = now
            let cache = UnsafePointer<Double>(OpaquePointer(data)).pointee
            DispatchQueue.main.async { self.state.cacheDuration = cache }
        case "cache-speed":
            guard now - lastSpeedPublish >= 0.75 else { return }
            lastSpeedPublish = now
            let bps = Double(UnsafePointer<Int64>(OpaquePointer(data)).pointee)
            DispatchQueue.main.async { self.state.cacheSpeedBytesPerSec = bps }
        case "video-params/sig-peak":
            let peak = UnsafePointer<Double>(OpaquePointer(data)).pointee
            isHDR = peak > 1.0
            updateBadge()
        case "video-params/w":
            videoWidth = Int(UnsafePointer<Int64>(OpaquePointer(data)).pointee)
            updateBadge()
        case "video-params/h":
            videoHeight = Int(UnsafePointer<Int64>(OpaquePointer(data)).pointee)
            updateBadge()
        case "video-codec":
            if let cstr = UnsafePointer<UnsafePointer<CChar>?>(OpaquePointer(data)).pointee {
                videoCodec = String(cString: cstr).uppercased()
                updateBadge()
            }
        case "audio-codec-name":
            if let cstr = UnsafePointer<UnsafePointer<CChar>?>(OpaquePointer(data)).pointee {
                audioCodec = String(cString: cstr).uppercased()
                updateBadge()
            }
        case "hwdec-current":
            if let cstr = UnsafePointer<UnsafePointer<CChar>?>(OpaquePointer(data)).pointee {
                hwdecCurrent = String(cString: cstr)
                updateBadge()
            }
        case "track-list":
            refreshTracks(handle)
        default:
            break
        }
    }

    private func updateBadge() {
        var parts: [String] = []
        if videoWidth > 0 && videoHeight > 0 {
            parts.append("\(videoWidth)×\(videoHeight)")
        }
        if !videoCodec.isEmpty {
            let shortCodec = videoCodec.components(separatedBy: " ").first ?? videoCodec
            parts.append(shortCodec)
        }
        if !hwdecCurrent.isEmpty && hwdecCurrent != "no" {
            parts.append("硬解")
        }
        if isHDR {
            parts.append("HDR")
        }
        if !audioCodec.isEmpty {
            parts.append(audioCodec)
        }
        if item.fileSize > 0 {
            let gb = Double(item.fileSize) / 1_073_741_824.0
            if gb >= 1.0 {
                parts.append(String(format: "%.1f GB 原盘", gb))
            }
        }
        let text = parts.isEmpty ? "原画直出" : parts.joined(separator: " · ")
        DispatchQueue.main.async {
            self.state.videoBadge = text
        }
    }

    private func refreshTracks(_ handle: OpaquePointer) {
        guard let cstr = mpv_get_property_string(handle, "track-list") else { return }
        defer { mpv_free(cstr) }
        guard let data = String(cString: cstr).data(using: .utf8),
              let rawArray = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return
        }
        var audios: [MPVTrack] = []
        var subs: [MPVTrack] = []
        var selectedAudio: Int?
        var selectedSub: Int?
        for item in rawArray {
            guard let id = item["id"] as? Int, let type = item["type"] as? String else { continue }
            let selected = (item["selected"] as? Bool) ?? false
            let track = MPVTrack(
                id: id,
                type: type,
                title: item["title"] as? String,
                lang: item["lang"] as? String,
                codec: item["codec"] as? String,
                isSelected: selected,
                isExternal: (item["external"] as? Bool) ?? false
            )
            if type == "audio" {
                audios.append(track)
                if selected { selectedAudio = id }
            } else if type == "sub" {
                subs.append(track)
                if selected { selectedSub = id }
            }
        }
        DispatchQueue.main.async {
            self.state.audioTracks = audios
            self.state.subtitleTracks = subs
            self.state.selectedAudioID = selectedAudio
            self.state.selectedSubtitleID = selectedSub
        }
    }

    private func checkError(_ status: CInt) {
        if status < 0 {
            print("[MPV] error: \(String(cString: mpv_error_string(status)))")
        }
    }
}

struct MPVMetalView: UIViewControllerRepresentable {
    let item: PlaybackItem
    let state: MPVPlayerState

    func makeUIViewController(context: Context) -> MPVMetalViewController {
        MPVMetalViewController(item: item, state: state)
    }

    func updateUIViewController(_ uiViewController: MPVMetalViewController, context: Context) {}
}
