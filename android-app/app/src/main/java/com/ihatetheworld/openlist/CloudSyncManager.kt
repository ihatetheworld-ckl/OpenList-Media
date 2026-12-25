package com.ihatetheworld.openlist

import android.content.Context
import android.os.Build
import android.util.Base64
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.SecureRandom
import java.time.Instant
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

enum class SyncMode {
    MERGE,
    PUSH_FORCE,
    PULL_FORCE
}

data class SyncDeviceInfo(
    val deviceName: String,
    val platform: String,
    val lastSeenAt: Long,
    val createdAt: Long,
    val isCurrent: Boolean
)

data class MediaOverride(
    val mediaType: String,
    val tmdbId: Int
)

data class SyncUiState(
    val isSignedIn: Boolean = false,
    val email: String = "",
    val serverUrl: String = CloudSyncManager.DEFAULT_SERVER_URL,
    val lastRevision: Int = 0,
    val storageSyncRevision: Int = 0,
    val lastSyncTimeSec: Long? = null,
    val isSyncing: Boolean = false,
    val statusMessage: String = "未登录云同步",
    val errorMessage: String? = null,
    val devices: List<SyncDeviceInfo> = emptyList(),
    val playbackProgress: Map<String, PlaybackProgressEntry> = emptyMap(),
    val libraryFolders: List<String> = emptyList(),
    val mediaOverrides: Map<String, MediaOverride> = emptyMap()
)

data class SyncStorageRecord(
    val mountPath: String,
    val driver: String,
    val order: Int,
    val cacheExpiration: Int,
    val customCachePolicies: String,
    val addition: String,
    val remark: String,
    val disabled: Boolean,
    val disableIndex: Boolean,
    val enableSign: Boolean,
    val seedPolicy: String,
    val orderBy: String,
    val orderDirection: String,
    val extractFolder: String,
    val webProxy: Boolean,
    val webdavPolicy: String,
    val proxyRange: Boolean,
    val downProxyUrl: String,
    val disableProxySign: Boolean,
    val modifiedTs: Long
) {
    fun contentSignature(): String = listOf(
        mountPath, driver, order, cacheExpiration, customCachePolicies,
        addition, remark, disabled, disableIndex, enableSign,
        seedPolicy, orderBy, orderDirection, extractFolder, webProxy,
        webdavPolicy, proxyRange, downProxyUrl, disableProxySign
    ).joinToString("\u001F")

    fun toJson(): JSONObject = JSONObject().apply {
        put("mount_path", mountPath)
        put("driver", driver)
        put("order", order)
        put("cache_expiration", cacheExpiration)
        put("custom_cache_policies", customCachePolicies)
        put("addition", addition)
        put("remark", remark)
        put("disabled", disabled)
        put("disable_index", disableIndex)
        put("enable_sign", enableSign)
        put("seed_policy", seedPolicy)
        put("order_by", orderBy)
        put("order_direction", orderDirection)
        put("extract_folder", extractFolder)
        put("web_proxy", webProxy)
        put("webdav_policy", webdavPolicy)
        put("proxy_range", proxyRange)
        put("down_proxy_url", downProxyUrl)
        put("disable_proxy_sign", disableProxySign)
        put("modified_ts", modifiedTs)
    }

    fun toOpenListPayload(id: Int): JSONObject = toJson().apply {
        remove("modified_ts")
        put("id", id)
    }

    companion object {
        fun fromJson(o: JSONObject, fallbackTs: Long): SyncStorageRecord = SyncStorageRecord(
            mountPath = o.getString("mount_path"),
            driver = o.getString("driver"),
            order = o.optInt("order", 0),
            cacheExpiration = o.optInt("cache_expiration", 30),
            customCachePolicies = o.optString("custom_cache_policies", ""),
            addition = o.optString("addition", "{}"),
            remark = o.optString("remark", ""),
            disabled = o.optBoolean("disabled", false),
            disableIndex = o.optBoolean("disable_index", false),
            enableSign = o.optBoolean("enable_sign", false),
            seedPolicy = o.optString("seed_policy", "inherit"),
            orderBy = o.optString("order_by", ""),
            orderDirection = o.optString("order_direction", ""),
            extractFolder = o.optString("extract_folder", ""),
            webProxy = o.optBoolean("web_proxy", false),
            webdavPolicy = o.optString("webdav_policy", "302_redirect"),
            proxyRange = o.optBoolean("proxy_range", false),
            downProxyUrl = o.optString("down_proxy_url", ""),
            disableProxySign = o.optBoolean("disable_proxy_sign", false),
            modifiedTs = o.optLong("modified_ts", fallbackTs)
        )
    }
}

data class PlaybackProgressEntry(
    val position: Double,
    val duration: Double,
    val updatedAt: Long,
    val device: String
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("position", position)
        put("duration", duration)
        put("updated_at", updatedAt)
        put("device", device)
    }

    companion object {
        fun fromJson(o: JSONObject): PlaybackProgressEntry = PlaybackProgressEntry(
            position = o.optDouble("position", 0.0),
            duration = o.optDouble("duration", 0.0),
            updatedAt = o.optLong("updated_at", 0L),
            device = o.optString("device", "")
        )
    }
}

