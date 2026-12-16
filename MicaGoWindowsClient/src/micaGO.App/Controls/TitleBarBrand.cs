using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;

namespace MicaGo.App.Controls;

/// <summary>
/// Builds the top-left window title-bar icon and app name following Microsoft's
/// Windows 11 / WinUI 3 title bar guidelines: 32px standard bar, 16px leading
/// margin, 16×16 physical-pixel-decoded icon, 12px spacing, CaptionTextBlockStyle
/// (12px regular), and 0.5 opacity when the window is deactivated.
/// </summary>
internal static class TitleBarBrand
{
    private const double IconSize = 16;
    private const double DeactivatedOpacity = 0.5;

    public static FrameworkElement Create()
    {
        var content = new StackPanel
        {
            Margin = new Thickness(16, 0, 0, 0),
            Orientation = Orientation.Horizontal,
            VerticalAlignment = VerticalAlignment.Center,
            IsHitTestVisible = false,
            Spacing = 12,
        };
        var logoPath = Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.Windows.png");
        if (File.Exists(logoPath))
        {
            var logo = new Image
            {
                Width = IconSize,
                Height = IconSize,
                VerticalAlignment = VerticalAlignment.Center,
                Stretch = Stretch.Uniform,
            };
            content.Children.Add(logo);
            RoutedEventHandler? onLoaded = null;
            onLoaded = (_, _) =>
            {
                logo.Loaded -= onLoaded;
                _ = LoadLogoAsync(logo, logoPath);
            };
            logo.Loaded += onLoaded;
        }

        var title = new TextBlock
        {
            Text = "micaGO",
            VerticalAlignment = VerticalAlignment.Center,
            TextWrapping = TextWrapping.NoWrap,
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        if (Application.Current.Resources.TryGetValue("CaptionTextBlockStyle", out var styleResource)
            && styleResource is Style captionStyle)
        {
            title.Style = captionStyle;
        }
        else
        {
            title.FontSize = 12;
        }
        content.Children.Add(title);
        return content;
    }

    public static void SetWindowActive(FrameworkElement brand, bool active) =>
        brand.Opacity = active ? 1.0 : DeactivatedOpacity;

    private static async Task LoadLogoAsync(Image target, string path)
    {
        try
        {
            var scale = target.XamlRoot?.RasterizationScale is > 0 and var s ? s : 2.0;
            var decodePixels = Math.Clamp((int)Math.Ceiling(IconSize * scale), 16, 64);
            var file = await StorageFile.GetFileFromPathAsync(path);
            using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
            var source = new BitmapImage
            {
                DecodePixelType = DecodePixelType.Physical,
                DecodePixelWidth = decodePixels,
            };
            await source.SetSourceAsync(stream);
            target.Source = source;
        }
        catch
        {
            // A missing or damaged optional title-bar asset must never prevent
            // an unpackaged WinUI host from opening.
            target.Visibility = Visibility.Collapsed;
        }
    }
}
