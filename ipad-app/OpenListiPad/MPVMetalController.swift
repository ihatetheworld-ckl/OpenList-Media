import AVFoundation
import CoreText
import Foundation
import Libmpv
import Network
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

struct TrackSelectionPreference: Codable, Equatable {
    var trackID: Int?
    var lang: String?
    var title: String?
    var codec: String?
    var isExternal: Bool
    var isDisabled: Bool
}

struct MediaPlaybackPreference: Codable, Equatable {
    var isFillScreen: Bool?
    var playbackSpeed: Double?
    var subPosOffset: Int?
    var audioTrack: TrackSelectionPreference?
    var subtitleTrack: TrackSelectionPreference?
    var updatedAt: Int
}

enum MediaPlaybackPreferenceStore {
    private static let fileMapKey = "openlist.mediaPlaybackPrefs.v2"
    private static let dirMapKey = "openlist.dirPlaybackPrefs.v2"
    private static let legacyFillMapKey = "openlist.mediaAspectFillPrefs"
    private static let maxFileEntries = 500
    private static let maxDirEntries = 200

    private static func normalizePath(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parentDirectory(for path: String) -> String? {
        let dir = (path as NSString).deletingLastPathComponent
        guard !dir.isEmpty, dir != "/" else { return nil }
        return dir
    }

    private static func loadMap(forKey key: String) -> [String: MediaPlaybackPreference] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let dict = try? JSONDecoder().decode([String: MediaPlaybackPreference].self, from: data) else {
            return [:]
        }
        return dict
    }

    private static func saveMap(_ dict: [String: MediaPlaybackPreference], forKey key: String, maxEntries: Int) {
        var trimmed = dict
        if trimmed.count > maxEntries {
            let sortedKeys = trimmed.sorted { $0.value.updatedAt < $1.value.updatedAt }.map(\.key)
            for evicted in sortedKeys.prefix(trimmed.count - maxEntries) {
                trimmed.removeValue(forKey: evicted)
            }
        }
        if let data = try? JSONEncoder().encode(trimmed) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func resolvedPreference(for videoPath: String) -> (pref: MediaPlaybackPreference, isExactFile: Bool) {
        let path = normalizePath(videoPath)
        guard !path.isEmpty else {
            return (MediaPlaybackPreference(updatedAt: 0), false)
        }
        let fileMap = loadMap(forKey: fileMapKey)
        let dirMap = loadMap(forKey: dirMapKey)
        let legacyFill = (UserDefaults.standard.dictionary(forKey: legacyFillMapKey) as? [String: Bool])?[path]

        let filePref = fileMap[path]
        let dirPref = parentDirectory(for: path).flatMap { dirMap[$0] }

        let merged = MediaPlaybackPreference(
            isFillScreen: filePref?.isFillScreen ?? legacyFill ?? dirPref?.isFillScreen,
            playbackSpeed: filePref?.playbackSpeed ?? dirPref?.playbackSpeed,
            subPosOffset: filePref?.subPosOffset ?? dirPref?.subPosOffset,
            audioTrack: filePref?.audioTrack ?? dirPref?.audioTrack,
            subtitleTrack: filePref?.subtitleTrack ?? dirPref?.subtitleTrack,
            updatedAt: max(filePref?.updatedAt ?? 0, dirPref?.updatedAt ?? 0)
        )
        return (merged, filePref != nil)
    }

    static func update(for videoPath: String, _ mutate: (inout MediaPlaybackPreference) -> Void) {
        let path = normalizePath(videoPath)
        guard !path.isEmpty else { return }
        let now = Int(Date().timeIntervalSince1970)

        var fileMap = loadMap(forKey: fileMapKey)
        var fileEntry = fileMap[path] ?? MediaPlaybackPreference(updatedAt: now)
        mutate(&fileEntry)
        fileEntry.updatedAt = now
        fileMap[path] = fileEntry
        saveMap(fileMap, forKey: fileMapKey, maxEntries: maxFileEntries)

        if let dir = parentDirectory(for: path) {
            var dirMap = loadMap(forKey: dirMapKey)
            var dirEntry = dirMap[dir] ?? MediaPlaybackPreference(updatedAt: now)
            mutate(&dirEntry)
            dirEntry.updatedAt = now
            dirMap[dir] = dirEntry
            saveMap(dirMap, forKey: dirMapKey, maxEntries: maxDirEntries)
        }
    }

    static func matchTrack(_ pref: TrackSelectionPreference, in tracks: [MPVTrack], preferExactID: Bool) -> MPVTrack? {
        func sameOptional(_ a: String?, _ b: String?) -> Bool {
            let la = (a ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let lb = (b ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return !la.isEmpty && !lb.isEmpty && la == lb
        }

        if preferExactID, let tid = pref.trackID,
           let exact = tracks.first(where: { $0.id == tid && $0.isExternal == pref.isExternal }) {
            let prefLang = (pref.lang ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let trackLang = (exact.lang ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if prefLang.isEmpty || trackLang.isEmpty || sameOptional(prefLang, trackLang) {
                return exact
            }
        }
        if let byLangTitleExt = tracks.first(where: {
            $0.isExternal == pref.isExternal
                && sameOptional($0.lang, pref.lang)
                && sameOptional($0.title, pref.title)
        }) {
            return byLangTitleExt
        }
        if let byLangExt = tracks.first(where: {
            $0.isExternal == pref.isExternal && sameOptional($0.lang, pref.lang)
        }) {
            return byLangExt
        }
        if let byTitle = tracks.first(where: { sameOptional($0.title, pref.title) }) {
            return byTitle
        }
        if preferExactID, let tid = pref.trackID {
            return tracks.first(where: { $0.id == tid })
        }
        return nil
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
    @Published var videoResolutionText = "检测中…"
    @Published var videoCodecText = "—"
    @Published var hwdecText = "—"
    @Published var dynamicRangeText = "SDR"
    @Published var audioCodecText = "—"
    @Published var fileSizeText = "—"
    @Published var subPosOffset: Int = 0
    @Published var audioTracks: [MPVTrack] = []
    @Published var subtitleTracks: [MPVTrack] = []
    @Published var selectedAudioID: Int?
    @Published var selectedSubtitleID: Int?
    @Published var errorMessage: String?

    var mediaPath: String = ""
    weak var controller: MPVMetalViewController?
    var onProgressUpdate: ((Double, Double, Bool, Bool) -> Void)?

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

    func setSpeed(_ speed: Double, persist: Bool = true) {
        playbackSpeed = speed
        if persist && !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { pref in
                pref.playbackSpeed = speed
            }
        }
        controller?.setSpeed(speed, rememberForRecovery: persist)
    }

    func selectAudio(_ id: Int) {
        selectedAudioID = id
        let track = audioTracks.first(where: { $0.id == id })
        let pref = TrackSelectionPreference(
            trackID: id,
            lang: track?.lang,
            title: track?.title,
            codec: track?.codec,
            isExternal: track?.isExternal ?? false,
            isDisabled: false
        )
        if !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { entry in
                entry.audioTrack = pref
            }
        }
        controller?.setAudioTrack(id, preference: pref)
    }

    func selectSubtitle(_ id: Int?) {
        selectedSubtitleID = id
        let pref: TrackSelectionPreference
        if let id {
            let track = subtitleTracks.first(where: { $0.id == id })
            pref = TrackSelectionPreference(
                trackID: id,
                lang: track?.lang,
                title: track?.title,
                codec: track?.codec,
                isExternal: track?.isExternal ?? false,
                isDisabled: false
            )
        } else {
            pref = TrackSelectionPreference(
                trackID: nil,
                lang: nil,
                title: nil,
                codec: nil,
                isExternal: false,
                isDisabled: true
            )
        }
        if !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { entry in
                entry.subtitleTrack = pref
            }
        }
        controller?.setSubtitleTrack(id, preference: pref)
    }

    func configureInitialPreferences(for videoPath: String) {
        mediaPath = videoPath
        let resolved = MediaPlaybackPreferenceStore.resolvedPreference(for: videoPath).pref
        isFillScreen = resolved.isFillScreen ?? false
        subPosOffset = resolved.subPosOffset ?? 0
        if let speed = resolved.playbackSpeed, speed >= 0.5 && speed <= 4.0 {
            playbackSpeed = speed
        }
    }

    func toggleAspectFill() {
        isFillScreen.toggle()
        if !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { entry in
                entry.isFillScreen = isFillScreen
            }
        }
        controller?.setAspectFill(isFillScreen, subPosOffset: subPosOffset)
    }

    func adjustSubtitlePosition(delta: Int) {
        subPosOffset = max(-24, min(12, subPosOffset + delta))
        if !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { entry in
                entry.subPosOffset = subPosOffset
            }
        }
        controller?.applySubtitleLayout(isFillScreen: isFillScreen, subPosOffset: subPosOffset)
    }

    func resetSubtitlePosition() {
        subPosOffset = 0
        if !mediaPath.isEmpty {
            MediaPlaybackPreferenceStore.update(for: mediaPath) { entry in
                entry.subPosOffset = 0
            }
        }
        controller?.applySubtitleLayout(isFillScreen: isFillScreen, subPosOffset: 0)
    }

    func shutdown() {
        controller?.teardown()
    }

    func shutdownAsync() {
        controller?.teardownAsync()
    }
}

private final class MPVMetalHostView: UIView {
    override class var layerClass: AnyClass { MetalLayer.self }

