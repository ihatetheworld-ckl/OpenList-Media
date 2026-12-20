@file:OptIn(UnstableApi::class)

package com.ihatetheworld.openlist.tvreceiver

import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.PlayerView
import org.json.JSONArray

class PlayerActivity : AppCompatActivity(), CastPlayerController {

    companion object {
        private const val TAG = "OpenListTVPlayer"
        const val EXTRA_URI = "uri"
        const val EXTRA_TITLE = "title"
        const val EXTRA_SUBTITLE_URI = "subtitle_uri"
        const val EXTRA_SUBTITLE_MIME = "subtitle_mime"
        const val EXTRA_SUBTITLES_JSON = "subtitles_json"
    }

    private val handler = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private lateinit var trackSelector: DefaultTrackSelector
    private lateinit var playerView: PlayerView

    private lateinit var hudContainer: FrameLayout
    private lateinit var titleText: TextView
    private lateinit var badgeText: TextView
    private lateinit var centerSpinner: ProgressBar
    private lateinit var statusToastText: TextView
    private lateinit var progressBar: ProgressBar
    private lateinit var timeText: TextView

    private var currentUri: String = ""
    private var currentTitle: String = ""
    private var currentSubtitlesKey: String = ""

    private val hideHudRunnable = Runnable {
        if (player?.isPlaying == true) {
            hudContainer.visibility = View.GONE
        }
    }