data class SyncPayload(
    val schemaVersion: Int,
    val updatedAt: Long,
    val updatedBy: String,
    val storages: List<SyncStorageRecord>,
    val deletedMounts: Map<String, Long>,
    val settings: Map<String, String>,
    val playbackProgress: Map<String, PlaybackProgressEntry>
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("schema_version", schemaVersion)
        put("updated_at", updatedAt)
        put("updated_by", updatedBy)
        put("storages", JSONArray().apply { storages.forEach { put(it.toJson()) } })
        put("deleted_mounts", JSONObject().apply { deletedMounts.forEach { (k, v) -> put(k, v) } })
        put("settings", JSONObject().apply { settings.forEach { (k, v) -> put(k, v) } })
        put("playback_progress", JSONObject().apply { playbackProgress.forEach { (k, v) -> put(k, v.toJson()) } })
    }

    companion object {
        fun fromJson(o: JSONObject): SyncPayload {
            val now = System.currentTimeMillis() / 1000L
            val storagesArr = o.optJSONArray("storages") ?: JSONArray()
            val storages = List(storagesArr.length()) { i -> SyncStorageRecord.fromJson(storagesArr.getJSONObject(i), now) }

            val delObj = o.optJSONObject("deleted_mounts") ?: JSONObject()
            val deleted = mutableMapOf<String, Long>()
            delObj.keys().forEach { k -> deleted[k] = delObj.optLong(k, 0L) }

            val setObj = o.optJSONObject("settings") ?: JSONObject()
            val settings = mutableMapOf<String, String>()
            setObj.keys().forEach { k -> settings[k] = setObj.optString(k, "") }

            val progObj = o.optJSONObject("playback_progress") ?: JSONObject()
            val progress = mutableMapOf<String, PlaybackProgressEntry>()
            progObj.keys().forEach { k -> progress[k] = PlaybackProgressEntry.fromJson(progObj.getJSONObject(k)) }

            return SyncPayload(
                schemaVersion = o.optInt("schema_version", 1),
                updatedAt = o.optLong("updated_at", now),
                updatedBy = o.optString("updated_by", ""),
                storages = storages,
                deletedMounts = deleted,
                settings = settings,
                playbackProgress = progress
            )
        }
    }
}

class CloudSyncManager private constructor(private val appContext: Context) {
    private val prefs = appContext.getSharedPreferences("openlist_cloud_sync", Context.MODE_PRIVATE)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val syncMutex = Mutex()

    private val _state = MutableStateFlow(SyncUiState())
    val state: StateFlow<SyncUiState> = _state

    private var token: String = ""
    private var encKey: ByteArray? = null
    private var knownMounts: MutableList<String> = mutableListOf()
    private var deletedMounts: MutableMap<String, Long> = mutableMapOf()
    private var playbackProgress: MutableMap<String, PlaybackProgressEntry> = mutableMapOf()
    private var libraryFolders: MutableList<String> = mutableListOf()
    private var libraryFoldersUpdatedAt: Long = 0L
    private var mediaOverrides: MutableMap<String, MediaOverride> = mutableMapOf()
    private var mediaOverridesUpdatedAt: Long = 0L

    fun bearerToken(): String = token

    private val stateFile: File get() = File(OpenListServerManager.get(appContext).rootDir, "sync_state.json")
    private val logoutMarkerFile: File get() = File(OpenListServerManager.get(appContext).rootDir, ".sync_logged_out")

    init {
        loadPersistedState()
        loadPersistedSession()
    }

    val deviceDisplayName: String
        get() = listOf(Build.MANUFACTURER, Build.MODEL)
            .map { it.trim() }
            .filter { it.isNotEmpty() }
            .distinct()
            .joinToString(" ")
            .ifBlank { "Android" }

    suspend fun register(serverUrl: String, email: String, password: String) =
        authenticate("/v1/auth/register", serverUrl, email, password)

    suspend fun login(serverUrl: String, email: String, password: String) =
        authenticate("/v1/auth/login", serverUrl, email, password)

    private suspend fun authenticate(endpoint: String, rawUrl: String, rawEmail: String, password: String) =
        withContext(Dispatchers.IO) {
            val baseUrl = normalizeServerUrl(rawUrl)
            val normEmail = rawEmail.trim().lowercase()
            require(normEmail.length >= 3 && !normEmail.contains(" ")) { "请输入有效的用户名（至少3位）或邮箱" }
            require(password.length >= 6) { "主密码长度至少 6 位" }

            val (authKeyHex, derivedEnc) = deriveKeys(normEmail, password)
            val reqBody = JSONObject().apply {
                put("email", normEmail)
                put("auth_key", authKeyHex)
                put("device_name", deviceDisplayName)
                put("platform", "android")
            }
            val (code, respBody) = workerRequest(baseUrl, "POST", endpoint, reqBody, null)
            if (code !in 200..299) {
                error(extractError(respBody) ?: "认证失败（HTTP $code）")
            }
            val json = JSONObject(respBody)
            token = json.getString("token")
            encKey = derivedEnc
            val emailVal = json.getString("email")

            runCatching { if (logoutMarkerFile.exists()) logoutMarkerFile.delete() }
            saveSession(baseUrl, emailVal, token, derivedEnc)
            _state.value = _state.value.copy(
                isSignedIn = true,
                email = emailVal,
                serverUrl = baseUrl,
                lastRevision = 0,
                errorMessage = null,
                statusMessage = "已连接云同步"
            )
            syncNow(SyncMode.MERGE)
            refreshDevices()
        }

