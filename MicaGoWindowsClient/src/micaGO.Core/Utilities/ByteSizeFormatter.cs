namespace MicaGo.Core.Utilities;

public static class ByteSizeFormatter
{
    public static string Format(long bytes) => bytes switch
    {
        <= 0 => string.Empty,
        < 1024 => $"{bytes} B",
        < 1024 * 1024 => $"{bytes / 1024.0:0.#} KB",
        < 1024L * 1024 * 1024 => $"{bytes / (1024.0 * 1024):0.#} MB",
        _ => $"{bytes / (1024.0 * 1024.0 * 1024.0):0.##} GB",
    };

    public static string? FormatOrNull(long? bytes)
    {
        if (bytes is null or <= 0) return null;
        return Format(bytes.Value);
    }
}
