using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace OpenListWindows.Services;

public sealed class AppPaths
{
    public string RootDir { get; }
    public string DataDir { get; }
    public string SubtitleCacheDir { get; }
    public string PosterCacheDir { get; }
    public string SyncSessionFile { get; }
    public string SyncStateFile { get; }
    public string MetaCacheFile { get; }
    public string AdminPasswordDpapiFile { get; }
    public string AdminPasswordPlainFile { get; }
    public string AppBaseDir { get; }

    public AppPaths()
    {
        AppBaseDir = AppContext.BaseDirectory.TrimEnd(Path.DirectorySeparatorChar, Path.AltDirectorySeparatorChar);
        if (File.Exists(Path.Combine(AppBaseDir, "portable.mode")) || Directory.Exists(Path.Combine(AppBaseDir, "data")))
        {
            RootDir = AppBaseDir;
        }
        else
        {
            var parentDir = Directory.GetParent(AppBaseDir)?.FullName;
            if (!string.IsNullOrEmpty(parentDir) && Directory.Exists(Path.Combine(parentDir, "data")))
            {
                RootDir = parentDir;
            }
            else
            {
                var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                RootDir = Path.Combine(localApp, "OpenList");
            }
        }
        DataDir = Path.Combine(RootDir, "data");
        SubtitleCacheDir = Path.Combine(RootDir, "cache", "subtitles");
        PosterCacheDir = Path.Combine(RootDir, "cache", "posters");
        SyncSessionFile = Path.Combine(RootDir, "sync_session.json");
        SyncStateFile = Path.Combine(RootDir, "sync_state.json");
        MetaCacheFile = Path.Combine(RootDir, "media_meta_cache_v4.json");
        AdminPasswordDpapiFile = Path.Combine(RootDir, "admin_password.dpapi");
        AdminPasswordPlainFile = Path.Combine(RootDir, "admin_password.txt");
    }

    public string OpenListExePath
    {
        get
        {
            var local = Path.Combine(AppBaseDir, "runtime", "openlist.exe");
            if (File.Exists(local)) return local;
            return Path.Combine(RootDir, "app", "runtime", "openlist.exe");
        }
    }

    public string MpvExePath
    {
        get
        {
            var local = Path.Combine(AppBaseDir, "runtime", "mpv", "mpv.exe");
            if (File.Exists(local)) return local;
            return Path.Combine(RootDir, "app", "runtime", "mpv", "mpv.exe");
        }
    }

    public void EnsureDirectories()
    {
        Directory.CreateDirectory(RootDir);
        Directory.CreateDirectory(DataDir);
        Directory.CreateDirectory(SubtitleCacheDir);
        Directory.CreateDirectory(PosterCacheDir);
    }
}

public sealed class OpenListEntry
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("is_dir")] public bool IsDir { get; set; }
    [JsonPropertyName("modified")] public string? Modified { get; set; }
    [JsonPropertyName("thumb")] public string? Thumb { get; set; }
    [JsonPropertyName("type")] public int Type { get; set; }
}

public sealed class OpenListFileDetails
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("size")] public long Size { get; set; }
    [JsonPropertyName("is_dir")] public bool IsDir { get; set; }
    [JsonPropertyName("sign")] public string? Sign { get; set; }
    [JsonPropertyName("raw_url")] public string? RawUrl { get; set; }
    [JsonPropertyName("related")] public List<OpenListEntry>? Related { get; set; }
}

public sealed class OpenListBackendService
{
    public const string Origin = "http://127.0.0.1:5244";
    public static readonly HashSet<string> VideoExtensions = new(StringComparer.OrdinalIgnoreCase)
    {
        ".mkv", ".mp4", ".avi", ".mov", ".rmvb", ".webm", ".flv", ".m3u8",
        ".m4v", ".ts", ".m2ts", ".mpg", ".mpeg", ".wmv", ".iso"
    };

    private readonly AppPaths _paths;
    private readonly HttpClient _http;
    private readonly SemaphoreSlim _startLock = new(1, 1);
    private Process? _backendProcess;
    private string? _cachedAdminToken;

    public bool IsReady { get; private set; }
    public string? LastError { get; private set; }

    public OpenListBackendService(AppPaths paths)
    {
        _paths = paths;
        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
    }

    public static bool IsVideo(string name)
    {
        var ext = Path.GetExtension(name);
        return !string.IsNullOrEmpty(ext) && VideoExtensions.Contains(ext);
    }

    public string? ReadAdminPassword()
    {
        try
        {
            if (File.Exists(_paths.AdminPasswordPlainFile))
            {
                var plain = File.ReadAllText(_paths.AdminPasswordPlainFile, Encoding.UTF8).Trim();
                if (!string.IsNullOrEmpty(plain))
                {
                    SaveAdminPassword(plain);
                    try { File.Delete(_paths.AdminPasswordPlainFile); } catch { }
                    return plain;
                }
            }

            if (File.Exists(_paths.AdminPasswordDpapiFile))
            {
                var enc = File.ReadAllBytes(_paths.AdminPasswordDpapiFile);
                var dec = ProtectedData.Unprotect(enc, null, DataProtectionScope.CurrentUser);
                return Encoding.UTF8.GetString(dec).Trim();
            }
        }
        catch { }
        return null;
    }

