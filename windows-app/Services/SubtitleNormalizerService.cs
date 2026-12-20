using System.IO;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace OpenListWindows.Services;

public sealed record SubtitleTrackInfo(
    string OriginalName,
    string Label,
    string Lang,
    string FileExtension,
    string MimeType,
    string LocalPath
);

public sealed class SubtitleNormalizerService
{
    private static readonly HashSet<string> SupportedExts = new(StringComparer.OrdinalIgnoreCase)
    {
        "ass", "ssa", "srt", "vtt"
    };

    private static readonly Regex SrtDotTimestampRegex = new(@"(\d{2}:\d{2}:\d{2})\.(\d{3})", RegexOptions.Compiled);

    private readonly AppPaths _paths;
    private readonly OpenListBackendService _backend;

    public SubtitleNormalizerService(AppPaths paths, OpenListBackendService backend)
    {
        _paths = paths;
        _backend = backend;
    }

    public async Task<List<SubtitleTrackInfo>> DiscoverAndPrepareSubtitlesAsync(string videoPath, OpenListFileDetails details)
    {
        var dir = GetParentDirectory(videoPath);
        var baseName = Path.GetFileNameWithoutExtension(details.Name).Normalize(NormalizationForm.FormC).ToLowerInvariant();

        var candidates = CollectCandidates(details.Related ?? [], baseName, onlyVideo: false);
        if (candidates.Count == 0)
        {
            try
            {
                var siblings = await _backend.ListDirectoryAsync(dir, refresh: false);
                var videoCount = siblings.Count(e => !e.IsDir && OpenListBackendService.IsVideo(e.Name));
                candidates = CollectCandidates(siblings, baseName, onlyVideo: videoCount == 1);
            }
            catch { }
        }

        var tracks = new List<SubtitleTrackInfo>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        foreach (var entry in candidates)
        {
            if (tracks.Count >= 6) break;
            if (!seen.Add(entry.Name)) continue;

            var subPath = (dir == "/" ? "" : dir) + "/" + entry.Name;
            try
            {
                var subDetail = await _backend.GetFileAsync(subPath);
                var subUrl = _backend.BuildOriginalUrl(subPath, subDetail);
                using var resp = await _backend.SharedHttp.GetAsync(subUrl);
                if (!resp.IsSuccessStatusCode) continue;
                var rawBytes = await resp.Content.ReadAsByteArrayAsync();
                if (rawBytes.Length == 0) continue;

                var ext = Path.GetExtension(entry.Name).TrimStart('.').ToLowerInvariant();
                var normalizedBytes = NormalizeToUtf8(rawBytes, ext);

                var hash = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(subPath)))[..16].ToLowerInvariant();
                var folder = Path.Combine(_paths.SubtitleCacheDir, hash);
                Directory.CreateDirectory(folder);

                var safeName = SanitizeFileName(entry.Name);
                var destPath = Path.Combine(folder, safeName);
                await File.WriteAllBytesAsync(destPath, normalizedBytes);

                var (label, lang, mime) = DescribeTrack(entry.Name, baseName, ext, tracks.Count);
                tracks.Add(new SubtitleTrackInfo(entry.Name, label, lang, ext, mime, destPath));
            }
            catch { }
        }

        return tracks;
    }

    public static byte[] NormalizeToUtf8(byte[] data, string fileExtension)
    {
        if (data.Length == 0) return data;
        var text = DecodeBestEffort(data);
        if (text.StartsWith('\uFEFF')) text = text[1..];
        text = text.Replace("\r\n", "\n").Replace("\r", "\n");
        if (fileExtension.Equals("srt", StringComparison.OrdinalIgnoreCase))
        {
            text = SrtDotTimestampRegex.Replace(text, "$1,$2");
        }
        return new UTF8Encoding(encoderShouldEmitUTF8Identifier: false).GetBytes(text);
    }

    private static string DecodeBestEffort(byte[] data)
    {
        // 1. Explicit BOM checks
        if (data.Length >= 4)
        {
            if (data[0] == 0xFF && data[1] == 0xFE && data[2] == 0x00 && data[3] == 0x00)
                return Encoding.UTF32.GetString(data, 4, data.Length - 4);
            if (data[0] == 0x00 && data[1] == 0x00 && data[2] == 0xFE && data[3] == 0xFF)
                return new UTF32Encoding(bigEndian: true, byteOrderMark: false).GetString(data, 4, data.Length - 4);
        }
        if (data.Length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF)
            return Encoding.UTF8.GetString(data, 3, data.Length - 3);
        if (data.Length >= 2)
        {
            if (data[0] == 0xFF && data[1] == 0xFE)
                return Encoding.Unicode.GetString(data, 2, data.Length - 2);
            if (data[0] == 0xFE && data[1] == 0xFF)
                return Encoding.BigEndianUnicode.GetString(data, 2, data.Length - 2);
        }

        // 2. Heuristic UTF-16 without BOM
        int sample = Math.Min(data.Length, 512);
        if (sample >= 16)
        {
            int evenNulls = 0, oddNulls = 0;
            for (int i = 0; i < sample; i++)
            {
                if (data[i] == 0)
                {
                    if ((i & 1) == 0) evenNulls++;
                    else oddNulls++;
                }
            }
            if (oddNulls > sample / 8 && evenNulls < sample / 16)
                return Encoding.Unicode.GetString(data);
            if (evenNulls > sample / 8 && oddNulls < sample / 16)
                return Encoding.BigEndianUnicode.GetString(data);
        }

        // 3. Strict UTF-8 validation
        try
        {
            var strictUtf8 = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);
            return strictUtf8.GetString(data);
        }
        catch { }

        // 4. Legacy East-Asian & Western codepages (strict pass first)
        int[] codePages = [54936, 950, 932, 51932, 51949, 1252, 28591];
        foreach (var cp in codePages)
        {
            try
            {
                var enc = Encoding.GetEncoding(cp, EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback);
                return enc.GetString(data);
            }
            catch { }
        }

        // 5. Fallback GB18030 lossy
        try
        {
            return Encoding.GetEncoding(54936).GetString(data);
        }
        catch
        {
            return Encoding.UTF8.GetString(data);
        }
    }

    private static List<OpenListEntry> CollectCandidates(List<OpenListEntry> entries, string baseName, bool onlyVideo)
    {
        var scored = new List<(OpenListEntry entry, int score)>();
        foreach (var e in entries)
        {
            if (e.IsDir) continue;
            var ext = Path.GetExtension(e.Name).TrimStart('.').ToLowerInvariant();
            if (!SupportedExts.Contains(ext)) continue;

            var stem = Path.GetFileNameWithoutExtension(e.Name).Normalize(NormalizationForm.FormC).ToLowerInvariant();
            if (stem == baseName)
                scored.Add((e, Score(e.Name, ext, 3)));
            else if (stem.StartsWith(baseName + ".") || stem.StartsWith(baseName + "_") || stem.StartsWith(baseName + "-"))
                scored.Add((e, Score(e.Name, ext, 2)));
            else if (onlyVideo)
                scored.Add((e, Score(e.Name, ext, 1)));
        }

        return scored
            .OrderByDescending(x => x.score)
            .ThenBy(x => x.entry.Name, StringComparer.OrdinalIgnoreCase)
            .Select(x => x.entry)
            .ToList();
    }

    private static int Score(string name, string ext, int tier)
    {
        var lower = name.ToLowerInvariant();
        int s = tier * 1000;
        if (ContainsAny(lower, "chs", "zh-cn", "zh_cn", "zh-hans", "hans", "简体", "简中", "简繁", "双语") || lower.Contains(".sc."))
            s += 300;
        else if (ContainsAny(lower, "cht", "zh-tw", "zh-hk", "zh-hant", "hant", "繁体", "繁中") || lower.Contains(".tc."))
            s += 240;
        else if (ContainsAny(lower, "zh", "chi", "zho", "中文", "中字"))
            s += 180;
        else if (ContainsAny(lower, ".en.", "eng"))
            s += 90;

        if (ext is "ass" or "ssa") s += 40;
        else if (ext == "srt") s += 25;
        else if (ext == "vtt") s += 10;
        return s;
    }

    private static (string label, string lang, string mime) DescribeTrack(string name, string baseName, string ext, int idx)
    {
        var lower = name.ToLowerInvariant();
        var stem = Path.GetFileNameWithoutExtension(name).Normalize(NormalizationForm.FormC);
        var suffix = stem.ToLowerInvariant().StartsWith(baseName)
            ? stem[baseName.Length..].Trim('.', '_', '-', ' ')
            : "";

        string lang;
        string tag;
        if (ContainsAny(lower, "chs", "zh-cn", "zh_cn", "zh-hans", "hans", "简体", "简中", "简繁", "双语") || lower.Contains(".sc."))
        {
            lang = "zh";
            tag = (lower.Contains("双语") || lower.Contains("eng")) ? "中英双语/简体" : "简体中文";
        }
        else if (ContainsAny(lower, "cht", "zh-tw", "zh-hk", "zh-hant", "hant", "繁体", "繁中") || lower.Contains(".tc."))
        {
            lang = "zh-Hant";
            tag = "繁体中文";
        }
        else if (ContainsAny(lower, "zh", "chi", "zho", "中文", "中字"))
        {
            lang = "zh";
            tag = "中文字幕";
        }
        else if (ContainsAny(lower, "jpn", ".ja.", "日语"))
        {
            lang = "ja";
            tag = "日语字幕";
        }
        else if (ContainsAny(lower, "eng", ".en.", "英文"))
        {
            lang = "en";
            tag = "英文字幕";
        }
        else if (!string.IsNullOrEmpty(suffix))
        {
            lang = "zh";
            tag = suffix;
        }
        else
        {
            lang = "zh";
            tag = $"外挂字幕 #{idx + 1}";
        }

        var mime = ext switch
        {
            "ass" or "ssa" => "text/x-ssa",
            "vtt" => "text/vtt",
            _ => "application/x-subrip"
        };
        return ($"{tag} (.{ext})", lang, mime);
    }

    private static bool ContainsAny(string hay, params string[] needles) =>
        needles.Any(n => hay.Contains(n, StringComparison.OrdinalIgnoreCase));

    private static string GetParentDirectory(string path)
    {
        var idx = path.LastIndexOf('/');
        return idx <= 0 ? "/" : path[..idx];
    }

    private static string SanitizeFileName(string name)
    {
        var invalid = Path.GetInvalidFileNameChars();
        var sb = new StringBuilder(name.Length);
        foreach (var ch in name)
            sb.Append(invalid.Contains(ch) ? '_' : ch);
        return sb.ToString();
    }
}
