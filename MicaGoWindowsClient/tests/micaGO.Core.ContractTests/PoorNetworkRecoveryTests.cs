using System.Collections.Concurrent;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading.Channels;
using Microsoft.Data.Sqlite;
using MicaGo.Core.Connection;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Api;
using MicaGo.Infrastructure.Connection;
using MicaGo.Infrastructure.Contracts;
using MicaGo.Infrastructure.Storage;

internal static class PoorNetworkRecoveryTests
{
    public static async Task RunAsync()
    {
        await AuxSyncFailuresNeverBlockDeltaAsync();
        await InStreamDeltaFailureKeepsSocketLiveAsync();
        await Structured401IsNotSwallowedAsync();
        await EndpointProbeTimeoutsRespectRouteKindAsync();
        await ChaosRecoveryConvergesWithoutLossOrDuplicatesAsync();
    }

    // W1 (A2 equiv): transient 502/504 from auxiliary endpoints must never block or skip delta catch-up.
    private static async Task AuxSyncFailuresNeverBlockDeltaAsync()
    {
        var path = TempDb("aux");
        try
        {
            using var cache = new LocalCacheStore(path);
            var api = new FaultyFakeApi();
            var chatPrefs = new ChatPreferenceSync(cache, () => api);
            var msgPrefs = new MessagePreferenceSync(cache, () => api);
            var readState = new ReadStateSync(cache, () => api);
            await using var sync = new RealtimeSyncService(api, cache, chatPrefs, messagePreferences: msgPrefs, readState: readState);

            api.AddMessage("m-seed", "chat-1", 1000);
            await sync.CatchUpAsync(allowNotifications: false);

            api.AddMessage("m-notif-2", "chat-1", 2000);
            api.FailChatPreferences = new MicaGoApiException("Bad gateway", 502, code: "http_502");
            api.FailMessagePreferences = new MicaGoApiException("Gateway timeout", 504, code: "http_504");
            api.FailReadState = new MicaGoApiException("Bad gateway", 502, code: "http_502");

            await sync.CatchUpAsync(allowNotifications: true);

            var rows = await cache.GetMessagesAsync("chat-1", 20);
            True(rows.Any(r => r.Id == "m-notif-2"), "m-notif-2 was blocked or skipped by aux sync 502/504");
            Equal(api.Cursor.ToString(), await cache.GetSettingAsync("sync.cursor"));
        }
        finally { CleanupDb(path); }
    }

    // W2 (T3 isolation equiv): transient 502 on in-stream delta keeps the socket live and converges on the next event.
    private static async Task InStreamDeltaFailureKeepsSocketLiveAsync()
    {
        var path = TempDb("instream");
        try
        {
            using var cache = new LocalCacheStore(path);
            var api = new FaultyFakeApi();
            await using var sync = new RealtimeSyncService(api, cache);

            var live = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            sync.StatusChanged += (_, s) => { if (s == RealtimeSyncStatus.Live) live.TrySetResult(); };

            api.AddMessage("m-init", "chat-1", 1000);
            sync.Start();
            await live.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await api.WaitForListenerAsync(TimeSpan.FromSeconds(5));
            var initialReconnects = sync.GetDiagnostics().ReconnectCount;

            api.AddMessage("m-miss-1", "chat-1", 2000);
            api.EnqueueDeltaFailure(new MicaGoApiException("Bad gateway", 502, code: "http_502"));
            api.EmitEvent("message:new", "chat-1");

            await WaitUntilAsync(
                () => Task.FromResult(sync.GetDiagnostics().Log.Any(l => l.Text.Contains("in-stream delta skipped", StringComparison.Ordinal))),
                TimeSpan.FromSeconds(4),
                "in-stream delta skipped log");

            var afterFail = sync.GetDiagnostics();
            Equal(RealtimeSyncStatus.Live.ToString(), afterFail.Status.ToString());
            Equal(initialReconnects.ToString(), afterFail.ReconnectCount.ToString());

            api.AddMessage("m-next-2", "chat-1", 3000);
            api.EmitEvent("message:new", "chat-1");

            await WaitUntilAsync(async () =>
            {
                var r = await cache.GetMessagesAsync("chat-1", 20);
                return r.Any(m => m.Id == "m-miss-1") && r.Any(m => m.Id == "m-next-2");
            }, TimeSpan.FromSeconds(5), "convergence on next event");

            var rows = await cache.GetMessagesAsync("chat-1", 20);
            Equal(rows.Count.ToString(), rows.Select(r => r.Id).Distinct().Count().ToString());
        }
        finally { CleanupDb(path); }
    }

