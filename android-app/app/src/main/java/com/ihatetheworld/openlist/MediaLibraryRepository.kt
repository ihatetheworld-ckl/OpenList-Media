package com.ihatetheworld.openlist

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.ConcurrentHashMap

data class MediaEntry(
    val path: String,
    val name: String,
    val isDir: Boolean,
    val size: Long,
    val modified: String,
    val thumb: String?,
    val cleanTitle: String,
    val badges: List<String>,
    val isVideo: Boolean
)

data class MediaStorageItem(
    val id: Int,
    val mountPath: String,
    val driver: String,
    val remark: String,
    val status: String,
    val disabled: Boolean,
    val additionJson: String,
    val order: Int,
    val enableSign: Boolean
)

class MediaLibraryRepository private constructor(private val appContext: Context) {
    private val server = OpenListServerManager.get(appContext)
    private val syncManager = CloudSyncManager.get(appContext)
    private val dirCache = ConcurrentHashMap<String, List<MediaEntry>>()

    @Volatile
    private var cachedToken: String? = null

    private suspend fun ensureAdminToken(): String {
        cachedToken?.let { return it }
        server.ensureRunning()
        return withContext(Dispatchers.IO) {
            val password = server.adminPassword()
            require(!password.isNullOrBlank()) { "未找到本地 OpenList 管理员密码" }
            val resp = OpenListClient.postJson(
                "auth/login",
                JSONObject().apply {
                    put("username", "admin")
                    put("password", password)
                },
                null
            )
            val tok = resp.optJSONObject("data")?.optString("token").orEmpty()
            require(tok.isNotEmpty()) { "OpenList 管理员认证失败" }
            cachedToken = tok
            tok
        }
    }

    private suspend fun <T> withToken(block: (String) -> T): T {
        val tok = ensureAdminToken()
        return try {
            withContext(Dispatchers.IO) { block(tok) }
        } catch (e: Throwable) {
            cachedToken = null
            val refreshed = ensureAdminToken()
            withContext(Dispatchers.IO) { block(refreshed) }
        }
    }

    suspend fun listDirectory(path: String, refresh: Boolean = false): List<MediaEntry> {
        val norm = normalizePath(path)
        if (!refresh) {
            dirCache[norm]?.let { return it }
        }
        val items = withToken { tok ->
            val all = mutableListOf<MediaEntry>()
            var page = 1
            val perPage = 200
            while (true) {
                val resp = OpenListClient.postJson(
                    "fs/list",
                    JSONObject().apply {
                        put("path", norm)
                        put("page", page)
                        put("per_page", perPage)
                        put("refresh", refresh && page == 1)
                    },
                    tok
                )
                val data = resp.optJSONObject("data") ?: break
                val content = data.optJSONArray("content") ?: JSONArray()
                for (i in 0 until content.length()) {
                    val o = content.getJSONObject(i)
                    val name = o.optString("name")
                    if (name.isBlank()) continue
                    val isDir = o.optBoolean("is_dir", false)
                    val fullPath = if (norm == "/") "/$name" else "$norm/$name"
                    val thumbRaw = o.optString("thumb", "").trim()
                    val thumb = thumbRaw.takeIf { it.startsWith("http://") || it.startsWith("https://") }
                    all.add(
                        MediaEntry(
                            path = fullPath,
                            name = name,
                            isDir = isDir,
                            size = o.optLong("size", 0L),
                            modified = o.optString("modified", ""),
                            thumb = thumb,
                            cleanTitle = extractCleanTitle(name),
                            badges = extractBadges(name),
                            isVideo = !isDir && OpenListConstants.isVideo(name)
                        )
                    )
                }
                val total = data.optInt("total", all.size)
                if (page * perPage >= total || content.length() == 0) break
                page++
            }
            all.sortedWith(compareBy<MediaEntry> { !it.isDir }.thenBy { it.name.lowercase() })
        }
        dirCache[norm] = items
        return items
    }

    suspend fun resolveLibraryStartPath(refresh: Boolean = false): Pair<String, List<MediaEntry>> {
        var current = "/"
        var items = listDirectory(current, refresh = refresh)
        repeat(2) {
            val dirs = items.filter { it.isDir }
            val hasVideos = items.any { it.isVideo }
            if (!hasVideos && dirs.size == 1 && (current == "/" || dirs[0].name.contains("媒体") || dirs[0].name.contains("影视") || dirs[0].name.equals("media", ignoreCase = true))) {
                current = dirs[0].path
                items = listDirectory(current, refresh = refresh)
            } else {
                return current to items
            }
        }
        return current to items
    }

