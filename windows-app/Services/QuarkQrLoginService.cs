using System.Net;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using QRCoder;

namespace OpenListWindows.Services;

public sealed class QuarkQrLoginService
{
    private const string UserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

    private readonly OpenListBackendService _backend;
    private readonly CloudSyncService _sync;

    private string _token = "";
    private string _mountPath = "/Quark-Web";
    private string _qrSvg = "";
    private string _phase = "idle";
    private string _message = "";
    private string? _nickname;

    public QuarkQrLoginService(OpenListBackendService backend, CloudSyncService sync)
    {
        _backend = backend;
        _sync = sync;
    }

    public async Task<object> StartQrSessionAsync(string mountPath)
    {
        _mountPath = string.IsNullOrWhiteSpace(mountPath) ? "/Quark-Web" : (mountPath.StartsWith('/') ? mountPath.Trim() : "/" + mountPath.Trim());
        _phase = "loading";
        _message = "正在获取夸克网盘登录二维码…";
        _nickname = null;

        using var http = CreateClient();
        var reqId = Guid.NewGuid().ToString().ToLowerInvariant();
        var url = $"https://uop.quark.cn/cas/ajax/getTokenForQrcodeLogin?client_id=532&v=1.2&request_id={reqId}";
        using var req = new HttpRequestMessage(HttpMethod.Get, url);
        req.Headers.TryAddWithoutValidation("Referer", "https://pan.quark.cn/");
        using var resp = await http.SendAsync(req);
        var text = await resp.Content.ReadAsStringAsync();
        var doc = JsonNode.Parse(text)?.AsObject();
        var status = doc?["status"]?.GetValue<int>() ?? 0;
        var token = doc?["data"]?["members"]?["token"]?.GetValue<string>();
        if (status != 2_000_000 || string.IsNullOrEmpty(token))
        {
            _phase = "error";
            _message = doc?["message"]?.GetValue<string>() ?? "获取夸克二维码失败。";
            return Snapshot();
        }

        _token = token;
        var qrUrl = $"https://su.quark.cn/4_eMHBJ?token={Uri.EscapeDataString(token)}&client_id=532&ssb=weblogin&uc_param_str=&uc_biz_str={Uri.EscapeDataString("S:custom|OPT:SAREA@0|OPT:IMMERSIVE@1|OPT:BACK_BTN_STYLE@0")}";
        using var qrGen = new QRCodeGenerator();
        using var qrData = qrGen.CreateQrCode(qrUrl, QRCodeGenerator.ECCLevel.M);
        var svgRenderer = new SvgQRCode(qrData);
        _qrSvg = svgRenderer.GetGraphic(6);
        _phase = "waiting";
        _message = "请使用手机「夸克 App」扫码并确认登录";
        return Snapshot();
    }

    public async Task<object> PollAsync()
    {
        if (_phase != "waiting" || string.IsNullOrEmpty(_token)) return Snapshot();

        try
        {
            using var http = CreateClient();
            var reqId = Guid.NewGuid().ToString().ToLowerInvariant();
            var url = $"https://uop.quark.cn/cas/ajax/getServiceTicketByQrcodeToken?client_id=532&v=1.2&token={Uri.EscapeDataString(_token)}&request_id={reqId}";
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.TryAddWithoutValidation("Referer", "https://pan.quark.cn/");
            using var resp = await http.SendAsync(req);
            var text = await resp.Content.ReadAsStringAsync();
            var doc = JsonNode.Parse(text)?.AsObject();
            var status = doc?["status"]?.GetValue<int>() ?? 0;

            if (status == 50_004_001) return Snapshot();
            if (status == 50_004_002)
            {
                _phase = "expired";
                _message = "二维码已过期，请点击刷新。";
                return Snapshot();
            }
            if (status == 2_000_000)
            {
                var st = doc?["data"]?["members"]?["service_ticket"]?.GetValue<string>();
                if (!string.IsNullOrEmpty(st))
                {
                    _phase = "exchanging";
                    _message = "已扫码确认，正在获取 Cookie 并更新 OpenList 存储…";
                    var (cookie, nick) = await ExchangeTicketAsync(st);
                    _nickname = nick;
                    await SaveQuarkStorageAsync(cookie);
                    _phase = "success";
                    _message = string.IsNullOrEmpty(nick) ? $"夸克存储 {_mountPath} 已更新并同步！" : $"欢迎 {nick}！夸克存储 {_mountPath} 已更新并同步！";
                    _ = Task.Run(() => _sync.SyncIfSignedInAsync());
                    return Snapshot();
                }
            }
            _phase = "error";
            _message = doc?["message"]?.GetValue<string>() ?? $"轮询异常（{status}）";
        }
        catch (Exception ex)
        {
            _phase = "error";
            _message = ex.Message;
        }
        return Snapshot();
    }

