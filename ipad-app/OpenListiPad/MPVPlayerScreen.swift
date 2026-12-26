import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

private enum GesturePanMode {
    case horizontalSeek
    case brightness
    case volume
    case ignored
}

/// Manages system volume mutations WITHOUT placing a visible MPVolumeView in the key window,
/// so iOS preserves and renders its native system volume HUD.
@MainActor
private final class SystemVolumeBridge: ObservableObject {
    private let volumeView: MPVolumeView = {
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 1, height: 1))
        view.showsVolumeSlider = true
        view.isHidden = true
        view.isUserInteractionEnabled = false
        return view
    }()

    private var slider: UISlider? {
        volumeView.subviews.compactMap { $0 as? UISlider }.first
    }

    func currentVolume() -> Float {
        AVAudioSession.sharedInstance().outputVolume
    }

    func setVolume(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        if let s = slider {
            s.setValue(clamped, animated: false)
            s.sendActions(for: .valueChanged)
        }
    }
}

private struct PlayerGestureOverlay: UIViewRepresentable {
    let onSingleTap: () -> Void
    let onDoubleTap: (CGPoint, CGFloat) -> Void
    let onLongPressBegan: () -> Void
    let onLongPressEnded: () -> Void
    let onSeekChanged: (Double) -> Void
    let onSeekEnded: () -> Void
    let onBrightnessChanged: (Double) -> Void
    let onBrightnessEnded: () -> Void
    let onVolumeDragBegan: () -> Float
    let onVolumeChanged: (Float) -> Void
    let onVolumeEnded: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isMultipleTouchEnabled = false

        let coord = context.coordinator

