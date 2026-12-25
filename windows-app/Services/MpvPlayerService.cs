using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace OpenListWindows.Services;

public sealed class MpvPlayerService
{
    private readonly AppPaths _paths;
    private readonly OpenListBackendService _backend;
    private readonly SubtitleNormalizerService _subtitles;
    private readonly CloudSyncService _sync;
    private readonly object _proxyLock = new();
    private LocalPlaybackStreamProxy? _activeProxy;

    public MpvPlayerService(
        AppPaths paths,
        OpenListBackendService backend,
        SubtitleNormalizerService subtitles,
        CloudSyncService sync)
    {
        _paths = paths;
        _backend = backend;
        _subtitles = subtitles;
        _sync = sync;
    }

    public async Task<object> PlayVideoAsync(string path, double? startAtOverride = null)
    {
        await _backend.EnsureRunningAsync();
        var details = await _backend.GetFileAsync(path);
        var originalUrl = _backend.BuildOriginalUrl(path, details);
        var subs = await _subtitles.DiscoverAndPrepareSubtitlesAsync(path, details);

        double startAt = 0;
        if (startAtOverride.HasValue && startAtOverride.Value >= 3)
        {
            startAt = startAtOverride.Value;
        }
        else if (_sync.GetSavedProgress(path) is { } saved &&
                 saved.Position >= 3 &&
                 (saved.Duration <= 0 || saved.Position < saved.Duration - 30))
        {
            startAt = saved.Position;
        }

        var mpvExe = _paths.MpvExePath;
        if (!File.Exists(mpvExe))
            throw new FileNotFoundException($"未找到内置 mpv 播放器：{mpvExe}");

        StopActiveProxy();
        var playUrl = originalUrl;
        LocalPlaybackStreamProxy? proxyForRun = null;
        if (details.Size > 0)
        {
            try
            {
                var is115 = OpenListBackendService.Is115Playback(path, details.RawUrl);
                proxyForRun = new LocalPlaybackStreamProxy(
                    prefetchAhead: is115 ? 2 : 4,
                    maxConnections: is115 ? 3 : 8);
                playUrl = proxyForRun.Start(originalUrl, details.Size, details.Name);
                lock (_proxyLock) { _activeProxy = proxyForRun; }
            }
            catch
            {
                proxyForRun?.Dispose();
                proxyForRun = null;
                playUrl = originalUrl;
            }
        }

        var pipeName = $"openlist-mpv-{Guid.NewGuid():N}";
        var args = new List<string>
        {
            "--hwdec=auto-safe",
            "--keep-open=no",
            "--sub-auto=fuzzy",
            "--sub-font=Microsoft YaHei",
            "--cache=yes",
            "--cache-secs=120",
            "--demuxer-readahead-secs=60",
            "--demuxer-max-bytes=512MiB",
            "--demuxer-max-back-bytes=128MiB",
            "--stream-buffer-size=4MiB",
            "--cache-pause=yes",
            "--cache-pause-initial=yes",
            "--cache-pause-wait=5",
            "--demuxer-hysteresis-secs=10",
            "--network-timeout=30",
            "--stream-lavf-o=reconnect=1,reconnect_streamed=1,reconnect_delay_max=5,tcp_nodelay=1",
            $"--force-media-title={details.Name}",
            $"--input-ipc-server=\\\\.\\pipe\\{pipeName}",
            "--sid=auto"
        };

        foreach (var sub in subs)
        {
            args.Add($"--sub-file={sub.LocalPath}");
        }
        if (startAt >= 3)
        {
            args.Add($"--start={(int)startAt}");
        }
        args.Add(playUrl);

        var psi = new ProcessStartInfo
        {
            FileName = mpvExe,
            UseShellExecute = false,
            CreateNoWindow = false,
            WorkingDirectory = Path.GetDirectoryName(mpvExe) ?? _paths.RootDir
        };
        foreach (var a in args) psi.ArgumentList.Add(a);

        var proc = Process.Start(psi) ?? throw new InvalidOperationException("无法启动 mpv 播放器。");
        _ = Task.Run(() => MonitorMpvProgressAsync(proc, pipeName, path, proxyForRun));

        return new
        {
            ok = true,
            title = details.Name,
            subtitleCount = subs.Count,
            startAt
        };
    }

    private void StopActiveProxy()
    {
        LocalPlaybackStreamProxy? old;
        lock (_proxyLock)
        {
            old = _activeProxy;
            _activeProxy = null;
        }
        old?.Dispose();
    }

