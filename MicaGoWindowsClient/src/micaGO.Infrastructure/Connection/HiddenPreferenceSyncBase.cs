using System.Text.Json;
using MicaGo.Infrastructure.Api;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.Infrastructure.Connection;

public abstract class HiddenPreferenceSyncBase<TRow, TChange, TMutation, TSnapshot>(
    LocalCacheStore cache,
    Func<IMicaGoApi?> api,
    string settingKey,
    string logScope,
    string connectRequiredMessage) : IHiddenPreferences, IDisposable
{
    private readonly SemaphoreSlim _gate = new(1, 1);
    protected PreferenceState State { get; private set; } = new();
    private bool _loaded;
    private HashSet<string> _hidden = new(StringComparer.Ordinal);
    private string? _savedState;
    private string? _publishedError;

    protected LocalCacheStore Cache => cache;
    public IReadOnlySet<string> Hidden => _hidden;
    public int LegacyCount => State.Legacy.Count;
    public bool HasConflicts => State.Conflicts.Count > 0;
    public bool Pending => State.Queue.Count > 0;
    public string? ErrorKey { get; private set; }
    public event EventHandler? Changed;

    public sealed class PreferenceState
    {
        public string? ServerId { get; set; }
        public Dictionary<string, TRow> Rows { get; set; } = new(StringComparer.Ordinal);
        public List<TMutation> Queue { get; set; } = [];
        public List<TMutation> Conflicts { get; set; } = [];
        public HashSet<string> Legacy { get; set; } = new(StringComparer.Ordinal);
    }

    protected abstract string GetRowKey(TRow row);
    protected abstract bool IsRowHidden(TRow row);
    protected abstract long GetRowRevision(TRow row);

    protected abstract string GetChangeKey(TChange change);
    protected abstract bool IsChangeHidden(TChange change);
    protected abstract long GetChangeBaseRevision(TChange change);
    protected abstract TChange CreateChange(string key, bool hidden, long baseRevision);
    protected abstract TChange WithChangeBaseRevision(TChange change, long baseRevision);

    protected abstract IReadOnlyList<TChange> GetMutationChanges(TMutation mutation);
    protected abstract TMutation CreateMutation(string serverId, string mutationId, IReadOnlyList<TChange> changes);
    protected abstract TMutation WithMutationChanges(TMutation mutation, IReadOnlyList<TChange> changes);

    protected abstract string GetSnapshotServerId(TSnapshot snapshot);
    protected abstract IReadOnlyList<TRow> GetSnapshotData(TSnapshot snapshot);

    protected abstract Task<TSnapshot> FetchSnapshotAsync(IMicaGoApi client, CancellationToken ct);
    protected abstract Task<TSnapshot> PatchMutationAsync(IMicaGoApi client, TMutation mutation, CancellationToken ct);
    protected abstract Task<HashSet<string>> LoadLegacyKeysAsync(CancellationToken ct);

    protected virtual Task OnBeforePublishStateAsync(HashSet<string> hidden, CancellationToken ct) => Task.CompletedTask;
    protected virtual IReadOnlyList<string> PrepareKeysForQueue(string[] requested, bool hidden) => requested;
    protected virtual IEnumerable<string> LegacyKeysToImport() => State.Legacy.ToArray();

    private static PreferenceState NormalizeState(PreferenceState loaded)
    {
        loaded.Rows = new Dictionary<string, TRow>(loaded.Rows, StringComparer.Ordinal);
        loaded.Legacy = new HashSet<string>(loaded.Legacy, StringComparer.Ordinal);
        return loaded;
    }

    protected async Task LoadAsync(CancellationToken ct)
    {
        if (_loaded) return;
        var raw = await cache.GetSettingAsync(settingKey, ct);
        if (!string.IsNullOrEmpty(raw))
        {
            var parsed = JsonSerializer.Deserialize<PreferenceState>(raw)
                ?? throw new InvalidDataException("Invalid preference state.");
            State = NormalizeState(parsed);
        }
        else
        {
            State.Legacy = await LoadLegacyKeysAsync(ct);
        }
        _loaded = true;
        await PublishAsync(ct);
    }

    protected async Task PublishAsync(CancellationToken ct)
    {
        var hidden = new HashSet<string>(State.Legacy, StringComparer.Ordinal);
        foreach (var row in State.Rows.Values)
            if (IsRowHidden(row)) hidden.Add(GetRowKey(row));
        foreach (var mutation in State.Queue)
            foreach (var change in GetMutationChanges(mutation))
                if (IsChangeHidden(change)) hidden.Add(GetChangeKey(change));
                else hidden.Remove(GetChangeKey(change));

        _hidden = hidden;
        await OnBeforePublishStateAsync(hidden, ct);

        var encoded = JsonSerializer.Serialize(State);
        var changed = encoded != _savedState || ErrorKey != _publishedError;
        if (encoded != _savedState)
        {
            await cache.SetSettingAsync(settingKey, encoded, ct);
            _savedState = encoded;
        }
        _publishedError = ErrorKey;

        if (changed && Changed is { } subscribers)
        {
            foreach (EventHandler observer in subscribers.GetInvocationList())
            {
                try { observer(this, EventArgs.Empty); }
                catch (Exception error)
                {
                    System.Diagnostics.Debug.WriteLine($"[{logScope}] observer failed: {error.GetType().Name}");
                }
            }
        }
    }

    protected async Task WithGateAsync(Func<CancellationToken, Task> action, CancellationToken ct)
    {
        await _gate.WaitAsync(ct);
        try { await action(ct); }
        finally { _gate.Release(); }
    }

    public Task SyncAsync(CancellationToken ct = default) => WithGateAsync(async token =>
    {
        await LoadAsync(token);
        await SyncInnerAsync(token);
    }, ct);

    private async Task SyncInnerAsync(CancellationToken ct)
    {
        var client = api();
        if (client is null)
        {
            ErrorKey = "prefsOffline";
            await PublishAsync(ct);
            return;
        }
        try
        {
            var snapshot = await FetchSnapshotAsync(client, ct);
            if (!ReferenceEquals(client, api())) return;
            var snapshotServerId = GetSnapshotServerId(snapshot);
            if (State.ServerId is not null && State.ServerId != snapshotServerId)
            {
                await cache.SetSettingAsync(settingKey + "." + State.ServerId, JsonSerializer.Serialize(State), ct);
                var archived = await cache.GetSettingAsync(settingKey + "." + snapshotServerId, ct);
                State = string.IsNullOrEmpty(archived)
                    ? new PreferenceState()
                    : NormalizeState(JsonSerializer.Deserialize<PreferenceState>(archived)
                        ?? throw new InvalidDataException("Invalid preference state."));
            }
            State.ServerId = snapshotServerId;
            State.Rows = GetSnapshotData(snapshot).ToDictionary(GetRowKey, StringComparer.Ordinal);

            while (State.Queue.Count > 0 && ReferenceEquals(client, api()))
            {
                var request = State.Queue[0];
                try
                {
                    var reply = await PatchMutationAsync(client, request, ct);
                    State.Queue.RemoveAt(0);
                    var requestChanges = GetMutationChanges(request);
                    foreach (var row in GetSnapshotData(reply))
                    {
                        var rowKey = GetRowKey(row);
                        var rowRev = GetRowRevision(row);
                        if (!State.Rows.TryGetValue(rowKey, out var current) || GetRowRevision(current) <= rowRev)
                            State.Rows[rowKey] = row;

                        var matched = requestChanges.FirstOrDefault(change => GetChangeKey(change) == rowKey);
                        if (matched is not null)
                        {
                            var before = GetChangeBaseRevision(matched);
                            for (var i = 0; i < State.Queue.Count; i++)
                            {
                                var updatedChanges = GetMutationChanges(State.Queue[i])
                                    .Select(change => GetChangeKey(change) == rowKey && GetChangeBaseRevision(change) == before
                                        ? WithChangeBaseRevision(change, rowRev)
                                        : change)
                                    .ToArray();
                                State.Queue[i] = WithMutationChanges(State.Queue[i], updatedChanges);
                            }
                        }
                    }
                }
                catch (MicaGoApiException ex) when (ex.StatusCode == 409)
                {
                    var current = await FetchSnapshotAsync(client, ct);
                    if (GetSnapshotServerId(current) != State.ServerId)
                        throw new InvalidOperationException("Preference server changed.");
                    State.Conflicts.Add(request);
                    State.Queue.RemoveAt(0);
                    State.Rows = GetSnapshotData(current).ToDictionary(GetRowKey, StringComparer.Ordinal);
                }
                await PublishAsync(ct);
            }
            ErrorKey = HasConflicts ? "prefsConflict" : null;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch { ErrorKey = "prefsSyncFailed"; }
        await PublishAsync(ct);
    }

    public Task SetHiddenAsync(IEnumerable<string> guids, bool hidden, CancellationToken ct = default) => WithGateAsync(async token =>
    {
        await LoadAsync(token);
        if (State.ServerId is null) await SyncInnerAsync(token);
        if (State.ServerId is null) throw new InvalidOperationException(connectRequiredMessage);
        var requested = guids.Distinct(StringComparer.Ordinal).ToArray();
        var ids = PrepareKeysForQueue(requested, hidden);
        foreach (var batch in ids.Chunk(200))
        {
            var changes = batch
                .Select(guid => CreateChange(guid, hidden, State.Rows.TryGetValue(guid, out var row) ? GetRowRevision(row) : 0))
                .ToArray();
            State.Queue.Add(CreateMutation(State.ServerId, Guid.NewGuid().ToString("N"), changes));
        }
        State.Legacy.ExceptWith(ids);
        await PublishAsync(token);
        await SyncInnerAsync(token);
    }, ct);

    public Task ImportLegacyAsync(CancellationToken ct = default) =>
        SetHiddenAsync(LegacyKeysToImport(), true, ct);

    public Task ResolveConflictsAsync(bool useMine, CancellationToken ct = default) => WithGateAsync(async token =>
    {
        var desired = new Dictionary<string, bool>(StringComparer.Ordinal);
        await LoadAsync(token);
        foreach (var change in State.Conflicts.SelectMany(GetMutationChanges))
            desired[GetChangeKey(change)] = IsChangeHidden(change);

        if (useMine && State.ServerId is { } server)
        {
            foreach (var batch in desired.Chunk(200))
            {
                var changes = batch
                    .Select(pair => CreateChange(pair.Key, pair.Value, State.Rows.TryGetValue(pair.Key, out var row) ? GetRowRevision(row) : 0))
                    .ToArray();
                State.Queue.Add(CreateMutation(server, Guid.NewGuid().ToString("N"), changes));
            }
        }
        State.Conflicts.Clear();
        ErrorKey = null;
        await PublishAsync(token);
        if (useMine) await SyncInnerAsync(token);
    }, ct);

    public void Dispose() => _gate.Dispose();
}
