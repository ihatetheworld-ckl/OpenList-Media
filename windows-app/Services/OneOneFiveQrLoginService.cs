using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using QRCoder;

namespace OpenListWindows.Services;

public sealed class OneOneFiveQrLoginService
{
    private const string UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

    private static readonly HashSet<string> AllowedSources = new(StringComparer.OrdinalIgnoreCase)
    {
        "tv", "alipaymini", "wechatmini", "linux", "web"
    };

    private static readonly string[] PrimaryCookieKeys = ["UID", "CID", "SEID", "KID"];

    private readonly OpenListBackendService _backend;
    private readonly CloudSyncService _sync;
    private readonly object _lock = new();

    private CancellationTokenSource? _pollCts;
    private long _sessionSeq;
    private string _mountPath = "/115-Cloud";
    private string _source = "tv";
    private string _qrSvg = "";
    private string _phase = "idle";
    private string _message = "";
    private string? _nickname;

    public OneOneFiveQrLoginService(OpenListBackendService backend, CloudSyncService sync)
    {
        _backend = backend;
        _sync = sync;
    }

    public async Task<object> StartQrSessionAsync(string mountPath, string source = "tv")
    {
        StopSession();

        var cleanMount = NormalizeMountPath(mountPath);
        var cleanSource = NormalizeSource(source);
        long mySeq;
        CancellationTokenSource cts;
        lock (_lock)
        {
            mySeq = ++_sessionSeq;
            _mountPath = cleanMount;
            _source = cleanSource;
            _qrSvg = "";
            _phase = "loading";
            _message = "正在获取 115 网盘登录二维码…";
            _nickname = null;
            cts = new CancellationTokenSource();
            _pollCts = cts;
        }

        try
        {
            using var http = CreateClient(TimeSpan.FromSeconds(15));
            var resp = await http.GetAsync("https://qrcodeapi.115.com/api/1.0/web/1.0/token", cts.Token);
            var text = await resp.Content.ReadAsStringAsync(cts.Token);
            var doc = JsonNode.Parse(text)?.AsObject();
            var data = doc?["data"]?.AsObject();
            var uid = data?["uid"]?.ToString();
            var timeVal = data?["time"]?.ToString();
            var sign = data?["sign"]?.ToString();
            var qrcode = data?["qrcode"]?.ToString();

            if (!IsStateOk(doc) ||
                string.IsNullOrEmpty(uid) ||
                string.IsNullOrEmpty(timeVal) ||
                string.IsNullOrEmpty(sign) ||
                string.IsNullOrEmpty(qrcode))
            {
                SetStateIfCurrent(mySeq, "error", doc?["message"]?.ToString() ?? "获取 115 二维码失败。", "");
                return PollSnapshot();
            }

            string svg;
            using (var qrGen = new QRCodeGenerator())
            using (var qrData = qrGen.CreateQrCode(qrcode, QRCodeGenerator.ECCLevel.M))
            {
                var svgRenderer = new SvgQRCode(qrData);
                svg = svgRenderer.GetGraphic(6);
            }

            SetStateIfCurrent(mySeq, "qr", "请使用 115 App 扫描二维码", svg);
            _ = Task.Run(() => RunPollLoopAsync(mySeq, uid, timeVal, sign, cleanMount, cleanSource, cts.Token));
        }
        catch (OperationCanceledException)
        {
            return PollSnapshot();
        }
        catch (Exception ex)
        {
            SetStateIfCurrent(mySeq, "error", $"获取 115 二维码失败：{ex.Message}", "");
        }

        return PollSnapshot();
    }

    public object PollSnapshot()
    {
        lock (_lock)
        {
            return new
            {
                phase = _phase,
                message = _message,
                qrSvg = _qrSvg,
                nickname = _nickname,
                mountPath = _mountPath,
                source = _source
            };
        }
    }

    public void StopSession()
    {
        CancellationTokenSource? old;
        lock (_lock)
        {
            _sessionSeq++;
            old = _pollCts;
            _pollCts = null;
        }
        try { old?.Cancel(); } catch { }
        try { old?.Dispose(); } catch { }
    }

    public async Task<object> SaveManualCookieAsync(string mountPath, string cookie, string source = "tv")
    {
        var cleanMount = NormalizeMountPath(mountPath);
        var cleanSource = NormalizeSource(source);
        var cleanCookie = (cookie ?? "").Trim().TrimEnd(';').Trim();
        if (string.IsNullOrWhiteSpace(cleanCookie))
            throw new InvalidOperationException("请先粘贴有效的 115 Cookie。");

        await Save115StorageAsync(cleanMount, cleanCookie, cleanSource);
        _ = Task.Run(() => _sync.SyncIfSignedInAsync());

        lock (_lock)
        {
            _mountPath = cleanMount;
            _source = cleanSource;
            _phase = "success";
            _message = $"115 存储 {cleanMount} 已通过 Cookie 更新并同步！";
        }
        return PollSnapshot();
    }