    private async Task<(string cookie, string? nickname)> ExchangeTicketAsync(string serviceTicket)
    {
        var jar = new CookieContainer();
        using var handler = new HttpClientHandler { CookieContainer = jar, UseCookies = true, AllowAutoRedirect = true };
        using var http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(20) };
        http.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", UserAgent);

        async Task<string> GetAsync(string url)
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.TryAddWithoutValidation("Referer", "https://pan.quark.cn/");
            req.Headers.TryAddWithoutValidation("Origin", "https://pan.quark.cn");
            using var r = await http.SendAsync(req);
            return await r.Content.ReadAsStringAsync();
        }

        try { await GetAsync("https://pan.quark.cn/list"); } catch { }
        var infoText = await GetAsync($"https://pan.quark.cn/account/info?st={Uri.EscapeDataString(serviceTicket)}&lw=scan");
        string? nick = null;
        try
        {
            var infoObj = JsonNode.Parse(infoText)?.AsObject();
            if (infoObj?["success"]?.GetValue<bool>() == false)
                throw new InvalidOperationException(infoObj?["msg"]?.GetValue<string>() ?? "夸克票据兑换失败。");
            nick = infoObj?["data"]?["nickname"]?.GetValue<string>();
        }
        catch (InvalidOperationException) { throw; }
        catch { }

        try { await GetAsync("https://drive-pc.quark.cn/1/clouddrive/config?pr=ucpro&fr=pc&uc_param_str="); } catch { }
        try { await GetAsync("https://drive-pc.quark.cn/1/clouddrive/member?pr=ucpro&fr=pc&uc_param_str=&fetch_subscribe=true&_ch=home"); } catch { }
        try { await GetAsync("https://drive-pc.quark.cn/1/clouddrive/file/sort?pr=ucpro&fr=pc&uc_param_str=&pdir_fid=0&_page=1&_size=1&_fetch_total=1&_fetch_sub_dirs=0&_sort=file_type:asc,updated_at:desc"); } catch { }

        var all = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var domain in new[] { "https://pan.quark.cn/", "https://drive-pc.quark.cn/", "https://quark.cn/" })
        {
            foreach (Cookie c in jar.GetCookies(new Uri(domain)))
            {
                if (!string.IsNullOrEmpty(c.Name)) all[c.Name] = c.Value;
            }
        }
        if (!all.ContainsKey("__pus") && !all.ContainsKey("__puus"))
            throw new InvalidOperationException("未捕获到夸克 Cookie，请刷新二维码重试。");

        var cookieHeader = string.Join("; ", all.OrderBy(k => k.Key).Select(k => $"{k.Key}={k.Value}"));
        return (cookieHeader, nick);
    }

    private async Task SaveQuarkStorageAsync(string cookie)
    {
        var listData = await _backend.ApiGetAsync("admin/storage/list");
        JsonObject? existing = null;
        if (listData?["content"] is JsonArray arr)
        {
            foreach (var n in arr)
            {
                if (n is JsonObject o && string.Equals(o["mount_path"]?.GetValue<string>(), _mountPath, StringComparison.Ordinal))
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
            existing["addition"] = addObj.ToJsonString();
            existing["disabled"] = false;
            await _backend.ApiPostAsync("admin/storage/update", existing);
        }
        else
        {
            var addition = JsonSerializer.Serialize(new
            {
                cookie,
                root_folder_id = "0",
                order_by = "name",
                order_direction = "asc"
            });
            await _backend.ApiPostAsync("admin/storage/create", new
            {
                mount_path = _mountPath,
                driver = "Quark",
                order = 0,
                cache_expiration = 30,
                addition,
                webdav_policy = "302_redirect",
                disabled = false
            });
        }
    }

    private static HttpClient CreateClient()
    {
        var client = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
        client.DefaultRequestHeaders.TryAddWithoutValidation("User-Agent", UserAgent);
        return client;
    }

    private object Snapshot() => new
    {
        phase = _phase,
        message = _message,
        qrSvg = _qrSvg,
        mountPath = _mountPath,
        nickname = _nickname
    };
}
