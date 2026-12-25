using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenListWindows.Services;

public sealed class LocalApiBridgeServer
{
    private readonly AppPaths _paths;
    private readonly OpenListBackendService _backend;
    private readonly CloudSyncService _sync;
    private readonly SubtitleNormalizerService _subtitles;
    private readonly MpvPlayerService _player;
    private readonly LanCastService _cast;
    private readonly QuarkQrLoginService _quark;
    private readonly OneOneFiveQrLoginService _oneOneFive;

    private HttpListener? _listener;
    private CancellationTokenSource? _cts;

    public string BaseUrl { get; private set; } = "";

    public LocalApiBridgeServer(
        AppPaths paths,
        OpenListBackendService backend,
        CloudSyncService sync,
        SubtitleNormalizerService subtitles,
        MpvPlayerService player,
        LanCastService cast,
        QuarkQrLoginService quark,
        OneOneFiveQrLoginService oneOneFive)
    {
        _paths = paths;
        _backend = backend;
        _sync = sync;
        _subtitles = subtitles;
        _player = player;
        _cast = cast;
        _quark = quark;
        _oneOneFive = oneOneFive;
    }

    public void Start()
    {
        int port = FindFreePort();
        BaseUrl = $"http://127.0.0.1:{port}";
        _listener = new HttpListener();
        _listener.Prefixes.Add($"{BaseUrl}/");
        _listener.Start();
        _cts = new CancellationTokenSource();
        _ = Task.Run(() => ListenLoopAsync(_listener, _cts.Token));
    }

    public void Stop()
    {
        try { _cts?.Cancel(); } catch { }
        try { _listener?.Stop(); } catch { }
        try { _listener?.Close(); } catch { }
        _listener = null;
    }

    private static int FindFreePort()
    {
        using var sock = new TcpListener(IPAddress.Loopback, 0);
        sock.Start();
        int port = ((IPEndPoint)sock.LocalEndpoint).Port;
        sock.Stop();
        return port;
    }

