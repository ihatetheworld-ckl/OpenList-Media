using System.Collections.Concurrent;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;
using System.Xml.Linq;

namespace OpenListWindows.Services;

public sealed record CastDeviceInfo(
    string Id,
    string FriendlyName,
    string ModelName,
    string Manufacturer,
    string LocationUrl,
    string AvTransportControlUrl,
    string? RenderingControlUrl,
    string Host,
    int Port,
    bool IsOpenListTv
);

public sealed record CastTrackItem(int Index, string Label, bool Selected);

public sealed class LanCastService
{
    private readonly OpenListBackendService _backend;
    private readonly SubtitleNormalizerService _subtitles;
    private readonly CloudSyncService _sync;
    private readonly MpvPlayerService _player;
    private readonly HttpClient _http;
    private readonly HttpClient _relayHttp;

    private readonly ConcurrentDictionary<string, CastDeviceInfo> _devices = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _recentIps = new(StringComparer.OrdinalIgnoreCase) { "192.168.1.57" };

    // Active relay state
    private TcpListener? _listener;
    private CancellationTokenSource? _relayCts;
    private string _relayToken = "";
    private string _relayVideoExt = "mp4";
    private string _relayUpstreamUrl = "";
    private long _relayFileSize;
    private List<(string Ext, string Mime, string Label, string Lang, byte[] Data)> _relaySubs = [];
    private ChunkCache? _chunkCache;
    private long _bytesServed;
    private DateTime _speedWindowStart = DateTime.UtcNow;
    private long _speedWindowBytes;
    private double _lastBytesPerSec;

    // Active cast session state
    private CastDeviceInfo? _activeDevice;
    private string _activeVideoPath = "";
    private string _activeTitle = "";
    private double _currentTime;
    private double _duration;
    private double _volume = 50;
    private bool _isMuted;
    private string _transportState = "STOPPED";
    private string? _errorMessage;
    private List<CastTrackItem> _subtitleTracks = [];
    private List<CastTrackItem> _audioTracks = [];
    private List<string> _preparedSubtitleLabels = [];
    private double? _pendingInitialSeek;
    private bool _initialSeekDone;
    private CancellationTokenSource? _pollCts;
    private DateTime _lastCloudSync = DateTime.MinValue;

    public bool IsScanning { get; private set; }

    public LanCastService(
        OpenListBackendService backend,
        SubtitleNormalizerService subtitles,
        CloudSyncService sync,
        MpvPlayerService player)
    {
        _backend = backend;
        _subtitles = subtitles;
        _sync = sync;
        _player = player;
        _http = new HttpClient { Timeout = TimeSpan.FromSeconds(5) };
        _relayHttp = new HttpClient(new SocketsHttpHandler
        {
            MaxConnectionsPerServer = 8,
            AllowAutoRedirect = true
        })
        { Timeout = TimeSpan.FromSeconds(25) };
    }

    public object GetStateSnapshot()
    {
        var sorted = _devices.Values
            .OrderByDescending(d => d.IsOpenListTv)
            .ThenBy(d => d.FriendlyName, StringComparer.OrdinalIgnoreCase)
            .ToList();

        return new
        {
            isScanning = IsScanning,
            devices = sorted,
            activeDevice = _activeDevice,
            videoPath = _activeVideoPath,
            title = _activeTitle,
            transportState = _transportState,
            isPlaying = _transportState == "PLAYING",
            isBuffering = _transportState == "TRANSITIONING",
            currentTime = _currentTime,
            duration = _duration,
            volume = _volume,
            isMuted = _isMuted,
            subtitleTracks = _subtitleTracks,
            audioTracks = _audioTracks,
            preparedSubtitles = _preparedSubtitleLabels,
            bytesPerSecond = _lastBytesPerSec,
            totalBytesServed = Interlocked.Read(ref _bytesServed),
            cacheHits = _chunkCache?.Hits ?? 0,
            errorMessage = _errorMessage
        };
    }