    // W3: structured 401 unauthorized must never be swallowed by CatchUpInStreamSafeAsync.
    private static async Task Structured401IsNotSwallowedAsync()
    {
        var path = TempDb("401");
        try
        {
            using var cache = new LocalCacheStore(path);
            var api = new FaultyFakeApi();
            var rejected = false;
            api.CredentialRejected += (_, _) => rejected = true;
            await using var sync = new RealtimeSyncService(api, cache, credentialRejected: () => rejected);

            var live = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            sync.StatusChanged += (_, s) => { if (s == RealtimeSyncStatus.Live) live.TrySetResult(); };

            sync.Start();
            await live.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await api.WaitForListenerAsync(TimeSpan.FromSeconds(5));

            api.EnqueueDeltaFailure(new MicaGoApiException("Unauthorized", 401, code: "unauthorized"));
            api.EmitEvent("message:new", "chat-1");

            await WaitUntilAsync(() => Task.FromResult(rejected), TimeSpan.FromSeconds(4), "credential rejected");
            await Task.Delay(150);

            var diag = sync.GetDiagnostics();
            True(!diag.Log.Any(l => l.Text.Contains("in-stream delta skipped", StringComparison.Ordinal)),
                "structured 401 was swallowed by CatchUpInStreamSafeAsync");
        }
        finally { CleanupDb(path); }
    }

    // W4 (B3 equiv): LAN probes time out at 4s while Public and VPN probes allow 8s.
    private static async Task EndpointProbeTimeoutsRespectRouteKindAsync()
    {
        await using var server = DelayedTlsHealthServer.Start(TimeSpan.FromMilliseconds(4500));
        var selector = new EndpointSelector();
        var lan = new ConnectionEndpoint(EndpointKind.Lan, server.BaseUrl, server.WsUrl, TlsFingerprint: server.Fingerprint, Vpn: false);
        var pub = new ConnectionEndpoint(EndpointKind.Public, server.BaseUrl, server.WsUrl, TlsFingerprint: server.Fingerprint, Vpn: false);
        var vpn = new ConnectionEndpoint(EndpointKind.Lan, server.BaseUrl, server.WsUrl, TlsFingerprint: server.Fingerprint, Vpn: true);

        var results = await Task.WhenAll(
            selector.ProbeAsync(lan, "token"),
            selector.ProbeAsync(pub, "token"),
            selector.ProbeAsync(vpn, "token"));

        True(!results[0].IsAvailable, $"expected LAN 4.5s route to time out under 4s, but succeeded in {results[0].Latency.TotalMilliseconds:F0}ms");
        True(results[1].IsAvailable, $"expected Public 4.5s route to pass under 8s, got: {results[1].Error}");
        True(results[2].IsAvailable, $"expected VPN 4.5s route to pass under 8s, got: {results[2].Error}");
    }

    // W5 (T4 equiv): jitter + 20% transient 502/504 + periodic WS drops converge with 0 lost and 0 duplicate messages.
    private static async Task ChaosRecoveryConvergesWithoutLossOrDuplicatesAsync()
    {
        var path = TempDb("chaos");
        try
        {
            using var cache = new LocalCacheStore(path);
            var api = new FaultyFakeApi();
            var chatPrefs = new ChatPreferenceSync(cache, () => api);
            var readState = new ReadStateSync(cache, () => api);
            await using var sync = new RealtimeSyncService(api, cache, chatPrefs, readState: readState);

            var live = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            sync.StatusChanged += (_, s) => { if (s == RealtimeSyncStatus.Live) live.TrySetResult(); };

            api.AddMessage("m-chaos-0", "chat-1", 1000);
            sync.Start();
            await live.Task.WaitAsync(TimeSpan.FromSeconds(5));
            await api.WaitForListenerAsync(TimeSpan.FromSeconds(5));

            api.EnableChaos(seed: 42, failRate: 0.20, maxJitterMs: 80);
            api.FailChatPreferences = new MicaGoApiException("Bad gateway", 502, code: "http_502");
            api.FailReadState = new MicaGoApiException("Gateway timeout", 504, code: "http_504");

            for (var i = 1; i <= 10; i++)
            {
                api.AddMessage($"m-in-{i}", "chat-1", 1000 + i * 100);
                if (i == 3 || i == 7)
                {
                    api.DropCurrentListener();
                }
                else
                {
                    api.EmitEvent("message:new", "chat-1");
                }
                await Task.Delay(50);
            }

            api.DisableChaos();
            sync.RequestReconnect();

            await WaitUntilAsync(async () =>
            {
                var r = await cache.GetMessagesAsync("chat-1", 50);
                return r.Count(m => m.Id.StartsWith("m-in-", StringComparison.Ordinal)) == 10;
            }, TimeSpan.FromSeconds(10), "chaos convergence");

            var rows = await cache.GetMessagesAsync("chat-1", 50);
            var ids = rows.Select(r => r.Id).ToList();
            Equal(ids.Count.ToString(), ids.Distinct().Count().ToString());
            for (var i = 1; i <= 10; i++)
            {
                True(ids.Contains($"m-in-{i}"), $"missing incoming message m-in-{i}");
            }
            Equal(api.Cursor.ToString(), await cache.GetSettingAsync("sync.cursor"));
        }
        finally { CleanupDb(path); }
    }

