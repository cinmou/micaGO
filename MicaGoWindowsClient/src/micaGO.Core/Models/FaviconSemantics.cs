using System.Text.RegularExpressions;

namespace MicaGo.Core.Models;

/// <summary>
/// Pure URL normalization, HTML icon link discovery, and raster image magic
/// checks shared by the Windows favicon cache and contract tests.
/// </summary>
public static partial class FaviconSemantics
{
    public static bool TryNormalizeOrigin(string? rawUrl, out string origin)
    {
        origin = string.Empty;
        if (string.IsNullOrWhiteSpace(rawUrl)) return false;
        if (!Uri.TryCreate(rawUrl.Trim(), UriKind.Absolute, out var uri)) return false;
        var scheme = uri.Scheme.ToLowerInvariant();
        if (scheme is not ("http" or "https") || string.IsNullOrWhiteSpace(uri.Host)) return false;
        var host = uri.Host.ToLowerInvariant();
        var defaultPort = scheme == "https" ? 443 : 80;
        var portPart = !uri.IsDefaultPort && uri.Port != defaultPort ? $":{uri.Port}" : string.Empty;
        origin = $"{scheme}://{host}{portPart}";
        return true;
    }

    public static IReadOnlyList<Uri> ExtractHtmlIconUrls(string html, Uri baseUri)
    {
        if (string.IsNullOrEmpty(html)) return [];
        var scored = new List<(int Priority, Uri Uri)>();
        var seen = new HashSet<string>(StringComparer.Ordinal);

        foreach (Match tagMatch in LinkTagRegex().Matches(html))
        {
            string? rel = null;
            string? href = null;
            string? type = null;
            foreach (Match attrMatch in HtmlAttrRegex().Matches(tagMatch.Value))
            {
                var name = attrMatch.Groups[1].Value.ToLowerInvariant();
                var value = (attrMatch.Groups[2].Success ? attrMatch.Groups[2].Value
                    : attrMatch.Groups[3].Success ? attrMatch.Groups[3].Value
                    : attrMatch.Groups[4].Value).Trim();
                if (name == "rel") rel = value.ToLowerInvariant();
                else if (name == "href") href = value;
                else if (name == "type") type = value.ToLowerInvariant();
            }

            if (string.IsNullOrEmpty(rel) || string.IsNullOrEmpty(href)) continue;
            var tokens = rel.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
            var hasAppleTouch = tokens.Any(t => t is "apple-touch-icon" or "apple-touch-icon-precomposed");
            var hasIcon = tokens.Contains("icon");
            if (!hasIcon && !hasAppleTouch) continue;
            if (tokens.Contains("mask-icon")) continue;
            if (type is not null && type.Contains("svg", StringComparison.OrdinalIgnoreCase)) continue;
            if (!Uri.TryCreate(baseUri, href, out var resolved)) continue;
            if (resolved.Scheme is not ("http" or "https") || string.IsNullOrWhiteSpace(resolved.Host)) continue;

            var path = resolved.AbsolutePath.ToLowerInvariant();
            if (path.EndsWith(".svg", StringComparison.Ordinal)) continue;
            if (!seen.Add(resolved.AbsoluteUri)) continue;

            var priority = 10;
            if (path.EndsWith(".png", StringComparison.Ordinal) || (type?.Contains("png", StringComparison.OrdinalIgnoreCase) ?? false))
                priority = hasAppleTouch ? 1 : 0;
            else if (path.EndsWith(".webp", StringComparison.Ordinal) || path.EndsWith(".jpg", StringComparison.Ordinal) || path.EndsWith(".jpeg", StringComparison.Ordinal))
                priority = 2;
            else if (hasAppleTouch)
                priority = 3;
            else if (path.EndsWith(".ico", StringComparison.Ordinal))
                priority = 4;

            scored.Add((priority, resolved));
        }

        scored.Sort((a, b) => a.Priority.CompareTo(b.Priority));
        return scored.Select(x => x.Uri).ToArray();
    }

    public static bool IsSupportedImageBytes(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 8) return false;
        // PNG
        if (bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 &&
            bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A)
            return true;
        // ICO
        if (bytes[0] == 0x00 && bytes[1] == 0x00 && bytes[2] == 0x01 && bytes[3] == 0x00)
            return true;
        // JPEG
        if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF)
            return true;
        // GIF
        if (bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 &&
            (bytes[4] == 0x37 || bytes[4] == 0x39) && bytes[5] == 0x61)
            return true;
        // WebP
        if (bytes.Length >= 12 &&
            bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46 &&
            bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50)
            return true;
        // BMP
        if (bytes[0] == 0x42 && bytes[1] == 0x4D && bytes.Length >= 26)
            return true;
        return false;
    }

    [GeneratedRegex(@"<link\b[^>]*>", RegexOptions.IgnoreCase)]
    private static partial Regex LinkTagRegex();

    [GeneratedRegex(@"([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:""([^""]*)""|'([^']*)'|([^\s""'=<>`]+))")]
    private static partial Regex HtmlAttrRegex();
}
