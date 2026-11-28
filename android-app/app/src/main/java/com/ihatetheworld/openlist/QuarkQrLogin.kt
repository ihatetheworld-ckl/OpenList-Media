package com.ihatetheworld.openlist

import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.QrCode2
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.EncodeHintType
import com.google.zxing.qrcode.QRCodeWriter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.net.HttpCookie
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.util.UUID

data class QuarkLoginResult(
    val cookie: String,
    val nickname: String?
)

object QuarkQrLoginClient {
    private const val DESKTOP_UA =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    private sealed interface PollResult {
        data object Waiting : PollResult
        data object Expired : PollResult
        data class Ticket(val serviceTicket: String) : PollResult
    }

    suspend fun fetchQrTokenAndUrl(): Pair<String, String> = withContext(Dispatchers.IO) {
        val reqId = UUID.randomUUID().toString().lowercase()
        val url = "https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin?client_id=532&v=1.2&request_id=$reqId"
        val body = simpleGet(url, emptyMap(), null)
        val json = JSONObject(body.first)
        val status = json.optInt("status", -1)
        val token = json.optJSONObject("data")?.optJSONObject("members")?.optString("token").orEmpty()
        if (status != 2_000_000 || token.isEmpty()) {
            error(json.optString("message").ifBlank { "获取夸克登录二维码失败（$status）" })
        }
        val qrUrl = buildString {
            append("https://su.quark.cn/4_eMHBJ")
            append("?token=").append(URLEncoder.encode(token, "UTF-8"))
            append("&client_id=532&ssb=weblogin&uc_param_str=")
            append("&uc_biz_str=").append(URLEncoder.encode("S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0", "UTF-8"))
        }
        token to qrUrl
    }

    suspend fun exchangeTicketForCookies(serviceTicket: String): QuarkLoginResult = withContext(Dispatchers.IO) {
        val cookieMap = LinkedHashMap<String, String>()

        fun request(urlStr: String, referer: String): String {
            val (text, headers) = simpleGet(urlStr, cookieMap, referer)
            for ((k, vals) in headers) {
                if (k != null && k.equals("Set-Cookie", ignoreCase = true) && vals != null) {
                    for (rawCookie in vals) {
                        runCatching { HttpCookie.parse(rawCookie) }.getOrNull()?.forEach { hc ->
                            if (hc.name.isNotEmpty() && !hc.hasExpired()) {
                                cookieMap[hc.name] = hc.value
                            } else if (hc.name.isNotEmpty()) {
                                // Some Set-Cookie attributes parse without domain/maxAge; still keep if non-empty
                                cookieMap[hc.name] = hc.value
                            }
                        }
                    }
                }
            }
            return text
        }

        // 4a. Seed ctoken
        runCatching { request("https://pan.quark.cn/list", "https://pan.quark.cn/") }

        // 4b. Exchange ST at /account/info
        val stEncoded = URLEncoder.encode(serviceTicket, "UTF-8")
        val infoRaw = request("https://pan.quark.cn/account/info?st=$stEncoded&lw=scan", "https://pan.quark.cn/")
        var nickname: String? = null
        runCatching {
            val o = JSONObject(infoRaw)
            if (o.has("success") && !o.optBoolean("success", true)) {
                error(o.optString("msg").ifBlank { "夸克账号票据兑换失败" })
            }
            nickname = o.optJSONObject("data")?.optString("nickname")?.takeIf { it.isNotBlank() }
        }.onFailure {
            if (it is IllegalStateException) throw it
        }

        // 4c–4e. Touch drive-pc.quark.cn endpoints to obtain and refresh __puus
        runCatching {
            request("https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc&uc_param_str=", "https://pan.quark.cn/")
        }
        runCatching {
            request("https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home", "https://pan.quark.cn/")
        }
        runCatching {
            request(
                "https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid=0&_page=1&_size=1&_fetch_total=1&_fetch_sub_dirs=0&_sort=file_type:asc,updated_at:desc",
                "https://pan.quark.cn/"
            )
        }

        if (!cookieMap.containsKey("__pus") && !cookieMap.containsKey("__puus")) {
            error("已确认扫码，但未捕获到夸克 Cookie（__pus/__puus），请刷新二维码重试")
        }
        val cookieString = cookieMap.entries.sortedBy { it.key }.joinToString("; ") { "${it.key}=${it.value}" }
        QuarkLoginResult(cookie = cookieString, nickname = nickname)
    }