    suspend fun logout() = withContext(Dispatchers.IO) {
        if (_state.value.isSignedIn && token.isNotEmpty()) {
            runCatching { workerRequest(_state.value.serverUrl, "POST", "/v1/auth/logout", JSONObject(), token) }
        }
        runCatching {
            logoutMarkerFile.parentFile?.mkdirs()
            logoutMarkerFile.writeText("1")
        }
        clearSession()
    }

    private fun clearSession() {
        token = ""
        encKey = null
        prefs.edit().clear().apply()
        _state.value = SyncUiState(
            serverUrl = _state.value.serverUrl,
            playbackProgress = playbackProgress.toMap()
        )
    }

    suspend fun refreshDevices() = withContext(Dispatchers.IO) {
        if (!_state.value.isSignedIn || token.isEmpty()) return@withContext
        val (code, body) = runCatching {
            workerRequest(_state.value.serverUrl, "GET", "/v1/devices", null, token)
        }.getOrNull() ?: return@withContext
        if (code != 200) return@withContext
        val arr = JSONObject(body).optJSONArray("devices") ?: JSONArray()
        val list = List(arr.length()) { i ->
            val o = arr.getJSONObject(i)
            SyncDeviceInfo(
                deviceName = o.optString("device_name"),
                platform = o.optString("platform"),
                lastSeenAt = o.optLong("last_seen_at"),
                createdAt = o.optLong("created_at"),
                isCurrent = o.optBoolean("is_current", false)
            )
        }
        _state.value = _state.value.copy(devices = list)
    }

    fun savedProgress(path: String): PlaybackProgressEntry? = playbackProgress[path]

    fun recordPlaybackProgress(path: String, position: Double, duration: Double, pushImmediately: Boolean) {
        if (path.isBlank() || duration <= 30.0 || position < 0.0) return
        val now = System.currentTimeMillis() / 1000L
        val storedPos = if (duration - position < 30.0) 0.0 else position
        playbackProgress[path] = PlaybackProgressEntry(storedPos, duration, now, deviceDisplayName)
        _state.value = _state.value.copy(playbackProgress = playbackProgress.toMap())
        savePersistedState(_state.value.lastRevision, _state.value.lastSyncTimeSec)
        if (pushImmediately && _state.value.isSignedIn) {
            scope.launch { runCatching { syncNow(SyncMode.MERGE) } }
        }
    }

    fun syncIfSignedInAsync() {
        if (!_state.value.isSignedIn) return
        scope.launch { runCatching { syncNow(SyncMode.MERGE) } }
    }

    fun markMountDeleted(mountPath: String) {
        val now = System.currentTimeMillis() / 1000L
        deletedMounts[mountPath] = now
        knownMounts.removeAll { it == mountPath }
        savePersistedState(_state.value.lastRevision, _state.value.lastSyncTimeSec)
    }

    fun isInLibrary(path: String): Boolean {
        val norm = normalizeLibraryPath(path)
        return libraryFolders.contains(norm)
    }

    fun addLibraryFolder(path: String) {
        val norm = normalizeLibraryPath(path)
        if (norm == "/" || libraryFolders.contains(norm)) return
        libraryFolders.add(norm)
        libraryFoldersUpdatedAt = System.currentTimeMillis() / 1000L
        _state.value = _state.value.copy(libraryFolders = libraryFolders.toList())
        savePersistedState(_state.value.lastRevision, _state.value.lastSyncTimeSec)
        syncIfSignedInAsync()
    }

    fun removeLibraryFolder(path: String) {
        val norm = normalizeLibraryPath(path)
        if (!libraryFolders.remove(norm)) return
        libraryFoldersUpdatedAt = System.currentTimeMillis() / 1000L
        _state.value = _state.value.copy(libraryFolders = libraryFolders.toList())
        savePersistedState(_state.value.lastRevision, _state.value.lastSyncTimeSec)
        syncIfSignedInAsync()
    }

    fun toggleLibraryFolder(path: String) {
        if (isInLibrary(path)) removeLibraryFolder(path) else addLibraryFolder(path)
    }

    private fun normalizeLibraryPath(raw: String): String {
        val t = raw.trim()
        if (t.isEmpty() || t == "/") return "/"
        val withLeading = if (t.startsWith("/")) t else "/$t"
        return withLeading.trimEnd('/').ifEmpty { "/" }
    }

    private fun decodeLibraryFoldersJson(raw: String?): List<String>? {
        if (raw.isNullOrBlank()) return null
        return runCatching {
            val arr = JSONArray(raw)
            val seen = LinkedHashSet<String>()
            for (i in 0 until arr.length()) {
                val norm = normalizeLibraryPath(arr.optString(i, ""))
                if (norm != "/") seen.add(norm)
            }
            seen.toList()
        }.getOrNull()
    }

    private fun applySyncedLibrarySettings(settings: Map<String, String>, fallbackTs: Long) {
        decodeLibraryFoldersJson(settings["library_folders"])?.let { decoded ->
            val ts = settings["library_folders_ts"]?.toLongOrNull() ?: fallbackTs
            libraryFolders = decoded.toMutableList()
            libraryFoldersUpdatedAt = maxOf(libraryFoldersUpdatedAt, ts)
        }
        decodeMediaOverridesJson(settings["media_overrides"])?.let { decodedOv ->
            val ts = settings["media_overrides_ts"]?.toLongOrNull() ?: fallbackTs
            mediaOverrides = decodedOv.toMutableMap()
            mediaOverridesUpdatedAt = maxOf(mediaOverridesUpdatedAt, ts)
        }
    }

