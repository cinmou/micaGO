using System.Collections.Concurrent;
using System.Text.RegularExpressions;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.Infrastructure.Contacts;

/// <summary>
/// One-way Mac contacts & lazy thumbnail avatar sync service.
/// Local vCard imports are stored in a separate table and always take precedence;
/// avatars are downloaded lazily only when requested by visible UI rows.
/// </summary>
public sealed class ServerContactsSyncService : IDisposable
{
    private const string EnabledSettingKey = SettingKeys.MacContactsSyncEnabled;
    private const string RevisionSettingKey = SettingKeys.MacContactsSyncRevision;
    private const string ServerEnabledSettingKey = SettingKeys.MacContactsSyncServerEnabled;
    private static readonly Regex HexSha256 = new("^[a-f0-9]{64}$", RegexOptions.Compiled);

    private readonly LocalCacheStore _cache;
    private readonly Func<IMicaGoApi?> _apiProvider;
    private readonly string _avatarDirectory;
    private readonly SemaphoreSlim _syncGate = new(1, 1);
    private readonly ConcurrentDictionary<string, Task<string?>> _inflightAvatars = new(StringComparer.Ordinal);
    private readonly ConcurrentDictionary<string, byte> _missingAvatars = new(StringComparer.Ordinal);

    public ServerContactsSyncService(LocalCacheStore cache, Func<IMicaGoApi?> apiProvider, string? avatarDirectory = null)
    {
        _cache = cache;
        _apiProvider = apiProvider;
        _avatarDirectory = avatarDirectory ?? Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "micaGO",
            "server_contact_avatars");
    }

    public event EventHandler? Changed;
    public bool ServerFeatureEnabled { get; private set; } = true;
    public int SyncedContactCount { get; private set; }

    public async Task<bool> IsEnabledAsync(CancellationToken cancellationToken = default) =>
        await _cache.GetSettingAsync(EnabledSettingKey, cancellationToken) != "0";

    public async Task InitializeStatusAsync(CancellationToken cancellationToken = default)
    {
        ServerFeatureEnabled = await _cache.GetSettingAsync(ServerEnabledSettingKey, cancellationToken) != "0";
        SyncedContactCount = await _cache.GetServerContactCountAsync(cancellationToken);
    }

    public async Task<bool> SyncAsync(bool force = false, CancellationToken cancellationToken = default)
    {
        if (!await IsEnabledAsync(cancellationToken)) return false;
        var api = _apiProvider();
        if (api is null) return false;

        await _syncGate.WaitAsync(cancellationToken);
        try
        {
            if (!await IsEnabledAsync(cancellationToken)) return false;
            long? since = null;
            if (!force && long.TryParse(await _cache.GetSettingAsync(RevisionSettingKey, cancellationToken), out var savedRev))
                since = savedRev;

            var snapshot = await api.GetContactsAsync(since, cancellationToken);
            ServerFeatureEnabled = snapshot.SyncEnabled;
            await _cache.SetSettingAsync(ServerEnabledSettingKey, snapshot.SyncEnabled ? "1" : "0", cancellationToken);
            await _cache.SetSettingAsync(RevisionSettingKey, snapshot.Revision.ToString(), cancellationToken);

            if (snapshot.Unchanged)
            {
                SyncedContactCount = await _cache.GetServerContactCountAsync(cancellationToken);
                return false;
            }

            if (!snapshot.SyncEnabled)
            {
                await ClearStorageUnlockedAsync(keepRevision: true, cancellationToken);
                Changed?.Invoke(this, EventArgs.Empty);
                return true;
            }

            _missingAvatars.Clear();
            await _cache.ReplaceServerContactsAsync(snapshot.Contacts, ResolveExistingAvatarFile, cancellationToken);
            PruneOrphanAvatars(snapshot.Contacts);
            SyncedContactCount = await _cache.GetServerContactCountAsync(cancellationToken);
            Changed?.Invoke(this, EventArgs.Empty);
            return true;
        }
        finally { _syncGate.Release(); }
    }

    /// <summary>
    /// Lazily fetches a contact thumbnail by SHA-256 hash when a visible chat row requests it.
    /// Hidden chats and contacts without visible chats never call this.
    /// </summary>
    public Task<string?> EnsureAvatarAsync(string? avatarHash, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(avatarHash)) return Task.FromResult<string?>(null);
        var hash = avatarHash.Trim().ToLowerInvariant();
        if (!HexSha256.IsMatch(hash)) return Task.FromResult<string?>(null);
        if (ResolveExistingAvatarFile(hash) is { } existing) return Task.FromResult<string?>(existing);
        if (_missingAvatars.ContainsKey(hash)) return Task.FromResult<string?>(null);

        return _inflightAvatars.GetOrAdd(hash, key => FetchAndCacheAvatarAsync(key, cancellationToken));
    }

    private async Task<string?> FetchAndCacheAvatarAsync(string hash, CancellationToken cancellationToken)
    {
        try
        {
            if (!await IsEnabledAsync(cancellationToken)) return null;
            var api = _apiProvider();
            if (api is null) return null;
            var bytes = await api.GetContactAvatarAsync(hash, cancellationToken);
            if (bytes is not { Length: > 0 })
            {
                _missingAvatars[hash] = 1;
                return null;
            }
            Directory.CreateDirectory(_avatarDirectory);
            var target = Path.Combine(_avatarDirectory, hash + ".img");
            var temp = target + ".tmp";
            await File.WriteAllBytesAsync(temp, bytes, cancellationToken);
            File.Move(temp, target, overwrite: true);
            await _cache.SetServerContactAvatarPathAsync(hash, target, cancellationToken);
            return target;
        }
        catch
        {
            return null;
        }
        finally
        {
            _inflightAvatars.TryRemove(hash, out _);
        }
    }

    public async Task SetEnabledAsync(bool enabled, CancellationToken cancellationToken = default)
    {
        await _cache.SetSettingAsync(EnabledSettingKey, enabled ? "1" : "0", cancellationToken);
        if (!enabled)
        {
            await ClearAsync(cancellationToken);
            return;
        }
        await SyncAsync(force: true, cancellationToken: cancellationToken);
    }

    public async Task ClearAsync(CancellationToken cancellationToken = default)
    {
        await _syncGate.WaitAsync(cancellationToken);
        try
        {
            await ClearStorageUnlockedAsync(keepRevision: false, cancellationToken);
            Changed?.Invoke(this, EventArgs.Empty);
        }
        finally { _syncGate.Release(); }
    }

    private async Task ClearStorageUnlockedAsync(bool keepRevision, CancellationToken cancellationToken)
    {
        await _cache.ClearServerContactsAsync(cancellationToken);
        if (!keepRevision)
            await _cache.SetSettingAsync(RevisionSettingKey, string.Empty, cancellationToken);
        _missingAvatars.Clear();
        SyncedContactCount = 0;
        if (!Directory.Exists(_avatarDirectory)) return;
        foreach (var path in Directory.EnumerateFiles(_avatarDirectory))
        {
            cancellationToken.ThrowIfCancellationRequested();
            try { File.Delete(path); } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }

    private string? ResolveExistingAvatarFile(string hash)
    {
        var normalized = hash.Trim().ToLowerInvariant();
        if (!HexSha256.IsMatch(normalized)) return null;
        var path = Path.Combine(_avatarDirectory, normalized + ".img");
        return File.Exists(path) ? path : null;
    }

    private void PruneOrphanAvatars(IReadOnlyList<ServerContactRecord> contacts)
    {
        if (!Directory.Exists(_avatarDirectory)) return;
        var retained = contacts
            .Select(c => c.AvatarHash?.Trim().ToLowerInvariant())
            .Where(h => !string.IsNullOrEmpty(h))
            .SelectMany(h => new[] { h + ".img", h + ".img.jpg", h + ".img.png" })
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var path in Directory.EnumerateFiles(_avatarDirectory))
        {
            var fileName = Path.GetFileName(path);
            if (!retained.Contains(fileName))
            {
                try { File.Delete(path); } catch (IOException) { } catch (UnauthorizedAccessException) { }
            }
        }
    }

    public void Dispose() => _syncGate.Dispose();
}
