package com.ihatetheworld.openlist

import android.graphics.Bitmap
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URL
import java.net.URLEncoder

enum class OneOneFiveLoginSource(val key: String, val label: String) {
    TV("tv", "电视端 (TV·推荐)"),
    ALIPAY_MINI("alipaymini", "支付宝小程序"),
    WECHAT_MINI("wechatmini", "微信小程序"),
    LINUX("linux", "Linux 端"),
    WEB("web", "网页端")
}

data class OneOneFiveToken(
    val uid: String,
    val time: String,
    val sign: String,
    val qrcode: String
)

data class OneOneFiveAuthResult(
    val cookie: String,
    val nickname: String?
)

object OneOneFiveQrLoginClient {
    private const val UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"

    private fun isStateOk(json: JSONObject): Boolean {
        val raw = json.opt("state") ?: return false
        return when (raw) {
            is Boolean -> raw
            is Number -> raw.toInt() == 1
            else -> raw.toString() == "1" || raw.toString().equals("true", ignoreCase = true)
        }
    }

    suspend fun fetchToken(): OneOneFiveToken = withContext(Dispatchers.IO) {
        val conn = (URL("https://qrcodeapi.115.com/api/1.0/web/1.0/token").openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15_000
            readTimeout = 15_000
            setRequestProperty("User-Agent", UA)
        }
        try {
            val text = conn.inputStream.bufferedReader().use { it.readText() }
            val json = JSONObject(text)
            if (!isStateOk(json)) {
                throw IllegalStateException(json.optString("message", "获取 115 登录二维码失败"))
            }
            val data = json.getJSONObject("data")
            val uid = data.getString("uid")
            val time = data.opt("time")?.toString().orEmpty()
            val sign = data.getString("sign")
            val qrcode = data.getString("qrcode")
            if (uid.isBlank() || time.isBlank() || sign.isBlank() || qrcode.isBlank()) {
                throw IllegalStateException("115 二维码返回字段不完整")
            }
            OneOneFiveToken(uid, time, sign, qrcode)
        } finally {
            conn.disconnect()
        }
    }