    private fun injectLocalLibrarySettings(settings: MutableMap<String, String>) {
        if (libraryFoldersUpdatedAt > 0L || libraryFolders.isNotEmpty()) {
            settings["library_folders"] = JSONArray(libraryFolders).toString()
            settings["library_folders_ts"] = libraryFoldersUpdatedAt.toString()
        }
        if (mediaOverridesUpdatedAt > 0L || mediaOverrides.isNotEmpty()) {
            settings["media_overrides"] = encodeMediaOverridesJson(mediaOverrides)
            settings["media_overrides_ts"] = mediaOverridesUpdatedAt.toString()
        }
    }

    fun setMediaOverride(path: String, mediaType: String, tmdbId: Int) {
        val norm = normalizeLibraryPath(path)
        mediaOverrides[norm] = MediaOverride(mediaType, tmdbId)
        mediaOverridesUpdatedAt = System.currentTimeMillis() / 1000L
        _state.value = _state.value.copy(mediaOverrides = mediaOverrides.toMap())
        savePersistedState(_state.value.lastRevision, _state.value.lastSyncTimeSec)
        syncIfSignedInAsync()
    }

    private fun encodeMediaOverridesJson(map: Map<String, MediaOverride>): String {
        val obj = JSONObject()
        map.forEach { (k, v) ->
            obj.put(k, JSONObject().put("media_type", v.mediaType).put("tmdb_id", v.tmdbId))
        }
        return obj.toString()
    }

    private fun decodeMediaOverridesJson(raw: String?): Map<String, MediaOverride>? {
        if (raw.isNullOrBlank()) return null
        return runCatching {
            val obj = JSONObject(raw)
            val res = LinkedHashMap<String, MediaOverride>()
            obj.keys().forEach { k ->
                val item = obj.optJSONObject(k) ?: return@forEach
                val t = if (item.optString("media_type") == "tv") "tv" else "movie"
                val id = item.optInt("tmdb_id", 0)
                if (id > 0) res[normalizeLibraryPath(k)] = MediaOverride(t, id)
            }
            res
        }.getOrNull()
    }

    suspend fun syncNow(mode: SyncMode) = withContext(Dispatchers.IO) {
        val currentKey = encKey ?: return@withContext
        if (!_state.value.isSignedIn) return@withContext

        syncMutex.withLock {
            _state.value = _state.value.copy(isSyncing = true, errorMessage = null, statusMessage = "正在同步云端配置…")
            try {
                val server = OpenListServerManager.get(appContext)
                server.ensureRunning()
                val adminPass = server.adminPassword() ?: error("找不到本地 OpenList 管理员密码")
                val adminToken = OpenListClient.postJson(
                    "auth/login",
                    JSONObject().put("username", "admin").put("password", adminPass),
                    null
                ).getJSONObject("data").getString("token")

                val remote = fetchRemoteSnapshot()
                val remotePayload = if (remote.ciphertext.isNotEmpty()) {
                    runCatching { decryptPayload(remote.ciphertext, currentKey) }
                        .getOrElse { error("主密码解密云端配置失败，请确认各端使用同一主密码") }
                } else {
                    null
                }

                val localStorages = fetchLocalStorages(adminToken)
                val localSignAll = fetchLocalSetting("sign_all", adminToken) ?: "true"
                val now = System.currentTimeMillis() / 1000L

                if (mode == SyncMode.PULL_FORCE) {
                    require(remotePayload != null) { "云端暂无配置快照可拉取" }
                    val mutatedPull = applyStoragesToLocal(remotePayload.storages, localStorages, adminToken)
                    remotePayload.settings["sign_all"]?.let { saveLocalSetting("sign_all", it, adminToken) }
                    applySyncedLibrarySettings(remotePayload.settings, remotePayload.updatedAt)
                    playbackProgress = remotePayload.playbackProgress.toMutableMap()
                    val verifiedPull = runCatching { fetchLocalStorages(adminToken).map { it.second.mountPath } }.getOrNull()
                    knownMounts = (verifiedPull ?: remotePayload.storages.map { it.mountPath }).toMutableList()
                    deletedMounts = remotePayload.deletedMounts.toMutableMap()
                    savePersistedState(remote.revision, now)
                    _state.value = _state.value.copy(
                        isSyncing = false,
                        lastRevision = remote.revision,
                        storageSyncRevision = if (mutatedPull) _state.value.storageSyncRevision + 1 else _state.value.storageSyncRevision,
                        lastSyncTimeSec = now,
                        statusMessage = "已拉取云端配置 (#${remote.revision})",
                        playbackProgress = playbackProgress.toMap(),
                        libraryFolders = libraryFolders.toList()
                    )
                    return@withLock
                }

                val merged: SyncPayload = if (mode == SyncMode.PUSH_FORCE) {
                    val pushSettings = mutableMapOf("sign_all" to localSignAll)
                    injectLocalLibrarySettings(pushSettings)
                    SyncPayload(
                        schemaVersion = 1,
                        updatedAt = now,
                        updatedBy = deviceDisplayName,
                        storages = localStorages.map { it.second },
                        deletedMounts = deletedMounts.toMap(),
                        settings = pushSettings,
                        playbackProgress = playbackProgress.toMap()
                    )
                } else {
                    val currentPaths = localStorages.map { it.second.mountPath }.toSet()
                    for (prev in knownMounts) {
                        if (!currentPaths.contains(prev) && (deletedMounts[prev] ?: 0L) == 0L) {
                            deletedMounts[prev] = now
                        }
                    }
                    for (path in currentPaths) {
                        val delTs = deletedMounts[path] ?: continue
                        val localMod = localStorages.firstOrNull { it.second.mountPath == path }?.second?.modifiedTs ?: now
                        if (localMod > delTs) deletedMounts.remove(path)
                    }
                    mergePayloads(
                        localStorages.map { it.second },
                        localSignAll,
                        deletedMounts,
                        playbackProgress,
                        remotePayload,
                        now
                    )
                }

                val mutated = applyStoragesToLocal(merged.storages, localStorages, adminToken)
                merged.settings["sign_all"]?.let {
                    if (it != localSignAll) saveLocalSetting("sign_all", it, adminToken)
                }

                val shouldPush = when {
                    mode == SyncMode.PUSH_FORCE || remotePayload == null ->
                        merged.storages.isNotEmpty() || merged.playbackProgress.isNotEmpty() || libraryFolders.isNotEmpty()
                    else -> !payloadsEquivalent(merged, remotePayload)
                }

                var finalRev = remote.revision
                var finalPayload = merged
                if (shouldPush) {
                    val cipher = encryptPayload(merged, currentKey)
                    val pushed = pushWithRetry(remote.revision, merged, cipher, localStorages, localSignAll, adminToken, mode, currentKey)
                    finalRev = pushed.first
                    finalPayload = pushed.second
                }

                applySyncedLibrarySettings(finalPayload.settings, now)
                playbackProgress = finalPayload.playbackProgress.toMutableMap()
                val verifiedMounts = if (mutated) {
                    runCatching { fetchLocalStorages(adminToken).map { it.second.mountPath } }.getOrNull()
                } else null
                knownMounts = (verifiedMounts ?: finalPayload.storages.map { it.mountPath }).toMutableList()
                deletedMounts = finalPayload.deletedMounts.toMutableMap()
                savePersistedState(finalRev, now)

                _state.value = _state.value.copy(
                    isSyncing = false,
                    lastRevision = finalRev,
                    storageSyncRevision = if (mutated) _state.value.storageSyncRevision + 1 else _state.value.storageSyncRevision,
                    lastSyncTimeSec = now,
                    statusMessage = "已同步 (#$finalRev)",
                    playbackProgress = playbackProgress.toMap(),
                    libraryFolders = libraryFolders.toList(),
                    mediaOverrides = mediaOverrides.toMap()
                )
            } catch (e: Throwable) {
                _state.value = _state.value.copy(
                    isSyncing = false,
                    errorMessage = e.message ?: "同步失败",
                    statusMessage = "同步失败"
                )
                throw e
            }
        }
    }