    suspend fun search(query: String, startPaths: List<String> = emptyList()): List<MediaEntry> {
        val q = query.trim().lowercase()
        if (q.isEmpty()) return emptyList()
        val results = mutableListOf<MediaEntry>()
        val queue = ArrayDeque<String>()
        val visited = HashSet<String>()
        if (startPaths.isEmpty()) {
            queue.addLast("/")
        } else {
            startPaths.map { normalizePath(it) }.distinct().forEach { queue.addLast(it) }
            if (!queue.contains("/")) queue.addLast("/")
        }
        var scannedDirs = 0

        while (queue.isNotEmpty() && scannedDirs < 100 && results.size < 80) {
            val dir = queue.removeFirst()
            if (!visited.add(dir)) continue
            scannedDirs++
            val items = runCatching { listDirectory(dir, refresh = false) }.getOrDefault(emptyList())
            for (item in items) {
                if (item.name.lowercase().contains(q) || item.cleanTitle.lowercase().contains(q)) {
                    results.add(item)
                    if (results.size >= 80) break
                }
                if (item.isDir && scannedDirs + queue.size < 100) {
                    queue.addLast(item.path)
                }
            }
        }
        return results
    }

    suspend fun preparePlayback(path: String): PreparedPlayback {
        server.ensureRunning()
        val client = OpenListClient.connect(server.adminPassword())
        return withContext(Dispatchers.IO) {
            val details = client.getFile(path)
            val url = client.originalUrl(path, details)
            val sub = runCatching { client.downloadSubtitle(appContext, details, path) }.getOrNull()
            PreparedPlayback(
                videoPath = path,
                title = details.name,
                videoUrl = url,
                subtitlePath = sub,
                fileSize = details.size
            )
        }
    }

    suspend fun listStorages(): List<MediaStorageItem> {
        return withToken { tok ->
            val resp = OpenListClient.getJson("admin/storage/list?page=1&per_page=100", tok)
            val content = resp.optJSONObject("data")?.optJSONArray("content") ?: JSONArray()
            val list = mutableListOf<MediaStorageItem>()
            for (i in 0 until content.length()) {
                val o = content.getJSONObject(i)
                list.add(
                    MediaStorageItem(
                        id = o.optInt("id"),
                        mountPath = o.optString("mount_path"),
                        driver = o.optString("driver"),
                        remark = o.optString("remark"),
                        status = o.optString("status"),
                        disabled = o.optBoolean("disabled", false),
                        additionJson = o.optString("addition", "{}"),
                        order = o.optInt("order", 0),
                        enableSign = o.optBoolean("enable_sign", false)
                    )
                )
            }
            list
        }
    }