    private static string TempDb(string tag) =>
        Path.Combine(Path.GetTempPath(), $"micago-weaknet-{tag}-{Guid.NewGuid():N}.db");

    private static void CleanupDb(string path)
    {
        SqliteConnection.ClearAllPools();
        foreach (var suffix in new[] { "", "-wal", "-shm" })
        {
            try { if (File.Exists(path + suffix)) File.Delete(path + suffix); } catch { }
        }
    }

    private static async Task WaitUntilAsync(Func<Task<bool>> predicate, TimeSpan timeout, string label)
    {
        var deadline = DateTimeOffset.UtcNow + timeout;
        while (DateTimeOffset.UtcNow < deadline)
        {
            if (await predicate()) return;
            await Task.Delay(25);
        }
        throw new TimeoutException($"Timed out waiting for: {label}");
    }

    private static void Equal(string? expected, string? actual)
    {
        if (expected != actual) throw new InvalidOperationException($"Expected {expected}, got {actual}");
    }

    private static void True(bool value, string message)
    {
        if (!value) throw new InvalidOperationException(message);
    }

    private sealed class FaultyFakeApi : IMicaGoApi
    {
        private readonly object _gate = new();
        private readonly List<(long Seq, Message Msg)> _messages = [];
        private readonly ConcurrentQueue<Exception> _deltaFailures = new();
        private Channel<RealtimeEvent> _events = Channel.CreateUnbounded<RealtimeEvent>();
        private TaskCompletionSource _listenerReady = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private long _cursor = 100;
        private Random? _chaosRng;
        private double _chaosFailRate;
        private int _chaosMaxJitterMs;

        public event EventHandler? CredentialRejected;
        public string BaseUrl => "https://127.0.0.1:0";
        public long Cursor => Interlocked.Read(ref _cursor);
        public Exception? FailChatPreferences { get; set; }
        public Exception? FailMessagePreferences { get; set; }
        public Exception? FailReadState { get; set; }

        public void AddMessage(string id, string chatId, long dateCreated)
        {
            var seq = Interlocked.Increment(ref _cursor);
            lock (_gate) _messages.Add((seq, new Message(id, chatId, id, "", false, MessageDeliveryState.Delivered, DateCreated: dateCreated)));
        }

        public void EnqueueDeltaFailure(Exception ex) => _deltaFailures.Enqueue(ex);

        public void EnableChaos(int seed, double failRate, int maxJitterMs)
        {
            lock (_gate)
            {
                _chaosRng = new Random(seed);
                _chaosFailRate = failRate;
                _chaosMaxJitterMs = maxJitterMs;
            }
        }

        public void DisableChaos()
        {
            lock (_gate)
            {
                _chaosRng = null;
                _chaosFailRate = 0;
                _chaosMaxJitterMs = 0;
            }
        }

        public void EmitEvent(string type, string chatId) => _events.Writer.TryWrite(new RealtimeEvent(type, chatId, null));

        public Task WaitForListenerAsync(TimeSpan timeout) => _listenerReady.Task.WaitAsync(timeout);

        public void DropCurrentListener()
        {
            var old = _events;
            _events = Channel.CreateUnbounded<RealtimeEvent>();
            _listenerReady = new(TaskCreationOptions.RunContinuationsAsynchronously);
            old.Writer.TryComplete(new IOException("Simulated WebSocket drop"));
        }

