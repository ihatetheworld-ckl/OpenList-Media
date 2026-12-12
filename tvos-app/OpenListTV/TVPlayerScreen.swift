import SwiftUI

struct TVPlayerScreen: View {
    let item: PlaybackItem
    let onProgress: (Double, Double, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var state = MPVPlayerState()
    @State private var showHUD = true
    @State private var activeTrackPanel: TVTrackPanel?
    @State private var hideTask: Task<Void, Never>?

    enum TVTrackPanel {
        case audio
        case subtitle
        case speed
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            MPVMetalView(item: item, state: state)
                .ignoresSafeArea()

            if state.isBuffering && state.errorMessage == nil {
                VStack(spacing: 14) {
                    ProgressView()
                        .scaleEffect(1.4)
                    Text(state.formattedSpeed.map { "缓冲中 · \($0)" } ?? "正在加载原画流…")
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 18)
                .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            if let error = state.errorMessage {
                VStack(spacing: 20) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(.yellow)
                    Text(error)
                        .font(.title3)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    Button("返回") {
                        closePlayer()
                    }
                }
                .padding(36)
                .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            }

            if showHUD && state.errorMessage == nil {
                hudOverlay
                    .transition(.opacity)
            }

            if let panel = activeTrackPanel {
                trackSelectorOverlay(panel)
                    .transition(.opacity)
            }
        }
        .onAppear {
            state.onProgressUpdate = onProgress
            scheduleAutoHide()
        }
        .onDisappear {
            hideTask?.cancel()
            state.shutdown()
        }
        .onPlayPauseCommand {
            state.togglePlayPause()
            revealHUD()
        }
        .onMoveCommand { direction in
            guard activeTrackPanel == nil else { return }
            if !showHUD {
                switch direction {
                case .left:
                    state.seekRelative(-15)
                    revealHUD()
                case .right:
                    state.seekRelative(15)
                    revealHUD()
                case .up, .down:
                    revealHUD()
                @unknown default:
                    revealHUD()
                }
            } else {
                scheduleAutoHide()
            }
        }
        .onExitCommand {
            if activeTrackPanel != nil {
                withAnimation { activeTrackPanel = nil }
                revealHUD()
            } else if showHUD {
                withAnimation { showHUD = false }
            } else {
                closePlayer()
            }
        }
    }

