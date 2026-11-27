package com.ihatetheworld.openlist

import android.content.Context
import android.content.Intent
import android.os.Build
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

object OpenListConstants {
    const val ORIGIN = "http://127.0.0.1:5244"
    const val PLAYBACK_SCHEME = "openlist-local"
    val PLAYABLE_EXTENSIONS = setOf(
        "mkv", "mp4", "avi", "mov", "rmvb", "webm", "flv", "m3u8", "m4v", "ts", "m2ts", "mpg", "mpeg", "wmv", "iso"
    )

    fun isLocal(url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        return url.startsWith("$ORIGIN/") || url == ORIGIN
    }

    fun isVideo(path: String?): Boolean {
        if (path.isNullOrBlank()) return false
        val clean = path.substringBefore('?').substringBefore('#')
        val dot = clean.lastIndexOf('.')
        if (dot < 0 || dot == clean.length - 1) return false
        return PLAYABLE_EXTENSIONS.contains(clean.substring(dot + 1).lowercase())
    }
}

class OpenListServerManager private constructor(private val appContext: Context) {
    private val _isReady = MutableStateFlow(false)
    val isReady: StateFlow<Boolean> = _isReady

    private val _statusMessage = MutableStateFlow("正在启动本地 OpenList 服务…")
    val statusMessage: StateFlow<String> = _statusMessage

    private val _startupError = MutableStateFlow<String?>(null)
    val startupError: StateFlow<String?> = _startupError

    private val startMutex = Mutex()

    val rootDir: File get() = File(appContext.filesDir, "openlist")
    val dataDir: File get() = File(rootDir, "data")
    val fontsDir: File get() = File(appContext.filesDir, "fonts")

    fun adminPassword(): String? {
        val localFile = File(rootDir, ".admin_password")
        if (localFile.exists()) {
            val txt = localFile.readText().trim()
            if (txt.isNotEmpty()) return txt
        }
        return runCatching {
            appContext.assets.open("seed/admin_password.txt").bufferedReader().use { it.readText().trim() }
        }.getOrNull()?.takeIf { it.isNotEmpty() }
    }

    suspend fun ensureRunning() = withContext(Dispatchers.IO) {
        if (ping()) {
            _isReady.value = true
            _startupError.value = null
            return@withContext
        }
        startMutex.withLock {
            if (ping()) {
                _isReady.value = true
                _startupError.value = null
                return@withLock
            }
            try {
                _startupError.value = null
                _statusMessage.value = "正在准备字体与预置数据…"
                prepareFonts()
                prepareSeedDataIfNeeded()
                rewriteConfigPaths()

                _statusMessage.value = "正在启动内嵌 OpenList 服务…"
                startKeepAliveService()
                val rc = OpenListNative.nativeStart(dataDir.absolutePath)
                if (rc != 0) {
                    throw IllegalStateException("OpenList 内核启动失败（错误码 $rc）")
                }

                repeat(80) {
                    if (ping()) {
                        _isReady.value = true
                        _statusMessage.value = "OpenList 已就绪"
                        return@withLock
                    }
                    delay(150)
                }
                throw IllegalStateException("本地 OpenList 服务在 127.0.0.1:5244 启动超时")
            } catch (e: Throwable) {
                _startupError.value = e.message ?: "启动失败"
                throw e
            }
        }
    }

    fun ping(): Boolean {
        return runCatching {
            val conn = (URL("${OpenListConstants.ORIGIN}/ping").openConnection() as HttpURLConnection).apply {
                connectTimeout = 1000
                readTimeout = 1000
                useCaches = false
            }
            try {
                if (conn.responseCode != 200) return@runCatching false
                conn.inputStream.bufferedReader().use { it.readText() == "pong" }
            } finally {
                conn.disconnect()
            }
        }.getOrDefault(false)
    }

    private fun startKeepAliveService() {
        val intent = Intent(appContext, OpenListKeepAliveService::class.java)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                appContext.startForegroundService(intent)
            } else {
                appContext.startService(intent)
            }
        }
    }

    private fun prepareFonts() {
        if (!fontsDir.exists()) fontsDir.mkdirs()
        val fontDest = File(fontsDir, "STHEITI.ttf")
        if (!fontDest.exists() || fontDest.length() == 0L) {
            appContext.assets.open("fonts/STHEITI.ttf").use { input ->
                fontDest.outputStream().use { output -> input.copyTo(output) }
            }
        }
    }

    private fun prepareSeedDataIfNeeded() {
        if (!dataDir.exists()) dataDir.mkdirs()
        File(dataDir, "temp").mkdirs()
        File(dataDir, "bleve").mkdirs()
        File(dataDir, "log").mkdirs()

        val dbDest = File(dataDir, "data.db")
        if (!dbDest.exists()) {
            appContext.assets.open("seed/data.db").use { input ->
                dbDest.outputStream().use { output -> input.copyTo(output) }
            }
        }
        val cfgDest = File(dataDir, "config.json")
        if (!cfgDest.exists()) {
            appContext.assets.open("seed/config.json").use { input ->
                cfgDest.outputStream().use { output -> input.copyTo(output) }
            }
        }
        val pwDest = File(rootDir, ".admin_password")
        if (!pwDest.exists()) {
            appContext.assets.open("seed/admin_password.txt").use { input ->
                pwDest.outputStream().use { output -> input.copyTo(output) }
            }
        }
    }

    private fun rewriteConfigPaths() {
        val cfgFile = File(dataDir, "config.json")
        if (!cfgFile.exists()) return
        val json = JSONObject(cfgFile.readText())
        json.put("site_url", OpenListConstants.ORIGIN)
        json.put("temp_dir", File(dataDir, "temp").absolutePath)
        json.put("bleve_dir", File(dataDir, "bleve").absolutePath)
        json.put("auto_memory_limit", 32)
        json.put("max_concurrency", 64)

        val db = json.optJSONObject("database") ?: JSONObject()
        db.put("type", "sqlite3")
        db.put("db_file", File(dataDir, "data.db").absolutePath)
        json.put("database", db)

        val scheme = json.optJSONObject("scheme") ?: JSONObject()
        scheme.put("address", "127.0.0.1")
        scheme.put("http_port", 5244)
        scheme.put("https_port", -1)
        json.put("scheme", scheme)

        val log = json.optJSONObject("log") ?: JSONObject()
        log.put("enable", false)
        log.put("name", File(dataDir, "log/log.log").absolutePath)
        json.put("log", log)

        cfgFile.writeText(json.toString(2))
    }

    companion object {
        @Volatile
        private var instance: OpenListServerManager? = null

        fun get(context: Context): OpenListServerManager {
            return instance ?: synchronized(this) {
                instance ?: OpenListServerManager(context.applicationContext).also { instance = it }
            }
        }
    }
}
