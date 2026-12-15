using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;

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
/// GitHub Releases update checker and verified downloader.
///
/// Read-only and unauthenticated for checks; every failure path during checking
/// resolves to <see cref="UpdateCheckResult.Unknown"/> so an offline or
/// rate-limited check never blocks the app or raises a false alarm.
/// </summary>
public static class UpdateCheck
{
    public const string ReleasesApi = "https://api.github.com/repos/cinmou/MicaGo/releases/latest";
    public const string ReleasesPage = "https://github.com/cinmou/MicaGo/releases/latest";

    private static readonly Regex Sha256HexRegex = new("^[0-9a-f]{64}$", RegexOptions.Compiled);
    private static readonly Regex ChecksumLineRegex = new("^([0-9a-fA-F]{64})\\s+\\*?(.+)$", RegexOptions.Compiled);

    /// <summary>
    /// Splits a version into comparable numeric parts, ignoring a leading "v"
    /// and any pre-release/build suffix ("0.65.0-beta.1" → [0, 65, 0]).
    /// </summary>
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

    /// <summary>
    /// True when <paramref name="latest"/> is strictly newer. Missing trailing
    /// parts count as 0, so "0.65" == "0.65.0". For equal numeric versions, a
    /// stable build is newer than a pre-release ("0.65.0" > "0.65.0-beta.1").
    /// </summary>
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

    private static string? TrimmedOrNull(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        return value.Trim();
    }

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

    /// <summary>Parses a sha256sum manifest and returns the expected lowercase hex digest for <paramref name="fileName"/>.</summary>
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

    public static string? FormatByteSize(long? bytes)
    {
        if (bytes is null || bytes <= 0) return null;
        const double kb = 1024;
        const double mb = 1024 * 1024;
        if (bytes >= mb) return $"{bytes.Value / mb:0.0} MB";
        if (bytes >= kb) return $"{bytes.Value / kb:0} KB";
        return $"{bytes.Value} B";
    }

    public static string ToCacheJson(UpdateCheckResult result)
    {
        return JsonSerializer.Serialize(new CachedUpdateDto
        {
            Status = result.Status.ToString(),
            LatestVersion = result.LatestVersion,
            ReleaseUrl = result.ReleaseUrl,
            ReleaseNotes = result.ReleaseNotes,
            AssetName = result.AssetName,
            AssetDownloadUrl = result.AssetDownloadUrl,
            AssetSizeBytes = result.AssetSizeBytes,
            AssetSha256 = result.AssetSha256,
            ChecksumsUrl = result.ChecksumsUrl,
            HasPlatformAsset = result.HasPlatformAsset,
        });
    }

    /// <summary>Restores a cached result and re-evaluates it against <paramref name="currentVersion"/>.</summary>
    public static UpdateCheckResult? FromCacheJson(string raw, string currentVersion)
    {
        try
        {
            var dto = JsonSerializer.Deserialize<CachedUpdateDto>(raw);
            if (dto is null) return null;
            if (!Enum.TryParse<UpdateCheckStatus>(dto.Status, out var status)) return null;
            if (status is UpdateCheckStatus.Idle or UpdateCheckStatus.Checking or UpdateCheckStatus.Unknown) return null;
            var latest = TrimmedOrNull(dto.LatestVersion);
            var effectiveStatus = !string.IsNullOrEmpty(latest) && IsNewer(latest, currentVersion)
                ? UpdateCheckStatus.UpdateAvailable
                : UpdateCheckStatus.UpToDate;
            return new UpdateCheckResult(
                effectiveStatus,
                latest,
                SafeHttpsUrl(dto.ReleaseUrl) ?? ReleasesPage,
                TrimmedOrNull(dto.ReleaseNotes),
                TrimmedOrNull(dto.AssetName),
                SafeHttpsUrl(dto.AssetDownloadUrl),
                dto.AssetSizeBytes,
                NormalizeSha256(dto.AssetSha256),
                SafeHttpsUrl(dto.ChecksumsUrl),
                dto.HasPlatformAsset ?? true);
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
                    {
                        preferredAsset ??= asset;
                    }
                    else
                    {
                        fallbackAsset ??= asset;
                    }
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

    /// <summary>Asks GitHub for the newest release. Never throws.</summary>
    public static async Task<UpdateCheckResult> FetchAsync(
        HttpClient client,
        string currentVersion,
        CancellationToken cancellationToken = default)
    {
        try
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, ReleasesApi);
            request.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            request.Headers.TryAddWithoutValidation("X-GitHub-Api-Version", "2022-11-28");
            request.Headers.TryAddWithoutValidation("User-Agent", $"micaGO-windows/{currentVersion}");
            using var response = await client.SendAsync(request, cancellationToken);
            if (!response.IsSuccessStatusCode) return UpdateCheckResult.Unknown;
            return FromReleaseJson(await response.Content.ReadAsStringAsync(cancellationToken), currentVersion);
        }
        catch
        {
            return UpdateCheckResult.Unknown;
        }
    }