    private fun pushWithRetry(
        baseRevision: Int,
        payload: SyncPayload,
        ciphertext: String,
        localStorages: List<Pair<Int, SyncStorageRecord>>,
        localSignAll: String,
        adminToken: String,
        mode: SyncMode,
        key: ByteArray
    ): Pair<Int, SyncPayload> {
        val (code, body) = workerRequest(
            _state.value.serverUrl,
            "PUT",
            "/v1/sync",
            JSONObject().apply {
                put("base_revision", baseRevision)
                put("ciphertext", ciphertext)
                put("device_name", deviceDisplayName)
            },
            token
        )
        if (code == 401) {
            clearSession()
            error("云同步登录已过期，请重新登录")
        }
        if (code == 200) {
            return JSONObject(body).getInt("revision") to payload
        }
        if (code == 409) {
            val latest = JSONObject(body).getJSONObject("latest")
            val latestRev = latest.getInt("revision")
            val latestCipher = latest.optString("ciphertext", "")
            val latestPayload = if (latestCipher.isNotEmpty()) runCatching { decryptPayload(latestCipher, key) }.getOrNull() else null
            val now = System.currentTimeMillis() / 1000L
            val retried = if (mode == SyncMode.PUSH_FORCE || latestPayload == null) {
                val pushSettings = mutableMapOf("sign_all" to localSignAll)
                injectLocalLibrarySettings(pushSettings)
                SyncPayload(1, now, deviceDisplayName, localStorages.map { it.second }, deletedMounts.toMap(), pushSettings, playbackProgress.toMap())
            } else {
                val m = mergePayloads(localStorages.map { it.second }, localSignAll, deletedMounts, playbackProgress, latestPayload, now)
                applyStoragesToLocal(m.storages, localStorages, adminToken)
                m
            }
            val newCipher = encryptPayload(retried, key)
            val (code2, body2) = workerRequest(
                _state.value.serverUrl,
                "PUT",
                "/v1/sync",
                JSONObject().apply {
                    put("base_revision", latestRev)
                    put("ciphertext", newCipher)
                    put("device_name", deviceDisplayName)
                },
                token
            )
            if (code2 == 200) return JSONObject(body2).getInt("revision") to retried
        }
        error(extractError(body) ?: "上传云端快照失败（HTTP $code）")
    }

