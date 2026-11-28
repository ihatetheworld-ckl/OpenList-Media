package com.ihatetheworld.openlist

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest

data class MediaCastMember(
    val id: Int,
    val name: String,
    val character: String,
    val profilePath: String
)

data class MediaMetadata(
    val matched: Boolean,
    val tmdbId: Int? = null,
    val mediaType: String? = null,
    val title: String? = null,
    val originalTitle: String? = null,
    val year: String? = null,
    val rating: Double? = null,
    val runtime: Int? = null,
    val tagline: String? = null,
    val overview: String? = null,
    val genres: List<String> = emptyList(),
    val posterPath: String? = null,
    val backdropPath: String? = null,
    val director: String? = null,
    val cast: List<MediaCastMember> = emptyList(),
    val seasonsCount: Int = 0,
    val episodesCount: Int = 0,
    val isCollection: Boolean = false
) {
    fun displayRating(): String? {
        val r = rating ?: return null
        if (r <= 0.0) return null
        return String.format("%.1f", r)
    }

    fun displayRuntime(): String? {
        val rt = runtime ?: 0
        if (rt > 0) {
            val h = rt / 60
            val m = rt % 60
            return if (h > 0) "${h}小时${m}分钟" else "${m}分钟"
        }
        if (mediaType == "tv" && seasonsCount > 0) {
            return if (episodesCount > 0) "${seasonsCount}季 · ${episodesCount}集" else "${seasonsCount}季"
        }
        return null
    }

    fun toJson(): JSONObject = JSONObject().apply {
        put("matched", matched)
        if (tmdbId != null) put("tmdb_id", tmdbId)
        if (mediaType != null) put("media_type", mediaType)
        if (title != null) put("title", title)
        if (originalTitle != null) put("original_title", originalTitle)
        if (year != null) put("year", year)
        if (rating != null) put("rating", rating)
        if (runtime != null) put("runtime", runtime)
        if (tagline != null) put("tagline", tagline)
        if (overview != null) put("overview", overview)
        put("genres", JSONArray(genres))
        if (posterPath != null) put("poster_path", posterPath)
        if (backdropPath != null) put("backdrop_path", backdropPath)
        if (director != null) put("director", director)
        put("seasons_count", seasonsCount)
        put("episodes_count", episodesCount)
        put("is_collection", isCollection)
        put("cast", JSONArray().apply {
            cast.forEach { c ->
                put(JSONObject().apply {
                    put("id", c.id)
                    put("name", c.name)
                    put("character", c.character)
                    put("profile_path", c.profilePath)
                })
            }
        })
    }

    companion object {
        fun fromJson(o: JSONObject): MediaMetadata {
            val genresArr = o.optJSONArray("genres") ?: JSONArray()
            val genres = List(genresArr.length()) { idx -> genresArr.optString(idx, "") }.filter { it.isNotBlank() }
            val castArr = o.optJSONArray("cast") ?: JSONArray()
            val cast = List(castArr.length()) { idx ->
                val c = castArr.getJSONObject(idx)
                MediaCastMember(
                    id = c.optInt("id", 0),
                    name = c.optString("name", ""),
                    character = c.optString("character", ""),
                    profilePath = c.optString("profile_path", "")
                )
            }
            return MediaMetadata(
                matched = o.optBoolean("matched", false),
                tmdbId = if (o.has("tmdb_id") && !o.isNull("tmdb_id")) o.optInt("tmdb_id") else null,
                mediaType = o.optString("media_type").ifBlank { null },
                title = o.optString("title").ifBlank { null },
                originalTitle = o.optString("original_title").ifBlank { null },
                year = o.optString("year").ifBlank { null },
                rating = if (o.has("rating") && !o.isNull("rating")) o.optDouble("rating") else null,
                runtime = if (o.has("runtime") && !o.isNull("runtime")) o.optInt("runtime") else null,
                tagline = o.optString("tagline").ifBlank { null },
                overview = o.optString("overview").ifBlank { null },
                genres = genres,
                posterPath = o.optString("poster_path").ifBlank { null },
                backdropPath = o.optString("backdrop_path").ifBlank { null },
                director = o.optString("director").ifBlank { null },
                cast = cast,
                seasonsCount = o.optInt("seasons_count", 0),
                episodesCount = o.optInt("episodes_count", 0),
                isCollection = o.optBoolean("is_collection", false)
            )
        }
    }
}

data class MediaSearchCandidate(
    val tmdbId: Int,
    val mediaType: String,
    val title: String,
    val originalTitle: String,
    val year: String,
    val rating: Double?,
    val overview: String,
    val posterPath: String,
    val backdropPath: String
)

class PosterImageLoader private constructor(context: Context) {
    private val cacheDir = File(context.cacheDir, "openlist_posters").apply { mkdirs() }
    private val memoryCache = LruCache<String, Bitmap>(160)

