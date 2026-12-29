using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;
using MicaGo.Core.Utilities;

namespace MicaGo.App;

/// <summary>Small pure helpers for x:Bind function bindings in item templates.</summary>
public static class Ui
{
    private const int AvatarCacheLimit = 192;
    private static readonly LruCache<string, BitmapImage> AvatarCache = new(AvatarCacheLimit, StringComparer.OrdinalIgnoreCase);

    public static ImageSource? Image(string? path)
    {
        if (string.IsNullOrWhiteSpace(path)) return null;
        if (AvatarCache.TryGet(path, out var cached)) return cached;
        if (!File.Exists(path)) return null;
        var bitmap = new BitmapImage(new Uri(path))
        {
            DecodePixelWidth = 84,
            DecodePixelType = DecodePixelType.Logical,
        };
        AvatarCache.Set(path, bitmap);
        return bitmap;
    }

    public static ImageSource? ImageFull(string? path) =>
        string.IsNullOrWhiteSpace(path) || !File.Exists(path) ? null : new BitmapImage(new Uri(path));

    public static void ClearAvatarCache() => AvatarCache.Clear();

    public static Visibility CountVisibility(bool hasUnread, int count, bool muted) =>
        ChatUnreadSemantics.Badge(hasUnread, count, muted) == UnreadBadgeKind.Count ? Visibility.Visible : Visibility.Collapsed;

    public static Visibility BoolVisibility(bool value) =>
        value ? Visibility.Visible : Visibility.Collapsed;

    public static Visibility PinVisibility(bool pinned, bool hasUnread) =>
        pinned && !hasUnread ? Visibility.Visible : Visibility.Collapsed;

    public static string CountLabel(int count) => count > 9999 ? "9999+" : count.ToString();

    /// <summary>Flutter parity: muted conversations or uncounted unread use a dot.</summary>
    public static Visibility DotVisibility(bool hasUnread, int unreadCount, bool muted) =>
        ChatUnreadSemantics.Badge(hasUnread, unreadCount, muted) == UnreadBadgeKind.Dot ? Visibility.Visible : Visibility.Collapsed;
}
