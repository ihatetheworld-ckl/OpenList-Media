package com.ihatetheworld.openlist

import android.content.Context
import android.media.AudioManager
import android.os.Bundle
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AspectRatio
import androidx.compose.material.icons.filled.Audiotrack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Forward10
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay10
import androidx.compose.material.icons.filled.Subtitles
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import dev.jdtech.mpv.MPVLib
import kotlinx.coroutines.delay
import org.json.JSONArray
import kotlin.math.abs

data class AndroidMpvTrack(
    val id: Int,
    val type: String,
    val title: String,
    val lang: String,
    val codec: String,
    val selected: Boolean,
    val external: Boolean
) {
    fun displayName(): String {
        val parts = listOfNotNull(
            title.takeIf { it.isNotBlank() },
            lang.takeIf { it.isNotBlank() }?.uppercase(),
            codec.takeIf { it.isNotBlank() }?.uppercase(),
            if (external) "外挂" else null
        )
        return if (parts.isEmpty()) "轨道 #$id" else parts.joinToString(" · ")
    }
}

class MpvPlayerActivity : ComponentActivity(), MPVLib.EventObserver {
    companion object {
        const val EXTRA_VIDEO_PATH = "video_path"
        const val EXTRA_TITLE = "title"
        const val EXTRA_VIDEO_URL = "video_url"
        const val EXTRA_SUBTITLE_PATH = "subtitle_path"
        const val EXTRA_FILE_SIZE = "file_size"
        const val EXTRA_INITIAL_POS = "initial_pos"
    }

    private var mpv: MPVLib? = null
    private var localProxy: LocalPlaybackProxy? = null
    private lateinit var videoPath: String
    private lateinit var title: String
    private lateinit var videoUrl: String
    private var subtitlePath: String? = null
    private var fileSize: Long = 0L
    private var initialPos: Double = 0.0

    private var isPausedState by mutableStateOf(false)
    private var isBufferingState by mutableStateOf(true)
    private var currentTimeState by mutableDoubleStateOf(0.0)
    private var durationState by mutableDoubleStateOf(0.0)
    private var cacheDurationState by mutableDoubleStateOf(0.0)
    private var cacheSpeedState by mutableDoubleStateOf(0.0)
    private var playbackSpeedState by mutableFloatStateOf(1.0f)
    private var isFillScreenState by mutableStateOf(false)
    private var videoBadgeState by mutableStateOf("正在加载原画流…")
    private var audioTracksState by mutableStateOf<List<AndroidMpvTrack>>(emptyList())
    private var subTracksState by mutableStateOf<List<AndroidMpvTrack>>(emptyList())
    private var selectedAudioId by mutableStateOf<Int?>(null)
    private var selectedSubId by mutableStateOf<Int?>(null)
    private var errorMsgState by mutableStateOf<String?>(null)

    private var videoW = 0
    private var videoH = 0
    private var videoCodec = ""
    private var audioCodec = ""
    private var hwdecCurrent = ""
    private var isHdr = false
    private var lastTimePublishMs = 0L
    private var lastProgressSaveMs = 0L
    @Volatile private var latestPos = 0.0
    @Volatile private var latestDur = 0.0

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowInsetsControllerCompat(window, window.decorView).apply {
            hide(WindowInsetsCompat.Type.systemBars())
            systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }

        videoPath = intent.getStringExtra(EXTRA_VIDEO_PATH) ?: ""
        title = intent.getStringExtra(EXTRA_TITLE) ?: "OpenList"
        videoUrl = intent.getStringExtra(EXTRA_VIDEO_URL) ?: ""
        subtitlePath = intent.getStringExtra(EXTRA_SUBTITLE_PATH)
        fileSize = intent.getLongExtra(EXTRA_FILE_SIZE, 0L)
        initialPos = intent.getDoubleExtra(EXTRA_INITIAL_POS, 0.0)

        if (videoUrl.isBlank()) {
            Toast.makeText(this, "无效的视频链接", Toast.LENGTH_SHORT).show()
            finish()
            return
        }

