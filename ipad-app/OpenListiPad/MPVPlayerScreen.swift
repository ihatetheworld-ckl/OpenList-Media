import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

private enum DragMode {
    case horizontalSeek
    case brightness
    case volume
}

private struct HiddenVolumeController: UIViewRepresentable {
    let onSliderReady: (UISlider) -> Void

    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.alpha = 0.01
        if let slider = view.subviews.compactMap({ $0 as? UISlider }).first {
            DispatchQueue.main.async { onSliderReady(slider) }
        }
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if let slider = uiView.subviews.compactMap({ $0 as? UISlider }).first {
            DispatchQueue.main.async { onSliderReady(slider) }
        }
    }
}

struct MPVPlayerScreen: View {
    let item: PlaybackItem
    let onDismiss: () -> Void

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @StateObject private var state = MPVPlayerState()
    @State private var showControls = true
    @State private var isScrubbing = false
    @State private var scrubTime: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var resumeToastText: String?
    @State private var gestureHintText: String?
    @State private var dragMode: DragMode?
    @State private var dragStartValue: Double = 0
    @State private var volumeSlider: UISlider?
    @State private var showCastSheet = false
    @State private var wasPausedBeforeCast = false

    private let speeds: [Double] = [0.75, 1.0, 1.25, 1.5, 2.0]
    private var isCompact: Bool { hSizeClass == .compact }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                Color.black.ignoresSafeArea()

                HiddenVolumeController { slider in
                    volumeSlider = slider
                }
                .frame(width: 1, height: 1)
                .allowsHitTesting(false)

                MPVMetalView(item: item, state: state)
                    .ignoresSafeArea()

