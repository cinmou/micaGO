using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.App.Services;
using MicaGo.Core.Models;

namespace MicaGo.App.Controls;

/// <summary>
/// Renders message text using the bundled FluentFlags 256×256 3D PNGs for
/// country/subdivision flag emoji (262 sequences omitted by Windows Segoe UI
/// Emoji) and DPI-aware Twemoji SVGs for Unicode Emoji 17 fallback sequences.
/// Sizing and sidebearings are calibrated to match native Segoe UI Emoji glyphs
/// at the same FontSize (both inline and 1–3 jumbo emoji bubbles).
/// </summary>
internal static class FlagEmojiTextRenderer
{
    // FluentFlags PNGs have a 224×160 opaque flag centered in a 256×256 canvas
    // (87.5% width, 6.25% left/right transparent padding). Native Segoe UI Emoji
    // flags render ~0.98×FontSize wide with ~0.075×FontSize left and ~0.20×FontSize
    // right sidebearing, so scaling the PNG canvas to 1.12×FontSize with
    // right margin 0.13×FontSize aligns opaque width, height, and right edge with
    // native Segoe UI Emoji glyphs.
    private const double FlagBoxScale = 1.12;
    private const double SvgBoxScale = 1.02;

    private static readonly List<WeakReference<RichTextBlock>> AttachedTargets = [];

    public static readonly DependencyProperty EmojiTextProperty =
        DependencyProperty.RegisterAttached(
            "EmojiText",
            typeof(string),
            typeof(FlagEmojiTextRenderer),
            new PropertyMetadata(string.Empty, OnEmojiTextChanged));

    public static string GetEmojiText(DependencyObject obj) => (string)obj.GetValue(EmojiTextProperty);
    public static void SetEmojiText(DependencyObject obj, string value) => obj.SetValue(EmojiTextProperty, value);

    private static void OnEmojiTextChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is not RichTextBlock target) return;
        TrackAttachedTarget(target);
        var text = e.NewValue as string ?? string.Empty;
        SetText(target, text, target.FontSize, AppServices.Current.Appearance.TwemojiFlagsEnabled);
    }

    public static void RefreshAttachedTargets()
    {
        var replaceFlags = AppServices.Current.Appearance.TwemojiFlagsEnabled;
        for (var i = AttachedTargets.Count - 1; i >= 0; i--)
        {
            if (!AttachedTargets[i].TryGetTarget(out var target))
            {
                AttachedTargets.RemoveAt(i);
                continue;
            }
            var text = GetEmojiText(target) ?? string.Empty;
            SetText(target, text, target.FontSize, replaceFlags);
        }
    }

    private static void TrackAttachedTarget(RichTextBlock target)
    {
        for (var i = AttachedTargets.Count - 1; i >= 0; i--)
        {
            if (!AttachedTargets[i].TryGetTarget(out var existing))
            {
                AttachedTargets.RemoveAt(i);
                continue;
            }
            if (ReferenceEquals(existing, target)) return;
        }
        AttachedTargets.Add(new WeakReference<RichTextBlock>(target));
    }

    public static void SetText(RichTextBlock target, string text, double fontSize, bool replaceFlags)
    {
        var paragraph = new Paragraph();
        var scale = target.XamlRoot?.RasterizationScale is > 0 and var s ? s : 2.0;
        var flagSize = fontSize * FlagBoxScale;
        var svgSize = fontSize * SvgBoxScale;
        var flagPixels = Math.Clamp((int)Math.Ceiling(flagSize * scale), 16, 256);
        var svgPixels = Math.Clamp((int)Math.Ceiling(svgSize * scale), 16, 256);

        try
        {
            var segments = FlagEmojiSemantics.Split(text, replaceFlags, includeEmoji17: true);
            foreach (var segment in segments)
            {
                if (!segment.HasAsset)
                {
                    paragraph.Inlines.Add(new Run { Text = segment.Text });
                    continue;
                }

                if (segment.IsFlag && (segment.PngStem ?? FlagEmojiSemantics.FlagPngStem(segment.AssetKey)) is { } stem)
                {
                    var bitmap = new BitmapImage(new Uri($"ms-appx:///Assets/FluentFlags/{stem}.png"))
                    {
                        DecodePixelType = DecodePixelType.Physical,
                        DecodePixelWidth = flagPixels,
                    };
                    var flagMargin = new Thickness(
                        fontSize * 0.005,
                        0,
                        Math.Max(1, fontSize * 0.13),
                        -Math.Max(1, fontSize * 0.15));
                    var flagImage = CreateInlineImage(flagSize, flagMargin, bitmap);
                    var container = new InlineUIContainer { Child = flagImage };
                    var fallbackText = segment.Text;
                    bitmap.ImageFailed += (_, _) => container.Child = CreateFallbackText(fallbackText, fontSize);
                    paragraph.Inlines.Add(container);
                    continue;
                }

                var svg = new SvgImageSource(new Uri($"ms-appx:///Assets/TwemojiEmoji17/{segment.AssetKey}.svg"))
                {
                    RasterizePixelWidth = svgPixels,
                    RasterizePixelHeight = svgPixels,
                };
                var svgMargin = new Thickness(
                    Math.Max(0.5, fontSize * 0.05),
                    0,
                    Math.Max(1, fontSize * 0.18),
                    -Math.Max(1, fontSize * 0.15));
                var emojiImage = CreateInlineImage(svgSize, svgMargin, svg);
                var emojiContainer = new InlineUIContainer { Child = emojiImage };
                // SvgImageSource fails asynchronously (a missing asset never
                // reaches the catch below) — swap the platform glyph back in so
                // an unmapped sequence renders as text instead of a blank gap.
                var fallbackEmojiText = segment.Text;
                svg.OpenFailed += (_, _) => emojiContainer.Child = CreateFallbackText(fallbackEmojiText, fontSize);
                paragraph.Inlines.Add(emojiContainer);
            }
        }
        catch
        {
            // A malformed third-party asset must never take down the message
            // surface. Fall back to the platform glyphs for this block.
            paragraph = new Paragraph();
            paragraph.Inlines.Add(new Run { Text = text });
        }

        target.Blocks.Clear();
        target.Blocks.Add(paragraph);
    }

    private static Image CreateInlineImage(double boxSize, Thickness margin, ImageSource source) => new()
    {
        Width = boxSize,
        Height = boxSize,
        Margin = margin,
        Stretch = Stretch.Uniform,
        Source = source,
        IsHitTestVisible = false,
    };

    private static TextBlock CreateFallbackText(string text, double fontSize) => new()
    {
        Text = text,
        FontSize = fontSize,
        IsHitTestVisible = false,
    };
}
