using System.Globalization;
using System.Text;

namespace MicaGo.Core.Models;

public sealed record FlagEmojiSegment(string Text, string? AssetKey, bool IsEmoji17 = false, string? PngStem = null)
{
    public bool IsFlag => AssetKey is not null && !IsEmoji17;
    public bool HasAsset => AssetKey is not null;
}

/// <summary>
/// Splits text on Unicode grapheme boundaries and identifies only flag emoji.
/// Every other emoji remains text so Windows continues to render it natively.
/// </summary>
public static class FlagEmojiSemantics
{
    public static IReadOnlyList<FlagEmojiSegment> Split(string text, bool includeFlags = true, bool includeEmoji17 = false)
    {
        if (string.IsNullOrEmpty(text)) return [];
        if ((!includeFlags && !includeEmoji17) || !ContainsSupplementaryCodePoint(text))
            return [new FlagEmojiSegment(text, null)];

        List<FlagEmojiSegment>? result = null;
        var plain = new StringBuilder();
        foreach (var element in EnumerateGraphemes(text))
        {
            string? asset = null;
            string? pngStem = null;
            var isEmoji17 = false;
            if (includeFlags && TryResolveFlag(element, out var flagKey, out var stem))
            {
                asset = flagKey;
                pngStem = stem;
            }
            else if (includeEmoji17)
            {
                asset = Emoji17AssetKey(element);
                isEmoji17 = asset is not null;
            }
            if (asset is null)
            {
                plain.Append(element);
                continue;
            }

            result ??= [];
            if (plain.Length > 0)
            {
                result.Add(new FlagEmojiSegment(plain.ToString(), null));
                plain.Clear();
            }
            result.Add(new FlagEmojiSegment(element, asset, isEmoji17, pngStem));
        }

        if (result is null) return [new FlagEmojiSegment(text, null)];
        if (plain.Length > 0) result.Add(new FlagEmojiSegment(plain.ToString(), null));
        return result;
    }

    private static bool ContainsSupplementaryCodePoint(string text)
    {
        foreach (var ch in text)
            if (char.IsHighSurrogate(ch)) return true;
        return false;
    }

    /// <summary>
    /// Counts visual emoji graphemes when <paramref name="text"/> consists exclusively
    /// of 1–3 emoji (plus optional whitespace), returning 0 otherwise. Compound emoji
    /// joined by ZWJ (e.g. 🐦‍🔥, ❤️‍🔥, 🧑‍🩰, 👨‍👩‍👧‍👦), regional-indicator flag pairs (🇨🇳),
    /// subdivision tag flags (🏴󠁧󠁢󠁥󠁮󠁧󠁿), skin-tone modifiers and keycaps each count as 1.
    /// </summary>
    public static int CountBigEmojis(string text)
    {
        if (string.IsNullOrWhiteSpace(text)) return 0;
        var count = 0;
        foreach (var element in EnumerateGraphemes(text))
        {
            if (string.IsNullOrWhiteSpace(element)) continue;
            if (!IsEmojiGrapheme(element)) return 0;
            if (++count > 3) return 0;
        }
        return count;
    }

    public static bool IsBigEmoji(string text) => CountBigEmojis(text) is >= 1 and <= 3;

    /// <summary>
    /// Maps a flag <see cref="AssetKey"/> (e.g. "1f1e8-1f1f3" or an England/Scotland/Wales
    /// subdivision tag key) to the bundled FluentFlags 3D PNG filename stem (e.g. "cn", "gb-eng").
    /// </summary>
    public static string? FlagPngStem(string? assetKey)
    {
        if (string.IsNullOrEmpty(assetKey)) return null;
        return assetKey switch
        {
            "1f3f4-e0067-e0062-e0065-e006e-e0067-e007f" => "gb-eng",
            "1f3f4-e0067-e0062-e0073-e0063-e0074-e007f" => "gb-sct",
            "1f3f4-e0067-e0062-e0077-e006c-e0073-e007f" => "gb-wls",
            _ => RegionCodeFromKey(assetKey),
        };
    }

    private static string? RegionCodeFromKey(string assetKey)
    {
        var dash = assetKey.IndexOf('-');
        if (dash <= 0 || assetKey.IndexOf('-', dash + 1) >= 0) return null;
        if (!int.TryParse(assetKey.AsSpan(0, dash), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var first)) return null;
        if (!int.TryParse(assetKey.AsSpan(dash + 1), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var second)) return null;
        if (first is < 0x1F1E6 or > 0x1F1FF || second is < 0x1F1E6 or > 0x1F1FF) return null;
        var upper = string.Create(2, (first, second), static (span, pair) =>
        {
            span[0] = (char)('A' + (pair.first - 0x1F1E6));
            span[1] = (char)('A' + (pair.second - 0x1F1E6));
        });
        return SupportedRegionCodes.Contains(upper) ? upper.ToLowerInvariant() : null;
    }

