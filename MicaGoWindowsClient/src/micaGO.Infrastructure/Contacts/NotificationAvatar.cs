namespace MicaGo.Infrastructure.Contacts;

public static class NotificationAvatar
{
    public static Uri? ResolveUri(string? path)
    {
        if (!File.Exists(path)) return null;
        try
        {
            var extension = Path.GetExtension(path).ToLowerInvariant();
            if (extension == ".img")
            {
                // Mac thumbnails are content-addressed. Keep the original path used by SQLite.
                Span<byte> header = stackalloc byte[8];
                using var stream = File.OpenRead(path);
                stream.ReadExactly(header);
                if (header.StartsWith((ReadOnlySpan<byte>)[0xff, 0xd8, 0xff]))
                    extension = ".jpg";
                else if (header.SequenceEqual((ReadOnlySpan<byte>)[0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10]))
                    extension = ".png";
                else
                    return null;

                var copy = path + extension;
                if (!File.Exists(copy)) File.Copy(path, copy);
                path = copy;
            }
            if (extension is not (".png" or ".jpg" or ".jpeg" or ".svg")) return null;
            var uri = new Uri(Path.GetFullPath(path), UriKind.Absolute);
            return uri.IsFile ? uri : null;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or UriFormatException)
        {
            return null;
        }
    }
}
