package com.ihatetheworld.openlist.tvreceiver

import android.graphics.Color
import android.graphics.drawable.GradientDrawable
import android.media.MediaCodecList
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.widget.LinearLayout
import android.widget.TextView
import androidx.appcompat.app.AppCompatActivity
import java.net.Inet4Address
import java.net.NetworkInterface
import java.util.Collections

class MainActivity : AppCompatActivity() {

    private val handler = Handler(Looper.getMainLooper())
    private lateinit var statusValueView: TextView
    private lateinit var endpointValueView: TextView
    private lateinit var activePlaybackView: TextView

    private val refreshRunnable = object : Runnable {
        override fun run() {
            updateStatusUi()
            handler.postDelayed(this, 2000L)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        CastReceiverService.ensureStarted(this)
        buildStandbyUi()
        updateStatusUi()
    }

    override fun onResume() {
        super.onResume()
        updateStatusUi()
        handler.postDelayed(refreshRunnable, 2000L)
    }

    override fun onPause() {
        handler.removeCallbacks(refreshRunnable)
        super.onPause()
    }

    private fun buildStandbyUi() {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(84, 60, 84, 60)
            background = GradientDrawable(
                GradientDrawable.Orientation.TOP_BOTTOM,
                intArrayOf(0xFF0A0F1E.toInt(), 0xFF05070D.toInt())
            )
        }

        val brandTitle = TextView(this).apply {
            text = "OpenList 电视端 · 原画投屏接收器"
            textSize = 30f
            setTextColor(Color.WHITE)
        }

        val subtitle = TextView(this).apply {
            text = "硬件 HEVC 4K 解码 + FFmpeg DTS-HD/TrueHD 全格式音频支持"
            textSize = 16f
            setTextColor(0xFF93C5FD.toInt())
            setPadding(0, 10, 0, 32)
        }

        val card = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(36, 28, 36, 28)
            background = GradientDrawable().apply {
                setColor(0xFF111827.toInt())
                cornerRadius = 22f
                setStroke(2, 0xFF1F2937.toInt())
            }
        }

        statusValueView = TextView(this).apply {
            textSize = 18f
            setTextColor(0xFF34D399.toInt())
            setPadding(0, 0, 0, 10)
        }

        endpointValueView = TextView(this).apply {
            textSize = 16f
            setTextColor(Color.WHITE)
            setPadding(0, 0, 0, 10)
        }

        activePlaybackView = TextView(this).apply {
            textSize = 15f
            setTextColor(0xFFD1D5DB.toInt())
            setPadding(0, 0, 0, 10)
        }

        val codecSummaryView = TextView(this).apply {
            textSize = 14f
            setTextColor(0xFF9CA3AF.toInt())
            text = "设备：${Build.MODEL} (Android ${Build.VERSION.RELEASE}) · 检测到解码器：${detectCapabilities()}"
        }

        card.addView(statusValueView)
        card.addView(endpointValueView)
        card.addView(activePlaybackView)
        card.addView(codecSummaryView)

        val instructions = TextView(this).apply {
            text = "使用方法：\n1. 在 iPhone / iPad 版 OpenList 打开任意影片点击「投屏」\n2. 选择「OpenList 电视端 (小米电视)」（或手动输入上方局域网 IP）\n3. 电视将自动全屏硬解起播，手机端化身为 Apple TV 风格遥控器"
            textSize = 15f
            setTextColor(0xFF9CA3AF.toInt())
            setPadding(0, 28, 0, 0)
            setLineSpacing(8f, 1.0f)
        }

        root.addView(brandTitle)
        root.addView(subtitle)
        root.addView(card)
        root.addView(instructions)
        setContentView(root)
    }

    private fun updateStatusUi() {
        val lanIp = findLanIpAddress().ifEmpty { CastPlaybackState.lastLanIp }
        statusValueView.text = if (CastPlaybackState.serverRunning) {
            "● 投屏服务运行中 · 等待手机推送原画流"
        } else {
            "○ 正在启动投屏监听服务…"
        }
        endpointValueView.text = if (lanIp.isNotEmpty()) {
            "局域网地址：$lanIp:${CastReceiverService.HTTP_PORT}"
        } else {
            "监听端口：${CastReceiverService.HTTP_PORT}"
        }
        activePlaybackView.text = if (CastPlaybackState.currentUri.isNotEmpty()) {
            "当前状态：${CastPlaybackState.transportState} · ${CastPlaybackState.currentTitle}"
        } else {
            "当前状态：待机中（支持从 iPhone 端一键唤醒全屏播放）"
        }
    }

    private fun detectCapabilities(): String {
        val tags = LinkedHashSet<String>()
        try {
            val list = MediaCodecList(MediaCodecList.ALL_CODECS).codecInfos
            for (info in list) {
                if (info.isEncoder) continue
                val n = info.name.lowercase()
                if (n.contains("hevc")) tags.add("HEVC/4K")
                if (n.contains("dtshd") || n.contains("dts")) tags.add("DTS-HD")
                if (n.contains("ac3")) tags.add("Dolby AC3")
            }
        } catch (_: Throwable) {
        }
        tags.add("FFmpeg 软解音轨")
        return tags.joinToString(" / ")
    }

    private fun findLanIpAddress(): String {
        try {
            for (iface in Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!iface.isUp || iface.isLoopback) continue
                for (addr in Collections.list(iface.inetAddresses)) {
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        return addr.hostAddress ?: continue
                    }
                }
            }
        } catch (_: Throwable) {
        }
        return ""
    }
}