    /// <summary>
    /// Enumerates visual grapheme clusters with manual merging for regional-indicator
    /// flag pairs, ZWJ-joined emoji sequences, skin-tone/variation/keycap continuations,
    /// and subdivision tag sequences so newer Unicode emoji never split into two items.
    /// </summary>
    public static IEnumerable<string> EnumerateGraphemes(string text)
    {
        if (string.IsNullOrEmpty(text)) yield break;
        var raw = new List<string>();
        var enumerator = StringInfo.GetTextElementEnumerator(text);
        while (enumerator.MoveNext()) raw.Add(enumerator.GetTextElement());

        var i = 0;
        while (i < raw.Count)
        {
            var current = raw[i++];
            if (IsLoneRegionalIndicator(current) && i < raw.Count && IsLoneRegionalIndicator(raw[i]))
            {
                current += raw[i++];
                yield return current;
                continue;
            }

            while (i < raw.Count)
            {
                var next = raw[i];
                if (EndsWithZwj(current) || StartsWithEmojiContinuation(next))
                {
                    current += next;
                    i++;
                    continue;
                }
                break;
            }

            yield return current;
        }
    }

    private static bool EndsWithZwj(string element)
    {
        var last = 0;
        foreach (var rune in element.EnumerateRunes()) last = rune.Value;
        return last == 0x200D;
    }

    private static bool StartsWithEmojiContinuation(string element)
    {
        foreach (var rune in element.EnumerateRunes())
        {
            return rune.Value is 0x200D
                or 0xFE0F
                or 0xFE0E
                or 0x20E3
                or (>= 0x1F3FB and <= 0x1F3FF)
                or (>= 0xE0020 and <= 0xE007F);
        }
        return false;
    }

    private static bool IsEmojiGrapheme(string element)
    {
        var hasBaseEmoji = false;
        var hasKeycap = false;
        var regionalIndicators = 0;
        foreach (var rune in element.EnumerateRunes())
        {
            var v = rune.Value;
            if (v == 0x20E3) hasKeycap = true;
            if (v is >= 0x1F1E6 and <= 0x1F1FF) regionalIndicators++;
        }
        if (regionalIndicators == 1) return false;

        foreach (var rune in element.EnumerateRunes())
        {
            var v = rune.Value;
            if (IsEmojiBaseRune(v))
            {
                hasBaseEmoji = true;
                continue;
            }
            if (v is 0x200D or 0xFE0F or 0xFE0E or 0x20E3 or (>= 0x1F3FB and <= 0x1F3FF) or (>= 0xE0020 and <= 0xE007F))
                continue;
            if (hasKeycap && (v is (>= '0' and <= '9') or '#' or '*'))
            {
                hasBaseEmoji = true;
                continue;
            }
            return false;
        }
        return hasBaseEmoji;
    }

    private static bool IsEmojiBaseRune(int v) => v is
        (>= 0x1F000 and <= 0x1FAFF) or
        (>= 0x2600 and <= 0x27BF) or
        0x231A or 0x231B or 0x2328 or 0x23CF or
        (>= 0x23E9 and <= 0x23F3) or
        (>= 0x23F8 and <= 0x23FA) or
        0x25AA or 0x25AB or 0x25B6 or 0x25C0 or
        (>= 0x25FB and <= 0x25FE) or
        0x2934 or 0x2935 or
        (>= 0x2B05 and <= 0x2B07) or
        0x2B1B or 0x2B1C or 0x2B50 or 0x2B55 or
        0x3030 or 0x303D or 0x3297 or 0x3299 or
        0x00A9 or 0x00AE or 0x203C or 0x2049 or
        0x2122 or 0x2139 or
        (>= 0x2194 and <= 0x2199) or
        0x21A9 or 0x21AA or 0x24C2 or 0xE50A;

    private static bool IsLoneRegionalIndicator(string element)
    {
        var count = 0;
        foreach (var rune in element.EnumerateRunes())
        {
            if (rune.Value is < 0x1F1E6 or > 0x1F1FF) return false;
            if (++count > 1) return false;
        }
        return count == 1;
    }