    private fun mergePayloads(
        localStorages: List<SyncStorageRecord>,
        localSignAll: String,
        localDeleted: Map<String, Long>,
        localProgress: Map<String, PlaybackProgressEntry>,
        remote: SyncPayload?,
        now: Long
    ): SyncPayload {
        if (remote == null) {
            val initSettings = mutableMapOf("sign_all" to localSignAll)
            injectLocalLibrarySettings(initSettings)
            return SyncPayload(1, now, deviceDisplayName, localStorages, localDeleted, initSettings, localProgress)
        }
        val mergedDeleted = localDeleted.toMutableMap()
        remote.deletedMounts.forEach { (path, ts) ->
            mergedDeleted[path] = maxOf(mergedDeleted[path] ?: 0L, ts)
        }

        val localMap = localStorages.associateBy { it.mountPath }
        val remoteMap = remote.storages.associateBy { it.mountPath }
        val mergedStorages = mutableListOf<SyncStorageRecord>()
        for (path in (localMap.keys + remoteMap.keys).sorted()) {
            val l = localMap[path]
            val r = remoteMap[path]
            val delTs = mergedDeleted[path] ?: 0L
            val winner = when {
                l != null && r != null -> if (l.modifiedTs >= r.modifiedTs) l else r
                l != null -> if (delTs > l.modifiedTs) null else l
                r != null -> if (delTs > r.modifiedTs) null else r
                else -> null
            }
            if (winner != null && winner.modifiedTs >= delTs) {
                mergedStorages.add(winner)
                if (winner.modifiedTs > delTs) mergedDeleted.remove(path)
            }
        }

        val mergedSettings = remote.settings.toMutableMap()
        if (!mergedSettings.containsKey("sign_all")) mergedSettings["sign_all"] = localSignAll
        val remoteLibTs = remote.settings["library_folders_ts"]?.toLongOrNull() ?: 0L
        if (libraryFoldersUpdatedAt > remoteLibTs) {
            mergedSettings["library_folders"] = JSONArray(libraryFolders).toString()
            mergedSettings["library_folders_ts"] = libraryFoldersUpdatedAt.toString()
        } else if (remoteLibTs > libraryFoldersUpdatedAt && remote.settings.containsKey("library_folders")) {
            mergedSettings["library_folders"] = remote.settings["library_folders"] ?: "[]"
            mergedSettings["library_folders_ts"] = remoteLibTs.toString()
        } else if (!mergedSettings.containsKey("library_folders") && libraryFolders.isNotEmpty()) {
            mergedSettings["library_folders"] = JSONArray(libraryFolders).toString()
            mergedSettings["library_folders_ts"] = libraryFoldersUpdatedAt.toString()
        }
        val remoteOvTs = remote.settings["media_overrides_ts"]?.toLongOrNull() ?: 0L
        if (mediaOverridesUpdatedAt > remoteOvTs) {
            mergedSettings["media_overrides"] = encodeMediaOverridesJson(mediaOverrides)
            mergedSettings["media_overrides_ts"] = mediaOverridesUpdatedAt.toString()
        } else if (remoteOvTs > mediaOverridesUpdatedAt && remote.settings.containsKey("media_overrides")) {
            mergedSettings["media_overrides"] = remote.settings["media_overrides"] ?: "{}"
            mergedSettings["media_overrides_ts"] = remoteOvTs.toString()
        } else if (!mergedSettings.containsKey("media_overrides") && mediaOverrides.isNotEmpty()) {
            mergedSettings["media_overrides"] = encodeMediaOverridesJson(mediaOverrides)
            mergedSettings["media_overrides_ts"] = mediaOverridesUpdatedAt.toString()
        }

        val mergedProgress = localProgress.toMutableMap()
        remote.playbackProgress.forEach { (path, entry) ->
            if (entry.duration > 0.0) {
                val existing = mergedProgress[path]
                if (existing == null || entry.updatedAt > existing.updatedAt) {
                    mergedProgress[path] = entry
                }
            }
        }
        return SyncPayload(1, now, deviceDisplayName, mergedStorages, mergedDeleted, mergedSettings, mergedProgress)
    }

    private fun payloadsEquivalent(a: SyncPayload, b: SyncPayload): Boolean {
        val sa = a.storages.sortedBy { it.mountPath }.map { it.contentSignature() }
        val sb = b.storages.sortedBy { it.mountPath }.map { it.contentSignature() }
        return sa == sb && a.deletedMounts == b.deletedMounts && a.settings == b.settings && a.playbackProgress == b.playbackProgress
    }

    private fun fetchLocalStorages(adminToken: String): List<Pair<Int, SyncStorageRecord>> {
        val resp = OpenListClient.getJson("admin/storage/list", adminToken)
        val arr = resp.optJSONObject("data")?.optJSONArray("content") ?: JSONArray()
        val now = System.currentTimeMillis() / 1000L
        return List(arr.length()) { i ->
            val o = arr.getJSONObject(i)
            val ts = runCatching { Instant.parse(o.optString("modified")).epochSecond }.getOrDefault(now)
            val rec = SyncStorageRecord.fromJson(o, ts)
            o.getInt("id") to rec
        }
    }

