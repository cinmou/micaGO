using System.Collections.Concurrent;
using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;

namespace MicaGo.App.Controls;

/// <summary>Metadata-rich URL card matching the Flutter client's UrlPreviewCard.</summary>
public sealed partial class LinkPreviewCard : UserControl
{
    private const int MaxHtmlBytes = 64 * 1024;
    private static readonly ConcurrentDictionary<string, Task<(LinkPreviewMetadata Metadata, bool Cacheable)>> Cache = new(StringComparer.OrdinalIgnoreCase);
    private readonly string _url;
    private readonly bool _compact;
    private readonly double _maxWidth;
    private CancellationTokenSource? _cts;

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
        Unloaded += OnUnloaded;
        _cts = new CancellationTokenSource();
        _ = LoadAsync(_cts.Token);
    }

    private void OnUnloaded(object sender, RoutedEventArgs e)
    {
        var cts = _cts;
        _cts = null;
        if (cts is null) return;
        try { cts.Cancel(); }
        finally { cts.Dispose(); }
    }

    private async Task LoadAsync(CancellationToken ct)
    {
        LinkPreviewMetadata metadata;
        try
        {
            if (Cache.Count > 200) Cache.Clear();
            var task = Cache.GetOrAdd(_url, FetchCoreAsync);
            var (result, cacheable) = await task.WaitAsync(ct);
            if (!cacheable)
                Cache.TryRemove(new KeyValuePair<string, Task<(LinkPreviewMetadata, bool)>>(_url, task));
            metadata = result;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            return;
        }
        catch
        {
            metadata = new LinkPreviewMetadata(_url);
        }

        if (ct.IsCancellationRequested) return;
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
            await PublicUriGuard.IsPublicUriAsync(imageUri, ct) &&
            !ct.IsCancellationRequested)
        {
            ImageClip.Visibility = Visibility.Visible;
            PreviewImage.Source = new BitmapImage(imageUri);
        }
    }

    private static async Task<(LinkPreviewMetadata Metadata, bool Cacheable)> FetchCoreAsync(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri))
            return (new LinkPreviewMetadata(url), true);
        try
        {
            var result = await PublicUriGuard.FetchAsync(
                uri,
                MaxHtmlBytes,
                shouldReadBody: ct => ct.Contains("html", StringComparison.OrdinalIgnoreCase)).ConfigureAwait(false);

            if (!result.SawResponse)
                return (new LinkPreviewMetadata(url), false);

            if (!result.IsSuccess)
                return (new LinkPreviewMetadata(url), true);

            var contentType = result.ContentType ?? string.Empty;
            if (contentType.StartsWith("image/", StringComparison.OrdinalIgnoreCase))
                return (new LinkPreviewMetadata(url, ImageUrl: result.FinalUri.AbsoluteUri), true);

            if (!contentType.Contains("html", StringComparison.OrdinalIgnoreCase) || result.Bytes is null)
                return (new LinkPreviewMetadata(url), true);

            var html = Encoding.UTF8.GetString(result.Bytes);
            return (LinkPreviewSemantics.ParseHtml(result.FinalUri.AbsoluteUri, html), true);
        }
        catch
        {
            return (new LinkPreviewMetadata(url), false);
        }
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
        {
            try { await Windows.System.Launcher.LaunchUriAsync(uri); } catch { }
        }
    }
}
