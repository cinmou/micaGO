using System.Globalization;
using System.Text;

namespace MicaGo.Core.Models;

public sealed record FlagEmojiSegment(string Text, string? AssetKey, bool IsEmoji17 = false)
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
        var result = new List<FlagEmojiSegment>();
        var plain = new StringBuilder();
        foreach (var element in TextElements(text))
        {
            var asset = includeFlags ? AssetKey(element) : null;
            var isEmoji17 = false;
            if (asset is null && includeEmoji17)
            {
                asset = Emoji17AssetKey(element);
                isEmoji17 = asset is not null;
            }
            if (asset is null)
            {
                plain.Append(element);
                continue;
            }

            if (plain.Length > 0)
            {
                result.Add(new FlagEmojiSegment(plain.ToString(), null));
                plain.Clear();
            }
            result.Add(new FlagEmojiSegment(element, asset, isEmoji17));
        }

        if (plain.Length > 0) result.Add(new FlagEmojiSegment(plain.ToString(), null));
        return result;
    }

    /// <summary>
    /// Text elements with country-flag pairing done manually: depending on the
    /// segmentation implementation a flag ("🇺🇸") may arrive as one grapheme or
    /// as two lone regional indicators — merge consecutive lone RIs into a
    /// pair so detection never depends on the splitter's UAX #29 coverage.
    /// </summary>
    private static IEnumerable<string> TextElements(string text)
    {
        var raw = new List<string>();
        var enumerator = StringInfo.GetTextElementEnumerator(text);
        while (enumerator.MoveNext()) raw.Add(enumerator.GetTextElement());

        for (var i = 0; i < raw.Count; i++)
        {
            if (IsLoneRegionalIndicator(raw[i]) && i + 1 < raw.Count && IsLoneRegionalIndicator(raw[i + 1]))
            {
                yield return raw[i] + raw[i + 1];
                i++;
                continue;
            }
            yield return raw[i];
        }
    }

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

    // The 259 regional-indicator flag pairs supported by the bundled FluentFlags.ttf
    // color font (Unicode Emoji 18.0). Unassigned RI pairs stay on the platform font
    // so they never collapse to the zero-width GSUB base glyphs in FluentFlags.ttf.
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

    public static string? AssetKey(string element)
    {
        var runes = element.EnumerateRunes().Select(rune => rune.Value).ToArray();
        if (runes.Length == 2 && runes.All(value => value is >= 0x1F1E6 and <= 0x1F1FF))
        {
            var code = string.Create(2, runes, static (span, r) =>
            {
                span[0] = (char)('A' + (r[0] - 0x1F1E6));
                span[1] = (char)('A' + (r[1] - 0x1F1E6));
            });
            return SupportedRegionCodes.Contains(code) ? Key(runes) : null;
        }

        // Subdivision tag sequences supported by FluentFlags.ttf (England, Scotland, Wales).
        // Non-country flags (🏳️‍🌈, 🏳️‍⚧️, 🏴‍☠️, 🏁, 🚩, 🎌, 🏳️, 🏴) already render natively in
        // Windows Segoe UI Emoji and must stay on the platform font.
        var withoutVariation = runes.Where(value => value != 0xFE0F).ToArray();
        var normalized = Key(withoutVariation);
        return normalized switch
        {
            "1f3f4-e0067-e0062-e0065-e006e-e0067-e007f" => normalized, // England
            "1f3f4-e0067-e0062-e0073-e0063-e0074-e007f" => normalized, // Scotland
            "1f3f4-e0067-e0062-e0077-e006c-e0073-e007f" => normalized, // Wales
            _ => null,
        };
    }

    public static string? Emoji17AssetKey(string element)
    {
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