    suspend fun waitForConfirmation(
        token: OneOneFiveToken,
        onScanned: () -> Unit
    ): Boolean = withContext(Dispatchers.IO) {
        val statusUrl = buildString {
            append("https://qrcodeapi.115.com/get/status/?uid=")
            append(URLEncoder.encode(token.uid, "UTF-8"))
            append("&time=")
            append(URLEncoder.encode(token.time, "UTF-8"))
            append("&sign=")
            append(URLEncoder.encode(token.sign, "UTF-8"))
        }
        val deadline = System.currentTimeMillis() + 5 * 60_000L
        while (currentCoroutineContext().isActive && System.currentTimeMillis() < deadline) {
            val conn = (URL(statusUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15_000
                readTimeout = 35_000
                setRequestProperty("User-Agent", UA)
                setRequestProperty("Referer", "https://115.com/")
            }
            try {
                val text = conn.inputStream.bufferedReader().use { it.readText() }
                val json = JSONObject(text)
                val code = json.optInt("code", 0)
                if (!isStateOk(json) || code == 40199002) {
                    return@withContext false
                }
                val data = json.optJSONObject("data")
                val hasStatus = data != null && data.has("status") && !data.isNull("status")
                val status = data?.optInt("status", 0) ?: 0
                when {
                    !hasStatus || status == 0 -> delay(500)
                    status == 1 -> {
                        withContext(Dispatchers.Main) { onScanned() }
                        delay(800)
                    }
                    status == 2 -> return@withContext true
                    status == -1 || status == -2 -> return@withContext false
                    else -> delay(1000)
                }
            } catch (_: SocketTimeoutException) {
                // Long-polling naturally times out when awaiting scan; keep polling.
                continue
            } finally {
                conn.disconnect()
            }
        }
        false
    }

    suspend fun exchangeCookie(uid: String, source: OneOneFiveLoginSource): OneOneFiveAuthResult =
        withContext(Dispatchers.IO) {
            val endpoint = "https://passportapi.115.com/app/1.0/${source.key}/1.0/login/qrcode"
            val bodyBytes = "account=${URLEncoder.encode(uid, "UTF-8")}".toByteArray(Charsets.UTF_8)
            val conn = (URL(endpoint).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                doOutput = true
                connectTimeout = 15_000
                readTimeout = 20_000
                setRequestProperty("User-Agent", UA)
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                setRequestProperty("Origin", "https://115.com")
                setRequestProperty("Referer", "https://115.com/")
            }
            try {
                conn.outputStream.use { it.write(bodyBytes) }
                val text = conn.inputStream.bufferedReader().use { it.readText() }
                val json = JSONObject(text)
                if (!isStateOk(json)) {
                    throw IllegalStateException(json.optString("message", "115 登录票据兑换失败"))
                }
                val data = json.optJSONObject("data")
                val nick = data?.optString("user_name")?.takeIf { it.isNotBlank() }
                val cookieMap = linkedMapOf<String, String>()
                val cookieObj = data?.optJSONObject("cookie")
                if (cookieObj != null) {
                    val keys = cookieObj.keys()
                    while (keys.hasNext()) {
                        val k = keys.next()
                        val v = cookieObj.opt(k)?.toString()?.trim().orEmpty()
                        if (k.isNotBlank() && v.isNotBlank()) cookieMap[k] = v
                    }
                }
                if (cookieMap.isEmpty()) {
                    conn.headerFields["Set-Cookie"]?.forEach { header ->
                        val pair = header.substringBefore(';').trim()
                        val eq = pair.indexOf('=')
                        if (eq > 0) {
                            val k = pair.substring(0, eq).trim()
                            val v = pair.substring(eq + 1).trim()
                            if (k.isNotBlank() && v.isNotBlank()) cookieMap[k] = v
                        }
                    }
                }
                val upperKeys = cookieMap.keys.map { it.uppercase() }.toSet()
                if (!upperKeys.contains("UID") || !upperKeys.contains("CID") || !upperKeys.contains("SEID")) {
                    throw IllegalStateException("未获取到完整的 115 Cookie（缺少 UID/CID/SEID），请刷新重试")
                }

                val priority = listOf("UID", "CID", "SEID", "KID")
                val parts = mutableListOf<String>()
                val emitted = mutableSetOf<String>()
                for (pk in priority) {
                    val entry = cookieMap.entries.firstOrNull { it.key.equals(pk, ignoreCase = true) }
                    if (entry != null) {
                        parts += "$pk=${entry.value}"
                        emitted += entry.key
                    }
                }
                cookieMap.entries
                    .filter { it.key !in emitted }
                    .sortedBy { it.key }
                    .forEach { parts += "${it.key}=${it.value}" }
                OneOneFiveAuthResult(parts.joinToString("; "), nick)
            } finally {
                conn.disconnect()
            }
        }

    fun generateQrBitmap(content: String, sizePx: Int = 512): ImageBitmap {
        val hints = mapOf(EncodeHintType.MARGIN to 1)
        val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, hints)
        val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val pixels = IntArray(sizePx * sizePx)
        for (y in 0 until sizePx) {
            val offset = y * sizePx
            for (x in 0 until sizePx) {
                pixels[offset + x] =
                    if (matrix.get(x, y)) android.graphics.Color.BLACK else android.graphics.Color.WHITE
            }
        }
        bmp.setPixels(pixels, 0, sizePx, 0, 0, sizePx, sizePx)
        return bmp.asImageBitmap()
    }
}

private enum class OneOneFiveQrPhase {
    LOADING, WAITING_SCAN, SCANNED, EXCHANGING, SUCCEEDED, EXPIRED, FAILED
}

