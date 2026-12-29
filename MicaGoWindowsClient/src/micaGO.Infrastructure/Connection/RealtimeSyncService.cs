using System.Net.NetworkInformation;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

namespace MicaGo.Infrastructure.Connection;

public sealed record RealtimeMessageBatch(IReadOnlyList<Message> Messages, bool AllowNotifications);
public sealed record RealtimeLogEntry(DateTimeOffset At, string Text);
public sealed record RealtimeDiagnosticsSnapshot(
    RealtimeSyncStatus Status,
    long? LastCursor,
    DateTimeOffset? LastEventAt,
    DateTimeOffset? LastReconnectAt,
    int LastCatchUpCount,
    int ReconnectCount,
    int DirectEventsCount,
    IReadOnlyList<RealtimeLogEntry> Log);

public sealed class RealtimeSyncService(
    IMicaGoApi api,
    LocalCacheStore cache,
    ChatPreferenceSync? preferences = null,
    Func<CancellationToken, Task>? reselectRoute = null,
    MessagePreferenceSync? messagePreferences = null,
    ReadStateSync? readState = null,
    Func<CancellationToken,Task>? refreshEndpoints = null,
    Func<bool>? credentialRejected = null) : IAsyncDisposable
{
    private const string CursorKey = SettingKeys.SyncCursor;
    private const int MaxLogEntries = 200;
    private readonly CancellationTokenSource _shutdown = new();
    private readonly SemaphoreSlim _catchUpGate = new(1, 1);
    private readonly object _diagGate = new();
    private readonly object _reconnectGate = new();
    private readonly Queue<RealtimeLogEntry> _log = new();
    private CancellationTokenSource? _reconnectCts;
    private Task? _loop;
    private RealtimeSyncStatus _status = RealtimeSyncStatus.Idle;
    private long? _lastCursor;
    private DateTimeOffset? _lastEventAt;
    private DateTimeOffset? _lastReconnectAt;
    private int _lastCatchUpCount;
    private int _reconnectCount;
    private int _directEventsCount;

    public event EventHandler? ChatMuteChanged;
    public event EventHandler? ContactsChanged;
    public event EventHandler<RealtimeMessageBatch>? MessagesChanged;
    public event EventHandler<RealtimeSyncStatus>? StatusChanged;
    public event EventHandler<MessageActionCapabilities>? CapabilitiesChanged;
    public event EventHandler? DiagnosticsChanged;

    public RealtimeDiagnosticsSnapshot GetDiagnostics()
    {
        lock (_diagGate)
        {
            return new RealtimeDiagnosticsSnapshot(
                _status,
                _lastCursor,
                _lastEventAt,
                _lastReconnectAt,
                _lastCatchUpCount,
                _reconnectCount,
                _directEventsCount,
                _log.ToArray());
        }
    }

    public void ClearLog()
    {
        lock (_diagGate) _log.Clear();
        DiagnosticsChanged?.Invoke(this, EventArgs.Empty);
    }

    public void RequestReconnect()
    {
        AppendLog("manual reconnect requested");
        CancelReconnectCts();
    }

    private void CancelReconnectCts()
    {
        lock (_reconnectGate)
        {
            try { _reconnectCts?.Cancel(); } catch { }
        }
    }

    private void AppendLog(string text)
    {
        lock (_diagGate)
        {
            _log.Enqueue(new RealtimeLogEntry(DateTimeOffset.Now, text));
            while (_log.Count > MaxLogEntries) _log.Dequeue();
        }
        DiagnosticsChanged?.Invoke(this, EventArgs.Empty);
    }

    private void SetStatus(RealtimeSyncStatus status)
    {
        lock (_diagGate) _status = status;
        StatusChanged?.Invoke(this, status);
        DiagnosticsChanged?.Invoke(this, EventArgs.Empty);
    }

    private bool _networkSubscribed;
    private long _lastNetworkTriggerTicks;

    public void Start()
    {
        if (_loop is not null) return;
        try
        {
            NetworkChange.NetworkAddressChanged += OnNetworkAddressChanged;
            _networkSubscribed = true;
        }
        catch { }
        _loop = Task.Run(() => RunAsync(_shutdown.Token));
    }

    private void OnNetworkAddressChanged(object? sender, EventArgs e)
    {
        var now = Environment.TickCount64;
        var prior = Interlocked.Read(ref _lastNetworkTriggerTicks);
        if (now - prior < 2000 || Interlocked.CompareExchange(ref _lastNetworkTriggerTicks, now, prior) != prior) return;
        AppendLog("network address changed; refreshing stream");
        CancelReconnectCts();
    }

    public Task CatchUpAsync(CancellationToken cancellationToken = default, bool allowNotifications = true) =>
        CatchUpCoreAsync(cancellationToken, allowNotifications, includeAuxSync: true);

    private async Task CatchUpCoreAsync(CancellationToken cancellationToken, bool allowNotifications, bool includeAuxSync)
    {
        await _catchUpGate.WaitAsync(cancellationToken);
        try
        {
            // Pull delta FIRST so missed messages are never blocked or skipped
            // when auxiliary preference or read-state endpoints hit transient
            // timeouts or 502/504 responses on unstable networks.
            var raw = await cache.GetSettingAsync(CursorKey, cancellationToken);
            long? cursor = long.TryParse(raw, out var parsed) ? parsed : null;
            var totalFetched = 0;
            do
            {
                var delta = await api.GetMessagesDeltaAsync(cursor, cancellationToken: cancellationToken);
                cursor = delta.Cursor;
                totalFetched += delta.Messages.Count;
                if (delta.Messages.Count > 0)
                {
                    await cache.UpsertMessagesAsync(delta.Messages, cancellationToken);
                }
                // Persist rows before advancing the recovery cursor. A failed
                // cache write must leave this page eligible for replay.
                await cache.SetSettingAsync(CursorKey, delta.Cursor.ToString(), cancellationToken);
                if (delta.Messages.Count > 0)
                    MessagesChanged?.Invoke(this, new RealtimeMessageBatch(delta.Messages, allowNotifications));
                if (!delta.HasMore) break;
            } while (!cancellationToken.IsCancellationRequested);
            lock (_diagGate)
            {
                _lastCursor = cursor;
                _lastCatchUpCount = totalFetched;
            }
            AppendLog($"delta catch-up cursor={cursor?.ToString() ?? "—"} count={totalFetched}");

            if (includeAuxSync)
            {
                if (preferences is not null) await RunAuxSyncSafeAsync(() => preferences.SyncAsync(cancellationToken), "chat-preferences", cancellationToken);
                if (messagePreferences is not null) await RunAuxSyncSafeAsync(() => messagePreferences.SyncAsync(cancellationToken), "message-preferences", cancellationToken);
                if (readState is not null) await RunAuxSyncSafeAsync(() => readState.SyncAsync(cancellationToken), "read-state", cancellationToken);
            }
        }
        finally { _catchUpGate.Release(); }
    }

    private async Task RunAuxSyncSafeAsync(Func<Task> sync, string name, CancellationToken cancellationToken)
    {
        try
        {
            await sync();
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (CredentialRejectedException) { throw; }
        catch (MicaGo.Infrastructure.Api.MicaGoApiException error) when (error.StatusCode == 401 && (error.Code == "unauthorized" || credentialRejected?.Invoke() == true)) { throw; }
        catch (Exception error)
        {
            AppendLog($"{name} sync skipped ({error.GetType().Name})");
        }
    }

    private async Task CatchUpInStreamSafeAsync(CancellationToken cancellationToken)
    {
        try
        {
            await CatchUpCoreAsync(cancellationToken, allowNotifications: true, includeAuxSync: false);
        }
        catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { throw; }
        catch (CredentialRejectedException) { throw; }
        catch (MicaGo.Infrastructure.Api.MicaGoApiException error) when (error.StatusCode == 401) { throw; }
        catch (Exception error)
        {
            AppendLog($"in-stream delta skipped ({error.GetType().Name}); keeping socket live");
        }
    }

    private async Task RunAsync(CancellationToken cancellationToken)
    {
        var attempt = 0;
        var completedInitialCatchUp = false;
        while (!cancellationToken.IsCancellationRequested && credentialRejected?.Invoke() != true)
        {
            var cycleCts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
            lock (_reconnectGate) _reconnectCts = cycleCts;
            var cycleToken = cycleCts.Token;
            try
            {
                if(refreshEndpoints is not null) await refreshEndpoints(cycleToken);
                await RefreshCapabilitiesAsync(cycleToken);
                SetStatus(RealtimeSyncStatus.CatchingUp);
                // The first delta pass can contain everything accumulated while
                // the app was closed (or the complete history when no cursor is
                // stored). Cache and render it, but never surface it as a new
                // Windows notification. Reconnect catch-up after this point is
                // eligible because those messages arrived during this run.
                await CatchUpAsync(cycleToken, completedInitialCatchUp);
                completedInitialCatchUp = true;
                SetStatus(RealtimeSyncStatus.Live);
                AppendLog("realtime stream live");
                attempt = 0;
                await foreach (var realtimeEvent in api.ListenRealtimeAsync(cycleToken))
                {
                    lock (_diagGate) _lastEventAt = DateTimeOffset.Now;
                    AppendLog($"event {realtimeEvent.Type}");
                    if (realtimeEvent.Type == "sync:rules") ChatMuteChanged?.Invoke(this, EventArgs.Empty);
                    if (realtimeEvent.Type == "contacts:updated") ContactsChanged?.Invoke(this, EventArgs.Empty);
                    if (realtimeEvent.Type == "capabilities:updated")
                    {
                        await RefreshCapabilitiesAsync(cycleToken);
                        continue;
                    }
                    if (realtimeEvent.Type == "connection:updated")
                    {
                        if (refreshEndpoints is not null) await RunAuxSyncSafeAsync(() => refreshEndpoints(cycleToken), "endpoints", cycleToken);
                        continue;
                    }
                    if (realtimeEvent.Type == "read-state:changed")
                    {
                        if (readState is not null) await RunAuxSyncSafeAsync(() => readState.SyncAsync(cycleToken), "read-state", cycleToken);
                        continue;
                    }
                    if (realtimeEvent.Type == "message-preferences:changed")
                    {
                        if (messagePreferences is not null) await RunAuxSyncSafeAsync(() => messagePreferences.SyncAsync(cycleToken), "message-preferences", cycleToken);
                        continue;
                    }
                    if (realtimeEvent.Type == "chat-preferences:changed")
                    {
                        if (preferences is not null) await RunAuxSyncSafeAsync(() => preferences.SyncAsync(cycleToken), "chat-preferences", cycleToken);
                        continue;
                    }
                    // Frames that carry the full message JSON apply immediately —
                    // read receipts and edits update rows the rowid-based delta
                    // cursor never re-surfaces.
                    if (realtimeEvent.Message is { } message)
                    {
                        lock (_diagGate) _directEventsCount++;
                        await cache.UpsertMessagesAsync([message], cycleToken);
                        MessagesChanged?.Invoke(this, new RealtimeMessageBatch([message], true));
                    }
                    await CatchUpInStreamSafeAsync(cycleToken);
                }
            }
            catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested) { break; }
            catch (OperationCanceledException) when (cycleCts.IsCancellationRequested)
            {
                lock (_diagGate) { _reconnectCount++; _lastReconnectAt = DateTimeOffset.Now; }
                SetStatus(RealtimeSyncStatus.Reconnecting);
                if (reselectRoute is not null)
                {
                    try { await reselectRoute(cancellationToken); }
                    catch when (!cancellationToken.IsCancellationRequested) { }
                }
            }
            catch (MicaGo.Infrastructure.Api.MicaGoApiException error) when (error.StatusCode == 401 && (error.Code == "unauthorized" || credentialRejected?.Invoke() == true)) { break; }
            catch (CredentialRejectedException) { break; }
            catch (Exception error)
            {
                if (credentialRejected?.Invoke() == true) break;
                attempt++;
                lock (_diagGate) { _reconnectCount++; _lastReconnectAt = DateTimeOffset.Now; }
                SetStatus(RealtimeSyncStatus.Reconnecting);
                AppendLog($"stream error ({error.GetType().Name}); retry #{attempt}");
                // W-UI9: re-run route selection before reconnecting, so a dropped
                // route falls back to another one (a manual switch also lands
                // here, through the cancelled socket).
                if (reselectRoute is not null)
                {
                    try { await reselectRoute(cancellationToken); }
                    catch when (!cancellationToken.IsCancellationRequested) { }
                }
                var delay = TimeSpan.FromSeconds(Math.Min(30, Math.Pow(2, Math.Min(attempt, 5))));
                try { await Task.Delay(delay, cancellationToken); } catch (OperationCanceledException) { break; }
            }
            finally
            {
                lock (_reconnectGate) _reconnectCts = null;
                cycleCts.Dispose();
            }
        }
    }

    private async Task RefreshCapabilitiesAsync(CancellationToken cancellationToken) {
        try {
            var capabilities=await api.GetMessageActionCapabilitiesAsync(cancellationToken);
            CapabilitiesChanged?.Invoke(this,capabilities);
        }
        catch(OperationCanceledException) when(cancellationToken.IsCancellationRequested) {throw;}
        catch(OperationCanceledException) { }
        catch(HttpRequestException) { }
        catch(MicaGo.Infrastructure.Api.MicaGoApiException) { }
    }

    public async ValueTask DisposeAsync()
    {
        if (_networkSubscribed)
        {
            _networkSubscribed = false;
            try { NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged; } catch { }
        }
        _shutdown.Cancel();
        if (_loop is not null) { try { await _loop; } catch (OperationCanceledException) { } }
        _shutdown.Dispose(); _catchUpGate.Dispose();
    }
}
