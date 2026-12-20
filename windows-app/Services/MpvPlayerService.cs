using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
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
        var url = _backend.BuildOriginalUrl(path, details);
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

        var pipeName = $"openlist-mpv-{Guid.NewGuid():N}";
        var args = new List<string>
        {
            "--hwdec=auto-safe",
            "--keep-open=no",
            "--sub-auto=fuzzy",
            "--sub-font=Microsoft YaHei",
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
        args.Add(url);

        var psi = new ProcessStartInfo
        {
            FileName = mpvExe,
            UseShellExecute = false,
            CreateNoWindow = false,
            WorkingDirectory = Path.GetDirectoryName(mpvExe) ?? _paths.RootDir
        };
        foreach (var a in args) psi.ArgumentList.Add(a);

        var proc = Process.Start(psi) ?? throw new InvalidOperationException("无法启动 mpv 播放器。");
        _ = Task.Run(() => MonitorMpvProgressAsync(proc, pipeName, path));

        return new
        {
            ok = true,
            title = details.Name,
            subtitleCount = subs.Count,
            startAt
        };
    }

    private async Task MonitorMpvProgressAsync(Process proc, string pipeName, string videoPath)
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
}