    public async Task<List<CastDeviceInfo>> ScanDevicesAsync()
    {
        IsScanning = true;
        try
        {
            var tasks = new List<Task>();

            foreach (var ip in _recentIps.ToList())
            {
                tasks.Add(ProbeAndAddAsync($"http://{ip}:5249/description.xml", 1500));
            }

            tasks.Add(Task.Run(async () =>
            {
                var locs = await PerformSsdpSearchAsync();
                await Task.WhenAll(locs.Select(u => ProbeAndAddAsync(u, 2000)));
            }));

            var localIp = GetLocalLanIpv4();
            if (!string.IsNullOrEmpty(localIp))
            {
                var parts = localIp.Split('.');
                if (parts.Length == 4)
                {
                    var prefix = $"{parts[0]}.{parts[1]}.{parts[2]}.";
                    var hosts = Enumerable.Range(1, 254).Select(i => prefix + i).Where(h => h != localIp).ToList();
                    tasks.Add(Parallel.ForEachAsync(hosts, new ParallelOptions { MaxDegreeOfParallelism = 32 }, async (host, _) =>
                    {
                        await ProbeAndAddAsync($"http://{host}:5249/description.xml", 750);
                    }));
                }
            }

            await Task.WhenAll(tasks);
        }
        finally
        {
            IsScanning = false;
        }

        return _devices.Values
            .OrderByDescending(d => d.IsOpenListTv)
            .ThenBy(d => d.FriendlyName, StringComparer.OrdinalIgnoreCase)
            .ToList();
    }

    public async Task<CastDeviceInfo?> AddManualDeviceAsync(string hostInput)
    {
        var trimmed = hostInput.Trim();
        if (string.IsNullOrEmpty(trimmed)) return null;
        string url;
        if (trimmed.StartsWith("http://", StringComparison.OrdinalIgnoreCase) || trimmed.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
            url = trimmed.EndsWith("/description.xml", StringComparison.OrdinalIgnoreCase) ? trimmed : $"{trimmed.TrimEnd('/')}/description.xml";
        else if (trimmed.Contains(':'))
            url = $"http://{trimmed}/description.xml";
        else
            url = $"http://{trimmed}:5249/description.xml";

        var dev = await FetchDeviceDescriptionAsync(url, 3000);
        if (dev != null)
        {
            _devices[$"{dev.Host}:{dev.Port}"] = dev;
            _recentIps.Add(dev.Host);
        }
        return dev;
    }

    public async Task<object> StartCastingAsync(string videoPath, string deviceId)
    {
        var device = _devices.Values.FirstOrDefault(d => d.Id == deviceId || $"{d.Host}:{d.Port}" == deviceId)
            ?? throw new InvalidOperationException("未找到指定的投屏设备，请先刷新扫描。");

        StopCasting();
        _errorMessage = null;
        _activeDevice = device;
        _activeVideoPath = videoPath;
        _transportState = "TRANSITIONING";
        _subtitleTracks = [];
        _audioTracks = [];
        _initialSeekDone = false;

        try
        {
            await _backend.EnsureRunningAsync();
            var details = await _backend.GetFileAsync(videoPath);
            _activeTitle = details.Name;
            var upstreamUrl = _backend.BuildOriginalUrl(videoPath, details);
            var subs = await _subtitles.DiscoverAndPrepareSubtitlesAsync(videoPath, details);
            _preparedSubtitleLabels = subs.Select(s => s.Label).ToList();

            var saved = _sync.GetSavedProgress(videoPath);
            double resume = (saved != null && saved.Position >= 3 && (saved.Duration <= 0 || saved.Position < saved.Duration - 30))
                ? saved.Position : 0;
            _currentTime = resume;
            _pendingInitialSeek = resume >= 3 ? resume : null;

            var (videoUrl, relayedSubs) = await StartRelayAsync(details.Name, upstreamUrl, details.Size, subs);
            var didl = BuildDidlMetadata(details.Name, relayedSubs);

            await SendAvTransportAsync(device.AvTransportControlUrl, "SetAVTransportURI",
                $"<CurrentURI>{XmlEscape(videoUrl)}</CurrentURI><CurrentURIMetaData>{XmlEscape(didl)}</CurrentURIMetaData>");
            await SendAvTransportAsync(device.AvTransportControlUrl, "Play", "<Speed>1</Speed>");

            if (!string.IsNullOrEmpty(device.RenderingControlUrl))
            {
                var vol = await QueryVolumeAsync(device.RenderingControlUrl);
                if (vol.HasValue) _volume = vol.Value;
            }

            StartPolling(device);
            return GetStateSnapshot();
        }
        catch (Exception ex)
        {
            _errorMessage = $"投屏启动失败：{ex.Message}";
            _transportState = "STOPPED";
            throw;
        }
    }

    public async Task TogglePlayPauseAsync()
    {
        if (_activeDevice == null) return;
        if (_transportState == "PLAYING")
        {
            await SendAvTransportAsync(_activeDevice.AvTransportControlUrl, "Pause", "");
            _transportState = "PAUSED_PLAYBACK";
        }
        else
        {
            await SendAvTransportAsync(_activeDevice.AvTransportControlUrl, "Play", "<Speed>1</Speed>");
            _transportState = "PLAYING";
        }
    }

    public async Task SeekAsync(double seconds)
    {
        if (_activeDevice == null) return;
        var upper = _duration > 0 ? _duration : Math.Max(seconds, _currentTime + 3600);
        var clamped = Math.Clamp(seconds, 0, upper);
        _currentTime = clamped;
        await SendAvTransportAsync(_activeDevice.AvTransportControlUrl, "Seek",
            $"<Unit>REL_TIME</Unit><Target>{FormatHms(clamped)}</Target>");
    }

    public async Task SetVolumeAsync(double vol)
    {
        _volume = Math.Clamp(Math.Round(vol), 0, 100);
        if (_activeDevice?.RenderingControlUrl is { Length: > 0 } rc)
        {
            await SendRenderingAsync(rc, "SetVolume", $"<Channel>Master</Channel><DesiredVolume>{(int)_volume}</DesiredVolume>");
        }
    }

    public async Task ToggleMuteAsync()
    {
        _isMuted = !_isMuted;
        if (_activeDevice?.RenderingControlUrl is { Length: > 0 } rc)
        {
            await SendRenderingAsync(rc, "SetMute", $"<Channel>Master</Channel><DesiredMute>{(_isMuted ? 1 : 0)}</DesiredMute>");
        }
    }

    public async Task SelectTrackAsync(string type, int index)
    {
        if (_activeDevice == null || !_activeDevice.IsOpenListTv) return;
        var url = $"http://{_activeDevice.Host}:{_activeDevice.Port}/tracks/select";
        var body = JsonSerializer.Serialize(new { type, index });
        using var req = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent(body, Encoding.UTF8, "application/json")
        };
        try { await _http.SendAsync(req); } catch { }
        await PollTracksAsync(_activeDevice);
    }