    suspend fun waitForTicket(token: String): String? = withContext(Dispatchers.IO) {
        while (isActive) {
            delay(2_000)
            val reqId = UUID.randomUUID().toString().lowercase()
            val tokEnc = URLEncoder.encode(token, "UTF-8")
            val url = "https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken?client_id=532&v=1.2&token=$tokEnc&request_id=$reqId"
            val (text, _) = simpleGet(url, emptyMap(), "https://pan.quark.cn/")
            val o = JSONObject(text)
            val status = o.optInt("status", -1)
            if (status == 2_000_000) {
                val st = o.optJSONObject("data")?.optJSONObject("members")?.optString("service_ticket").orEmpty()
                if (st.isNotEmpty()) return@withContext st
            } else if (status == 50_004_002) {
                return@withContext null
            } else if (status != 50_004_001) {
                error(o.optString("message").ifBlank { "扫码轮询异常（$status）" })
            }
        }
        null
    }

    private fun simpleGet(
        urlStr: String,
        cookies: Map<String, String>,
        referer: String?
    ): Pair<String, Map<String?, List<String>>> {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "GET"
            connectTimeout = 15000
            readTimeout = 20000
            instanceFollowRedirects = true
            setRequestProperty("User-Agent", DESKTOP_UA)
            if (referer != null) {
                setRequestProperty("Referer", referer)
                setRequestProperty("Origin", "https://pan.quark.cn")
            }
            if (cookies.isNotEmpty()) {
                setRequestProperty("Cookie", cookies.entries.joinToString("; ") { "${it.key}=${it.value}" })
            }
        }
        return try {
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
            val headers = conn.headerFields ?: emptyMap()
            text to headers
        } finally {
            conn.disconnect()
        }
    }

    fun generateQrBitmap(content: String, sizePx: Int = 520): ImageBitmap {
        val hints = mapOf(
            EncodeHintType.MARGIN to 1,
            EncodeHintType.CHARACTER_SET to "UTF-8"
        )
        val matrix = QRCodeWriter().encode(content, BarcodeFormat.QR_CODE, sizePx, sizePx, hints)
        val bmp = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
        val pixels = IntArray(sizePx * sizePx)
        for (y in 0 until sizePx) {
            val offset = y * sizePx
            for (x in 0 until sizePx) {
                pixels[offset + x] = if (matrix.get(x, y)) android.graphics.Color.BLACK else android.graphics.Color.WHITE
            }
        }
        bmp.setPixels(pixels, 0, sizePx, 0, 0, sizePx, sizePx)
        return bmp.asImageBitmap()
    }
}

private enum class QrUiPhase {
    LOADING,
    WAITING_SCAN,
    EXCHANGING,
    SUCCEEDED,
    EXPIRED,
    FAILED
}

