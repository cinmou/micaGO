namespace MicaGo.Core.Utilities;

public static class FileNameSanitizer
{
    private static readonly HashSet<char> InvalidChars = [.. Path.GetInvalidFileNameChars()];

    public static string Sanitize(string? raw, string fallback = "attachment")
    {
        var name = Path.GetFileName((raw ?? string.Empty).Trim().Replace('\\', '/'));
        if (string.IsNullOrWhiteSpace(name) || name is "." or "..") return fallback;
        var clean = string.Create(name.Length, name, static (span, src) =>
        {
            for (var i = 0; i < src.Length; i++)
                span[i] = InvalidChars.Contains(src[i]) ? '_' : src[i];
        });
        return string.IsNullOrWhiteSpace(clean) ? fallback : clean;
    }
}
