using System.Collections.Concurrent;
using System.Net.Http;
using System.Text;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;
using Windows.Storage;

namespace MicaGo.App.Services;

/// <summary>
/// Fetches and caches website favicons for the shared Links list via
/// MediaGalleryCache (memory LRU) + MediaCache (atomic disk `.favicon` files).
/// </summary>
internal static class FaviconService
{
    private const int MaxIconBytes = 256 * 1024;
    private const int MaxHtmlBytes = 64 * 1024;
    private static readonly TimeSpan NegativeTtl = TimeSpan.FromMinutes(10);
    private static readonly ConcurrentDictionary<string, DateTime> NegativeOrigins = new(StringComparer.OrdinalIgnoreCase);

    public static BitmapImage? TryGetMemoryBitmap(string? rawUrl)
    {
        if (!FaviconSemantics.TryNormalizeOrigin(rawUrl, out var origin)) return null;
        return MediaGalleryCache.TryGetFaviconBitmap(origin);
    }

    public static void ClearNegativeCache() => NegativeOrigins.Clear();

    public static async Task<BitmapImage?> LoadBitmapAsync(string? rawUrl, CancellationToken cancellationToken)
    {
        if (!FaviconSemantics.TryNormalizeOrigin(rawUrl, out var origin)) return null;
        if (MediaGalleryCache.TryGetFaviconBitmap(origin) is { } memHit) return memHit;

        if (NegativeOrigins.TryGetValue(origin, out var failedAt) &&
            DateTime.UtcNow - failedAt < NegativeTtl)
        {
            return null;
        }

        string? path;
        try
        {
            path = AppServices.Current.Media.TryGetFaviconPath(origin);
            if (path is null)
            {
                var pageUri = Uri.TryCreate(rawUrl?.Trim(), UriKind.Absolute, out var parsed)
                    ? parsed
                    : new Uri(origin);
                path = await AppServices.Current.Media.GetFaviconAsync(
                    origin,
                    async (output, ct) =>
                    {
                        var bytes = await FetchFaviconBytesAsync(origin, pageUri, ct).ConfigureAwait(false);
                        await output.WriteAsync(bytes, ct).ConfigureAwait(false);
                    },
                    cancellationToken);
            }
        }
        catch (NoFaviconException)
        {
            NegativeOrigins[origin] = DateTime.UtcNow;
            return null;
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
        {
            return null;
        }
        catch
        {
            // Transient/offline errors are not negative-cached so retries succeed later.
            return null;
        }

        if (string.IsNullOrEmpty(path) || cancellationToken.IsCancellationRequested) return null;
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(path);
            using var stream = await file.OpenAsync(FileAccessMode.Read);
            if (cancellationToken.IsCancellationRequested) return null;
            var bitmap = new BitmapImage
            {
                DecodePixelWidth = 40,
                DecodePixelType = DecodePixelType.Logical,
            };
            await bitmap.SetSourceAsync(stream);
            if (cancellationToken.IsCancellationRequested || !AppServices.Current.Media.AccessAllowed) return null;
            NegativeOrigins.TryRemove(origin, out _);
            MediaGalleryCache.PutFaviconBitmap(origin, bitmap);
            return bitmap;
        }
        catch
        {
            return null;
        }
    }

    private static async Task<byte[]> FetchFaviconBytesAsync(string origin, Uri pageUri, CancellationToken ct)
    {
        var originUri = new Uri(origin);
        var sawHttpResponse = false;

        var icoUri = new Uri(originUri, "/favicon.ico");
        var ico = await DownloadBoundedAsync(icoUri, MaxIconBytes, "image/png,image/webp,image/x-icon,image/*;q=0.8,*/*;q=0.1", ct).ConfigureAwait(false);
        if (ico.SawResponse) sawHttpResponse = true;
        if (ico.Bytes is not null && FaviconSemantics.IsSupportedImageBytes(ico.Bytes))
            return ico.Bytes;

        var html = await DownloadBoundedAsync(pageUri, MaxHtmlBytes, "text/html,application/xhtml+xml;q=0.9,*/*;q=0.1", ct).ConfigureAwait(false);
        if (html.SawResponse) sawHttpResponse = true;
        if (html.Bytes is { Length: > 0 })
        {
            var htmlText = Encoding.UTF8.GetString(html.Bytes);
            foreach (var candidate in FaviconSemantics.ExtractHtmlIconUrls(htmlText, pageUri).Take(3))
            {
                var icon = await DownloadBoundedAsync(candidate, MaxIconBytes, "image/png,image/webp,image/x-icon,image/*;q=0.8,*/*;q=0.1", ct).ConfigureAwait(false);
                if (icon.SawResponse) sawHttpResponse = true;
                if (icon.Bytes is not null && FaviconSemantics.IsSupportedImageBytes(icon.Bytes))
                    return icon.Bytes;
            }
        }

        if (sawHttpResponse) throw new NoFaviconException();
        throw new HttpRequestException("Favicon host unreachable.");
    }

    private static async Task<(byte[]? Bytes, bool SawResponse)> DownloadBoundedAsync(
        Uri uri,
        int maxBytes,
        string accept,
        CancellationToken ct)
    {
        try
        {
            var result = await PublicUriGuard.FetchAsync(uri, maxBytes, accept, cancellationToken: ct).ConfigureAwait(false);
            return (result.IsSuccess ? result.Bytes : null, result.SawResponse);
        }
        catch
        {
            return (null, false);
        }
    }

    private sealed class NoFaviconException : Exception;
}
