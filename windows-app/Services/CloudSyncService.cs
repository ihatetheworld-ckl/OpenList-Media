using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace OpenListWindows.Services;

public sealed class SyncStorageRecord
{
    [JsonPropertyName("mount_path")] public string MountPath { get; set; } = "";
    [JsonPropertyName("driver")] public string Driver { get; set; } = "";
    [JsonPropertyName("order")] public int Order { get; set; }
    [JsonPropertyName("cache_expiration")] public int CacheExpiration { get; set; } = 30;
    [JsonPropertyName("custom_cache_policies")] public string CustomCachePolicies { get; set; } = "";
    [JsonPropertyName("addition")] public string Addition { get; set; } = "{}";
    [JsonPropertyName("remark")] public string Remark { get; set; } = "";
    [JsonPropertyName("disabled")] public bool Disabled { get; set; }
    [JsonPropertyName("disable_index")] public bool DisableIndex { get; set; }
    [JsonPropertyName("enable_sign")] public bool EnableSign { get; set; }
    [JsonPropertyName("seed_policy")] public string SeedPolicy { get; set; } = "";
    [JsonPropertyName("order_by")] public string OrderBy { get; set; } = "";
    [JsonPropertyName("order_direction")] public string OrderDirection { get; set; } = "";
    [JsonPropertyName("extract_folder")] public string ExtractFolder { get; set; } = "";
    [JsonPropertyName("web_proxy")] public bool WebProxy { get; set; }
    [JsonPropertyName("webdav_policy")] public string WebdavPolicy { get; set; } = "302_redirect";
    [JsonPropertyName("proxy_range")] public bool ProxyRange { get; set; }
    [JsonPropertyName("down_proxy_url")] public string DownProxyUrl { get; set; } = "";
    [JsonPropertyName("disable_proxy_sign")] public bool DisableProxySign { get; set; }
    [JsonPropertyName("modified_ts")] public long ModifiedTs { get; set; }

    public string ContentSignature() => string.Join("\u001F",
        MountPath, Driver, Order, CacheExpiration, CustomCachePolicies, Addition, Remark,
        Disabled, DisableIndex, EnableSign, SeedPolicy, OrderBy, OrderDirection,
        ExtractFolder, WebProxy, WebdavPolicy, ProxyRange, DownProxyUrl, DisableProxySign);
}

public sealed class PlaybackProgressEntry
{
    [JsonPropertyName("position")] public double Position { get; set; }
    [JsonPropertyName("duration")] public double Duration { get; set; }
    [JsonPropertyName("updated_at")] public long UpdatedAt { get; set; }
    [JsonPropertyName("device")] public string Device { get; set; } = "";
}

public sealed class MediaOverride
{
    [JsonPropertyName("media_type")] public string MediaType { get; set; } = "";
    [JsonPropertyName("tmdb_id")] public int TmdbId { get; set; }
}

public sealed class SyncPayload
{
    [JsonPropertyName("schema_version")] public int SchemaVersion { get; set; } = 1;
    [JsonPropertyName("updated_at")] public long UpdatedAt { get; set; }
    [JsonPropertyName("updated_by")] public string UpdatedBy { get; set; } = "";
    [JsonPropertyName("storages")] public List<SyncStorageRecord> Storages { get; set; } = [];
    [JsonPropertyName("deleted_mounts")] public Dictionary<string, long> DeletedMounts { get; set; } = [];
    [JsonPropertyName("settings")] public Dictionary<string, string> Settings { get; set; } = [];
    [JsonPropertyName("playback_progress")] public Dictionary<string, PlaybackProgressEntry> PlaybackProgress { get; set; } = [];
}

public sealed class StoredSyncSession
{
    [JsonPropertyName("serverURL")] public string ServerURL { get; set; } = "https://openlist.ihtw.me";
    [JsonPropertyName("email")] public string Email { get; set; } = "";
    [JsonPropertyName("token")] public string Token { get; set; } = "";
    [JsonPropertyName("encKeyBase64")] public string EncKeyBase64 { get; set; } = "";
}

public sealed class LocalSyncState
{
    [JsonPropertyName("lastRevision")] public int LastRevision { get; set; }
    [JsonPropertyName("knownMounts")] public List<string> KnownMounts { get; set; } = [];
    [JsonPropertyName("deletedMounts")] public Dictionary<string, long> DeletedMounts { get; set; } = [];
    [JsonPropertyName("playbackProgress")] public Dictionary<string, PlaybackProgressEntry> PlaybackProgress { get; set; } = [];
    [JsonPropertyName("deletedPlaybackProgress")] public Dictionary<string, long> DeletedPlaybackProgress { get; set; } = [];
    [JsonPropertyName("lastSyncTime")] public long? LastSyncTime { get; set; }
    [JsonPropertyName("libraryFolders")] public List<string> LibraryFolders { get; set; } = [];
    [JsonPropertyName("libraryFoldersUpdatedAt")] public long LibraryFoldersUpdatedAt { get; set; }
    [JsonPropertyName("mediaOverrides")] public Dictionary<string, MediaOverride> MediaOverrides { get; set; } = [];
    [JsonPropertyName("mediaOverridesUpdatedAt")] public long MediaOverridesUpdatedAt { get; set; }
}