    /// <summary>Downloads and SHA-256-verifies the Windows installer into <paramref name="destinationPath"/>.</summary>
    public static async Task<string> DownloadAndVerifyAsync(
        HttpClient client,
        UpdateCheckResult result,
        string destinationPath,
        string currentVersion,
        IProgress<(long Received, long? Total)>? progress = null,
        CancellationToken cancellationToken = default)
    {
        if (!result.CanDirectDownload || result.AssetDownloadUrl is null || result.AssetName is null)
            throw new UpdateDownloadException("no_asset", "No direct download asset is available.");

        var userAgent = $"micaGO-windows/{currentVersion}";
        var partPath = destinationPath + ".part";
        try
        {
            var expectedSha256 = result.AssetSha256;
            if (expectedSha256 is null && result.ChecksumsUrl is not null)
            {
                using var sumRequest = new HttpRequestMessage(HttpMethod.Get, result.ChecksumsUrl);
                sumRequest.Headers.TryAddWithoutValidation("User-Agent", userAgent);
                using var sumResponse = await client.SendAsync(sumRequest, cancellationToken);
                if (sumResponse.IsSuccessStatusCode)
                {
                    var manifest = await sumResponse.Content.ReadAsStringAsync(cancellationToken);
                    expectedSha256 = ParseSha256ForFile(manifest, result.AssetName);
                }
            }

            var directory = Path.GetDirectoryName(destinationPath);
            if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
            if (File.Exists(partPath)) File.Delete(partPath);

            using var request = new HttpRequestMessage(HttpMethod.Get, result.AssetDownloadUrl);
            request.Headers.TryAddWithoutValidation("User-Agent", userAgent);
            using var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken);
            if (!response.IsSuccessStatusCode)
                throw new UpdateDownloadException($"http_{(int)response.StatusCode}", $"Download failed with HTTP {(int)response.StatusCode}.");

            var totalBytes = response.Content.Headers.ContentLength ?? result.AssetSizeBytes;
            long received = 0;

            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var source = await response.Content.ReadAsStreamAsync(cancellationToken))
            await using (var target = File.Create(partPath))
            {
                var buffer = new byte[64 * 1024];
                while (true)
                {
                    var read = await source.ReadAsync(buffer, cancellationToken);
                    if (read == 0) break;
                    await target.WriteAsync(buffer.AsMemory(0, read), cancellationToken);
                    hasher.AppendData(buffer, 0, read);
                    received += read;
                    progress?.Report((received, totalBytes));
                }
                await target.FlushAsync(cancellationToken);
            }

            var actualSha256 = Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant();
            if (expectedSha256 is not null && !string.Equals(actualSha256, expectedSha256, StringComparison.Ordinal))
                throw new UpdateDownloadException("checksum_mismatch", "Downloaded installer failed SHA-256 verification.");

            File.Move(partPath, destinationPath, overwrite: true);
            return destinationPath;
        }
        catch (OperationCanceledException)
        {
            TryDelete(partPath);
            throw;
        }
        catch (UpdateDownloadException)
        {
            TryDelete(partPath);
            throw;
        }
        catch (Exception ex)
        {
            TryDelete(partPath);
            throw new UpdateDownloadException("download_failed", ex.Message, ex);
        }
    }

    private static void TryDelete(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); } catch { }
    }

    private sealed class CachedUpdateDto
    {
        public string? Status { get; set; }
        public string? LatestVersion { get; set; }
        public string? ReleaseUrl { get; set; }
        public string? ReleaseNotes { get; set; }
        public string? AssetName { get; set; }
        public string? AssetDownloadUrl { get; set; }
        public long? AssetSizeBytes { get; set; }
        public string? AssetSha256 { get; set; }
        public string? ChecksumsUrl { get; set; }
        public bool? HasPlatformAsset { get; set; }
    }
}
