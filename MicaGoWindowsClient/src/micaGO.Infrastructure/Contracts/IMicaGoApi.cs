using MicaGo.Core.Models;

namespace MicaGo.Infrastructure.Contracts;

public interface IMicaGoApi : IDisposable
{
    string BaseUrl { get; }
    Task<ReadState> GetReadStateAsync(CancellationToken cancellationToken = default);
    Task<ReadState> PatchReadStateAsync(ReadStateMutation mutation, CancellationToken cancellationToken = default);
    Task<MessagePreferences> GetMessagePreferencesAsync(CancellationToken cancellationToken = default);
    Task<MessagePreferences> PatchMessagePreferencesAsync(MessagePreferenceMutation mutation, CancellationToken cancellationToken = default);
    Task<ChatPreferences> GetChatPreferencesAsync(CancellationToken cancellationToken = default);
    Task<ChatPreferences> PatchChatPreferencesAsync(ChatPreferenceMutation mutation, CancellationToken cancellationToken = default);
    Task SetChatsMutedAsync(IReadOnlyList<string> chatGuids, bool muted, CancellationToken cancellationToken = default);
    Task<HashSet<string>> GetMutedChatGuidsAsync(CancellationToken cancellationToken = default);
    Task<IReadOnlyList<ChatSummary>> GetChatsAsync(CancellationToken cancellationToken = default);
    Task<MessageHistoryPage> GetMessageHistoryAsync(IReadOnlyList<string> chatIds, int limit = 50, string? before = null, CancellationToken cancellationToken = default, string? around = null);
    Task<MessageHistoryPage> GetChatMediaAsync(IReadOnlyList<string> chatIds, string kind, int limit = 50, string? before = null, CancellationToken cancellationToken = default) =>
        Task.FromResult(new MessageHistoryPage([], null, false));
    Task<MessageHistoryPage> SearchMessagesAsync(string query, IReadOnlyList<string>? chatIds = null, int limit = 50, string? before = null, CancellationToken cancellationToken = default) =>
        Task.FromResult(new MessageHistoryPage([], null, false));
    Task<MessageDelta> GetMessagesDeltaAsync(long? since, int limit = 200, CancellationToken cancellationToken = default);
    Task<Message> SendTextAsync(string chatId, string text, string? tempId = null, CancellationToken cancellationToken = default);
    Task<AttachmentUploadResult> SendAttachmentAsync(string chatId, string tempId, string filePath, bool isAudioMessage = false, IProgress<double>? progress = null, CancellationToken cancellationToken = default);
    Task CopyAttachmentAsync(string attachmentId, Stream destination, bool preview = false, bool playable = false, CancellationToken cancellationToken = default);
    Task CopyAttachmentThumbnailAsync(string attachmentId, Stream destination, CancellationToken cancellationToken = default) =>
        CopyAttachmentAsync(attachmentId, destination, preview: true, playable: false, cancellationToken: cancellationToken);
    Task<MessageActionCapabilities> GetMessageActionCapabilitiesAsync(CancellationToken cancellationToken = default);
    Task EditMessageAsync(string chatId, string messageId, string text, int partIndex = 0, CancellationToken cancellationToken = default);
    Task RetractMessageAsync(string chatId, string messageId, int partIndex = 0, CancellationToken cancellationToken = default);
    Task DeleteMessageAsync(string chatId, string messageId, CancellationToken cancellationToken = default);
    Task<bool> GetTestContactEnabledAsync(CancellationToken cancellationToken = default);
    Task SetTestContactEnabledAsync(bool enabled, CancellationToken cancellationToken = default);
    Task<ServerSyncSettings> GetSyncSettingsAsync(CancellationToken cancellationToken = default);
    Task<ServerSyncSettings> SetSyncSettingsAsync(ServerSyncSettings settings, CancellationToken cancellationToken = default);
    Task<string> RegisterDeviceAsync(DeviceRegistration registration, CancellationToken cancellationToken = default);
    Task HeartbeatDeviceAsync(string deviceId, CancellationToken cancellationToken = default);
    Task<ServerContactsSnapshot> GetContactsAsync(long? since = null, CancellationToken cancellationToken = default) =>
        Task.FromResult(new ServerContactsSnapshot(false, 0, false, []));
    Task<byte[]?> GetContactAvatarAsync(string hash, CancellationToken cancellationToken = default) =>
        Task.FromResult<byte[]?>(null);
    IAsyncEnumerable<RealtimeEvent> ListenRealtimeAsync(CancellationToken cancellationToken = default);
}