    private fun applyStoragesToLocal(
        desired: List<SyncStorageRecord>,
        current: List<Pair<Int, SyncStorageRecord>>,
        adminToken: String
    ): Boolean {
        val currentByPath = current.associateBy { it.second.mountPath }
        val desiredPaths = desired.map { it.mountPath }.toSet()
        var mutated = false

        for ((id, rec) in current) {
            if (!desiredPaths.contains(rec.mountPath)) {
                if (runCatching { OpenListClient.postJson("admin/storage/delete?id=$id", JSONObject(), adminToken) }.isSuccess) {
                    mutated = true
                }
            }
        }
        for (target in desired) {
            val existing = currentByPath[target.mountPath]
            if (existing != null) {
                val (id, oldRec) = existing
                if (oldRec.contentSignature() != target.contentSignature()) {
                    if (runCatching { OpenListClient.postJson("admin/storage/update", target.toOpenListPayload(id), adminToken) }.isSuccess) {
                        mutated = true
                    }
                    if (oldRec.disabled != target.disabled) {
                        val action = if (target.disabled) "disable" else "enable"
                        if (runCatching { OpenListClient.postJson("admin/storage/$action?id=$id", JSONObject(), adminToken) }.isSuccess) {
                            mutated = true
                        }
                    }
                }
            } else {
                if (runCatching { OpenListClient.postJson("admin/storage/create", target.toOpenListPayload(0), adminToken) }.isSuccess) {
                    mutated = true
                }
            }
        }
        return mutated
    }

    private fun fetchLocalSetting(key: String, adminToken: String): String? = runCatching {
        val encoded = URLEncoder.encode(key, "UTF-8")
        OpenListClient.getJson("admin/setting/get?key=$encoded", adminToken).optJSONObject("data")?.optString("value")
    }.getOrNull()

    private fun saveLocalSetting(key: String, value: String, adminToken: String) {
        runCatching {
            val encoded = URLEncoder.encode(key, "UTF-8")
            val item = OpenListClient.getJson("admin/setting/get?key=$encoded", adminToken).getJSONObject("data")
            item.put("value", value)
            val arr = JSONArray().put(item)
            val conn = (URL("${OpenListConstants.ORIGIN}/api/admin/setting/save").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 15000
                readTimeout = 15000
                doOutput = true
                setRequestProperty("Content-Type", "application/json")
                setRequestProperty("Authorization", adminToken)
            }
            try {
                conn.outputStream.use { it.write(arr.toString().toByteArray(Charsets.UTF_8)) }
                conn.responseCode
            } finally {
                conn.disconnect()
            }
        }
    }

    private data class RemoteSnap(val revision: Int, val ciphertext: String)

    private fun fetchRemoteSnapshot(): RemoteSnap {
        val (code, body) = workerRequest(_state.value.serverUrl, "GET", "/v1/sync", null, token)
        if (code == 401) {
            clearSession()
            error("云同步登录已过期，请重新登录")
        }
        if (code != 200) error(extractError(body) ?: "获取云端快照失败（HTTP $code）")
        val json = JSONObject(body)
        return RemoteSnap(json.getInt("revision"), json.optString("ciphertext", ""))
    }

    private fun workerRequest(baseUrl: String, method: String, path: String, body: JSONObject?, bearer: String?): Pair<Int, String> {
        val conn = (URL(normalizeServerUrl(baseUrl) + path).openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 20000
            readTimeout = 25000
            setRequestProperty("Content-Type", "application/json")
            if (!bearer.isNullOrEmpty()) setRequestProperty("Authorization", "Bearer $bearer")
            if (body != null) {
                doOutput = true
            }
        }
        try {
            if (body != null) {
                conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() } ?: ""
            return code to text
        } finally {
            conn.disconnect()
        }
    }

    private fun normalizeServerUrl(raw: String): String {
        var trimmed = raw.trim().trimEnd('/')
        if (!trimmed.startsWith("http://") && !trimmed.startsWith("https://")) {
            trimmed = "https://$trimmed"
        }
        return trimmed
    }

    private fun extractError(body: String): String? = runCatching {
        val o = JSONObject(body)
        o.optString("message").ifBlank { o.optString("error").ifBlank { null } }
    }.getOrNull()

    private fun saveSession(serverUrl: String, email: String, token: String, encKey: ByteArray) {
        prefs.edit()
            .putString("server_url", serverUrl)
            .putString("email", email)
            .putString("token", token)
            .putString("enc_key", Base64.encodeToString(encKey, Base64.NO_WRAP))
            .apply()
    }

    private fun loadPersistedSession() {
        var url = prefs.getString("server_url", null) ?: DEFAULT_SERVER_URL
        var mail = prefs.getString("email", null)
        var tok = prefs.getString("token", null)
        var keyB64 = prefs.getString("enc_key", null)

        if ((mail == null || tok == null || keyB64 == null) && !logoutMarkerFile.exists()) {
            runCatching {
                val raw = appContext.assets.open("seed/sync_session.json").bufferedReader().use { it.readText() }
                val seed = JSONObject(raw)
                val sUrl = seed.optString("serverURL", DEFAULT_SERVER_URL)
                val sMail = seed.optString("email", "")
                val sTok = seed.optString("token", "")
                val sKey = seed.optString("encKeyBase64", "")
                val sBytes = Base64.decode(sKey, Base64.DEFAULT)
                if (sMail.isNotEmpty() && sTok.isNotEmpty() && sBytes.size == 32) {
                    saveSession(sUrl, sMail, sTok, sBytes)
                    url = sUrl
                    mail = sMail
                    tok = sTok
                    keyB64 = sKey
                }
            }
        }

        val finalMail = mail ?: return
        val finalTok = tok ?: return
        val finalKeyB64 = keyB64 ?: return
        val keyBytes = runCatching { Base64.decode(finalKeyB64, Base64.DEFAULT) }.getOrNull() ?: return
        if (keyBytes.size != 32 || finalTok.isEmpty()) return

        token = finalTok
        encKey = keyBytes
        _state.value = _state.value.copy(
            isSignedIn = true,
            email = finalMail,
            serverUrl = url,
            statusMessage = if (_state.value.lastRevision > 0) "已连接 (#${_state.value.lastRevision})" else "已连接云同步"
        )
    }