    suspend fun load(relativePath: String?, serverUrl: String): Bitmap? {
        val raw = relativePath?.trim().orEmpty()
        if (raw.isEmpty()) return null
        memoryCache.get(raw)?.let { return it }

        return withContext(Dispatchers.IO) {
            memoryCache.get(raw)?.let { return@withContext it }
            val diskFile = File(cacheDir, sha256Hex(raw) + ".img")
            if (diskFile.exists() && diskFile.length() > 0) {
                BitmapFactory.decodeFile(diskFile.absolutePath)?.let { bmp ->
                    memoryCache.put(raw, bmp)
                    return@withContext bmp
                }
            }
            val base = serverUrl.trim().trimEnd('/')
            val fullUrl = if (raw.startsWith("http")) raw else "$base${if (raw.startsWith("/")) "" else "/"}$raw"
            runCatching {
                val conn = (URL(fullUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 15000
                    readTimeout = 25000
                }
                if (conn.responseCode == 200) {
                    val bytes = conn.inputStream.use { it.readBytes() }
                    if (bytes.isNotEmpty()) {
                        val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                        if (bmp != null) {
                            memoryCache.put(raw, bmp)
                            runCatching { diskFile.writeBytes(bytes) }
                            return@withContext bmp
                        }
                    }
                }
                null
            }.getOrNull()
        }
    }

    private fun sha256Hex(s: String): String {
        val bytes = MessageDigest.getInstance("SHA-256").digest(s.toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { "%02x".format(it) }
    }

    companion object {
        @Volatile
        private var instance: PosterImageLoader? = null
        fun get(context: Context): PosterImageLoader =
            instance ?: synchronized(this) {
                instance ?: PosterImageLoader(context.applicationContext).also { instance = it }
            }
    }
}

@Composable
fun RemotePosterImage(
    relativePath: String?,
    serverUrl: String,
    modifier: Modifier = Modifier,
    contentScale: ContentScale = ContentScale.Crop,
    fallback: @Composable () -> Unit
) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val loader = remember(context) { PosterImageLoader.get(context) }
    var bitmap by remember(relativePath, serverUrl) { mutableStateOf<Bitmap?>(null) }

    LaunchedEffect(relativePath, serverUrl) {
        bitmap = loader.load(relativePath, serverUrl)
    }

    Box(modifier = modifier) {
        val bmp = bitmap
        if (bmp != null) {
            Image(
                bitmap = bmp.asImageBitmap(),
                contentDescription = null,
                contentScale = contentScale,
                modifier = Modifier.matchParentSize()
            )
        } else {
            fallback()
        }
    }
}

class MediaMetadataManager private constructor(private val appContext: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val cacheFile = File(appContext.filesDir, "media_meta_cache_v3.json")
    private val inFlight = java.util.Collections.synchronizedSet(HashSet<String>())
    private val semaphore = Semaphore(4)

    private val _metadataMap = MutableStateFlow<Map<String, MediaMetadata>>(emptyMap())
    val metadataMap: StateFlow<Map<String, MediaMetadata>> = _metadataMap

    private val _isScraping = MutableStateFlow(false)
    val isScraping: StateFlow<Boolean> = _isScraping

    init {
        loadCache()
    }

    fun normalizePath(raw: String): String {
        val t = raw.trim()
        if (t.isEmpty() || t == "/") return "/"
        val withLeading = if (t.startsWith("/")) t else "/$t"
        return withLeading.trimEnd('/').ifEmpty { "/" }
    }

    fun getMetadata(path: String): MediaMetadata? = _metadataMap.value[normalizePath(path)]

    fun scrapeEntriesAsync(entries: List<MediaEntry>, repository: MediaLibraryRepository, force: Boolean = false) {
        scope.launch {
            scrapeEntries(entries, repository, force)
        }
    }

    suspend fun scrapeEntries(entries: List<MediaEntry>, repository: MediaLibraryRepository, force: Boolean = false) {
        val sync = CloudSyncManager.get(appContext)
        val syncState = sync.state.value
        val token = sync.bearerToken()
        if (!syncState.isSignedIn || token.isEmpty()) return

        val current = _metadataMap.value
        val targets = entries.filter { entry ->
            if (!entry.isDir && !entry.isVideo) return@filter false
            val norm = normalizePath(entry.path)
            if (inFlight.contains(norm)) return@filter false
            if (force) return@filter true
            val existing = current[norm]
            if (existing != null) {
                val ov = syncState.mediaOverrides[norm]
                return@filter ov != null && existing.tmdbId != ov.tmdbId
            }
            true
        }
        if (targets.isEmpty()) return

        _isScraping.value = true
        try {
            targets.map { entry ->
                scope.async {
                    semaphore.withPermit {
                        scrapeSingle(entry, repository, syncState.serverUrl, token, syncState.mediaOverrides, force)
                    }
                }
            }.awaitAll()
            saveCache()
        } finally {
            _isScraping.value = false
        }
    }

    private suspend fun scrapeSingle(
        entry: MediaEntry,
        repository: MediaLibraryRepository,
        serverUrl: String,
        token: String,
        overrides: Map<String, MediaOverride>,
        force: Boolean
    ) {
        val norm = normalizePath(entry.path)
        if (!inFlight.add(norm)) return
        try {
            val childNames = if (entry.isDir) {
                runCatching {
                    val sub = repository.listDirectory(entry.path, refresh = false)
                    val names = sub.take(8).map { it.name }.toMutableList()
                    val dirs = sub.filter { it.isDir }
                    if (sub.size <= 2 && dirs.size == 1) {
                        val grand = repository.listDirectory(dirs[0].path, refresh = false)
                        names.addAll(grand.take(4).map { it.name })
                    }
                    names
                }.getOrDefault(emptyList())
            } else emptyList()

            val body = JSONObject().apply {
                put("name", entry.name)
                put("children", JSONArray(childNames))
                put("force", force)
                overrides[norm]?.let { ov ->
                    put("override", JSONObject().put("media_type", ov.mediaType).put("tmdb_id", ov.tmdbId))
                }
            }
            val resp = requestJson(serverUrl, "POST", "/v1/meta/scrape", body, token)
            if (resp != null) {
                val meta = MediaMetadata.fromJson(resp)
                _metadataMap.value = _metadataMap.value.toMutableMap().apply { put(norm, meta) }
            }
        } catch (_: Throwable) {
        } finally {
            inFlight.remove(norm)
        }
    }

    suspend fun searchCandidates(query: String): List<MediaSearchCandidate> = withContext(Dispatchers.IO) {
        val sync = CloudSyncManager.get(appContext)
        val token = sync.bearerToken()
        val serverUrl = sync.state.value.serverUrl
        if (!sync.state.value.isSignedIn || token.isEmpty() || query.isBlank()) return@withContext emptyList()
        val encoded = URLEncoder.encode(query.trim(), "UTF-8")
        val obj = requestJson(serverUrl, "GET", "/v1/meta/search?q=$encoded", null, token) ?: return@withContext emptyList()
        val arr = obj.optJSONArray("results") ?: return@withContext emptyList()
        List(arr.length()) { i ->
            val r = arr.getJSONObject(i)
            MediaSearchCandidate(
                tmdbId = r.getInt("tmdb_id"),
                mediaType = r.optString("media_type", "movie"),
                title = r.optString("title", ""),
                originalTitle = r.optString("original_title", ""),
                year = r.optString("year", ""),
                rating = if (r.has("rating") && !r.isNull("rating")) r.optDouble("rating") else null,
                overview = r.optString("overview", ""),
                posterPath = r.optString("poster_path", ""),
                backdropPath = r.optString("backdrop_path", "")
            )
        }
    }

    suspend fun rematch(path: String, mediaType: String, tmdbId: Int) = withContext(Dispatchers.IO) {
        val sync = CloudSyncManager.get(appContext)
        val norm = normalizePath(path)
        sync.setMediaOverride(norm, mediaType, tmdbId)
        val obj = requestJson(
            sync.state.value.serverUrl,
            "GET",
            "/v1/meta/detail?type=$mediaType&id=$tmdbId",
            null,
            sync.bearerToken()
        ) ?: error("拉取影片详情失败")
        val meta = MediaMetadata.fromJson(obj)
        _metadataMap.value = _metadataMap.value.toMutableMap().apply { put(norm, meta) }
        saveCache()
    }

    private fun requestJson(baseUrl: String, method: String, path: String, body: JSONObject?, token: String): JSONObject? {
        val cleanBase = baseUrl.trim().trimEnd('/')
        val conn = (URL("$cleanBase$path").openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 20000
            readTimeout = 30000
            setRequestProperty("Authorization", "Bearer $token")
            if (body != null) {
                setRequestProperty("Content-Type", "application/json")
                doOutput = true
            }
        }
        if (body != null) {
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
        }
        if (conn.responseCode !in 200..299) return null
        val text = conn.inputStream.bufferedReader().use { it.readText() }
        return JSONObject(text)
    }

    private fun loadCache() {
        if (!cacheFile.exists()) return
        runCatching {
            val obj = JSONObject(cacheFile.readText())
            val map = LinkedHashMap<String, MediaMetadata>()
            obj.keys().forEach { k ->
                map[k] = MediaMetadata.fromJson(obj.getJSONObject(k))
            }
            _metadataMap.value = map
        }
    }

    private fun saveCache() {
        runCatching {
            val obj = JSONObject()
            _metadataMap.value.forEach { (k, v) -> obj.put(k, v.toJson()) }
            cacheFile.writeText(obj.toString())
        }
    }

    companion object {
        @Volatile
        private var instance: MediaMetadataManager? = null
        fun get(context: Context): MediaMetadataManager =
            instance ?: synchronized(this) {
                instance ?: MediaMetadataManager(context.applicationContext).also { instance = it }
            }
    }
}
