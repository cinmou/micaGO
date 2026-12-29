using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;

namespace MicaGo.Infrastructure.Connection;

public sealed record PublicFetchResult(
    bool SawResponse,
    bool IsSuccess,
    Uri FinalUri,
    string? ContentType,
    byte[]? Bytes);

/// <summary>
/// Shared SSRF guard and bounded public HTTP fetcher used for untrusted remote
/// previews (link previews, favicons). Disables automatic redirects and verifies
/// public IP resolution before every hop.
/// </summary>
public static class PublicUriGuard
{
    private static readonly HttpClient Http = CreateHttpClient();

    private static HttpClient CreateHttpClient()
    {
        var handler = new HttpClientHandler { AllowAutoRedirect = false };
        var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(6) };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("micaGO", "1.0"));
        return client;
    }

    public static async Task<bool> IsPublicUriAsync(Uri uri, CancellationToken cancellationToken = default)
    {
        if (uri.Scheme is not ("http" or "https")) return false;
        var host = uri.IdnHost.Trim().TrimEnd('.');
        if (host.Length == 0 ||
            string.Equals(host, "localhost", StringComparison.OrdinalIgnoreCase) ||
            host.EndsWith(".localhost", StringComparison.OrdinalIgnoreCase) ||
            host.EndsWith(".local", StringComparison.OrdinalIgnoreCase) ||
            host.EndsWith(".internal", StringComparison.OrdinalIgnoreCase))
        {
            return false;
        }
        if (IPAddress.TryParse(host, out var literal)) return IsPublicIp(literal);
        try
        {
            var addresses = await Dns.GetHostAddressesAsync(host, cancellationToken).ConfigureAwait(false);
            return addresses.Length > 0 && addresses.All(IsPublicIp);
        }
        catch
        {
            return false;
        }
    }

    public static bool IsPublicIp(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (IPAddress.IsLoopback(address)) return false;
        if (address.AddressFamily == AddressFamily.InterNetwork)
        {
            var b = address.GetAddressBytes();
            if (b[0] == 0 || b[0] == 10 || b[0] == 127) return false;
            if (b[0] == 100 && b[1] is >= 64 and <= 127) return false; // CGNAT / Tailscale
            if (b[0] == 169 && b[1] == 254) return false; // link-local
            if (b[0] == 172 && b[1] is >= 16 and <= 31) return false; // RFC1918
            if (b[0] == 192 && b[1] == 168) return false; // RFC1918
            if (b[0] >= 224) return false; // multicast / reserved
            return true;
        }
        if (address.AddressFamily == AddressFamily.InterNetworkV6)
        {
            if (address.Equals(IPAddress.IPv6Any) || address.IsIPv6LinkLocal || address.IsIPv6SiteLocal || address.IsIPv6Multicast)
                return false;
            var b = address.GetAddressBytes();
            if ((b[0] & 0xFE) == 0xFC) return false; // fc00::/7 ULA
            return true;
        }
        return false;
    }

    public static async Task<PublicFetchResult> FetchAsync(
        Uri uri,
        int maxBytes,
        string? accept = null,
        int maxRedirects = 3,
        Func<string, bool>? shouldReadBody = null,
        CancellationToken cancellationToken = default)
    {
        var current = uri;
        var sawResponse = false;
        for (var hop = 0; hop <= maxRedirects; hop++)
        {
            if (!await IsPublicUriAsync(current, cancellationToken).ConfigureAwait(false))
                return new PublicFetchResult(sawResponse, false, current, null, null);

            using var request = new HttpRequestMessage(HttpMethod.Get, current);
            if (!string.IsNullOrEmpty(accept))
                request.Headers.TryAddWithoutValidation("Accept", accept);

            using var response = await Http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, cancellationToken).ConfigureAwait(false);
            sawResponse = true;

            if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
            {
                current = location.IsAbsoluteUri ? location : new Uri(current, location);
                continue;
            }

            var contentType = response.Content.Headers.ContentType?.MediaType;
            if (!response.IsSuccessStatusCode)
                return new PublicFetchResult(true, false, current, contentType, null);

            if (shouldReadBody is not null && !shouldReadBody(contentType ?? string.Empty))
                return new PublicFetchResult(true, true, current, contentType, null);

            var bytes = await ReadBoundedBytesAsync(response.Content, maxBytes, cancellationToken).ConfigureAwait(false);
            return new PublicFetchResult(true, true, current, contentType, bytes);
        }

        return new PublicFetchResult(sawResponse, false, current, null, null);
    }

    private static async Task<byte[]> ReadBoundedBytesAsync(HttpContent content, int maxBytes, CancellationToken ct)
    {
        await using var stream = await content.ReadAsStreamAsync(ct).ConfigureAwait(false);
        using var buffer = new MemoryStream(Math.Min(maxBytes, 16384));
        var chunk = new byte[8192];
        var remaining = maxBytes;
        while (remaining > 0)
        {
            var read = await stream.ReadAsync(chunk.AsMemory(0, Math.Min(chunk.Length, remaining)), ct).ConfigureAwait(false);
            if (read <= 0) break;
            buffer.Write(chunk, 0, read);
            remaining -= read;
        }
        return buffer.ToArray();
    }
}