    private fun loadPersistedState() {
        if (!stateFile.exists()) return
        runCatching {
            val o = JSONObject(stateFile.readText())
            val rev = o.optInt("last_revision", 0)
            val syncTs = if (o.has("last_sync_time") && !o.isNull("last_sync_time")) o.optLong("last_sync_time") else null
            val mountsArr = o.optJSONArray("known_mounts") ?: JSONArray()
            knownMounts = MutableList(mountsArr.length()) { i -> mountsArr.getString(i) }
            val delObj = o.optJSONObject("deleted_mounts") ?: JSONObject()
            deletedMounts = mutableMapOf<String, Long>().apply {
                delObj.keys().forEach { k -> put(k, delObj.optLong(k, 0L)) }
            }
            val progObj = o.optJSONObject("playback_progress") ?: JSONObject()
            playbackProgress = mutableMapOf<String, PlaybackProgressEntry>().apply {
                progObj.keys().forEach { k -> put(k, PlaybackProgressEntry.fromJson(progObj.getJSONObject(k))) }
            }
            val libArr = o.optJSONArray("library_folders")
            libraryFolders = if (libArr != null) {
                MutableList(libArr.length()) { i -> normalizeLibraryPath(libArr.optString(i, "")) }
                    .filter { it != "/" }
                    .distinct()
                    .toMutableList()
            } else {
                mutableListOf()
            }
            libraryFoldersUpdatedAt = o.optLong("library_folders_ts", 0L)
            mediaOverrides = (decodeMediaOverridesJson(o.optString("media_overrides", "")) ?: emptyMap()).toMutableMap()
            mediaOverridesUpdatedAt = o.optLong("media_overrides_ts", 0L)
            _state.value = _state.value.copy(
                lastRevision = rev,
                lastSyncTimeSec = syncTs,
                playbackProgress = playbackProgress.toMap(),
                libraryFolders = libraryFolders.toList(),
                mediaOverrides = mediaOverrides.toMap()
            )
        }
    }

    private fun savePersistedState(revision: Int, syncTimeSec: Long?) {
        runCatching {
            stateFile.parentFile?.mkdirs()
            val o = JSONObject().apply {
                put("last_revision", revision)
                if (syncTimeSec != null) put("last_sync_time", syncTimeSec)
                put("known_mounts", JSONArray(knownMounts))
                put("deleted_mounts", JSONObject().apply { deletedMounts.forEach { (k, v) -> put(k, v) } })
                put("playback_progress", JSONObject().apply { playbackProgress.forEach { (k, v) -> put(k, v.toJson()) } })
                put("library_folders", JSONArray(libraryFolders))
                put("library_folders_ts", libraryFoldersUpdatedAt)
                put("media_overrides", encodeMediaOverridesJson(mediaOverrides))
                put("media_overrides_ts", mediaOverridesUpdatedAt)
            }
            stateFile.writeText(o.toString())
        }
    }

    companion object {
        const val DEFAULT_SERVER_URL = "https://openlist.ihtw.me"

        @Volatile
        private var instance: CloudSyncManager? = null

        fun get(context: Context): CloudSyncManager {
            return instance ?: synchronized(this) {
                instance ?: CloudSyncManager(context.applicationContext).also { instance = it }
            }
        }

        fun deriveKeys(email: String, password: String): Pair<String, ByteArray> {
            val norm = email.trim().lowercase()
            val authBytes = pbkdf2(password, "openlist-sync:auth:v1:$norm", 100_000, 256)
            val encBytes = pbkdf2(password, "openlist-sync:enc:v1:$norm", 100_000, 256)
            val authHex = authBytes.joinToString("") { "%02x".format(it) }
            return authHex to encBytes
        }

        private fun pbkdf2(password: String, salt: String, iterations: Int, bits: Int): ByteArray {
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            val spec = PBEKeySpec(password.toCharArray(), salt.toByteArray(Charsets.UTF_8), iterations, bits)
            return factory.generateSecret(spec).encoded
        }

        fun encryptPayload(payload: SyncPayload, encKey: ByteArray): String {
            val iv = ByteArray(12)
            SecureRandom().nextBytes(iv)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(encKey, "AES"), GCMParameterSpec(128, iv))
            val encryptedWithTag = cipher.doFinal(payload.toJson().toString().toByteArray(Charsets.UTF_8))
            val combined = ByteArray(iv.size + encryptedWithTag.size)
            System.arraycopy(iv, 0, combined, 0, iv.size)
            System.arraycopy(encryptedWithTag, 0, combined, iv.size, encryptedWithTag.size)
            return Base64.encodeToString(combined, Base64.NO_WRAP)
        }

        fun decryptPayload(base64: String, encKey: ByteArray): SyncPayload {
            val combined = Base64.decode(base64, Base64.DEFAULT)
            require(combined.size > 28) { "密文长度无效" }
            val iv = combined.copyOfRange(0, 12)
            val ctAndTag = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(encKey, "AES"), GCMParameterSpec(128, iv))
            val plain = String(cipher.doFinal(ctAndTag), Charsets.UTF_8)
            return SyncPayload.fromJson(JSONObject(plain))
        }
    }
}
