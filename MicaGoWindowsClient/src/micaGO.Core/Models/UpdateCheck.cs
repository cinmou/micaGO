using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;
using MicaGo.Core.Utilities;

namespace MicaGo.Core.Models;

/// <summary>Outcome of an update check against the project's GitHub releases.</summary>
public enum UpdateCheckStatus { Idle, Checking, UpToDate, UpdateAvailable, Unknown }

/// <param name="Status">What the check concluded.</param>
/// <param name="LatestVersion">Newest published version (no leading "v"), when known.</param>
/// <param name="ReleaseUrl">Where to send the user to view release details.</param>
/// <param name="ReleaseNotes">Trimmed markdown release notes body, when present.</param>
/// <param name="AssetName">Matched Windows installer filename, when present.</param>
/// <param name="AssetDownloadUrl">Direct HTTPS download URL for the matched asset.</param>
/// <param name="AssetSizeBytes">Size of the matched installer in bytes, when known.</param>
/// <param name="AssetSha256">Lowercase SHA-256 hex digest for the matched asset, when known upfront.</param>
/// <param name="ChecksumsUrl">Direct HTTPS URL to the release's SHA256SUMS manifest, when present.</param>
/// <param name="HasPlatformAsset">False only when the release lists assets but none match Windows.</param>
public sealed record UpdateCheckResult(
    UpdateCheckStatus Status,
    string? LatestVersion = null,
    string ReleaseUrl = UpdateCheck.ReleasesPage,
    string? ReleaseNotes = null,
    string? AssetName = null,
    string? AssetDownloadUrl = null,
    long? AssetSizeBytes = null,
    string? AssetSha256 = null,
    string? ChecksumsUrl = null,
    bool HasPlatformAsset = true)
{
    public static readonly UpdateCheckResult Unknown = new(UpdateCheckStatus.Unknown);

    public bool IsUpdateAvailable =>
        Status == UpdateCheckStatus.UpdateAvailable && !string.IsNullOrWhiteSpace(LatestVersion);

    public bool CanDirectDownload =>
        !string.IsNullOrWhiteSpace(AssetDownloadUrl) &&
        AssetDownloadUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase) &&
        !string.IsNullOrWhiteSpace(AssetName);
}

public sealed class UpdateDownloadException(string code, string message, Exception? inner = null)
    : Exception(message, inner)
{
    public string Code { get; } = code;
}

/// <summary>
/// Pure GitHub Releases version comparison, manifest parsing, and cache serialization.
/// </summary>
public static class UpdateCheck
{
    public const string ReleasesApi = "https://api.github.com/repos/cinmou/MicaGo/releases/latest";
    public const string ReleasesPage = "https://github.com/cinmou/MicaGo/releases/latest";

    private static readonly Regex Sha256HexRegex = new("^[0-9a-f]{64}$", RegexOptions.Compiled);
    private static readonly Regex ChecksumLineRegex = new("^([0-9a-fA-F]{64})\\s+\\*?(.+)$", RegexOptions.Compiled);
    private static readonly JsonSerializerOptions CacheJsonOptions = new()
    {
        IgnoreReadOnlyProperties = true,
        Converters = { new JsonStringEnumConverter() },
    };

    public static int[] VersionParts(string raw)
    {
        var value = raw.Trim();
        while (value.Length > 0 && (value[0] == 'v' || value[0] == 'V')) value = value[1..];
        var cut = value.IndexOfAny(['-', '+', ' ']);
        if (cut > 0) value = value[..cut];
        return value.Split('.', StringSplitOptions.RemoveEmptyEntries)
            .Select(part => int.TryParse(new string(part.Where(char.IsDigit).ToArray()), out var number) ? number : 0)
            .ToArray();
    }

    private static string? ExtractPrerelease(string raw)
    {
        var value = raw.Trim();
        while (value.Length > 0 && (value[0] == 'v' || value[0] == 'V')) value = value[1..];
        var plus = value.IndexOf('+');
        if (plus >= 0) value = value[..plus];
        var dash = value.IndexOf('-');
        if (dash < 0 || dash == value.Length - 1) return null;
        var pre = value[(dash + 1)..].Trim();
        return string.IsNullOrEmpty(pre) ? null : pre;
    }

