using System.Collections.Concurrent;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;

namespace MicaGo.App.Controls;

/// <summary>Metadata-rich URL card matching the Flutter client's UrlPreviewCard.</summary>
public sealed partial class LinkPreviewCard : UserControl
{
    private const int MaxHtmlBytes = 64 * 1024;
    private const int MaxRedirects = 3;
    private static readonly HttpClient Http = CreateHttpClient();
    private static readonly ConcurrentDictionary<string, Task<LinkPreviewMetadata>> Cache = new(StringComparer.OrdinalIgnoreCase);
    private readonly string _url;
    private readonly bool _compact;
    private readonly double _maxWidth;

    public LinkPreviewCard(string rawUrl, bool compact = false)
    {
        InitializeComponent();
        _url = LinkPreviewSemantics.NormalizeUrl(rawUrl) ?? rawUrl;
        _compact = compact;
        _maxWidth = compact ? 260 : 320;
        Card.MinWidth = compact ? 170 : 210;
        Card.MaxWidth = _maxWidth;
        PreviewImage.Width = _maxWidth;
        DescriptionText.MaxLines = compact ? 1 : 3;
        _ = LoadAsync();
    }

    private async Task LoadAsync()
    {
        LinkPreviewMetadata metadata;
        try
        {
            if (Cache.Count > 200) Cache.Clear();
            metadata = await Cache.GetOrAdd(_url, FetchAsync);
        }
        catch
        {
            metadata = new LinkPreviewMetadata(_url);
        }

        if (!metadata.HasDisplayContent)
        {
            Visibility = Visibility.Collapsed;
            return;
        }

        LoadingPanel.Visibility = Visibility.Collapsed;
        MetadataPanel.Visibility = Visibility.Visible;
        TitleText.Text = metadata.Title ?? metadata.Host;
        DescriptionText.Text = metadata.Description ?? string.Empty;
        DescriptionText.Visibility = string.IsNullOrWhiteSpace(metadata.Description) ? Visibility.Collapsed : Visibility.Visible;
        SiteText.Text = metadata.SiteName ?? metadata.Host;

        if (metadata.ImageUrl is { Length: > 0 } imageUrl &&
            Uri.TryCreate(imageUrl, UriKind.Absolute, out var imageUri) &&
            await IsPublicPreviewUriAsync(imageUri))
        {
            ImageClip.Visibility = Visibility.Visible;
            PreviewImage.Source = new BitmapImage(imageUri);
        }
    }

    private static async Task<LinkPreviewMetadata> FetchAsync(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var current)) return new LinkPreviewMetadata(url);
        for (var hop = 0; hop <= MaxRedirects; hop++)
        {
            if (!await IsPublicPreviewUriAsync(current)) return new LinkPreviewMetadata(url);
            using var response = await Http.GetAsync(current, HttpCompletionOption.ResponseHeadersRead);
            if ((int)response.StatusCode is >= 300 and < 400 && response.Headers.Location is { } location)
            {
                current = location.IsAbsoluteUri ? location : new Uri(current, location);
                continue;
            }
            if (!response.IsSuccessStatusCode) return new LinkPreviewMetadata(url);
            var contentType = response.Content.Headers.ContentType?.MediaType ?? string.Empty;
            if (contentType.StartsWith("image/", StringComparison.OrdinalIgnoreCase))
            {
                return new LinkPreviewMetadata(url, ImageUrl: current.AbsoluteUri);
            }
            if (!contentType.Contains("html", StringComparison.OrdinalIgnoreCase))
            {
                return new LinkPreviewMetadata(url);
            }
            var html = await ReadBoundedTextAsync(response.Content, MaxHtmlBytes);
            return LinkPreviewSemantics.ParseHtml(current.AbsoluteUri, html);
        }
        return new LinkPreviewMetadata(url);
    }

    private static async Task<string> ReadBoundedTextAsync(HttpContent content, int maxBytes)
    {
        await using var stream = await content.ReadAsStreamAsync();
        using var buffer = new MemoryStream(Math.Min(maxBytes, 16384));
        var chunk = new byte[4096];
        var remaining = maxBytes;
        while (remaining > 0)
        {
            var read = await stream.ReadAsync(chunk.AsMemory(0, Math.Min(chunk.Length, remaining)));
            if (read <= 0) break;
            buffer.Write(chunk, 0, read);
            remaining -= read;
        }
        return Encoding.UTF8.GetString(buffer.GetBuffer(), 0, (int)buffer.Length);
    }

    internal static async Task<bool> IsPublicPreviewUriAsync(Uri uri)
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
            var addresses = await Dns.GetHostAddressesAsync(host);
            return addresses.Length > 0 && addresses.All(IsPublicIp);
        }
        catch
        {
            return false;
        }
    }

    internal static bool IsPublicIp(IPAddress address)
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

    private void PreviewImage_ImageOpened(object sender, RoutedEventArgs e)
    {
        if (PreviewImage.Source is not BitmapImage bitmap || bitmap.PixelHeight <= 0) return;
        var aspect = Math.Clamp((double)bitmap.PixelWidth / bitmap.PixelHeight, 0.45, 2.4);
        var minWidth = _compact ? 170d : 210d;
        var width = aspect >= 1 ? _maxWidth : Math.Clamp(_maxWidth * aspect, minWidth, _maxWidth);
        PreviewImage.Width = width;
        PreviewImage.Height = Math.Clamp(width / aspect, 90, _compact ? 220 : 300);
    }

    private void PreviewImage_ImageFailed(object sender, ExceptionRoutedEventArgs e) => ImageClip.Visibility = Visibility.Collapsed;

    private async void Card_Tapped(object sender, TappedRoutedEventArgs e)
    {
        e.Handled = true;
        if (Uri.TryCreate(_url, UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https")
            await Windows.System.Launcher.LaunchUriAsync(uri);
    }

    private static HttpClient CreateHttpClient()
    {
        var handler = new HttpClientHandler { AllowAutoRedirect = false };
        var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(6) };
        client.DefaultRequestHeaders.UserAgent.Add(new ProductInfoHeaderValue("micaGO", "1.0"));
        return client;
    }
}
