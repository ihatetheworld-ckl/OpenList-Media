package com.ihatetheworld.openlist.tvreceiver

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.DatagramPacket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.MulticastSocket
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.Collections
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class CastReceiverService : Service() {

    companion object {
        private const val TAG = "OpenListCastService"
        const val HTTP_PORT = 5249
        private const val NOTIFICATION_ID = 101
        private const val CHANNEL_ID = "openlist_cast_channel"
        private const val UDN = "uuid:openlist-tv-receiver-5249"

        fun ensureStarted(context: Context) {
            val intent = Intent(context, CastReceiverService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val httpPool: ExecutorService = Executors.newCachedThreadPool()

    @Volatile private var running = false
    private var serverSocket: ServerSocket? = null
    private var acceptThread: Thread? = null
    private var ssdpThread: Thread? = null
    private var ssdpSocket: MulticastSocket? = null
    private var wifiLock: WifiManager.WifiLock? = null

    private var nsdManager: NsdManager? = null
    private var nsdListener: NsdManager.RegistrationListener? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        startForegroundNotification()
        acquireWifiLock()
        startHttpServer()
        registerNsdService()
        startBestEffortSsdp()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!running) {
            startHttpServer()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        running = false
        CastPlaybackState.serverRunning = false
        try { serverSocket?.close() } catch (_: Throwable) {}
        try { ssdpSocket?.close() } catch (_: Throwable) {}
        try { wifiLock?.takeIf { it.isHeld }?.release() } catch (_: Throwable) {}
        unregisterNsdService()
        httpPool.shutdownNow()
        super.onDestroy()
    }

    private fun startForegroundNotification() {
        val launchIntent = Intent(this, MainActivity::class.java)
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pi = PendingIntent.getActivity(this, 0, launchIntent, pendingFlags)

        val builder: Notification.Builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channel = NotificationChannel(
                CHANNEL_ID,
                "OpenList 电视投屏接收服务",
                NotificationManager.IMPORTANCE_LOW
            )
            nm.createNotificationChannel(channel)
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val notification = builder
            .setContentTitle("OpenList 电视投屏就绪")
            .setContentText("监听端口 $HTTP_PORT · 等待 iPhone / iPad 原画投屏")
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setContentIntent(pi)
            .setOngoing(true)
            .build()

        startForeground(NOTIFICATION_ID, notification)
    }

    private fun acquireWifiLock() {
        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
            @Suppress("DEPRECATION")
            val lock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "OpenListTV:CastWifiLock")
            lock.setReferenceCounted(false)
            lock.acquire()
            wifiLock = lock
        } catch (t: Throwable) {
            Log.w(TAG, "WifiLock skipped: ${t.message}")
        }
    }

    private fun startHttpServer() {
        if (running) return
        running = true
        CastPlaybackState.lastLanIp = findLanIpAddress()
        CastPlaybackState.listenPort = HTTP_PORT

        acceptThread = Thread {
            try {
                val ss = ServerSocket(HTTP_PORT).apply { reuseAddress = true }
                serverSocket = ss
                CastPlaybackState.serverRunning = true
                Log.i(TAG, "DLNA HTTP server listening on port $HTTP_PORT")
                while (running && !ss.isClosed) {
                    val client = ss.accept()
                    httpPool.execute { handleHttpClient(client) }
                }
            } catch (t: Throwable) {
                if (running) {
                    Log.e(TAG, "HTTP server error: ${t.message}")
                }
                CastPlaybackState.serverRunning = false
            }
        }.apply {
            name = "OpenListTV-HTTP"
            isDaemon = true
            start()
        }
    }

    private fun handleHttpClient(socket: Socket) {
        socket.use { client ->
            try {
                client.soTimeout = 8000
                val input = BufferedInputStream(client.getInputStream())
                val req = readHttpRequest(input) ?: return

                when {
                    req.method == "GET" && req.path == "/ping" -> {
                        writeHttpResponse(client, 200, "OK", "text/plain; charset=utf-8", "ok".toByteArray())
                    }
                    req.method == "GET" && req.path == "/tracks" -> {
                        val json = buildTracksJson()
                        writeHttpResponse(client, 200, "OK", "application/json; charset=utf-8", json.toByteArray(Charsets.UTF_8))
                    }
                    req.method == "POST" && req.path == "/tracks/select" -> {
                        val respJson = handleTrackSelect(req.body)
                        writeHttpResponse(client, 200, "OK", "application/json; charset=utf-8", respJson.toByteArray(Charsets.UTF_8))
                    }
                    req.method == "GET" && req.path == "/description.xml" -> {
                        val xml = buildDeviceDescriptionXml()
                        writeHttpResponse(client, 200, "OK", "text/xml; charset=\"utf-8\"", xml.toByteArray(Charsets.UTF_8))
                    }
                    req.method == "POST" && req.path == "/avtransport" -> {
                        val respXml = handleAVTransport(req.headers, req.body)
                        writeHttpResponse(client, 200, "OK", "text/xml; charset=\"utf-8\"", respXml.toByteArray(Charsets.UTF_8))
                    }
                    req.method == "POST" && req.path == "/renderingcontrol" -> {
                        val respXml = handleRenderingControl(req.headers, req.body)
                        writeHttpResponse(client, 200, "OK", "text/xml; charset=\"utf-8\"", respXml.toByteArray(Charsets.UTF_8))
                    }
                    else -> {
                        writeHttpResponse(client, 404, "Not Found", "text/plain", "Not Found".toByteArray())
                    }
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Client request error: ${t.message}")
            }
        }
    }

    private data class HttpReq(
        val method: String,
        val path: String,
        val headers: Map<String, String>,
        val body: String,
    )

    private fun readHttpRequest(input: InputStream): HttpReq? {
        val buf = ByteArrayOutputStream()
        var b1 = -1
        var b2 = -1
        var b3 = -1
        var b4: Int
        while (true) {
            val ch = input.read()
            if (ch == -1) return null
            buf.write(ch)
            b4 = b3
            b3 = b2
            b2 = b1
            b1 = ch
            if (b4 == '\r'.code && b3 == '\n'.code && b2 == '\r'.code && b1 == '\n'.code) {
                break
            }
            if (buf.size() > 65_536) return null
        }

        val headerStr = buf.toString(Charsets.UTF_8.name())
        val lines = headerStr.split("\r\n")
        val reqLine = lines.firstOrNull() ?: return null
        val parts = reqLine.split(" ")
        if (parts.size < 2) return null
        val method = parts[0].uppercase()
        val path = parts[1].substringBefore("?")

        val headers = HashMap<String, String>()
        for (line in lines.drop(1)) {
            val idx = line.indexOf(':')
            if (idx > 0) {
                headers[line.substring(0, idx).trim().lowercase()] = line.substring(idx + 1).trim()
            }
        }

        val contentLength = headers["content-length"]?.toIntOrNull()?.coerceIn(0, 512_000) ?: 0
        val bodyBytes = ByteArray(contentLength)
        var readTotal = 0
        while (readTotal < contentLength) {
            val n = input.read(bodyBytes, readTotal, contentLength - readTotal)
            if (n <= 0) break
            readTotal += n
        }
        val body = String(bodyBytes, 0, readTotal, Charsets.UTF_8)
        return HttpReq(method, path, headers, body)
    }

    private fun writeHttpResponse(socket: Socket, code: Int, reason: String, contentType: String, body: ByteArray) {
        val headers = buildString {
            append("HTTP/1.1 ").append(code).append(' ').append(reason).append("\r\n")
            append("Content-Type: ").append(contentType).append("\r\n")
            append("Content-Length: ").append(body.size).append("\r\n")
            append("Connection: close\r\n")
            append("Server: Linux/3.14, UPnP/1.0, OpenListTV/1.0\r\n")
            append("EXT:\r\n\r\n")
        }
        val out = socket.getOutputStream()
        out.write(headers.toByteArray(Charsets.UTF_8))
        if (body.isNotEmpty()) {
            out.write(body)
        }
        out.flush()
    }

    private fun buildDeviceDescriptionXml(): String {
        val model = Build.MODEL ?: "MiTV4"
        return """
            <?xml version="1.0" encoding="utf-8"?>
            <root xmlns="urn:schemas-upnp-org:device-1-0" xmlns:dlna="urn:schemas-dlna-org:device-1-0">
              <specVersion>
                <major>1</major>
                <minor>0</minor>
              </specVersion>
              <device>
                <deviceType>urn:schemas-upnp-org:device:MediaRenderer:1</deviceType>
                <friendlyName>OpenList 电视端 (小米电视)</friendlyName>
                <manufacturer>OpenList</manufacturer>
                <modelDescription>OpenList 4K Hardware Media3 Renderer</modelDescription>
                <modelName>$model</modelName>
                <UDN>$UDN</UDN>
                <dlna:X_DLNADOC xmlns:dlna="urn:schemas-dlna-org:device-1-0">DMR-1.50</dlna:X_DLNADOC>
                <serviceList>
                  <service>
                    <serviceType>urn:schemas-upnp-org:service:AVTransport:1</serviceType>
                    <serviceId>urn:upnp-org:serviceId:AVTransport</serviceId>
                    <SCPDURL>/avtransport/scpd.xml</SCPDURL>
                    <controlURL>/avtransport</controlURL>
                    <eventSubURL>/avtransport/event</eventSubURL>
                  </service>
                  <service>
                    <serviceType>urn:schemas-upnp-org:service:RenderingControl:1</serviceType>
                    <serviceId>urn:upnp-org:serviceId:RenderingControl</serviceId>
                    <SCPDURL>/renderingcontrol/scpd.xml</SCPDURL>
                    <controlURL>/renderingcontrol</controlURL>
                    <eventSubURL>/renderingcontrol/event</eventSubURL>
                  </service>
                </serviceList>
              </device>
            </root>
        """.trimIndent()
    }

    private fun handleAVTransport(headers: Map<String, String>, body: String): String {
        val action = extractSoapAction(headers, body)
        val serviceType = "urn:schemas-upnp-org:service:AVTransport:1"

        return when (action) {
            "SetAVTransportURI" -> {
                val rawUri = extractXmlTag(body, "CurrentURI").orEmpty()
                val uri = unescapeXml(rawUri).trim()
                val rawMeta = extractXmlTag(body, "CurrentURIMetaData").orEmpty()
                val unescapedMeta = unescapeXml(rawMeta)
                val parsedTitle = extractXmlTag(unescapedMeta, "title")?.let { unescapeXml(it) }?.trim()
                val rawSubUri = extractXmlTag(unescapedMeta, "CaptionInfoEx")
                    ?: extractXmlTag(unescapedMeta, "subtitleURL")
                val subUri = rawSubUri?.let { unescapeXml(it) }?.trim().orEmpty()
                val subMime = inferSubtitleMimeType(subUri)
                val rawSubtitlesJson = extractXmlTag(unescapedMeta, "subtitles")?.let { unescapeXml(it) }?.trim().orEmpty()
                val parsedSubtitles = parseExternalSubtitles(rawSubtitlesJson, subUri, subMime)

                CastPlaybackState.resetPlayback()
                CastPlaybackState.currentUri = uri
                CastPlaybackState.currentTitle = if (!parsedTitle.isNullOrEmpty()) parsedTitle else "OpenList 原画投屏"
                CastPlaybackState.externalSubtitles = parsedSubtitles
                CastPlaybackState.currentSubtitleUri = parsedSubtitles.firstOrNull()?.url ?: subUri
                CastPlaybackState.currentSubtitleMime = parsedSubtitles.firstOrNull()?.mime ?: subMime
                Log.i(TAG, "SetAVTransportURI: uri=$uri subs=${parsedSubtitles.size} title=${CastPlaybackState.currentTitle}")
                soapEnvelope(serviceType, action, "")
            }

            "Play" -> {
                val uri = CastPlaybackState.currentUri
                if (uri.isNotEmpty()) {
                    val activeCtrl = CastPlaybackState.controller
                    if (activeCtrl != null && CastPlaybackState.transportState == "PAUSED_PLAYBACK") {
                        mainHandler.post { activeCtrl.onPlay() }
                    } else {
                        CastPlaybackState.transportState = "TRANSITIONING"
                        mainHandler.post {
                            launchPlayerActivity(
                                uri,
                                CastPlaybackState.currentTitle,
                                CastPlaybackState.currentSubtitleUri,
                                CastPlaybackState.currentSubtitleMime,
                                serializeExternalSubtitles(CastPlaybackState.externalSubtitles)
                            )
                        }
                    }
                }
                soapEnvelope(serviceType, action, "")
            }

            "Pause" -> {
                CastPlaybackState.controller?.let { ctrl ->
                    mainHandler.post { ctrl.onPause() }
                }
                soapEnvelope(serviceType, action, "")
            }

            "Stop" -> {
                CastPlaybackState.transportState = "STOPPED"
                CastPlaybackState.controller?.let { ctrl ->
                    mainHandler.post { ctrl.onStop() }
                }
                soapEnvelope(serviceType, action, "")
            }

            "Seek" -> {
                val target = extractXmlTag(body, "Target").orEmpty()
                val ms = CastPlaybackState.parseHMS(target)
                val ctrl = CastPlaybackState.controller
                if (ctrl != null) {
                    mainHandler.post { ctrl.onSeek(ms) }
                } else {
                    CastPlaybackState.pendingSeekMs = ms
                }
                soapEnvelope(serviceType, action, "")
            }

            "GetPositionInfo" -> {
                val pos = CastPlaybackState.formatHMS(CastPlaybackState.positionMs)
                val dur = CastPlaybackState.formatHMS(CastPlaybackState.durationMs)
                val uri = escapeXml(CastPlaybackState.currentUri)
                soapEnvelope(
                    serviceType,
                    action,
                    """
                    <Track>1</Track>
                    <TrackDuration>$dur</TrackDuration>
                    <TrackMetaData></TrackMetaData>
                    <TrackURI>$uri</TrackURI>
                    <RelTime>$pos</RelTime>
                    <AbsTime>$pos</AbsTime>
                    <RelCount>2147483647</RelCount>
                    <AbsCount>2147483647</AbsCount>
                    """.trimIndent()
                )
            }

            "GetTransportInfo" -> {
                val st = CastPlaybackState.transportState
                soapEnvelope(
                    serviceType,
                    action,
                    """
                    <CurrentTransportState>$st</CurrentTransportState>
                    <CurrentTransportStatus>OK</CurrentTransportStatus>
                    <CurrentSpeed>1</CurrentSpeed>
                    """.trimIndent()
                )
            }

            "GetMediaInfo" -> {
                val dur = CastPlaybackState.formatHMS(CastPlaybackState.durationMs)
                val uri = escapeXml(CastPlaybackState.currentUri)
                soapEnvelope(
                    serviceType,
                    action,
                    """
                    <NrTracks>1</NrTracks>
                    <MediaDuration>$dur</MediaDuration>
                    <CurrentURI>$uri</CurrentURI>
                    <CurrentURIMetaData></CurrentURIMetaData>
                    <NextURI></NextURI>
                    <NextURIMetaData></NextURIMetaData>
                    <PlayMedium>NETWORK</PlayMedium>
                    <RecordMedium>NOT_IMPLEMENTED</RecordMedium>
                    <WriteStatus>NOT_IMPLEMENTED</WriteStatus>
                    """.trimIndent()
                )
            }

            else -> soapEnvelope(serviceType, action, "")
        }
    }

    private fun handleRenderingControl(headers: Map<String, String>, body: String): String {
        val action = extractSoapAction(headers, body)
        val serviceType = "urn:schemas-upnp-org:service:RenderingControl:1"
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val maxVol = maxOf(1, am.getStreamMaxVolume(AudioManager.STREAM_MUSIC))
        val curVol = am.getStreamVolume(AudioManager.STREAM_MUSIC)

        return when (action) {
            "GetVolume" -> {
                val pct = ((curVol * 100.0) / maxVol).roundToInt().coerceIn(0, 100)
                soapEnvelope(serviceType, action, "<CurrentVolume>$pct</CurrentVolume>")
            }

            "SetVolume" -> {
                val desired = extractXmlTag(body, "DesiredVolume")?.toIntOrNull()?.coerceIn(0, 100) ?: 50
                val targetIndex = ((desired / 100.0) * maxVol).roundToInt().coerceIn(0, maxVol)
                am.setStreamVolume(AudioManager.STREAM_MUSIC, targetIndex, 0)
                soapEnvelope(serviceType, action, "")
            }

            "GetMute" -> {
                val muted = am.isStreamMute(AudioManager.STREAM_MUSIC)
                soapEnvelope(serviceType, action, "<CurrentMute>${if (muted) 1 else 0}</CurrentMute>")
            }

            "SetMute" -> {
                val raw = extractXmlTag(body, "DesiredMute")?.trim()?.lowercase()
                val mute = (raw == "1" || raw == "true")
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    am.adjustStreamVolume(
                        AudioManager.STREAM_MUSIC,
                        if (mute) AudioManager.ADJUST_MUTE else AudioManager.ADJUST_UNMUTE,
                        0
                    )
                }
                soapEnvelope(serviceType, action, "")
            }

            else -> soapEnvelope(serviceType, action, "")
        }
    }

    private fun buildTracksJson(): String {
        val root = JSONObject()
        val subsArr = JSONArray()
        for (t in CastPlaybackState.subtitleTracks) {
            subsArr.put(
                JSONObject()
                    .put("index", t.index)
                    .put("label", t.label)
                    .put("selected", t.selected)
            )
        }
        val audioArr = JSONArray()
        for (t in CastPlaybackState.audioTracks) {
            audioArr.put(
                JSONObject()
                    .put("index", t.index)
                    .put("label", t.label)
                    .put("selected", t.selected)
            )
        }
        root.put("subtitles", subsArr)
        root.put("audio", audioArr)
        return root.toString()
    }

    private fun handleTrackSelect(body: String): String {
        return try {
            val obj = JSONObject(body)
            val type = obj.optString("type", "")
            val index = obj.optInt("index", -1)
            val ctrl = CastPlaybackState.controller
            if (ctrl != null && (type == "text" || type == "audio")) {
                mainHandler.post { ctrl.onSelectTrack(type, index) }
                JSONObject().put("ok", true).toString()
            } else {
                JSONObject().put("ok", false).toString()
            }
        } catch (_: Throwable) {
            JSONObject().put("ok", false).toString()
        }
    }

    private fun inferSubtitleMimeType(uri: String): String {
        val clean = uri.substringBefore('?').lowercase()
        return when {
            clean.endsWith(".ass") || clean.endsWith(".ssa") -> "text/x-ssa"
            clean.endsWith(".vtt") -> "text/vtt"
            clean.endsWith(".srt") -> "application/x-subrip"
            else -> "application/x-subrip"
        }
    }

    private fun parseExternalSubtitles(
        jsonRaw: String,
        fallbackUri: String,
        fallbackMime: String,
    ): List<ExternalSubtitleSpec> {
        val result = ArrayList<ExternalSubtitleSpec>()
        val seenUrls = HashSet<String>()
        if (jsonRaw.startsWith("[")) {
            try {
                val arr = JSONArray(jsonRaw)
                for (i in 0 until arr.length()) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val url = obj.optString("url", "").trim()
                    if (url.isEmpty() || !seenUrls.add(url)) continue
                    val label = obj.optString("label", "").trim().ifEmpty { "外挂字幕 #${result.size + 1}" }
                    val lang = obj.optString("lang", "").trim().ifEmpty { "zh" }
                    val mime = obj.optString("mime", "").trim().ifEmpty { inferSubtitleMimeType(url) }
                    result.add(ExternalSubtitleSpec(url = url, label = label, lang = lang, mime = mime))
                }
            } catch (t: Throwable) {
                Log.w(TAG, "Failed to parse openlist:subtitles JSON: ${t.message}")
            }
        }
        if (fallbackUri.isNotEmpty() && seenUrls.add(fallbackUri)) {
            result.add(
                ExternalSubtitleSpec(
                    url = fallbackUri,
                    label = if (result.isEmpty()) "外挂字幕 (已同步)" else "外挂字幕 #${result.size + 1}",
                    lang = "zh",
                    mime = fallbackMime.ifEmpty { inferSubtitleMimeType(fallbackUri) }
                )
            )
        }
        return result
    }

    private fun serializeExternalSubtitles(list: List<ExternalSubtitleSpec>): String {
        if (list.isEmpty()) return ""
        val arr = JSONArray()
        for (item in list) {
            arr.put(
                JSONObject()
                    .put("url", item.url)
                    .put("label", item.label)
                    .put("lang", item.lang)
                    .put("mime", item.mime)
            )
        }
        return arr.toString()
    }

    private fun launchPlayerActivity(
        uri: String,
        title: String,
        subtitleUri: String,
        subtitleMime: String,
        subtitlesJson: String,
    ) {
        val intent = Intent(this, PlayerActivity::class.java).apply {
            addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP or
                    Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            )
            putExtra(PlayerActivity.EXTRA_URI, uri)
            putExtra(PlayerActivity.EXTRA_TITLE, title)
            putExtra(PlayerActivity.EXTRA_SUBTITLE_URI, subtitleUri)
            putExtra(PlayerActivity.EXTRA_SUBTITLE_MIME, subtitleMime)
            putExtra(PlayerActivity.EXTRA_SUBTITLES_JSON, subtitlesJson)
        }
        startActivity(intent)
    }

    private fun registerNsdService() {
        try {
            val manager = getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
            nsdManager = manager
            val info = NsdServiceInfo().apply {
                serviceName = "OpenList TV"
                serviceType = "_openlist-cast._tcp."
                port = HTTP_PORT
            }
            val listener = object : NsdManager.RegistrationListener {
                override fun onServiceRegistered(serviceInfo: NsdServiceInfo) {
                    Log.i(TAG, "NSD registered: ${serviceInfo.serviceName}")
                }
                override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
                override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) {}
                override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) {}
            }
            nsdListener = listener
            manager.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (t: Throwable) {
            Log.w(TAG, "NSD registration failed: ${t.message}")
        }
    }

    private fun unregisterNsdService() {
        val mgr = nsdManager ?: return
        val listener = nsdListener ?: return
        try {
            mgr.unregisterService(listener)
        } catch (_: Throwable) {
        }
        nsdListener = null
    }

    private fun startBestEffortSsdp() {
        ssdpThread = Thread {
            try {
                val socket = MulticastSocket(1900).apply { reuseAddress = true }
                ssdpSocket = socket
                val group = InetAddress.getByName("239.255.255.250")
                socket.joinGroup(group)
                val buf = ByteArray(2048)
                while (running && !socket.isClosed) {
                    val pkt = DatagramPacket(buf, buf.size)
                    socket.receive(pkt)
                    val msg = String(pkt.data, 0, pkt.length, Charsets.UTF_8)
                    if (!msg.startsWith("M-SEARCH", ignoreCase = true)) continue
                    val lanIp = findLanIpAddress()
                    if (lanIp.isEmpty()) continue
                    val st = msg.lines()
                        .firstOrNull { it.trim().lowercase().startsWith("st:") }
                        ?.substringAfter(":")?.trim()
                        ?: "urn:schemas-upnp-org:service:AVTransport:1"
                    val reply = buildString {
                        append("HTTP/1.1 200 OK\r\n")
                        append("CACHE-CONTROL: max-age=1800\r\n")
                        append("EXT:\r\n")
                        append("LOCATION: http://").append(lanIp).append(":").append(HTTP_PORT).append("/description.xml\r\n")
                        append("SERVER: Linux/3.14, UPnP/1.0, OpenListTV/1.0\r\n")
                        append("ST: ").append(st).append("\r\n")
                        append("USN: ").append(UDN).append("::").append(st).append("\r\n\r\n")
                    }.toByteArray(Charsets.UTF_8)
                    val respPkt = DatagramPacket(reply, reply.size, pkt.address, pkt.port)
                    socket.send(respPkt)
                }
            } catch (t: Throwable) {
                // Expected if Xiaomi / Bilibili service already holds UDP 1900 exclusively; NSD + :5249 direct probe handles discovery.
                Log.d(TAG, "Optional SSDP listener skipped: ${t.message}")
            }
        }.apply {
            name = "OpenListTV-SSDP"
            isDaemon = true
            start()
        }
    }

    private fun extractSoapAction(headers: Map<String, String>, body: String): String {
        val headerAction = headers["soapaction"]?.trim('"', ' ')?.substringAfterLast('#')
        if (!headerAction.isNullOrEmpty()) return headerAction
        val match = Regex("""<(?:[a-zA-Z0-9_]+:)?([A-Za-z0-9_]+)\s+xmlns:[^>]*service:(?:AVTransport|RenderingControl):1""").find(body)
        return match?.groupValues?.getOrNull(1) ?: ""
    }

    private fun soapEnvelope(serviceType: String, action: String, innerXml: String): String {
        return """<?xml version="1.0" encoding="utf-8"?><s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body><u:${action}Response xmlns:u="$serviceType">$innerXml</u:${action}Response></s:Body></s:Envelope>"""
    }

    private fun extractXmlTag(xml: String, tag: String): String? {
        val regex = Regex("""<(?:[a-zA-Z0-9_]+:)?$tag[^>]*>(.*?)</(?:[a-zA-Z0-9_]+:)?$tag>""", RegexOption.DOT_MATCHES_ALL)
        return regex.find(xml)?.groupValues?.getOrNull(1)
    }

    private fun escapeXml(text: String): String {
        return text
            .replace("&", "&amp;")
            .replace("<", "&lt;")
            .replace(">", "&gt;")
            .replace("\"", "&quot;")
            .replace("'", "&apos;")
    }

    private fun unescapeXml(text: String): String {
        return text
            .replace("&apos;", "'")
            .replace("&quot;", "\"")
            .replace("&gt;", ">")
            .replace("&lt;", "<")
            .replace("&amp;", "&")
    }

    private fun findLanIpAddress(): String {
        try {
            val interfaces = Collections.list(NetworkInterface.getNetworkInterfaces())
            for (iface in interfaces) {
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