        initMpv()

        setContent {
            MaterialTheme {
                PlayerOverlayScreen()
            }
        }
    }

    private fun initMpv() {
        val instance = MPVLib.create(applicationContext) ?: run {
            errorMsgState = "无法初始化 MPV 播放引擎"
            return
        }
        mpv = instance

        val fontsDir = OpenListServerManager.get(this).fontsDir.absolutePath
        instance.setOptionString("profile", "fast")
        instance.setOptionString("vo", "gpu")
        instance.setOptionString("gpu-context", "android")
        instance.setOptionString("hwdec", "mediacodec,mediacodec-copy")
        instance.setOptionString("hwdec-codecs", "all")
        instance.setOptionString("hdr-compute-peak", "no")
        instance.setOptionString("target-colorspace-hint", "yes")
        instance.setOptionString("scale", "bilinear")
        instance.setOptionString("dscale", "bilinear")
        instance.setOptionString("cscale", "bilinear")
        instance.setOptionString("dither-depth", "no")
        instance.setOptionString("deband", "no")
        instance.setOptionString("video-sync", "audio")
        instance.setOptionString("vd-lavc-threads", "4")
        instance.setOptionString("audio-buffer", "0.5")
        instance.setOptionString("keep-open", "yes")

        // 80GB+ UHD Remux streaming cache
        instance.setOptionString("cache", "yes")
        instance.setOptionString("cache-secs", "60")
        instance.setOptionString("demuxer-readahead-secs", "45")
        instance.setOptionString("demuxer-max-bytes", "320MiB")
        instance.setOptionString("demuxer-max-back-bytes", "64MiB")
        instance.setOptionString("stream-buffer-size", "4MiB")
        instance.setOptionString("cache-pause", "yes")
        instance.setOptionString("cache-pause-initial", "yes")
        instance.setOptionString("cache-pause-wait", "5")
        instance.setOptionString("demuxer-hysteresis-secs", "8")
        instance.setOptionString("network-timeout", "30")
        instance.setOptionString("stream-lavf-o", "reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,tcp_nodelay=1")

        if (initialPos >= 3.0) {
            instance.setOptionString("start", String.format("%.1f", initialPos))
        }

        // Bundled STHEITI font for Chinese ASS subtitles
        instance.setOptionString("sub-fonts-dir", fontsDir)
        instance.setOptionString("sub-font", "STHeiti")
        instance.setOptionString("sub-ass-style-overrides", "FontName=STHeiti")
        instance.setOptionString("sub-codepage", "utf-8")
        instance.setOptionString("subs-match-os-language", "yes")
        instance.setOptionString("subs-fallback", "yes")
        instance.setOptionString("force-media-title", title)
        subtitlePath?.let {
            instance.setOptionString("sub-files", it)
            instance.setOptionString("sid", "auto")
        }

        instance.init()
        instance.addObserver(this)
        instance.observeProperty("pause", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
        instance.observeProperty("paused-for-cache", MPVLib.MpvFormat.MPV_FORMAT_FLAG)
        instance.observeProperty("time-pos", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("duration", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("demuxer-cache-duration", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("cache-speed", MPVLib.MpvFormat.MPV_FORMAT_INT64)
        instance.observeProperty("video-params/w", MPVLib.MpvFormat.MPV_FORMAT_INT64)
        instance.observeProperty("video-params/h", MPVLib.MpvFormat.MPV_FORMAT_INT64)
        instance.observeProperty("video-params/sig-peak", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE)
        instance.observeProperty("video-codec", MPVLib.MpvFormat.MPV_FORMAT_STRING)
        instance.observeProperty("audio-codec-name", MPVLib.MpvFormat.MPV_FORMAT_STRING)
        instance.observeProperty("hwdec-current", MPVLib.MpvFormat.MPV_FORMAT_STRING)
        instance.observeProperty("track-list", MPVLib.MpvFormat.MPV_FORMAT_STRING)

        val is115 = videoPath.trim().lowercase().let { it.startsWith("/115") || it.contains("/115-") } ||
            videoUrl.lowercase().let { it.contains("115cdn.net") || it.contains("115.com") }
        val playUrl = if (fileSize > 0L) {
            runCatching {
                LocalPlaybackProxy(
                    upstreamUrl = videoUrl,
                    fileSize = fileSize,
                    fileName = title,
                    prefetchAhead = if (is115) 2 else 4
                ).also { localProxy = it }.start()
            }.getOrDefault(videoUrl)
        } else {
            videoUrl
        }
        instance.command(arrayOf("loadfile", playUrl, "replace"))
    }

    override fun event(eventId: Int) {
        if (eventId == MPVLib.MpvEvent.MPV_EVENT_FILE_LOADED) {
            runOnUiThread {
                isBufferingState = false
                refreshTracks()
            }
        } else if (eventId == MPVLib.MpvEvent.MPV_EVENT_END_FILE) {
            runOnUiThread {
                if (isBufferingState && durationState <= 0.0) {
                    isBufferingState = false
                    errorMsgState = "原画流读取失败或已结束"
                }
            }
        }
    }

    override fun eventProperty(property: String) {}

    override fun eventProperty(property: String, value: Boolean) {
        if (property == "pause" && value && latestPos >= 3.0 && latestDur > 30.0) {
            CloudSyncManager.get(this).recordPlaybackProgress(videoPath, latestPos, latestDur, pushImmediately = true)
        }
        runOnUiThread {
            when (property) {
                "pause" -> isPausedState = value
                "paused-for-cache" -> isBufferingState = value
            }
        }
    }

    override fun eventProperty(property: String, value: Long) {
        runOnUiThread {
            when (property) {
                "cache-speed" -> cacheSpeedState = value.toDouble()
                "video-params/w" -> { videoW = value.toInt(); updateBadge() }
                "video-params/h" -> { videoH = value.toInt(); updateBadge() }
            }
        }
    }

    override fun eventProperty(property: String, value: Double) {
        val nowMs = System.currentTimeMillis()
        when (property) {
            "time-pos" -> {
                latestPos = value
                if (nowMs - lastProgressSaveMs >= 15000L && value >= 3.0 && latestDur > 30.0) {
                    lastProgressSaveMs = nowMs
                    CloudSyncManager.get(this).recordPlaybackProgress(videoPath, value, latestDur, pushImmediately = false)
                }
                if (nowMs - lastTimePublishMs >= 500L) {
                    lastTimePublishMs = nowMs
                    runOnUiThread { currentTimeState = value }
                }
            }
            "duration" -> {
                latestDur = value
                runOnUiThread { durationState = value }
            }
            "demuxer-cache-duration" -> runOnUiThread { cacheDurationState = value }
            "video-params/sig-peak" -> runOnUiThread { isHdr = value > 1.0; updateBadge() }
        }
    }

    override fun eventProperty(property: String, value: String) {
        runOnUiThread {
            when (property) {
                "video-codec" -> { videoCodec = value.uppercase(); updateBadge() }
                "audio-codec-name" -> { audioCodec = value.uppercase(); updateBadge() }
                "hwdec-current" -> { hwdecCurrent = value; updateBadge() }
                "track-list" -> refreshTracks()
            }
        }
    }

    private fun updateBadge() {
        val parts = mutableListOf<String>()
        if (videoW > 0 && videoH > 0) parts.add("${videoW}×${videoH}")
        if (videoCodec.isNotEmpty()) parts.add(videoCodec.substringBefore(" "))
        if (hwdecCurrent.isNotEmpty() && hwdecCurrent != "no") parts.add("硬解")
        if (isHdr) parts.add("HDR")
        if (audioCodec.isNotEmpty()) parts.add(audioCodec)
        if (fileSize > 0L) {
            val gb = fileSize / 1_073_741_824.0
            if (gb >= 1.0) parts.add(String.format("%.1f GB 原盘", gb))
        }
        videoBadgeState = if (parts.isEmpty()) "原画直出" else parts.joinToString(" · ")
    }

    private fun refreshTracks() {
        val raw = mpv?.getPropertyString("track-list") ?: return
        runCatching {
            val arr = JSONArray(raw)
            val audios = mutableListOf<AndroidMpvTrack>()
            val subs = mutableListOf<AndroidMpvTrack>()
            var selAudio: Int? = null
            var selSub: Int? = null
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val id = o.optInt("id", -1)
                val type = o.optString("type", "")
                if (id < 0 || type.isEmpty()) continue
                val selected = o.optBoolean("selected", false)
                val track = AndroidMpvTrack(
                    id = id,
                    type = type,
                    title = o.optString("title", ""),
                    lang = o.optString("lang", ""),
                    codec = o.optString("codec", ""),
                    selected = selected,
                    external = o.optBoolean("external", false)
                )
                if (type == "audio") {
                    audios.add(track)
                    if (selected) selAudio = id
                } else if (type == "sub") {
                    subs.add(track)
                    if (selected) selSub = id
                }
            }
            audioTracksState = audios
            subTracksState = subs
            selectedAudioId = selAudio
            selectedSubId = selSub
        }
    }

    override fun onStop() {
        super.onStop()
        if (latestPos >= 3.0 && latestDur > 30.0) {
            CloudSyncManager.get(this).recordPlaybackProgress(videoPath, latestPos, latestDur, pushImmediately = true)
        }
    }

    override fun onDestroy() {
        val finalPos = if (latestPos > 0.0) latestPos else currentTimeState
        val finalDur = if (latestDur > 0.0) latestDur else durationState
        if (finalPos >= 3.0 && finalDur > 30.0) {
            CloudSyncManager.get(this).recordPlaybackProgress(videoPath, finalPos, finalDur, pushImmediately = true)
        }
        mpv?.let {
            it.removeObserver(this)
            it.detachSurface()
            it.destroy()
        }
        mpv = null
        localProxy?.stop()
        localProxy = null
        super.onDestroy()
    }

    @Composable
    private fun PlayerOverlayScreen() {
        var showControls by remember { mutableStateOf(true) }
        var isScrubbing by remember { mutableStateOf(false) }
        var scrubTime by remember { mutableDoubleStateOf(0.0) }
        var gestureHint by remember { mutableStateOf<String?>(null) }
        var resumeToast by remember { mutableStateOf(if (initialPos >= 3.0) "已从 ${formatTime(initialPos)} 继续播放" else null) }
        var containerSize by remember { mutableStateOf(IntSize(1920, 1080)) }

        var showSpeedMenu by remember { mutableStateOf(false) }
        var showAudioMenu by remember { mutableStateOf(false) }
        var showSubMenu by remember { mutableStateOf(false) }

        val audioMgr = remember { getSystemService(Context.AUDIO_SERVICE) as AudioManager }
        val maxVol = remember { audioMgr.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1) }

        LaunchedEffect(showControls, isPausedState, isScrubbing) {
            if (showControls && !isPausedState && !isScrubbing) {
                delay(4500)
                showControls = false
            }
        }

        LaunchedEffect(resumeToast) {
            if (resumeToast != null) {
                delay(3500)
                resumeToast = null
            }
        }

        DisposableEffect(Unit) {
            onDispose { }
        }

        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(Color.Black)
                .onSizeChanged { containerSize = it }
        ) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    SurfaceView(ctx).apply {
                        holder.addCallback(object : SurfaceHolder.Callback {
                            override fun surfaceCreated(holder: SurfaceHolder) {
                                mpv?.attachSurface(holder.surface)
                            }
                            override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
                                mpv?.setPropertyString("android-surface-size", "${width}x${height}")
                            }
                            override fun surfaceDestroyed(holder: SurfaceHolder) {
                                mpv?.detachSurface()
                            }
                        })
                    }
                }
            )

            // Gesture surface
            var dragMode by remember { mutableStateOf<Int?>(null) } // 1=seek, 2=brightness, 3=volume
            var dragBaseValue by remember { mutableDoubleStateOf(0.0) }
            var accX by remember { mutableFloatStateOf(0f) }
            var accY by remember { mutableFloatStateOf(0f) }

            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .pointerInput(Unit) {
                        detectTapGestures(
                            onTap = { showControls = !showControls },
                            onDoubleTap = { offset ->
                                val w = containerSize.width.coerceAtLeast(1)
                                val ratio = offset.x / w.toFloat()
                                when {
                                    ratio < 0.35f -> {
                                        mpv?.command(arrayOf("seek", "-15", "relative"))
                                        gestureHint = "后退 15 秒"
                                    }
                                    ratio > 0.65f -> {
                                        mpv?.command(arrayOf("seek", "15", "relative"))
                                        gestureHint = "快进 15 秒"
                                    }
                                    else -> {
                                        mpv?.command(arrayOf("cycle", "pause"))
                                        gestureHint = if (isPausedState) "继续播放" else "已暂停"
                                    }
                                }
                            }
                        )
                    }
                    .pointerInput(Unit) {
                        detectDragGestures(
                            onDragStart = { start ->
                                dragMode = null
                                accX = 0f
                                accY = 0f
                            },
                            onDragEnd = {
                                if (dragMode == 1) {
                                    mpv?.command(arrayOf("seek", String.format("%.2f", scrubTime), "absolute"))
                                }
                                isScrubbing = false
                                dragMode = null
                                gestureHint = null
                            },
                            onDragCancel = {
                                isScrubbing = false
                                dragMode = null
                                gestureHint = null
                            },
                            onDrag = { change, dragAmount ->
                                change.consume()
                                accX += dragAmount.x
                                accY += dragAmount.y
                                if (dragMode == null && (abs(accX) > 20f || abs(accY) > 20f)) {
                                    if (abs(accX) > abs(accY)) {
                                        dragMode = 1
                                        dragBaseValue = currentTimeState
                                        isScrubbing = true
                                    } else if (change.position.x < containerSize.width * 0.5f) {
                                        dragMode = 2
                                        val b = window.attributes.screenBrightness
                                        dragBaseValue = (if (b < 0f) 0.5f else b).toDouble()
                                    } else {
                                        dragMode = 3
                                        dragBaseValue = audioMgr.getStreamVolume(AudioManager.STREAM_MUSIC).toDouble() / maxVol
                                    }
                                }
                                when (dragMode) {
                                    1 -> {
                                        val span = containerSize.width.coerceAtLeast(300)
                                        val delta = (accX / span.toDouble()) * 180.0
                                        val target = (dragBaseValue + delta).coerceIn(0.0, durationState.coerceAtLeast(1.0))
                                        scrubTime = target
                                        gestureHint = "${formatTime(target)} / ${formatTime(durationState)}"
                                    }
                                    2 -> {
                                        val span = (containerSize.height * 0.6f).coerceAtLeast(200f)
                                        val next = (dragBaseValue + (-accY / span)).coerceIn(0.02, 1.0).toFloat()
                                        window.attributes = window.attributes.apply { screenBrightness = next }
                                        gestureHint = "亮度 ${(next * 100).toInt()}%"
                                    }
                                    3 -> {
                                        val span = (containerSize.height * 0.6f).coerceAtLeast(200f)
                                        val next = (dragBaseValue + (-accY / span)).coerceIn(0.0, 1.0)
                                        audioMgr.setStreamVolume(AudioManager.STREAM_MUSIC, (next * maxVol).toInt(), 0)
                                        gestureHint = "音量 ${(next * 100).toInt()}%"
                                    }
                                }
                            }
                        )
                    }
            )

            if (isBufferingState && errorMsgState == null) {
                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .background(Color.Black.copy(alpha = 0.72f), RoundedCornerShape(14.dp))
                        .padding(horizontal = 20.dp, vertical = 14.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    CircularProgressIndicator(color = Color.White, modifier = Modifier.size(32.dp))
                    Spacer(Modifier.size(10.dp))
                    val speedStr = formatSpeed(cacheSpeedState)
                    Text(
                        text = if (speedStr != null) "正在缓冲原画视频流… ($speedStr)" else "正在缓冲原画视频流…",
                        color = Color.White
                    )
                }
            }

            gestureHint?.let { hint ->
                Text(
                    text = hint,
                    color = Color.White,
                    fontWeight = FontWeight.SemiBold,
                    modifier = Modifier
                        .align(Alignment.Center)
                        .background(Color.Black.copy(alpha = 0.75f), CircleShape)
                        .padding(horizontal = 16.dp, vertical = 8.dp)
                )
            }

            resumeToast?.let { msg ->
                Text(
                    text = msg,
                    color = Color.White,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 86.dp)
                        .background(Color.Black.copy(alpha = 0.75f), CircleShape)
                        .padding(horizontal = 14.dp, vertical = 6.dp)
                )
            }

            errorMsgState?.let { err ->
                Column(
                    modifier = Modifier
                        .align(Alignment.Center)
                        .background(Color.Black.copy(alpha = 0.85f), RoundedCornerShape(16.dp))
                        .padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Text(err, color = Color.White)
                    Spacer(Modifier.size(12.dp))
                    TextButton(onClick = { finish() }) { Text("返回文件列表", color = Color.White) }
                }
            }

            if (showControls) {
                Column(modifier = Modifier.fillMaxSize()) {
                    // Top bar
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(Brush.verticalGradient(listOf(Color.Black.copy(alpha = 0.75f), Color.Transparent)))
                            .padding(horizontal = 16.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(onClick = { finish() }) {
                            Icon(Icons.Default.Close, contentDescription = "关闭", tint = Color.White)
                        }
                        Column(modifier = Modifier.weight(1f).padding(horizontal = 6.dp)) {
                            Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text(videoBadgeState, color = Color.White.copy(alpha = 0.8f), style = MaterialTheme.typography.bodySmall, maxLines = 1)
                        }
                        IconButton(onClick = {
                            isFillScreenState = !isFillScreenState
                            mpv?.setPropertyString("panscan", if (isFillScreenState) "1.0" else "0.0")
                        }) {
                            Icon(Icons.Default.AspectRatio, contentDescription = "缩放", tint = Color.White)
                        }
                        Box {
                            TextButton(onClick = { showSpeedMenu = true }) {
                                Text("${playbackSpeedState}×", color = Color.White)
                            }
                            DropdownMenu(expanded = showSpeedMenu, onDismissRequest = { showSpeedMenu = false }) {
                                listOf(0.75f, 1.0f, 1.25f, 1.5f, 2.0f).forEach { spd ->
                                    DropdownMenuItem(
                                        text = { Text("${spd}×") },
                                        onClick = {
                                            playbackSpeedState = spd
                                            mpv?.setPropertyDouble("speed", spd.toDouble())
                                            showSpeedMenu = false
                                        }
                                    )
                                }
                            }
                        }
                        if (audioTracksState.isNotEmpty()) {
                            Box {
                                IconButton(onClick = { showAudioMenu = true }) {
                                    Icon(Icons.Default.Audiotrack, contentDescription = "音轨", tint = Color.White)
                                }
                                DropdownMenu(expanded = showAudioMenu, onDismissRequest = { showAudioMenu = false }) {
                                    audioTracksState.forEach { tr ->
                                        DropdownMenuItem(
                                            text = { Text((if (tr.id == selectedAudioId) "✓ " else "") + tr.displayName()) },
                                            onClick = {
                                                selectedAudioId = tr.id
                                                mpv?.setPropertyString("aid", tr.id.toString())
                                                showAudioMenu = false
                                            }
                                        )
                                    }
                                }
                            }
                        }
                        Box {
                            IconButton(onClick = { showSubMenu = true }) {
                                Icon(Icons.Default.Subtitles, contentDescription = "字幕", tint = Color.White)
                            }
                            DropdownMenu(expanded = showSubMenu, onDismissRequest = { showSubMenu = false }) {
                                DropdownMenuItem(
                                    text = { Text((if (selectedSubId == null) "✓ " else "") + "关闭字幕") },
                                    onClick = {
                                        selectedSubId = null
                                        mpv?.setPropertyString("sid", "no")
                                        showSubMenu = false
                                    }
                                )
                                subTracksState.forEach { tr ->
                                    DropdownMenuItem(
                                        text = { Text((if (tr.id == selectedSubId) "✓ " else "") + tr.displayName()) },
                                        onClick = {
                                            selectedSubId = tr.id
                                            mpv?.setPropertyString("sid", tr.id.toString())
                                            showSubMenu = false
                                        }
                                    )
                                }
                            }
                        }
                    }

                    Spacer(Modifier.weight(1f))

                    // Center transport
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(36.dp, Alignment.CenterHorizontally),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        IconButton(
                            onClick = { mpv?.command(arrayOf("seek", "-15", "relative")) },
                            modifier = Modifier.size(54.dp).background(Color.Black.copy(alpha = 0.45f), CircleShape)
                        ) {
                            Icon(Icons.Default.Replay10, contentDescription = "-15s", tint = Color.White, modifier = Modifier.size(30.dp))
                        }
                        IconButton(
                            onClick = { mpv?.command(arrayOf("cycle", "pause")) },
                            modifier = Modifier.size(68.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape)
                        ) {
                            Icon(
                                if (isPausedState) Icons.Default.PlayArrow else Icons.Default.Pause,
                                contentDescription = "播放/暂停",
                                tint = Color.White,
                                modifier = Modifier.size(38.dp)
                            )
                        }
                        IconButton(
                            onClick = { mpv?.command(arrayOf("seek", "15", "relative")) },
                            modifier = Modifier.size(54.dp).background(Color.Black.copy(alpha = 0.45f), CircleShape)
                        ) {
                            Icon(Icons.Default.Forward10, contentDescription = "+15s", tint = Color.White, modifier = Modifier.size(30.dp))
                        }
                    }

                    Spacer(Modifier.weight(1f))

                    // Bottom bar
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .background(Brush.verticalGradient(listOf(Color.Transparent, Color.Black.copy(alpha = 0.8f))))
                            .padding(horizontal = 20.dp, vertical = 14.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text(formatTime(if (isScrubbing) scrubTime else currentTimeState), color = Color.White, modifier = Modifier.width(64.dp))
                            Slider(
                                value = (if (isScrubbing) scrubTime else currentTimeState).toFloat(),
                                onValueChange = {
                                    isScrubbing = true
                                    scrubTime = it.toDouble()
                                },
                                onValueChangeFinished = {
                                    isScrubbing = false
                                    mpv?.command(arrayOf("seek", String.format("%.2f", scrubTime), "absolute"))
                                },
                                valueRange = 0f..durationState.coerceAtLeast(1.0).toFloat(),
                                colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Color.White),
                                modifier = Modifier.weight(1f)
                            )
                            Text(formatTime(durationState), color = Color.White.copy(alpha = 0.85f), modifier = Modifier.width(64.dp))
                        }
                        val speedStr = formatSpeed(cacheSpeedState)
                        if (cacheDurationState > 0 || speedStr != null) {
                            val parts = listOfNotNull(
                                if (cacheDurationState > 0) "已预缓存 ${cacheDurationState.toInt()} 秒" else null,
                                speedStr
                            )
                            Text(
                                parts.joinToString(" · "),
                                color = Color.White.copy(alpha = 0.72f),
                                style = MaterialTheme.typography.labelSmall,
                                modifier = Modifier.align(Alignment.End)
                            )
                        }
                    }
                }
            }
        }
    }

    private fun formatTime(seconds: Double): String {
        if (!seconds.isFinite() || seconds < 0) return "00:00"
        val total = seconds.toInt()
        val h = total / 3600
        val m = (total % 3600) / 60
        val s = total % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
    }

    private fun formatSpeed(bps: Double): String? {
        if (bps <= 1024.0) return null
        val mb = bps / 1_048_576.0
        return if (mb >= 1.0) "%.1f MB/s".format(mb) else "%.0f KB/s".format(bps / 1024.0)
    }
}