    private val progressTicker = object : Runnable {
        override fun run() {
            val p = player ?: return
            val pos = p.currentPosition.coerceAtLeast(0L)
            val dur = if (p.duration > 0 && p.duration != C.TIME_UNSET) p.duration else 0L
            CastPlaybackState.positionMs = pos
            CastPlaybackState.durationMs = dur

            if (dur > 0) {
                progressBar.max = 1000
                progressBar.progress = ((pos * 1000L) / dur).toInt().coerceIn(0, 1000)
                timeText.text = "${CastPlaybackState.formatHMS(pos)} / ${CastPlaybackState.formatHMS(dur)}"
            } else {
                timeText.text = CastPlaybackState.formatHMS(pos)
            }
            handler.postDelayed(this, 500L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        hideSystemBars()

        buildViews()
        setupPlayer()
        CastPlaybackState.controller = this

        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        if (CastPlaybackState.controller === this) {
            CastPlaybackState.controller = null
        }
        CastPlaybackState.transportState = "STOPPED"
        player?.release()
        player = null
        super.onDestroy()
    }

    private fun hideSystemBars() {
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_FULLSCREEN or
                View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
                View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
                View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            )
    }

    private fun buildViews() {
        val root = FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
        }

        playerView = PlayerView(this).apply {
            useController = false
            keepScreenOn = true
            subtitleView?.apply {
                setStyle(
                    CaptionStyleCompat(
                        Color.WHITE,
                        Color.TRANSPARENT,
                        Color.TRANSPARENT,
                        CaptionStyleCompat.EDGE_TYPE_OUTLINE,
                        Color.BLACK,
                        Typeface.DEFAULT_BOLD
                    )
                )
                setFractionalTextSize(0.056f)
                setApplyEmbeddedStyles(false)
            }
        }
        root.addView(
            playerView,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )

        hudContainer = FrameLayout(this)

        // Top info bar
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 36, 48, 24)
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0xCC000000.toInt(), 0x00000000)
            )
        }
        titleText = TextView(this).apply {
            textSize = 22f
            setTextColor(Color.WHITE)
            maxLines = 1
        }
        badgeText = TextView(this).apply {
            textSize = 14f
            setTextColor(0xFFD1D5DB.toInt())
            text = "正在加载原画流…"
        }
        topBar.addView(titleText)
        topBar.addView(badgeText)
        hudContainer.addView(
            topBar,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.TOP
            )
        )

        // Bottom progress & control hint bar
        val bottomBar = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 24, 48, 36)
            background = GradientDrawable(
                GradientDrawable.Orientation.BOTTOM_TOP,
                intArrayOf(0xCC000000.toInt(), 0x00000000)
            )
        }
        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 1000
        }
        val bottomMetaRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, 12, 0, 0)
        }
        timeText = TextView(this).apply {
            textSize = 15f
            setTextColor(Color.WHITE)
            text = "00:00:00"
        }
        val hintText = TextView(this).apply {
            textSize = 13f
            setTextColor(0xFF9CA3AF.toInt())
            gravity = Gravity.END
            text = "确认键 播放/暂停 · 左右 ±15s · 上键切音轨 · 下键切字幕 · 返回退出"
        }
        bottomMetaRow.addView(timeText, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f))
        bottomMetaRow.addView(hintText, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))
        bottomBar.addView(progressBar)
        bottomBar.addView(bottomMetaRow)
        hudContainer.addView(
            bottomBar,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM
            )
        )

        root.addView(
            hudContainer,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT
            )
        )

        centerSpinner = ProgressBar(this).apply {
            visibility = View.VISIBLE
        }
        root.addView(
            centerSpinner,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER
            )
        )

        statusToastText = TextView(this).apply {
            textSize = 16f
            setTextColor(Color.WHITE)
            setPadding(36, 18, 36, 18)
            background = GradientDrawable().apply {
                setColor(0xCC111827.toInt())
                cornerRadius = 24f
            }
            visibility = View.GONE
        }
        root.addView(
            statusToastText,
            FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.WRAP_CONTENT,
                FrameLayout.LayoutParams.WRAP_CONTENT,
                Gravity.CENTER_HORIZONTAL or Gravity.TOP
            ).apply { topMargin = 130 }
        )

        setContentView(root)
    }

    private fun setupPlayer() {
        val renderersFactory = DefaultRenderersFactory(this)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)

        val loadControl = DefaultLoadControl.Builder()
            .setBufferDurationsMs(12_000, 35_000, 1_500, 3_000)
            .setTargetBufferBytes(40 * 1024 * 1024)
            .setPrioritizeTimeOverSizeThresholds(false)
            .build()

        val httpFactory = DefaultHttpDataSource.Factory()
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(20_000)
            .setAllowCrossProtocolRedirects(true)
            .setUserAgent("OpenList-TV-Receiver/1.0")

        trackSelector = DefaultTrackSelector(this).apply {
            parameters = buildUponParameters()
                .setPreferredTextLanguages("zh", "zho", "chi", "zh-cn", "zh-hans", "zh-tw", "zh-hant")
                .build()
        }

        val exo = ExoPlayer.Builder(this, renderersFactory)
            .setTrackSelector(trackSelector)
            .setLoadControl(loadControl)
            .setMediaSourceFactory(DefaultMediaSourceFactory(httpFactory))
            .build()

        exo.addListener(object : Player.Listener {
            override fun onPlaybackStateChanged(playbackState: Int) {
                when (playbackState) {
                    Player.STATE_BUFFERING -> {
                        centerSpinner.visibility = View.VISIBLE
                        CastPlaybackState.transportState = "TRANSITIONING"
                    }
                    Player.STATE_READY -> {
                        centerSpinner.visibility = View.GONE
                        val dur = exo.duration
                        if (dur > 0 && dur != C.TIME_UNSET) {
                            CastPlaybackState.durationMs = dur
                            val pending = CastPlaybackState.consumePendingSeekMs()
                            if (pending != null && pending > 0) {
                                exo.seekTo(pending)
                            }
                        }
                        CastPlaybackState.transportState = if (exo.playWhenReady) "PLAYING" else "PAUSED_PLAYBACK"
                        scheduleHudAutoHide()
                    }
                    Player.STATE_ENDED -> {
                        centerSpinner.visibility = View.GONE
                        CastPlaybackState.transportState = "STOPPED"
                        finish()
                    }
                    Player.STATE_IDLE -> {
                        CastPlaybackState.transportState = "STOPPED"
                    }
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                CastPlaybackState.transportState = if (isPlaying) {
                    "PLAYING"
                } else if (exo.playbackState == Player.STATE_BUFFERING) {
                    "TRANSITIONING"
                } else {
                    "PAUSED_PLAYBACK"
                }
                if (isPlaying) {
                    scheduleHudAutoHide()
                } else {
                    showHud()
                }
            }

            override fun onTracksChanged(tracks: Tracks) {
                updateCodecBadge(tracks)
            }

            override fun onPlayerError(error: PlaybackException) {
                Log.e(TAG, "ExoPlayer error: ${error.errorCodeName}", error)
                centerSpinner.visibility = View.GONE
                CastPlaybackState.lastError = error.localizedMessage ?: error.errorCodeName
                CastPlaybackState.transportState = "STOPPED"
                showHud()
                showToast("播放失败：${error.errorCodeName}")
            }
        })

        player = exo
        playerView.player = exo
        handler.post(progressTicker)
    }

    private fun handleIntent(intent: Intent?) {
        val uri = intent?.getStringExtra(EXTRA_URI)?.trim().orEmpty()
        val title = intent?.getStringExtra(EXTRA_TITLE)?.trim().orEmpty()
        val subUri = intent?.getStringExtra(EXTRA_SUBTITLE_URI)?.trim().orEmpty()
        val subMime = intent?.getStringExtra(EXTRA_SUBTITLE_MIME)?.trim().orEmpty()
        val subtitlesJson = intent?.getStringExtra(EXTRA_SUBTITLES_JSON)?.trim().orEmpty()
        if (uri.isEmpty()) return

        currentTitle = title.ifEmpty { "OpenList 原画投屏" }
        titleText.text = currentTitle

        val subtitleConfigs = buildSubtitleConfigurations(subtitlesJson, subUri, subMime)
        val subtitlesKey = if (subtitlesJson.isNotEmpty()) subtitlesJson else subUri

        if (uri != currentUri || subtitlesKey != currentSubtitlesKey) {
            currentUri = uri
            currentSubtitlesKey = subtitlesKey
            CastPlaybackState.lastError = null
            CastPlaybackState.transportState = "TRANSITIONING"
            badgeText.text = if (subtitleConfigs.isNotEmpty()) {
                "正在缓冲原画视频流（含 ${subtitleConfigs.size} 条同步外挂字幕）…"
            } else {
                "正在缓冲原画视频流…"
            }
            centerSpinner.visibility = View.VISIBLE
            showHud()

            val itemBuilder = MediaItem.Builder().setUri(uri)
            if (subtitleConfigs.isNotEmpty()) {
                itemBuilder.setSubtitleConfigurations(subtitleConfigs)
            }

            val exo = player ?: return
            exo.setMediaItem(itemBuilder.build())
            exo.prepare()
            exo.playWhenReady = true
        } else {
            player?.play()
        }
    }

    private fun buildSubtitleConfigurations(
        subtitlesJson: String,
        fallbackUri: String,
        fallbackMime: String,
    ): List<MediaItem.SubtitleConfiguration> {
        val configs = ArrayList<MediaItem.SubtitleConfiguration>()
        if (subtitlesJson.startsWith("[")) {
            try {
                val arr = JSONArray(subtitlesJson)
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val url = obj.optString("url", "").trim()
                    if (url.isEmpty()) continue
                    val label = obj.optString("label", "").trim().ifEmpty { "外挂字幕 #${configs.size + 1}" }
                    val lang = obj.optString("lang", "").trim().ifEmpty { "zh" }
                    val mime = obj.optString("mime", "").trim().ifEmpty { "application/x-subrip" }
                    val builder = MediaItem.SubtitleConfiguration.Builder(Uri.parse(url))
                        .setMimeType(mime)
                        .setLanguage(lang)
                        .setLabel(label)
                    if (configs.isEmpty()) {
                        builder.setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                    }
                    configs.add(builder.build())
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to parse subtitles JSON: ${t.message}")
            }
        }
        if (configs.isEmpty() && fallbackUri.isNotEmpty()) {
            val effectiveMime = fallbackMime.ifEmpty { "application/x-subrip" }
            val subCfg = MediaItem.SubtitleConfiguration.Builder(Uri.parse(fallbackUri))
                .setMimeType(effectiveMime)
                .setLanguage("zh")
                .setLabel("外挂字幕 (已同步)")
                .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                .build()
            configs.add(subCfg)
        }
        return configs
    }

    private fun updateCodecBadge(tracks: Tracks) {
        var videoInfo: String? = null
        var audioInfo: String? = null
        val subList = ArrayList<RemoteTrackInfo>()
        val audioList = ArrayList<RemoteTrackInfo>()
        var subIdx = 0
        var audioIdx = 0

        for (group in tracks.groups) {
            if (group.length <= 0) continue
            val fmt = group.mediaTrackGroup.getFormat(0)
            when (group.type) {
                C.TRACK_TYPE_VIDEO -> {
                    if (group.isSelected && videoInfo == null) {
                        val res = if (fmt.height >= 2000) "4K" else if (fmt.height > 0) "${fmt.height}p" else ""
                        val codec = fmt.sampleMimeType?.substringAfter('/')?.uppercase().orEmpty()
                        videoInfo = listOf(res, codec).filter { it.isNotEmpty() }.joinToString(" ")
                    }
                }
                C.TRACK_TYPE_AUDIO -> {
                    val codec = fmt.sampleMimeType?.substringAfter('/')?.uppercase().orEmpty()
                    val ch = if (fmt.channelCount > 0) "${fmt.channelCount}ch" else ""
                    val lang = fmt.language?.uppercase().orEmpty()
                    val labelParts = listOfNotNull(
                        fmt.label?.takeIf { it.isNotBlank() },
                        lang.takeIf { it.isNotBlank() },
                        codec.takeIf { it.isNotBlank() },
                        ch.takeIf { it.isNotBlank() }
                    )
                    val label = if (labelParts.isNotEmpty()) labelParts.joinToString(" · ") else "音轨 #${audioIdx + 1}"
                    audioList.add(RemoteTrackInfo(audioIdx, label, group.isSelected))
                    audioIdx++
                    if (group.isSelected && audioInfo == null) {
                        audioInfo = listOf(codec, ch).filter { it.isNotEmpty() }.joinToString(" ")
                    }
                }
                C.TRACK_TYPE_TEXT -> {
                    val codec = fmt.sampleMimeType?.substringAfter('/')?.uppercase().orEmpty()
                    val lang = fmt.language?.uppercase().orEmpty()
                    val labelParts = listOfNotNull(
                        fmt.label?.takeIf { it.isNotBlank() },
                        lang.takeIf { it.isNotBlank() },
                        codec.takeIf { it.isNotBlank() }
                    )
                    val label = if (labelParts.isNotEmpty()) labelParts.joinToString(" · ") else "字幕 #${subIdx + 1}"
                    subList.add(RemoteTrackInfo(subIdx, label, group.isSelected))
                    subIdx++
                }
            }
        }

        CastPlaybackState.subtitleTracks = subList
        CastPlaybackState.audioTracks = audioList

        val subSummary = if (subList.any { it.selected }) "字幕开启" else null
        val combined = listOfNotNull(videoInfo, audioInfo, subSummary).filter { it.isNotEmpty() }.joinToString(" · ")
        val text = combined.ifEmpty { "OpenList 4K 硬解直放" }
        CastPlaybackState.codecBadge = text
        badgeText.text = text
    }

    // MARK: - CastPlayerController

    override fun onPlay() {
        player?.play()
        showHud()
        scheduleHudAutoHide()
    }

    override fun onPause() {
        player?.pause()
        showHud()
    }

    override fun onStop() {
        player?.stop()
        CastPlaybackState.transportState = "STOPPED"
        finish()
    }

    override fun onSeek(positionMs: Long) {
        val exo = player ?: return
        val dur = if (exo.duration > 0 && exo.duration != C.TIME_UNSET) exo.duration else Long.MAX_VALUE
        val clamped = positionMs.coerceIn(0L, dur)
        exo.seekTo(clamped)
        CastPlaybackState.positionMs = clamped
        showHud()
        scheduleHudAutoHide()
    }

    override fun onSelectTrack(type: String, index: Int) {
        val exo = player ?: return
        val trackType = when (type) {
            "text" -> C.TRACK_TYPE_TEXT
            "audio" -> C.TRACK_TYPE_AUDIO
            else -> return
        }
        val groups = exo.currentTracks.groups.filter { it.type == trackType && it.length > 0 }
        val builder = exo.trackSelectionParameters.buildUpon()

        if (trackType == C.TRACK_TYPE_TEXT && index < 0) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            exo.trackSelectionParameters = builder.build()
            showToast("字幕：已关闭")
            updateCodecBadge(exo.currentTracks)
            return
        }

        if (index < 0 || index >= groups.size) return
        val chosenGroup = groups[index]
        val fmt = chosenGroup.mediaTrackGroup.getFormat(0)
        val label = listOfNotNull(fmt.label, fmt.language?.uppercase(), fmt.sampleMimeType?.substringAfter('/'))
            .firstOrNull { !it.isNullOrBlank() } ?: "轨道 #${index + 1}"

        if (trackType == C.TRACK_TYPE_TEXT) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
        }
        builder.clearOverridesOfType(trackType)
        builder.addOverride(TrackSelectionOverride(chosenGroup.mediaTrackGroup, 0))
        exo.trackSelectionParameters = builder.build()
        showToast((if (trackType == C.TRACK_TYPE_AUDIO) "音轨：" else "字幕：") + label)
        showHud()
        scheduleHudAutoHide()
    }

    // MARK: - Remote Key Handling

    override fun onKeyDown(keyCode: Int, event: KeyEvent?): Boolean {
        val exo = player
        when (keyCode) {
            KeyEvent.KEYCODE_DPAD_CENTER,
            KeyEvent.KEYCODE_ENTER,
            KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                if (exo != null) {
                    if (exo.isPlaying) {
                        exo.pause()
                        showToast("已暂停")
                    } else {
                        exo.play()
                        showToast("继续播放")
                    }
                    showHud()
                }
                return true
            }

            KeyEvent.KEYCODE_DPAD_LEFT, KeyEvent.KEYCODE_MEDIA_REWIND -> {
                if (exo != null) {
                    val target = (exo.currentPosition - 15_000L).coerceAtLeast(0L)
                    onSeek(target)
                    showToast("-15 秒")
                }
                return true
            }

            KeyEvent.KEYCODE_DPAD_RIGHT, KeyEvent.KEYCODE_MEDIA_FAST_FORWARD -> {
                if (exo != null) {
                    val maxDur = if (exo.duration > 0) exo.duration else exo.currentPosition + 15_000L
                    val target = (exo.currentPosition + 15_000L).coerceAtMost(maxDur)
                    onSeek(target)
                    showToast("+15 秒")
                }
                return true
            }

            KeyEvent.KEYCODE_DPAD_UP -> {
                cycleTrack(C.TRACK_TYPE_AUDIO)
                return true
            }

            KeyEvent.KEYCODE_DPAD_DOWN -> {
                cycleTrack(C.TRACK_TYPE_TEXT)
                return true
            }

            KeyEvent.KEYCODE_BACK -> {
                onStop()
                return true
            }
        }
        return super.onKeyDown(keyCode, event)
    }

    private fun cycleTrack(trackType: Int) {
        val exo = player ?: return
        val groups = exo.currentTracks.groups.filter { it.type == trackType && it.length > 0 }
        if (groups.isEmpty()) {
            showToast(if (trackType == C.TRACK_TYPE_AUDIO) "无可切换音轨" else "无内嵌字幕轨道")
            return
        }

        val currentIdx = groups.indexOfFirst { it.isSelected }
        val builder = exo.trackSelectionParameters.buildUpon()

        if (trackType == C.TRACK_TYPE_TEXT && currentIdx == groups.lastIndex) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true)
            exo.trackSelectionParameters = builder.build()
            showToast("字幕：已关闭")
            return
        }

        val nextIdx = if (currentIdx < 0) 0 else (currentIdx + 1) % groups.size
        val nextGroup = groups[nextIdx]
        val fmt = nextGroup.mediaTrackGroup.getFormat(0)
        val label = listOfNotNull(fmt.label, fmt.language?.uppercase(), fmt.sampleMimeType?.substringAfter('/'))
            .firstOrNull { !it.isNullOrBlank() } ?: "轨道 #${nextIdx + 1}"

        if (trackType == C.TRACK_TYPE_TEXT) {
            builder.setTrackTypeDisabled(C.TRACK_TYPE_TEXT, false)
        }
        builder.clearOverridesOfType(trackType)
        builder.addOverride(TrackSelectionOverride(nextGroup.mediaTrackGroup, 0))
        exo.trackSelectionParameters = builder.build()
        showToast((if (trackType == C.TRACK_TYPE_AUDIO) "音轨：" else "字幕：") + label)
    }

    private fun showHud() {
        hudContainer.visibility = View.VISIBLE
        handler.removeCallbacks(hideHudRunnable)
        scheduleHudAutoHide()
    }

    private fun scheduleHudAutoHide() {
        handler.removeCallbacks(hideHudRunnable)
        if (player?.isPlaying == true) {
            handler.postDelayed(hideHudRunnable, 4000L)
        }
    }

    private fun showToast(text: String) {
        statusToastText.text = text
        statusToastText.visibility = View.VISIBLE
        handler.removeCallbacks(hideToastRunnable)
        handler.postDelayed(hideToastRunnable, 1800L)
    }

    private val hideToastRunnable = Runnable {
        statusToastText.visibility = View.GONE
    }
}
