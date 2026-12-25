package com.ihatetheworld.openlist

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.nio.charset.Charset
import java.security.MessageDigest
import java.text.Normalizer

data class OpenListEntry(
    val name: String,
    val size: Long,
    val isDir: Boolean
)

data class OpenListFileDetails(
    val name: String,
    val size: Long,
    val sign: String?,
    val rawUrl: String?,
    val related: List<OpenListEntry>
)

data class PreparedPlayback(
    val videoPath: String,
    val title: String,
    val videoUrl: String,
    val subtitlePath: String?,
    val fileSize: Long
)

class OpenListClient(private val token: String) {
    companion object {
        suspend fun connect(password: String?): OpenListClient = withContext(Dispatchers.IO) {
            require(!password.isNullOrBlank()) { "未找到本地 OpenList 管理员密码" }
            val resp = postJson("auth/login", JSONObject().apply {
                put("username", "admin")
                put("password", password)
            }, null)
            val data = resp.optJSONObject("data") ?: error("OpenList 登录返回异常")
            OpenListClient(data.getString("token"))
        }

        fun postJson(route: String, body: JSONObject, token: String?): JSONObject {
            val conn = (URL("${OpenListConstants.ORIGIN}/api/$route").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 20000
                readTimeout = 25000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                if (!token.isNullOrEmpty()) setRequestProperty("Authorization", token)
            }
            try {
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
                val code = conn.responseCode
                val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: ""
                if (code != 200) error("本地 OpenList 接口请求失败 ($code)")
                val json = JSONObject(text)
                if (json.optInt("code") != 200) {
                    error(json.optString("message").ifBlank { "OpenList 请求失败" })
                }
                return json
            } finally {
                conn.disconnect()
            }
        }

        fun getJson(routeWithQuery: String, token: String?): JSONObject {
            val conn = (URL("${OpenListConstants.ORIGIN}/api/$routeWithQuery").openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 15000
                readTimeout = 20000
                if (!token.isNullOrEmpty()) setRequestProperty("Authorization", token)
            }
            try {
                val code = conn.responseCode
                val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                    ?.bufferedReader()?.use { it.readText() } ?: ""
                if (code != 200) error("本地 OpenList 接口请求失败 ($code)")
                val json = JSONObject(text)
                if (json.optInt("code") != 200) {
                    error(json.optString("message").ifBlank { "OpenList 请求失败" })
                }
                return json
            } finally {
                conn.disconnect()
            }
        }

        fun normalizeAssSubtitle(raw: ByteArray, fallbackFont: String): ByteArray {
            val text = decodeSubtitleText(raw) ?: return raw
            var inStyles = false
            var fontColIndex = 1
            val lines = text.split("\r\n", "\n", "\r")
            val out = ArrayList<String>(lines.size)
            val fnRegex = Regex("""\\fn[^\\}]+""")

            for (line in lines) {
                val trimmed = line.trim()
                if (trimmed.startsWith("[") && trimmed.endsWith("]")) {
                    val lower = trimmed.lowercase()
                    inStyles = (lower == "[v4+ styles]" || lower == "[v4 styles]")
                    out.add(line)
                    continue
                }
                if (inStyles && trimmed.lowercase().startsWith("format:")) {
                    val cols = trimmed.substringAfter(":").split(",").map { it.trim().lowercase() }
                    val idx = cols.indexOf("fontname")
                    if (idx >= 0) fontColIndex = idx
                    out.add(line)
                    continue
                }
                if (inStyles && trimmed.lowercase().startsWith("style:")) {
                    val colonIdx = line.indexOf(':')
                    if (colonIdx >= 0) {
                        val prefix = line.substring(0, colonIdx + 1)
                        val rest = line.substring(colonIdx + 1).trimStart()
                        val parts = rest.split(",").toMutableList()
                        if (fontColIndex in parts.indices) {
                            parts[fontColIndex] = fallbackFont
                            out.add("$prefix ${parts.joinToString(",")}")
                            continue
                        }
                    }
                }
                if (line.contains("\\fn")) {
                    out.add(fnRegex.replace(line, "\\\\fn$fallbackFont"))
                    continue
                }
                out.add(line)
            }
            return out.joinToString("\n").toByteArray(Charsets.UTF_8)
        }

        private fun decodeSubtitleText(raw: ByteArray): String? {
            if (raw.size >= 3 && raw[0] == 0xEF.toByte() && raw[1] == 0xBB.toByte() && raw[2] == 0xBF.toByte()) {
                return String(raw, 3, raw.size - 3, Charsets.UTF_8)
            }
            if (raw.size >= 2 && ((raw[0] == 0xFF.toByte() && raw[1] == 0xFE.toByte()) || (raw[0] == 0xFE.toByte() && raw[1] == 0xFF.toByte()))) {
                return String(raw, Charsets.UTF_16)
            }
            val utf8 = String(raw, Charsets.UTF_8)
            if (!utf8.contains('\uFFFD')) return utf8
            return runCatching { String(raw, Charset.forName("GB18030")) }.getOrNull() ?: utf8
        }
    }

