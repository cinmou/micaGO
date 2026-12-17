using System.Globalization;
using MicaGo.Infrastructure.Connection;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Net;
using System.Net.WebSockets;
using System.Runtime.CompilerServices;
using System.Text;
using System.Text.Json;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contracts;

namespace MicaGo.Infrastructure.Api;

public sealed class MicaGoApi : IMicaGoApi
{
    public Task SetChatsMutedAsync(IReadOnlyList<string> chatGuids, bool muted, CancellationToken cancellationToken = default) =>
        SendActionAsync(HttpMethod.Put, "api/chats/mute", new { chatGuids, muted }, cancellationToken);

    public async Task<HashSet<string>> GetMutedChatGuidsAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/sync/rules", cancellationToken);
        return document.RootElement.GetProperty("rules").EnumerateArray()
            .Where(rule => rule.GetProperty("targetKind").GetString() == "chat" && rule.GetProperty("pushMode").GetString() == "muted")
            .Select(rule => rule.GetProperty("targetValue").GetString()!)
            .ToHashSet(StringComparer.OrdinalIgnoreCase);
    }

    private readonly string _token;
    private readonly CredentialSession _credential = new();
    public event EventHandler? CredentialRejected { add => _credential.Rejected += value; remove => _credential.Rejected -= value; }
    private string? _fingerprint;
    private readonly object _routeGate = new();
    private readonly List<HttpClient> _retiredClients = [];
    private readonly List<CancellationTokenSource> _retiredRouteTokens = [];
    private HttpClient _http;
    private Uri _webSocketUri;
    private CancellationTokenSource _routeChanged = new();

    private HttpClient Client
    {
        get { lock (_routeGate) return _http; }
    }

    public MicaGoApi(string baseUrl, string webSocketUrl, string token, string? tlsFingerprint = null)
    {
        BaseUrl = baseUrl.TrimEnd('/');
        _token = token;
        _fingerprint = tlsFingerprint;
        _webSocketUri = new Uri(webSocketUrl);
        _http = CreateClient(BaseUrl, token, tlsFingerprint);
    }

    public string BaseUrl { get; private set; }
    public Task<JsonDocument> GetServerUrlsAsync(CancellationToken ct = default) => GetJsonAsync("api/server/urls", ct);

    private static readonly TimeSpan StandardRequestTimeout = TimeSpan.FromSeconds(30);
    private static readonly TimeSpan PreviewDownloadTimeout = TimeSpan.FromSeconds(45);
    private static readonly TimeSpan AttachmentDownloadTimeout = TimeSpan.FromMinutes(5);
    private static readonly TimeSpan AttachmentUploadTimeout = TimeSpan.FromMinutes(10);
    private static readonly TimeSpan WebSocketHandshakeTimeout = TimeSpan.FromSeconds(15);

    private static CancellationTokenSource WithTimeout(CancellationToken cancellationToken, TimeSpan timeout)
    {
        var cts = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);
        cts.CancelAfter(timeout);
        return cts;
    }

    private HttpClient CreateClient(string baseUrl, string token, string? fingerprint)
    {
        var http = SecureTransport.CreateClient(baseUrl, fingerprint, new CredentialSessionHandler(_credential));
        // Per-operation CancellationTokenSources govern timeouts so large
        // attachment uploads and server-side video transcodes are not aborted at 30s.
        http.Timeout = Timeout.InfiniteTimeSpan;
        http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", token);
        http.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
        return http;
    }

    /// <summary>
    /// W-UI9: point this instance at another route. Every consumer keeps its
    /// IMicaGoApi reference; requests already in flight finish on the old client
    /// (retired, disposed with the API) and the live realtime socket is cancelled
    /// so the reconnect loop reopens it on the new route.
    /// </summary>
    public void Rebase(string baseUrl, string webSocketUrl, string? tlsFingerprint = null)
    {
        var normalized = baseUrl.TrimEnd('/');
        var nextWsUri = new Uri(webSocketUrl);
        CancellationTokenSource previous;
        lock (_routeGate)
        {
            if (string.Equals(normalized, BaseUrl, StringComparison.OrdinalIgnoreCase)
                && _webSocketUri == nextWsUri
                && string.Equals(_fingerprint, tlsFingerprint, StringComparison.OrdinalIgnoreCase)) return;
            _retiredClients.Add(_http);
            _http = CreateClient(normalized, _token, tlsFingerprint);
            _fingerprint = tlsFingerprint;
            BaseUrl = normalized;
            _webSocketUri = nextWsUri;
            previous = _routeChanged;
            _retiredRouteTokens.Add(previous);
            _routeChanged = new CancellationTokenSource();
        }
        previous.Cancel();
    }

    public async Task<ChatPreferences> GetChatPreferencesAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/chat-preferences", cancellationToken);
        return document.RootElement.Deserialize<ChatPreferences>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid chat preferences.");
    }

    public async Task<ChatPreferences> PatchChatPreferencesAsync(ChatPreferenceMutation mutation, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PatchAsJsonAsync("api/chat-preferences", mutation, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        return document.RootElement.Deserialize<ChatPreferences>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid chat preferences.");
    }

    public async Task<ReadState> GetReadStateAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/read-state", cancellationToken);
        return document.RootElement.Deserialize<ReadState>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid read state.");
    }

    public async Task<ReadState> PatchReadStateAsync(ReadStateMutation mutation, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PatchAsJsonAsync("api/read-state", mutation, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        return document.RootElement.Deserialize<ReadState>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid read state.");
    }

    public async Task<MessagePreferences> GetMessagePreferencesAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/message-preferences", cancellationToken);
        return document.RootElement.Deserialize<MessagePreferences>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid message preferences.");
    }

    public async Task<MessagePreferences> PatchMessagePreferencesAsync(MessagePreferenceMutation mutation, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PatchAsJsonAsync("api/message-preferences", mutation, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        return document.RootElement.Deserialize<MessagePreferences>(new JsonSerializerOptions(JsonSerializerDefaults.Web))
            ?? throw new MicaGoApiException("Invalid message preferences.");
    }

    public async Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken cancellationToken = default)
    {
        const int pageSize = 500;
        const int maxPages = 20;
        var all = new List<ChatSummary>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var offset = 0;

        for (var page = 0; page < maxPages; page++)
        {
            var url = offset > 0
                ? $"api/chats?limit={pageSize}&offset={offset}"
                : $"api/chats?limit={pageSize}";
            using var document = await GetJsonAsync(url, cancellationToken);
            if (!document.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array)
            {
                throw new MicaGoApiException("The server returned an invalid chat list.");
            }

            var batchCount = 0;
            foreach (var item in data.EnumerateArray().WhereObject())
            {
                batchCount++;
                var chat = MapChat(item);
                if (chat.Id.Length > 0 && seen.Add(chat.Id))
                {
                    all.Add(chat);
                }
            }

            if (batchCount < pageSize)
            {
                break;
            }
            offset += batchCount;
        }

        return all
            .OrderByDescending(chat => chat.IsPinned)
            .ThenByDescending(chat => chat.UpdatedAt)
            .ToArray();
    }

    public async Task<MessageHistoryPage> GetMessageHistoryAsync(IReadOnlyList<string> chatIds, int limit = 50, string? before = null, CancellationToken cancellationToken = default, string? around = null)
    {
        if (chatIds.Count == 0) return new MessageHistoryPage([], null, false);
        var routes = string.Join('&', chatIds.Distinct(StringComparer.OrdinalIgnoreCase).Select(id => $"chatGuid={Uri.EscapeDataString(id)}"));
        var cursor = string.IsNullOrWhiteSpace(before) ? string.Empty : $"&before={Uri.EscapeDataString(before)}";
        var aroundParam = string.IsNullOrWhiteSpace(around) ? string.Empty : $"&around={Uri.EscapeDataString(around)}";
        return await FetchHistoryPageAsync($"api/messages/history?{routes}&limit={limit}{cursor}{aroundParam}", cancellationToken);
    }

    public async Task<MessageHistoryPage> GetChatMediaAsync(IReadOnlyList<string> chatIds, string kind, int limit = 50, string? before = null, CancellationToken cancellationToken = default)
    {
        if (chatIds.Count == 0) return new MessageHistoryPage([], null, false);
        var routes = string.Join('&', chatIds.Distinct(StringComparer.OrdinalIgnoreCase).Select(id => $"chatGuid={Uri.EscapeDataString(id)}"));
        var cursor = string.IsNullOrWhiteSpace(before) ? string.Empty : $"&before={Uri.EscapeDataString(before)}";
        return await FetchHistoryPageAsync($"api/chats/media?{routes}&kind={Uri.EscapeDataString(kind)}&limit={limit}{cursor}", cancellationToken);
    }

    public async Task<MessageHistoryPage> SearchMessagesAsync(string query, IReadOnlyList<string>? chatIds = null, int limit = 50, string? before = null, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(query)) return new MessageHistoryPage([], null, false);
        var q = $"q={Uri.EscapeDataString(query.Trim())}&limit={limit}";
        if (chatIds is { Count: > 0 })
            q += "&" + string.Join('&', chatIds.Distinct(StringComparer.OrdinalIgnoreCase).Select(id => $"chatGuid={Uri.EscapeDataString(id)}"));
        if (!string.IsNullOrWhiteSpace(before))
            q += $"&before={Uri.EscapeDataString(before)}";
        return await FetchHistoryPageAsync($"api/messages/search?{q}", cancellationToken);
    }

    private async Task<MessageHistoryPage> FetchHistoryPageAsync(string relativeUrl, CancellationToken cancellationToken)
    {
        using var document = await GetJsonAsync(relativeUrl, cancellationToken);
        if (!document.RootElement.TryGetProperty("data", out var data) || data.ValueKind != JsonValueKind.Array)
        {
            throw new MicaGoApiException("The server returned an invalid message history page.");
        }
        var messages = data.EnumerateArray().WhereObject()
            .Select(element => MapMessage(element, GetString(element, "chatGuid") ?? string.Empty))
            .Where(message => message.Id.Length > 0 && message.ChatId.Length > 0)
            .Reverse().ToArray();
        return new MessageHistoryPage(messages, GetString(document.RootElement, "nextCursor"), GetBoolean(document.RootElement, "hasMore") ?? false);
    }

    public async Task<MessageDelta> GetMessagesDeltaAsync(long? since, int limit = 200, CancellationToken cancellationToken = default)
    {
        var path = $"api/messages/delta?limit={limit}" + (since is null ? string.Empty : $"&since={since.Value}");
        using var document = await GetJsonAsync(path, cancellationToken);
        var root = document.RootElement;
        var messages = root.TryGetProperty("messages", out var rows) && rows.ValueKind == JsonValueKind.Array
            ? rows.EnumerateArray().WhereObject().Select(row => MapMessage(row, GetString(row, "chatGuid") ?? string.Empty)).ToArray()
            : [];
        var chats = GetStringArray(root, "chatGuids");
        return new MessageDelta(messages, chats, GetLong(root, "cursor") ?? since ?? -1, GetBoolean(root, "hasMore") ?? false);
    }

    public async Task<ServerContactsSnapshot> GetContactsAsync(long? since = null, CancellationToken cancellationToken = default)
    {
        var path = since is null ? "api/contacts" : $"api/contacts?since={since.Value}";
        using var document = await GetJsonAsync(path, cancellationToken);
        var root = document.RootElement;
        var syncEnabled = GetBoolean(root, "syncEnabled") ?? false;
        var revision = GetLong(root, "revision") ?? 0;
        var unchanged = GetBoolean(root, "unchanged") ?? false;
        var contacts = new List<ServerContactRecord>();
        if (root.TryGetProperty("contacts", out var rows) && rows.ValueKind == JsonValueKind.Array)
        {
            foreach (var row in rows.EnumerateArray().WhereObject())
            {
                var id = GetString(row, "id")?.Trim() ?? string.Empty;
                var name = GetString(row, "name")?.Trim() ?? string.Empty;
                var addresses = GetStringArray(row, "addresses");
                var avatarHash = GetString(row, "avatarHash")?.Trim();
                if (name.Length > 0 && addresses.Count > 0)
                    contacts.Add(new ServerContactRecord(id, name, addresses, string.IsNullOrEmpty(avatarHash) ? null : avatarHash));
            }
        }
        return new ServerContactsSnapshot(syncEnabled, revision, unchanged, contacts);
    }

    public async Task<byte[]?> GetContactAvatarAsync(string hash, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(hash)) return null;
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.GetAsync($"api/contacts/avatars/{Uri.EscapeDataString(hash.Trim())}", cts.Token);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        if (!response.IsSuccessStatusCode)
        {
            _credential.EnsureAllowed();
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new MicaGoApiException("The connection endpoint returned HTTP 401.", 401, code: "http_401");
            throw new MicaGoApiException($"The server returned HTTP {(int)response.StatusCode}.", (int)response.StatusCode);
        }
        var bytes = await response.Content.ReadAsByteArrayAsync(cts.Token);
        _credential.EnsureAllowed();
        return bytes.Length == 0 ? null : bytes;
    }

    public async Task<Message> SendTextAsync(string chatId, string text, string? tempId = null, CancellationToken cancellationToken = default)
    {
        var encoded = Uri.EscapeDataString(chatId);
        var payload = new { tempGuid = tempId ?? Guid.NewGuid().ToString("N"), message = text };
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PostAsJsonAsync($"api/chats/{encoded}/send", payload, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        // Flutter parity: 202 means AppleScript accepted the send but chat.db
        // confirmation is still pending. It is not a server Message and must
        // never replace the optimistic row (the payload has no isFromMe/guid).
        if (response.StatusCode == System.Net.HttpStatusCode.Accepted)
        {
            throw new MicaGoApiException(
                GetString(document.RootElement, "message") ?? "Message sent; confirmation is pending.",
                (int)response.StatusCode,
                code: GetString(document.RootElement, "code") ?? "send_confirmation_timeout");
        }
        return MapMessage(document.RootElement, chatId);
    }

    public async Task<AttachmentUploadResult> SendAttachmentAsync(string chatId, string tempId, string filePath, bool isAudioMessage = false, IProgress<double>? progress = null, CancellationToken cancellationToken = default)
    {
        await using var file = File.OpenRead(filePath);
        using var multipart = new MultipartFormDataContent();
        multipart.Add(new StringContent(tempId), "tempGuid");
        if (isAudioMessage)
        {
            multipart.Add(new StringContent("true"), "isAudioMessage");
        }
        var content = new ProgressStreamContent(file, progress);
        content.Headers.ContentType = new MediaTypeHeaderValue(MimeFor(filePath));
        multipart.Add(content, "file", Path.GetFileName(filePath));
        using var cts = WithTimeout(cancellationToken, AttachmentUploadTimeout);
        using var response = await Client.PostAsync($"api/chats/{Uri.EscapeDataString(chatId)}/send-attachment", multipart, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        return new AttachmentUploadResult(GetString(document.RootElement, "filename"));
    }

    public Task CopyAttachmentAsync(string attachmentId, Stream destination, bool preview = false, bool playable = false, CancellationToken cancellationToken = default)
    {
        var suffix = playable ? "/playable" : preview ? "/preview" : string.Empty;
        var timeout = preview ? PreviewDownloadTimeout : AttachmentDownloadTimeout;
        return CopyAttachmentCoreAsync($"api/attachments/{Uri.EscapeDataString(attachmentId)}{suffix}", destination, timeout, cancellationToken);
    }

    public Task CopyAttachmentThumbnailAsync(string attachmentId, Stream destination, CancellationToken cancellationToken = default) =>
        CopyAttachmentCoreAsync($"api/attachments/{Uri.EscapeDataString(attachmentId)}/preview?thumbnail=1", destination, PreviewDownloadTimeout, cancellationToken);

    private async Task CopyAttachmentCoreAsync(string relativeUrl, Stream destination, TimeSpan timeout, CancellationToken cancellationToken)
    {
        using var cts = WithTimeout(cancellationToken, timeout);
        using var response = await Client.GetAsync(relativeUrl, HttpCompletionOption.ResponseHeadersRead, cts.Token);
        if (!response.IsSuccessStatusCode)
        {
            _credential.EnsureAllowed();
            if (response.StatusCode == HttpStatusCode.Unauthorized)
                throw new MicaGoApiException("The connection endpoint returned HTTP 401.", 401, code: "http_401");
            throw new MicaGoApiException($"The server returned HTTP {(int)response.StatusCode}.", (int)response.StatusCode);
        }
        await response.Content.CopyToAsync(destination, cts.Token);
        _credential.EnsureAllowed();
    }

    public async Task<MessageActionCapabilities> GetMessageActionCapabilitiesAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/messages/actions/capabilities", cancellationToken);
        var root = document.RootElement;
        return new MessageActionCapabilities(GetBoolean(root, "edit") ?? false, GetBoolean(root, "retract") ?? false, GetBoolean(root, "delete") ?? false, GetString(root, "reason"));
    }

    public Task EditMessageAsync(string chatId, string messageId, string text, int partIndex = 0, CancellationToken cancellationToken = default) =>
        SendActionAsync(HttpMethod.Post, $"api/chats/{Uri.EscapeDataString(chatId)}/messages/{Uri.EscapeDataString(messageId)}/edit", new { text, partIndex }, cancellationToken);

    public Task RetractMessageAsync(string chatId, string messageId, int partIndex = 0, CancellationToken cancellationToken = default) =>
        SendActionAsync(HttpMethod.Post, $"api/chats/{Uri.EscapeDataString(chatId)}/messages/{Uri.EscapeDataString(messageId)}/retract", new { partIndex }, cancellationToken);

    public Task DeleteMessageAsync(string chatId, string messageId, CancellationToken cancellationToken = default) =>
        SendActionAsync(HttpMethod.Delete, $"api/chats/{Uri.EscapeDataString(chatId)}/messages/{Uri.EscapeDataString(messageId)}", null, cancellationToken);

    public async Task<bool> GetTestContactEnabledAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/test-contact", cancellationToken);
        return GetBoolean(document.RootElement, "enabled") ?? false;
    }

    public Task SetTestContactEnabledAsync(bool enabled, CancellationToken cancellationToken = default) =>
        SendActionAsync(HttpMethod.Put, "api/test-contact", new { enabled }, cancellationToken);

    public async Task<ServerSyncSettings> GetSyncSettingsAsync(CancellationToken cancellationToken = default)
    {
        using var document = await GetJsonAsync("api/sync/settings", cancellationToken);
        return MapSyncSettings(document.RootElement);
    }

    public async Task<ServerSyncSettings> SetSyncSettingsAsync(ServerSyncSettings settings, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PutAsJsonAsync("api/sync/settings", settings, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        var root = document.RootElement;
        return MapSyncSettings(root.TryGetProperty("settings", out var nested) ? nested : root);
    }

    public async Task<string> RegisterDeviceAsync(DeviceRegistration registration, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PostAsJsonAsync("api/devices/register", registration, cts.Token);
        using var document = await ReadJsonResponseAsync(response, cts.Token);
        var root = document.RootElement;
        var data = root.TryGetProperty("data", out var nested) && nested.ValueKind == JsonValueKind.Object ? nested : root;
        return GetString(data, "id") ?? registration.Id;
    }

    public async Task HeartbeatDeviceAsync(string deviceId, CancellationToken cancellationToken = default)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.PostAsync($"api/devices/{Uri.EscapeDataString(deviceId)}/heartbeat", null, cts.Token);
        using var _ = await ReadJsonResponseAsync(response, cts.Token);
    }

    public async IAsyncEnumerable<RealtimeEvent> ListenRealtimeAsync([EnumeratorCancellation] CancellationToken cancellationToken = default)
    {
        Uri uri;
        string? pin;
        CancellationTokenSource linked;
        lock (_routeGate)
        {
            uri = _webSocketUri;
            pin = _fingerprint;
            linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, _routeChanged.Token);
        }
        using var connectionLifetime = linked;
        using var socket = new ClientWebSocket();
        if (uri.Scheme != "wss") throw new ConnectionException("WebSocket requires WSS.");
        socket.Options.KeepAliveInterval = TimeSpan.FromSeconds(25);
        socket.Options.RemoteCertificateValidationCallback = (_, cert, _, errors) => SecureTransport.ValidateCertificate(cert, errors, pin);
        socket.Options.SetRequestHeader("Authorization", $"Bearer {_token}");
        _credential.EnsureAllowed();
        using (var handshakeCts = WithTimeout(linked.Token, WebSocketHandshakeTimeout))
        {
            await socket.ConnectAsync(uri, handshakeCts.Token);
        }
        _credential.EnsureAllowed();
        var buffer = new byte[64 * 1024];
        while (socket.State == WebSocketState.Open && !cancellationToken.IsCancellationRequested)
        {
            using var payload = new MemoryStream();
            WebSocketReceiveResult result;
            do
            {
                result = await socket.ReceiveAsync(buffer, linked.Token);
                if (result.MessageType == WebSocketMessageType.Close) yield break;
                payload.Write(buffer, 0, result.Count);
            } while (!result.EndOfMessage);
            if (result.MessageType != WebSocketMessageType.Text) continue;
            RealtimeEvent? realtimeEvent = null;
            try
            {
                using var json = JsonDocument.Parse(payload.ToArray());
                var root = json.RootElement;
                var data = root.TryGetProperty("data", out var nested) && nested.ValueKind == JsonValueKind.Object ? nested : root;
                var type = GetString(root, "type") ?? "message:updated";
                var chatGuid = GetString(data, "chatGuid");
                var messageGuid = GetString(data, "guid") ?? GetString(data, "messageGuid");
                // message:* frames carry the full message JSON — parse it so read
                // receipts / edits / unsends apply even when the rowid-based
                // delta cursor never re-surfaces the row.
                Message? parsed = null;
                if (type.Equals("send:match", StringComparison.OrdinalIgnoreCase)
                    && data.TryGetProperty("message", out var matched)
                    && matched.ValueKind == JsonValueKind.Object)
                {
                    chatGuid = GetString(matched, "chatGuid") ?? chatGuid;
                    messageGuid = GetString(matched, "guid") ?? messageGuid;
                    if (chatGuid is not null && messageGuid is not null)
                    {
                        parsed = MapMessage(matched, chatGuid) with { PresentationId = GetString(data, "tempGuid") };
                    }
                }
                else if (type.StartsWith("message:", StringComparison.OrdinalIgnoreCase)
                    && messageGuid is not null
                    && chatGuid is not null
                    && data.TryGetProperty("text", out _))
                {
                    parsed = MapMessage(data, chatGuid);
                }
                realtimeEvent = new RealtimeEvent(type, chatGuid, messageGuid, parsed);
            }
            catch (JsonException)
            {
                // Ignore malformed realtime hints; delta remains authoritative.
            }
            if (realtimeEvent is not null) yield return realtimeEvent;
        }
    }

    private async Task SendActionAsync(HttpMethod method, string path, object? payload, CancellationToken cancellationToken)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var request = new HttpRequestMessage(method, path);
        if (payload is not null) request.Content = JsonContent.Create(payload);
        using var response = await Client.SendAsync(request, cts.Token);
        using var _ = await ReadJsonResponseAsync(response, cts.Token);
    }

    private async Task<JsonDocument> GetJsonAsync(string path, CancellationToken cancellationToken)
    {
        using var cts = WithTimeout(cancellationToken, StandardRequestTimeout);
        using var response = await Client.GetAsync(path, HttpCompletionOption.ResponseHeadersRead, cts.Token);
        return await ReadJsonResponseAsync(response, cts.Token);
    }

    private async Task<JsonDocument> ReadJsonResponseAsync(HttpResponseMessage response, CancellationToken cancellationToken)
    {
        if (!response.IsSuccessStatusCode)
        {
            _credential.EnsureAllowed();
            if (response.StatusCode == System.Net.HttpStatusCode.Unauthorized)
                throw new MicaGoApiException("The connection endpoint returned HTTP 401.", 401, code: "http_401");
            throw new MicaGoApiException($"The server returned HTTP {(int)response.StatusCode}.", (int)response.StatusCode);
        }
        try
        {
            await using var stream = await response.Content.ReadAsStreamAsync(cancellationToken);
            var document = await JsonDocument.ParseAsync(stream, cancellationToken: cancellationToken);
            try { _credential.EnsureAllowed(); return document; }
            catch { document.Dispose(); throw; }
        }
        catch (JsonException exception)
        {
            throw new MicaGoApiException("The server returned invalid JSON.", (int)response.StatusCode, exception);
        }
    }

    private static ChatSummary MapChat(JsonElement json)
    {
        var id = GetString(json, "guid") ?? string.Empty;
        var displayName = GetString(json, "displayName");
        var identifier = GetString(json, "chatIdentifier");
        var participants = GetStringArray(json, "participants");
        // Same heuristic as the Flutter client (chat_summary.dart): trust the
        // server's isGroup; else `;+;` guid marker, an explicit display name,
        // or 2+ participants all mean "group".
        var isGroup = GetBoolean(json, "isGroup")
            ?? (id.Contains(";+;", StringComparison.Ordinal)
                || !string.IsNullOrWhiteSpace(displayName)
                || participants.Count > 1);
        var title = !string.IsNullOrWhiteSpace(displayName) ? displayName : isGroup && participants.Count > 0 ? BuildGroupTitle(participants) : identifier ?? id;
        var preview = GetString(json, "latestRenderablePreview") ?? GetString(json, "lastMessagePreview") ?? GetString(json, "lastMessage") ?? string.Empty;
        var timestamp = GetLong(json, "latestRenderableAt") ?? GetLong(json, "lastMessageAt") ?? GetLong(json, "lastMessageDate") ?? 0;
        var service = GetString(json, "effectiveService") ?? GetString(json, "serviceCategory") ?? GetString(json, "serviceName") ?? "unknown";
        return new ChatSummary(id, string.IsNullOrWhiteSpace(title) ? "Conversation" : title, MessageSemantics.PreviewText(preview), string.Empty, GetInt(json, "unreadCount") ?? 0, BuildInitials(title), GetBoolean(json, "isMuted") ?? false, FormatService(service), GetBoolean(json, "canSendText") ?? service.Equals("imessage", StringComparison.OrdinalIgnoreCase), GetBoolean(json, "isPinned") ?? false, isGroup, timestamp, participants, LatestFromMe: GetBoolean(json, "latestRenderableFromMe") ?? false, CanSendAttachments:GetBoolean(json,"canSendAttachments")??GetBoolean(json,"canSendText")??service.Equals("imessage",StringComparison.OrdinalIgnoreCase));
    }

    private static Message MapMessage(JsonElement json, string chatId)
    {
        var dateCreated = GetLong(json, "dateCreated") ?? 0;
        var isOutgoing = GetBoolean(json, "isFromMe") ?? false;
        var state = !isOutgoing ? MessageDeliveryState.Read : GetBoolean(json, "isRead") == true ? MessageDeliveryState.Read : GetBoolean(json, "isDelivered") == true ? MessageDeliveryState.Delivered : MessageDeliveryState.Sent;
        var semanticKind = GetString(json, "semanticKind");
        var isRetracted = GetBoolean(json, "isRetracted") == true
            || (GetLong(json, "dateRetracted") ?? 0) > 0
            || string.Equals(semanticKind, "retracted", StringComparison.OrdinalIgnoreCase);
        var attachments = isRetracted ? Array.Empty<Attachment>() : MapAttachments(json);
        var handle = json.TryGetProperty("handle", out var handleJson) && handleJson.ValueKind == JsonValueKind.Object ? GetString(handleJson, "id") : null;
        return new Message(GetString(json, "guid") ?? GetString(json, "tempGuid") ?? Guid.NewGuid().ToString("N"), GetString(json, "chatGuid") ?? chatId, GetString(json, "text") ?? string.Empty, FormatMessageTime(dateCreated), isOutgoing, state, isOutgoing ? null : handle, BuildAttachmentLabel(attachments), dateCreated, attachments, GetString(json, "associatedMessageGuid"), GetInt(json, "associatedMessageType") ?? 0, GetString(json, "threadOriginatorGuid"), GetString(json, "expressiveSendStyleId"), GetBoolean(json,"isEdited")==true||(GetLong(json, "dateEdited") ?? 0) > 0, Subject:GetString(json,"subject"), SemanticKind:semanticKind, RenderRecommendation:GetString(json,"renderRecommendation"), IsRetracted:isRetracted, ItemType:GetInt(json,"itemType")??0, GroupActionType:GetInt(json,"groupActionType")??0, GroupTitle:GetString(json,"groupTitle"), BalloonBundleId:GetString(json,"balloonBundleId"), SenderIdentity:handle, SourceRowId:GetLong(json,"sourceRowId")??0, AssociatedMessageEmoji:GetString(json,"associatedMessageEmoji"));
    }

    private static IReadOnlyList<Attachment> MapAttachments(JsonElement message)
    {
        if (!message.TryGetProperty("attachments", out var rows) || rows.ValueKind != JsonValueKind.Array) return [];
        return rows.EnumerateArray().WhereObject().Select(row => new Attachment(
            GetString(row, "guid") ?? string.Empty,
            GetString(row, "transferName") ?? GetString(row, "filename") ?? "Attachment",
            GetString(row, "mimeType") ?? string.Empty,
            GetLong(row, "totalBytes") ?? 0,
            GetString(row, "attachmentKind"),
            GetString(row, "previewUrl"),
            GetBoolean(row, "isSticker") ?? false,
            GetInt(row, "width") ?? 0,
            GetInt(row, "height") ?? 0,
            GetString(row,"originalMimeType"),
            GetString(row,"uti"),
            GetBoolean(row,"isVoiceMessage")??false,
            GetString(row,"displayKind"),
            GetBoolean(row,"needsPreviewConversion")??false)).Where(item => item.Id.Length > 0).ToArray();
    }

    private static ServerSyncSettings MapSyncSettings(JsonElement json) => new(
        GetString(json, "backfillMode") ?? "hybrid",
        GetInt(json, "recentMessagesPerChat") ?? 200,
        GetBoolean(json, "includeIMessage") ?? true,
        GetBoolean(json, "includeSMS") ?? true,
        GetBoolean(json, "includeRCS") ?? true,
        GetBoolean(json, "includeUnknown") ?? false,
        GetBoolean(json, "includeDebugInNormal") ?? false,
        GetBoolean(json, "allowSmsSend") ?? false);

    private static string? BuildAttachmentLabel(IReadOnlyList<Attachment> attachments) => attachments.Count == 0 ? null : attachments.Count > 1 ? $"{attachments[0].FileName} + {attachments.Count - 1} more" : attachments[0].FileName;
    private static string BuildGroupTitle(IReadOnlyList<string> participants) => participants.Count == 0 ? "Group Chat" : string.Join(", ", participants.Take(4));
    private static string BuildInitials(string? title) { var words = (title ?? string.Empty).Split(' ', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries); return words.Length == 0 || char.IsDigit(words[0][0]) || words[0][0] == '+' ? "#" : words.Length == 1 ? words[0][..1].ToUpper(CultureInfo.CurrentCulture) : string.Concat(words[0][..1], words[1][..1]).ToUpper(CultureInfo.CurrentCulture); }
    private static string FormatService(string value) => value.Trim().ToLowerInvariant() switch { "imessage" => "iMessage", "sms" => "SMS", "rcs" => "RCS", _ => "Unknown" };
    private static string FormatMessageTime(long milliseconds) => milliseconds <= 0 ? DateTime.Now.ToString("HH:mm", CultureInfo.CurrentCulture) : DateTimeOffset.FromUnixTimeMilliseconds(milliseconds).ToLocalTime().ToString("HH:mm", CultureInfo.CurrentCulture);
    private static string MimeFor(string path) => Path.GetExtension(path).ToLowerInvariant() switch
    {
        ".jpg" or ".jpeg" => "image/jpeg",
        ".png" => "image/png",
        ".gif" => "image/gif",
        ".webp" => "image/webp",
        ".heic" or ".heif" or ".heics" => "image/heic",
        ".bmp" => "image/bmp",
        ".svg" => "image/svg+xml",
        ".tif" or ".tiff" => "image/tiff",
        ".mp4" or ".m4v" => "video/mp4",
        ".mov" => "video/quicktime",
        ".3gp" => "video/3gpp",
        ".mkv" => "video/x-matroska",
        ".webm" => "video/webm",
        ".avi" => "video/x-msvideo",
        ".m4a" => "audio/mp4",
        ".caf" => "audio/x-caf",
        ".mp3" => "audio/mpeg",
        ".wav" => "audio/wav",
        ".aac" => "audio/aac",
        ".aiff" => "audio/aiff",
        ".ogg" => "audio/ogg",
        ".opus" => "audio/opus",
        ".flac" => "audio/flac",
        ".pdf" => "application/pdf",
        ".txt" => "text/plain",
        ".vcf" => "text/vcard",
        ".zip" => "application/zip",
        _ => "application/octet-stream",
    };
    private static string? GetString(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.ValueKind == JsonValueKind.String ? value.GetString() : null;
    private static int? GetInt(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.TryGetInt32(out var result) ? result : null;
    private static long? GetLong(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.TryGetInt64(out var result) ? result : null;
    private static bool? GetBoolean(JsonElement element, string name) => element.TryGetProperty(name, out var value) && value.ValueKind is JsonValueKind.True or JsonValueKind.False ? value.GetBoolean() : null;
    private static IReadOnlyList<string> GetStringArray(JsonElement element, string name) => element.TryGetProperty(name, out var values) && values.ValueKind == JsonValueKind.Array ? values.EnumerateArray().Where(value => value.ValueKind == JsonValueKind.String).Select(value => value.GetString()!).ToArray() : [];

    public void Dispose()
    {
        lock (_routeGate)
        {
            _http.Dispose();
            foreach (var client in _retiredClients) client.Dispose();
            _retiredClients.Clear();
            foreach (var cts in _retiredRouteTokens) cts.Dispose();
            _retiredRouteTokens.Clear();
            _routeChanged.Dispose();
        }
    }

    private sealed class ProgressStreamContent(Stream source, IProgress<double>? progress) : HttpContent
    {
        protected override bool TryComputeLength(out long length) { length = source.Length; return true; }
        protected override async Task SerializeToStreamAsync(Stream stream, TransportContext? context)
        {
            var buffer = new byte[81920]; long sent = 0; int read;
            while ((read = await source.ReadAsync(buffer)) > 0) { await stream.WriteAsync(buffer.AsMemory(0, read)); sent += read; progress?.Report(source.Length == 0 ? 1 : (double)sent / source.Length); }
        }
    }
}

file static class JsonElementEnumerableExtensions
{
    public static IEnumerable<JsonElement> WhereObject(this JsonElement.ArrayEnumerator values) => values.Where(value => value.ValueKind == JsonValueKind.Object);
}