    private var hudOverlay: some View {
        VStack {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.title)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(state.videoBadge)
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.78))
                }
                Spacer()
                Text(TVDeviceProfile.current.tier.rawValue)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.white.opacity(0.16), in: Capsule())
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 56)
            .padding(.top, 44)

            Spacer()

            VStack(spacing: 18) {
                // Progress Bar
                VStack(spacing: 8) {
                    GeometryReader { geo in
                        let ratio = state.duration > 0 ? min(1, max(0, state.currentTime / state.duration)) : 0
                        let cacheRatio = state.duration > 0 ? min(1, max(0, (state.currentTime + state.cacheDuration) / state.duration)) : 0
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.22))
                            Capsule().fill(.white.opacity(0.40))
                                .frame(width: geo.size.width * cacheRatio)
                            Capsule().fill(Color.accentColor)
                                .frame(width: geo.size.width * ratio)
                        }
                    }
                    .frame(height: 8)

                    HStack {
                        Text(formatTime(state.currentTime))
                        Spacer()
                        if let spd = state.formattedSpeed {
                            Text(spd)
                                .foregroundStyle(.white.opacity(0.75))
                            Spacer()
                        }
                        Text(formatTime(state.duration))
                    }
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.9))
                }

                // Focusable Siri Remote Control Row
                HStack(spacing: 22) {
                    Button {
                        state.seekRelative(-15)
                        scheduleAutoHide()
                    } label: {
                        Label("快退 15s", systemImage: "gobackward.15")
                    }

                    Button {
                        state.togglePlayPause()
                        scheduleAutoHide()
                    } label: {
                        Label(state.isPaused ? "播放" : "暂停", systemImage: state.isPaused ? "play.fill" : "pause.fill")
                    }

                    Button {
                        state.seekRelative(15)
                        scheduleAutoHide()
                    } label: {
                        Label("快进 15s", systemImage: "goforward.15")
                    }

                    Button {
                        activeTrackPanel = .audio
                        hideTask?.cancel()
                    } label: {
                        Label("音轨 (\(state.audioTracks.count))", systemImage: "speaker.wave.2")
                    }

                    Button {
                        activeTrackPanel = .subtitle
                        hideTask?.cancel()
                    } label: {
                        Label("字幕 (\(state.subtitleTracks.count))", systemImage: "captions.bubble")
                    }

                    Button {
                        activeTrackPanel = .speed
                        hideTask?.cancel()
                    } label: {
                        Label(String(format: "%.2gx", state.playbackSpeed), systemImage: "speedometer")
                    }

                    Button {
                        state.toggleAspectFill()
                        scheduleAutoHide()
                    } label: {
                        Label(state.isFillScreen ? "原始比例" : "铺满屏幕", systemImage: "aspectratio")
                    }

                    Button {
                        closePlayer()
                    } label: {
                        Label("退出", systemImage: "xmark")
                    }
                }
            }
            .padding(.horizontal, 56)
            .padding(.bottom, 44)
        }
        .background(
            LinearGradient(
                colors: [.black.opacity(0.68), .clear, .clear, .black.opacity(0.82)],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
        )
    }

    @ViewBuilder
    private func trackSelectorOverlay(_ panel: TVTrackPanel) -> some View {
        ZStack {
            Color.black.opacity(0.68).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Text(panelTitle(panel))
                        .font(.title2.bold())
                    Spacer()
                    Button("关闭") {
                        activeTrackPanel = nil
                        revealHUD()
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        switch panel {
                        case .audio:
                            if state.audioTracks.isEmpty {
                                Text("暂无可选音轨").foregroundStyle(.secondary)
                            } else {
                                ForEach(state.audioTracks) { track in
                                    Button {
                                        state.selectAudio(track.id)
                                        activeTrackPanel = nil
                                        revealHUD()
                                    } label: {
                                        HStack {
                                            Text(track.displayName)
                                            Spacer()
                                            if state.selectedAudioID == track.id {
                                                Image(systemName: "checkmark.circle.fill")
                                            }
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        case .subtitle:
                            Button {
                                state.selectSubtitle(nil)
                                activeTrackPanel = nil
                                revealHUD()
                            } label: {
                                HStack {
                                    Text("关闭字幕")
                                    Spacer()
                                    if state.selectedSubtitleID == nil {
                                        Image(systemName: "checkmark.circle.fill")
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            ForEach(state.subtitleTracks) { track in
                                Button {
                                    state.selectSubtitle(track.id)
                                    activeTrackPanel = nil
                                    revealHUD()
                                } label: {
                                    HStack {
                                        Text(track.displayName)
                                        Spacer()
                                        if state.selectedSubtitleID == track.id {
                                            Image(systemName: "checkmark.circle.fill")
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        case .speed:
                            ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { spd in
                                Button {
                                    state.setSpeed(spd)
                                    activeTrackPanel = nil
                                    revealHUD()
                                } label: {
                                    HStack {
                                        Text(String(format: "%.2gx", spd))
                                        Spacer()
                                        if abs(state.playbackSpeed - spd) < 0.01 {
                                            Image(systemName: "checkmark.circle.fill")
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 520)
            }
            .padding(36)
            .frame(width: 780)
            .background(.ultraThickMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
    }

    private func panelTitle(_ panel: TVTrackPanel) -> String {
        switch panel {
        case .audio: return "选择音轨"
        case .subtitle: return "选择字幕"
        case .speed: return "播放倍速"
        }
    }

    private func revealHUD() {
        withAnimation(.easeInOut(duration: 0.2)) { showHUD = true }
        scheduleAutoHide()
    }

    private func scheduleAutoHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if !Task.isCancelled && activeTrackPanel == nil && !state.isPaused {
                await MainActor.run {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showHUD = false
                    }
                }
            }
        }
    }

    private func closePlayer() {
        hideTask?.cancel()
        state.shutdown()
        dismiss()
    }

    private func formatTime(_ sec: Double) -> String {
        let total = max(0, Int(sec))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