@Composable
fun QuarkQrLoginPanel(
    modifier: Modifier = Modifier,
    onCookieCaptured: suspend (cookie: String, nickname: String?) -> Unit
) {
    val context = LocalContext.current
    var reloadNonce by remember { mutableIntStateOf(0) }
    var phase by remember { mutableStateOf(QrUiPhase.LOADING) }
    var qrUrl by remember { mutableStateOf<String?>(null) }
    var qrBitmap by remember { mutableStateOf<ImageBitmap?>(null) }
    var statusText by remember { mutableStateOf("正在获取夸克官方登录二维码…") }
    var nicknameText by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(reloadNonce) {
        phase = QrUiPhase.LOADING
        qrBitmap = null
        qrUrl = null
        statusText = "正在获取夸克官方登录二维码…"
        runCatching {
            val (token, url) = QuarkQrLoginClient.fetchQrTokenAndUrl()
            qrUrl = url
            qrBitmap = withContext(Dispatchers.Default) { QuarkQrLoginClient.generateQrBitmap(url) }
            phase = QrUiPhase.WAITING_SCAN
            statusText = "请使用手机夸克 App 扫描下方二维码"

            val ticket = QuarkQrLoginClient.waitForTicket(token)
            if (ticket == null) {
                phase = QrUiPhase.EXPIRED
                statusText = "二维码已过期，请点击刷新"
                return@runCatching
            }

            phase = QrUiPhase.EXCHANGING
            statusText = "已扫码，正在自动提取登录态并保存…"
            val res = QuarkQrLoginClient.exchangeTicketForCookies(ticket)
            nicknameText = res.nickname
            phase = QrUiPhase.SUCCEEDED
            statusText = res.nickname?.let { "已授权账号「$it」，正在同步片源…" } ?: "授权成功，正在保存并同步…"
            onCookieCaptured(res.cookie, res.nickname)
        }.onFailure { err ->
            phase = QrUiPhase.FAILED
            statusText = err.message ?: "夸克扫码流程失败"
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp)
    ) {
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
                        contentDescription = "夸克网盘登录二维码",
                        filterQuality = FilterQuality.None,
                        modifier = Modifier
                            .size(182.dp)
                            .let { if (phase == QrUiPhase.EXPIRED) it.background(Color.White.copy(alpha = 0.85f)) else it }
                    )
                } else if (phase == QrUiPhase.LOADING) {
                    CircularProgressIndicator(modifier = Modifier.size(32.dp))
                } else {
                    Icon(
                        Icons.Rounded.QrCode2,
                        contentDescription = null,
                        tint = Color.Gray,
                        modifier = Modifier.size(56.dp)
                    )
                }

                if (phase == QrUiPhase.EXPIRED) {
                    Button(onClick = { reloadNonce++ }) {
                        Text("点击刷新")
                    }
                }
            }
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center
        ) {
            if (phase == QrUiPhase.EXCHANGING) {
                CircularProgressIndicator(modifier = Modifier.size(16.dp), strokeWidth = 2.dp)
                Spacer(Modifier.width(8.dp))
            } else if (phase == QrUiPhase.SUCCEEDED) {
                Icon(
                    Icons.Rounded.CheckCircle,
                    contentDescription = null,
                    tint = Color(0xFF2E7D32),
                    modifier = Modifier.size(18.dp)
                )
                Spacer(Modifier.width(6.dp))
            }
            Text(
                text = statusText,
                style = MaterialTheme.typography.bodySmall,
                fontWeight = if (phase == QrUiPhase.SUCCEEDED) FontWeight.SemiBold else FontWeight.Normal,
                color = when (phase) {
                    QrUiPhase.SUCCEEDED -> Color(0xFF2E7D32)
                    QrUiPhase.FAILED -> MaterialTheme.colorScheme.error
                    QrUiPhase.EXPIRED -> Color(0xFFE65100)
                    else -> MaterialTheme.colorScheme.onSurfaceVariant
                },
                textAlign = TextAlign.Center
            )
        }

        Row(
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            OutlinedButton(
                onClick = { reloadNonce++ },
                modifier = Modifier.weight(1f)
            ) {
                Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(4.dp))
                Text("刷新二维码")
            }
            val currentUrl = qrUrl
            if (currentUrl != null) {
                OutlinedButton(
                    onClick = {
                        runCatching {
                            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(currentUrl)))
                        }
                    },
                    modifier = Modifier.weight(1f)
                ) {
                    Text("夸克 App 授权")
                }
            }
        }
    }
}