    private async Task ListenLoopAsync(HttpListener listener, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && listener.IsListening)
        {
            try
            {
                var ctx = await listener.GetContextAsync().WaitAsync(ct);
                _ = Task.Run(() => HandleContextAsync(ctx), ct);
            }
            catch { break; }
        }
    }

    private async Task HandleContextAsync(HttpListenerContext ctx)
    {
        var req = ctx.Request;
        var res = ctx.Response;
        res.Headers.Add("Cache-Control", "no-store");

        try
        {
            var path = req.Url?.AbsolutePath ?? "/";
            if (path.StartsWith("/api/win/", StringComparison.OrdinalIgnoreCase))
            {
                await HandleApiAsync(path, req, res);
                return;
            }
            await ServeStaticAsync(path, res);
        }
        catch (Exception ex)
        {
            await WriteJsonAsync(res, 500, new { error = ex.Message });
        }
        finally
        {
            try { res.OutputStream.Close(); } catch { }
        }
    }

    private async Task HandleApiAsync(string path, HttpListenerRequest req, HttpListenerResponse res)
    {
        var method = req.HttpMethod.ToUpperInvariant();
        var query = req.QueryString;

        switch (path.ToLowerInvariant())
        {
            case "/api/win/status":
            {
                var ready = await _backend.IsHealthyAsync();
                await WriteJsonAsync(res, 200, new
                {
                    backendReady = ready,
                    backendError = _backend.LastError,
                    openlistUrl = OpenListBackendService.Origin,
                    mpvReady = File.Exists(_paths.MpvExePath),
                    sync = _sync.GetStatusSnapshot(),
                    cast = _cast.GetStateSnapshot()
                });
                return;
            }

            case "/api/win/list":
            {
                var dir = query["path"] ?? "/";
                var refresh = string.Equals(query["refresh"], "true", StringComparison.OrdinalIgnoreCase);
                var entries = await _backend.ListDirectoryAsync(dir, refresh);
                var items = entries.Select(e => new
                {
                    name = e.Name,
                    path = (dir == "/" ? "" : dir.TrimEnd('/')) + "/" + e.Name,
                    size = e.Size,
                    isDir = e.IsDir,
                    isVideo = !e.IsDir && OpenListBackendService.IsVideo(e.Name),
                    modified = e.Modified ?? ""
                }).ToList();
                await WriteJsonAsync(res, 200, new { path = dir, items });
                return;
            }

            case "/api/win/search":
            {
                var kw = (query["q"] ?? "").Trim();
                var parent = query["parent"] ?? "/";
                var deep = string.Equals(query["deep"], "true", StringComparison.OrdinalIgnoreCase);
                var results = await MultiTierSearchAsync(kw, parent, deep);
                await WriteJsonAsync(res, 200, new { results });
                return;
            }

            case "/api/win/history/delete" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var itemPath = body?["path"]?.GetValue<string>() ?? "";
                _sync.RemovePlaybackProgress(itemPath);
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/history/clear" when method == "POST":
            {
                _sync.ClearAllPlaybackProgress();
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/meta/cache":
            {
                await WriteJsonAsync(res, 200, _sync.GetAllCachedMetadata());
                return;
            }

            case "/api/win/meta/scrape" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var itemPath = body?["path"]?.GetValue<string>() ?? "";
                var name = body?["name"]?.GetValue<string>() ?? "";
                var isDir = body?["isDir"]?.GetValue<bool>() ?? false;
                var force = body?["force"]?.GetValue<bool>() ?? false;
                var parentName = body?["parentName"]?.GetValue<string>();
                var parentType = body?["parentType"]?.GetValue<string>();
                int? parentCid = body?["parentCollectionId"]?.GetValue<int>();

                var children = new List<string>();
                if (isDir)
                {
                    try
                    {
                        var entries = await _backend.ListDirectoryAsync(itemPath, false);
                        children.AddRange(entries.Take(8).Select(e => e.Name));
                        var subDirs = entries.Where(e => e.IsDir).ToList();
                        if (entries.Count <= 2 && subDirs.Count == 1)
                        {
                            var grand = await _backend.ListDirectoryAsync(itemPath.TrimEnd('/') + "/" + subDirs[0].Name, false);
                            children.AddRange(grand.Take(4).Select(e => e.Name));
                        }
                    }
                    catch { }
                }

                var meta = await _sync.ScrapeItemAsync(itemPath, name, isDir, children, force, parentName, parentType, parentCid);
                await WriteJsonAsync(res, 200, new { path = CloudSyncService.NormalizePath(itemPath), meta });
                return;
            }

            case "/api/win/meta/search":
            {
                var q = query["q"] ?? "";
                var results = await _sync.SearchMetadataAsync(q);
                await WriteJsonAsync(res, 200, new { results });
                return;
            }

            case "/api/win/meta/rematch" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var itemPath = body?["path"]?.GetValue<string>() ?? "";
                var mediaType = body?["mediaType"]?.GetValue<string>() ?? "movie";
                var tmdbId = body?["tmdbId"]?.GetValue<int>() ?? 0;
                var meta = await _sync.RematchMetadataAsync(itemPath, mediaType, tmdbId);
                await WriteJsonAsync(res, 200, new { ok = meta != null, meta });
                return;
            }

            case "/api/win/poster":
            {
                var rel = query["path"] ?? "";
                var img = await _sync.GetCachedPosterAsync(rel);
                if (img == null)
                {
                    res.StatusCode = 404;
                    return;
                }
                res.StatusCode = 200;
                res.ContentType = img.Value.contentType;
                res.Headers["Cache-Control"] = "public, max-age=86400";
                res.ContentLength64 = img.Value.bytes.Length;
                await res.OutputStream.WriteAsync(img.Value.bytes);
                return;
            }

            case "/api/win/play" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var itemPath = body?["path"]?.GetValue<string>() ?? "";
                var isDir = body?["isDir"]?.GetValue<bool>() ?? false;
                if (isDir)
                {
                    var entries = await _backend.ListDirectoryAsync(itemPath, false);
                    var biggest = entries.Where(e => !e.IsDir && OpenListBackendService.IsVideo(e.Name)).OrderByDescending(e => e.Size).FirstOrDefault()
                        ?? throw new InvalidOperationException("该目录下未找到可播放视频文件。");
                    itemPath = itemPath.TrimEnd('/') + "/" + biggest.Name;
                }
                var result = await _player.PlayVideoAsync(itemPath);
                await WriteJsonAsync(res, 200, result);
                return;
            }

            case "/api/win/library-folders" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var folders = body?["folders"]?.AsArray().Select(n => n?.GetValue<string>() ?? "").Where(s => !string.IsNullOrEmpty(s)).ToList() ?? [];
                _sync.SetLibraryFolders(folders);
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/sync/now" when method == "POST":
            {
                await _sync.SyncNowAsync();
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/sync/login" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                await _sync.LoginAsync(
                    body?["serverURL"]?.GetValue<string>() ?? CloudSyncService.DefaultServerUrl,
                    body?["email"]?.GetValue<string>() ?? "",
                    body?["password"]?.GetValue<string>() ?? "",
                    body?["register"]?.GetValue<bool>() ?? false
                );
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/sync/logout" when method == "POST":
            {
                _sync.Logout();
                await WriteJsonAsync(res, 200, _sync.GetStatusSnapshot());
                return;
            }

            case "/api/win/sync/devices":
            {
                var devs = await _sync.GetDevicesAsync();
                await WriteJsonAsync(res, 200, new { devices = devs });
                return;
            }

            case "/api/win/storages":
            {
                var data = await _backend.ApiGetAsync("admin/storage/list");
                await WriteJsonAsync(res, 200, data ?? new JsonObject());
                return;
            }

            case "/api/win/quark/start" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var mountPath = body?["mountPath"]?.GetValue<string>() ?? "/Quark-Web";
                var state = await _quark.StartQrSessionAsync(mountPath);
                await WriteJsonAsync(res, 200, state);
                return;
            }

            case "/api/win/quark/poll":
            {
                var state = await _quark.PollAsync();
                await WriteJsonAsync(res, 200, state);
                return;
            }

            case "/api/win/115/start" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var mountPath = body?["mountPath"]?.GetValue<string>() ?? "/115-Cloud";
                var source = body?["source"]?.GetValue<string>() ?? "tv";
                var state = await _oneOneFive.StartQrSessionAsync(mountPath, source);
                await WriteJsonAsync(res, 200, state);
                return;
            }

            case "/api/win/115/poll":
            {
                await WriteJsonAsync(res, 200, _oneOneFive.PollSnapshot());
                return;
            }

            case "/api/win/115/stop" when method == "POST":
            {
                _oneOneFive.StopSession();
                await WriteJsonAsync(res, 200, _oneOneFive.PollSnapshot());
                return;
            }

            case "/api/win/115/cookie" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var mountPath = body?["mountPath"]?.GetValue<string>() ?? "/115-Cloud";
                var cookie = body?["cookie"]?.GetValue<string>() ?? "";
                var source = body?["source"]?.GetValue<string>() ?? "tv";
                var state = await _oneOneFive.SaveManualCookieAsync(mountPath, cookie, source);
                await WriteJsonAsync(res, 200, state);
                return;
            }

            case "/api/win/cast/state":
            {
                await WriteJsonAsync(res, 200, _cast.GetStateSnapshot());
                return;
            }

            case "/api/win/cast/scan" when method == "POST":
            {
                var devices = await _cast.ScanDevicesAsync();
                await WriteJsonAsync(res, 200, new { devices, state = _cast.GetStateSnapshot() });
                return;
            }

            case "/api/win/cast/manual" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var host = body?["host"]?.GetValue<string>() ?? "";
                var dev = await _cast.AddManualDeviceAsync(host);
                await WriteJsonAsync(res, 200, new { device = dev, state = _cast.GetStateSnapshot() });
                return;
            }

            case "/api/win/cast/start" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var itemPath = body?["path"]?.GetValue<string>() ?? "";
                var isDir = body?["isDir"]?.GetValue<bool>() ?? false;
                var deviceId = body?["deviceId"]?.GetValue<string>() ?? "";
                if (isDir)
                {
                    var entries = await _backend.ListDirectoryAsync(itemPath, false);
                    var biggest = entries.Where(e => !e.IsDir && OpenListBackendService.IsVideo(e.Name)).OrderByDescending(e => e.Size).FirstOrDefault()
                        ?? throw new InvalidOperationException("该目录下未找到可投屏视频文件。");
                    itemPath = itemPath.TrimEnd('/') + "/" + biggest.Name;
                }
                var state = await _cast.StartCastingAsync(itemPath, deviceId);
                await WriteJsonAsync(res, 200, state);
                return;
            }

            case "/api/win/cast/control" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var action = body?["action"]?.GetValue<string>() ?? "";
                switch (action)
                {
                    case "toggle": await _cast.TogglePlayPauseAsync(); break;
                    case "seek": await _cast.SeekAsync(body?["seconds"]?.GetValue<double>() ?? 0); break;
                    case "volume": await _cast.SetVolumeAsync(body?["volume"]?.GetValue<double>() ?? 50); break;
                    case "mute": await _cast.ToggleMuteAsync(); break;
                    case "track": await _cast.SelectTrackAsync(body?["type"]?.GetValue<string>() ?? "text", body?["index"]?.GetValue<int>() ?? -1); break;
                    case "stop": _cast.StopCasting(); break;
                    case "switchLocal":
                    {
                        var r = await _cast.SwitchToLocalPlayerAsync();
                        await WriteJsonAsync(res, 200, r);
                        return;
                    }
                }
                await WriteJsonAsync(res, 200, _cast.GetStateSnapshot());
                return;
            }

            case "/api/win/open-external" when method == "POST":
            {
                var body = await ReadJsonBodyAsync(req);
                var url = body?["url"]?.GetValue<string>() ?? OpenListBackendService.Origin;
                Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
                await WriteJsonAsync(res, 200, new { ok = true });
                return;
            }

            default:
                await WriteJsonAsync(res, 404, new { error = $"Unknown route: {path}" });
                return;
        }
    }

    private async Task<List<object>> MultiTierSearchAsync(string keyword, string parent, bool deep)
    {
        if (string.IsNullOrWhiteSpace(keyword)) return [];
        var kw = keyword.Trim();
        var results = new Dictionary<string, (int score, object item)>(StringComparer.Ordinal);
        var metaCache = _sync.GetAllCachedMetadata();

        void AddHit(string fullPath, string name, bool isDir, long size, int baseScore)
        {
            var norm = CloudSyncService.NormalizePath(fullPath);
            var parentPath = norm.LastIndexOf('/') is var idx && idx > 0 ? norm[..idx] : "/";
            var score = baseScore;
            if (isDir) score += 20;
            else if (OpenListBackendService.IsVideo(name)) score += 15;
            if (metaCache.ContainsKey(norm)) score += 25;

            if (!results.TryGetValue(norm, out var existing) || score > existing.score)
            {
                results[norm] = (score, new
                {
                    parent = parentPath,
                    name,
                    path = norm,
                    is_dir = isDir,
                    isVideo = !isDir && OpenListBackendService.IsVideo(name),
                    size
                });
            }
        }

        // Tier 1: Local TMDB metadata cache (titles, original titles, director, year, cast, overview, paths)
        foreach (var (normPath, meta) in metaCache)
        {
            var title = meta["title"]?.GetValue<string>() ?? "";
            var orig = meta["original_title"]?.GetValue<string>() ?? "";
            var year = meta["year"]?.GetValue<string>() ?? meta["release_date"]?.GetValue<string>() ?? "";
            var director = meta["director"]?.GetValue<string>() ?? "";
            var overview = meta["overview"]?.GetValue<string>() ?? "";
            var name = normPath.Split('/').LastOrDefault() ?? normPath;
            var castMatch = false;
            if (meta["cast"] is JsonArray castArr)
            {
                castMatch = castArr.Any(c => (c?["name"]?.GetValue<string>() ?? "").Contains(kw, StringComparison.OrdinalIgnoreCase));
            }

            int score = 0;
            if (title.Equals(kw, StringComparison.OrdinalIgnoreCase) || name.Equals(kw, StringComparison.OrdinalIgnoreCase)) score = 1000;
            else if (title.StartsWith(kw, StringComparison.OrdinalIgnoreCase)) score = 880;
            else if (title.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 740;
            else if (orig.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 660;
            else if (name.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 620;
            else if (castMatch) score = 520;
            else if (director.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 480;
            else if (year.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 440;
            else if (overview.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 360;
            else if (normPath.Contains(kw, StringComparison.OrdinalIgnoreCase)) score = 260;

            if (score > 0) AddHit(normPath, name, true, 0, score);
        }

        // Tier 2a: Native OpenList /api/fs/search (succeeds instantly if server index is enabled)
        try
        {
            var nativeHits = await _backend.SearchFilesAsync(kw, parent);
            if (nativeHits != null)
            {
                foreach (var node in nativeHits)
                {
                    if (node is not JsonObject obj) continue;
                    var p = obj["parent"]?.GetValue<string>() ?? "/";
                    var n = obj["name"]?.GetValue<string>() ?? "";
                    if (string.IsNullOrEmpty(n)) continue;
                    var isDir = obj["is_dir"]?.GetValue<bool>() ?? false;
                    var sz = obj["size"]?.GetValue<long>() ?? 0;
                    var full = (p == "/" ? "" : p.TrimEnd('/')) + "/" + n;
                    AddHit(full, n, isDir, sz, 600);
                }
            }
        }
        catch { }

        // Tier 2b: Bounded concurrent BFS fallback when deep=true or few hits found
        if (deep || results.Count < 8)
        {
            var seeds = new List<(string path, int depth)>();
            var snap = _sync.GetStatusSnapshot();
            var snapJson = JsonSerializer.SerializeToNode(snap);
            if (snapJson?["libraryFolders"] is JsonArray lf)
            {
                foreach (var item in lf)
                {
                    var fp = item?.GetValue<string>();
                    if (!string.IsNullOrEmpty(fp)) seeds.Add((CloudSyncService.NormalizePath(fp), 0));
                }
            }
            if (!seeds.Any(s => s.path == "/")) seeds.Add(("/", 0));

            var queue = new Queue<(string path, int depth)>(seeds);
            var visited = new HashSet<string>(StringComparer.Ordinal);
            const int maxDirs = 30;
            const int concurrency = 6;
            using var gate = new SemaphoreSlim(concurrency);

            while (queue.Count > 0 && visited.Count < maxDirs)
            {
                var batch = new List<(string path, int depth)>();
                while (batch.Count < concurrency && queue.Count > 0 && visited.Count + batch.Count < maxDirs)
                {
                    var cand = queue.Dequeue();
                    if (visited.Add(cand.path)) batch.Add(cand);
                }
                if (batch.Count == 0) break;

                var tasks = batch.Select(async node =>
                {
                    await gate.WaitAsync();
                    try
                    {
                        var entries = await _backend.ListDirectoryAsync(node.path, false);
                        return (node, entries);
                    }
                    catch
                    {
                        return (node, new List<OpenListEntry>());
                    }
                    finally
                    {
                        gate.Release();
                    }
                }).ToList();

                var completed = await Task.WhenAll(tasks);
                foreach (var (node, entries) in completed)
                {
                    foreach (var e in entries)
                    {
                        var full = (node.path == "/" ? "" : node.path.TrimEnd('/')) + "/" + e.Name;
                        var matched = e.Name.Contains(kw, StringComparison.OrdinalIgnoreCase);
                        if (matched)
                        {
                            var baseScore = e.Name.StartsWith(kw, StringComparison.OrdinalIgnoreCase) ? 760 : 580;
                            AddHit(full, e.Name, e.IsDir, e.Size, baseScore);
                        }
                        if (e.IsDir && node.depth < 2 && !visited.Contains(full))
                        {
                            queue.Enqueue((full, node.depth + 1));
                        }
                    }
                }
            }
        }

        return results.Values
            .OrderByDescending(x => x.score)
            .Take(80)
            .Select(x => x.item)
            .ToList();
    }

    private async Task ServeStaticAsync(string reqPath, HttpListenerResponse res)
    {
        var clean = reqPath.TrimStart('/');
        if (string.IsNullOrEmpty(clean)) clean = "index.html";
        clean = clean.Replace('/', Path.DirectorySeparatorChar);
        var root = Path.Combine(_paths.AppBaseDir, "wwwroot");
        var file = Path.GetFullPath(Path.Combine(root, clean));
        if (!file.StartsWith(root, StringComparison.OrdinalIgnoreCase) || !File.Exists(file))
        {
            res.StatusCode = 404;
            return;
        }
        var ext = Path.GetExtension(file).ToLowerInvariant();
        res.ContentType = ext switch
        {
            ".html" => "text/html; charset=utf-8",
            ".css" => "text/css; charset=utf-8",
            ".js" => "application/javascript; charset=utf-8",
            ".svg" => "image/svg+xml",
            ".png" => "image/png",
            ".ico" => "image/x-icon",
            _ => "application/octet-stream"
        };
        var bytes = await File.ReadAllBytesAsync(file);
        res.StatusCode = 200;
        res.ContentLength64 = bytes.Length;
        await res.OutputStream.WriteAsync(bytes);
    }

    private static async Task<JsonObject?> ReadJsonBodyAsync(HttpListenerRequest req)
    {
        using var reader = new StreamReader(req.InputStream, Encoding.UTF8);
        var text = await reader.ReadToEndAsync();
        if (string.IsNullOrWhiteSpace(text)) return null;
        return JsonNode.Parse(text)?.AsObject();
    }

    private static async Task WriteJsonAsync(HttpListenerResponse res, int statusCode, object payload)
    {
        var json = JsonSerializer.Serialize(payload);
        var bytes = Encoding.UTF8.GetBytes(json);
        res.StatusCode = statusCode;
        res.ContentType = "application/json; charset=utf-8";
        res.ContentLength64 = bytes.Length;
        await res.OutputStream.WriteAsync(bytes);
    }
}