                // Dedicated gesture layer for taps, double-tap seek, horizontal scrub, brightness/volume
                Color.clear
                    .contentShape(Rectangle())
                    .ignoresSafeArea()
                    .gesture(
                        SpatialTapGesture(count: 2)
                            .onEnded { value in
                                handleDoubleTap(at: value.location, width: max(proxy.size.width, 1))
                            }
                    )
                    .simultaneousGesture(
                        SpatialTapGesture(count: 1)
                            .onEnded { _ in
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showControls.toggle()
                                }
                                scheduleAutoHide()
                            }
                    )
                    .gesture(
                        DragGesture(minimumDistance: 18)
                            .onChanged { value in
                                handleDragChanged(value, size: proxy.size)
                            }
                            .onEnded { value in
                                handleDragEnded(value, size: proxy.size)
                            }
                    )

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
                    Text(hint)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.black.opacity(0.72), in: Capsule())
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
                            state.shutdown()
                            onDismiss()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(28)
                    .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 18))
                    .padding()
                }

                if showControls {
                    controlsOverlay
                        .transition(.opacity)
                }
            }
        }
        .statusBarHidden(!showControls)
        .onAppear {
            state.onProgressUpdate = { pos, dur, pushNow in
                CloudSyncManager.shared.recordPlaybackProgress(
                    path: item.videoPath,
                    position: pos,
                    duration: dur,
                    pushImmediately: pushNow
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
        .onDisappear {
            hideTask?.cancel()
            state.shutdown()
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

    private var controlsOverlay: some View {
        VStack(spacing: 0) {
            // Top bar
            HStack(spacing: isCompact ? 8 : 14) {
                Button {
                    state.shutdown()
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: isCompact ? 15 : 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: isCompact ? 34 : 40, height: isCompact ? 34 : 40)
                        .background(.black.opacity(0.45), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(isCompact ? .subheadline.weight(.semibold) : .headline)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.videoBadge)
                        .font(isCompact ? .caption2 : .caption)
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if isCompact {
                    compactMenus
                } else {
                    regularMenus
                }
            }
            .padding(.horizontal, isCompact ? 14 : 24)
            .padding(.top, isCompact ? 10 : 18)
            .padding(.bottom, isCompact ? 14 : 22)
            .background(
                LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .top)
            )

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
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Text(formatTime(isScrubbing ? scrubTime : state.currentTime))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white)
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

                    Text(formatTime(state.duration))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: isCompact ? 54 : 64, alignment: .trailing)
                }

                if state.cacheDuration > 0 || state.formattedSpeed != nil {
                    HStack {
                        Spacer()
                        let parts = [
                            state.cacheDuration > 0 ? "已预缓存 \(Int(state.cacheDuration)) 秒" : nil,
                            state.formattedSpeed
                        ].compactMap { $0 }
                        Text(parts.joined(separator: " · "))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }
            }
            .padding(.horizontal, isCompact ? 16 : 28)
            .padding(.top, 14)
            .padding(.bottom, isCompact ? 16 : 26)
            .background(
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea(edges: .bottom)
            )
        }
    }

    @ViewBuilder
    private var regularMenus: some View {
        Button {
            openCastSheet()
        } label: {
            Label("投屏", systemImage: "airplayvideo")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45), in: Capsule())
        }

        Button {
            toggleOrientation()
            scheduleAutoHide()
        } label: {
            Label("旋转", systemImage: "rotate.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45), in: Capsule())
        }

        Button {
            state.toggleAspectFill()
            scheduleAutoHide()
        } label: {
            Label(state.isFillScreen ? "适应" : "铺满",
                  systemImage: state.isFillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.black.opacity(0.45), in: Capsule())
        }

        speedMenu(compact: false)
        if !state.audioTracks.isEmpty { audioMenu(compact: false) }
        subtitleMenu(compact: false)
    }

    @ViewBuilder
    private var compactMenus: some View {
        Button {
            openCastSheet()
        } label: {
            Image(systemName: "airplayvideo")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.45), in: Circle())
        }

        speedMenu(compact: true)
        if !state.audioTracks.isEmpty { audioMenu(compact: true) }
        subtitleMenu(compact: true)

        Menu {
            Button {
                state.toggleAspectFill()
                scheduleAutoHide()
            } label: {
                Label(state.isFillScreen ? "适应屏幕" : "铺满屏幕",
                      systemImage: state.isFillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
            }

            Button {
                toggleOrientation()
                scheduleAutoHide()
            } label: {
                Label("横竖屏切换", systemImage: "rotate.right")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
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

    private func audioMenu(compact: Bool) -> some View {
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
            Group {
                if compact {
                    Image(systemName: "waveform")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                } else {
                    Label("音轨", systemImage: "waveform")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
            }
            .foregroundStyle(.white)
            .background(.black.opacity(0.45), in: Capsule())
        }
    }

    private func subtitleMenu(compact: Bool) -> some View {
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
        } label: {
            Group {
                if compact {
                    Image(systemName: "captions.bubble")
                        .font(.system(size: 14, weight: .medium))
                        .frame(width: 34, height: 34)
                } else {
                    Label("字幕", systemImage: "captions.bubble")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                }
            }
            .foregroundStyle(.white)
            .background(.black.opacity(0.45), in: Capsule())
        }
    }

    // MARK: - Touch Gestures & Orientation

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

    private func handleDragChanged(_ value: DragGesture.Value, size: CGSize) {
        if dragMode == nil {
            let dx = abs(value.translation.width)
            let dy = abs(value.translation.height)
            if dx > dy {
                dragMode = .horizontalSeek
                dragStartValue = state.currentTime
                isScrubbing = true
            } else if value.startLocation.x < size.width * 0.5 {
                dragMode = .brightness
                dragStartValue = Double(UIScreen.main.brightness)
            } else {
                dragMode = .volume
                dragStartValue = Double(volumeSlider?.value ?? AVAudioSession.sharedInstance().outputVolume)
            }
        }

        switch dragMode {
        case .horizontalSeek:
            let span = max(size.width, 200)
            let delta = (Double(value.translation.width) / Double(span)) * 180.0
            let target = max(0, min(max(state.duration, 1), dragStartValue + delta))
            scrubTime = target
            gestureHintText = "\(formatTime(target)) / \(formatTime(state.duration))"
        case .brightness:
            let span = max(size.height * 0.6, 160)
            let delta = Double(-value.translation.height) / Double(span)
            let next = max(0.0, min(1.0, dragStartValue + delta))
            UIScreen.main.brightness = CGFloat(next)
            gestureHintText = "亮度 \(Int(next * 100))%"
        case .volume:
            let span = max(size.height * 0.6, 160)
            let delta = Double(-value.translation.height) / Double(span)
            let next = Float(max(0.0, min(1.0, dragStartValue + delta)))
            volumeSlider?.setValue(next, animated: false)
            gestureHintText = "音量 \(Int(next * 100))%"
        case .none:
            break
        }
    }

    private func handleDragEnded(_ value: DragGesture.Value, size: CGSize) {
        if dragMode == .horizontalSeek {
            state.seek(to: scrubTime)
        }
        isScrubbing = false
        dragMode = nil
        Task {
            try? await Task.sleep(nanoseconds: 700_000_000)
            await MainActor.run { gestureHintText = nil }
        }
    }

    private func showHint(_ text: String) {
        gestureHintText = text
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await MainActor.run {
                if gestureHintText == text { gestureHintText = nil }
            }
        }
    }

    private func openCastSheet() {
        wasPausedBeforeCast = state.isPaused
        state.setPaused(true)
        hideTask?.cancel()
        showCastSheet = true
    }

    private func toggleOrientation() {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first else { return }
        let isLandscape = scene.interfaceOrientation.isLandscape
        let target: UIInterfaceOrientationMask = isLandscape ? .portrait : .landscapeRight
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        guard showControls else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if !isScrubbing && !state.isPaused {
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