        public async Task<MessageDelta> GetMessagesDeltaAsync(long? since, int limit = 200, CancellationToken cancellationToken = default)
        {
            int jitterMs = 0;
            Exception? chaosError = null;
            lock (_gate)
            {
                if (_chaosRng is not null)
                {
                    if (_chaosMaxJitterMs > 0) jitterMs = _chaosRng.Next(_chaosMaxJitterMs);
                    if (_chaosFailRate > 0 && _chaosRng.NextDouble() < _chaosFailRate)
                    {
                        var status = _chaosRng.Next(2) == 0 ? 502 : 504;
                        chaosError = new MicaGoApiException($"Chaos HTTP {status}", status, code: $"http_{status}");
                    }
                }
            }
            if (jitterMs > 0) await Task.Delay(jitterMs, cancellationToken);
            if (_deltaFailures.TryDequeue(out var injected))
            {
                if (injected is MicaGoApiException { StatusCode: 401, Code: "unauthorized" })
                {
                    CredentialRejected?.Invoke(this, EventArgs.Empty);
                }
                throw injected;
            }
            if (chaosError is not null) throw chaosError;

            var after = since ?? 0;
            lock (_gate)
            {
                var page = _messages.Where(m => m.Seq > after).Select(m => m.Msg).ToArray();
                return new MessageDelta(page, [], _cursor, false);
            }
        }

        public async IAsyncEnumerable<RealtimeEvent> ListenRealtimeAsync([EnumeratorCancellation] CancellationToken cancellationToken = default)
        {
            var current = _events;
            _listenerReady.TrySetResult();
            await foreach (var item in current.Reader.ReadAllAsync(cancellationToken))
            {
                yield return item;
            }
        }