    public async Task<object> SwitchToLocalPlayerAsync()
    {
        var path = _activeVideoPath;
        var pos = _currentTime;
        StopCasting();
        if (string.IsNullOrEmpty(path)) return new { ok = false };
        return await _player.PlayVideoAsync(path, pos >= 3 ? pos : null);
    }

    public void StopCasting()
    {
        SyncProgress(pushImmediately: true);
        var dev = _activeDevice;
        _activeDevice = null;
        _transportState = "STOPPED";
        _pollCts?.Cancel();
        _pollCts = null;
        StopRelay();
        _subtitleTracks = [];
        _audioTracks = [];

        if (dev != null)
        {
            _ = Task.Run(async () =>
            {
                try { await SendAvTransportAsync(dev.AvTransportControlUrl, "Stop", ""); } catch { }
            });
        }
    }

    // MARK: - Polling

    private void StartPolling(CastDeviceInfo device)
    {
        _pollCts?.Cancel();
        _pollCts = new CancellationTokenSource();
        var ct = _pollCts.Token;
        _ = Task.Run(async () =>
        {
            var lastTrackPoll = DateTime.MinValue;
            while (!ct.IsCancellationRequested)
            {
                try
                {
                    var st = await QueryTransportStateAsync(device.AvTransportControlUrl);
                    if (!string.IsNullOrEmpty(st)) _transportState = st;

                    var (pos, dur) = await QueryPositionInfoAsync(device.AvTransportControlUrl);
                    if (dur > 0) _duration = dur;
                    if (pos >= 0) _currentTime = pos;

                    if (!_initialSeekDone && _pendingInitialSeek.HasValue && _duration > 0 && _transportState != "TRANSITIONING")
                    {
                        _initialSeekDone = true;
                        var seekTo = _pendingInitialSeek.Value;
                        _pendingInitialSeek = null;
                        await SeekAsync(seekTo);
                    }

                    if (device.IsOpenListTv && (DateTime.UtcNow - lastTrackPoll).TotalSeconds >= 2)
                    {
                        lastTrackPoll = DateTime.UtcNow;
                        await PollTracksAsync(device);
                    }

                    if ((DateTime.UtcNow - _lastCloudSync).TotalSeconds >= 12)
                    {
                        SyncProgress(pushImmediately: false);
                    }
                }
                catch { }
                try { await Task.Delay(1000, ct); } catch { break; }
            }
        }, ct);
    }

    private void SyncProgress(bool pushImmediately)
    {
        if (string.IsNullOrEmpty(_activeVideoPath) || _duration <= 30 || _currentTime <= 0) return;
        _lastCloudSync = DateTime.UtcNow;
        _sync.RecordPlaybackProgress(_activeVideoPath, _currentTime, _duration, pushImmediately);
    }

