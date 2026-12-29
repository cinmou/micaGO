using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contacts;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

internal static class ServerContactsSyncTests
{
    public static async Task RunAsync()
    {
        var tempDir = Path.Combine(Path.GetTempPath(), "micago-win-contacts-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(tempDir);
        try
        {
            var dbPath = Path.Combine(tempDir, "cache.db");
            var avatarDir = Path.Combine(tempDir, "avatars");
            using var cache = new LocalCacheStore(dbPath);
            await cache.InitializeAsync();

            var aliceHash = new string('a', 64);
            var hiddenHash = new string('b', 64);
            var api = new FakeContactsApi(
                new ServerContactsSnapshot(
                    SyncEnabled: true,
                    Revision: 1,
                    Unchanged: false,
                    Contacts:
                    [
                        new ServerContactRecord("mac:alice", "Alice Mac", ["+1 (555) 111-2222", "alice@icloud.com"], aliceHash),
                        new ServerContactRecord("mac:hidden", "Hidden Mac", ["+15559990000"], hiddenHash),
                    ]),
                new Dictionary<string, byte[]>
                {
                    [aliceHash] = [0xff, 0xd8, 0xff, 0xe0, 0, 16, 74, 70],
                    [hiddenHash] = [5, 6, 7, 8],
                });

            var sync = new ServerContactsSyncService(cache, () => api, avatarDir);
            var changed = await sync.SyncAsync();
            if (!changed || sync.SyncedContactCount != 2)
                throw new Exception($"Expected 2 synced contacts, got changed={changed}, count={sync.SyncedContactCount}");

            // No avatars should be pre-downloaded during metadata sync.
            if (api.RequestedAvatarHashes.Count != 0)
                throw new Exception("SyncAsync must not eagerly download avatars.");

            // ResolveContactAsync matches Mac contact with last-10 fallback too.
            var resolved = await cache.ResolveContactAsync("5551112222");
            if (resolved is null || resolved.DisplayName != "Alice Mac" || resolved.AvatarHash != aliceHash || resolved.AvatarPath is not null)
                throw new Exception($"Unexpected server contact match: {resolved}");

            // Lazily fetch ONLY Alice's avatar.
            var alicePath = await sync.EnsureAvatarAsync(aliceHash);
            if (string.IsNullOrWhiteSpace(alicePath) || !File.Exists(alicePath))
                throw new Exception("Expected Alice avatar file on disk.");
            if (api.RequestedAvatarHashes.Count != 1 || api.RequestedAvatarHashes[0] != aliceHash)
                throw new Exception("Only visible requested avatar should be fetched.");

            // Subsequent ResolveContactAsync sees the cached AvatarPath.
            var resolvedWithAvatar = await cache.ResolveContactAsync("+15551112222");
            if (resolvedWithAvatar?.AvatarPath != alicePath)
                throw new Exception("Expected cached AvatarPath after EnsureAvatarAsync.");

            var toast = NotificationAvatar.ResolveUri(resolvedWithAvatar.AvatarPath);
            if (toast is not { IsFile: true } || !toast.LocalPath.EndsWith(".jpg")
                || !File.ReadAllBytes(toast.LocalPath).SequenceEqual(File.ReadAllBytes(alicePath)))
                throw new Exception("Expected a JPEG notification avatar without a vCard.");
            await sync.SyncAsync(force: true);
            if (!File.Exists(toast.LocalPath) || NotificationAvatar.ResolveUri(alicePath) != toast)
                throw new Exception("Sync should retain the notification image for an unchanged hash.");

            var png = Path.Combine(tempDir, "photo.img");
            File.WriteAllBytes(png, Convert.FromBase64String(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="));
            var pngUri = NotificationAvatar.ResolveUri(png);
            if (pngUri is null || !pngUri.LocalPath.EndsWith(".png")
                || NotificationAvatar.ResolveUri(pngUri.LocalPath) != pngUri)
                throw new Exception("Expected PNG cache and ordinary PNG paths to resolve to the same image.");

            var invalid = Path.Combine(tempDir, "invalid.img");
            File.WriteAllBytes(invalid, [1, 2]);
            if (NotificationAvatar.ResolveUri(invalid) is not null)
                throw new Exception("Truncated avatar should fall back to a plain notification.");

            // Local vCard import takes precedence over Mac contact without overwriting server_contacts.
            await cache.UpsertContactsAsync([new ContactMatch("+15551112222", "Alice Local", null, "vcf", 100, "vcf:alice")]);
            var localWins = await cache.ResolveContactAsync("+15551112222");
            if (localWins is null || localWins.DisplayName != "Alice Local" || localWins.AvatarPath != alicePath)
                throw new Exception($"Expected local display name with server avatar fallback, got {localWins}");

            // Clearing imported vCard restores Mac synced contact cleanly.
            await cache.ClearImportedContactsAsync();
            var backToMac = await cache.ResolveContactAsync("+15551112222");
            if (backToMac is null || backToMac.DisplayName != "Alice Mac" || backToMac.AvatarPath != alicePath)
                throw new Exception($"Expected fallback to Mac contact after clearing vCard, got {backToMac}");

            // Disabling Mac sync clears server_contacts and cached avatars.
            await sync.SetEnabledAsync(false);
            if (await cache.ResolveContactAsync("+15551112222") is not null)
                throw new Exception("Disabling Mac sync must clear server contacts.");
            if (File.Exists(alicePath) || File.Exists(toast.LocalPath))
                throw new Exception("Disabling Mac sync must delete cached server avatar files.");
        }
        finally
        {
            try { Directory.Delete(tempDir, true); } catch { }
        }
    }

    private sealed class FakeContactsApi(ServerContactsSnapshot snapshot, Dictionary<string, byte[]> avatars) : IMicaGoApi
    {
        public List<string> RequestedAvatarHashes { get; } = [];
        public string BaseUrl => "https://127.0.0.1:3001";
        public Task<ServerContactsSnapshot> GetContactsAsync(long? since = null, CancellationToken cancellationToken = default) =>
            Task.FromResult(since == snapshot.Revision
                ? new ServerContactsSnapshot(snapshot.SyncEnabled, snapshot.Revision, true, [])
                : snapshot);
        public Task<byte[]?> GetContactAvatarAsync(string hash, CancellationToken cancellationToken = default)
        {
            RequestedAvatarHashes.Add(hash);
            return Task.FromResult(avatars.TryGetValue(hash, out var data) ? data : null);
        }
        public Task<ReadState> GetReadStateAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task<ReadState> PatchReadStateAsync(ReadStateMutation m, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<MessagePreferences> GetMessagePreferencesAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task<MessagePreferences> PatchMessagePreferencesAsync(MessagePreferenceMutation m, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<ChatPreferences> GetChatPreferencesAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task<ChatPreferences> PatchChatPreferencesAsync(ChatPreferenceMutation m, CancellationToken ct = default) => throw new NotImplementedException();
        public Task SetChatsMutedAsync(IReadOnlyList<string> chatGuids, bool muted, CancellationToken ct = default) => Task.CompletedTask;
        public Task<HashSet<string>> GetMutedChatGuidsAsync(CancellationToken ct = default) => Task.FromResult(new HashSet<string>(StringComparer.Ordinal));
        public Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task<MessageHistoryPage> GetMessageHistoryAsync(IReadOnlyList<string> c, int l = 50, string? b = null, CancellationToken ct = default, string? a = null) => throw new NotImplementedException();
        public Task<MessageDelta> GetMessagesDeltaAsync(long? s, int l = 200, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<Message> SendTextAsync(string c, string t, string? tmp = null, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<AttachmentUploadResult> SendAttachmentAsync(string c, string tmp, string f, bool a = false, IProgress<double>? p = null, CancellationToken ct = default) => throw new NotImplementedException();
        public Task CopyAttachmentAsync(string id, Stream d, bool p = false, bool pl = false, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<MessageActionCapabilities> GetMessageActionCapabilitiesAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task EditMessageAsync(string c, string m, string t, int p = 0, CancellationToken ct = default) => throw new NotImplementedException();
        public Task RetractMessageAsync(string c, string m, int p = 0, CancellationToken ct = default) => throw new NotImplementedException();
        public Task DeleteMessageAsync(string c, string m, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<bool> GetTestContactEnabledAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task SetTestContactEnabledAsync(bool e, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<ServerSyncSettings> GetSyncSettingsAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public Task<ServerSyncSettings> SetSyncSettingsAsync(ServerSyncSettings s, CancellationToken ct = default) => throw new NotImplementedException();
        public Task<string> RegisterDeviceAsync(DeviceRegistration r, CancellationToken ct = default) => throw new NotImplementedException();
        public Task HeartbeatDeviceAsync(string id, CancellationToken ct = default) => throw new NotImplementedException();
        public IAsyncEnumerable<RealtimeEvent> ListenRealtimeAsync(CancellationToken ct = default) => throw new NotImplementedException();
        public void Dispose() { }
    }
}