        public Task<ChatPreferences> GetChatPreferencesAsync(CancellationToken cancellationToken = default) =>
            FailChatPreferences is { } ex ? Task.FromException<ChatPreferences>(ex) : Task.FromResult(new ChatPreferences("srv", 1, []));
        public Task<MessagePreferences> GetMessagePreferencesAsync(CancellationToken cancellationToken = default) =>
            FailMessagePreferences is { } ex ? Task.FromException<MessagePreferences>(ex) : Task.FromResult(new MessagePreferences("srv", 1, []));
        public Task<ReadState> GetReadStateAsync(CancellationToken ct = default) =>
            FailReadState is { } ex ? Task.FromException<ReadState>(ex) : Task.FromResult(new ReadState("srv", 1, []));
        public Task<ChatPreferences> PatchChatPreferencesAsync(ChatPreferenceMutation mutation, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task SetChatsMutedAsync(IReadOnlyList<string> chatGuids, bool muted, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<HashSet<string>> GetMutedChatGuidsAsync(CancellationToken cancellationToken = default) => Task.FromResult(new HashSet<string>(StringComparer.Ordinal));
        public Task<MessagePreferences> PatchMessagePreferencesAsync(MessagePreferenceMutation mutation, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task<ReadState> PatchReadStateAsync(ReadStateMutation mutation, CancellationToken ct = default) => throw new NotSupportedException();
        public Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken cancellationToken = default) => Task.FromResult<IReadOnlyList<ChatSummary>>([]);
        public Task<MessageHistoryPage> GetMessageHistoryAsync(IReadOnlyList<string> chatIds, int limit = 50, string? before = null, CancellationToken cancellationToken = default, string? around = null) => Task.FromResult(new MessageHistoryPage([], null, false));
        public Task<Message> SendTextAsync(string chatId, string text, string? tempId = null, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task<AttachmentUploadResult> SendAttachmentAsync(string chatId, string tempId, string filePath, bool isAudioMessage = false, IProgress<double>? progress = null, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task CopyAttachmentAsync(string attachmentId, Stream destination, bool preview = false, bool playable = false, CancellationToken cancellationToken = default) => throw new NotSupportedException();
        public Task<bool> GetTestContactEnabledAsync(CancellationToken cancellationToken = default) => Task.FromResult(false);
        public Task SetTestContactEnabledAsync(bool enabled, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task<ServerSyncSettings> GetSyncSettingsAsync(CancellationToken cancellationToken = default) => Task.FromResult(new ServerSyncSettings("hybrid", 100, true, true, true, false, false, false));
        public Task<ServerSyncSettings> SetSyncSettingsAsync(ServerSyncSettings settings, CancellationToken cancellationToken = default) => Task.FromResult(settings);
        public Task<string> RegisterDeviceAsync(DeviceRegistration registration, CancellationToken cancellationToken = default) => Task.FromResult(registration.Id);
        public Task HeartbeatDeviceAsync(string deviceId, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public MessageActionCapabilities ActionCapabilities { get; set; } = new(false, false, false);
        public Task<MessageActionCapabilities> GetMessageActionCapabilitiesAsync(CancellationToken cancellationToken = default) => Task.FromResult(ActionCapabilities);
        public Task EditMessageAsync(string chatId, string messageId, string text, int partIndex = 0, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task RetractMessageAsync(string chatId, string messageId, int partIndex = 0, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public Task DeleteMessageAsync(string chatId, string messageId, CancellationToken cancellationToken = default) => Task.CompletedTask;
        public void Dispose() => _events.Writer.TryComplete();
    }

    private sealed class DelayedTlsHealthServer : IAsyncDisposable
    {
        private readonly TcpListener _listener;
        private readonly X509Certificate2 _cert;
        private readonly TimeSpan _healthDelay;
        private readonly CancellationTokenSource _cts = new();
        private readonly Task _acceptLoop;

        public string BaseUrl { get; }
        public string WsUrl { get; }
        public string Fingerprint { get; }

        private DelayedTlsHealthServer(TcpListener listener, X509Certificate2 cert, TimeSpan healthDelay)
        {
            _listener = listener;
            _cert = cert;
            _healthDelay = healthDelay;
            var port = ((IPEndPoint)_listener.LocalEndpoint).Port;
            BaseUrl = $"https://127.0.0.1:{port}";
            WsUrl = $"wss://127.0.0.1:{port}/ws";
            Fingerprint = cert.GetCertHashString(HashAlgorithmName.SHA256);
            _acceptLoop = Task.Run(() => AcceptLoopAsync(_cts.Token));
        }

        public static DelayedTlsHealthServer Start(TimeSpan healthDelay)
        {
            using var rsa = RSA.Create(2048);
            var req = new CertificateRequest("CN=127.0.0.1", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            var san = new SubjectAlternativeNameBuilder();
            san.AddIpAddress(IPAddress.Loopback);
            req.CertificateExtensions.Add(san.Build());
            using var ephemeral = req.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(2));
            var cert = X509CertificateLoader.LoadPkcs12(ephemeral.Export(X509ContentType.Pfx), null);

            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            return new DelayedTlsHealthServer(listener, cert, healthDelay);
        }

        private async Task AcceptLoopAsync(CancellationToken ct)
        {
            while (!ct.IsCancellationRequested)
            {
                TcpClient client;
                try { client = await _listener.AcceptTcpClientAsync(ct); }
                catch { break; }
                _ = Task.Run(() => HandleClientAsync(client, ct), ct);
            }
        }

        private async Task HandleClientAsync(TcpClient client, CancellationToken ct)
        {
            using (client)
            {
                try
                {
                    await using var ssl = new SslStream(client.GetStream(), leaveInnerStreamOpen: false);
                    await ssl.AuthenticateAsServerAsync(_cert, clientCertificateRequired: false, checkCertificateRevocation: false);

                    while (!ct.IsCancellationRequested)
                    {
                        var requestLine = await ReadRequestAsync(ssl, ct);
                        if (requestLine is null) break;

                        if (requestLine.Contains(" /api/health ", StringComparison.OrdinalIgnoreCase))
                        {
                            await Task.Delay(_healthDelay, ct);
                        }

                        var body = Encoding.UTF8.GetBytes("{\"ok\":true}");
                        var header = Encoding.ASCII.GetBytes(
                            $"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {body.Length}\r\nConnection: keep-alive\r\n\r\n");
                        await ssl.WriteAsync(header, ct);
                        await ssl.WriteAsync(body, ct);
                        await ssl.FlushAsync(ct);
                    }
                }
                catch { }
            }
        }

        private static async Task<string?> ReadRequestAsync(Stream stream, CancellationToken ct)
        {
            var buf = new byte[4096];
            var total = 0;
            while (total < buf.Length)
            {
                var n = await stream.ReadAsync(buf.AsMemory(total, buf.Length - total), ct);
                if (n == 0) return total == 0 ? null : Encoding.ASCII.GetString(buf, 0, total);
                total += n;
                var text = Encoding.ASCII.GetString(buf, 0, total);
                if (text.Contains("\r\n\r\n", StringComparison.Ordinal))
                {
                    var lineEnd = text.IndexOf("\r\n", StringComparison.Ordinal);
                    return lineEnd > 0 ? text[..lineEnd] : text;
                }
            }
            return Encoding.ASCII.GetString(buf, 0, total);
        }

        public async ValueTask DisposeAsync()
        {
            _cts.Cancel();
            try { _listener.Stop(); } catch { }
            try { await _acceptLoop; } catch { }
            _cert.Dispose();
            _cts.Dispose();
        }
    }
}