    private async Task RunPollLoopAsync(
        long seq,
        string uid,
        string timeVal,
        string sign,
        string mountPath,
        string source,
        CancellationToken ct)
    {
        var statusUrl = $"https://qrcodeapi.115.com/get/status/?uid={Uri.EscapeDataString(uid)}&time={Uri.EscapeDataString(timeVal)}&sign={Uri.EscapeDataString(sign)}";
        using var pollHttp = CreateClient(TimeSpan.FromSeconds(35));
        var deadline = DateTime.UtcNow.AddMinutes(5);

        while (!ct.IsCancellationRequested && DateTime.UtcNow < deadline)
        {
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, statusUrl);
                req.Headers.TryAddWithoutValidation("Referer", "https://115.com/");
                using var resp = await pollHttp.SendAsync(req, ct);
                var text = await resp.Content.ReadAsStringAsync(ct);
                var doc = JsonNode.Parse(text)?.AsObject();

                var code = ParseInt(doc?["code"]);
                var stateOk = IsStateOk(doc);
                var data = doc?["data"]?.AsObject();
                var hasStatus = data != null && data.ContainsKey("status") && data["status"] != null;
                var status = ParseInt(data?["status"]);

                if (!stateOk || code == 40199002 || status == -1 || status == -2)
                {
                    SetStateIfCurrent(seq, "expired", "二维码已过期或已取消，请点击刷新重试。", null);
                    return;
                }

                if (!hasStatus || status == 0)
                {
                    SetStateIfCurrent(seq, "qr", "请使用 115 App 扫描二维码", null);
                    await Task.Delay(500, ct);
                    continue;
                }

                if (status == 1)
                {
                    SetStateIfCurrent(seq, "scanned", "已扫码，请在 115 App 上点击确认登录", null);
                    await Task.Delay(800, ct);
                    continue;
                }

                if (status == 2)
                {
                    SetStateIfCurrent(seq, "exchanging", "已确认登录，正在获取凭证并保存存储…", null);
                    var (cookie, nick) = await ExchangeCookieAsync(uid, source, ct);
                    if (!IsCurrent(seq) || ct.IsCancellationRequested) return;

                    await Save115StorageAsync(mountPath, cookie, source);
                    lock (_lock)
                    {
                        if (_sessionSeq == seq)
                        {
                            _nickname = nick;
                            _phase = "success";
                            _message = string.IsNullOrEmpty(nick)
                                ? $"115 存储 {mountPath} 已更新并同步！"
                                : $"欢迎 {nick}！115 存储 {mountPath} 已更新并同步！";
                        }
                    }
                    _ = Task.Run(() => _sync.SyncIfSignedInAsync());
                    return;
                }

                await Task.Delay(1200, ct);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                return;
            }
            catch (OperationCanceledException)
            {
                // Long-polling request timed out naturally; keep polling until session expires or user cancels.
                continue;
            }
            catch (Exception ex)
            {
                if (ct.IsCancellationRequested) return;
                SetStateIfCurrent(seq, "error", $"115 登录轮询异常：{ex.Message}", null);
                return;
            }
        }

        if (!ct.IsCancellationRequested)
        {
            SetStateIfCurrent(seq, "expired", "二维码已超时过期，请点击刷新重试。", null);
        }
    }

    private async Task<(string cookie, string? nickname)> ExchangeCookieAsync(string uid, string source, CancellationToken ct)
    {
        using var http = CreateClient(TimeSpan.FromSeconds(20));
        var url = $"https://passportapi.115.com/app/1.0/{Uri.EscapeDataString(source)}/1.0/login/qrcode";
        using var req = new HttpRequestMessage(HttpMethod.Post, url)
        {
            Content = new StringContent($"account={Uri.EscapeDataString(uid)}", Encoding.UTF8, "application/x-www-form-urlencoded")
        };
        req.Headers.TryAddWithoutValidation("Origin", "https://115.com");
        req.Headers.TryAddWithoutValidation("Referer", "https://115.com/");

        using var resp = await http.SendAsync(req, ct);
        var text = await resp.Content.ReadAsStringAsync(ct);
        var doc = JsonNode.Parse(text)?.AsObject();
        if (!IsStateOk(doc))
        {
            throw new InvalidOperationException(doc?["message"]?.ToString() ?? doc?["error"]?.ToString() ?? "115 登录票据兑换失败。");
        }

        var data = doc?["data"]?.AsObject();
        var nick = data?["user_name"]?.ToString();
        var cookieMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);

        if (data?["cookie"] is JsonObject ckObj)
        {
            foreach (var kv in ckObj)
            {
                var val = kv.Value?.ToString();
                if (!string.IsNullOrEmpty(kv.Key) && !string.IsNullOrEmpty(val))
                    cookieMap[kv.Key] = val;
            }
        }

        if (cookieMap.Count == 0 && resp.Headers.TryGetValues("Set-Cookie", out var setCookies))
        {
            foreach (var header in setCookies)
            {
                var first = header.Split(';', 2)[0];
                var eq = first.IndexOf('=');
                if (eq > 0)
                {
                    var k = first[..eq].Trim();
                    var v = first[(eq + 1)..].Trim();
                    if (!string.IsNullOrEmpty(k) && !string.IsNullOrEmpty(v))
                        cookieMap[k] = v;
                }
            }
        }

        if (!cookieMap.ContainsKey("UID") || !cookieMap.ContainsKey("CID") || !cookieMap.ContainsKey("SEID"))
        {
            throw new InvalidOperationException("未获取到完整的 115 Cookie（缺少 UID/CID/SEID），请刷新二维码重试。");
        }

        var orderedParts = new List<string>();
        var emitted = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var key in PrimaryCookieKeys)
        {
            if (cookieMap.TryGetValue(key, out var val) && !string.IsNullOrEmpty(val))
            {
                orderedParts.Add($"{key}={val}");
                emitted.Add(key);
            }
        }
        foreach (var kv in cookieMap.OrderBy(k => k.Key, StringComparer.OrdinalIgnoreCase))
        {
            if (!emitted.Contains(kv.Key) && !string.IsNullOrEmpty(kv.Value))
                orderedParts.Add($"{kv.Key}={kv.Value}");
        }

        return (string.Join("; ", orderedParts), string.IsNullOrWhiteSpace(nick) ? null : nick);
    }

    private async Task Save115StorageAsync(string mountPath, string cookie, string source)
    {
        var listData = await _backend.ApiGetAsync("admin/storage/list");
        JsonObject? existing = null;
        if (listData?["content"] is JsonArray arr)
        {
            foreach (var n in arr)
            {
                if (n is JsonObject o && string.Equals(o["mount_path"]?.GetValue<string>(), mountPath, StringComparison.Ordinal))
                {
                    existing = o;
                    break;
                }
            }
        }

        if (existing != null)
        {
            var addStr = existing["addition"]?.GetValue<string>() ?? "{}";
            var addObj = (JsonNode.Parse(addStr) as JsonObject) ?? new JsonObject();
            addObj["cookie"] = cookie;
            addObj["qrcode_token"] = "";
            addObj["qrcode_source"] = source;
            if (addObj["page_size"] == null) addObj["page_size"] = 1000;
            if (addObj["limit_rate"] == null) addObj["limit_rate"] = 2;
            if (addObj["root_folder_id"] == null) addObj["root_folder_id"] = "0";

            existing["addition"] = addObj.ToJsonString();
            existing["web_proxy"] = true;
            existing["webdav_policy"] = "native_proxy";
            existing["cache_expiration"] = 30;
            existing["disabled"] = false;
            await _backend.ApiPostAsync("admin/storage/update", existing);

            if (existing["id"] != null)
            {
                var id = existing["id"]!.GetValue<int>();
                try { await _backend.ApiPostAsync($"admin/storage/enable?id={id}", new { }); } catch { }
            }
        }
        else
        {
            var addition = JsonSerializer.Serialize(new
            {
                cookie,
                qrcode_token = "",
                qrcode_source = source,
                page_size = 1000,
                limit_rate = 2,
                root_folder_id = "0"
            });
            await _backend.ApiPostAsync("admin/storage/create", new
            {
                mount_path = mountPath,
                driver = "115 Cloud",
                order = 0,
                cache_expiration = 30,
                addition,
                web_proxy = true,
                webdav_policy = "native_proxy",
                disabled = false
            });
        }
    }

    private bool IsCurrent(long seq)
    {
        lock (_lock) return _sessionSeq == seq;
    }

    private void SetStateIfCurrent(long seq, string phase, string message, string? qrSvg)
    {
        lock (_lock)
        {
            if (_sessionSeq != seq) return;
            _phase = phase;
            _message = message;
            if (qrSvg != null) _qrSvg = qrSvg;
        }
    }

    private static string NormalizeMountPath(string? mountPath)
    {
        var raw = (mountPath ?? "").Trim();
        if (string.IsNullOrEmpty(raw)) return "/115-Cloud";
        if (!raw.StartsWith('/')) raw = "/" + raw;
        return raw.Length > 1 ? raw.TrimEnd('/') : raw;
    }

    private static string NormalizeSource(string? source)
    {
        var raw = (source ?? "").Trim().ToLowerInvariant();
        return AllowedSources.Contains(raw) ? raw : "tv";
    }

    private static bool IsStateOk(JsonObject? doc)
    {
        var state = doc?["state"];
        if (state == null) return false;
        if (state is JsonValue jv)
        {
            if (jv.TryGetValue<bool>(out var b)) return b;
            if (jv.TryGetValue<int>(out var i)) return i == 1;
        }
        var s = state.ToString();
        return s == "1" || string.Equals(s, "true", StringComparison.OrdinalIgnoreCase);
    }

    private static int ParseInt(JsonNode? node)
    {
        if (node == null) return 0;
        if (node is JsonValue jv)
        {
            if (jv.TryGetValue<int>(out var i)) return i;
            if (jv.TryGetValue<long>(out var l)) return (int)l;
        }
        return int.TryParse(node.ToString(), out var parsed) ? parsed : 0;
    }

    private static HttpClient CreateClient(TimeSpan timeout)
    {
        var client = new HttpClient { Timeout = timeout };
        client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", UserAgent);
        return client;
    }
}