    private async Task PollTracksAsync(CastDeviceInfo device)
    {
        try
        {
            var url = $"http://{device.Host}:{device.Port}/tracks";
            var json = await _http.GetStringAsync(url);
            var obj = JsonNode.Parse(json)?.AsObject();
            if (obj == null) return;

            var subs = new List<CastTrackItem>();
            if (obj["subtitles"] is JsonArray sa)
            {
                foreach (var n in sa)
                {
                    if (n is JsonObject o)
                        subs.Add(new CastTrackItem(o["index"]?.GetValue<int>() ?? 0, o["label"]?.GetValue<string>() ?? "", o["selected"]?.GetValue<bool>() ?? false));
                }
            }
            var auds = new List<CastTrackItem>();
            if (obj["audio"] is JsonArray aa)
            {
                foreach (var n in aa)
                {
                    if (n is JsonObject o)
                        auds.Add(new CastTrackItem(o["index"]?.GetValue<int>() ?? 0, o["label"]?.GetValue<string>() ?? "", o["selected"]?.GetValue<bool>() ?? false));
                }
            }
            _subtitleTracks = subs;
            _audioTracks = auds;
        }
        catch { }
    }

    // MARK: - HTTP TCP Media & Multi-Subtitle Relay (16 MB Chunk Cache)

    private async Task<(string videoUrl, List<(string url, string label, string lang, string mime, string ext)> subs)> StartRelayAsync(
        string fileName, string upstreamUrl, long fileSize, List<SubtitleTrackInfo> subs)
    {
        StopRelay();

        var lanIp = GetLocalLanIpv4()
            ?? throw new InvalidOperationException("未获取到本机局域网 IPv4 地址，请确认网络连接。");

        _relayToken = Guid.NewGuid().ToString("N")[..12];
        var ext = Path.GetExtension(fileName).TrimStart('.').ToLowerInvariant();
        _relayVideoExt = string.IsNullOrEmpty(ext) ? "mp4" : ext;
        _relayUpstreamUrl = upstreamUrl;
        _relayFileSize = fileSize;
        Interlocked.Exchange(ref _bytesServed, 0);
        _speedWindowBytes = 0;
        _speedWindowStart = DateTime.UtcNow;
        _lastBytesPerSec = 0;

        _relaySubs = [];
        foreach (var s in subs)
        {
            if (!File.Exists(s.LocalPath)) continue;
            var raw = await File.ReadAllBytesAsync(s.LocalPath);
            var norm = SubtitleNormalizerService.NormalizeToUtf8(raw, s.FileExtension);
            _relaySubs.Add((s.FileExtension, s.MimeType, s.Label, s.Lang, norm));
        }

        _chunkCache = new ChunkCache(_relayHttp, upstreamUrl, fileSize);
        _chunkCache.PrewarmInitialRegions();

        _relayCts = new CancellationTokenSource();
        _listener = new TcpListener(IPAddress.Any, 0);
        _listener.Start();
        int port = ((IPEndPoint)_listener.LocalEndpoint).Port;

        _ = Task.Run(() => AcceptLoopAsync(_listener, _relayCts.Token));

        var baseUrl = $"http://{lanIp}:{port}/cast/{_relayToken}";
        var videoUrl = $"{baseUrl}/video.{_relayVideoExt}";
        var relayed = new List<(string, string, string, string, string)>();
        for (int i = 0; i < _relaySubs.Count; i++)
        {
            var s = _relaySubs[i];
            relayed.Add(($"{baseUrl}/sub_{i}.{s.Ext}", s.Label, s.Lang, s.Mime, s.Ext));
        }
        return (videoUrl, relayed);
    }

    private void StopRelay()
    {
        try { _relayCts?.Cancel(); } catch { }
        try { _listener?.Stop(); } catch { }
        _listener = null;
        _relayCts = null;
        _chunkCache?.Dispose();
        _chunkCache = null;
    }

