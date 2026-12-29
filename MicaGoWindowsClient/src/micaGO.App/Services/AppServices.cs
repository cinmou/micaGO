using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;
using MicaGo.Infrastructure.Contacts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.App.Services;

public sealed class AppServices : IDisposable
{
    public static AppServices Current { get; } = new();

    private readonly CredentialManagerSecretStore _secrets;
    private readonly SemaphoreSlim _rejectedCacheGate = new(1, 1);

    private AppServices()
    {
        _secrets = new CredentialManagerSecretStore();
        Connection = new ConnectionManager(
            new ConnectionStore(_secrets),
            new EndpointSelector());
#if MICAGO_VISUAL_CHECK
        var scratch = Directory.CreateTempSubdirectory("micaGO-visual-").FullName;
        Cache = new LocalCacheStore(Path.Combine(scratch, "cache.db"));
        Media = new MediaCache(Path.Combine(scratch, "media"));
#else
        Cache = new LocalCacheStore();
        Media = new MediaCache();
#endif
        ChatPreferences = new ChatPreferenceSync(Cache, () => Connection.Api);
        MessagePreferences = new MessagePreferenceSync(Cache, () => Connection.Api);
        ReadState = new ReadStateSync(Cache, () => Connection.Api);
        DevicePresence = new DevicePresenceService(Connection, Cache);
        Connection.ConnectionChanged += (_, _) => Media.AccessAllowed = Connection.IsConnected && !Connection.TokenRejected;
        Localization = new LocalizationService();
        Notifications = new NotificationService();
        Appearance = new AppearanceService(Cache);
        VcfContacts = new VcfContactImporter(Cache);
        ServerContacts = new ServerContactsSyncService(Cache, () => Connection.Api);
    }

    public ConnectionManager Connection { get; }
    public LocalCacheStore Cache { get; }
    public ChatPreferenceSync ChatPreferences { get; }
    public MessagePreferenceSync MessagePreferences { get; }
    public ReadStateSync ReadState { get; }
    public DevicePresenceService DevicePresence { get; }
    public MediaCache Media { get; }
    public LocalizationService Localization { get; }
    public NotificationService Notifications { get; }
    public AppearanceService Appearance { get; }
    public VcfContactImporter VcfContacts { get; }
    public ServerContactsSyncService ServerContacts { get; }

    public async Task ClearRejectedContentAsync(bool rejected = false)
    {
        await _rejectedCacheGate.WaitAsync();
        try
        {
            if (rejected) await Cache.SetSettingAsync(SettingKeys.AuthRejected, "true");
            if (await Cache.GetSettingAsync(SettingKeys.AuthRejected) != "true") return;
            await Cache.ClearContentCacheAsync(discardPending: true);
            await ServerContacts.ClearAsync();
            OutgoingSendService.ClearOwnedFiles();
            await Media.ClearAsync();
            await Cache.SetSettingAsync(SettingKeys.AuthRejected, "false");
        }
        finally { _rejectedCacheGate.Release(); }
    }

    public async Task RemoveLegacyGoogleContactsAsync(CancellationToken cancellationToken = default)
    {
        await Cache.InitializeAsync(cancellationToken);
        if (await Cache.GetSettingAsync(SettingKeys.LegacyGoogleCleaned, cancellationToken) == "1") return;
#if !MICAGO_VISUAL_CHECK
        try { _secrets.Delete("google-contacts-refresh-token"); } catch { }
#endif
        await Cache.ClearContactsBySourceAsync("google", cancellationToken);
        await Cache.SetSettingsAsync([
            new KeyValuePair<string, string>(SettingKeys.GoogleClientId, string.Empty),
            new KeyValuePair<string, string>(SettingKeys.GoogleSyncToken, string.Empty),
            new KeyValuePair<string, string>(SettingKeys.GoogleLastSync, string.Empty),
            new KeyValuePair<string, string>(SettingKeys.LegacyGoogleCleaned, "1"),
        ], cancellationToken);
    }

    public void Dispose()
    {
        DevicePresence.Dispose();
        Connection.Dispose();
        ChatPreferences.Dispose();
        MessagePreferences.Dispose();
        ReadState.Dispose();
        ServerContacts.Dispose();
        Media.Dispose();
        Cache.Dispose();
        Notifications.Dispose();
        _rejectedCacheGate.Dispose();
    }
}
