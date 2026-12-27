using System.Collections.Concurrent;
using MicaGo.Infrastructure.Contracts;

namespace MicaGo.Infrastructure.Storage;

public sealed class MediaCache
{
    private readonly SemaphoreSlim _gate = new(1, 1);
    private readonly ConcurrentDictionary<string, Task<string>> _inFlight = new(StringComparer.OrdinalIgnoreCase);
    private readonly long _maxBytes;
    private long _bytes;

    public MediaCache(string? root = null, long maxBytes = 256L * 1024 * 1024)
    {
        Root = root ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "micaGO", "media_cache", "v1");
        Directory.CreateDirectory(Root);
        _maxBytes = maxBytes;
        Prune();
    }

    public string Root { get; }
    public bool AccessAllowed { get; set; } = true;
    private void EnsureAllowed()
    {
        if (!AccessAllowed) throw new MicaGo.Infrastructure.Api.MicaGoApiException("Pair again to access media.", 401);
    }

    private string CachePath(string id, string suffix)
    {
        var safe = Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(id)));
        return Path.Combine(Root, safe + suffix);
    }

    private string CachePath(string id, bool preview, bool playable) =>
        CachePath(id, playable ? ".playable" : preview ? ".preview" : ".original");

    private string? TouchIfExists(string path)
    {
        var file = new FileInfo(path);
        if (!file.Exists || file.Length == 0) return null;
        if (file.LastWriteTimeUtc < DateTime.UtcNow.AddMinutes(-1))
        {
            try { file.LastWriteTimeUtc = DateTime.UtcNow; }
            catch (IOException) { } // A player can hold the file open.
        }
        return path;
    }

    public string? TryGetPath(string attachmentId, bool preview = false, bool playable = false, bool allowOriginalFallback = true)
    {
        EnsureAllowed();
        var hit = TouchIfExists(CachePath(attachmentId, preview, playable));
        if (hit is null && preview && !playable && allowOriginalFallback)
        {
            hit = TouchIfExists(CachePath(attachmentId, preview: false, playable: false));
        }
        return hit;
    }

    public string? TryGetGridThumbnailPath(string attachmentId)
    {
        EnsureAllowed();
        return TouchIfExists(CachePath(attachmentId, ".grid"));
    }

    public string? TryGetThumbnailPath(string attachmentId, bool includeGrid = true)
    {
        EnsureAllowed();
        if (includeGrid && TouchIfExists(CachePath(attachmentId, ".grid")) is { } grid) return grid;
        if (TouchIfExists(CachePath(attachmentId, ".thumb")) is { } thumb) return thumb;
        if (TouchIfExists(CachePath(attachmentId, ".preview")) is { } preview) return preview;
        return TouchIfExists(CachePath(attachmentId, ".original"));
    }

    public Task<string> GetThumbnailAsync(IMicaGoApi api, string attachmentId, CancellationToken cancellationToken = default, bool includeGrid = true)
    {
        if (TryGetThumbnailPath(attachmentId, includeGrid) is { } hit) return Task.FromResult(hit);
        var path = CachePath(attachmentId, ".thumb");
        var task = _inFlight.GetOrAdd(path, _ => DownloadThumbnailCoalescedAsync(api, attachmentId, path));
        return task.WaitAsync(cancellationToken);
    }

    public async Task<string?> SaveGridThumbnailAsync(string attachmentId, byte[] jpegBytes, CancellationToken cancellationToken = default)
    {
        if (jpegBytes.Length == 0) return null;
        EnsureAllowed();
        var path = CachePath(attachmentId, ".grid");
        if (TouchIfExists(path) is { } existing) return existing;
        await WriteAsync(path, output => output.WriteAsync(jpegBytes, cancellationToken).AsTask(), cancellationToken);
        return path;
    }

    private async Task<string> DownloadThumbnailCoalescedAsync(IMicaGoApi api, string attachmentId, string path)
    {
        try
        {
            if (TouchIfExists(path) is { } cached) return cached;
            await WriteAsync(path, output => api.CopyAttachmentThumbnailAsync(attachmentId, output, CancellationToken.None), CancellationToken.None);
            return path;
        }
        finally
        {
            _inFlight.TryRemove(path, out _);
        }
    }

    public string? TryGetFaviconPath(string origin)
    {
        EnsureAllowed();
        return TouchIfExists(CachePath("favicon:" + origin, ".favicon"));
    }

    public Task<string> GetFaviconAsync(string origin, Func<Stream, CancellationToken, Task> fetch, CancellationToken cancellationToken = default)
    {
        if (TryGetFaviconPath(origin) is { } hit) return Task.FromResult(hit);
        var path = CachePath("favicon:" + origin, ".favicon");
        var task = _inFlight.GetOrAdd(path, _ => DownloadFaviconCoalescedAsync(path, fetch));
        return task.WaitAsync(cancellationToken);
    }

    private async Task<string> DownloadFaviconCoalescedAsync(string path, Func<Stream, CancellationToken, Task> fetch)
    {
        try
        {
            if (TouchIfExists(path) is { } cached) return cached;
            await WriteAsync(path, output => fetch(output, CancellationToken.None), CancellationToken.None);
            return path;
        }
        finally
        {
            _inFlight.TryRemove(path, out _);
        }
    }

    public Task<string> GetAsync(IMicaGoApi api, string attachmentId, bool preview = false, bool playable = false, CancellationToken cancellationToken = default, bool allowOriginalFallback = true)
    {
        if (TryGetPath(attachmentId, preview, playable, allowOriginalFallback) is { } hit) return Task.FromResult(hit);
        var path = CachePath(attachmentId, preview, playable);
        var task = _inFlight.GetOrAdd(path, _ => DownloadCoalescedAsync(api, attachmentId, path, preview, playable));
        return task.WaitAsync(cancellationToken);
    }

    private async Task<string> DownloadCoalescedAsync(IMicaGoApi api, string attachmentId, string path, bool preview, bool playable)
    {
        try
        {
            if (TryGetPath(attachmentId, preview, playable, allowOriginalFallback: false) is { } cached) return cached;
            await WriteAsync(path, output => api.CopyAttachmentAsync(attachmentId, output, preview, playable, CancellationToken.None), CancellationToken.None);
            return path;
        }
        finally
        {
            _inFlight.TryRemove(path, out _);
        }
    }

    /// <summary>
    /// Ensures the original attachment is downloaded and returns a temp copy
    /// preserving its real filename and extension so Windows Shell file
    /// associations open PDFs, Office docs, archives, etc. properly.
    /// </summary>
    public async Task<string> GetLaunchablePathAsync(IMicaGoApi api, string attachmentId, string? originalFileName, CancellationToken cancellationToken = default)
    {
        var cachedPath = TryGetPath(attachmentId) ?? await GetAsync(api, attachmentId, cancellationToken: cancellationToken);
        var cleanName = SanitizeFileName(originalFileName);
        var openRoot = Path.Combine(Path.GetTempPath(), "micaGO-open");
        var keyHash = Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(attachmentId)))[..16];
        var folder = Path.Combine(openRoot, keyHash);
        Directory.CreateDirectory(folder);
        var targetPath = Path.Combine(folder, cleanName);
        try
        {
            File.Copy(cachedPath, targetPath, overwrite: true);
        }
        catch (IOException) when (File.Exists(targetPath))
        {
            // Already open in an external app; reuse existing file.
        }
        return targetPath;
    }

    private static string SanitizeFileName(string? raw)
    {
        var name = Path.GetFileName((raw ?? string.Empty).Trim());
        if (string.IsNullOrWhiteSpace(name) || name is "." or "..") return "attachment.bin";
        foreach (var ch in Path.GetInvalidFileNameChars())
            name = name.Replace(ch, '_');
        return string.IsNullOrWhiteSpace(name) ? "attachment.bin" : name;
    }

    public async Task SeedAsync(string attachmentId, string sourcePath, CancellationToken cancellationToken = default)
    {
        EnsureAllowed();
        await using var source = File.OpenRead(sourcePath);
        await WriteAsync(CachePath(attachmentId, false, false), output => source.CopyToAsync(output, cancellationToken), cancellationToken);
    }

    private async Task WriteAsync(string path, Func<Stream, Task> copy, CancellationToken ct)
    {
        var part = path + "." + Guid.NewGuid().ToString("N") + ".part";
        try
        {
            await using (var output = File.Create(part)) await copy(output);
            ct.ThrowIfCancellationRequested();
            EnsureAllowed();
            var previous = File.Exists(path) ? new FileInfo(path).Length : 0;
            File.Move(part, path, true);
            await _gate.WaitAsync(ct);
            try
            {
                _bytes += new FileInfo(path).Length - previous;
                if (_bytes > _maxBytes) await Task.Run(() => Prune(path));
            }
            finally { _gate.Release(); }
        }
        finally { File.Delete(part); }
    }

    private void Prune(string? keep = null)
    {
        var now = DateTime.UtcNow;
        _bytes = 0;
        // Leave room for subsequent thumbnails instead of sorting on every write.
        var target = keep == null ? _maxBytes : _maxBytes - _maxBytes / 10;
        // Keep the file being handed to the viewer, even for one oversized video.
        var files = new DirectoryInfo(Root).EnumerateFiles()
            .OrderByDescending(f => f.FullName == keep)
            .ThenByDescending(f => f.LastWriteTimeUtc);
        foreach (var file in files)
        {
            var partial = file.Extension == ".part";
            if (partial && file.LastWriteTimeUtc > now.AddHours(-1)) continue;
            if (!partial && file.Extension is not (".original" or ".preview" or ".playable" or ".thumb" or ".grid" or ".favicon")) continue;
            var length = file.Length;
            if (file.FullName != keep && (partial || file.LastWriteTimeUtc < now.AddDays(-30) || _bytes + length > target))
            {
                try { file.Delete(); continue; }
                catch (IOException) { } // Retry in-use files on the next sweep.
            }
            _bytes += length;
        }
    }

    public async Task ClearAsync(CancellationToken cancellationToken = default)
    {
        await _gate.WaitAsync(cancellationToken);
        try
        {
            foreach (var file in Directory.EnumerateFiles(Root))
            {
                cancellationToken.ThrowIfCancellationRequested();
                try { File.Delete(file); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            _bytes = 0;
        }
        finally { _gate.Release(); }
    }
}