    public void SaveAdminPassword(string password)
    {
        var bytes = Encoding.UTF8.GetBytes(password.Trim());
        var enc = ProtectedData.Protect(bytes, null, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(_paths.AdminPasswordDpapiFile, enc);
    }

    public async Task<bool> EnsureRunningAsync()
    {
        if (await IsPortOpenFastAsync(80) && await IsPingHealthyAsync(450))
        {
            IsReady = true;
            LastError = null;
            _ = Task.Run(() => { try { return GetAdminTokenAsync(); } catch { return Task.FromResult(""); } });
            return true;
        }

        await _startLock.WaitAsync();
        try
        {
            if (await IsPortOpenFastAsync(80) && await IsPingHealthyAsync(450))
            {
                IsReady = true;
                LastError = null;
                return true;
            }

            var exe = _paths.OpenListExePath;
            if (!File.Exists(exe))
            {
                LastError = $"未找到 OpenList 内核文件：{exe}";
                return false;
            }

            var psi = new ProcessStartInfo
            {
                FileName = exe,
                Arguments = $"server --data \"{_paths.DataDir}\"",
                WorkingDirectory = _paths.RootDir,
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
            };
            _backendProcess = Process.Start(psi);
            if (_backendProcess != null)
            {
                _backendProcess.OutputDataReceived += (_, _) => { };
                _backendProcess.ErrorDataReceived += (_, _) => { };
                _backendProcess.BeginOutputReadLine();
                _backendProcess.BeginErrorReadLine();
            }

            for (int i = 0; i < 65; i++)
            {
                int delayMs = i < 10 ? 30 : (i < 25 ? 60 : 120);
                await Task.Delay(delayMs);
                if (await IsPingHealthyAsync(400))
                {
                    IsReady = true;
                    LastError = null;
                    _ = Task.Run(() => { try { return GetAdminTokenAsync(); } catch { return Task.FromResult(""); } });
                    return true;
                }
            }

            LastError = "本地 OpenList 内核启动超时（5244 端口未就绪）。";
            return false;
        }
        catch (Exception ex)
        {
            LastError = $"启动 OpenList 内核失败：{ex.Message}";
            return false;
        }
        finally
        {
            _startLock.Release();
        }
    }

    private static async Task<bool> IsPortOpenFastAsync(int timeoutMs = 80)
    {
        try
        {
            using var client = new TcpClient();
            using var cts = new CancellationTokenSource(timeoutMs);
            await client.ConnectAsync("127.0.0.1", 5244, cts.Token);
            return client.Connected;
        }
        catch
        {
            return false;
        }
    }

    private async Task<bool> IsPingHealthyAsync(int timeoutMs = 400)
    {
        try
        {
            using var cts = new CancellationTokenSource(timeoutMs);
            using var resp = await _http.GetAsync($"{Origin}/ping", cts.Token);
            return resp.IsSuccessStatusCode;
        }
        catch
        {
            return false;
        }
    }

    public void StopManagedBackend()
    {
        try
        {
            if (_backendProcess != null && !_backendProcess.HasExited)
            {
                _backendProcess.Kill(entireProcessTree: true);
                _backendProcess.WaitForExit(3000);
            }
        }
        catch { }
        _backendProcess = null;
    }

    public async Task<bool> IsHealthyAsync()
    {
        try
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(2));
            using var resp = await _http.GetAsync($"{Origin}/ping", cts.Token);
            if (resp.IsSuccessStatusCode) return true;
            using var rootResp = await _http.GetAsync($"{Origin}/", cts.Token);
            return (int)rootResp.StatusCode < 500;
        }
        catch
        {
            return false;
        }
    }

    public async Task<string> GetAdminTokenAsync(bool forceRefresh = false)
    {
        if (!forceRefresh && !string.IsNullOrEmpty(_cachedAdminToken))
            return _cachedAdminToken;

        await EnsureRunningAsync();
        var password = ReadAdminPassword();
        if (string.IsNullOrEmpty(password))
            throw new InvalidOperationException("未找到本地 OpenList 管理员密码。");

        var payload = JsonSerializer.Serialize(new { username = "admin", password });
        using var req = new HttpRequestMessage(HttpMethod.Post, $"{Origin}/api/auth/login")
        {
            Content = new StringContent(payload, Encoding.UTF8, "application/json")
        };
        using var resp = await _http.SendAsync(req);
        var text = await resp.Content.ReadAsStringAsync();
        var doc = JsonNode.Parse(text)?.AsObject();
        var code = doc?["code"]?.GetValue<int>() ?? 0;
        var token = doc?["data"]?["token"]?.GetValue<string>();
        if (code != 200 || string.IsNullOrEmpty(token))
            throw new InvalidOperationException($"OpenList 管理员登录失败：{doc?["message"]?.GetValue<string>() ?? text}");

        _cachedAdminToken = token;
        return token;
    }

    public async Task<JsonNode?> ApiPostAsync(string route, object body, bool retryAuth = true)
    {
        var token = await GetAdminTokenAsync();
        var json = JsonSerializer.Serialize(body);
        using var req = new HttpRequestMessage(HttpMethod.Post, $"{Origin}/api/{route}")
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json")
        };
        req.Headers.TryAddWithoutValidation("Authorization", token);

        using var resp = await _http.SendAsync(req);
        var text = await resp.Content.ReadAsStringAsync();
        var node = JsonNode.Parse(text);
        var code = node?["code"]?.GetValue<int>() ?? (int)resp.StatusCode;
        if (code == 401 && retryAuth)
        {
            _cachedAdminToken = null;
            return await ApiPostAsync(route, body, retryAuth: false);
        }
        if (code != 200)
        {
            var msg = node?["message"]?.GetValue<string>() ?? $"HTTP {(int)resp.StatusCode}";
            throw new InvalidOperationException($"OpenList API {route} 失败：{msg}");
        }
        return node?["data"];
    }

    public async Task<JsonNode?> ApiGetAsync(string route, bool retryAuth = true)
    {
        var token = await GetAdminTokenAsync();
        using var req = new HttpRequestMessage(HttpMethod.Get, $"{Origin}/api/{route}");
        req.Headers.TryAddWithoutValidation("Authorization", token);

        using var resp = await _http.SendAsync(req);
        var text = await resp.Content.ReadAsStringAsync();
        var node = JsonNode.Parse(text);
        var code = node?["code"]?.GetValue<int>() ?? (int)resp.StatusCode;
        if (code == 401 && retryAuth)
        {
            _cachedAdminToken = null;
            return await ApiGetAsync(route, retryAuth: false);
        }
        if (code != 200)
        {
            var msg = node?["message"]?.GetValue<string>() ?? $"HTTP {(int)resp.StatusCode}";
            throw new InvalidOperationException($"OpenList API {route} 失败：{msg}");
        }
        return node?["data"];
    }

    public async Task<List<OpenListEntry>> ListDirectoryAsync(string path, bool refresh = false)
    {
        var result = new List<OpenListEntry>();
        int page = 1;
        const int perPage = 200;
        while (true)
        {
            var data = await ApiPostAsync("fs/list", new
            {
                path = string.IsNullOrEmpty(path) ? "/" : path,
                password = "",
                page,
                per_page = perPage,
                refresh = refresh && page == 1
            });
            var content = data?["content"]?.AsArray();
            if (content != null)
            {
                foreach (var item in content)
                {
                    if (item == null) continue;
                    var entry = item.Deserialize<OpenListEntry>();
                    if (entry != null) result.Add(entry);
                }
            }
            var total = data?["total"]?.GetValue<int>() ?? result.Count;
            if (page * perPage >= total || content == null || content.Count == 0) break;
            page++;
        }
        return result;
    }

    public async Task<OpenListFileDetails> GetFileAsync(string path)
    {
        var data = await ApiPostAsync("fs/get", new { path, password = "" });
        return data?.Deserialize<OpenListFileDetails>()
            ?? throw new InvalidOperationException("无法读取文件详情。");
    }

    public async Task<List<JsonObject>> SearchFilesAsync(string keywords, string parent = "/")
    {
        var data = await ApiPostAsync("fs/search", new
        {
            parent = string.IsNullOrEmpty(parent) ? "/" : parent,
            keywords,
            scope = 0,
            page = 1,
            per_page = 80,
            password = ""
        });
        var list = new List<JsonObject>();
        if (data?["content"] is JsonArray arr)
        {
            foreach (var n in arr)
            {
                if (n is JsonObject obj) list.Add(obj);
            }
        }
        return list;
    }

    public static bool Is115Playback(string path, string? rawUrl)
    {
        var p = (path ?? "").Trim().ToLowerInvariant();
        if (p.StartsWith("/115") || p.Contains("/115-")) return true;
        var u = (rawUrl ?? "").ToLowerInvariant();
        return u.Contains("115cdn.net") || u.Contains("115.com");
    }

    public string BuildOriginalUrl(string path, OpenListFileDetails details)
    {
        var is115 = Is115Playback(path, details.RawUrl);
        if (!string.IsNullOrEmpty(details.RawUrl) &&
            Uri.TryCreate(details.RawUrl, UriKind.Absolute, out var rawUri) &&
            rawUri.Scheme == "http" &&
            (rawUri.Host == "127.0.0.1" || rawUri.Host == "localhost") &&
            rawUri.Port == 5244 &&
            (rawUri.AbsolutePath.StartsWith("/p/") || (!is115 && rawUri.AbsolutePath.StartsWith("/d/"))))
        {
            return details.RawUrl;
        }

        var normalized = path.StartsWith('/') ? path : "/" + path;
        var encoded = string.Join("/", normalized.Split('/').Select(Uri.EscapeDataString));
        var route = is115 ? "/p" : "/d";
        var url = $"{Origin}{route}{encoded}";
        if (!string.IsNullOrEmpty(details.Sign))
            url += $"?sign={Uri.EscapeDataString(details.Sign)}";
        return url;
    }

    public HttpClient SharedHttp => _http;
}