    suspend fun add115Storage(
        mountPath: String,
        cookie: String,
        source: String = "tv",
        rootFolderId: String = "0",
        remark: String = ""
    ) {
        val cleanMount = normalizeMount(mountPath).ifBlank { "/115-Cloud" }
        val cleanSource = source.trim().lowercase().ifEmpty { "tv" }
        val addition = JSONObject().apply {
            put("cookie", cookie.trim().trimEnd(';').trim())
            put("qrcode_token", "")
            put("qrcode_source", cleanSource)
            put("page_size", 1000)
            put("limit_rate", 2)
            put("root_folder_id", rootFolderId.trim().ifEmpty { "0" })
        }.toString()
        withToken { tok ->
            OpenListClient.postJson(
                "admin/storage/create",
                JSONObject().apply {
                    put("mount_path", cleanMount)
                    put("driver", "115 Cloud")
                    put("order", 0)
                    put("cache_expiration", 30)
                    put("addition", addition)
                    put("remark", remark.trim())
                    put("web_proxy", true)
                    put("webdav_policy", "native_proxy")
                    put("enable_sign", false)
                    put("disabled", false)
                },
                tok
            )
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun update115Cookie(
        item: MediaStorageItem,
        newCookie: String,
        source: String? = null
    ) {
        val additionObj = runCatching { JSONObject(item.additionJson) }.getOrElse { JSONObject() }
        additionObj.put("cookie", newCookie.trim().trimEnd(';').trim())
        additionObj.put("qrcode_token", "")
        if (!source.isNullOrBlank()) {
            additionObj.put("qrcode_source", source.trim().lowercase())
        } else if (!additionObj.has("qrcode_source")) {
            additionObj.put("qrcode_source", "tv")
        }
        if (!additionObj.has("page_size")) additionObj.put("page_size", 1000)
        if (!additionObj.has("limit_rate")) additionObj.put("limit_rate", 2)
        if (!additionObj.has("root_folder_id")) additionObj.put("root_folder_id", "0")
        withToken { tok ->
            OpenListClient.postJson(
                "admin/storage/update",
                JSONObject().apply {
                    put("id", item.id)
                    put("mount_path", item.mountPath)
                    put("driver", item.driver)
                    put("order", item.order)
                    put("cache_expiration", 30)
                    put("addition", additionObj.toString())
                    put("remark", item.remark)
                    put("disabled", false)
                    put("web_proxy", true)
                    put("webdav_policy", "native_proxy")
                    put("enable_sign", item.enableSign)
                },
                tok
            )
            if (item.disabled) {
                runCatching { OpenListClient.postJson("admin/storage/enable?id=${item.id}", JSONObject(), tok) }
            }
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun addQuarkStorage(
        mountPath: String,
        cookie: String,
        rootFolderId: String,
        remark: String
    ) {
        val cleanMount = normalizeMount(mountPath)
        val addition = JSONObject().apply {
            put("cookie", cookie.trim())
            put("root_folder_id", rootFolderId.trim().ifEmpty { "0" })
            put("order_by", "file_name")
            put("order_direction", "asc")
            put("use_transcoding_address", false)
            put("only_list_video_file", false)
        }.toString()
        withToken { tok ->
            OpenListClient.postJson(
                "admin/storage/create",
                JSONObject().apply {
                    put("mount_path", cleanMount)
                    put("driver", "Quark")
                    put("order", 0)
                    put("cache_expiration", 30)
                    put("addition", addition)
                    put("remark", remark.trim())
                    put("webdav_policy", "302_redirect")
                    put("enable_sign", false)
                },
                tok
            )
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun addWebDavStorage(
        mountPath: String,
        address: String,
        username: String,
        password: String,
        remark: String
    ) {
        val cleanMount = normalizeMount(mountPath)
        val addition = JSONObject().apply {
            put("address", address.trim())
            put("username", username.trim())
            put("password", password)
            put("root_folder_path", "/")
        }.toString()
        withToken { tok ->
            OpenListClient.postJson(
                "admin/storage/create",
                JSONObject().apply {
                    put("mount_path", cleanMount)
                    put("driver", "WebDav")
                    put("order", 0)
                    put("cache_expiration", 30)
                    put("addition", addition)
                    put("remark", remark.trim())
                    put("webdav_policy", "302_redirect")
                    put("enable_sign", false)
                },
                tok
            )
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun updateQuarkCookie(item: MediaStorageItem, newCookie: String) {
        val additionObj = runCatching { JSONObject(item.additionJson) }.getOrElse { JSONObject() }
        additionObj.put("cookie", newCookie.trim())
        additionObj.put("use_transcoding_address", false)
        withToken { tok ->
            OpenListClient.postJson(
                "admin/storage/update",
                JSONObject().apply {
                    put("id", item.id)
                    put("mount_path", item.mountPath)
                    put("driver", item.driver)
                    put("order", item.order)
                    put("cache_expiration", 30)
                    put("addition", additionObj.toString())
                    put("remark", item.remark)
                    put("disabled", false)
                    put("enable_sign", item.enableSign)
                },
                tok
            )
            if (item.disabled) {
                runCatching { OpenListClient.postJson("admin/storage/enable?id=${item.id}", JSONObject(), tok) }
            }
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun deleteStorage(id: Int, mountPath: String) {
        withToken { tok ->
            OpenListClient.postJson("admin/storage/delete?id=$id", JSONObject(), tok)
        }
        syncManager.markMountDeleted(mountPath)
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    suspend fun toggleStorage(item: MediaStorageItem) {
        val route = if (item.disabled) "admin/storage/enable?id=${item.id}" else "admin/storage/disable?id=${item.id}"
        withToken { tok ->
            OpenListClient.postJson(route, JSONObject(), tok)
        }
        dirCache.clear()
        syncManager.syncIfSignedInAsync()
    }

    fun invalidateCache() {
        dirCache.clear()
    }

    companion object {
        @Volatile
        private var instance: MediaLibraryRepository? = null

        fun get(context: Context): MediaLibraryRepository {
            return instance ?: synchronized(this) {
                instance ?: MediaLibraryRepository(context.applicationContext).also { instance = it }
            }
        }

        fun normalizePath(raw: String): String {
            val t = raw.trim()
            if (t.isEmpty() || t == "/") return "/"
            val withSlash = if (t.startsWith("/")) t else "/$t"
            return withSlash.trimEnd('/').ifEmpty { "/" }
        }

        private fun normalizeMount(raw: String): String {
            val t = raw.trim().trim('/')
            return if (t.isEmpty()) "/Media" else "/$t"
        }

        fun extractCleanTitle(filename: String): String {
            val base = filename.substringBeforeLast('.')
            return base
                .replace(Regex("[._]+"), " ")
                .replace(Regex("\\s+"), " ")
                .trim()
                .ifEmpty { filename }
        }

        fun extractBadges(filename: String): List<String> {
            val lower = filename.lowercase()
            val out = mutableListOf<String>()
            if (lower.contains("2160p") || lower.contains("4k") || lower.contains("uhd")) out.add("4K")
            else if (lower.contains("1080p")) out.add("1080P")
            if (lower.contains("remux") || lower.contains("原盘") || lower.contains("bdmv")) out.add("原盘")
            if (lower.contains("dv") || lower.contains("dovi") || lower.contains("dolby") || lower.contains("杜比")) out.add("DV")
            else if (lower.contains("hdr")) out.add("HDR")
            if (lower.contains("hevc") || lower.contains("x265") || lower.contains("h265")) out.add("HEVC")
            return out.take(3)
        }

        fun formatSize(bytes: Long): String {
            if (bytes <= 0) return ""
            val gb = bytes / (1024.0 * 1024.0 * 1024.0)
            if (gb >= 1.0) return String.format("%.1f GB", gb)
            val mb = bytes / (1024.0 * 1024.0)
            if (mb >= 1.0) return String.format("%.0f MB", mb)
            return "${bytes / 1024} KB"
        }
    }
}