    var metalLayer: MetalLayer {
        layer as! MetalLayer
    }

    var onLayout: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        clipsToBounds = true
        contentMode = .scaleToFill
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        onLayout?()
    }
}

final class MPVMetalViewController: UIViewController {
    private static var fontsRegistered = false

    private let metalHostView = MPVMetalHostView()
    private var metalLayer: MetalLayer!
    private var mpv: OpaquePointer?
    private var localProxy: LocalPlaybackProxy?
    private let queue = DispatchQueue(label: "com.openlist.mpv.queue", qos: .userInitiated)
    private var isDestroyed = false
    private var isPausedRaw = false
    private var isFillScreenRaw = false
    private var subPosOffsetRaw: Int = 0
    private var playbackSpeedRaw: Double = 1.0
    private var initialAudioPref: TrackSelectionPreference?
    private var initialSubtitlePref: TrackSelectionPreference?
    private var preferExactTrackID = false
    private var hasAppliedTrackPreferences = false
    private var isAppInactiveOrBackground = false
    private var isInBackground = false
    private var wasPlayingBeforeSuspend = false
    private var needsStreamRecoveryOnForeground = false
    private var backgroundEnteredAt: Date?
    private var lastForegroundResumedAt: Date?
    private var backgroundSavedPosition: Double = 0
    private var isRecoveringStream = false
    private var recoveryAttemptsSinceForeground = 0
    private var foregroundStallWatchdog: DispatchWorkItem?
    private var lifecycleObservers: [NSObjectProtocol] = []
    private var lastSyncedDrawableSize: CGSize = .zero
    private var lastSyncedScale: CGFloat = 0
    private var pendingResizeWorkItem: DispatchWorkItem?
    private var useMicroCropForReconfig = false
    private var reconfigRetryCount = 0
    private var didTriggerInitialLoadedSync = false

    let item: PlaybackItem
    let state: MPVPlayerState

    private var videoWidth: Int = 0
    private var videoHeight: Int = 0
    private var rawVideoWidth: Int = 0
    private var rawVideoHeight: Int = 0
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
        let resolved = MediaPlaybackPreferenceStore.resolvedPreference(for: item.videoPath)
        self.isFillScreenRaw = resolved.pref.isFillScreen ?? false
        self.subPosOffsetRaw = resolved.pref.subPosOffset ?? 0
        if let speed = resolved.pref.playbackSpeed, speed >= 0.5 && speed <= 4.0 {
            self.playbackSpeedRaw = speed
        }
        self.initialAudioPref = resolved.pref.audioTrack
        self.initialSubtitlePref = resolved.pref.subtitleTrack
        self.preferExactTrackID = resolved.isExactFile
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.clipsToBounds = true

        Self.registerBundledFontsIfNeeded()
        configureAudioSession()