        let doubleTap = UITapGestureRecognizer(target: coord, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = coord

        let singleTap = UITapGestureRecognizer(target: coord, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.delegate = coord

        let longPress = UILongPressGestureRecognizer(target: coord, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.35
        longPress.allowableMovement = 20
        longPress.delegate = coord

        let pan = UIPanGestureRecognizer(target: coord, action: #selector(Coordinator.handlePan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = coord

        coord.longPressRecognizer = longPress
        coord.panRecognizer = pan

        view.addGestureRecognizer(doubleTap)
        view.addGestureRecognizer(singleTap)
        view.addGestureRecognizer(longPress)
        view.addGestureRecognizer(pan)

        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: PlayerGestureOverlay
        weak var longPressRecognizer: UILongPressGestureRecognizer?
        weak var panRecognizer: UIPanGestureRecognizer?

        private var panMode: GesturePanMode?
        private var panStartLocation: CGPoint = .zero
        private var dragStartBrightness: Double = 0.5
        private var dragStartVolume: Float = 0.5
        private var isLongPressActive = false

        init(parent: PlayerGestureOverlay) {
            self.parent = parent
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === longPressRecognizer, let pan = panRecognizer {
                if pan.state == .began || pan.state == .changed { return false }
            }
            if gestureRecognizer === panRecognizer && isLongPressActive {
                return false
            }
            return true
        }

        @objc func handleSingleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended else { return }
            parent.onSingleTap()
        }

        @objc func handleDoubleTap(_ gr: UITapGestureRecognizer) {
            guard gr.state == .ended, let view = gr.view else { return }
            parent.onDoubleTap(gr.location(in: view), max(view.bounds.width, 1))
        }

        @objc func handleLongPress(_ gr: UILongPressGestureRecognizer) {
            switch gr.state {
            case .began:
                guard panMode == nil else { return }
                isLongPressActive = true
                let generator = UIImpactFeedbackGenerator(style: .medium)
                generator.impactOccurred()
                parent.onLongPressBegan()
            case .ended, .cancelled, .failed:
                if isLongPressActive {
                    isLongPressActive = false
                    parent.onLongPressEnded()
                }
            default:
                break
            }
        }

        @objc func handlePan(_ gr: UIPanGestureRecognizer) {
            guard let view = gr.view else { return }
            let bounds = view.bounds
            let translation = gr.translation(in: view)

            switch gr.state {
            case .began:
                panMode = nil
                panStartLocation = gr.location(in: view)
            case .changed:
                if panMode == nil {
                    let dx = abs(translation.x)
                    let dy = abs(translation.y)
                    guard max(dx, dy) >= 10 else { return }

                    if dx > dy {
                        panMode = .horizontalSeek
                    } else {
                        let isLandscape = bounds.width > bounds.height
                        let inEdgeZone = panStartLocation.y < 36 || panStartLocation.y > bounds.height - 36
                        if !isLandscape || inEdgeZone {
                            panMode = .ignored
                            return
                        }
                        if panStartLocation.x < bounds.width * 0.5 {
                            panMode = .brightness
                            dragStartBrightness = Double(
                                view.window?.windowScene?.screen.brightness ?? UIScreen.main.brightness
                            )
                        } else {
                            panMode = .volume
                            dragStartVolume = parent.onVolumeDragBegan()
                        }
                    }
                }

                switch panMode {
                case .horizontalSeek:
                    let span = max(Double(bounds.width), 200.0)
                    let deltaSeconds = (Double(translation.x) / span) * 180.0
                    parent.onSeekChanged(deltaSeconds)
                case .brightness:
                    let span = max(Double(bounds.height) * 0.65, 160.0)
                    let next = max(0.0, min(1.0, dragStartBrightness + Double(-translation.y) / span))
                    if let screen = view.window?.windowScene?.screen {
                        screen.brightness = CGFloat(next)
                    } else {
                        UIScreen.main.brightness = CGFloat(next)
                    }
                    parent.onBrightnessChanged(next)
                case .volume:
                    let span = max(Double(bounds.height) * 0.65, 160.0)
                    let next = Float(max(0.0, min(1.0, Double(dragStartVolume) + Double(-translation.y) / span)))
                    parent.onVolumeChanged(next)
                case .ignored, .none:
                    break
                }
            case .ended, .cancelled, .failed:
                switch panMode {
                case .horizontalSeek:
                    parent.onSeekEnded()
                case .brightness:
                    parent.onBrightnessEnded()
                case .volume:
                    parent.onVolumeEnded()
                case .ignored, .none:
                    break
                }
                panMode = nil
            default:
                break
            }
        }
    }
}

struct MPVPlayerScreen: View {
    let item: PlaybackItem
    let onDismiss: () -> Void

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @StateObject private var state = MPVPlayerState()
    @StateObject private var volumeBridge = SystemVolumeBridge()
    @State private var showControls = true
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var seekStartTime: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var resumeToastText: String?
    @State private var gestureHintText: String?
    @State private var hudIconName: String?
    @State private var hudProgress: Double?
    @State private var isLongPressBoosting = false
    @State private var preBoostSpeed: Double = 1.0
    @State private var activeBoostSpeed: Double = 2.0
    @State private var showCastSheet = false
    @State private var wasPausedBeforeCast = false
    @State private var didDismiss = false
    @State private var isLandscape: Bool = AppOrientationManager.shared.isCurrentSceneLandscape
    @State private var showInfoPanel = false
    @State private var isDismissing = false

    private let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private var isCompact: Bool { hSizeClass == .compact }
    private var orientationButtonTitle: String { isLandscape ? "调整为竖屏" : "调整为横屏" }
    private var orientationButtonIcon: String { isLandscape ? "rectangle.portrait" : "rectangle.landscape" }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVMetalView(item: item, state: state)
                .ignoresSafeArea()

            // Coordinated UIKit gesture layer: single tap, double tap, long-press 2x boost, seek & landscape brightness/volume
            PlayerGestureOverlay(
                onSingleTap: {
                    if showInfoPanel {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showInfoPanel = false
                        }
                        scheduleAutoHide()
                        return
                    }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                    scheduleAutoHide()
                },
                onDoubleTap: { location, width in
                    handleDoubleTap(at: location, width: width)
                },
                onLongPressBegan: {
                    startLongPressBoost()
                },
                onLongPressEnded: {
                    endLongPressBoost()
                },
                onSeekChanged: { deltaSeconds in
                    if !isScrubbing {
                        isScrubbing = true
                        seekStartTime = state.currentTime
                        hideTask?.cancel()
                    }
                    let target = max(0, min(max(state.duration, 1), seekStartTime + deltaSeconds))
                    scrubTime = target
                    hudIconName = nil
                    hudProgress = nil
                    gestureHintText = "\(formatTime(target)) / \(formatTime(state.duration))"
                },
                onSeekEnded: {
                    state.seek(to: scrubTime)
                    isScrubbing = false
                    clearHintSoon()
                },
                onBrightnessChanged: { level in
                    hudIconName = "sun.max.fill"
                    hudProgress = level
                    gestureHintText = "亮度 \(Int((level * 100).rounded()))%"
                },
                onBrightnessEnded: {
                    clearHintSoon()
                },
                onVolumeDragBegan: {
                    volumeBridge.currentVolume()
                },
                onVolumeChanged: { next in
                    volumeBridge.setVolume(next)
                    hudIconName = next <= 0.001 ? "speaker.slash.fill" : (next < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                    hudProgress = Double(next)
                    gestureHintText = "音量 \(Int((next * 100).rounded()))%"
                },
                onVolumeEnded: {
                    clearHintSoon()
                }
            )
            .ignoresSafeArea()

            if isLongPressBoosting {
                VStack {
                    HStack(spacing: 6) {
                        Image(systemName: "forward.fill")
                            .font(.caption.weight(.bold))
                        Text("\(String(format: "%.2g×", activeBoostSpeed)) 倍速播放中")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.72), in: Capsule())
                    .padding(.top, 22)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if state.isBuffering && state.errorMessage == nil {
                VStack(spacing: 12) {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.3)
                    Text(state.formattedSpeed.map { "正在缓冲原画视频流… (\($0))" } ?? "正在缓冲原画视频流…")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.ultraThinMaterial.opacity(0.85), in: RoundedRectangle(cornerRadius: 14))
                .allowsHitTesting(false)
            }

            if let hint = gestureHintText {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        if let icon = hudIconName {
                            Image(systemName: icon)
                                .font(.subheadline.weight(.semibold))
                        }
                        Text(hint)
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    if let progress = hudProgress {
                        GeometryReader { bar in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.28))
                                Capsule().fill(.white)
                                    .frame(width: max(0, bar.size.width * min(1, max(0, progress))))
                            }
                        }
                        .frame(width: 128, height: 5)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, hudProgress == nil ? 10 : 12)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: hudProgress == nil ? 22 : 16))
                .allowsHitTesting(false)
            }

                if let toast = resumeToastText {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.75), in: Capsule())
                            .padding(.bottom, 88)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                if let err = state.errorMessage {
                    VStack(spacing: 16) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(.yellow)
                        Text(err)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                        Button("返回文件列表") {
                            dismissPlayer()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(28)
                    .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 18))
                    .padding()
                }

                controlsOverlay
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)
                    .animation(.easeInOut(duration: 0.22), value: showControls)

                playbackInfoOverlay
                    .opacity(showInfoPanel ? 1 : 0)
                    .scaleEffect(showInfoPanel ? 1 : 0.96)
                    .allowsHitTesting(showInfoPanel)
                    .animation(.easeInOut(duration: 0.22), value: showInfoPanel)

                Color.black
                    .ignoresSafeArea()
                    .opacity(isDismissing ? 1 : 0)
                    .allowsHitTesting(isDismissing)
                    .zIndex(50)
        }
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateOrientationState(for: geo.size) }
                    .onChange(of: geo.size) { newSize in updateOrientationState(for: newSize) }
            }
        )
        .statusBarHidden(!showControls)
        .onAppear {
            didDismiss = false
            state.configureInitialPreferences(for: item.videoPath)
            AppOrientationManager.shared.enterPlayerLandscape()
            state.onProgressUpdate = { pos, dur, pushNow, useBgTask in
                CloudSyncManager.shared.recordPlaybackProgress(
                    path: item.videoPath,
                    position: pos,
                    duration: dur,
                    pushImmediately: pushNow,
                    useBackgroundTask: useBgTask
                )
            }
            if item.initialPosition >= 3 {
                resumeToastText = "已从 \(formatTime(item.initialPosition)) 继续播放"
                Task {
                    try? await Task.sleep(nanoseconds: 3_500_000_000)
                    await MainActor.run {
                        withAnimation { resumeToastText = nil }
                    }
                }
            }
            scheduleAutoHide()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            endLongPressBoost()
        }
        .onDisappear {
            endLongPressBoost()
            hideTask?.cancel()
            state.shutdown()
            if !didDismiss {
                AppOrientationManager.shared.lockToDefaultPortrait()
            }
        }
        .sheet(isPresented: $showCastSheet) {
            CastControlSheet(item: item, initialTime: state.currentTime) { latestCastTime in
                showCastSheet = false
                if let latestCastTime, latestCastTime > 1 {
                    state.seek(to: latestCastTime)
                }
                if !wasPausedBeforeCast {
                    state.setPaused(false)
                }
                scheduleAutoHide()
            }
        }
    }

    private func dismissPlayer() {
        guard !didDismiss else { return }
        didDismiss = true
        endLongPressBoost()
        hideTask?.cancel()
        showInfoPanel = false
        showControls = false
        state.setPaused(true)
        let wasLandscape = isLandscape || AppOrientationManager.shared.isCurrentSceneLandscape
        withAnimation(.easeOut(duration: 0.10)) {
            isDismissing = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            state.shutdownAsync()
            AppOrientationManager.shared.lockToDefaultPortrait()
            let dismissDelay: TimeInterval = (UIDevice.current.userInterfaceIdiom == .phone && wasLandscape) ? 0.22 : 0.04
            DispatchQueue.main.asyncAfter(deadline: .now() + dismissDelay) {
                onDismiss()
            }
        }
    }

    private func toggleInfoPanel() {
        withAnimation(.easeInOut(duration: 0.18)) {
            showInfoPanel.toggle()
        }
        if showInfoPanel {
            hideTask?.cancel()
        } else {
            scheduleAutoHide()
        }
    }

    private var playbackInfoOverlay: some View {
        ZStack {
            Color.black.opacity(0.42)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        showInfoPanel = false
                    }
                    scheduleAutoHide()
                }

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label("播放详情", systemImage: "exclamationmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            showInfoPanel = false
                        }
                        scheduleAutoHide()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.88))
                            .frame(width: 26, height: 26)
                            .background(.white.opacity(0.14), in: Circle())
                    }
                }

                Divider().overlay(.white.opacity(0.14))

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 7) {
                        infoRow("文件名", item.title)

                        HStack(spacing: 10) {
                            infoChip("分辨率", state.videoResolutionText)
                            infoChip("动态范围", state.dynamicRangeText)
                        }
                        HStack(spacing: 10) {
                            infoChip("视频编码", state.videoCodecText)
                            infoChip("解码方式", state.hwdecText)
                        }
                        HStack(spacing: 10) {
                            infoChip("音频编码", state.audioCodecText)
                            infoChip("文件大小", state.fileSizeText)
                        }
                        HStack(spacing: 10) {
                            infoChip(
                                "实时缓存",
                                state.cacheDuration > 0 ? "已预缓存 \(Int(state.cacheDuration)) 秒" : "缓冲中…"
                            )
                            infoChip("实时网速", state.formattedSpeed ?? "—")
                        }
                        HStack(spacing: 10) {
                            infoChip("画面模式", state.isFillScreen ? "铺满全屏" : "适应屏幕")
                            infoChip(
                                "字幕位置",
                                state.subPosOffset == 0 ? "默认" : "\(state.subPosOffset > 0 ? "+" : "")\(state.subPosOffset)"
                            )
                        }

                        infoRow("媒体路径", item.videoPath)
                    }
                }
                .frame(maxHeight: isLandscape ? 236 : 380)
            }
            .padding(14)
            .frame(maxWidth: 380)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.92))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(.white.opacity(0.18), lineWidth: 0.8)
            )
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.6))
            Text(value)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.95))
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func infoChip(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.58))
            Text(value)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: isCompact ? 8 : 14) {
                Button {
                    dismissPlayer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: isCompact ? 15 : 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: isCompact ? 34 : 40, height: isCompact ? 34 : 40)
                        .background(.black.opacity(0.45), in: Circle())
                }

                Text(item.title)
                    .font(isCompact ? .subheadline.weight(.semibold) : .headline)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)

                Spacer(minLength: 4)

                speedMenu(compact: isCompact)

                Button {
                    toggleInfoPanel()
                } label: {
                    Image(systemName: "exclamationmark.circle")
                        .font(.system(size: isCompact ? 15 : 17, weight: .medium))
                        .foregroundStyle(showInfoPanel ? .yellow : .white)
                        .frame(width: isCompact ? 34 : 38, height: isCompact ? 34 : 38)
                        .background(.black.opacity(0.45), in: Circle())
                }

                moreActionsMenu
            }
            .padding(.horizontal, isCompact ? 14 : 24)
            .padding(.top, isCompact ? 6 : 12)
            .padding(.bottom, 6)

            Spacer()

            // Center transport buttons
            HStack(spacing: isCompact ? 32 : 48) {
                Button {
                    state.seekRelative(-15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "gobackward.15")
                        .font(.system(size: isCompact ? 26 : 32, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: isCompact ? 50 : 60, height: isCompact ? 50 : 60)
                        .background(.black.opacity(0.4), in: Circle())
                }

                Button {
                    state.togglePlayPause()
                    scheduleAutoHide()
                } label: {
                    Image(systemName: state.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: isCompact ? 32 : 38, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: isCompact ? 64 : 76, height: isCompact ? 64 : 76)
                        .background(.black.opacity(0.5), in: Circle())
                }

                Button {
                    state.seekRelative(15)
                    scheduleAutoHide()
                } label: {
                    Image(systemName: "goforward.15")
                        .font(.system(size: isCompact ? 26 : 32, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: isCompact ? 50 : 60, height: isCompact ? 50 : 60)
                        .background(.black.opacity(0.4), in: Circle())
                }
            }

            Spacer()

            // Bottom timeline bar
            HStack(spacing: 10) {
                Text(formatTime(isScrubbing ? scrubTime : state.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)
                    .frame(width: isCompact ? 54 : 64, alignment: .leading)

                Slider(
                    value: Binding(
                        get: { isScrubbing ? scrubTime : state.currentTime },
                        set: { scrubTime = $0 }
                    ),
                    in: 0...max(state.duration, 1),
                    onEditingChanged: { editing in
                        isScrubbing = editing
                        if editing {
                            hideTask?.cancel()
                        } else {
                            state.seek(to: scrubTime)
                            scheduleAutoHide()
                        }
                    }
                )
                .tint(.white)
                .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)

                Text(formatTime(state.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 0, y: 1)
                    .frame(width: isCompact ? 54 : 64, alignment: .trailing)
            }
            .padding(.horizontal, isCompact ? 16 : 28)
            .padding(.top, 6)
            .padding(.bottom, isCompact ? 10 : 18)
        }
    }

    private var moreActionsMenu: some View {
        Menu {
            Button {
                openCastSheet()
            } label: {
                Label("投屏", systemImage: "airplayvideo")
            }

            Button {
                toggleOrientation()
                scheduleAutoHide()
            } label: {
                Label(orientationButtonTitle, systemImage: orientationButtonIcon)
            }

            Button {
                state.toggleAspectFill()
                scheduleAutoHide()
            } label: {
                Label(
                    state.isFillScreen ? "适应屏幕" : "铺满全屏",
                    systemImage: state.isFillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                )
            }

            if !state.audioTracks.isEmpty {
                Menu {
                    ForEach(state.audioTracks) { track in
                        Button {
                            state.selectAudio(track.id)
                            scheduleAutoHide()
                        } label: {
                            HStack {
                                Text(track.displayName)
                                if state.selectedAudioID == track.id {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    Label("音轨", systemImage: "waveform")
                }
            }

            Menu {
                Button {
                    state.selectSubtitle(nil)
                    scheduleAutoHide()
                } label: {
                    HStack {
                        Text("关闭字幕")
                        if state.selectedSubtitleID == nil {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                ForEach(state.subtitleTracks) { track in
                    Button {
                        state.selectSubtitle(track.id)
                        scheduleAutoHide()
                    } label: {
                        HStack {
                            Text(track.displayName)
                            if state.selectedSubtitleID == track.id {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Menu {
                    Button {
                        state.adjustSubtitlePosition(delta: -3)
                        scheduleAutoHide()
                    } label: {
                        Label("上移字幕", systemImage: "arrow.up")
                    }
                    Button {
                        state.resetSubtitlePosition()
                        scheduleAutoHide()
                    } label: {
                        Label("恢复默认位置", systemImage: "arrow.counterclockwise")
                    }
                    Button {
                        state.adjustSubtitlePosition(delta: 3)
                        scheduleAutoHide()
                    } label: {
                        Label("下移字幕", systemImage: "arrow.down")
                    }
                } label: {
                    Label(
                        state.subPosOffset == 0
                            ? "字幕位置（默认）"
                            : "字幕位置（\(state.subPosOffset > 0 ? "+" : "")\(state.subPosOffset)）",
                        systemImage: "text.aligncenter"
                    )
                }
            } label: {
                Label("字幕", systemImage: "captions.bubble")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: isCompact ? 16 : 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: isCompact ? 34 : 38, height: isCompact ? 34 : 38)
                .background(.black.opacity(0.45), in: Circle())
        }
    }

    private func speedMenu(compact: Bool) -> some View {
        Menu {
            ForEach(speeds, id: \.self) { speed in
                Button {
                    state.setSpeed(speed)
                    scheduleAutoHide()
                } label: {
                    HStack {
                        Text(String(format: "%.2g×", speed))
                        if abs(state.playbackSpeed - speed) < 0.01 {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            Text(String(format: "%.2g×", state.playbackSpeed))
                .font((compact ? Font.caption : Font.subheadline).weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, compact ? 9 : 12)
                .padding(.vertical, compact ? 6 : 8)
                .background(.black.opacity(0.45), in: Capsule())
        }
    }

    // MARK: - Touch Gestures & Orientation

    private func startLongPressBoost() {
        guard !isLongPressBoosting else { return }
        preBoostSpeed = state.playbackSpeed
        let boost = preBoostSpeed >= 2.0 ? 3.0 : 2.0
        activeBoostSpeed = boost
        isLongPressBoosting = true
        state.setSpeed(boost, persist: false)
    }

    private func endLongPressBoost() {
        guard isLongPressBoosting else { return }
        isLongPressBoosting = false
        state.setSpeed(preBoostSpeed, persist: false)
    }

    private func handleDoubleTap(at location: CGPoint, width: CGFloat) {
        let ratio = location.x / width
        if ratio < 0.35 {
            state.seekRelative(-15)
            showHint("后退 15 秒")
        } else if ratio > 0.65 {
            state.seekRelative(15)
            showHint("快进 15 秒")
        } else {
            state.togglePlayPause()
            showHint(state.isPaused ? "继续播放" : "已暂停")
        }
    }

    private func clearHintSoon() {
        let current = gestureHintText
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            await MainActor.run {
                if gestureHintText == current {
                    gestureHintText = nil
                    hudIconName = nil
                    hudProgress = nil
                }
            }
        }
    }

    private func showHint(_ text: String) {
        hudIconName = nil
        hudProgress = nil
        gestureHintText = text
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await MainActor.run {
                if gestureHintText == text {
                    gestureHintText = nil
                    hudIconName = nil
                    hudProgress = nil
                }
            }
        }
    }

    private func openCastSheet() {
        wasPausedBeforeCast = state.isPaused
        state.setPaused(true)
        hideTask?.cancel()
        showCastSheet = true
    }

    private func updateOrientationState(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let landscape = size.width > size.height
        if isLandscape != landscape {
            isLandscape = landscape
        }
    }

    private func toggleOrientation() {
        let sceneLandscape = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?
            .interfaceOrientation
            .isLandscape
        let currentlyLandscape = sceneLandscape ?? isLandscape
        AppOrientationManager.shared.togglePlayerOrientation(currentlyLandscape: currentlyLandscape)
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard showControls else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if !isScrubbing && !state.isPaused && !showInfoPanel {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showControls = false
                    }
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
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
}
