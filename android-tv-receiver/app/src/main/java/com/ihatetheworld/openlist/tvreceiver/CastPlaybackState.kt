package com.ihatetheworld.openlist.tvreceiver

import java.util.Locale

data class ExternalSubtitleSpec(
    val url: String,
    val label: String,
    val lang: String,
    val mime: String,
)

data class RemoteTrackInfo(
    val index: Int,
    val label: String,
    val selected: Boolean,
)

interface CastPlayerController {
    fun onPlay()
    fun onPause()
    fun onStop()
    fun onSeek(positionMs: Long)
    fun onSelectTrack(type: String, index: Int)
}

object CastPlaybackState {
    @Volatile var currentUri: String = ""
    @Volatile var currentTitle: String = "OpenList 投屏"
    @Volatile var currentSubtitleUri: String = ""
    @Volatile var currentSubtitleMime: String = ""
    @Volatile var externalSubtitles: List<ExternalSubtitleSpec> = emptyList()
    @Volatile var transportState: String = "STOPPED"
    @Volatile var positionMs: Long = 0L
    @Volatile var durationMs: Long = 0L
    @Volatile var codecBadge: String = ""
    @Volatile var lastError: String? = null
    @Volatile var pendingSeekMs: Long? = null

    @Volatile var subtitleTracks: List<RemoteTrackInfo> = emptyList()
    @Volatile var audioTracks: List<RemoteTrackInfo> = emptyList()

    @Volatile var serverRunning: Boolean = false
    @Volatile var listenPort: Int = 5249
    @Volatile var lastLanIp: String = ""

    @Volatile var controller: CastPlayerController? = null

    fun consumePendingSeekMs(): Long? {
        val v = pendingSeekMs
        pendingSeekMs = null
        return v
    }

    fun resetPlayback() {
        currentSubtitleUri = ""
        currentSubtitleMime = ""
        externalSubtitles = emptyList()
        transportState = "STOPPED"
        positionMs = 0L
        durationMs = 0L
        codecBadge = ""
        lastError = null
        pendingSeekMs = null
        subtitleTracks = emptyList()
        audioTracks = emptyList()
    }

    fun formatHMS(ms: Long): String {
        val totalSeconds = maxOf(0L, ms / 1000L)
        val hours = totalSeconds / 3600L
        val minutes = (totalSeconds % 3600L) / 60L
        val seconds = totalSeconds % 60L
        return String.format(Locale.US, "%02d:%02d:%02d", hours, minutes, seconds)
    }

    fun parseHMS(raw: String): Long {
        val parts = raw.trim().split(":")
        if (parts.size != 3) return 0L
        val h = parts[0].toLongOrNull() ?: return 0L
        val m = parts[1].toLongOrNull() ?: return 0L
        val s = parts[2].substringBefore('.').toLongOrNull() ?: return 0L
        return maxOf(0L, (h * 3600L + m * 60L + s) * 1000L)
    }
}