public sealed class CloudSyncService
{
    public const string DefaultServerUrl = "https://openlist.ihtw.me";

    private readonly AppPaths _paths;
    private readonly OpenListBackendService _backend;
    private readonly HttpClient _http;
    private readonly SemaphoreSlim _syncLock = new(1, 1);
    private readonly object _stateLock = new();
    private readonly object _metaLock = new();

    private StoredSyncSession? _session;
    private LocalSyncState _state = new();
    private Dictionary<string, JsonObject> _metaCache = new(StringComparer.Ordinal);

    public bool IsSyncing { get; private set; }
    public int StorageSyncRevision { get; private set; }
    public string StatusMessage { get; private set; } = "未登录云同步";

    public bool IsSignedIn => _session != null && !string.IsNullOrEmpty(_session.Token) && !string.IsNullOrEmpty(_session.EncKeyBase64);
    public string Email => _session?.Email ?? "";
    public string ServerUrl => string.IsNullOrEmpty(_session?.ServerURL) ? DefaultServerUrl : _session!.ServerURL.TrimEnd('/');
    public string BearerToken => _session?.Token ?? "";
    public string DeviceDisplayName => $"Windows ({Environment.MachineName})";

    public CloudSyncService(AppPaths paths, OpenListBackendService backend)
    {
        _paths = paths;
        _backend = backend;
        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(25) };
        LoadSession();
        LoadState();
        LoadMetaCache();
    }

    public object GetStatusSnapshot()
    {
        lock (_stateLock)
        {
            return new
            {
                isSignedIn = IsSignedIn,
                email = Email,
                serverURL = ServerUrl,
                lastRevision = _state.LastRevision,
                storageSyncRevision = StorageSyncRevision,
                lastSyncTime = _state.LastSyncTime,
                isSyncing = IsSyncing,
                statusMessage = StatusMessage,
                libraryFolders = _state.LibraryFolders.ToList(),
                playbackProgress = _state.PlaybackProgress.ToDictionary(k => k.Key, v => v.Value),
                mediaOverrides = _state.MediaOverrides.ToDictionary(k => k.Key, v => v.Value)
            };
        }
    }

    public PlaybackProgressEntry? GetSavedProgress(string path)
    {
        lock (_stateLock)
        {
            return _state.PlaybackProgress.TryGetValue(path, out var entry) ? entry : null;
        }
    }

    public void RecordPlaybackProgress(string path, double position, double duration, bool pushImmediately)
    {
        if (string.IsNullOrWhiteSpace(path) || duration <= 30 || position < 0) return;
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        double storedPos = (duration - position < 30) ? 0 : position;
        lock (_stateLock)
        {
            _state.DeletedPlaybackProgress.Remove(path);
            _state.PlaybackProgress[path] = new PlaybackProgressEntry
            {
                Position = storedPos,
                Duration = duration,
                UpdatedAt = now,
                Device = DeviceDisplayName
            };
            SaveStateUnlocked();
        }
        if (pushImmediately && IsSignedIn)
        {
            _ = Task.Run(() => SyncIfSignedInAsync());
        }
    }

    public void RemovePlaybackProgress(string path)
    {
        if (string.IsNullOrWhiteSpace(path)) return;
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_stateLock)
        {
            _state.PlaybackProgress.Remove(path);
            _state.DeletedPlaybackProgress[path] = now;
            SaveStateUnlocked();
        }
        if (IsSignedIn)
        {
            _ = Task.Run(() => SyncIfSignedInAsync());
        }
    }

    public void ClearAllPlaybackProgress()
    {
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        lock (_stateLock)
        {
            foreach (var key in _state.PlaybackProgress.Keys.ToList())
            {
                _state.DeletedPlaybackProgress[key] = now;
            }
            _state.PlaybackProgress.Clear();
            SaveStateUnlocked();
        }
        if (IsSignedIn)
        {
            _ = Task.Run(() => SyncIfSignedInAsync());
        }
    }

    public void SetLibraryFolders(List<string> folders)
    {
        var normalized = folders.Select(NormalizePath).Where(p => !string.IsNullOrEmpty(p)).Distinct().ToList();
        lock (_stateLock)
        {
            _state.LibraryFolders = normalized;
            _state.LibraryFoldersUpdatedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            SaveStateUnlocked();
        }
        if (IsSignedIn) _ = Task.Run(() => SyncIfSignedInAsync());
    }

    public void SetMediaOverride(string path, string mediaType, int tmdbId)
    {
        var norm = NormalizePath(path);
        lock (_stateLock)
        {
            _state.MediaOverrides[norm] = new MediaOverride { MediaType = mediaType, TmdbId = tmdbId };
            _state.MediaOverridesUpdatedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
            SaveStateUnlocked();
        }
        if (IsSignedIn) _ = Task.Run(() => SyncIfSignedInAsync());
    }

    public async Task LoginAsync(string serverUrl, string email, string password, bool register)
    {
        var cleanUrl = NormalizeServerUrl(serverUrl);
        var normEmail = email.Trim().ToLowerInvariant();
        var (authHex, encKey) = DeriveKeys(normEmail, password);
        var route = register ? "/v1/auth/register" : "/v1/auth/login";
        var (status, body) = await WorkerRequestAsync(cleanUrl, HttpMethod.Post, route, new
        {
            email = normEmail,
            auth_key = authHex,
            device_name = DeviceDisplayName,
            platform = "windows"
        }, bearer: null);

        if (status < 200 || status >= 300)
            throw new InvalidOperationException(ExtractWorkerError(body) ?? $"登录失败（HTTP {status}）");

        var obj = JsonNode.Parse(body)?.AsObject();
        var token = obj?["token"]?.GetValue<string>();
        if (string.IsNullOrEmpty(token))
            throw new InvalidOperationException("云同步响应缺少登录令牌。");

        _session = new StoredSyncSession
        {
            ServerURL = cleanUrl,
            Email = normEmail,
            Token = token,
            EncKeyBase64 = Convert.ToBase64String(encKey)
        };
        SaveSession();
        StatusMessage = $"已登录：{normEmail}";
        await SyncNowAsync();
    }

    public void Logout()
    {
        _session = null;
        try { if (File.Exists(_paths.SyncSessionFile)) File.Delete(_paths.SyncSessionFile); } catch { }
        StatusMessage = "已退出云同步";
    }

    public async Task SyncIfSignedInAsync()
    {
        if (!IsSignedIn) return;
        try { await SyncNowAsync(); } catch { }
    }

    public async Task SyncNowAsync()
    {
        if (!IsSignedIn || _session == null) return;
        if (!await _syncLock.WaitAsync(0)) return;

        IsSyncing = true;
        StatusMessage = "正在与云端同步…";
        try
        {
            await _backend.EnsureRunningAsync();
            var encKey = Convert.FromBase64String(_session.EncKeyBase64);

            for (int attempt = 0; attempt < 3; attempt++)
            {
                var (getStatus, getBody) = await WorkerRequestAsync(ServerUrl, HttpMethod.Get, "/v1/sync", null, BearerToken);
                if (getStatus == 401)
                {
                    StatusMessage = "云同步会话已过期，请重新登录";
                    return;
                }
                if (getStatus != 200)
                    throw new InvalidOperationException(ExtractWorkerError(getBody) ?? $"拉取云端快照失败（HTTP {getStatus}）");

                var getObj = JsonNode.Parse(getBody)?.AsObject();
                int remoteRev = getObj?["revision"]?.GetValue<int>() ?? 0;
                string remoteCipher = getObj?["ciphertext"]?.GetValue<string>() ?? "";

                SyncPayload? remotePayload = null;
                if (!string.IsNullOrEmpty(remoteCipher))
                {
                    remotePayload = DecryptPayload(remoteCipher, encKey);
                }

                var localStorages = await FetchLocalStoragesAsync();
                var localSignAll = await FetchLocalSignAllAsync();
                var merged = MergePayload(localStorages, localSignAll, remotePayload);

                var didMutate = await ApplyMergedToLocalAsync(merged, localStorages);

                bool needPush = remotePayload == null || !PayloadsEquivalent(remotePayload, merged);
                int finalRev = remoteRev;
                if (needPush)
                {
                    var cipher = EncryptPayload(merged, encKey);
                    var (putStatus, putBody) = await WorkerRequestAsync(ServerUrl, HttpMethod.Put, "/v1/sync", new
                    {
                        base_revision = remoteRev,
                        ciphertext = cipher,
                        device_name = DeviceDisplayName
                    }, BearerToken);

                    if (putStatus == 409) continue;
                    if (putStatus != 200)
                        throw new InvalidOperationException(ExtractWorkerError(putBody) ?? $"上传云端快照失败（HTTP {putStatus}）");

                    finalRev = JsonNode.Parse(putBody)?["revision"]?.GetValue<int>() ?? (remoteRev + 1);
                }

                List<string> verifiedMounts = merged.Storages.Select(s => s.MountPath).ToList();
                if (didMutate)
                {
                    try
                    {
                        var afterLocal = await FetchLocalStoragesAsync();
                        verifiedMounts = afterLocal.Select(x => x.rec.MountPath).ToList();
                    }
                    catch { }
                    StorageSyncRevision++;
                }

                lock (_stateLock)
                {
                    _state.LastRevision = finalRev;
                    _state.LastSyncTime = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
                    _state.KnownMounts = verifiedMounts;
                    _state.DeletedMounts = merged.DeletedMounts;
                    _state.PlaybackProgress = merged.PlaybackProgress;
                    ApplyMergedSettingsToStateUnlocked(merged.Settings);
                    SaveStateUnlocked();
                }

                StatusMessage = $"已同步（版本 v{finalRev}）";
                return;
            }
        }
        catch (Exception ex)
        {
            StatusMessage = $"同步异常：{ex.Message}";
            throw;
        }
        finally
        {
            IsSyncing = false;
            _syncLock.Release();
        }
    }

    public async Task<JsonArray> GetDevicesAsync()
    {
        if (!IsSignedIn) return [];
        var (status, body) = await WorkerRequestAsync(ServerUrl, HttpMethod.Get, "/v1/devices", null, BearerToken);
        if (status != 200) return [];
        return JsonNode.Parse(body)?["devices"]?.AsArray() ?? [];
    }

    // MARK: - Poster Wall Metadata & Image Cache

    public Dictionary<string, JsonObject> GetAllCachedMetadata()
    {
        lock (_metaLock)
        {
            return new Dictionary<string, JsonObject>(_metaCache, StringComparer.Ordinal);
        }
    }

    public async Task<JsonObject?> ScrapeItemAsync(string path, string name, bool isDir, List<string> children, bool force, string? parentName = null, string? parentType = null, int? parentCollectionId = null)
    {
        var norm = NormalizePath(path);
        if (!force)
        {
            lock (_metaLock)
            {
                if (_metaCache.TryGetValue(norm, out var existing))
                    return existing;
            }
        }
        if (!IsSignedIn) return null;

        var body = new Dictionary<string, object?>
        {
            ["name"] = name,
            ["is_dir"] = isDir,
            ["children"] = children.Take(8).ToList(),
            ["force"] = force
        };
        if (!string.IsNullOrEmpty(parentName)) body["parent_name"] = parentName;
        if (!string.IsNullOrEmpty(parentType)) body["parent_type"] = parentType;
        if (parentCollectionId is > 0) body["parent_collection_id"] = parentCollectionId;

        lock (_stateLock)
        {
            if (_state.MediaOverrides.TryGetValue(norm, out var ov))
            {
                body["override"] = new { media_type = ov.MediaType, tmdb_id = ov.TmdbId };
            }
        }

        var (status, respBody) = await WorkerRequestAsync(ServerUrl, HttpMethod.Post, "/v1/meta/scrape", body, BearerToken);
        if (status < 200 || status >= 300) return null;
        if (JsonNode.Parse(respBody) is JsonObject meta)
        {
            lock (_metaLock)
            {
                _metaCache[norm] = meta;
                SaveMetaCacheUnlocked();
            }
            return meta;
        }
        return null;
    }

    public async Task<JsonArray> SearchMetadataAsync(string query)
    {
        if (!IsSignedIn || string.IsNullOrWhiteSpace(query)) return [];
        var (status, respBody) = await WorkerRequestAsync(ServerUrl, HttpMethod.Get, $"/v1/meta/search?q={Uri.EscapeDataString(query.Trim())}", null, BearerToken);
        if (status < 200 || status >= 300) return [];
        return JsonNode.Parse(respBody)?["results"]?.AsArray() ?? [];
    }

    public async Task<JsonObject?> RematchMetadataAsync(string path, string mediaType, int tmdbId)
    {
        var norm = NormalizePath(path);
        SetMediaOverride(norm, mediaType, tmdbId);
        var (status, respBody) = await WorkerRequestAsync(ServerUrl, HttpMethod.Get, $"/v1/meta/detail?type={Uri.EscapeDataString(mediaType)}&id={tmdbId}", null, BearerToken);
        if (status < 200 || status >= 300) return null;
        if (JsonNode.Parse(respBody) is JsonObject meta)
        {
            lock (_metaLock)
            {
                _metaCache[norm] = meta;
                SaveMetaCacheUnlocked();
            }
            return meta;
        }
        return null;
    }

    public async Task<(byte[] bytes, string contentType)?> GetCachedPosterAsync(string relativePath)
    {
        var trimmed = relativePath.Trim();
        if (string.IsNullOrEmpty(trimmed)) return null;

        var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(trimmed))).ToLowerInvariant();
        var cachePath = Path.Combine(_paths.PosterCacheDir, $"{hash}.img");
        if (File.Exists(cachePath))
        {
            return (await File.ReadAllBytesAsync(cachePath), "image/jpeg");
        }

        var url = trimmed.StartsWith("http", StringComparison.OrdinalIgnoreCase)
            ? trimmed
            : $"{ServerUrl}{(trimmed.StartsWith('/') ? "" : "/")}{trimmed}";

        try
        {
            using var resp = await _http.GetAsync(url);
            if (!resp.IsSuccessStatusCode) return null;
            var bytes = await resp.Content.ReadAsByteArrayAsync();
            if (bytes.Length == 0) return null;
            var ct = resp.Content.Headers.ContentType?.MediaType ?? "image/jpeg";
            await File.WriteAllBytesAsync(cachePath, bytes);
            return (bytes, ct);
        }
        catch
        {
            return null;
        }
    }

    // MARK: - Internal Merge & Local Storage Helpers

    private async Task<List<(int id, SyncStorageRecord rec)>> FetchLocalStoragesAsync()
    {
        var data = await _backend.ApiGetAsync("admin/storage/list");
        var list = new List<(int, SyncStorageRecord)>();
        if (data?["content"] is JsonArray arr)
        {
            foreach (var n in arr)
            {
                if (n is not JsonObject obj) continue;
                int id = obj["id"]?.GetValue<int>() ?? 0;
                var rec = new SyncStorageRecord
                {
                    MountPath = obj["mount_path"]?.GetValue<string>() ?? "",
                    Driver = obj["driver"]?.GetValue<string>() ?? "",
                    Order = obj["order"]?.GetValue<int>() ?? 0,
                    CacheExpiration = obj["cache_expiration"]?.GetValue<int>() ?? 30,
                    CustomCachePolicies = obj["custom_cache_policies"]?.GetValue<string>() ?? "",
                    Addition = obj["addition"]?.GetValue<string>() ?? "{}",
                    Remark = obj["remark"]?.GetValue<string>() ?? "",
                    Disabled = obj["disabled"]?.GetValue<bool>() ?? false,
                    DisableIndex = obj["disable_index"]?.GetValue<bool>() ?? false,
                    EnableSign = obj["enable_sign"]?.GetValue<bool>() ?? false,
                    SeedPolicy = obj["seed_policy"]?.GetValue<string>() ?? "",
                    OrderBy = obj["order_by"]?.GetValue<string>() ?? "",
                    OrderDirection = obj["order_direction"]?.GetValue<string>() ?? "",
                    ExtractFolder = obj["extract_folder"]?.GetValue<string>() ?? "",
                    WebProxy = obj["web_proxy"]?.GetValue<bool>() ?? false,
                    WebdavPolicy = obj["webdav_policy"]?.GetValue<string>() ?? "302_redirect",
                    ProxyRange = obj["proxy_range"]?.GetValue<bool>() ?? false,
                    DownProxyUrl = obj["down_proxy_url"]?.GetValue<string>() ?? "",
                    DisableProxySign = obj["disable_proxy_sign"]?.GetValue<bool>() ?? false,
                    ModifiedTs = ParseIsoTimestamp(obj["modified"]?.GetValue<string>())
                };
                if (!string.IsNullOrEmpty(rec.MountPath))
                    list.Add((id, rec));
            }
        }
        return list;
    }

    private async Task<string> FetchLocalSignAllAsync()
    {
        try
        {
            var data = await _backend.ApiGetAsync("admin/setting/get?key=sign_all");
            return data?["value"]?.GetValue<string>() ?? "true";
        }
        catch
        {
            return "true";
        }
    }

    private SyncPayload MergePayload(List<(int id, SyncStorageRecord rec)> localItems, string localSignAll, SyncPayload? remote)
    {
        long now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var localStorages = localItems.Select(x => x.rec).ToList();
        Dictionary<string, long> localDeleted;
        Dictionary<string, PlaybackProgressEntry> localProgress;
        Dictionary<string, long> localDeletedProgress;
        List<string> localFolders;
        long localFoldersTs;
        Dictionary<string, MediaOverride> localOverrides;
        long localOverridesTs;

        lock (_stateLock)
        {
            localDeleted = new Dictionary<string, long>(_state.DeletedMounts);
            localProgress = new Dictionary<string, PlaybackProgressEntry>(_state.PlaybackProgress);
            localDeletedProgress = new Dictionary<string, long>(_state.DeletedPlaybackProgress);
            localFolders = [.. _state.LibraryFolders];
            localFoldersTs = _state.LibraryFoldersUpdatedAt;
            localOverrides = new Dictionary<string, MediaOverride>(_state.MediaOverrides);
            localOverridesTs = _state.MediaOverridesUpdatedAt;
        }

        if (remote == null)
        {
            var settings = new Dictionary<string, string> { ["sign_all"] = localSignAll };
            if (localFolders.Count > 0)
            {
                settings["library_folders"] = JsonSerializer.Serialize(localFolders);
                settings["library_folders_ts"] = localFoldersTs.ToString(CultureInfo.InvariantCulture);
            }
            if (localOverrides.Count > 0)
            {
                settings["media_overrides"] = JsonSerializer.Serialize(localOverrides);
                settings["media_overrides_ts"] = localOverridesTs.ToString(CultureInfo.InvariantCulture);
            }
            if (localDeletedProgress.Count > 0)
            {
                settings["deleted_playback_progress"] = JsonSerializer.Serialize(localDeletedProgress);
            }
            return new SyncPayload
            {
                SchemaVersion = 1,
                UpdatedAt = now,
                UpdatedBy = DeviceDisplayName,
                Storages = localStorages,
                DeletedMounts = localDeleted,
                Settings = settings,
                PlaybackProgress = localProgress
            };
        }

        var mergedDeleted = new Dictionary<string, long>(localDeleted);
        foreach (var (k, ts) in remote.DeletedMounts)
            mergedDeleted[k] = Math.Max(mergedDeleted.GetValueOrDefault(k), ts);

        var localMap = localStorages.ToDictionary(s => s.MountPath);
        var remoteMap = remote.Storages.ToDictionary(s => s.MountPath);
        var allPaths = localMap.Keys.Union(remoteMap.Keys).OrderBy(p => p, StringComparer.Ordinal);
        var mergedStorages = new List<SyncStorageRecord>();

        foreach (var p in allPaths)
        {
            localMap.TryGetValue(p, out var lv);
            remoteMap.TryGetValue(p, out var rv);
            long delTs = mergedDeleted.GetValueOrDefault(p);

            SyncStorageRecord? winner = (lv, rv) switch
            {
                (not null, not null) => lv.ModifiedTs >= rv.ModifiedTs ? lv : rv,
                (not null, null) => delTs > lv.ModifiedTs ? null : lv,
                (null, not null) => delTs > rv.ModifiedTs ? null : rv,
                _ => null
            };
            if (winner != null && winner.ModifiedTs >= delTs)
            {
                mergedStorages.Add(winner);
                if (mergedDeleted.ContainsKey(p) && winner.ModifiedTs > delTs)
                    mergedDeleted.Remove(p);
            }
        }

        var mergedSettings = new Dictionary<string, string>(remote.Settings);
        mergedSettings.TryAdd("sign_all", localSignAll);

        long remoteLibTs = long.TryParse(remote.Settings.GetValueOrDefault("library_folders_ts"), out var rl) ? rl : 0;
        if (localFoldersTs > remoteLibTs)
        {
            mergedSettings["library_folders"] = JsonSerializer.Serialize(localFolders);
            mergedSettings["library_folders_ts"] = localFoldersTs.ToString(CultureInfo.InvariantCulture);
        }
        else if (!mergedSettings.ContainsKey("library_folders") && localFolders.Count > 0)
        {
            mergedSettings["library_folders"] = JsonSerializer.Serialize(localFolders);
            mergedSettings["library_folders_ts"] = localFoldersTs.ToString(CultureInfo.InvariantCulture);
        }

        long remoteOvTs = long.TryParse(remote.Settings.GetValueOrDefault("media_overrides_ts"), out var ro) ? ro : 0;
        if (localOverridesTs > remoteOvTs)
        {
            mergedSettings["media_overrides"] = JsonSerializer.Serialize(localOverrides);
            mergedSettings["media_overrides_ts"] = localOverridesTs.ToString(CultureInfo.InvariantCulture);
        }
        else if (!mergedSettings.ContainsKey("media_overrides") && localOverrides.Count > 0)
        {
            mergedSettings["media_overrides"] = JsonSerializer.Serialize(localOverrides);
            mergedSettings["media_overrides_ts"] = localOverridesTs.ToString(CultureInfo.InvariantCulture);
        }

        var mergedDeletedProgress = new Dictionary<string, long>(localDeletedProgress);
        if (remote.Settings.TryGetValue("deleted_playback_progress", out var remoteDelRaw) && !string.IsNullOrEmpty(remoteDelRaw))
        {
            try
            {
                var remoteDel = JsonSerializer.Deserialize<Dictionary<string, long>>(remoteDelRaw);
                if (remoteDel != null)
                {
                    foreach (var (k, ts) in remoteDel)
                        mergedDeletedProgress[k] = Math.Max(mergedDeletedProgress.GetValueOrDefault(k), ts);
                }
            }
            catch { }
        }

        var mergedProgress = new Dictionary<string, PlaybackProgressEntry>(localProgress);
        foreach (var (p, entry) in remote.PlaybackProgress)
        {
            if (entry.Duration <= 0) continue;
            if (!mergedProgress.TryGetValue(p, out var existing) || entry.UpdatedAt > existing.UpdatedAt)
            {
                mergedProgress[p] = entry;
            }
        }
        foreach (var (p, delTs) in mergedDeletedProgress.ToList())
        {
            if (mergedProgress.TryGetValue(p, out var entry))
            {
                if (entry.UpdatedAt <= delTs)
                    mergedProgress.Remove(p);
                else
                    mergedDeletedProgress.Remove(p);
            }
        }
        if (mergedDeletedProgress.Count > 0)
            mergedSettings["deleted_playback_progress"] = JsonSerializer.Serialize(mergedDeletedProgress);
        else
            mergedSettings.Remove("deleted_playback_progress");

        return new SyncPayload
        {
            SchemaVersion = 1,
            UpdatedAt = now,
            UpdatedBy = DeviceDisplayName,
            Storages = mergedStorages,
            DeletedMounts = mergedDeleted,
            Settings = mergedSettings,
            PlaybackProgress = mergedProgress
        };
    }

    private async Task<bool> ApplyMergedToLocalAsync(SyncPayload merged, List<(int id, SyncStorageRecord rec)> localItems)
    {
        var localByPath = localItems.ToDictionary(x => x.rec.MountPath, x => x);
        var mergedPaths = merged.Storages.Select(s => s.MountPath).ToHashSet();
        bool mutated = false;

        foreach (var item in localItems)
        {
            if (!mergedPaths.Contains(item.rec.MountPath))
            {
                try
                {
                    await _backend.ApiPostAsync($"admin/storage/delete?id={item.id}", new { });
                    mutated = true;
                }
                catch { }
            }
        }

        foreach (var target in merged.Storages)
        {
            if (localByPath.TryGetValue(target.MountPath, out var existing))
            {
                if (existing.rec.ContentSignature() != target.ContentSignature())
                {
                    try
                    {
                        await _backend.ApiPostAsync("admin/storage/update", BuildStorageApiBody(target, existing.id));
                        mutated = true;
                    }
                    catch { }
                }
            }
            else
            {
                try
                {
                    await _backend.ApiPostAsync("admin/storage/create", BuildStorageApiBody(target, null));
                    mutated = true;
                }
                catch { }
            }
        }
        return mutated;
    }

    private static Dictionary<string, object?> BuildStorageApiBody(SyncStorageRecord r, int? id)
    {
        var d = new Dictionary<string, object?>
        {
            ["mount_path"] = r.MountPath,
            ["driver"] = r.Driver,
            ["order"] = r.Order,
            ["cache_expiration"] = r.CacheExpiration,
            ["custom_cache_policies"] = r.CustomCachePolicies,
            ["addition"] = r.Addition,
            ["remark"] = r.Remark,
            ["disabled"] = r.Disabled,
            ["disable_index"] = r.DisableIndex,
            ["enable_sign"] = r.EnableSign,
            ["seed_policy"] = r.SeedPolicy,
            ["order_by"] = r.OrderBy,
            ["order_direction"] = r.OrderDirection,
            ["extract_folder"] = r.ExtractFolder,
            ["web_proxy"] = r.WebProxy,
            ["webdav_policy"] = r.WebdavPolicy,
            ["proxy_range"] = r.ProxyRange,
            ["down_proxy_url"] = r.DownProxyUrl,
            ["disable_proxy_sign"] = r.DisableProxySign
        };
        if (id.HasValue) d["id"] = id.Value;
        return d;
    }

    private void ApplyMergedSettingsToStateUnlocked(Dictionary<string, string> settings)
    {
        if (settings.TryGetValue("library_folders", out var lfRaw))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<List<string>>(lfRaw);
                if (parsed != null) _state.LibraryFolders = parsed;
            }
            catch { }
        }
        if (long.TryParse(settings.GetValueOrDefault("library_folders_ts"), out var lts))
            _state.LibraryFoldersUpdatedAt = Math.Max(_state.LibraryFoldersUpdatedAt, lts);

        if (settings.TryGetValue("media_overrides", out var ovRaw))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, MediaOverride>>(ovRaw);
                if (parsed != null) _state.MediaOverrides = parsed;
            }
            catch { }
        }
        if (long.TryParse(settings.GetValueOrDefault("media_overrides_ts"), out var ots))
            _state.MediaOverridesUpdatedAt = Math.Max(_state.MediaOverridesUpdatedAt, ots);

        if (settings.TryGetValue("deleted_playback_progress", out var delRaw) && !string.IsNullOrEmpty(delRaw))
        {
            try
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, long>>(delRaw);
                if (parsed != null)
                {
                    foreach (var (k, ts) in parsed)
                        _state.DeletedPlaybackProgress[k] = Math.Max(_state.DeletedPlaybackProgress.GetValueOrDefault(k), ts);
                }
            }
            catch { }
        }
    }

    private static bool PayloadsEquivalent(SyncPayload a, SyncPayload b)
    {
        var aS = a.Storages.OrderBy(x => x.MountPath).Select(x => x.ContentSignature()).ToList();
        var bS = b.Storages.OrderBy(x => x.MountPath).Select(x => x.ContentSignature()).ToList();
        if (!aS.SequenceEqual(bS)) return false;
        if (a.DeletedMounts.Count != b.DeletedMounts.Count || a.DeletedMounts.Any(kv => b.DeletedMounts.GetValueOrDefault(kv.Key) != kv.Value))
            return false;
        if (a.Settings.Count != b.Settings.Count || a.Settings.Any(kv => b.Settings.GetValueOrDefault(kv.Key) != kv.Value))
            return false;
        if (a.PlaybackProgress.Count != b.PlaybackProgress.Count) return false;
        foreach (var (k, v) in a.PlaybackProgress)
        {
            if (!b.PlaybackProgress.TryGetValue(k, out var bv)) return false;
            if (Math.Abs(v.Position - bv.Position) > 0.5 || Math.Abs(v.Duration - bv.Duration) > 0.5 || v.UpdatedAt != bv.UpdatedAt)
                return false;
        }
        return true;
    }

    // MARK: - Crypto (PBKDF2-HMAC-SHA256 + AES-256-GCM matching CryptoKit combined format)

    public static (string authHex, byte[] encKey) DeriveKeys(string email, string password)
    {
        var norm = email.Trim().ToLowerInvariant();
        var authBytes = Rfc2898DeriveBytes.Pbkdf2(password, Encoding.UTF8.GetBytes($"openlist-sync:auth:v1:{norm}"), 100_000, HashAlgorithmName.SHA256, 32);
        var encBytes = Rfc2898DeriveBytes.Pbkdf2(password, Encoding.UTF8.GetBytes($"openlist-sync:enc:v1:{norm}"), 100_000, HashAlgorithmName.SHA256, 32);
        return (Convert.ToHexString(authBytes).ToLowerInvariant(), encBytes);
    }

    public static string EncryptPayload(SyncPayload payload, byte[] key)
    {
        var plain = JsonSerializer.SerializeToUtf8Bytes(payload);
        var nonce = RandomNumberGenerator.GetBytes(12);
        var cipher = new byte[plain.Length];
        var tag = new byte[16];
        using var gcm = new AesGcm(key, 16);
        gcm.Encrypt(nonce, plain, cipher, tag);

        var combined = new byte[12 + cipher.Length + 16];
        Buffer.BlockCopy(nonce, 0, combined, 0, 12);
        Buffer.BlockCopy(cipher, 0, combined, 12, cipher.Length);
        Buffer.BlockCopy(tag, 0, combined, 12 + cipher.Length, 16);
        return Convert.ToBase64String(combined);
    }

    public static SyncPayload DecryptPayload(string base64, byte[] key)
    {
        var raw = Convert.FromBase64String(base64);
        if (raw.Length < 28) throw new InvalidOperationException("云端密文长度无效。");
        var nonce = raw[..12];
        var tag = raw[^16..];
        var cipher = raw[12..^16];
        var plain = new byte[cipher.Length];
        using var gcm = new AesGcm(key, 16);
        gcm.Decrypt(nonce, cipher, tag, plain);
        return JsonSerializer.Deserialize<SyncPayload>(plain)
            ?? throw new InvalidOperationException("无法解析云端同步载荷。");
    }

    private async Task<(int status, string body)> WorkerRequestAsync(string baseUrl, HttpMethod method, string path, object? body, string? bearer)
    {
        using var req = new HttpRequestMessage(method, NormalizeServerUrl(baseUrl) + path);
        if (!string.IsNullOrEmpty(bearer))
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", bearer);
        if (body != null)
            req.Content = new StringContent(JsonSerializer.Serialize(body), Encoding.UTF8, "application/json");
        using var resp = await _http.SendAsync(req);
        var text = await resp.Content.ReadAsStringAsync();
        return ((int)resp.StatusCode, text);
    }

    private static string NormalizeServerUrl(string raw)
    {
        var s = raw.Trim().TrimEnd('/');
        if (!s.StartsWith("http://", StringComparison.OrdinalIgnoreCase) && !s.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            s = "https://" + s;
        return s;
    }

    public static string NormalizePath(string path)
    {
        var p = path.Trim();
        if (string.IsNullOrEmpty(p)) return "/";
        if (!p.StartsWith('/')) p = "/" + p;
        while (p.Length > 1 && p.EndsWith('/')) p = p[..^1];
        return p;
    }

    private static string? ExtractWorkerError(string json)
    {
        try
        {
            var obj = JsonNode.Parse(json)?.AsObject();
            return obj?["message"]?.GetValue<string>() ?? obj?["error"]?.GetValue<string>();
        }
        catch { return null; }
    }

    private static long ParseIsoTimestamp(string? raw)
    {
        if (string.IsNullOrEmpty(raw)) return DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        if (DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal, out var dto))
            return dto.ToUnixTimeSeconds();
        return DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    }

    private void LoadSession()
    {
        try
        {
            if (File.Exists(_paths.SyncSessionFile))
            {
                _session = JsonSerializer.Deserialize<StoredSyncSession>(File.ReadAllText(_paths.SyncSessionFile, Encoding.UTF8));
                if (IsSignedIn) StatusMessage = $"已登录：{_session!.Email}";
            }
        }
        catch { }
    }

    private void SaveSession()
    {
        if (_session == null) return;
        File.WriteAllText(_paths.SyncSessionFile, JsonSerializer.Serialize(_session, new JsonSerializerOptions { WriteIndented = true }), Encoding.UTF8);
    }

    private void LoadState()
    {
        try
        {
            if (File.Exists(_paths.SyncStateFile))
            {
                _state = JsonSerializer.Deserialize<LocalSyncState>(File.ReadAllText(_paths.SyncStateFile, Encoding.UTF8)) ?? new LocalSyncState();
            }
        }
        catch { }
    }

    private void SaveStateUnlocked()
    {
        try
        {
            File.WriteAllText(_paths.SyncStateFile, JsonSerializer.Serialize(_state), Encoding.UTF8);
        }
        catch { }
    }

    private void LoadMetaCache()
    {
        try
        {
            if (File.Exists(_paths.MetaCacheFile))
            {
                var doc = JsonNode.Parse(File.ReadAllText(_paths.MetaCacheFile, Encoding.UTF8))?.AsObject();
                if (doc != null)
                {
                    foreach (var kv in doc)
                    {
                        if (kv.Value is JsonObject obj)
                            _metaCache[kv.Key] = (JsonObject)obj.DeepClone();
                    }
                }
            }
        }
        catch { }
    }

    private void SaveMetaCacheUnlocked()
    {
        try
        {
            var root = new JsonObject();
            foreach (var (k, v) in _metaCache) root[k] = v.DeepClone();
            File.WriteAllText(_paths.MetaCacheFile, root.ToJsonString(), Encoding.UTF8);
        }
        catch { }
    }
}