@Composable
fun OneOneFiveQrLoginPanel(
    source: OneOneFiveLoginSource,
    onSourceChange: (OneOneFiveLoginSource) -> Unit,
    modifier: Modifier = Modifier,
    onCookieCaptured: suspend (cookie: String, nickname: String?) -> Unit
) {
    var reloadNonce by remember { mutableIntStateOf(0) }
    var phase by remember { mutableStateOf(OneOneFiveQrPhase.LOADING) }
    var qrBitmap by remember { mutableStateOf<ImageBitmap?>(null) }
    var statusText by remember { mutableStateOf("正在获取 115 登录二维码…") }

    LaunchedEffect(reloadNonce, source) {
        phase = OneOneFiveQrPhase.LOADING
        qrBitmap = null
        statusText = "正在获取 115 登录二维码…"
        runCatching {
            val token = OneOneFiveQrLoginClient.fetchToken()
            qrBitmap = withContext(Dispatchers.Default) {
                OneOneFiveQrLoginClient.generateQrBitmap(token.qrcode)
            }
            phase = OneOneFiveQrPhase.WAITING_SCAN
            statusText = "请使用 115 App 扫描下方二维码"

            val confirmed = OneOneFiveQrLoginClient.waitForConfirmation(token) {
                phase = OneOneFiveQrPhase.SCANNED
                statusText = "已扫码，请在 115 App 上点击确认登录"
            }
            if (!confirmed) {
                phase = OneOneFiveQrPhase.EXPIRED
                statusText = "二维码已过期，请点击刷新"
                return@runCatching
            }

            phase = OneOneFiveQrPhase.EXCHANGING
            statusText = "已确认扫码，正在自动获取凭证并保存…"
            val res = OneOneFiveQrLoginClient.exchangeCookie(token.uid, source)
            phase = OneOneFiveQrPhase.SUCCEEDED
            statusText = res.nickname?.let { "已授权账号「$it」，正在同步片源…" } ?: "授权成功，正在保存并同步…"
            onCookieCaptured(res.cookie, res.nickname)
        }.onFailure { err ->
            phase = OneOneFiveQrPhase.FAILED
            statusText = err.message ?: "115 扫码登录失败"
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp)
        ) {
            OneOneFiveLoginSource.entries.forEach { item ->
                FilterChip(
                    selected = source == item,
                    onClick = { onSourceChange(item) },
                    label = { Text(item.label, style = MaterialTheme.typography.labelSmall) }
                )
            }
        }

        Surface(
            shape = RoundedCornerShape(18.dp),
            color = Color.White,
            tonalElevation = 2.dp,
            shadowElevation = 4.dp,
            modifier = Modifier.size(204.dp)
        ) {
            Box(contentAlignment = Alignment.Center) {
                val bmp = qrBitmap
                if (bmp != null) {
                    Image(
                        bitmap = bmp,
                        contentDescription = "115 网盘登录二维码",
                        filterQuality = FilterQuality.None,
                        modifier = Modifier
                            .size(182.dp)
                            .let {
                                if (phase == OneOneFiveQrPhase.EXPIRED) it.background(Color.White.copy(alpha = 0.85f)) else it
                            }
                    )
                } else if (phase == OneOneFiveQrPhase.LOADING) {
                    CircularProgressIndicator(modifier = Modifier.size(32.dp))
                } else {
                    Icon(
                        Icons.Rounded.QrCode2,
                        contentDescription = null,
                        tint = Color.Gray,
                        modifier = Modifier.size(56.dp)
                    )
                }
            }
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center
        ) {
            when (phase) {
                OneOneFiveQrPhase.EXCHANGING -> {
                    CircularProgressIndicator(modifier = Modifier.size(14.dp), strokeWidth = 2.dp)
                    Spacer(Modifier.width(6.dp))
                }
                OneOneFiveQrPhase.SUCCEEDED -> {
                    Icon(
                        Icons.Rounded.CheckCircle,
                        contentDescription = null,
                        tint = Color(0xFF2E7D32),
                        modifier = Modifier.size(16.dp)
                    )
                    Spacer(Modifier.width(6.dp))
                }
                else -> Unit
            }
            Text(
                text = statusText,
                style = MaterialTheme.typography.bodySmall,
                color = when (phase) {
                    OneOneFiveQrPhase.FAILED -> MaterialTheme.colorScheme.error
                    OneOneFiveQrPhase.SUCCEEDED -> Color(0xFF2E7D32)
                    OneOneFiveQrPhase.SCANNED, OneOneFiveQrPhase.EXCHANGING -> MaterialTheme.colorScheme.primary
                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                },
                fontWeight = if (phase == OneOneFiveQrPhase.SUCCEEDED || phase == OneOneFiveQrPhase.SCANNED) FontWeight.SemiBold else FontWeight.Normal,
                textAlign = TextAlign.Center
            )
        }

        OutlinedButton(onClick = { reloadNonce++ }) {
            Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
            Spacer(Modifier.width(6.dp))
            Text("刷新二维码")
        }
    }
}