    fun getFile(path: String): OpenListFileDetails {
        val data = postJson("fs/get", JSONObject().put("path", path), token).getJSONObject("data")
        return OpenListFileDetails(
            name = data.getString("name"),
            size = data.optLong("size", 0L),
            sign = data.optString("sign").takeIf { it.isNotEmpty() },
            rawUrl = data.optString("raw_url").takeIf { it.isNotEmpty() },
            related = parseEntries(data.optJSONArray("related"))
        )
    }

    fun is115Playback(path: String, rawUrl: String?): Boolean {
        val p = path.trim().lowercase()
        if (p.startsWith("/115") || p.contains("/115-")) return true
        val u = rawUrl?.lowercase().orEmpty()
        return u.contains("115cdn.net") || u.contains("115.com")
    }

    fun originalUrl(path: String, details: OpenListFileDetails): String {
        val is115 = is115Playback(path, details.rawUrl)
        val raw = details.rawUrl
        if (!raw.isNullOrEmpty()) {
            if (OpenListConstants.isLocal(raw) && (raw.contains("/p/") || (!is115 && raw.contains("/d/")))) {
                return raw
            }
            if (raw.startsWith("http://127.0.0.1") && (raw.contains("/p/") || !is115)) {
                return raw
            }
        }
        val encodedPath = path.split('/').joinToString("/") { seg ->
            if (seg.isEmpty()) "" else URLEncoder.encode(seg, "UTF-8").replace("+", "%20")
        }
        val route = if (is115) "/p" else "/d"
        val base = "${OpenListConstants.ORIGIN}$route$encodedPath"
        return if (!details.sign.isNullOrEmpty()) "$base?sign=${URLEncoder.encode(details.sign, "UTF-8")}" else base
    }

    fun downloadSubtitle(context: Context, video: OpenListFileDetails, videoPath: String): String? {
        val slash = videoPath.lastIndexOf('/')
        val dir = if (slash <= 0) "/" else videoPath.substring(0, slash)
        val stemBase = Normalizer.normalize(video.name.substringBeforeLast('.'), Normalizer.Form.NFC).lowercase()
        val priority = listOf("ass", "ssa", "srt", "vtt")

        fun match(entries: List<OpenListEntry>, onlyVideo: Boolean): OpenListEntry? {
            for (ext in priority) {
                val subs = entries.filter { !it.isDir && it.name.substringAfterLast('.', "").lowercase() == ext }
                if (subs.isEmpty()) continue
                fun stem(e: OpenListEntry) = Normalizer.normalize(e.name.substringBeforeLast('.'), Normalizer.Form.NFC).lowercase()
                subs.firstOrNull { stem(it) == stemBase }?.let { return it }
                val variants = subs.filter { stem(it).startsWith("$stemBase.") }
                if (variants.size == 1) return variants[0]
                if (onlyVideo && subs.size == 1) return subs[0]
            }
            return null
        }

        var choice = match(video.related, onlyVideo = false)
        if (choice == null) {
            val siblings = mutableListOf<OpenListEntry>()
            var page = 1
            val perPage = 100
            while (true) {
                val listing = postJson("fs/list", JSONObject().apply {
                    put("path", dir)
                    put("page", page)
                    put("per_page", perPage)
                }, token).getJSONObject("data")
                siblings += parseEntries(listing.optJSONArray("content"))
                if (page * perPage >= listing.optInt("total", 0)) break
                page++
            }
            val videos = siblings.filter { !it.isDir && OpenListConstants.isVideo(it.name) }
            choice = match(siblings, onlyVideo = videos.size == 1)
        }
        if (choice == null) return null

        val subPath = (if (dir == "/") "" else dir) + "/" + choice.name
        val subDetail = getFile(subPath)
        val subUrl = originalUrl(subPath, subDetail)
        val conn = (URL(subUrl).openConnection() as HttpURLConnection).apply {
            connectTimeout = 20000
            readTimeout = 30000
        }
        val bytes = try {
            if (conn.responseCode !in 200..299) return null
            conn.inputStream.use { it.readBytes() }
        } finally {
            conn.disconnect()
        }
        if (bytes.isEmpty() || (subDetail.size > 0 && bytes.size.toLong() != subDetail.size)) {
            return null
        }

        val keyHash = MessageDigest.getInstance("SHA-256")
            .digest(subPath.toByteArray(Charsets.UTF_8))
            .take(12)
            .joinToString("") { "%02x".format(it) }
        val folder = File(context.cacheDir, "OpenListSubtitles/$keyHash").apply { mkdirs() }
        val safeName = choice.name.replace(":", "：")
        val dest = File(folder, safeName)
        val ext = safeName.substringAfterLast('.', "").lowercase()
        val finalBytes = if (ext == "ass" || ext == "ssa") {
            normalizeAssSubtitle(bytes, "STHeiti")
        } else {
            bytes
        }
        dest.writeBytes(finalBytes)
        return dest.absolutePath
    }

    private fun parseEntries(arr: JSONArray?): List<OpenListEntry> {
        if (arr == null) return emptyList()
        val list = ArrayList<OpenListEntry>(arr.length())
        for (i in 0 until arr.length()) {
            val o = arr.getJSONObject(i)
            list.add(OpenListEntry(o.getString("name"), o.optLong("size", 0L), o.optBoolean("is_dir", false)))
        }
        return list
    }
}