    private static int ComparePrerelease(string a, string b)
    {
        var partsA = a.Split('.');
        var partsB = b.Split('.');
        var length = Math.Max(partsA.Length, partsB.Length);
        for (var i = 0; i < length; i++)
        {
            if (i >= partsA.Length) return -1;
            if (i >= partsB.Length) return 1;
            var pa = partsA[i];
            var pb = partsB[i];
            if (string.Equals(pa, pb, StringComparison.Ordinal)) continue;
            var isNumA = int.TryParse(pa, out var na);
            var isNumB = int.TryParse(pb, out var nb);
            if (isNumA && isNumB) return na.CompareTo(nb);
            if (isNumA) return -1;
            if (isNumB) return 1;
            return string.Compare(pa, pb, StringComparison.Ordinal);
        }
        return 0;
    }

    public static bool IsNewer(string latest, string current)
    {
        var a = VersionParts(latest);
        var b = VersionParts(current);
        for (var index = 0; index < Math.Max(a.Length, b.Length); index++)
        {
            var left = index < a.Length ? a[index] : 0;
            var right = index < b.Length ? b[index] : 0;
            if (left != right) return left > right;
        }
        var preA = ExtractPrerelease(latest);
        var preB = ExtractPrerelease(current);
        if (preA is null && preB is null) return false;
        if (preA is null && preB is not null) return true;
        if (preA is not null && preB is null) return false;
        return ComparePrerelease(preA!, preB!) > 0;
    }

    private static string? TrimmedOrNull(string? value) =>
        string.IsNullOrWhiteSpace(value) ? null : value.Trim();

    private static string? SafeHttpsUrl(string? raw)
    {
        var trimmed = TrimmedOrNull(raw);
        if (trimmed is null) return null;
        if (!Uri.TryCreate(trimmed, UriKind.Absolute, out var uri)) return null;
        if (!string.Equals(uri.Scheme, Uri.UriSchemeHttps, StringComparison.OrdinalIgnoreCase) || string.IsNullOrWhiteSpace(uri.Host))
            return null;
        return trimmed;
    }

    private static string? NormalizeSha256(string? raw)
    {
        var value = TrimmedOrNull(raw)?.ToLowerInvariant();
        if (value is null) return null;
        if (value.StartsWith("sha256:", StringComparison.Ordinal)) value = value[7..].Trim();
        return Sha256HexRegex.IsMatch(value) ? value : null;
    }

    public static string? ParseSha256ForFile(string body, string fileName)
    {
        var target = fileName.Trim();
        if (string.IsNullOrEmpty(target)) return null;
        using var reader = new StringReader(body);
        while (reader.ReadLine() is { } rawLine)
        {
            var line = rawLine.Trim();
            if (line.Length == 0 || line.StartsWith('#')) continue;
            var match = ChecksumLineRegex.Match(line);
            if (!match.Success) continue;
            var listed = match.Groups[2].Value.Trim();
            if (listed.StartsWith("./", StringComparison.Ordinal)) listed = listed[2..];
            if (string.Equals(listed, target, StringComparison.Ordinal))
                return match.Groups[1].Value.ToLowerInvariant();
        }
        return null;
    }

    public static string? FormatByteSize(long? bytes) => ByteSizeFormatter.FormatOrNull(bytes);

    public static string ToCacheJson(UpdateCheckResult result) =>
        JsonSerializer.Serialize(result, CacheJsonOptions);

