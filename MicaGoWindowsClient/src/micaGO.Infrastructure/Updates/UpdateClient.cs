using System.Security.Cryptography;
using MicaGo.Core.Models;

namespace MicaGo.Infrastructure.Updates;

/// <summary>
/// GitHub Releases HTTP client and SHA-256 verified installer downloader.
/// Shares a single <see cref="HttpClient"/> with per-operation cancellation timeouts.
/// </summary>
public static class UpdateClient
{
    private static readonly TimeSpan CheckTimeout = TimeSpan.FromSeconds(10);
    private static readonly HttpClient SharedHttp = new() { Timeout = Timeout.InfiniteTimeSpan };

    /// <summary>Asks GitHub for the newest release. Never throws.</summary>
    public static async Task<UpdateCheckResult> FetchAsync(
        string currentVersion,
        CancellationToken cancellationToken = default,
        HttpClient? client = null)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            timeoutCts.CancelAfter(CheckTimeout);
            using var request = new HttpRequestMessage(HttpMethod.Get, UpdateCheck.ReleasesApi);
            request.Headers.TryAddWithoutValidation("Accept", "application/vnd.github+json");
            request.Headers.TryAddWithoutValidation("X-GitHub-Api-Version", "2022-11-28");
            request.Headers.TryAddWithoutValidation("User-Agent", $"micaGO-windows/{currentVersion}");
            using var response = await (client ?? SharedHttp).SendAsync(request, timeoutCts.Token).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode) return UpdateCheckResult.Unknown;
            return UpdateCheck.FromReleaseJson(
                await response.Content.ReadAsStringAsync(timeoutCts.Token).ConfigureAwait(false),
                currentVersion);
        }
        catch
        {
            return UpdateCheckResult.Unknown;
        }
    }

    /// <summary>Downloads and SHA-256-verifies the Windows installer into <paramref name="destinationPath"/>.</summary>
    public static async Task<string> DownloadAndVerifyAsync(
        UpdateCheckResult result,
        string destinationPath,
        string currentVersion,
        IProgress<(long Received, long? Total)>? progress = null,
        CancellationToken cancellationToken = default,
        HttpClient? client = null)
    {
        if (!result.CanDirectDownload || result.AssetDownloadUrl is null || result.AssetName is null)
            throw new UpdateDownloadException("no_asset", "No direct download asset is available.");

        var http = client ?? SharedHttp;
        var userAgent = $"micaGO-windows/{currentVersion}";
        var partPath = destinationPath + ".part";
        try
        {
            var expectedSha256 = result.AssetSha256;
            if (expectedSha256 is null && result.ChecksumsUrl is not null)
            {
                using var sumRequest = new HttpRequestMessage(HttpMethod.Get, result.ChecksumsUrl);
                sumRequest.Headers.TryAddWithoutValidation("User-Agent", userAgent);
                using var sumResponse = await http.SendAsync(sumRequest, cancellationToken).ConfigureAwait(false);
                if (sumResponse.IsSuccessStatusCode)
                {
                    var manifest = await sumResponse.Content.ReadAsStringAsync(cancellationToken).ConfigureAwait(false);
                    expectedSha256 = UpdateCheck.ParseSha256ForFile(manifest, result.AssetName);
                }
            }

            var directory = Path.GetDirectoryName(destinationPath);
            if (!string.IsNullOrEmpty(directory)) Directory.CreateDirectory(directory);
            if (File.Exists(partPath)) File.Delete(partPath);

            using var request = new HttpRequestMessage(HttpMethod.Get, result.AssetDownloadUrl);
            request.Headers.TryAddWithoutValidation("User-Agent", userAgent);
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken).ConfigureAwait(false);
            if (!response.IsSuccessStatusCode)
                throw new UpdateDownloadException($"http_{(int)response.StatusCode}", $"Download failed with HTTP {(int)response.StatusCode}.");

            var totalBytes = response.Content.Headers.ContentLength ?? result.AssetSizeBytes;
            long received = 0;

            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var source = await response.Content.ReadAsStreamAsync(cancellationToken).ConfigureAwait(false))
            await using (var target = File.Create(partPath))
            {
                var buffer = new byte[64 * 1024];
                while (true)
                {
                    var read = await source.ReadAsync(buffer, cancellationToken).ConfigureAwait(false);
                    if (read == 0) break;
                    await target.WriteAsync(buffer.AsMemory(0, read), cancellationToken).ConfigureAwait(false);
                    hasher.AppendData(buffer, 0, read);
                    received += read;
                    progress?.Report((received, totalBytes));
                }
                await target.FlushAsync(cancellationToken).ConfigureAwait(false);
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
}
