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
    val isCollection: Boolean = false,
    val isTmdbCollection: Boolean = false,
    val isGroupFolder: Boolean = false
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
        put("is_tmdb_collection", isTmdbCollection)
        put("is_group_folder", isGroupFolder)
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
                isCollection = o.optBoolean("is_collection", false),
                isTmdbCollection = o.optBoolean("is_tmdb_collection", false),
                isGroupFolder = o.optBoolean("is_group_folder", false)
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

data class ScrapeParentContext(
    val name: String,
    val collectionId: Int? = null,
    val mediaType: String = ""
)

object MediaClassifier {
    private val audioExtensions = setOf("mp3", "m4a", "flac", "wav", "aac", "ogg", "wma", "opus")
    private val episodePatterns = listOf(
        Regex("""^\d{1,3}(?:\.\d+)?[.\s_-]"""),
        Regex("""^\d{1,3}\.(?:mp4|mkv|ts|avi|mov|flv|webm|m2ts)$""", RegexOption.IGNORE_CASE),
        Regex("""^第\s*\d+(?:\.\d+)?\s*[集话]"""),
        Regex("""^(?:EP?|S\d+E)\d+""", RegexOption.IGNORE_CASE)
    )
    private val epExtractPatterns = listOf(
        Regex("""^第\s*(\d+(?:\.\d+)?)\s*[集话]"""),
        Regex("""^S\d+E(\d+(?:\.\d+)?)""", RegexOption.IGNORE_CASE),
        Regex("""^EP?(\d+(?:\.\d+)?)""", RegexOption.IGNORE_CASE),
        Regex("""^(\d{1,3}(?:\.\d+)?)(?:[.\s_-]|$)""")
    )
    private val collectionGroupExact = Regex(
        """^(?:4k|2160p|1080p|720p|remux|blu-?ray|web-?dl|dvd(?:[-_\s]*remux)?|蓝光(?:[-_\s]*remux|原盘)?|国语\d*p?|粤语\d*p?|中字|前两部|前三部)$""",
        RegexOption.IGNORE_CASE
    )
    private val collectionGroupSuffix = Regex("""[（(](真人|动漫|动画|剧场版|TV版|电影版)[)）]\s*$""")
    private val qualityVersionRegex = Regex(
        """(?:^|[\s（(\[【._-])(?:4k|2160p|1080p|720p|480p|hdr|dv|remux|蓝光|高码|完整\d+集|1080p版|4k版|有声剧|番外|特别篇)(?:$|[\s）)\]】._-]|版)""",
        RegexOption.IGNORE_CASE
    )
    private val completeEpsRegex = Regex("""完整\s*\d+\s*集""")

    fun isAudioFile(name: String): Boolean {
        val ext = name.substringAfterLast('.', "").lowercase()
        return ext.isNotEmpty() && ext != name.lowercase() && ext in audioExtensions
    }

    fun isDisplayableMedia(entry: MediaEntry, allowAudio: Boolean = false): Boolean {
        if (entry.isDir || entry.isVideo) return true
        return allowAudio && isAudioFile(entry.name)
    }

    fun isEpisodeFile(name: String): Boolean {
        val t = name.trim()
        return episodePatterns.any { it.containsMatchIn(t) }
    }

    fun episodeSortNumber(name: String): Double? {
        val t = name.trim()
        for (p in epExtractPatterns) {
            val m = p.find(t) ?: continue
            val v = m.groupValues.getOrNull(1)?.toDoubleOrNull()
            if (v != null) return v
        }
        return null
    }

    fun sortEpisodes(items: List<MediaEntry>): List<MediaEntry> {
        return items.sortedWith { a, b ->
            if (a.isDir != b.isDir) return@sortedWith if (a.isDir) -1 else 1
            val na = episodeSortNumber(a.name)
            val nb = episodeSortNumber(b.name)
            when {
                na != null && nb != null && na != nb -> na.compareTo(nb)
                na != null && nb == null -> -1
                na == null && nb != null -> 1
                else -> a.name.lowercase().compareTo(b.name.lowercase())
            }
        }
    }

    fun isCollectionGroupFolderName(name: String): Boolean {
        val t = name.trim()
        return collectionGroupExact.matches(t) || collectionGroupSuffix.containsMatchIn(t)
    }

    fun collectionGroupLabel(name: String): String {
        val t = name.trim()
        val m = collectionGroupSuffix.find(t)
        return m?.groupValues?.getOrNull(1)?.takeIf { it.isNotBlank() } ?: t
    }

    fun isQualityVersionFolderName(name: String): Boolean =
        qualityVersionRegex.containsMatchIn(name.trim())

    fun qualityVersionLabel(name: String): String {
        val t = name.trim()
        if (t.contains("有声剧")) return "有声剧"
        val upper = t.uppercase()
        val tags = mutableListOf<String>()
        when {
            upper.contains("4K") || upper.contains("2160P") -> tags.add("4K")
            upper.contains("1080P") -> tags.add("1080P")
            upper.contains("720P") -> tags.add("720P")
        }
        if (upper.contains("REMUX")) tags.add("REMUX")
        completeEpsRegex.find(t)?.value?.let { tags.add(it) }
        return if (tags.isEmpty()) t else tags.joinToString(" ")
    }

    fun qualityVersionPriority(name: String): Int {
        val upper = name.uppercase()
        if (name.contains("有声剧") || name.contains("花絮")) return 90
        if (upper.contains("4K") || upper.contains("2160P")) return 10
        if (name.contains("完整") && upper.contains("1080P")) return 20
        if (upper.contains("1080P")) return 30
        if (upper.contains("720P")) return 40
        return 50
    }
}

class MediaMetadataManager private constructor(private val appContext: Context) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val cacheFile = File(appContext.filesDir, "media_meta_cache_v4.json")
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

    fun scrapeEntriesAsync(
        entries: List<MediaEntry>,
        repository: MediaLibraryRepository,
        force: Boolean = false,
        parentContext: ScrapeParentContext? = null
    ) {
        scope.launch {
            scrapeEntries(entries, repository, force, parentContext)
        }
    }

    suspend fun scrapeEntries(
        entries: List<MediaEntry>,
        repository: MediaLibraryRepository,
        force: Boolean = false,
        parentContext: ScrapeParentContext? = null
    ) {
        val sync = CloudSyncManager.get(appContext)
        val syncState = sync.state.value
        val token = sync.bearerToken()
        if (!syncState.isSignedIn || token.isEmpty()) return

        val current = _metadataMap.value
        val targets = entries.filter { entry ->
            if (!entry.isDir && !entry.isVideo) return@filter false
            if (parentContext?.mediaType == "tv") {
                if (!entry.isDir || MediaClassifier.isQualityVersionFolderName(entry.name)) return@filter false
            }
            if (!entry.isDir && MediaClassifier.isEpisodeFile(entry.name)) return@filter false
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
                        scrapeSingle(entry, repository, syncState.serverUrl, token, syncState.mediaOverrides, force, parentContext)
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
        force: Boolean,
        parentContext: ScrapeParentContext?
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
                put("is_dir", entry.isDir)
                put("children", JSONArray(childNames))
                put("force", force)
                if (parentContext != null) {
                    put("parent_name", parentContext.name)
                    put("parent_type", parentContext.mediaType)
                    if (parentContext.collectionId != null && parentContext.collectionId > 0) {
                        put("parent_collection_id", parentContext.collectionId)
                    }
                }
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