        metalHostView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(metalHostView)
        NSLayoutConstraint.activate([
            metalHostView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            metalHostView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            metalHostView.topAnchor.constraint(equalTo: view.topAnchor),
            metalHostView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        metalLayer = metalHostView.metalLayer
        metalHostView.onLayout = { [weak self] in
            self?.syncMetalDrawableSize(triggerReconfig: true)
        }

        view.layoutIfNeeded()
        syncMetalDrawableSize(triggerReconfig: false)
        registerLifecycleObservers()

        let initialFileSize = Self.formatFileSize(item.fileSize)
        let initialPath = item.videoPath
        Task { @MainActor [weak self] in
            self?.state.controller = self
            self?.state.configureInitialPreferences(for: initialPath)
            self?.state.fileSizeText = initialFileSize
            UIApplication.shared.isIdleTimerDisabled = true
        }

        setupMPV()
        loadMedia()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        syncMetalDrawableSize(triggerReconfig: true)
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self else { return }
            self.view.layoutIfNeeded()
            self.syncMetalDrawableSize(explicitSize: size, triggerReconfig: true, forceReconfigCheck: true)
        }, completion: { [weak self] _ in
            guard let self else { return }
            self.view.layoutIfNeeded()
            self.syncMetalDrawableSize(triggerReconfig: true, forceReconfigCheck: true)
            self.scheduleVideoOutputSync(delay: 0.14)
        })
    }

    private func syncMetalDrawableSize(
        explicitSize: CGSize? = nil,
        triggerReconfig: Bool = true,
        forceReconfigCheck: Bool = false
    ) {
        guard let metalLayer else { return }
        let targetSize = explicitSize ?? metalHostView.bounds.size
        guard targetSize.width.isFinite && targetSize.height.isFinite,
              targetSize.width > 1 && targetSize.height > 1 else {
            return
        }
        let scale = view.window?.windowScene?.screen.nativeScale
            ?? view.window?.screen.nativeScale
            ?? UIScreen.main.nativeScale
        let pixelSize = CGSize(
            width: max(2, (targetSize.width * scale).rounded()),
            height: max(2, (targetSize.height * scale).rounded())
        )
        let sizeChanged = pixelSize != lastSyncedDrawableSize || scale != lastSyncedScale
        if sizeChanged {
            lastSyncedDrawableSize = pixelSize
            lastSyncedScale = scale

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = pixelSize
            CATransaction.commit()
        }
        if triggerReconfig && (sizeChanged || forceReconfigCheck) {
            scheduleVideoOutputSync(delay: sizeChanged ? 0.04 : 0.0)
        }
    }

    private func scheduleVideoOutputSync(delay: TimeInterval) {
        pendingResizeWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let targetSize = self.lastSyncedDrawableSize
            let suspended = self.isAppInactiveOrBackground
            guard !suspended, targetSize.width > 1, targetSize.height > 1 else { return }
            self.queue.async { [weak self] in
                self?.syncMPVOutputSize(targetPixelSize: targetSize, allowRetry: true)
            }
        }
        pendingResizeWorkItem = work
        if delay <= 0 {
            DispatchQueue.main.async(execute: work)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    private func syncMPVOutputSize(targetPixelSize: CGSize, allowRetry: Bool) {
        guard let handle = self.mpv, !self.isDestroyed else { return }
        var osdW: Int64 = 0
        var osdH: Int64 = 0
        mpv_get_property(handle, "osd-width", MPV_FORMAT_INT64, &osdW)
        mpv_get_property(handle, "osd-height", MPV_FORMAT_INT64, &osdH)
        let targetW = Int64(targetPixelSize.width.rounded())
        let targetH = Int64(targetPixelSize.height.rounded())
        guard osdW > 0, osdH > 0 else { return }
        if abs(osdW - targetW) <= 4 && abs(osdH - targetH) <= 4 {
            reconfigRetryCount = 0
            return
        }

        var w = Int64(rawVideoWidth > 16 ? rawVideoWidth : videoWidth)
        var h = Int64(rawVideoHeight > 16 ? rawVideoHeight : videoHeight)
        if w <= 16 || h <= 16 {
            var pw: Int64 = 0
            var ph: Int64 = 0
            mpv_get_property(handle, "video-params/w", MPV_FORMAT_INT64, &pw)
            mpv_get_property(handle, "video-params/h", MPV_FORMAT_INT64, &ph)
            if pw > 16 && ph > 16 {
                w = pw
                h = ph
                if rawVideoWidth <= 16 || rawVideoHeight <= 16 {
                    rawVideoWidth = Int(pw)
                    rawVideoHeight = Int(ph)
                }
            }
        }
        guard w > 16 && h > 16 else { return }

        useMicroCropForReconfig.toggle()
        let cropValue = useMicroCropForReconfig ? "\(w)x\(max(2, (h - 2) & ~1))+0+0" : ""
        mpv_set_property_string(handle, "video-crop", cropValue)
        applySubtitleOptionsOnQueue(handle, fill: isFillScreenRaw, offset: subPosOffsetRaw)

        if allowRetry && reconfigRetryCount < 1 {
            reconfigRetryCount += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                guard let self else { return }
                let freshSize = self.lastSyncedDrawableSize
                let suspended = self.isAppInactiveOrBackground
                guard !suspended, freshSize.width > 1, freshSize.height > 1 else { return }
                self.queue.async { [weak self] in
                    self?.syncMPVOutputSize(targetPixelSize: freshSize, allowRetry: false)
                }
            }
        }
    }

    private func registerLifecycleObservers() {
        let nc = NotificationCenter.default
        let resign = nc.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleWillResignActive()
        }
        let bg = nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleDidEnterBackground()
        }
        let willFg = nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleWillEnterForeground()
        }
        let active = nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.handleDidBecomeActive()
        }
        lifecycleObservers = [resign, bg, willFg, active]
    }

    private func removeLifecycleObservers() {
        let nc = NotificationCenter.default
        for observer in lifecycleObservers {
            nc.removeObserver(observer)
        }
        lifecycleObservers.removeAll()
    }

    private func persistProgressNow(pushToCloud: Bool, useBackgroundTask: Bool) {
        let fallbackPos = state.currentTime
        let fallbackDur = state.duration
        queue.async { [weak self] in
            guard let self else { return }
            var pos = self.latestPos
            var dur = self.latestDuration
            if let handle = self.mpv, !self.isDestroyed {
                var livePos: Double = 0
                if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &livePos) >= 0 && livePos.isFinite && livePos > 0 {
                    pos = livePos
                    self.latestPos = livePos
                }
                if dur <= 30 {
                    var liveDur: Double = 0
                    if mpv_get_property(handle, "duration", MPV_FORMAT_DOUBLE, &liveDur) >= 0 && liveDur.isFinite && liveDur > 0 {
                        dur = liveDur
                        self.latestDuration = liveDur
                    }
                }
            }
            if pos < 3 && fallbackPos >= 3 { pos = fallbackPos }
            if dur <= 30 && fallbackDur > 30 { dur = fallbackDur }
            if pos >= 3 {
                self.backgroundSavedPosition = max(self.backgroundSavedPosition, pos)
            }
            guard dur > 30, pos >= 3 else { return }
            DispatchQueue.main.async {
                self.state.onProgressUpdate?(pos, dur, pushToCloud, useBackgroundTask)
            }
        }
    }

    private func handleWillResignActive() {
        guard !isDestroyed else { return }
        foregroundStallWatchdog?.cancel()
        foregroundStallWatchdog = nil
        if !isAppInactiveOrBackground {
            isAppInactiveOrBackground = true
            wasPlayingBeforeSuspend = !isPausedRaw
        }
        persistProgressNow(pushToCloud: false, useBackgroundTask: false)
        // Pause promptly so Metal/MoltenVK stops submitting frames before entering background,
        // while keeping the VideoToolbox decoder & 320 MiB RAM cache intact (NO vid=no!).
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            mpv_set_property_string(handle, "pause", "yes")
        }
    }

    private func handleDidEnterBackground() {
        backgroundEnteredAt = Date()
        if !isAppInactiveOrBackground {
            isAppInactiveOrBackground = true
            wasPlayingBeforeSuspend = !isPausedRaw
        }
        guard !isInBackground else { return }
        isInBackground = true
        let fallbackPos = max(latestPos, state.currentTime)
        if fallbackPos >= 3 {
            backgroundSavedPosition = max(backgroundSavedPosition, fallbackPos)
        }
        persistProgressNow(pushToCloud: true, useBackgroundTask: true)
        queue.sync { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            var livePos: Double = 0
            if mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &livePos) >= 0 && livePos.isFinite && livePos >= 3 {
                self.latestPos = livePos
                self.backgroundSavedPosition = max(self.backgroundSavedPosition, livePos)
            }
            mpv_set_property_string(handle, "pause", "yes")
        }
    }

    private func handleWillEnterForeground() {
        view.layoutIfNeeded()
        syncMetalDrawableSize(triggerReconfig: false)
        let proxy = localProxy
        Task.detached(priority: .userInitiated) {
            try? await OpenListServerManager.shared.ensureHealthyOnForeground()
            _ = await proxy?.ensureListenerAliveOnForeground()
        }
        if UIApplication.shared.applicationState == .active {
            resumeVideoAfterForegroundIfNeeded()
        }
    }

    private func handleDidBecomeActive() {
        resumeVideoAfterForegroundIfNeeded()
    }

    private func resumeVideoAfterForegroundIfNeeded() {
        guard isAppInactiveOrBackground else { return }
        let wasInBackground = isInBackground
        isAppInactiveOrBackground = false
        isInBackground = false
        lastForegroundResumedAt = Date()
        recoveryAttemptsSinceForeground = 0
        configureAudioSession()

        let shouldResume = wasPlayingBeforeSuspend
        let mustHardRecover = needsStreamRecoveryOnForeground
        needsStreamRecoveryOnForeground = false

        if mustHardRecover {
            recoverStreamFromSavedPosition(shouldResume: shouldResume)
            return
        }

        // Fast path: decoder, vid track, and 320 MiB mpv RAM cache stayed alive — resume instantaneously!
        view.layoutIfNeeded()
        syncMetalDrawableSize(triggerReconfig: true, forceReconfigCheck: wasInBackground)

        let startCheckPos = max(backgroundSavedPosition, latestPos)
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            if shouldResume {
                mpv_set_property_string(handle, "pause", "no")
            }
        }

        if wasInBackground {
            let proxy = localProxy
            Task { @MainActor [weak self] in
                try? await OpenListServerManager.shared.ensureHealthyOnForeground()
                let rebound = await proxy?.ensureListenerAliveOnForeground() ?? true
                if !rebound, let self, !self.isDestroyed {
                    self.recoverStreamFromSavedPosition(shouldResume: shouldResume)
                }
            }
            if shouldResume {
                foregroundStallWatchdog?.cancel()
                let watchdog = DispatchWorkItem { [weak self] in
                    guard let self, !self.isAppInactiveOrBackground, !self.isRecoveringStream else { return }
                    self.queue.async { [weak self] in
                        guard let self, let handle = self.mpv, !self.isDestroyed else { return }
                        var eofReached: Int32 = 0
                        mpv_get_property(handle, "eof-reached", MPV_FORMAT_FLAG, &eofReached)
                        var livePos: Double = self.latestPos
                        mpv_get_property(handle, "time-pos", MPV_FORMAT_DOUBLE, &livePos)
                        var cacheDur: Double = 0
                        mpv_get_property(handle, "demuxer-cache-duration", MPV_FORMAT_DOUBLE, &cacheDur)
                        let isUnrecoverableEOF = eofReached != 0 && self.latestDuration > 30 && livePos < self.latestDuration - 10
                        let stalledEmptyCache = abs(livePos - startCheckPos) < 0.25 && cacheDur < 1.5 && self.state.isBuffering
                        if isUnrecoverableEOF || stalledEmptyCache {
                            DispatchQueue.main.async {
                                self.recoverStreamFromSavedPosition(shouldResume: shouldResume)
                            }
                        }
                    }
                }
                foregroundStallWatchdog = watchdog
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: watchdog)
            }
        }
    }

    private func makeUpstreamRefresher(for videoPath: String) -> @Sendable () async -> URL? {
        return {
            guard let client = try? await OpenListClient.connect(
                OpenListConstants.makeLocalLoopbackSession(requestTimeout: 10, resourceTimeout: 20),
                password: await MainActor.run { OpenListServerManager.shared.adminPassword() }
            ),
               let details = try? await client.file(at: videoPath) else {
                return nil
            }
            return client.originalURL(for: videoPath, details: details)
        }
    }

    private func recoverStreamFromSavedPosition(shouldResume: Bool) {
        guard !isRecoveringStream, !isDestroyed, recoveryAttemptsSinceForeground < 2 else { return }
        isRecoveringStream = true
        recoveryAttemptsSinceForeground += 1
        foregroundStallWatchdog?.cancel()
        foregroundStallWatchdog = nil

        let targetItem = self.item
        let savedPos = max(backgroundSavedPosition, latestPos, state.currentTime)
        let knownDur = max(latestDuration, state.duration)
        let resumePos: Double
        if knownDur > 30 && savedPos >= knownDur - 5 {
            resumePos = max(0, knownDur - 15)
        } else {
            resumePos = max(0, savedPos)
        }

        state.isBuffering = true
        state.errorMessage = nil

        Task { @MainActor [weak self] in
            defer { self?.isRecoveringStream = false }
            guard let self, !self.isDestroyed else { return }

            try? await OpenListServerManager.shared.ensureHealthyOnForeground()

            var freshUpstreamURL = targetItem.videoURL
            var freshFileSize = targetItem.fileSize
            if let client = try? await OpenListClient.connect(
                OpenListConstants.makeLocalLoopbackSession(requestTimeout: 10, resourceTimeout: 20),
                password: OpenListServerManager.shared.adminPassword()
            ),
               let details = try? await client.file(at: targetItem.videoPath) {
                freshUpstreamURL = client.originalURL(for: targetItem.videoPath, details: details)
                if details.size > 0 {
                    freshFileSize = details.size
                }
            }

            let oldProxy = self.localProxy
            self.localProxy = nil
            oldProxy?.stop()

            var playURL = freshUpstreamURL
            var newProxy: LocalPlaybackProxy?
            if freshFileSize > 0 {
                let is115 = OpenListClient.is115Playback(path: targetItem.videoPath, rawURL: freshUpstreamURL)
                let proxy = LocalPlaybackProxy(
                    upstreamURL: freshUpstreamURL,
                    fileSize: freshFileSize,
                    fileName: targetItem.title,
                    chunkSize: 4 * 1024 * 1024,
                    maxChunks: 8,
                    prefetchAhead: is115 ? 2 : 4,
                    refreshUpstreamURL: self.makeUpstreamRefresher(for: targetItem.videoPath)
                )
                if let startedURL = try? await proxy.start() {
                    newProxy = proxy
                    playURL = startedURL
                } else {
                    proxy.stop()
                }
            }

            guard !self.isDestroyed else {
                newProxy?.stop()
                return
            }
            self.localProxy = newProxy

            self.queue.async { [weak self] in
                guard let self, let handle = self.mpv, !self.isDestroyed else {
                    newProxy?.stop()
                    return
                }
                self.hasAppliedTrackPreferences = false
                let startStr = resumePos >= 3 ? String(format: "%.1f", resumePos) : "none"
                mpv_set_property_string(handle, "start", startStr)
                self.runCommand(handle, "loadfile", [playURL.absoluteString, "replace"])
                var speed = self.playbackSpeedRaw
                mpv_set_property(handle, "speed", MPV_FORMAT_DOUBLE, &speed)
                mpv_set_property_string(handle, "vid", "auto")
                self.applySubtitleOptionsOnQueue(handle, fill: self.isFillScreenRaw, offset: self.subPosOffsetRaw)
                mpv_set_property_string(handle, "pause", shouldResume ? "no" : "yes")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                self?.scheduleVideoOutputSync(delay: 0.0)
            }
        }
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
        checkError(mpv_set_option_string(handle, "cache-secs", "60"))
        checkError(mpv_set_option_string(handle, "demuxer-readahead-secs", "45"))
        checkError(mpv_set_option_string(handle, "demuxer-max-bytes", "320MiB"))
        checkError(mpv_set_option_string(handle, "demuxer-max-back-bytes", "64MiB"))
        checkError(mpv_set_option_string(handle, "stream-buffer-size", "4MiB"))
        checkError(mpv_set_option_string(handle, "cache-pause", "yes"))
        checkError(mpv_set_option_string(handle, "cache-pause-initial", "yes"))
        checkError(mpv_set_option_string(handle, "cache-pause-wait", "1.5"))
        checkError(mpv_set_option_string(handle, "demuxer-hysteresis-secs", "8"))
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
        let initialFill = isFillScreenRaw
        let initialOffset = subPosOffsetRaw
        let initialSubPos = max(60, min(100, (initialFill ? 94 : 98) + initialOffset))
        if abs(playbackSpeedRaw - 1.0) > 0.01 {
            checkError(mpv_set_option_string(handle, "speed", String(format: "%.2f", playbackSpeedRaw)))
        }
        checkError(mpv_set_option_string(handle, "panscan", initialFill ? "1.0" : "0.0"))
        checkError(mpv_set_option_string(handle, "blend-subtitles", "no"))
        checkError(mpv_set_option_string(handle, "sub-scale-by-window", "yes"))
        checkError(mpv_set_option_string(handle, "sub-use-margins", "yes"))
        checkError(mpv_set_option_string(handle, "sub-ass-force-margins", initialFill ? "yes" : "no"))
        checkError(mpv_set_option_string(handle, "stretch-image-subs-to-screen", initialFill ? "yes" : "no"))
        checkError(mpv_set_option_string(handle, "sub-pos", "\(initialSubPos)"))
        checkError(mpv_set_option_string(handle, "force-media-title", item.title))

        if !item.subtitles.isEmpty {
            let paths = item.subtitles.map(\.localURL.path).joined(separator: ":")
            checkError(mpv_set_option_string(handle, "sub-files", paths))
            checkError(mpv_set_option_string(handle, "sid", "auto"))
        } else if let subURL = item.subtitleURL {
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
        let targetItem = self.item
        guard targetItem.fileSize > 0 else {
            queue.async { [weak self] in
                guard let self, let handle = self.mpv, !self.isDestroyed else { return }
                self.runCommand(handle, "loadfile", [targetItem.videoURL.absoluteString, "replace"])
            }
            return
        }
        let is115 = OpenListClient.is115Playback(path: targetItem.videoPath, rawURL: targetItem.videoURL)
        let proxy = LocalPlaybackProxy(
            upstreamURL: targetItem.videoURL,
            fileSize: targetItem.fileSize,
            fileName: targetItem.title,
            chunkSize: 4 * 1024 * 1024,
            maxChunks: 8,
            prefetchAhead: is115 ? 2 : 4,
            refreshUpstreamURL: makeUpstreamRefresher(for: targetItem.videoPath)
        )
        self.localProxy = proxy
        Task.detached(priority: .userInitiated) { [weak self] in
            let playURL = (try? await proxy.start()) ?? targetItem.videoURL
            guard let self else {
                proxy.stop()
                return
            }
            self.queue.async { [weak self] in
                guard let self, let handle = self.mpv, !self.isDestroyed else {
                    proxy.stop()
                    return
                }
                self.runCommand(handle, "loadfile", [playURL.absoluteString, "replace"])
            }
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

    func setSpeed(_ speed: Double, rememberForRecovery: Bool = true) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            if rememberForRecovery {
                self.playbackSpeedRaw = speed
            }
            var value = speed
            mpv_set_property(handle, "speed", MPV_FORMAT_DOUBLE, &value)
        }
    }

    func setAudioTrack(_ id: Int, preference: TrackSelectionPreference? = nil) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            if let preference {
                self.initialAudioPref = preference
            }
            mpv_set_property_string(handle, "aid", "\(id)")
        }
    }

    func setSubtitleTrack(_ id: Int?, preference: TrackSelectionPreference? = nil) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            if let preference {
                self.initialSubtitlePref = preference
            }
            if let id {
                mpv_set_property_string(handle, "sid", "\(id)")
            } else {
                mpv_set_property_string(handle, "sid", "no")
            }
        }
    }

    func setAspectFill(_ fill: Bool, subPosOffset: Int = 0) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.isFillScreenRaw = fill
            self.subPosOffsetRaw = subPosOffset
            self.applySubtitleOptionsOnQueue(handle, fill: fill, offset: subPosOffset)
        }
    }

    func applySubtitleLayout(isFillScreen: Bool, subPosOffset: Int) {
        queue.async { [weak self] in
            guard let self, let handle = self.mpv, !self.isDestroyed else { return }
            self.isFillScreenRaw = isFillScreen
            self.subPosOffsetRaw = subPosOffset
            self.applySubtitleOptionsOnQueue(handle, fill: isFillScreen, offset: subPosOffset)
        }
    }

    private func applySubtitleOptionsOnQueue(_ handle: OpaquePointer, fill: Bool, offset: Int) {
        let clampedPos = max(60, min(100, (fill ? 94 : 98) + offset))
        mpv_set_property_string(handle, "panscan", fill ? "1.0" : "0.0")
        mpv_set_property_string(handle, "blend-subtitles", "no")
        mpv_set_property_string(handle, "sub-scale-by-window", "yes")
        mpv_set_property_string(handle, "sub-use-margins", "yes")
        mpv_set_property_string(handle, "sub-ass-force-margins", fill ? "yes" : "no")
        mpv_set_property_string(handle, "stretch-image-subs-to-screen", fill ? "yes" : "no")
        mpv_set_property_string(handle, "sub-pos", "\(clampedPos)")
    }

    func teardownAsync() {
        if Thread.isMainThread {
            pendingResizeWorkItem?.cancel()
            pendingResizeWorkItem = nil
            foregroundStallWatchdog?.cancel()
            foregroundStallWatchdog = nil
            removeLifecycleObservers()
            UIApplication.shared.isIdleTimerDisabled = false
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.pendingResizeWorkItem?.cancel()
                self?.pendingResizeWorkItem = nil
                self?.foregroundStallWatchdog?.cancel()
                self?.foregroundStallWatchdog = nil
                self?.removeLifecycleObservers()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        let proxyToStop = localProxy
        localProxy = nil
        proxyToStop?.stop()
        queue.async { [weak self] in
            guard let self, !self.isDestroyed, let handle = self.mpv else { return }
            self.isDestroyed = true
            let finalPos = max(self.latestPos, self.backgroundSavedPosition)
            let finalDur = self.latestDuration
            mpv_set_wakeup_callback(handle, nil, nil)
            self.mpv = nil
            mpv_terminate_destroy(handle)
            if finalDur > 30 && finalPos >= 3 {
                DispatchQueue.main.async {
                    self.state.onProgressUpdate?(finalPos, finalDur, true, true)
                }
            }
        }
    }

    func teardown() {
        if Thread.isMainThread {
            pendingResizeWorkItem?.cancel()
            pendingResizeWorkItem = nil
            foregroundStallWatchdog?.cancel()
            foregroundStallWatchdog = nil
            removeLifecycleObservers()
            UIApplication.shared.isIdleTimerDisabled = false
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.pendingResizeWorkItem?.cancel()
                self?.pendingResizeWorkItem = nil
                self?.foregroundStallWatchdog?.cancel()
                self?.foregroundStallWatchdog = nil
                self?.removeLifecycleObservers()
                UIApplication.shared.isIdleTimerDisabled = false
            }
        }
        let proxyToStop = localProxy
        localProxy = nil
        proxyToStop?.stop()
        var finalPos: Double = 0
        var finalDur: Double = 0
        var didTearDown = false
        queue.sync {
            guard !isDestroyed, let handle = mpv else { return }
            isDestroyed = true
            didTearDown = true
            finalPos = max(latestPos, backgroundSavedPosition)
            finalDur = latestDuration
            mpv_set_wakeup_callback(handle, nil, nil)
            mpv = nil
            mpv_terminate_destroy(handle)
        }
        if didTearDown && finalDur > 30 && finalPos >= 3 {
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self.state.onProgressUpdate?(finalPos, finalDur, true, false)
                }
            } else {
                DispatchQueue.main.async {
                    self.state.onProgressUpdate?(finalPos, finalDur, true, false)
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
                        if !self.didTriggerInitialLoadedSync {
                            self.didTriggerInitialLoadedSync = true
                            self.scheduleVideoOutputSync(delay: 0.08)
                        }
                    }
                case MPV_EVENT_END_FILE:
                    if let endInfo = UnsafePointer<mpv_event_end_file>(OpaquePointer(event.pointee.data))?.pointee {
                        let isErr = endInfo.reason == MPV_END_FILE_REASON_ERROR
                        let isUnexpectedEOF = endInfo.reason == MPV_END_FILE_REASON_EOF
                            && self.latestDuration > 30
                            && self.latestPos > 3
                            && self.latestPos < self.latestDuration - 10
                        if isErr || isUnexpectedEOF {
                            let errCode = endInfo.error
                            let msg = isErr ? String(cString: mpv_error_string(errCode)) : "流意外断开"
                            DispatchQueue.main.async {
                                if self.isRecoveringStream { return }
                                if self.isAppInactiveOrBackground {
                                    self.needsStreamRecoveryOnForeground = true
                                    return
                                }
                                let recentlyResumed = self.lastForegroundResumedAt.map { Date().timeIntervalSince($0) < 12 } ?? false
                                if recentlyResumed && self.recoveryAttemptsSinceForeground < 2 {
                                    self.recoverStreamFromSavedPosition(shouldResume: self.wasPlayingBeforeSuspend || !self.isPausedRaw)
                                    return
                                }
                                if isErr {
                                    self.state.isBuffering = false
                                    self.state.errorMessage = "原画流播放失败：\(msg)"
                                }
                            }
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
            isPausedRaw = paused
            let pos = latestPos
            let dur = latestDuration
            DispatchQueue.main.async {
                self.state.isPaused = paused
                if paused && dur > 30 && pos >= 3 && !self.isAppInactiveOrBackground {
                    self.state.onProgressUpdate?(pos, dur, true, false)
                }
            }
        case "paused-for-cache":
            let buffering = UnsafePointer<Int32>(OpaquePointer(data)).pointee != 0
            DispatchQueue.main.async { self.state.isBuffering = buffering }
        case "time-pos":
            let pos = UnsafePointer<Double>(OpaquePointer(data)).pointee
            latestPos = pos
            if pos >= 3 {
                backgroundSavedPosition = max(backgroundSavedPosition, pos)
            }
            if now - lastProgressEmit >= 5.0 && pos >= 3 && latestDuration > 30 {
                lastProgressEmit = now
                let dur = latestDuration
                DispatchQueue.main.async {
                    self.state.onProgressUpdate?(pos, dur, false, false)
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
            let value = Int(UnsafePointer<Int64>(OpaquePointer(data)).pointee)
            videoWidth = value
            if !useMicroCropForReconfig && value > 16 {
                rawVideoWidth = max(rawVideoWidth, value)
            }
            updateBadge()
        case "video-params/h":
            let value = Int(UnsafePointer<Int64>(OpaquePointer(data)).pointee)
            videoHeight = value
            if !useMicroCropForReconfig && value > 16 {
                rawVideoHeight = max(rawVideoHeight, value)
            }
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

    private static func formatFileSize(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "—" }
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1f GB", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        if mb >= 1.0 {
            return String(format: "%.0f MB", mb)
        }
        return String(format: "%.0f KB", Double(bytes) / 1024.0)
    }

    private func updateBadge() {
        var parts: [String] = []
        let resolutionText = (videoWidth > 0 && videoHeight > 0) ? "\(videoWidth) × \(videoHeight)" : "检测中…"
        if videoWidth > 0 && videoHeight > 0 {
            parts.append("\(videoWidth)×\(videoHeight)")
        }
        let shortCodec = videoCodec.components(separatedBy: " ").first ?? videoCodec
        let codecText = videoCodec.isEmpty ? "—" : shortCodec
        if !videoCodec.isEmpty {
            parts.append(shortCodec)
        }
        let hwdecLabel: String
        if !hwdecCurrent.isEmpty && hwdecCurrent != "no" {
            parts.append("硬解")
            hwdecLabel = "VideoToolbox 硬解"
        } else {
            hwdecLabel = videoCodec.isEmpty ? "—" : "软件解码"
        }
        let drLabel = isHDR ? "HDR" : "SDR"
        if isHDR {
            parts.append("HDR")
        }
        let audioText = audioCodec.isEmpty ? "—" : audioCodec
        if !audioCodec.isEmpty {
            parts.append(audioCodec)
        }
        if item.fileSize > 0 {
            let gb = Double(item.fileSize) / 1_073_741_824.0
            if gb >= 1.0 {
                parts.append(String(format: "%.1f GB 原盘", gb))
            }
        }
        let fileSizeLabel = Self.formatFileSize(item.fileSize)
        let text = parts.isEmpty ? "原画直出" : parts.joined(separator: " · ")
        DispatchQueue.main.async {
            self.state.videoBadge = text
            self.state.videoResolutionText = resolutionText
            self.state.videoCodecText = codecText
            self.state.hwdecText = hwdecLabel
            self.state.dynamicRangeText = drLabel
            self.state.audioCodecText = audioText
            self.state.fileSizeText = fileSizeLabel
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
        if !hasAppliedTrackPreferences && (!audios.isEmpty || !subs.isEmpty) {
            hasAppliedTrackPreferences = true
            if let audioPref = initialAudioPref,
               let matched = MediaPlaybackPreferenceStore.matchTrack(audioPref, in: audios, preferExactID: preferExactTrackID),
               matched.id != selectedAudio {
                mpv_set_property_string(handle, "aid", "\(matched.id)")
                selectedAudio = matched.id
            }
            if let subPref = initialSubtitlePref {
                if subPref.isDisabled {
                    if selectedSub != nil {
                        mpv_set_property_string(handle, "sid", "no")
                        selectedSub = nil
                    }
                } else if let matched = MediaPlaybackPreferenceStore.matchTrack(subPref, in: subs, preferExactID: preferExactTrackID),
                          matched.id != selectedSub {
                    mpv_set_property_string(handle, "sid", "\(matched.id)")
                    selectedSub = matched.id
                }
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

// MARK: - Loopback Concurrent Prefetch Proxy (4 MB x 8 = 32 MB LRU)

private final class ProxyResumeFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

private final class LocalPlaybackChunkStore: @unchecked Sendable {
    let chunkSize: Int64
    private let maxChunks: Int
    private let lock = NSLock()
    private var chunks: [Int64: Data] = [:]
    private var lru: [Int64] = []
    private var inflight: [Int64: Task<Data, Error>] = [:]
    private var closed = false

    init(chunkSize: Int64, maxChunks: Int) {
        self.chunkSize = chunkSize
        self.maxChunks = maxChunks
    }

    func reset() {
        let tasks: [Task<Data, Error>] = lock.withLock {
            closed = true
            let list = Array(inflight.values)
            inflight.removeAll()
            chunks.removeAll()
            lru.removeAll()
            return list
        }
        tasks.forEach { $0.cancel() }
    }

    func cached(_ index: Int64) -> Data? {
        lock.withLock {
            guard let d = chunks[index] else { return nil }
            if let pos = lru.firstIndex(of: index) { lru.remove(at: pos) }
            lru.append(index)
            return d
        }
    }

    func store(_ index: Int64, data: Data) {
        lock.withLock {
            guard !closed else { return }
            chunks[index] = data
            if let pos = lru.firstIndex(of: index) { lru.remove(at: pos) }
            lru.append(index)
            while lru.count > maxChunks {
                chunks.removeValue(forKey: lru.removeFirst())
            }
        }
    }

    func task(for index: Int64, make: () -> Task<Data, Error>) -> Task<Data, Error>? {
        lock.withLock {
            guard !closed else { return nil }
            if let existing = inflight[index] { return existing }
            let created = make()
            inflight[index] = created
            return created
        }
    }

    func finish(_ index: Int64) {
        _ = lock.withLock { inflight.removeValue(forKey: index) }
    }

    func skipPrefetch(_ index: Int64) -> Bool {
        lock.withLock { closed || chunks[index] != nil || inflight[index] != nil }
    }
}

private final class LocalPlaybackProxy: @unchecked Sendable {
    private var currentUpstreamURL: URL
    private let fileSize: Int64
    private let videoExt: String
    private let store: LocalPlaybackChunkStore
    private let prefetchAhead: Int
    private let refreshUpstreamURL: (@Sendable () async -> URL?)?
    private let queue = DispatchQueue(label: "com.openlist.local-playback-proxy", qos: .userInitiated)
    private var currentSession: URLSession
    private let token = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
    private let lock = NSLock()
    private var listener: NWListener?
    private var boundPort: UInt16 = 0
    private var listenerAlive = false
    private var isStopped = false
    private var inflightRefreshTask: Task<URL?, Never>?
    private var activeHandlers: [UUID: LocalPlaybackConnHandler] = [:]

    var isHealthy: Bool {
        lock.withLock { !isStopped && listenerAlive && listener != nil }
    }

    private static func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 20
        cfg.timeoutIntervalForResource = 120
        cfg.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: cfg)
    }

    private static func normalizeLoopback(_ url: URL) -> URL {
        if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           comps.host == "localhost" || comps.host == "127.0.0.1" {
            comps.host = "127.0.0.1"
            return comps.url ?? url
        }
        return url
    }

    init(
        upstreamURL: URL,
        fileSize: Int64,
        fileName: String,
        chunkSize: Int64,
        maxChunks: Int,
        prefetchAhead: Int,
        refreshUpstreamURL: (@Sendable () async -> URL?)? = nil
    ) {
        self.currentUpstreamURL = Self.normalizeLoopback(upstreamURL)
        self.fileSize = fileSize
        let rawExt = (fileName as NSString).pathExtension.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        self.videoExt = rawExt.isEmpty ? "mp4" : rawExt
        self.store = LocalPlaybackChunkStore(chunkSize: chunkSize, maxChunks: maxChunks)
        self.prefetchAhead = prefetchAhead
        self.refreshUpstreamURL = refreshUpstreamURL
        self.currentSession = Self.makeSession()
    }

    func start() async throws -> URL {
        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOpts)
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let nwListener = try NWListener(using: params)
        lock.withLock { listener = nwListener }

        let port: UInt16 = try await withCheckedThrowingContinuation { cont in
            let flag = ProxyResumeFlag()
            nwListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if let p = nwListener.port?.rawValue {
                        self?.lock.withLock {
                            self?.boundPort = p
                            self?.listenerAlive = true
                        }
                        if flag.claim() { cont.resume(returning: p) }
                    }
                case .failed(let err):
                    self?.lock.withLock { self?.listenerAlive = false }
                    if flag.claim() { cont.resume(throwing: err) }
                case .cancelled:
                    self?.lock.withLock { self?.listenerAlive = false }
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.serve(conn)
            }
            nwListener.start(queue: self.queue)
        }

        prewarm()
        guard let url = URL(string: "http://127.0.0.1:\(port)/stream/\(token)/video.\(videoExt)") else {
            let fallback = lock.withLock { currentUpstreamURL }
            stop()
            return fallback
        }
        return url
    }

    /// Rebinds NWListener onto the exact same loopback port while keeping all cached 4 MB chunks intact.
    func ensureListenerAliveOnForeground() async -> Bool {
        let (stopped, healthy, port, deadListener, oldSession): (Bool, Bool, UInt16, NWListener?, URLSession?) = lock.withLock {
            if isStopped { return (true, false, 0, nil, nil) }
            if listenerAlive && listener != nil { return (false, true, boundPort, nil, nil) }
            let curListener = listener
            let curSession = currentSession
            listener = nil
            listenerAlive = false
            currentSession = Self.makeSession()
            return (false, false, boundPort, curListener, curSession)
        }
        if stopped { return false }
        if healthy { return true }
        guard port > 0, let nwPort = NWEndpoint.Port(rawValue: port) else { return false }

        deadListener?.cancel()
        oldSession?.invalidateAndCancel()

        let tcpOpts = NWProtocolTCP.Options()
        tcpOpts.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcpOpts)
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)
        guard let nwListener = try? NWListener(using: params) else { return false }
        let shouldCancel = lock.withLock { () -> Bool in
            if isStopped { return true }
            listener = nwListener
            return false
        }
        if shouldCancel {
            nwListener.cancel()
            return false
        }

        return await withCheckedContinuation { cont in
            let flag = ProxyResumeFlag()
            nwListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.lock.withLock { self?.listenerAlive = true }
                    if flag.claim() { cont.resume(returning: true) }
                case .failed:
                    self?.lock.withLock { self?.listenerAlive = false }
                    if flag.claim() { cont.resume(returning: false) }
                case .cancelled:
                    self?.lock.withLock { self?.listenerAlive = false }
                    if flag.claim() { cont.resume(returning: false) }
                default:
                    break
                }
            }
            nwListener.newConnectionHandler = { [weak self] conn in
                self?.serve(conn)
            }
            nwListener.start(queue: self.queue)
        }
    }

    private func refreshUpstreamIfNeeded() async -> URL? {
        guard let refresher = refreshUpstreamURL else { return nil }
        let task: Task<URL?, Never>? = lock.withLock {
            if isStopped { return nil }
            if let existing = inflightRefreshTask { return existing }
            let created = Task.detached(priority: .userInitiated) {
                await refresher()
            }
            inflightRefreshTask = created
            return created
        }
        guard let task else { return nil }
        let refreshed = await task.value
        lock.withLock {
            inflightRefreshTask = nil
            if let refreshed, !isStopped {
                currentUpstreamURL = Self.normalizeLoopback(refreshed)
            }
        }
        return refreshed.map(Self.normalizeLoopback)
    }

    func stop() {
        let (l, handlers, sess, refresh) = lock.withLock { () -> (NWListener?, [LocalPlaybackConnHandler], URLSession, Task<URL?, Never>?) in
            isStopped = true
            let cur = listener
            let hs = Array(activeHandlers.values)
            let s = currentSession
            let r = inflightRefreshTask
            listener = nil
            listenerAlive = false
            inflightRefreshTask = nil
            activeHandlers.removeAll()
            return (cur, hs, s, r)
        }
        refresh?.cancel()
        l?.cancel()
        handlers.forEach { $0.cancel() }
        store.reset()
        sess.invalidateAndCancel()
    }

    private func prewarm() {
        guard fileSize > 0 else { return }
        let totalChunks = (fileSize + store.chunkSize - 1) / store.chunkSize
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            _ = try? await self.chunk(0)
            if totalChunks > 1 { _ = try? await self.chunk(totalChunks - 1) }
        }
    }

    private func readSlice(offset: Int64, maxLen: Int) async throws -> Data {
        guard offset < fileSize else { return Data() }
        let idx = offset / store.chunkSize
        let inChunk = Int(offset % store.chunkSize)
        let data = try await chunk(idx)
        schedulePrefetch(after: idx)
        guard inChunk < data.count else { return Data() }
        let end = min(data.count, inChunk + maxLen)
        return data.subdata(in: inChunk..<end)
    }

    private func schedulePrefetch(after index: Int64) {
        let totalChunks = (fileSize + store.chunkSize - 1) / store.chunkSize
        for d in 1...prefetchAhead {
            let next = index + Int64(d)
            guard next < totalChunks else { break }
            if store.skipPrefetch(next) { continue }
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                _ = try? await self.chunk(next)
            }
        }
    }

    private func chunk(_ index: Int64) async throws -> Data {
        if let hit = store.cached(index) { return hit }
        let start = index * store.chunkSize
        let end = min(fileSize - 1, start + store.chunkSize - 1)
        let task = store.task(for: index) {
            Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { throw CancellationError() }
                let backoffs: [UInt64] = [0, 200_000_000, 500_000_000]
                var lastErr: Error = URLError(.unknown)
                var didRefreshURL = false
                for delay in backoffs {
                    if Task.isCancelled { throw CancellationError() }
                    if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
                    if Task.isCancelled { throw CancellationError() }
                    let (upstream, sess) = self.lock.withLock { (self.currentUpstreamURL, self.currentSession) }
                    do {
                        var req = URLRequest(url: upstream, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                        req.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                        let (data, resp) = try await sess.data(for: req)
                        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                            if !didRefreshURL && (http.statusCode == 401 || http.statusCode == 403 || http.statusCode == 410) {
                                didRefreshURL = true
                                if let refreshed = await self.refreshUpstreamIfNeeded() {
                                    var retryReq = URLRequest(url: refreshed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                                    retryReq.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
                                    let (retryData, retryResp) = try await sess.data(for: retryReq)
                                    if let retryHTTP = retryResp as? HTTPURLResponse, retryHTTP.statusCode < 400, !retryData.isEmpty {
                                        return retryData
                                    }
                                }
                            }
                            throw URLError(.badServerResponse)
                        }
                        if !data.isEmpty { return data }
                    } catch {
                        if error is CancellationError { throw error }
                        lastErr = error
                    }
                }
                throw lastErr
            }
        }
        guard let task else { throw CancellationError() }
        do {
            let data = try await task.value
            store.store(index, data: data)
            store.finish(index)
            return data
        } catch {
            store.finish(index)
            throw error
        }
    }

    private func serve(_ conn: NWConnection) {
        let handler = LocalPlaybackConnHandler(conn: conn, proxy: self, queue: queue) { [weak self] finishedID in
            guard let self else { return }
            _ = self.lock.withLock {
                self.activeHandlers.removeValue(forKey: finishedID)
            }
        }
        lock.withLock {
            activeHandlers[handler.id] = handler
        }
        handler.start()
    }

    fileprivate func videoMime() -> String {
        switch videoExt {
        case "mkv": return "video/x-matroska"
        case "mov": return "video/quicktime"
        case "ts", "m2ts": return "video/mp2t"
        case "webm": return "video/webm"
        case "avi": return "video/x-msvideo"
        default: return "video/mp4"
        }
    }

    fileprivate final class LocalPlaybackConnHandler: @unchecked Sendable {
        let id = UUID()
        private let conn: NWConnection
        private let proxy: LocalPlaybackProxy
        private let queue: DispatchQueue
        private let onFinished: (UUID) -> Void
        private var headerBuf = Data()
        private var streamTask: Task<Void, Never>?
        private var closed = false

        init(conn: NWConnection, proxy: LocalPlaybackProxy, queue: DispatchQueue, onFinished: @escaping (UUID) -> Void) {
            self.conn = conn
            self.proxy = proxy
            self.queue = queue
            self.onFinished = onFinished
        }

        func cancel() {
            queue.async { [self] in
                cleanup()
            }
        }

        func start() {
            conn.stateUpdateHandler = { [weak self] st in
                guard let self else { return }
                switch st {
                case .ready: self.readHeaders()
                case .failed, .cancelled: self.cleanup()
                default: break
                }
            }
            conn.start(queue: queue)
        }

        private func cleanup() {
            guard !closed else { return }
            closed = true
            streamTask?.cancel()
            streamTask = nil
            conn.cancel()
            onFinished(id)
        }

        private func readHeaders() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, done, err in
                guard let self, !self.closed else { return }
                if err != nil { self.cleanup(); return }
                if let data { self.headerBuf.append(data) }
                if let end = self.headerBuf.range(of: Data("\r\n\r\n".utf8)) {
                    let req = self.headerBuf.subdata(in: 0..<end.lowerBound)
                    self.handle(req)
                    return
                }
                if done || self.headerBuf.count > 65_536 {
                    self.sendRaw("HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                    return
                }
                self.readHeaders()
            }
        }

        private func watchDisconnect() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] _, _, done, err in
                guard let self, !self.closed else { return }
                if done || err != nil { self.cleanup(); return }
                self.watchDisconnect()
            }
        }

        private func handle(_ data: Data) {
            let lines = String(decoding: data, as: UTF8.self).components(separatedBy: "\r\n")
            guard let first = lines.first else { cleanup(); return }
            let parts = first.split(separator: " ")
            guard parts.count >= 2 else { cleanup(); return }
            let method = String(parts[0]).uppercased()
            let path = (String(parts[1]).split(separator: "?").first.map(String.init)) ?? ""
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                if let idx = line.firstIndex(of: ":") {
                    headers[String(line[..<idx]).trimmingCharacters(in: .whitespaces).lowercased()] =
                        String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
                }
            }
            if method == "OPTIONS" {
                sendRaw("HTTP/1.1 200 OK\r\nAllow: GET, HEAD, OPTIONS\r\nAccept-Ranges: bytes\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            }
            guard method == "GET" || method == "HEAD" else {
                sendRaw("HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            }
            guard path.hasPrefix("/stream/\(proxy.token)/video.") else {
                sendRaw("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            }
            let total = proxy.fileSize
            guard let (code, reason, start, end) = parseRange(headers["range"], total: total) else {
                sendRaw("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            }
            let len = end - start + 1
            var hdr = "HTTP/1.1 \(code) \(reason)\r\nContent-Type: \(proxy.videoMime())\r\nAccept-Ranges: bytes\r\nContent-Length: \(len)\r\n"
            if code == 206 { hdr += "Content-Range: bytes \(start)-\(end)/\(total)\r\n" }
            hdr += "Connection: close\r\n\r\n"
            if method == "HEAD" { sendRaw(hdr); return }

            watchDisconnect()
            streamTask = Task.detached(priority: .userInitiated) { [weak self] in
                guard let self else { return }
                do {
                    try await self.sendChunk(Data(hdr.utf8))
                    var cursor = start
                    while cursor <= end && !Task.isCancelled && !self.closed {
                        let want = Int(min(Int64(256 * 1024), end - cursor + 1))
                        let slice = try await self.proxy.readSlice(offset: cursor, maxLen: want)
                        if slice.isEmpty { break }
                        try await self.sendChunk(slice)
                        cursor += Int64(slice.count)
                    }
                } catch {}
                self.queue.async { [weak self] in self?.cleanup() }
            }
        }

        private func sendChunk(_ data: Data) async throws {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                conn.send(content: data, completion: .contentProcessed { err in
                    if let err { cont.resume(throwing: err) } else { cont.resume() }
                })
            }
        }

        private func sendRaw(_ text: String) {
            conn.send(content: Data(text.utf8), isComplete: true, completion: .contentProcessed { [weak self] _ in
                self?.cleanup()
            })
        }

        private func parseRange(_ hdr: String?, total: Int64) -> (Int, String, Int64, Int64)? {
            guard let hdr, !hdr.isEmpty else { return (200, "OK", 0, max(0, total - 1)) }
            let clean = hdr.trimmingCharacters(in: .whitespaces).lowercased()
            guard clean.hasPrefix("bytes=") else { return (200, "OK", 0, max(0, total - 1)) }
            let spec = String(clean.dropFirst(6)).split(separator: ",").first.map(String.init) ?? ""
            let bounds = spec.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
            guard bounds.count == 2 else { return nil }
            if bounds[0].isEmpty, let suffix = Int64(bounds[1]), suffix > 0 {
                return (206, "Partial Content", max(0, total - suffix), max(0, total - 1))
            }
            guard let start = Int64(bounds[0]), start >= 0, start < total else { return nil }
            let end: Int64
            if bounds[1].isEmpty { end = total - 1 }
            else if let r = Int64(bounds[1]) { end = min(total - 1, r) }
            else { return nil }
            guard end >= start else { return nil }
            return (206, "Partial Content", start, end)
        }
    }
}