    private async Task MonitorMpvProgressAsync(Process proc, string pipeName, string videoPath, LocalPlaybackStreamProxy? proxy)
    {
        double lastPos = 0;
        double lastDur = 0;
        DateTime lastPush = DateTime.UtcNow;

        try
        {
            await Task.Delay(1200);
            while (!proc.HasExited)
            {
                try
                {
                    using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous);
                    await pipe.ConnectAsync(1500);
                    using var writer = new StreamWriter(pipe, new UTF8Encoding(false), leaveOpen: true) { AutoFlush = true };
                    using var reader = new StreamReader(pipe, Encoding.UTF8, leaveOpen: true);

                    while (!proc.HasExited && pipe.IsConnected)
                    {
                        var pos = await QueryNumberPropertyAsync(writer, reader, "time-pos");
                        var dur = await QueryNumberPropertyAsync(writer, reader, "duration");
                        if (pos.HasValue && pos.Value >= 0) lastPos = pos.Value;
                        if (dur.HasValue && dur.Value > 0) lastDur = dur.Value;

                        if (lastDur > 30 && lastPos >= 0)
                        {
                            bool pushNow = (DateTime.UtcNow - lastPush).TotalSeconds >= 25;
                            _sync.RecordPlaybackProgress(videoPath, lastPos, lastDur, pushImmediately: pushNow);
                            if (pushNow) lastPush = DateTime.UtcNow;
                        }
                        await Task.Delay(4000);
                    }
                }
                catch
                {
                    await Task.Delay(2000);
                }
            }
        }
        finally
        {
            if (lastDur > 30 && lastPos >= 0)
            {
                _sync.RecordPlaybackProgress(videoPath, lastPos, lastDur, pushImmediately: true);
            }
            if (proxy != null)
            {
                lock (_proxyLock)
                {
                    if (ReferenceEquals(_activeProxy, proxy)) _activeProxy = null;
                }
                proxy.Dispose();
            }
        }
    }

    private static async Task<double?> QueryNumberPropertyAsync(StreamWriter writer, StreamReader reader, string prop)
    {
        var reqJson = JsonSerializer.Serialize(new { command = new object[] { "get_property", prop } });
        await writer.WriteLineAsync(reqJson);
        for (int i = 0; i < 6; i++)
        {
            using var cts = new CancellationTokenSource(TimeSpan.FromMilliseconds(800));
            var line = await reader.ReadLineAsync(cts.Token);
            if (string.IsNullOrWhiteSpace(line)) return null;
            var obj = JsonNode.Parse(line)?.AsObject();
            if (obj == null) continue;
            if (obj["event"] != null) continue;
            if (obj["error"]?.GetValue<string>() == "success" && obj["data"] != null)
            {
                return obj["data"]!.GetValue<double>();
            }
            return null;
        }
        return null;
    }

    // Loopback multi-concurrent 4 MB x 12 (48 MB) chunk prefetch proxy for local mpv playback
    private sealed class LocalPlaybackStreamProxy : IDisposable
    {
        private const long ChunkSize = 4L * 1024 * 1024;
        private const int MaxChunks = 12; // 48 MB LRU
        private readonly int _prefetchAhead;

        private readonly HttpClient _http;
        private TcpListener? _listener;
        private CancellationTokenSource? _cts;
        private string _token = "";
        private string _upstreamUrl = "";
        private string _videoExt = "mp4";
        private long _fileSize;

        private readonly object _lock = new();
        private readonly Dictionary<long, byte[]> _chunks = new();
        private readonly LinkedList<long> _lru = new();
        private readonly Dictionary<long, Task<byte[]>> _inflight = new();
        private bool _disposed;

        public LocalPlaybackStreamProxy(int prefetchAhead = 4, int maxConnections = 8)
        {
            _prefetchAhead = Math.Max(1, prefetchAhead);
            _http = new HttpClient(new SocketsHttpHandler
            {
                MaxConnectionsPerServer = Math.Max(1, maxConnections),
                AllowAutoRedirect = true
            })
            {
                Timeout = TimeSpan.FromSeconds(25)
            };
        }

        public string Start(string upstreamUrl, long fileSize, string fileName)
        {
            _upstreamUrl = upstreamUrl;
            _fileSize = fileSize;
            var ext = Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant();
            _videoExt = string.IsNullOrEmpty(ext) ? "mp4" : ext;
            _token = Guid.NewGuid().ToString("N")[..12];

            _cts = new CancellationTokenSource();
            _listener = new TcpListener(IPAddress.Loopback, 0);
            _listener.Start();
            int port = ((IPEndPoint)_listener.LocalEndpoint).Port;

            PrewarmInitialRegions();
            _ = Task.Run(() => AcceptLoopAsync(_listener, _cts.Token));

            return $"http://127.0.0.1:{port}/stream/{_token}/video.{_videoExt}";
        }

        private void PrewarmInitialRegions()
        {
            if (_fileSize <= 0) return;
            long totalChunks = (_fileSize + ChunkSize - 1) / ChunkSize;
            _ = Task.Run(async () =>
            {
                try
                {
                    await GetChunkAsync(0, CancellationToken.None);
                    if (totalChunks > 1) await GetChunkAsync(totalChunks - 1, CancellationToken.None);
                }
                catch { }
            });
        }

        private async Task AcceptLoopAsync(TcpListener listener, CancellationToken ct)
        {
            while (!ct.IsCancellationRequested)
            {
                try
                {
                    var client = await listener.AcceptTcpClientAsync(ct);
                    client.NoDelay = true;
                    _ = Task.Run(() => HandleClientAsync(client, ct), ct);
                }
                catch { break; }
            }
        }

        private async Task HandleClientAsync(TcpClient client, CancellationToken ct)
        {
            using (client)
            await using (var stream = client.GetStream())
            {
                try
                {
                    var hdrBytes = await ReadHeadersAsync(stream, ct);
                    if (hdrBytes == null) return;
                    var text = Encoding.UTF8.GetString(hdrBytes);
                    var lines = text.Split("\r\n");
                    if (lines.Length == 0) return;
                    var reqParts = lines[0].Split(' ');
                    if (reqParts.Length < 2) return;

                    var method = reqParts[0].ToUpperInvariant();
                    var pathOnly = reqParts[1].Split('?')[0];
                    var headers = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var line in lines.Skip(1))
                    {
                        var colon = line.IndexOf(':');
                        if (colon > 0) headers[line[..colon].Trim()] = line[(colon + 1)..].Trim();
                    }

                    if (method == "OPTIONS")
                    {
                        await WriteAsciiAsync(stream, "HTTP/1.1 200 OK\r\nAllow: GET, HEAD, OPTIONS\r\nAccept-Ranges: bytes\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                        return;
                    }
                    if (method is not ("GET" or "HEAD"))
                    {
                        await WriteAsciiAsync(stream, "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                        return;
                    }
                    if (!pathOnly.StartsWith($"/stream/{_token}/video.", StringComparison.OrdinalIgnoreCase))
                    {
                        await WriteAsciiAsync(stream, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                        return;
                    }

                    if (!TryParseRange(headers.GetValueOrDefault("Range"), _fileSize, out int statusCode, out string reason, out long start, out long end))
                    {
                        await WriteAsciiAsync(stream, $"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{_fileSize}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                        return;
                    }

                    long len = end - start + 1;
                    var sb = new StringBuilder();
                    sb.Append($"HTTP/1.1 {statusCode} {reason}\r\n");
                    sb.Append($"Content-Type: {VideoMime(_videoExt)}\r\n");
                    sb.Append("Accept-Ranges: bytes\r\n");
                    sb.Append($"Content-Length: {len}\r\n");
                    if (statusCode == 206) sb.Append($"Content-Range: bytes {start}-{end}/{_fileSize}\r\n");
                    sb.Append("Connection: close\r\n\r\n");
                    await WriteAsciiAsync(stream, sb.ToString(), ct);
                    if (method == "HEAD") return;

                    long cursor = start;
                    const int sliceMax = 256 * 1024;
                    while (cursor <= end && !ct.IsCancellationRequested)
                    {
                        int want = (int)Math.Min(sliceMax, end - cursor + 1);
                        var slice = await ReadSliceAsync(cursor, want, ct);
                        if (slice.Length == 0) break;
                        await stream.WriteAsync(slice, ct);
                        cursor += slice.Length;
                    }
                }
                catch { }
            }
        }

        private async Task<byte[]> ReadSliceAsync(long offset, int maxLen, CancellationToken ct)
        {
            if (_fileSize > 0 && offset >= _fileSize) return [];
            long idx = offset / ChunkSize;
            int inChunk = (int)(offset % ChunkSize);
            var chunk = await GetChunkAsync(idx, ct);
            SchedulePrefetch(idx);
            if (inChunk >= chunk.Length) return [];
            int take = Math.Min(maxLen, chunk.Length - inChunk);
            var buf = new byte[take];
            Buffer.BlockCopy(chunk, inChunk, buf, 0, take);
            return buf;
        }

        private void SchedulePrefetch(long current)
        {
            if (_fileSize <= 0) return;
            long totalChunks = (_fileSize + ChunkSize - 1) / ChunkSize;
            for (int d = 1; d <= _prefetchAhead; d++)
            {
                long next = current + d;
                if (next >= totalChunks) break;
                lock (_lock)
                {
                    if (_disposed || _chunks.ContainsKey(next) || _inflight.ContainsKey(next)) continue;
                }
                _ = Task.Run(async () => { try { await GetChunkAsync(next, CancellationToken.None); } catch { } });
            }
        }

        private async Task<byte[]> GetChunkAsync(long index, CancellationToken ct)
        {
            Task<byte[]> fetchTask;
            lock (_lock)
            {
                if (_disposed) throw new OperationCanceledException();
                if (_chunks.TryGetValue(index, out var cached))
                {
                    _lru.Remove(index);
                    _lru.AddLast(index);
                    return cached;
                }
                if (!_inflight.TryGetValue(index, out fetchTask!))
                {
                    long start = index * ChunkSize;
                    long end = Math.Min(_fileSize - 1, start + ChunkSize - 1);
                    fetchTask = FetchRangeWithRetryAsync(start, end);
                    _inflight[index] = fetchTask;
                }
            }

            try
            {
                var data = await fetchTask.WaitAsync(ct);
                lock (_lock)
                {
                    if (!_disposed)
                    {
                        _chunks[index] = data;
                        _lru.Remove(index);
                        _lru.AddLast(index);
                        while (_lru.Count > MaxChunks)
                        {
                            var victim = _lru.First!.Value;
                            _lru.RemoveFirst();
                            _chunks.Remove(victim);
                        }
                    }
                    _inflight.Remove(index);
                }
                return data;
            }
            catch
            {
                lock (_lock) { _inflight.Remove(index); }
                throw;
            }
        }

        private async Task<byte[]> FetchRangeWithRetryAsync(long start, long end)
        {
            int[] backoffsMs = [0, 200, 500];
            Exception? last = null;
            foreach (var delayMs in backoffsMs)
            {
                if (delayMs > 0) await Task.Delay(delayMs);
                try
                {
                    using var req = new HttpRequestMessage(HttpMethod.Get, _upstreamUrl);
                    req.Headers.Range = new RangeHeaderValue(start, end);
                    using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseContentRead);
                    resp.EnsureSuccessStatusCode();
                    var data = await resp.Content.ReadAsByteArrayAsync();
                    if (data.Length > 0) return data;
                    throw new IOException("Empty upstream chunk");
                }
                catch (Exception ex) { last = ex; }
            }
            throw last ?? new IOException("Upstream fetch failed");
        }

        private static async Task<byte[]?> ReadHeadersAsync(NetworkStream stream, CancellationToken ct)
        {
            using var ms = new MemoryStream();
            var buf = new byte[1024];
            while (ms.Length < 65536)
            {
                int n = await stream.ReadAsync(buf, ct);
                if (n <= 0) return null;
                ms.Write(buf, 0, n);
                var arr = ms.ToArray();
                for (int i = 3; i < arr.Length; i++)
                {
                    if (arr[i - 3] == '\r' && arr[i - 2] == '\n' && arr[i - 1] == '\r' && arr[i] == '\n')
                        return arr[..(i - 3)];
                }
            }
            return null;
        }

        private static Task WriteAsciiAsync(NetworkStream stream, string hdr, CancellationToken ct) =>
            stream.WriteAsync(Encoding.ASCII.GetBytes(hdr), ct).AsTask();

        private static bool TryParseRange(string? hdr, long total, out int code, out string reason, out long start, out long end)
        {
            if (string.IsNullOrWhiteSpace(hdr) || !hdr.Trim().StartsWith("bytes=", StringComparison.OrdinalIgnoreCase))
            {
                code = 200; reason = "OK"; start = 0; end = Math.Max(0, total - 1); return true;
            }
            var spec = hdr.Trim()[6..].Split(',')[0];
            var bounds = spec.Split('-');
            if (bounds.Length != 2) { code = 416; reason = "Range Not Satisfiable"; start = 0; end = 0; return false; }
            if (string.IsNullOrEmpty(bounds[0]) && long.TryParse(bounds[1], out var suffix) && suffix > 0)
            {
                code = 206; reason = "Partial Content"; start = Math.Max(0, total - suffix); end = total - 1; return true;
            }
            if (!long.TryParse(bounds[0], out start) || start < 0 || start >= total)
            {
                code = 416; reason = "Range Not Satisfiable"; end = 0; return false;
            }
            end = string.IsNullOrEmpty(bounds[1]) ? total - 1 : Math.Min(total - 1, long.TryParse(bounds[1], out var reqEnd) ? reqEnd : total - 1);
            if (end < start) { code = 416; reason = "Range Not Satisfiable"; return false; }
            code = 206; reason = "Partial Content"; return true;
        }

        private static string VideoMime(string ext) => ext switch
        {
            "mkv" => "video/x-matroska",
            "mov" => "video/quicktime",
            "ts" or "m2ts" => "video/mp2t",
            "webm" => "video/webm",
            "avi" => "video/x-msvideo",
            _ => "video/mp4"
        };

        public void Dispose()
        {
            lock (_lock)
            {
                if (_disposed) return;
                _disposed = true;
                _chunks.Clear();
                _lru.Clear();
                _inflight.Clear();
            }
            try { _cts?.Cancel(); } catch { }
            try { _listener?.Stop(); } catch { }
            try { _http.Dispose(); } catch { }
        }
    }
}
