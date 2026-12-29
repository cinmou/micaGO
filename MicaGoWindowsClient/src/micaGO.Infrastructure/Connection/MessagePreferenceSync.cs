using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.Infrastructure.Connection;

public sealed class MessagePreferenceSync(LocalCacheStore cache, Func<IMicaGoApi?> api)
    : HiddenPreferenceSyncBase<MessagePreference, MessagePreferenceChange, MessagePreferenceMutation, MessagePreferences>(
        cache,
        api,
        SettingKeys.MessagePreferences,
        "Message preferences",
        "Connect once before syncing hidden messages.")
{
    private HashSet<string>? _mirrored;

    protected override string GetRowKey(MessagePreference row) => row.MessageKey;
    protected override bool IsRowHidden(MessagePreference row) => row.Hidden;
    protected override long GetRowRevision(MessagePreference row) => row.Revision;

    protected override string GetChangeKey(MessagePreferenceChange change) => change.MessageKey;
    protected override bool IsChangeHidden(MessagePreferenceChange change) => change.Hidden;
    protected override long GetChangeBaseRevision(MessagePreferenceChange change) => change.BaseRevision;
    protected override MessagePreferenceChange CreateChange(string key, bool hidden, long baseRevision) =>
        new(key, hidden, baseRevision);
    protected override MessagePreferenceChange WithChangeBaseRevision(MessagePreferenceChange change, long baseRevision) =>
        change with { BaseRevision = baseRevision };

    protected override IReadOnlyList<MessagePreferenceChange> GetMutationChanges(MessagePreferenceMutation mutation) => mutation.Changes;
    protected override MessagePreferenceMutation CreateMutation(string serverId, string mutationId, IReadOnlyList<MessagePreferenceChange> changes) =>
        new(serverId, mutationId, changes);
    protected override MessagePreferenceMutation WithMutationChanges(MessagePreferenceMutation mutation, IReadOnlyList<MessagePreferenceChange> changes) =>
        mutation with { Changes = changes };

    protected override string GetSnapshotServerId(MessagePreferences snapshot) => snapshot.ServerId;
    protected override IReadOnlyList<MessagePreference> GetSnapshotData(MessagePreferences snapshot) => snapshot.Data;

    protected override Task<MessagePreferences> FetchSnapshotAsync(IMicaGoApi client, CancellationToken ct) =>
        client.GetMessagePreferencesAsync(ct);

    protected override Task<MessagePreferences> PatchMutationAsync(IMicaGoApi client, MessagePreferenceMutation mutation, CancellationToken ct) =>
        client.PatchMessagePreferencesAsync(mutation, ct);

    protected override async Task<HashSet<string>> LoadLegacyKeysAsync(CancellationToken ct)
    {
        var legacy = new HashSet<string>(await Cache.GetHiddenMessageKeysAsync(ct), StringComparer.Ordinal);
        var rows = await Cache.GetHiddenMessagesAsync(ct);
        foreach (var key in legacy.Where(key => !key.Contains('\u001f')).ToArray())
        {
            var candidates = rows.Where(row => row.Id == key).Select(row => row.ServerKey).Distinct().ToArray();
            if (candidates.Length == 1)
            {
                legacy.Remove(key);
                legacy.Add(candidates[0]);
            }
        }
        return legacy;
    }

    protected override async Task OnBeforePublishStateAsync(HashSet<string> hidden, CancellationToken ct)
    {
        if (_mirrored is null || !_mirrored.SetEquals(hidden))
        {
            await Cache.ApplyMessageVisibilityAsync(hidden, ct);
            _mirrored = new HashSet<string>(hidden, StringComparer.Ordinal);
        }
    }

    protected override IReadOnlyList<string> PrepareKeysForQueue(string[] requested, bool hidden)
    {
        if (!hidden)
        {
            foreach (var key in requested)
            {
                State.Legacy.Remove(key);
                if (key.Contains('\u001f')) State.Legacy.Remove(key.Split('\u001f')[1]);
            }
        }
        return requested.Where(key => key.Split('\u001f') is [{ Length: > 0 }, { Length: > 0 }]).ToArray();
    }

    protected override IEnumerable<string> LegacyKeysToImport() =>
        State.Legacy.Where(key => key.Contains('\u001f')).ToArray();

    public Task RegisterLocalRecordsAsync(CancellationToken ct = default) => WithGateAsync(async token =>
    {
        var imported = await Cache.GetHiddenMessageKeysAsync(token);
        await LoadAsync(token);
        State.Legacy.UnionWith(imported.Except(Hidden));
        await PublishAsync(token);
    }, ct);
}