    // The 259 regional-indicator flag pairs supported by the bundled FluentFlags
    // 3D PNG set (Unicode Emoji 18.0). Unassigned RI pairs stay on the platform font.
    private static readonly HashSet<string> SupportedRegionCodes = new(StringComparer.Ordinal)
    {
        "AC","AD","AE","AF","AG","AI","AL","AM","AO","AQ","AR","AS","AT","AU","AW","AX","AZ",
        "BA","BB","BD","BE","BF","BG","BH","BI","BJ","BL","BM","BN","BO","BQ","BR","BS","BT","BV","BW","BY","BZ",
        "CA","CC","CD","CF","CG","CH","CI","CK","CL","CM","CN","CO","CP","CQ","CR","CU","CV","CW","CX","CY","CZ",
        "DE","DG","DJ","DK","DM","DO","DZ",
        "EA","EC","EE","EG","EH","ER","ES","ET","EU",
        "FI","FJ","FK","FM","FO","FR",
        "GA","GB","GD","GE","GF","GG","GH","GI","GL","GM","GN","GP","GQ","GR","GS","GT","GU","GW","GY",
        "HK","HM","HN","HR","HT","HU",
        "IC","ID","IE","IL","IM","IN","IO","IQ","IR","IS","IT",
        "JE","JM","JO","JP",
        "KE","KG","KH","KI","KM","KN","KP","KR","KW","KY","KZ",
        "LA","LB","LC","LI","LK","LR","LS","LT","LU","LV","LY",
        "MA","MC","MD","ME","MF","MG","MH","MK","ML","MM","MN","MO","MP","MQ","MR","MS","MT","MU","MV","MW","MX","MY","MZ",
        "NA","NC","NE","NF","NG","NI","NL","NO","NP","NR","NU","NZ",
        "OM",
        "PA","PE","PF","PG","PH","PK","PL","PM","PN","PR","PS","PT","PW","PY",
        "QA",
        "RE","RO","RS","RU","RW",
        "SA","SB","SC","SD","SE","SG","SH","SI","SJ","SK","SL","SM","SN","SO","SR","SS","ST","SV","SX","SY","SZ",
        "TA","TC","TD","TF","TG","TH","TJ","TK","TL","TM","TN","TO","TR","TT","TV","TW","TZ",
        "UA","UG","UM","UN","US","UY","UZ",
        "VA","VC","VE","VG","VI","VN","VU",
        "WF","WS",
        "XK",
        "YE","YT",
        "ZA","ZM","ZW",
    };

    public static string? AssetKey(string element) =>
        TryResolveFlag(element, out var assetKey, out _) ? assetKey : null;

    private static bool TryResolveFlag(string element, out string? assetKey, out string? pngStem)
    {
        assetKey = null;
        pngStem = null;
        if (string.IsNullOrEmpty(element) || !char.IsHighSurrogate(element[0])) return false;

        var runes = element.EnumerateRunes().Select(rune => rune.Value).ToArray();
        if (runes.Length == 2 && runes[0] is >= 0x1F1E6 and <= 0x1F1FF && runes[1] is >= 0x1F1E6 and <= 0x1F1FF)
        {
            var code = string.Create(2, runes, static (span, r) =>
            {
                span[0] = (char)('A' + (r[0] - 0x1F1E6));
                span[1] = (char)('A' + (r[1] - 0x1F1E6));
            });
            if (!SupportedRegionCodes.Contains(code)) return false;
            assetKey = Key(runes);
            pngStem = code.ToLowerInvariant();
            return true;
        }

        if (runes[0] != 0x1F3F4) return false;

        // Subdivision tag sequences supported by FluentFlags.ttf (England, Scotland, Wales).
        // Non-country flags (🏳️‍🌈, 🏳️‍⚧️, 🏴‍☠️, 🏁, 🚩, 🎌, 🏳️, 🏴) already render natively in
        // Windows Segoe UI Emoji and must stay on the platform font.
        var withoutVariation = runes.Where(value => value != 0xFE0F).ToArray();
        var normalized = Key(withoutVariation);
        var stem = normalized switch
        {
            "1f3f4-e0067-e0062-e0065-e006e-e0067-e007f" => "gb-eng",
            "1f3f4-e0067-e0062-e0073-e0063-e0074-e007f" => "gb-sct",
            "1f3f4-e0067-e0062-e0077-e006c-e0073-e007f" => "gb-wls",
            _ => null,
        };
        if (stem is null) return false;
        assetKey = normalized;
        pngStem = stem;
        return true;
    }

    public static string? Emoji17AssetKey(string element)
    {
        if (string.IsNullOrEmpty(element) || !char.IsHighSurrogate(element[0])) return null;
        var runes = element.EnumerateRunes().Select(rune => rune.Value).ToArray();
        if (runes.Length == 0) return null;
        var containsNewCharacter = runes.Any(value => value is 0x1FAEA or 0x1FAEF or 0x1FAC8 or 0x1FA70 or 0x1FACD or 0x1F6D8 or 0x1FA8A or 0x1FA8E);
        var hasSkinTone = runes.Any(value => value is >= 0x1F3FB and <= 0x1F3FF);
        var isExpandedPair = hasSkinTone && (runes[0] is 0x1F46F or 0x1F93C);
        var isNewBunnyPair = runes.Contains(0x1F430) && runes.Count(value => value is >= 0x1F3FB and <= 0x1F3FF) >= 2;
        return containsNewCharacter || isExpandedPair || isNewBunnyPair ? Key(runes) : null;
    }

    private static string Key(IEnumerable<int> runes) =>
        string.Join('-', runes.Select(value => value.ToString("x", CultureInfo.InvariantCulture)));
}