    private async Task AcceptLoopAsync(TcpListener listener, CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                var client = await listener.AcceptTcpClientAsync(ct);
                client.NoDelay = true;
                _ = Task.Run(() => HandleRelayClientAsync(client, ct), ct);
            }
            catch { break; }
        }
    }

    private async Task HandleRelayClientAsync(TcpClient client, CancellationToken ct)
    {
        using (client)
        await using (var stream = client.GetStream())
        {
            try
            {
                var headerBytes = await ReadHttpHeadersAsync(stream, ct);
                if (headerBytes == null) return;
                var text = Encoding.UTF8.GetString(headerBytes);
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
                    await WriteHeaderAsync(stream, "HTTP/1.1 200 OK\r\nAllow: GET, HEAD, OPTIONS\r\nAccept-Ranges: bytes\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                    return;
                }
                if (method is not ("GET" or "HEAD"))
                {
                    await WriteHeaderAsync(stream, "HTTP/1.1 405 Method Not Allowed\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                    return;
                }

                var prefix = $"/cast/{_relayToken}/";
                if (!pathOnly.StartsWith(prefix, StringComparison.Ordinal))
                {
                    await WriteHeaderAsync(stream, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
                    return;
                }
                var leaf = pathOnly[prefix.Length..];

                if (leaf.StartsWith("sub_", StringComparison.OrdinalIgnoreCase))
                {
                    var dot = leaf.IndexOf('.');
                    if (dot > 4 && int.TryParse(leaf[4..dot], out int idx) && idx >= 0 && idx < _relaySubs.Count)
                    {
                        var sub = _relaySubs[idx];
                        var ctype = sub.Ext == "vtt" ? "text/vtt; charset=utf-8" : "text/plain; charset=utf-8";
                        await ServeBytesAsync(stream, method, sub.Data, ctype, ct);
                        return;
                    }
                }
                if (leaf.StartsWith("subtitle.", StringComparison.OrdinalIgnoreCase) && _relaySubs.Count > 0)
                {
                    var sub = _relaySubs[0];
                    var ctype = sub.Ext == "vtt" ? "text/vtt; charset=utf-8" : "text/plain; charset=utf-8";
                    await ServeBytesAsync(stream, method, sub.Data, ctype, ct);
                    return;
                }
                if (leaf.StartsWith("video.", StringComparison.OrdinalIgnoreCase))
                {
                    await ServeVideoAsync(stream, method, headers.GetValueOrDefault("Range"), ct);
                    return;
                }

                await WriteHeaderAsync(stream, "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
            }
            catch { }
        }
    }

    private async Task ServeBytesAsync(NetworkStream stream, string method, byte[] data, string contentType, CancellationToken ct)
    {
        var hdr =
            "HTTP/1.1 200 OK\r\n" +
            $"Content-Type: {contentType}\r\n" +
            $"Content-Length: {data.Length}\r\n" +
            "Access-Control-Allow-Origin: *\r\n" +
            "Connection: close\r\n\r\n";
        await WriteHeaderAsync(stream, hdr, ct);
        if (method == "GET" && data.Length > 0)
            await stream.WriteAsync(data, ct);
    }

    private async Task ServeVideoAsync(NetworkStream stream, string method, string? rangeHeader, CancellationToken ct)
    {
        var cache = _chunkCache;
        var total = _relayFileSize;
        if (cache == null || total <= 0)
        {
            await WriteHeaderAsync(stream, "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
            return;
        }

        if (!TryParseByteRange(rangeHeader, total, out int statusCode, out string reason, out long start, out long end))
        {
            await WriteHeaderAsync(stream, $"HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{total}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", ct);
            return;
        }

        long len = end - start + 1;
        var sb = new StringBuilder();
        sb.Append($"HTTP/1.1 {statusCode} {reason}\r\n");
        sb.Append($"Content-Type: {VideoMimeType(_relayVideoExt)}\r\n");
        sb.Append("Accept-Ranges: bytes\r\n");
        sb.Append($"Content-Length: {len}\r\n");
        sb.Append("transferMode.dlna.org: Streaming\r\n");
        sb.Append("contentFeatures.dlna.org: DLNA.ORG_OP=01;DLNA.ORG_CI=0;DLNA.ORG_FLAGS=01700000000000000000000000000000\r\n");
        if (statusCode == 206) sb.Append($"Content-Range: bytes {start}-{end}/{total}\r\n");
        sb.Append("Connection: close\r\n\r\n");

        await WriteHeaderAsync(stream, sb.ToString(), ct);
        if (method == "HEAD") return;

        long cursor = start;
        const int sliceMax = 256 * 1024;
        while (cursor <= end && !ct.IsCancellationRequested)
        {
            int want = (int)Math.Min(sliceMax, end - cursor + 1);
            var slice = await cache.ReadSliceAsync(cursor, want, ct);
            if (slice.Length == 0) break;
            await stream.WriteAsync(slice, ct);
            RecordServed(slice.Length);
            cursor += slice.Length;
        }
    }

    private void RecordServed(int count)
    {
        Interlocked.Add(ref _bytesServed, count);
        var wb = Interlocked.Add(ref _speedWindowBytes, count);
        var elapsed = (DateTime.UtcNow - _speedWindowStart).TotalSeconds;
        if (elapsed >= 1.0)
        {
            _lastBytesPerSec = wb / elapsed;
            Interlocked.Exchange(ref _speedWindowBytes, 0);
            _speedWindowStart = DateTime.UtcNow;
        }
    }

    private static async Task<byte[]?> ReadHttpHeadersAsync(NetworkStream stream, CancellationToken ct)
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

    private static Task WriteHeaderAsync(NetworkStream stream, string hdr, CancellationToken ct) =>
        stream.WriteAsync(Encoding.ASCII.GetBytes(hdr), ct).AsTask();

    private sealed class ChunkCache : IDisposable
    {
        private const long ChunkSize = 4L * 1024 * 1024;
        private const int MaxChunks = 10; // 40 MB

        private readonly HttpClient _http;
        private readonly string _upstream;
        private readonly long _totalSize;
        private readonly object _lock = new();
        private readonly Dictionary<long, byte[]> _chunks = new();
        private readonly LinkedList<long> _lru = new();
        private readonly Dictionary<long, Task<byte[]>> _inflight = new();
        private bool _disposed;

        public int Hits { get; private set; }

        public ChunkCache(HttpClient http, string upstream, long totalSize)
        {
            _http = http;
            _upstream = upstream;
            _totalSize = totalSize;
        }

        public void PrewarmInitialRegions()
        {
            if (_totalSize <= 0) return;
            long totalChunks = (_totalSize + ChunkSize - 1) / ChunkSize;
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

        public async Task<byte[]> ReadSliceAsync(long offset, int maxLen, CancellationToken ct)
        {
            if (_totalSize > 0 && offset >= _totalSize) return [];
            long idx = offset / ChunkSize;
            int inChunk = (int)(offset % ChunkSize);
            var chunk = await GetChunkAsync(idx, ct);
            SchedulePrefetch(idx);
            if (inChunk >= chunk.Length) return [];
            int take = Math.Min(maxLen, chunk.Length - inChunk);
            var outBuf = new byte[take];
            Buffer.BlockCopy(chunk, inChunk, outBuf, 0, take);
            return outBuf;
        }

        private void SchedulePrefetch(long current)
        {
            if (_totalSize <= 0) return;
            long totalChunks = (_totalSize + ChunkSize - 1) / ChunkSize;
            for (int d = 1; d <= 4; d++)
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
                    Hits++;
                    _lru.Remove(index);
                    _lru.AddLast(index);
                    return cached;
                }
                if (!_inflight.TryGetValue(index, out fetchTask!))
                {
                    long start = index * ChunkSize;
                    long end = _totalSize > 0 ? Math.Min(_totalSize - 1, start + ChunkSize - 1) : (start + ChunkSize - 1);
                    fetchTask = FetchRangeAsync(start, end);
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

        private async Task<byte[]> FetchRangeAsync(long start, long end)
        {
            int[] backoffsMs = [0, 200, 500];
            Exception? lastError = null;
            foreach (var delayMs in backoffsMs)
            {
                if (delayMs > 0) await Task.Delay(delayMs);
                try
                {
                    using var req = new HttpRequestMessage(HttpMethod.Get, _upstream);
                    req.Headers.Range = new RangeHeaderValue(start, end);
                    using var resp = await _http.SendAsync(req, HttpCompletionOption.ResponseContentRead);
                    resp.EnsureSuccessStatusCode();
                    var data = await resp.Content.ReadAsByteArrayAsync();
                    if (data.Length > 0) return data;
                    throw new IOException("Empty upstream chunk");
                }
                catch (Exception ex)
                {
                    lastError = ex;
                }
            }
            throw lastError ?? new IOException("Upstream range fetch failed");
        }

        public void Dispose()
        {
            lock (_lock)
            {
                _disposed = true;
                _chunks.Clear();
                _lru.Clear();
                _inflight.Clear();
            }
        }
    }

    // MARK: - SSDP & SOAP Helpers

    private async Task ProbeAndAddAsync(string url, int timeoutMs)
    {
        var dev = await FetchDeviceDescriptionAsync(url, timeoutMs);
        if (dev != null)
        {
            _devices[$"{dev.Host}:{dev.Port}"] = dev;
            if (dev.IsOpenListTv) _recentIps.Add(dev.Host);
        }
    }

    private async Task<List<string>> PerformSsdpSearchAsync()
    {
        var found = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            using var udp = new UdpClient();
            udp.Client.ReceiveTimeout = 1400;
            var ep = new IPEndPoint(IPAddress.Parse("239.255.255.250"), 1900);
            string[] targets =
            [
                "urn:schemas-upnp-org:device:MediaRenderer:1",
                "urn:schemas-upnp-org:service:AVTransport:1",
                "ssdp:all"
            ];
            foreach (var st in targets)
            {
                var msg = $"M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\nST: {st}\r\n\r\n";
                var bytes = Encoding.ASCII.GetBytes(msg);
                await udp.SendAsync(bytes, ep);
            }

            var deadline = DateTime.UtcNow.AddMilliseconds(1600);
            while (DateTime.UtcNow < deadline)
            {
                using var cts = new CancellationTokenSource(TimeSpan.FromMilliseconds(400));
                try
                {
                    var res = await udp.ReceiveAsync(cts.Token);
                    var text = Encoding.UTF8.GetString(res.Buffer);
                    foreach (var line in text.Split("\r\n"))
                    {
                        if (line.StartsWith("LOCATION:", StringComparison.OrdinalIgnoreCase))
                        {
                            var loc = line[9..].Trim();
                            if (!string.IsNullOrEmpty(loc)) found.Add(loc);
                        }
                    }
                }
                catch { break; }
            }
        }
        catch { }
        return found.ToList();
    }

    private async Task<CastDeviceInfo?> FetchDeviceDescriptionAsync(string url, int timeoutMs)
    {
        try
        {
            using var cts = new CancellationTokenSource(timeoutMs);
            using var resp = await _http.GetAsync(url, cts.Token);
            if (!resp.IsSuccessStatusCode) return null;
            var xml = await resp.Content.ReadAsStringAsync(cts.Token);
            if (!xml.Contains("AVTransport", StringComparison.OrdinalIgnoreCase)) return null;

            var doc = XDocument.Parse(xml);
            var baseUri = new Uri(url);

            string? Tag(string local) => doc.Descendants().FirstOrDefault(e => e.Name.LocalName == local)?.Value?.Trim();
            var friendly = Tag("friendlyName") ?? baseUri.Host;
            var model = Tag("modelName") ?? "";
            var mfg = Tag("manufacturer") ?? "";
            var udn = Tag("UDN") ?? url;

            string? avCtrl = null;
            string? rcCtrl = null;
            foreach (var svc in doc.Descendants().Where(e => e.Name.LocalName == "service"))
            {
                var st = svc.Elements().FirstOrDefault(e => e.Name.LocalName == "serviceType")?.Value ?? "";
                var cu = svc.Elements().FirstOrDefault(e => e.Name.LocalName == "controlURL")?.Value?.Trim();
                if (string.IsNullOrEmpty(cu)) continue;
                var abs = new Uri(baseUri, cu).ToString();
                if (st.Contains("AVTransport", StringComparison.OrdinalIgnoreCase)) avCtrl = abs;
                else if (st.Contains("RenderingControl", StringComparison.OrdinalIgnoreCase)) rcCtrl = abs;
            }
            if (string.IsNullOrEmpty(avCtrl)) return null;

            bool isOpenList = friendly.Contains("OpenList", StringComparison.OrdinalIgnoreCase) || baseUri.Port == 5249;
            return new CastDeviceInfo(udn, friendly, model, mfg, url, avCtrl, rcCtrl, baseUri.Host, baseUri.Port, isOpenList);
        }
        catch { return null; }
    }

    private static string BuildDidlMetadata(string title, List<(string url, string label, string lang, string mime, string ext)> subs)
    {
        var extra = new StringBuilder();
        if (subs.Count > 0)
        {
            var first = subs[0];
            var esc = XmlEscape(first.url);
            extra.Append($"<sec:CaptionInfoEx sec:type=\"{first.ext}\">{esc}</sec:CaptionInfoEx>");
            extra.Append($"<openlist:subtitleURL>{esc}</openlist:subtitleURL>");

            var arr = subs.Select(s => new { url = s.url, label = s.label, lang = s.lang, mime = s.mime }).ToList();
            var json = JsonSerializer.Serialize(arr);
            extra.Append($"<openlist:subtitles>{XmlEscape(json)}</openlist:subtitles>");
        }
        return $"<DIDL-Lite xmlns=\"urn:schemas-upnp-org:metadata-1-0/DIDL-Lite/\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:upnp=\"urn:schemas-upnp-org:metadata-1-0/upnp/\" xmlns:sec=\"http://www.sec.co.kr/\" xmlns:openlist=\"https://openlist.local/cast\"><item id=\"0\" parentID=\"-1\" restricted=\"1\"><dc:title>{XmlEscape(title)}</dc:title><upnp:class>object.item.videoItem.movie</upnp:class>{extra}</item></DIDL-Lite>";
    }

    private Task<string> SendAvTransportAsync(string url, string action, string inner) =>
        SendSoapAsync(url, "urn:schemas-upnp-org:service:AVTransport:1", action, inner);

    private Task<string> SendRenderingAsync(string url, string action, string inner) =>
        SendSoapAsync(url, "urn:schemas-upnp-org:service:RenderingControl:1", action, inner);

    private async Task<string> SendSoapAsync(string url, string serviceType, string action, string inner)
    {
        var env = $"<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:{action} xmlns:u=\"{serviceType}\"><InstanceID>0</InstanceID>{inner}</u:{action}></s:Body></s:Envelope>";
        using var req = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent(env, Encoding.UTF8, "text/xml")
        };
        req.Headers.TryAddWithoutValidation("SOAPACTION", $"\"{serviceType}#{action}\"");
        using var resp = await _http.SendAsync(req);
        return await resp.Content.ReadAsStringAsync();
    }

    private async Task<string?> QueryTransportStateAsync(string url)
    {
        var xml = await SendAvTransportAsync(url, "GetTransportInfo", "");
        return ExtractXmlTag(xml, "CurrentTransportState");
    }

    private async Task<(double pos, double dur)> QueryPositionInfoAsync(string url)
    {
        var xml = await SendAvTransportAsync(url, "GetPositionInfo", "");
        var dur = ParseHms(ExtractXmlTag(xml, "TrackDuration") ?? "");
        var pos = ParseHms(ExtractXmlTag(xml, "RelTime") ?? "");
        return (pos, dur);
    }

    private async Task<double?> QueryVolumeAsync(string url)
    {
        try
        {
            var xml = await SendRenderingAsync(url, "GetVolume", "<Channel>Master</Channel>");
            if (double.TryParse(ExtractXmlTag(xml, "CurrentVolume"), NumberStyles.Any, CultureInfo.InvariantCulture, out var v))
                return v;
        }
        catch { }
        return null;
    }

    private static string? ExtractXmlTag(string xml, string tag)
    {
        var m = Regex.Match(xml, $@"<(?:[a-zA-Z0-9_]+:)?{tag}[^>]*>(.*?)</(?:[a-zA-Z0-9_]+:)?{tag}>", RegexOptions.Singleline);
        return m.Success ? m.Groups[1].Value.Trim() : null;
    }

    private static string XmlEscape(string s) =>
        s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace("\"", "&quot;").Replace("'", "&apos;");

    private static string FormatHms(double sec)
    {
        int t = Math.Max(0, (int)Math.Floor(sec));
        return $"{t / 3600:00}:{(t % 3600) / 60:00}:{t % 60:00}";
    }

    private static double ParseHms(string raw)
    {
        var parts = raw.Trim().Split(':');
        if (parts.Length != 3) return 0;
        double.TryParse(parts[0], out var h);
        double.TryParse(parts[1], out var m);
        double.TryParse(parts[2].Split('.')[0], out var s);
        return Math.Max(0, h * 3600 + m * 60 + s);
    }

    private static bool TryParseByteRange(string? hdr, long total, out int code, out string reason, out long start, out long end)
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

    private static string VideoMimeType(string ext) => ext.ToLowerInvariant() switch
    {
        "mkv" => "video/x-matroska",
        "mov" => "video/quicktime",
        "ts" or "m2ts" => "video/mp2t",
        "webm" => "video/webm",
        "avi" => "video/x-msvideo",
        _ => "video/mp4"
    };

    private static string? GetLocalLanIpv4()
    {
        string? fallback = null;
        foreach (var ni in NetworkInterface.GetAllNetworkInterfaces())
        {
            if (ni.OperationalStatus != OperationalStatus.Up) continue;
            if (ni.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel) continue;
            var name = ni.Name.ToLowerInvariant();
            if (name.Contains("vethernet") || name.Contains("wsl") || name.Contains("easytier") || name.Contains("tailscale")) continue;

            foreach (var ua in ni.GetIPProperties().UnicastAddresses)
            {
                if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                var ip = ua.Address.ToString();
                if (ip.StartsWith("169.254.") || ip.StartsWith("127.") || ip.StartsWith("10.144.")) continue;
                if (ip.StartsWith("192.168.") || ip.StartsWith("10.")) return ip;
                fallback ??= ip;
            }
        }
        return fallback;
    }
}
