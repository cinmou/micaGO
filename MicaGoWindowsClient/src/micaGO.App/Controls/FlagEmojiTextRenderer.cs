using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;

namespace MicaGo.App.Controls;

/// <summary>
/// Renders message text using the bundled FluentFlags COLR v1 color font for
/// country/subdivision flag emoji (262 sequences omitted by Windows Segoe UI
/// Emoji) and Twemoji SVGs for Unicode Emoji 17 fallback sequences.
/// </summary>
internal static class FlagEmojiTextRenderer
{
    private static FontFamily? _flagFontFamily;
    private static FontFamily FlagFontFamily =>
        _flagFontFamily ??= new FontFamily("ms-appx:///Assets/Fonts/FluentFlags.ttf#Fluent Flags");

    public static void SetText(RichTextBlock target, string text, double iconSize, bool replaceFlags)
    {
        var paragraph = new Paragraph();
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

                if (segment.IsFlag)
                {
                    paragraph.Inlines.Add(new Run
                    {
                        Text = segment.Text,
                        FontFamily = FlagFontFamily,
                    });
                    continue;
                }

                var source = new SvgImageSource(new Uri($"ms-appx:///Assets/TwemojiEmoji17/{segment.AssetKey}.svg"));
                var image = new Image
                {
                    Width = iconSize,
                    Height = iconSize,
                    Margin = new Thickness(1, 0, 1, -Math.Max(1, iconSize * 0.08)),
                    Stretch = Stretch.Uniform,
                    Source = source,
                    IsHitTestVisible = false,
                };
                var container = new InlineUIContainer { Child = image };
                // SvgImageSource fails asynchronously (a missing asset never
                // reaches the catch below) — swap the platform glyph back in so
                // an unmapped sequence renders as text instead of a blank gap.
                var fallbackText = segment.Text;
                source.OpenFailed += (_, _) =>
                {
                    container.Child = new TextBlock
                    {
                        Text = fallbackText,
                        FontSize = iconSize,
                        IsHitTestVisible = false,
                    };
                };
                paragraph.Inlines.Add(container);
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
}
