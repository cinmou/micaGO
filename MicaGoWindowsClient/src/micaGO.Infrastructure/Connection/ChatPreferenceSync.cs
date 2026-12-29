using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.Infrastructure.Connection;

public sealed class ChatPreferenceSync(LocalCacheStore cache, Func<IMicaGoApi?> api)
    : HiddenPreferenceSyncBase<ChatPreference, ChatPreferenceChange, ChatPreferenceMutation, ChatPreferences>(
        cache,
        api,
        SettingKeys.ChatPreferences,
        "Chat preferences",
        "Connect once before syncing hidden chats.")
{
    protected override string GetRowKey(ChatPreference row) => row.ChatGuid;
    protected override bool IsRowHidden(ChatPreference row) => row.Hidden;
    protected override long GetRowRevision(ChatPreference row) => row.Revision;

    protected override string GetChangeKey(ChatPreferenceChange change) => change.ChatGuid;
    protected override bool IsChangeHidden(ChatPreferenceChange change) => change.Hidden;
    protected override long GetChangeBaseRevision(ChatPreferenceChange change) => change.BaseRevision;
    protected override ChatPreferenceChange CreateChange(string key, bool hidden, long baseRevision) =>
        new(key, hidden, baseRevision);
    protected override ChatPreferenceChange WithChangeBaseRevision(ChatPreferenceChange change, long baseRevision) =>
        change with { BaseRevision = baseRevision };

    protected override IReadOnlyList<ChatPreferenceChange> GetMutationChanges(ChatPreferenceMutation mutation) => mutation.Changes;
    protected override ChatPreferenceMutation CreateMutation(string serverId, string mutationId, IReadOnlyList<ChatPreferenceChange> changes) =>
        new(serverId, mutationId, changes);
    protected override ChatPreferenceMutation WithMutationChanges(ChatPreferenceMutation mutation, IReadOnlyList<ChatPreferenceChange> changes) =>
        mutation with { Changes = changes };

    protected override string GetSnapshotServerId(ChatPreferences snapshot) => snapshot.ServerId;
    protected override IReadOnlyList<ChatPreference> GetSnapshotData(ChatPreferences snapshot) => snapshot.Data;

    protected override Task<ChatPreferences> FetchSnapshotAsync(IMicaGoApi client, CancellationToken ct) =>
        client.GetChatPreferencesAsync(ct);

    protected override Task<ChatPreferences> PatchMutationAsync(IMicaGoApi client, ChatPreferenceMutation mutation, CancellationToken ct) =>
        client.PatchChatPreferencesAsync(mutation, ct);

    protected override async Task<HashSet<string>> LoadLegacyKeysAsync(CancellationToken ct) =>
        new(await Cache.GetHiddenChatGuidsAsync(ct), StringComparer.Ordinal);
}