    /// <summary>Restores a cached result and re-evaluates it against <paramref name="currentVersion"/>.</summary>
    public static UpdateCheckResult? FromCacheJson(string raw, string currentVersion)
    {
        try
        {
            var parsed = JsonSerializer.Deserialize<UpdateCheckResult>(raw, CacheJsonOptions);
            if (parsed is null) return null;
            if (parsed.Status is UpdateCheckStatus.Idle or UpdateCheckStatus.Checking or UpdateCheckStatus.Unknown) return null;
            var latest = TrimmedOrNull(parsed.LatestVersion);
            var effectiveStatus = !string.IsNullOrEmpty(latest) && IsNewer(latest, currentVersion)
                ? UpdateCheckStatus.UpdateAvailable
                : UpdateCheckStatus.UpToDate;
            return new UpdateCheckResult(
                effectiveStatus,
                latest,
                SafeHttpsUrl(parsed.ReleaseUrl) ?? ReleasesPage,
                TrimmedOrNull(parsed.ReleaseNotes),
                TrimmedOrNull(parsed.AssetName),
                SafeHttpsUrl(parsed.AssetDownloadUrl),
                parsed.AssetSizeBytes,
                NormalizeSha256(parsed.AssetSha256),
                SafeHttpsUrl(parsed.ChecksumsUrl),
                parsed.HasPlatformAsset);
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Pure: turns a releases-API body into a result (no I/O).</summary>
    public static UpdateCheckResult FromReleaseJson(string body, string currentVersion)
    {
        try
        {
            using var document = JsonDocument.Parse(body);
            var root = document.RootElement;
            if (root.ValueKind != JsonValueKind.Object) return UpdateCheckResult.Unknown;
            if (root.TryGetProperty("draft", out var draft) && draft.ValueKind == JsonValueKind.True)
                return UpdateCheckResult.Unknown;
            if (root.TryGetProperty("prerelease", out var prerelease) && prerelease.ValueKind == JsonValueKind.True)
                return UpdateCheckResult.Unknown;
            if (!root.TryGetProperty("tag_name", out var tagElement)) return UpdateCheckResult.Unknown;
            var tag = tagElement.GetString()?.Trim();
            if (string.IsNullOrEmpty(tag)) return UpdateCheckResult.Unknown;

            var url = root.TryGetProperty("html_url", out var urlElement) ? SafeHttpsUrl(urlElement.GetString()) : null;
            var notes = root.TryGetProperty("body", out var bodyElement) && bodyElement.ValueKind == JsonValueKind.String
                ? TrimmedOrNull(bodyElement.GetString())
                : null;
            var version = tag.TrimStart('v', 'V');

            string? assetName = null;
            string? assetUrl = null;
            long? assetSize = null;
            string? assetSha256 = null;
            string? checksumsUrl = null;
            var assetCount = 0;

            if (root.TryGetProperty("assets", out var assetsElement) && assetsElement.ValueKind == JsonValueKind.Array)
            {
                JsonElement? fallbackAsset = null;
                JsonElement? preferredAsset = null;
                foreach (var asset in assetsElement.EnumerateArray())
                {
                    if (asset.ValueKind != JsonValueKind.Object) continue;
                    assetCount++;
                    var name = asset.TryGetProperty("name", out var nameEl) ? TrimmedOrNull(nameEl.GetString()) : null;
                    var dl = asset.TryGetProperty("browser_download_url", out var dlEl) ? SafeHttpsUrl(dlEl.GetString()) : null;
                    if (name is null || dl is null) continue;
                    if (string.Equals(name, "SHA256SUMS", StringComparison.OrdinalIgnoreCase))
                    {
                        checksumsUrl ??= dl;
                        continue;
                    }
                    if (!name.EndsWith(".exe", StringComparison.OrdinalIgnoreCase)) continue;
                    if (name.Contains("windows", StringComparison.OrdinalIgnoreCase))
                        preferredAsset ??= asset;
                    else
                        fallbackAsset ??= asset;
                }

                var chosen = preferredAsset ?? fallbackAsset;
                if (chosen is { } match)
                {
                    assetName = match.TryGetProperty("name", out var n) ? TrimmedOrNull(n.GetString()) : null;
                    assetUrl = match.TryGetProperty("browser_download_url", out var u) ? SafeHttpsUrl(u.GetString()) : null;
                    if (match.TryGetProperty("size", out var s) && s.TryGetInt64(out var sizeValue))
                        assetSize = sizeValue;
                    if (match.TryGetProperty("digest", out var d) && d.ValueKind == JsonValueKind.String)
                        assetSha256 = NormalizeSha256(d.GetString());
                }
            }

            var hasPlatformAsset = assetCount == 0 || assetUrl is not null;

            return new UpdateCheckResult(
                IsNewer(tag, currentVersion) ? UpdateCheckStatus.UpdateAvailable : UpdateCheckStatus.UpToDate,
                version,
                url ?? ReleasesPage,
                notes,
                assetName,
                assetUrl,
                assetSize,
                assetSha256,
                checksumsUrl,
                hasPlatformAsset);
        }
        catch
        {
            return UpdateCheckResult.Unknown;
        }
    }
}
