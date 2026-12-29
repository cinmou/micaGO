using System.Collections.ObjectModel;
using System.Text.Json;
using Microsoft.UI.Dispatching;
using MicaGo.App.Services;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;
using MicaGo.Infrastructure.Contracts;

namespace MicaGo.App.ViewModels;

public sealed class ShellViewModel : IAsyncDisposable
{
    private readonly DispatcherQueue _dispatcher;
    private readonly IMicaGoApi _api;
    private readonly AppServices _services;
    private RealtimeSyncService? _realtime;
    private List<ChatSummary> _allChats = [];
    private readonly Dictionary<string, ChatSummary> _routeChats = new(StringComparer.OrdinalIgnoreCase);
    private List<Message> _rawMessages = [];
    private readonly OutgoingSendService _outgoing;
    private CancellationTokenSource? _selectionCts;
    private IReadOnlySet<string> _hiddenMessageKeys = new HashSet<string>();
    private IReadOnlySet<string> _hiddenChatGuids = new HashSet<string>();
    private HashSet<string> _selectedRouteIds = new(StringComparer.OrdinalIgnoreCase);
    private readonly HashSet<string> _seenRealtimeMessageIds = new(StringComparer.OrdinalIgnoreCase);
    private readonly Queue<string> _seenRealtimeMessageOrder = new();
    private string? _historyCursor;
    private string _activeFilter=string.Empty;
    private const int MessagePageSize = 50;
    public const int DefaultAutoHistoryLimit = 200;
    private const int MaxSavedScrollPositions = 100;
    private Dictionary<string, SavedScrollPosition>? _scrollPositions;

    public ShellViewModel(DispatcherQueue dispatcher, IMicaGoApi api, AppServices services)
    {
        _dispatcher = dispatcher; _api = api; _services = services;
        _outgoing=new(api,services.Cache,services.Media);
        _outgoing.Changed+=(_,update)=>Dispatch(()=>{
            var message=update.Message;
            if(_selectedRouteIds.Contains(message.ChatId)) {
                var raw=_rawMessages.ToList();var index=raw.FindIndex(row=>row.ChatId==message.ChatId&&row.PresentationKey==message.PresentationKey);
                if(index>=0&&raw[index] is{} old&&old.IsPending&&message.IsPending&&old.DeliveryState==message.DeliveryState&&old.Text==message.Text&&old.ErrorText==message.ErrorText&&old.Media.SequenceEqual(message.Media)) {
                    _rawMessages[index]=message;
                    var row=Messages.FirstOrDefault(item=>item.PresentationKey==message.PresentationKey);
                    if(row is not null)row.Update(row.Value with{UploadProgress=message.UploadProgress});
                    return;
                }
                if(index>=0&&(!message.IsPending||raw[index].IsPending))raw[index]=message.IsPending?message:MessageSemantics.ReconcilePresentation(raw[index],message);
                else if(update.IsNew)raw.Add(message);
                ApplyMessages(raw,update.IsNew?new Dictionary<string,MessageEntranceKind>{{message.TimelineKey,MessageEntranceKind.LocalSend}}:null);
            }
            UpdateChatsForMessages([message],false);RealtimeChanged?.Invoke(this,EventArgs.Empty);
        });
        _outgoing.Removed+=(_,id)=>Dispatch(()=>ApplyMessages(_rawMessages.Where(row=>row.PresentationKey!=id)));
    }

    public ChatListCollection Chats { get; } = [];
    public ObservableCollection<MessageRow> Messages { get; } = [];
    public ChatSummary? SelectedChat { get; private set; }
    public bool IsConversationViewed { get; private set; }
    public RealtimeSyncStatus SyncStatus { get; private set; } = RealtimeSyncStatus.Idle;
    public string? SyncStatusNoteKey { get; private set; }
    public bool IsLoadingOlder { get; private set; }
    public bool HasMoreMessages { get; private set; }
    public bool IsViewingHistoricalWindow { get; private set; }
    public int AutoHistoryLimit { get; private set; } = DefaultAutoHistoryLimit;
    public bool ReachedAutoHistoryLimit => _rawMessages.Count(row => !row.IsSeparator) >= AutoHistoryLimit;
    public bool ShowLoadMoreButton => HasMoreMessages && !IsLoadingOlder && ReachedAutoHistoryLimit;
    internal ChatSummary? ChatForMessage(string route) => _allChats.FirstOrDefault(chat => MatchesRoute(chat, route));
    public int HiddenChatCount => HiddenChats.Count;
    public int HiddenMessageCount => _hiddenMessageKeys.Count;
    public IReadOnlyList<ChatSummary> HiddenChats => _allChats.Where(IsChatHidden).Concat(
        _hiddenChatGuids.Where(guid=>!_allChats.Any(chat=>IsChatHidden(chat)&&MatchesRoute(chat,guid)))
            .Select(guid=>new ChatSummary(guid,guid,"","",0,"#",RouteIds:[guid]))
    ).OrderByDescending(chat=>chat.UpdatedAt).ToArray();
    public MessageActionCapabilities ActionCapabilities { get; private set; }=new(false,false,false);

    public event EventHandler? StateChanged;
    public event EventHandler? RealtimeChanged;
    public event EventHandler? DiagnosticsChanged;
    public event EventHandler<bool>? TaskbarUnreadChanged;
    private bool _lastTaskbarUnread;

    public bool HasTaskbarUnread =>
        ChatUnreadSemantics.ShouldShowTaskbarBadge(_allChats.Where(chat => !IsChatHidden(chat)));

    private void NotifyTaskbarUnreadChanged()
    {
        var current = HasTaskbarUnread;
        if (current == _lastTaskbarUnread) return;
        _lastTaskbarUnread = current;
        TaskbarUnreadChanged?.Invoke(this, current);
    }

    public RealtimeDiagnosticsSnapshot? GetRealtimeDiagnostics() => _realtime?.GetDiagnostics();
    public void ClearRealtimeLog() => _realtime?.ClearLog();
    public void RequestReconnect() => _realtime?.RequestReconnect();
    public async Task SyncNowAsync(CancellationToken cancellationToken = default)
    {
        if (_realtime is not null) await _realtime.CatchUpAsync(cancellationToken);
        await ReloadChatsAsync(cancellationToken);
    }

    public static string ConversationPreferenceKey(ChatSummary chat) =>
        string.IsNullOrWhiteSpace(chat.ContactId) ? chat.Id : "contact:" + chat.ContactId.ToUpperInvariant();

    private void OnChatPreferencesChanged(object? sender, EventArgs args) => DispatchAsync(async () =>
    {
        if (_hiddenChatGuids.SetEquals(_services.ChatPreferences.Hidden)) return;
        _hiddenChatGuids = _services.ChatPreferences.Hidden;
        if (SelectedChat is { } selected && IsChatHidden(selected))
        {
            _selectionCts?.Cancel();
            SelectedChat = null;
            _selectedRouteIds.Clear();
            _rawMessages = [];
            SyncMessages([]);
        }
        ApplyVisibleChats(false);
        StateChanged?.Invoke(this, EventArgs.Empty);
        try { await RefreshContactsAsync(); }
        catch { SyncStatusNoteKey = "prefsSyncFailed"; StateChanged?.Invoke(this, EventArgs.Empty); }
    });

    private void OnMessagePreferencesChanged(object? sender, EventArgs args) => Dispatch(() => {
        if(_hiddenMessageKeys.SetEquals(_services.MessagePreferences.Hidden))return;
        _hiddenMessageKeys = _services.MessagePreferences.Hidden;
        ApplyMessages(_rawMessages);
        RealtimeChanged?.Invoke(this, EventArgs.Empty);
    });

    private void OnReadStateChanged(object? sender, EventArgs args) => Dispatch(() => {
        foreach(var (route,at) in _services.ReadState.Positions) {
            var marked=_services.ReadState.UnreadMarks.GetValueOrDefault(route);
            if(_routeChats.TryGetValue(route,out var row) && (marked||row.UpdatedAt<=at))
                _routeChats[route]=row with {HasUnread=marked,UnreadCount=0};
            if(row is not null)_ = _services.Notifications.DismissChatThroughAsync(route, at);
        }
        foreach(var row in _allChats) {
            var routes=row.RouteIds is {Count:>0}?row.RouteIds:[row.Id];
            var members=routes.Select(route=>_routeChats.GetValueOrDefault(route)).Where(item=>item is not null).ToArray();
            if(members.Length>0)row.UpdateFrom(row with {HasUnread=members.Any(item=>item!.HasUnread),UnreadCount=members.Sum(item=>item!.UnreadCount)});
        }
        NotifyTaskbarUnreadChanged();
        RealtimeChanged?.Invoke(this,EventArgs.Empty);
    });

    public async Task InitializeAsync(CancellationToken cancellationToken = default)
    {
        await _services.Cache.InitializeAsync(cancellationToken);
        await _outgoing.PruneFilesAsync(cancellationToken);
        _hiddenMessageKeys = await _services.Cache.GetHiddenMessageKeysAsync(cancellationToken);
        _services.ChatPreferences.Changed += OnChatPreferencesChanged;
        _services.MessagePreferences.Changed += OnMessagePreferencesChanged;
        _services.ReadState.Changed += OnReadStateChanged;
        _services.Appearance.DisplayOptionsChanged += OnDisplayOptionsChanged;
        await _services.ReadState.SyncAsync(cancellationToken);
        await _services.MessagePreferences.SyncAsync(cancellationToken);
        _hiddenMessageKeys = _services.MessagePreferences.Hidden;
        await _services.ChatPreferences.SyncAsync(cancellationToken);
        _hiddenChatGuids = _services.ChatPreferences.Hidden;
        await _services.ServerContacts.InitializeStatusAsync(cancellationToken);
        try { await _services.ServerContacts.SyncAsync(cancellationToken: cancellationToken); } catch { }
        var cached = await _services.Cache.GetChatsAsync(cancellationToken);
        ApplyChatSnapshot(await ApplyContactNamesAsync(cached, cancellationToken));
        try
        {
            var remote = await _api.GetChatsAsync(cancellationToken);
            await _services.Cache.UpsertChatsAsync(remote, cancellationToken);
            await PruneRemovedTestChatsAsync(remote, cancellationToken);
            ApplyChatSnapshot(await ApplyContactNamesAsync(remote, cancellationToken));
        }
        catch when (cached.Count > 0) { SyncStatusNoteKey = "statusOfflineCache"; }
        try{ActionCapabilities=await _api.GetMessageActionCapabilitiesAsync(cancellationToken);}catch{ActionCapabilities=new(false,false,false);}
        try
        {
            var syncSettings = await _api.GetSyncSettingsAsync(cancellationToken);
            if (syncSettings.RecentMessagesPerChat >= MessagePageSize)
            {
                AutoHistoryLimit = syncSettings.RecentMessagesPerChat;
            }
        }
        catch { }

        if (_services.Connection.TokenRejected) return;
        _realtime = new RealtimeSyncService(_api, _services.Cache, _services.ChatPreferences, _services.Connection.ReselectRouteAsync, _services.MessagePreferences, _services.ReadState, _services.Connection.RefreshEndpointsAsync, () => _services.Connection.TokenRejected);
        _realtime.ChatMuteChanged += (_, _) => DispatchAsync(async () =>
        {
            try { await RefreshContactsAsync(); }
            catch { SyncStatusNoteKey = "prefsSyncFailed"; StateChanged?.Invoke(this, EventArgs.Empty); }
        });
        _realtime.ContactsChanged += (_, _) => DispatchAsync(async () =>
        {
            try
            {
                await _services.ServerContacts.SyncAsync();
                await RefreshContactsAsync();
            }
            catch { }
        });
        _realtime.MessagesChanged += OnRealtimeMessagesChanged;
        _realtime.CapabilitiesChanged += (_, capabilities) => Dispatch(() => {
            ActionCapabilities=capabilities;
            RealtimeChanged?.Invoke(this,EventArgs.Empty);
        });
        _realtime.StatusChanged += (_, status) =>
        {
            _services.Connection.SetRealtimeLive(status == RealtimeSyncStatus.Live);
            Dispatch(() => { SyncStatus = status; SyncStatusNoteKey = null; StateChanged?.Invoke(this, EventArgs.Empty); });
        };
        _realtime.DiagnosticsChanged += (_, _) => Dispatch(() => DiagnosticsChanged?.Invoke(this, EventArgs.Empty));
        _realtime.Start();
    }

    private void OnDisplayOptionsChanged(object? sender, EventArgs e) => Dispatch(() =>
    {
        ApplyMessages(_rawMessages);
        StateChanged?.Invoke(this, EventArgs.Empty);
    });

    public void ApplyFilter(string query)
    {
        _activeFilter=query;
        ApplyVisibleChats(false);
    }

    public void RefreshChatTimestamps()
    {
        foreach(var chat in _allChats)chat.UpdateFrom(chat with{Time=ChatTimestamp(chat.UpdatedAt)});
    }

    public string FormatActivityTimestamp(long milliseconds) => ChatTimestamp(milliseconds);

    public IReadOnlyList<ChatSummary> GetContactRoutes(ChatSummary chat) => _routeChats.Values
        .Where(route => !route.IsGroup && !IsChatHidden(route) &&
            (chat.ContactId is not null ? string.Equals(route.ContactId,chat.ContactId,StringComparison.OrdinalIgnoreCase) : route.Id==chat.Id))
        .OrderByDescending(route=>route.UpdatedAt).ToArray();

    public async Task RefreshContactsAsync(CancellationToken cancellationToken=default)
    {
        ApplyChatSnapshot(await ApplyContactNamesAsync(await _services.Cache.GetChatsAsync(cancellationToken),cancellationToken));
        if(SelectedChat is not{} selected)return;
        var updated=_allChats.FirstOrDefault(chat=>chat.ListKey==selected.ListKey||MatchesRoute(chat,selected.Id));
        if(updated is null)return;
        if(!ContactConversationSemantics.SameRoutes(updated,_selectedRouteIds))
        {
            await SelectChatAsync(updated,cancellationToken);
            return;
        }
        SelectedChat=updated;
        ApplyMessages(await DecorateMessageSendersAsync(_rawMessages,updated.IsGroup,cancellationToken));
        StateChanged?.Invoke(this,EventArgs.Empty);
    }

    public async Task SetChatUnreadAsync(ChatSummary chat, bool unread, CancellationToken ct=default)
    {
        if (_services.Connection.TokenRejected) return;
        var positions=(chat.RouteIds is {Count:>0}?chat.RouteIds:[chat.Id]).ToDictionary(
            route=>route,route=>_routeChats.GetValueOrDefault(route)?.UpdatedAt??chat.UpdatedAt);
        await _services.ReadState.SetMarkedUnreadAsync(positions,unread,ct);
    }

    public async Task SetChatsUnreadAsync(IReadOnlyList<ChatSummary> chats, bool unread, CancellationToken ct = default)
    {
        if (_services.Connection.TokenRejected || chats.Count == 0) return;
        var positions = new Dictionary<string, long>(StringComparer.OrdinalIgnoreCase);
        foreach (var chat in chats)
        {
            foreach (var route in chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id])
                positions[route] = _routeChats.GetValueOrDefault(route)?.UpdatedAt ?? chat.UpdatedAt;
        }
        await _services.ReadState.SetMarkedUnreadAsync(positions, unread, ct);
    }

    public async Task SetChatsPinnedAsync(IReadOnlyList<ChatSummary> chats, bool pinned, CancellationToken ct = default)
    {
        if (chats.Count == 0) return;
        var value = pinned ? "1" : "0";
        var updates = new List<KeyValuePair<string, string>>();
        foreach (var chat in chats)
        {
            updates.Add(new KeyValuePair<string, string>(SettingKeys.ChatPinned(ConversationPreferenceKey(chat)), value));
            foreach (var route in chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id])
                updates.Add(new KeyValuePair<string, string>(SettingKeys.ChatPinned(route), value));
        }
        await _services.Cache.SetSettingsAsync(updates, ct);
        await RefreshContactsAsync(ct);
    }

    public async Task SetChatsMutedAsync(IReadOnlyList<ChatSummary> chats, bool muted, CancellationToken ct = default)
    {
        if (chats.Count == 0) return;
        var routes = chats
            .SelectMany(chat => chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id])
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToArray();
        await _api.SetChatsMutedAsync(routes, muted, ct);
        var updates = new List<KeyValuePair<string, string>>();
        foreach (var chat in chats)
            updates.Add(new KeyValuePair<string, string>(SettingKeys.ChatMuted(ConversationPreferenceKey(chat)), "0"));
        var routeValue = muted ? "1" : "0";
        foreach (var route in routes)
            updates.Add(new KeyValuePair<string, string>(SettingKeys.ChatMuted(route), routeValue));
        await _services.Cache.SetSettingsAsync(updates, ct);
        await RefreshContactsAsync(ct);
    }

    public async Task<IReadOnlyList<string>> HideChatsAsync(IReadOnlyList<ChatSummary> chats, CancellationToken cancellationToken = default)
    {
        if (chats.Count == 0) return [];
        var routes = chats
            .SelectMany(chat => chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id])
            .Distinct(StringComparer.OrdinalIgnoreCase)
            .ToArray();
        await _services.ChatPreferences.SetHiddenAsync(routes, true, cancellationToken);
        _hiddenChatGuids = _services.ChatPreferences.Hidden;
        if (SelectedChat is { } selected && (routes.Contains(selected.Id, StringComparer.OrdinalIgnoreCase)
            || selected.RouteIds?.Any(r => routes.Contains(r, StringComparer.OrdinalIgnoreCase)) == true))
        {
            SelectedChat = null; _selectedRouteIds.Clear(); _rawMessages = []; SyncMessages([]);
        }
        ApplyVisibleChats(false); StateChanged?.Invoke(this, EventArgs.Empty);
        return routes;
    }

    public async Task HideChatAsync(ChatSummary chat,CancellationToken cancellationToken=default) =>
        await HideChatsAsync([chat], cancellationToken);

    public async Task<int> RestoreHiddenChatsAsync(IEnumerable<string> chatIds,CancellationToken cancellationToken=default)
    {
        var requested=chatIds.ToHashSet(StringComparer.OrdinalIgnoreCase);
        var chats = HiddenChats.Where(chat => requested.Contains(chat.Id)).ToArray();
        if (chats.Length == 0) return 0;
        var routes = chats.SelectMany(chat => chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id])
            .Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        // As for messages, the preference Changed handler updates the visible list.
        await _services.ChatPreferences.SetHiddenAsync(routes, false, cancellationToken);
        return chats.Length;
    }

    public Task<IReadOnlyList<Message>> GetHiddenMessagesAsync(CancellationToken cancellationToken=default)=>_services.Cache.GetHiddenMessagesAsync(cancellationToken);
    public async Task<int> RestoreHiddenMessagesAsync(IEnumerable<string> messageIds,CancellationToken cancellationToken=default)
    {
        var ids=messageIds.Distinct().ToArray();
        await _services.MessagePreferences.SetHiddenAsync(ids,false,cancellationToken);
        // The preference Changed event owns the visibility refresh; repeating
        // it here can rebuild native rows while the restore page is reloading.
        return ids.Length;
    }

    public async Task SelectChatAsync(ChatSummary chat, CancellationToken cancellationToken = default, string? notificationRoute = null, long? notificationThrough = null)
    {
        if (_services.Connection.TokenRejected) return;
        _selectionCts?.Cancel(); _selectionCts?.Dispose(); _selectionCts=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);var token=_selectionCts.Token;
        var routes=chat.RouteIds is{Count:>0}?chat.RouteIds:[chat.Id];
        var nextRouteIds=routes.ToHashSet(StringComparer.OrdinalIgnoreCase);
        if(!_selectedRouteIds.SetEquals(nextRouteIds))
        {
            // A loaded snapshot may only merge with live/pending rows from the
            // same conversation. Keeping the previous thread here accumulated
            // A + B + C because MergeSnapshot correctly treats different
            // (ChatId, Id) pairs as distinct messages.
            _selectedRouteIds=nextRouteIds;
            _rawMessages=[];
            SyncMessages([]);
        }
        SelectedChat = chat;
        IsViewingHistoricalWindow = false;
        // Publish capabilities before awaiting history so composer actions are ready immediately.
        StateChanged?.Invoke(this, EventArgs.Empty);
        _historyCursor=null;
        // Cache and network reads share the cancellation guard for rapid chat switching.
        var cached = Array.Empty<Message>();
        try
        {
            cached=OrderTimeline((await Task.WhenAll(routes.Select(route=>_services.Cache.GetMessagesAsync(route,MessagePageSize,cancellationToken:token)))).SelectMany(row=>row)).TakeLast(MessagePageSize).ToArray();
            token.ThrowIfCancellationRequested(); if(SelectedChat?.ListKey!=chat.ListKey)return;
            MergeSnapshotMessages(await DecorateMessageSendersAsync(cached,chat.IsGroup,token));
            foreach(var route in _selectedRouteIds)await RestorePendingSendsAsync(route,token);

            var baseline = _rawMessages
                .Where(row => !row.IsSeparator && !row.IsPending)
                .GroupBy(row => row.ServerKey, StringComparer.OrdinalIgnoreCase)
                .ToDictionary(g => g.Key, g => g.Last(), StringComparer.OrdinalIgnoreCase);

            var remote=await _api.GetMessageHistoryAsync(routes,MessagePageSize,cancellationToken:token);
            await _services.Cache.UpsertMessagesAsync(remote.Messages, token);
            token.ThrowIfCancellationRequested(); if(SelectedChat?.ListKey!=chat.ListKey)return;
            var decoratedRemote = await DecorateMessageSendersAsync(remote.Messages, chat.IsGroup, token);
            if (MessageSemantics.HasOfflineMiddleGap(baseline.Values, decoratedRemote) && remote.HasMore)
            {
                // Avoid stitching a stale pre-offline slice directly against the
                // latest page with an invisible hole in between.
                ReplaceServerRowsMessages(decoratedRemote, baseline);
            }
            else
            {
                MergeSnapshotMessages(decoratedRemote);
            }
            foreach(var route in _selectedRouteIds)await RestorePendingSendsAsync(route,token);
            _historyCursor=remote.NextCursor;
            HasMoreMessages=remote.HasMore;
        }
        catch (OperationCanceledException){return;}
        catch when (cached.Length > 0) { HasMoreMessages=cached.Length==MessagePageSize; }
        if (IsConversationViewed || notificationRoute is not null)
        {
            try { await MarkSelectedChatReadAsync(chat,token,notificationRoute,notificationThrough); }
            catch (OperationCanceledException){return;}
        }
        StateChanged?.Invoke(this, EventArgs.Empty);
    }

    public void RefreshPresentation()
    {
        if (_rawMessages.Count > 0) ApplyMessages(_rawMessages);
    }

    public async Task RefreshCurrentThreadAsync(CancellationToken cancellationToken = default)
    {
        if (SelectedChat is not { } chat) return;
        IsViewingHistoricalWindow = false;
        await SelectChatAsync(chat, cancellationToken);
    }

    public async Task ReturnToLatestAsync(CancellationToken cancellationToken = default)
    {
        if (SelectedChat is not { } chat) return;
        IsViewingHistoricalWindow = false;
        _historyCursor = null;
        await SelectChatAsync(chat, cancellationToken);
    }

    public void SetConversationViewed(bool viewed)
    {
        if (IsConversationViewed == viewed) return;
        IsConversationViewed = viewed;
        if (viewed && SelectedChat is { } selected && !_services.Connection.TokenRejected)
        {
            _ = MarkSelectedChatReadAsync(selected, _selectionCts?.Token ?? CancellationToken.None);
        }
    }

    public Task MarkCurrentChatReadAsync(string? notificationRoute = null, long? notificationThrough = null, CancellationToken cancellationToken = default)
    {
        if (_services.Connection.TokenRejected || SelectedChat is not { } selected) return Task.CompletedTask;
        if (!IsConversationViewed && notificationRoute is null) return Task.CompletedTask;
        return MarkSelectedChatReadAsync(selected, cancellationToken, notificationRoute, notificationThrough);
    }

    public async Task LoadOlderMessagesAsync(CancellationToken cancellationToken = default, bool manual = false)
    {
        if (SelectedChat is not { } chat || IsLoadingOlder || !HasMoreMessages) return;
        if (!manual && ReachedAutoHistoryLimit) return;
        IsLoadingOlder = true;
        StateChanged?.Invoke(this, EventArgs.Empty);
        using var linked=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken,_selectionCts?.Token??CancellationToken.None);var token=linked.Token;
        try
        {
            var routes=chat.RouteIds is{Count:>0}?chat.RouteIds:[chat.Id];
            var page=await _api.GetMessageHistoryAsync(routes,MessagePageSize,_historyCursor,token);
            await _services.Cache.UpsertMessagesAsync(page.Messages,token);
            if(SelectedChat?.ListKey!=chat.ListKey)return;
            _historyCursor=page.NextCursor;
            HasMoreMessages=page.HasMore;
            MergeSnapshotMessages(await DecorateMessageSendersAsync(page.Messages.Concat(_rawMessages),chat.IsGroup,token));
        }
        catch(OperationCanceledException)when(token.IsCancellationRequested){}
        catch
        {
            try
            {
                if(SelectedChat?.ListKey!=chat.ListKey)return;
                var routes=chat.RouteIds is{Count:>0}?chat.RouteIds:[chat.Id];
                var confirmed=_rawMessages.Where(row=>!row.IsPending&&row.DateCreated>0).ToArray();
                var oldest=confirmed.Select(row=>row.DateCreated).DefaultIfEmpty(0).Min();
                if(oldest<=0){HasMoreMessages=false;return;}
                var excludeGuids=confirmed.Where(row=>row.DateCreated==oldest).Select(row=>row.Id).ToArray();
                var localOlder=await _services.Cache.GetMessagesBeforeAsync(routes,oldest,MessagePageSize,token,excludeGuids);
                if(SelectedChat?.ListKey!=chat.ListKey)return;
                if(localOlder.Count==0){HasMoreMessages=false;return;}
                HasMoreMessages=localOlder.Count>=MessagePageSize;
                MergeSnapshotMessages(await DecorateMessageSendersAsync(localOlder.Concat(_rawMessages),chat.IsGroup,token));
            }
            catch{}
        }
        finally{IsLoadingOlder=false;StateChanged?.Invoke(this,EventArgs.Empty);}
    }

    public async Task<bool> LoadAroundMessageAsync(string messageGuid,CancellationToken cancellationToken=default)
    {
        if(SelectedChat is not{} chat||string.IsNullOrWhiteSpace(messageGuid))return false;
        using var linked=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken,_selectionCts?.Token??CancellationToken.None);var token=linked.Token;
        var routes=chat.RouteIds is{Count:>0}?chat.RouteIds:[chat.Id];
        var baseline = _rawMessages
            .Where(row => !row.IsSeparator && !row.IsPending)
            .GroupBy(row => row.ServerKey, StringComparer.OrdinalIgnoreCase)
            .ToDictionary(g => g.Key, g => g.Last(), StringComparer.OrdinalIgnoreCase);
        try
        {
            var page=await _api.GetMessageHistoryAsync(routes,MessagePageSize,before:null,cancellationToken:token,around:messageGuid);
            if(page.Messages.Count>0)
            {
                await _services.Cache.UpsertMessagesAsync(page.Messages,token);
                if(SelectedChat?.ListKey!=chat.ListKey)return false;
                var decorated = await DecorateMessageSendersAsync(page.Messages, chat.IsGroup, token);
                var overlaps = baseline.Count == 0 || decorated.Any(m => baseline.ContainsKey(m.ServerKey));
                if (overlaps)
                {
                    MergeSnapshotMessages(decorated.Concat(_rawMessages));
                }
                else
                {
                    ReplaceServerRowsMessages(decorated, baseline);
                    IsViewingHistoricalWindow = true;
                }
                _historyCursor = page.NextCursor;
                HasMoreMessages = page.HasMore;
                StateChanged?.Invoke(this, EventArgs.Empty);
                return true;
            }
        }
        catch{}
        try
        {
            var cached=(await Task.WhenAll(routes.Select(r=>_services.Cache.GetMessagesAsync(r,1000,0,token)))).SelectMany(p=>p).OrderBy(m=>m.DateCreated).ToArray();
            var idx=Array.FindIndex(cached,m=>string.Equals(m.Id,messageGuid,StringComparison.OrdinalIgnoreCase)||string.Equals(ThreadPresentation.NormalizeTarget(m.Id),messageGuid,StringComparison.OrdinalIgnoreCase));
            if(idx>=0&&SelectedChat?.ListKey==chat.ListKey)
            {
                var start=Math.Max(0,idx-25);
                var count=Math.Min(cached.Length-start,50);
                var slice = await DecorateMessageSendersAsync(cached.Skip(start).Take(count), chat.IsGroup, token);
                var overlaps = baseline.Count == 0 || slice.Any(m => baseline.ContainsKey(m.ServerKey));
                if (overlaps) MergeSnapshotMessages(slice.Concat(_rawMessages));
                else
                {
                    ReplaceServerRowsMessages(slice, baseline);
                    IsViewingHistoricalWindow = true;
                }
                StateChanged?.Invoke(this, EventArgs.Empty);
                return true;
            }
        }
        catch{}
        return false;
    }

    public async Task<bool> RestoreAroundMessageAsync(string messageKey, CancellationToken cancellationToken = default)
    {
        if (SelectedChat is not { } chat || string.IsNullOrWhiteSpace(messageKey)) return false;
        var cleanGuid = messageKey.Contains('\u001f') ? messageKey.Split('\u001f')[^1] : messageKey;
        if (_rawMessages.Any(m =>
                string.Equals(m.ServerKey, messageKey, StringComparison.OrdinalIgnoreCase) ||
                string.Equals(m.Id, cleanGuid, StringComparison.OrdinalIgnoreCase)))
        {
            return true;
        }
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(cancellationToken, _selectionCts?.Token ?? CancellationToken.None);
        var token = linked.Token;
        var routes = chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id];
        var localLimit = AutoHistoryLimit + MessagePageSize;
        try
        {
            var combined = OrderTimeline((await Task.WhenAll(routes.Select(r => _services.Cache.GetMessagesAsync(r, localLimit, 0, token)))).SelectMany(p => p));
            var local = (routes.Count > 1 ? combined.TakeLast(localLimit) : combined).ToArray();
            token.ThrowIfCancellationRequested();
            if (SelectedChat?.ListKey != chat.ListKey) return false;
            var hit = local.FirstOrDefault(m =>
                string.Equals(m.ServerKey, messageKey, StringComparison.OrdinalIgnoreCase) ||
                string.Equals(m.Id, cleanGuid, StringComparison.OrdinalIgnoreCase));
            if (hit is not null)
            {
                var idx = Array.IndexOf(local, hit);
                var start = Math.Max(0, idx - 25);
                var slice = await DecorateMessageSendersAsync(local.Skip(start), chat.IsGroup, token);
                MergeSnapshotMessages(slice.Concat(_rawMessages));
                StateChanged?.Invoke(this, EventArgs.Empty);
                return true;
            }
        }
        catch (OperationCanceledException) { return false; }
        catch { }

        return await LoadAroundMessageAsync(cleanGuid, token);
    }

    private async Task<Dictionary<string, SavedScrollPosition>> EnsureScrollPositionsLoadedAsync(CancellationToken cancellationToken = default)
    {
        if (_scrollPositions is not null) return _scrollPositions;
        var map = new Dictionary<string, SavedScrollPosition>(StringComparer.OrdinalIgnoreCase);
        try
        {
            var raw = await _services.Cache.GetSettingAsync(SettingKeys.ScrollPositions, cancellationToken);
            if (!string.IsNullOrWhiteSpace(raw))
            {
                var parsed = JsonSerializer.Deserialize<Dictionary<string, SavedScrollPosition>>(raw);
                if (parsed is not null)
                {
                    foreach (var (key, value) in parsed)
                    {
                        if (!string.IsNullOrWhiteSpace(key) && !string.IsNullOrWhiteSpace(value.MessageKey))
                        {
                            map[key] = value;
                        }
                    }
                }
            }
        }
        catch { }
        _scrollPositions = map;
        return map;
    }

    public async Task<SavedScrollPosition?> GetSavedScrollPositionAsync(string conversationKey, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(conversationKey)) return null;
        var map = await EnsureScrollPositionsLoadedAsync(cancellationToken);
        return map.TryGetValue(conversationKey, out var value) ? value : null;
    }

    public async Task SaveScrollPositionAsync(string conversationKey, SavedScrollPosition? position, CancellationToken cancellationToken = default)
    {
        if (string.IsNullOrWhiteSpace(conversationKey)) return;
        var map = await EnsureScrollPositionsLoadedAsync(cancellationToken);
        if (position is null || string.IsNullOrWhiteSpace(position.MessageKey))
        {
            if (!map.Remove(conversationKey)) return;
        }
        else
        {
            map[conversationKey] = position;
            if (map.Count > MaxSavedScrollPositions)
            {
                foreach (var oldest in map.OrderBy(pair => pair.Value.UpdatedAt).Take(map.Count - MaxSavedScrollPositions).Select(pair => pair.Key).ToArray())
                {
                    map.Remove(oldest);
                }
            }
        }
        try
        {
            await _services.Cache.SetSettingAsync(SettingKeys.ScrollPositions, JsonSerializer.Serialize(map), cancellationToken);
        }
        catch { }
    }

    public async Task<IReadOnlyList<Message>> SearchConversationMessagesAsync(string query, CancellationToken cancellationToken = default)
    {
        if (SelectedChat is not { } chat || string.IsNullOrWhiteSpace(query)) return [];
        var routes = chat.RouteIds is { Count: > 0 } ? chat.RouteIds : [chat.Id];
        var merged = new Dictionary<string, Message>(StringComparer.OrdinalIgnoreCase);
        var trimmed = query.Trim();
        foreach (var live in _rawMessages)
        {
            if (live.IsSeparator || live.IsPending || live.IsRetracted || live.IsReaction) continue;
            if (_hiddenMessageKeys.Contains(live.ServerKey) || _hiddenMessageKeys.Contains(live.Id)) continue;
            if (MessageSemantics.VisibleText(live.Text).Contains(trimmed, StringComparison.OrdinalIgnoreCase)
                || live.Media.Any(a => a.FileName.Contains(trimmed, StringComparison.OrdinalIgnoreCase)))
                merged[live.ServerKey] = live;
        }
        try
        {
            foreach (var local in await _services.Cache.SearchMessagesLocalAsync(trimmed, routes, 50, cancellationToken))
                merged.TryAdd(local.ServerKey, local);
        }
        catch { }
        try
        {
            var remote = await _api.SearchMessagesAsync(trimmed, routes, 50, cancellationToken: cancellationToken);
            foreach (var item in remote.Messages)
            {
                if (_hiddenMessageKeys.Contains(item.ServerKey) || _hiddenMessageKeys.Contains(item.Id)) continue;
                merged.TryAdd(item.ServerKey, item);
            }
        }
        catch { }
        var ordered = merged.Values.OrderByDescending(m => m.DateCreated).ToArray();
        return await DecorateMessageSendersAsync(ordered, chat.IsGroup, cancellationToken);
    }

    public async Task<IReadOnlyList<(ChatSummary Chat, Message Message)>> SearchGlobalMessagesAsync(string query, CancellationToken cancellationToken = default)
    {
        var trimmed = query.Trim();
        if (trimmed.Length == 0) return [];
        var merged = new Dictionary<string, Message>(StringComparer.OrdinalIgnoreCase);
        try
        {
            foreach (var local in await _services.Cache.SearchMessagesLocalAsync(trimmed, null, 24, cancellationToken))
                merged.TryAdd(local.ServerKey, local);
        }
        catch { }
        try
        {
            var remote = await _api.SearchMessagesAsync(trimmed, null, 24, cancellationToken: cancellationToken);
            foreach (var item in remote.Messages)
            {
                if (_hiddenMessageKeys.Contains(item.ServerKey) || _hiddenMessageKeys.Contains(item.Id)) continue;
                merged.TryAdd(item.ServerKey, item);
            }
        }
        catch { }
        var hits = new List<(ChatSummary Chat, Message Message)>();
        foreach (var message in merged.Values.OrderByDescending(m => m.DateCreated))
        {
            var chat = _allChats.FirstOrDefault(c => !IsChatHidden(c) && MatchesRoute(c, message.ChatId));
            if (chat is not null) hits.Add((chat, message));
            if (hits.Count >= 12) break;
        }
        return hits;
    }

    private async Task MarkSelectedChatReadAsync(ChatSummary chat,CancellationToken token,string? notificationRoute = null,long? notificationThrough = null)
    {
        var positions=new Dictionary<string,long>();
        foreach(var route in chat.RouteIds is{Count:>0} routes?routes:[chat.Id])
        {
            var latest=_rawMessages.Where(row=>!row.IsPending&&row.ChatId.Equals(route,StringComparison.OrdinalIgnoreCase)).Select(row=>row.DateCreated).DefaultIfEmpty(0).Max();
            if (notificationRoute is not null)
            {
                if (!string.Equals(route, notificationRoute, StringComparison.OrdinalIgnoreCase) || notificationThrough is not > 0) continue;
                latest = Math.Min(latest, notificationThrough.Value);
            }
            if (latest <= 0) continue;
            var prior = await _services.Cache.GetSettingAsync(SettingKeys.ReadWatermark(route), token);
            long.TryParse(prior, out var previous);
            if (latest > previous) await _services.Cache.AdvanceReadWatermarkAsync(route, latest, token);
            positions[route]=latest;
            _ = _services.Notifications.DismissChatThroughAsync(route,latest);
            if(_routeChats.TryGetValue(route,out var routeRow) && routeRow.UpdatedAt <= latest) _routeChats[route]=routeRow with{HasUnread=false,UnreadCount=0};
        }
        _ = SynchronizeReadPositionsAsync(positions);
        var current=_allChats.FirstOrDefault(item=>item.ListKey==chat.ListKey);if(current is null)return;var unread = (current.RouteIds ?? [current.Id]).Any(route => _routeChats.GetValueOrDefault(route)?.HasUnread == true);
        current.UpdateFrom(current with{UnreadCount=unread ? current.UnreadCount : 0,HasUnread=unread});SelectedChat=current;
        NotifyTaskbarUnreadChanged();
    }

    public async Task SendTextAsync(string text,CancellationToken cancellationToken=default)
    {
        if(SelectedChat is not{CanSendText:true} chat||string.IsNullOrWhiteSpace(text))return;
        await _outgoing.SendTextAsync(chat.PrimaryRouteId,text,cancellationToken);
    }
    public async Task SendAttachmentsAsync(IEnumerable<string> paths,bool isAudioMessage=false,CancellationToken cancellationToken=default)
    {
        if(SelectedChat is not{CanSendAttachments:true} chat)return;
        await _outgoing.SendFilesAsync(chat.PrimaryRouteId,paths,isAudioMessage,cancellationToken);
    }

    public async Task EditAsync(Message message, string text, CancellationToken cancellationToken = default) { await _api.EditMessageAsync(message.ChatId, message.Id, text, cancellationToken: cancellationToken); if (_realtime is not null) await _realtime.CatchUpAsync(cancellationToken); }
    public async Task RetractAsync(Message message, CancellationToken cancellationToken = default) { await _api.RetractMessageAsync(message.ChatId, message.Id, cancellationToken: cancellationToken); if (_realtime is not null) await _realtime.CatchUpAsync(cancellationToken); }
    public async Task DeleteAsync(Message message,CancellationToken cancellationToken=default)
    {
        if(message.IsPending)await _outgoing.DeleteAsync(message,cancellationToken);
        else {await _api.DeleteMessageAsync(message.ChatId,message.Id,cancellationToken);await _services.Cache.DeleteMessageAsync(message.ChatId,message.Id,cancellationToken);}
        ApplyMessages(_rawMessages.Where(row=>row.TimelineKey!=message.TimelineKey));
    }
    public async Task RetryMessageAsync(Message message,CancellationToken cancellationToken=default)
    {
        if(_realtime is not null) {
            using var probe=CancellationTokenSource.CreateLinkedTokenSource(cancellationToken);probe.CancelAfter(TimeSpan.FromSeconds(3));
            try{await _realtime.CatchUpAsync(probe.Token);}catch{}
        }
        if(_services.Connection.TokenRejected)return;
        await _outgoing.RetryAsync(message,cancellationToken);
    }
    public void CancelAttachmentUpload(Message message)=>_outgoing.Cancel(message);

    /// <summary>Queues route-scoped visibility changes and updates the local timeline.</summary>
    public async Task HideMessagesAsync(IEnumerable<Message> messages, CancellationToken cancellationToken = default)
    {
        var ids = messages.Where(row => !row.IsSeparator && !row.IsPending).Select(row => row.ServerKey).ToArray();
        if (ids.Length == 0) return;
        await _services.MessagePreferences.SetHiddenAsync(ids, true, cancellationToken);
        _hiddenMessageKeys = await _services.Cache.GetHiddenMessageKeysAsync(cancellationToken);
        ApplyMessages(_rawMessages);
    }

    /// <summary>
    /// Forwards messages to another chat in chronological order: visible text
    /// is re-sent as text; attachments are staged from the media cache under
    /// their original file name and re-uploaded.
    /// </summary>
    public IReadOnlyList<ChatSummary> ForwardTargets(IReadOnlyList<Message> messages) =>
        _allChats.Where(chat => !IsTestContactChat(chat) && !IsChatHidden(chat) && ForwardRoute(chat, messages) is not null).ToArray();
    private string? ForwardRoute(ChatSummary target,IReadOnlyList<Message> messages)
    {
        var eligible = messages.Where(row => !row.IsSeparator && !row.IsPresentationSystem && !row.IsPending && !row.IsRetracted).ToArray();
        if (eligible.Length == 0) return null;
        var attachments = eligible.Any(row => row.Media.Any(att => !att.IsLinkPreview && !att.IsOpaquePreviewPayload));
        var text = eligible.Any(row => MessageSemantics.VisibleText(row.Text).Length > 0);
        if (!attachments && !text) return null;
        var routes=(target.RouteIds is {Count:>0}?target.RouteIds:[target.Id]).Select(id=>_routeChats.GetValueOrDefault(id)).OfType<ChatSummary>();
        return ContactConversationSemantics.ForwardRoute(routes,target.PrimaryRouteId,text,attachments)?.Id;
    }
    public async Task ForwardMessagesAsync(ChatSummary target,IReadOnlyList<Message> messages,CancellationToken cancellationToken=default)
    {
        var route=ForwardRoute(target,messages)??throw new InvalidOperationException("No compatible send route.");
        foreach(var message in messages.Where(row=>!row.IsSeparator&&!row.IsPresentationSystem&&!row.IsPending&&!row.IsRetracted).OrderBy(row=>row.DateCreated)) {
            var text=MessageSemantics.VisibleText(message.Text);
            if(text.Length>0&&await _outgoing.SendTextAsync(route,text,cancellationToken)!=MessageDeliveryState.Sent)throw new InvalidOperationException(_services.Localization["forwardIncomplete"]);
            foreach(var attachment in message.Media) {
                if (attachment.IsLinkPreview || attachment.IsOpaquePreviewPayload) continue;
                var source=_services.Media.TryGetPath(attachment.Id)??await _services.Media.GetAsync(_api,attachment.Id,cancellationToken:cancellationToken);
                var result=await _outgoing.SendForwardFileAsync(route,source,attachment.FileName,attachment.IsVoiceMessage,cancellationToken);
                if(result!=MessageDeliveryState.Sent)throw new InvalidOperationException(_services.Localization["forwardIncomplete"]);
            }
        }
    }

    /// <summary>Re-fetches the chat list (used after toggling the offline test contact).</summary>
    public async Task ReloadChatsAsync(CancellationToken cancellationToken = default)
    {
        try
        {
            var remote = await _api.GetChatsAsync(cancellationToken);
            await _services.Cache.UpsertChatsAsync(remote, cancellationToken);
            await PruneRemovedTestChatsAsync(remote, cancellationToken);
            ApplyChatSnapshot(await ApplyContactNamesAsync(remote, cancellationToken));
            StateChanged?.Invoke(this, EventArgs.Empty);
        }
        catch { }
    }

    private async void OnRealtimeMessagesChanged(object? sender, RealtimeMessageBatch batch)
    {
        try
        {
            await _outgoing.ReconcileAsync();
            var changed = batch.Messages;
            var selected = SelectedChat;
            var decorated = selected is null ? changed : await DecorateMessageSendersAsync(changed, selected.IsGroup, CancellationToken.None);
            Dispatch(() =>
            {
                var raw = _rawMessages.ToList();
                var selectedMessagesChanged = false;
                var entrances = new Dictionary<string, MessageEntranceKind>(StringComparer.OrdinalIgnoreCase);
                foreach (var message in decorated)
                {
                    var isSelected = SelectedChat is { } currentSelected && (currentSelected.Id == message.ChatId || (currentSelected.RouteIds?.Contains(message.ChatId) ?? false));
                    if (isSelected)
                    {
                        // C74: the open conversation is the authority on "seen". Only
                        // advance when the conversation pane is actually visible in
                        // an active, non-minimized window.
                        if (IsConversationViewed) AdvanceReadWatermark(message);
                        var existing = raw.FirstOrDefault(item => item.ChatId.Equals(message.ChatId, StringComparison.OrdinalIgnoreCase) && item.Id == message.Id);
                        if (existing is not null)
                        {
                            var updated = MessageSemantics.ReconcilePresentation(existing, message);
                            if (!existing.Equals(updated)) { raw[raw.IndexOf(existing)] = updated; selectedMessagesChanged = true; }
                        }
                        else
                        {
                            // send:match carries the exact tempGuid, just like Flutter's
                            // confirmPending(tempId, server). Delta-only rows fall back
                            // to the conservative one-to-one semantic matcher.
                            var pending = !string.IsNullOrWhiteSpace(message.PresentationId)
                                ? raw.FirstOrDefault(item => item.IsPending && item.ChatId.Equals(message.ChatId, StringComparison.OrdinalIgnoreCase) && item.PresentationKey == message.PresentationId)
                                : MessageSemantics.MatchingPending(raw, message);
                            if (pending is not null)
                            {
                                var index = raw.IndexOf(pending);
                                raw[index] = MessageSemantics.ReconcilePresentation(pending, message);
                                _outgoing.Acknowledge(pending.PresentationKey);
                                _ = _services.Cache.DeletePendingSendAsync(pending.PresentationKey);
                            }
                            else
                            {
                                raw.Add(message);
                                if (CanAnimateNewMessage(message)) entrances[message.TimelineKey] = MessageEntranceKind.Realtime;
                            }
                            selectedMessagesChanged = true;
                        }
                    }
                }
                if (selectedMessagesChanged) ApplyMessages(raw, entrances);
                var needsChatReload = UpdateChatsForMessages(decorated, batch.AllowNotifications);
                RealtimeChanged?.Invoke(this, EventArgs.Empty);
                if (needsChatReload) _ = ReloadChatsAsync();
            });
        }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            System.Diagnostics.Debug.WriteLine($"[ShellViewModel] realtime message update failed: {error}");
        }
    }

    private bool UpdateChatsForMessages(IEnumerable<Message> messages,bool allowNotifications)
    {
        var updates = new Dictionary<string,ChatSummary>(StringComparer.OrdinalIgnoreCase);
        var needsReload = false;
        foreach (var message in messages)
        {
            var canonical=_allChats.FirstOrDefault(chat=>MatchesRoute(chat,message.ChatId));
            if(canonical is null)
            {
                // A first message can arrive before the chats endpoint exposes
                // its new row. Seed initial-history ids even while notifications
                // are suppressed, then notify a genuinely new unknown route once.
                var unknownRouteFirstObservation=RememberRealtimeMessage(message.ChatId,message.Id);
                needsReload=true;
                if(allowNotifications&&unknownRouteFirstObservation&&!message.IsOutgoing&&message.DateCreated>_services.ReadState.Positions.GetValueOrDefault(message.ChatId)&&!_services.ChatPreferences.Hidden.Contains(message.ChatId)&&!_hiddenMessageKeys.Contains(message.ServerKey)&&!_hiddenMessageKeys.Contains(message.Id))
                {
                    var title=string.IsNullOrWhiteSpace(message.SenderName)?_services.Localization["newMessage"]:message.SenderName;
                    _services.Notifications.Show(title,MessageSemantics.PreviewText(message),message.ChatId,message.SenderAvatarPath,message.DateCreated);
                }
                continue;
            }
            var chat=updates.GetValueOrDefault(canonical.ListKey,canonical);
            var isSelected=SelectedChat is{} selected&&MatchesRoute(selected,message.ChatId);
            var isViewed=isSelected&&IsConversationViewed;
            var firstObservation = RememberRealtimeMessage(message.ChatId,message.Id);
            var alreadyRead=message.DateCreated>0&&message.DateCreated<=_services.ReadState.Positions.GetValueOrDefault(message.ChatId);
            var routeChat = _routeChats.GetValueOrDefault(message.ChatId, chat);
            var advancesChat = message.DateCreated >= routeChat.UpdatedAt;
            var advancedRoute = ChatUnreadSemantics.Advance(routeChat, message.DateCreated, message.IsOutgoing, isViewed||alreadyRead, firstObservation);
            if (_services.ReadState.UnreadMarks.GetValueOrDefault(message.ChatId) && !isViewed)
                advancedRoute = advancedRoute with { HasUnread = true, UnreadCount = 0 };
            _routeChats[message.ChatId] = advancesChat?advancedRoute with{Preview=MessageSemantics.PreviewText(message),Time=ChatTimestamp(message.DateCreated)}:advancedRoute;
            var routeRows = (chat.RouteIds is { Count: > 0 } chatRoutes ? chatRoutes : [chat.Id])
                .Select(route => _routeChats.GetValueOrDefault(route)).OfType<ChatSummary>().ToArray();
            var updatesLatest = message.DateCreated >= chat.UpdatedAt;
            var incomingUnseen=firstObservation&&advancesChat&&!message.IsOutgoing&&!isViewed&&!alreadyRead;
            var preview=MessageSemantics.PreviewText(message);
            updates[canonical.ListKey]=chat with
            {
                Preview=updatesLatest?preview:chat.Preview,
                Time=updatesLatest?ChatTimestamp(message.DateCreated):chat.Time,
                UpdatedAt=Math.Max(chat.UpdatedAt,message.DateCreated),
                UnreadCount=routeRows.Sum(route => route.UnreadCount),
                HasUnread=routeRows.Any(route => route.HasUnread),
                LatestFromMe=updatesLatest?message.IsOutgoing:chat.LatestFromMe,
            };
            if(allowNotifications&&incomingUnseen&&!chat.IsMuted&&!IsChatHidden(chat)&&!_hiddenMessageKeys.Contains(message.ServerKey)&&!_hiddenMessageKeys.Contains(message.Id))
            {
                var avatarPath=chat.IsGroup?message.SenderAvatarPath??chat.AvatarPath:chat.AvatarPath;
                _services.Notifications.Show(chat.Title,preview,message.ChatId,avatarPath,message.DateCreated);
            }
        }
        if (updates.Count==0) return needsReload;
        foreach(var (key,updated) in updates)
        {
            var canonical=_allChats.First(chat=>chat.ListKey.Equals(key,StringComparison.OrdinalIgnoreCase));
            canonical.UpdateFrom(updated);
        }
        _allChats=_allChats.OrderByDescending(item=>item.IsPinned).ThenByDescending(item=>item.UpdatedAt).ToList();
        ApplyVisibleChats(true);
        return needsReload;
    }

    /// <summary>Moves the per-route read watermark past a message observed while
    /// its conversation is open (fire-and-forget: the dot is derived state).</summary>
    private void AdvanceReadWatermark(Message message)
    {
        if (SelectedChat is not { } selected) return;
        if (message.IsPending || !MatchesRoute(selected, message.ChatId) || message.DateCreated <= 0) return;
        _ = MarkRouteReadAsync(message);
    }

    private async Task MarkRouteReadAsync(Message message) {
        try {
            await _services.Cache.AdvanceReadWatermarkAsync(message.ChatId,message.DateCreated);
            await SynchronizeReadPositionsAsync(new Dictionary<string,long>{{message.ChatId,message.DateCreated}});
        } catch(OperationCanceledException) { }
    }

    private async Task SynchronizeReadPositionsAsync(IReadOnlyDictionary<string,long> positions) {
        // Reading updates local state immediately. Network retries must not hold
        // the selected conversation open or be cancelled by a route switch.
        try { await _services.ReadState.MarkViewedAsync(positions); }
        catch(Exception error) { System.Diagnostics.Debug.WriteLine($"[Read state] sync failed: {error.GetType().Name}"); }
    }

    private bool RememberRealtimeMessage(string chatId,string id)
    {
        var key=string.Concat(chatId,"\u001f",id);
        if (!_seenRealtimeMessageIds.Add(key)) return false;
        _seenRealtimeMessageOrder.Enqueue(key);
        while (_seenRealtimeMessageOrder.Count > 2048)
            _seenRealtimeMessageIds.Remove(_seenRealtimeMessageOrder.Dequeue());
        return true;
    }

    private void ApplyChatSnapshot(IEnumerable<ChatSummary> rows)
    {
        if (_services.Connection.TokenRejected) return;
        // C74: the server does not carry UnreadCount, so a plain assignment
        // zeroed the badge on every chat refresh while HasUnread stayed true
        // (derived from the watermark) — the number flickered off and on.
        // Carry the locally tracked count across unless the row reads as seen.
        var previous = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var chat in _allChats) previous[chat.ListKey] = chat.UnreadCount;
        var incoming=rows
            .Select(chat => chat.UnreadCount == 0
                && chat.HasUnread
                && previous.TryGetValue(chat.ListKey, out var carried)
                && carried > 0
                    ? chat with { UnreadCount = carried }
                    : chat)
            .ToArray();
        var existingByKey=new Dictionary<string,ChatSummary>(StringComparer.OrdinalIgnoreCase);
        foreach(var chat in _allChats)existingByKey.TryAdd(chat.ListKey,chat);
        var claimed=new HashSet<ChatSummary>(ReferenceEqualityComparer.Instance);
        var matched=new ChatSummary?[incoming.Length];
        for(var i=0;i<incoming.Length;i++)
        {
            if(existingByKey.TryGetValue(incoming[i].ListKey,out var current)&&claimed.Add(current))
                matched[i]=current;
        }
        // Reuse an unclaimed existing row sharing a route when ContactId/ListKey
        // resolves after contact sync so ListView updates the row in-place
        // instead of removing and recreating its container.
        var existingByRoute=new Dictionary<string,ChatSummary>(StringComparer.OrdinalIgnoreCase);
        foreach(var chat in _allChats)
        {
            if(claimed.Contains(chat))continue;
            foreach(var route in chat.RouteIds is {Count:>0}?chat.RouteIds:[chat.Id])
                existingByRoute.TryAdd(route,chat);
        }
        var canonical=new List<ChatSummary>(incoming.Length);
        for(var i=0;i<incoming.Length;i++)
        {
            var row=incoming[i];
            var current=matched[i];
            if(current is null)
            {
                foreach(var route in row.RouteIds is {Count:>0}?row.RouteIds:[row.Id])
                {
                    if(existingByRoute.TryGetValue(route,out var byRoute)&&claimed.Add(byRoute))
                    {
                        current=byRoute;
                        break;
                    }
                }
            }
            if(current is not null){current.UpdateFrom(row);canonical.Add(current);}
            else canonical.Add(row);
        }
        _allChats=canonical;
        if(SelectedChat is{} selected)
        {
            var updated=_allChats.FirstOrDefault(chat=>chat.ListKey==selected.ListKey||MatchesRoute(chat,selected.Id));
            if(updated is not null)SelectedChat=updated;
            else if(IsTestContactChat(selected))
            {
                SelectedChat=null;
                _selectedRouteIds.Clear();
                _rawMessages=[];
                SyncMessages([]);
            }
        }
        ApplyVisibleChats(false);
    }

    private bool IsChatHidden(ChatSummary chat)
    {
        if (chat.RouteIds is { Count: > 0 } routes) return routes.All(_hiddenChatGuids.Contains);
        return _hiddenChatGuids.Contains(chat.Id);
    }

    private bool IsChatVisible(ChatSummary chat) => !IsChatHidden(chat)
        && (string.IsNullOrWhiteSpace(_activeFilter)
            || chat.Title.Contains(_activeFilter,StringComparison.CurrentCultureIgnoreCase)
            || chat.Preview.Contains(_activeFilter,StringComparison.CurrentCultureIgnoreCase));

    private void ApplyVisibleChats(bool animateMoves)
    {
        Chats.Apply(_allChats.Where(IsChatVisible).ToArray(), animateMoves);
        NotifyTaskbarUnreadChanged();
    }

    private static bool MatchesRoute(ChatSummary chat,string route) =>
        chat.Id.Equals(route,StringComparison.OrdinalIgnoreCase)
        || chat.PrimaryRouteId.Equals(route,StringComparison.OrdinalIgnoreCase)
        || chat.RouteIds?.Contains(route,StringComparer.OrdinalIgnoreCase)==true;
    private async Task<IReadOnlyList<ChatSummary>> ApplyContactNamesAsync(IReadOnlyList<ChatSummary> rows, CancellationToken cancellationToken)
    {
        var allSettings = await _services.Cache.GetAllSettingsAsync(cancellationToken);
        var settings = new Dictionary<string, string>(allSettings, StringComparer.Ordinal);
        var pendingByChat = await _services.Cache.GetAllPendingSendsByChatAsync(cancellationToken);
        var oneToOneIdentities = rows
            .Where(row => !row.IsGroup && row.Participants is { Count: > 0 })
            .Select(row => row.Participants![0]);
        var resolvedContacts = await _services.Cache.ResolveContactsBulkAsync(oneToOneIdentities, cancellationToken);

        var settingsToWrite = new List<KeyValuePair<string, string>>();
        var watermarksToAdvance = new List<KeyValuePair<string, long>>();

        HashSet<string>? serverMuted = null;
        try
        {
            serverMuted = await _api.GetMutedChatGuidsAsync(cancellationToken);
            if (rows.Count > 0 && settings.GetValueOrDefault(SettingKeys.ChatMuteServerMigrated) != "1")
            {
                var legacyMuted = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (var row in rows)
                {
                    var muted = settings.GetValueOrDefault(SettingKeys.ChatMuted(row.Id)) == "1";
                    if (!row.IsGroup && row.Participants is { Count: > 0 }
                        && resolvedContacts.TryGetValue(row.Participants[0], out var contact))
                    {
                        muted |= settings.GetValueOrDefault(SettingKeys.ChatMuted("contact:" + contact.ContactId.ToUpperInvariant())) == "1";
                    }
                    if (muted) legacyMuted.Add(row.Id);
                }
                foreach (var batch in legacyMuted.Chunk(100))
                    await _api.SetChatsMutedAsync(batch, true, cancellationToken);
                serverMuted.UnionWith(legacyMuted);
                settings[SettingKeys.ChatMuteServerMigrated] = "1";
                settingsToWrite.Add(new KeyValuePair<string, string>(SettingKeys.ChatMuteServerMigrated, "1"));
            }
        }
        catch (OperationCanceledException) { throw; }
        catch { serverMuted = null; /* Retain cached mute state if refresh or migration failed. */ }

        var result = new List<ChatSummary>(rows.Count);
        var missingAvatarHashes = new HashSet<string>(StringComparer.Ordinal);
        foreach (var snapshot in rows)
        {
            var chat = snapshot;
            if (_routeChats.TryGetValue(snapshot.Id, out var live) && live.UpdatedAt > snapshot.UpdatedAt)
                chat = snapshot with { UpdatedAt = live.UpdatedAt, LatestFromMe = live.LatestFromMe, Preview = live.Preview, UnreadCount = live.UnreadCount };
            if (pendingByChat.TryGetValue(chat.Id, out var pendingList) && pendingList.Count > 0)
            {
                var pending = pendingList[^1];
                if (pending.DateCreated >= chat.UpdatedAt)
                    chat = chat with { UpdatedAt = pending.DateCreated, Preview = MessageSemantics.PreviewText(pending.ToMessage()), LatestFromMe = true, UnreadCount = 0 };
            }

            var routeMuteKey = SettingKeys.ChatMuted(chat.Id);
            if (serverMuted is not null)
            {
                var serverMuteValue = serverMuted.Contains(chat.Id) ? "1" : "0";
                if (!string.Equals(settings.GetValueOrDefault(routeMuteKey), serverMuteValue, StringComparison.Ordinal))
                {
                    settings[routeMuteKey] = serverMuteValue;
                    settingsToWrite.Add(new KeyValuePair<string, string>(routeMuteKey, serverMuteValue));
                }
            }

            var locallyMuted = settings.GetValueOrDefault(routeMuteKey) == "1";
            var locallyPinned = settings.GetValueOrDefault(SettingKeys.ChatPinned(chat.Id)) == "1";
            // C43-style derived unread: the dot survives restarts because it is
            // computed from the read watermark, never from a live counter.
            var hasWatermark = settings.TryGetValue(SettingKeys.ReadWatermark(chat.Id), out var watermarkRaw);
            long.TryParse(watermarkRaw, out var watermark);
            if (!hasWatermark && chat.UpdatedAt > 0)
            {
                watermark = chat.UpdatedAt;
                watermarksToAdvance.Add(new KeyValuePair<string, long>(chat.Id, watermark));
            }
            var marked = _services.ReadState.UnreadMarks.GetValueOrDefault(chat.Id);
            var hasUnread = marked || (!chat.LatestFromMe && chat.UpdatedAt > 0 && chat.UpdatedAt > watermark);
            var testAvatar = IsTestContactChat(chat) ? ResolveTestContactAvatarPath() : null;
            var routeCustomAvatar = _services.Appearance.GetCustomAvatarPath(chat.Id);
            var decorated = chat with
            {
                UnreadCount = hasUnread && !marked ? Math.Max(chat.UnreadCount, _routeChats.GetValueOrDefault(chat.Id)?.UnreadCount ?? 0) : 0,
                IsMuted = serverMuted is not null ? locallyMuted : chat.IsMuted || locallyMuted,
                IsPinned = chat.IsPinned || locallyPinned,
                HasUnread = hasUnread,
                AvatarPath = routeCustomAvatar ?? testAvatar ?? chat.AvatarPath,
            };
            if (chat.IsGroup || chat.Participants is not { Count: > 0 }
                || !resolvedContacts.TryGetValue(chat.Participants[0], out var contact))
            {
                result.Add(decorated);
                continue;
            }

            var initials = string.Concat(contact.DisplayName.Split(' ', StringSplitOptions.RemoveEmptyEntries).Take(2).Select(part => char.ToUpperInvariant(part[0])));
            var conversationKey = "contact:" + contact.ContactId.ToUpperInvariant();
            var contactMuted = settings.GetValueOrDefault(SettingKeys.ChatMuted(conversationKey)) == "1";
            var contactPinned = settings.GetValueOrDefault(SettingKeys.ChatPinned(conversationKey)) == "1";
            var contactCustomAvatar = _services.Appearance.GetCustomAvatarPath(conversationKey);
            if (!IsChatHidden(decorated) && string.IsNullOrWhiteSpace(contactCustomAvatar) && string.IsNullOrWhiteSpace(routeCustomAvatar) && string.IsNullOrWhiteSpace(contact.AvatarPath) && !string.IsNullOrWhiteSpace(contact.AvatarHash))
                missingAvatarHashes.Add(contact.AvatarHash!);
            result.Add(decorated with
            {
                Title = contact.DisplayName,
                Initials = string.IsNullOrWhiteSpace(initials) ? chat.Initials : initials,
                AvatarPath = contactCustomAvatar ?? routeCustomAvatar ?? testAvatar ?? contact.AvatarPath,
                RouteIds = [chat.Id],
                PrimaryRouteId = chat.Id,
                ContactId = contact.ContactId,
                IsMuted = decorated.IsMuted || (serverMuted is null && contactMuted),
                IsPinned = decorated.IsPinned || contactPinned,
            });
        }

        if (settingsToWrite.Count > 0)
            await _services.Cache.SetSettingsAsync(settingsToWrite, cancellationToken);
        if (watermarksToAdvance.Count > 0)
            await _services.Cache.AdvanceReadWatermarksAsync(watermarksToAdvance, cancellationToken);

        if (missingAvatarHashes.Count > 0) _ = EnsureVisibleContactAvatarsAsync(missingAvatarHashes);
        _routeChats.Clear();
        foreach (var route in result) _routeChats[route.Id] = route;
        var merged = new List<ChatSummary>();
        foreach (var group in result.GroupBy(chat => (!chat.IsGroup && !string.IsNullOrWhiteSpace(chat.ContactId) ? "contact:" + chat.ContactId : "route:" + chat.Id) + (IsChatHidden(chat) ? ":hidden" : ":visible"), StringComparer.OrdinalIgnoreCase))
        {
            var routes = group.OrderByDescending(chat => chat.UpdatedAt).ToArray();
            var primary = routes[0];
            var mergeKey = SettingKeys.ChatMergeRoutes(primary.ContactId ?? primary.Id);
            var mergeAllowed = routes.Length > 1 && settings.GetValueOrDefault(mergeKey) != "0";
            if (routes.Length > 1 && !mergeAllowed)
            {
                merged.AddRange(routes.Select(route => route with { KeepRoutesSeparate = true }));
                continue;
            }
            var savedRoute = settings.GetValueOrDefault(SettingKeys.ChatSendRoute(primary.ContactId ?? primary.Id));
            merged.Add(ContactConversationSemantics.Merge(routes, savedRoute));
        }
        return merged.OrderByDescending(chat => chat.IsPinned).ThenByDescending(chat => chat.UpdatedAt).Select(chat => chat with { Time = ChatTimestamp(chat.UpdatedAt), ContactId = IsChatHidden(chat) ? null : chat.ContactId }).ToArray();
    }

    private async Task EnsureVisibleContactAvatarsAsync(HashSet<string> hashes)
    {
        var fetchedAny = false;
        foreach (var hash in hashes)
        {
            if (_services.Connection.TokenRejected) return;
            var path = await _services.ServerContacts.EnsureAvatarAsync(hash);
            if (!string.IsNullOrWhiteSpace(path)) fetchedAny = true;
        }
        if (fetchedAny)
            DispatchAsync(async () => { try { await RefreshContactsAsync(); } catch { } });
    }
    private string ChatTimestamp(long milliseconds)
    {
        if(milliseconds<=0)return string.Empty;var value=DateTimeOffset.FromUnixTimeMilliseconds(milliseconds).LocalDateTime;var now=DateTime.Now;var difference=now-value;var language=_services.Localization.Language;
        if(difference.TotalMinutes<1)return language=="zh-Hant"?"剛剛":language=="zh-Hans"?"刚刚":"now";
        if(difference.TotalMinutes<60){var minutes=Math.Max(1,(int)difference.TotalMinutes);return language=="zh-Hant"?$"{minutes} 分鐘前":language=="zh-Hans"?$"{minutes} 分钟前":$"{minutes}m";}
        var days=(now.Date-value.Date).Days;if(days<=0)return value.ToString("t");if(days==1)return language.StartsWith("zh",StringComparison.Ordinal)?"昨天":"Yesterday";if(days<7)return value.ToString("dddd");return value.ToString("d");
    }
    private static readonly string[] TestContactChatIds =
    [
        "iMessage;-;test@micago.cinmou",
        "iMessage;-;micago-test-group@micago.cinmou",
    ];

    private async Task PruneRemovedTestChatsAsync(IReadOnlyList<ChatSummary> remote, CancellationToken cancellationToken)
    {
        var remoteIds = remote.Select(chat => chat.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var removed = TestContactChatIds.Where(id => !remoteIds.Contains(id)).ToArray();
        if (removed.Length > 0)
            await _services.Cache.RemoveChatsAsync(removed, cancellationToken);
    }

    private static bool IsTestContactChat(ChatSummary chat) =>
        TestContactChatIds.Any(id => string.Equals(chat.Id, id, StringComparison.OrdinalIgnoreCase))
        || (chat.Participants is { Count: > 0 } && chat.Participants.Any(p => string.Equals(p, "test@micago.cinmou", StringComparison.OrdinalIgnoreCase)));

    private static string? ResolveTestContactAvatarPath()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Assets", "test_contact_avatar.png");
        return File.Exists(path) ? path : null;
    }

    private async Task<IReadOnlyList<Message>> DecorateMessageSendersAsync(IEnumerable<Message> rows, bool isGroup, CancellationToken token)
    {
        var result = rows.ToArray();
        if (!isGroup) return result;
        var testAvatar = ResolveTestContactAvatarPath();
        var identities = result
            .Where(row => !row.IsOutgoing)
            .Select(row => (row.SenderIdentity ?? row.SenderName)?.Trim())
            .Where(id => !string.IsNullOrWhiteSpace(id) && !string.Equals(id, "test@micago.cinmou", StringComparison.OrdinalIgnoreCase))
            .Select(id => id!);
        var contacts = await _services.Cache.ResolveContactsBulkAsync(identities, token);
        for (var i = 0; i < result.Length; i++)
        {
            var row = result[i];
            if (row.IsOutgoing) continue;
            var identity = (row.SenderIdentity ?? row.SenderName)?.Trim();
            if (string.IsNullOrWhiteSpace(identity)) continue;
            if (string.Equals(identity, "test@micago.cinmou", StringComparison.OrdinalIgnoreCase))
            {
                result[i] = row with { SenderIdentity = identity, SenderName = "MicaGo Test", SenderAvatarPath = testAvatar };
                continue;
            }
            contacts.TryGetValue(identity, out var contact);
            result[i] = row with { SenderIdentity = identity, SenderName = contact?.DisplayName ?? identity, SenderAvatarPath = contact?.AvatarPath };
        }
        return result;
    }
    private void MergeSnapshotMessages(IEnumerable<Message> rows) => SetMessages(rows, mergeSnapshot: true);
    private void ReplaceServerRowsMessages(IEnumerable<Message> rows, IReadOnlyDictionary<string, Message> baseline)
    {
        var scopedRows = rows.Where(row => !row.IsSeparator && _selectedRouteIds.Contains(row.ChatId)).ToArray();
        _rawMessages = MessageSemantics.ReplaceServerRows(_rawMessages, scopedRows, baseline, _selectedRouteIds).ToList();
        var visible = _hiddenMessageKeys.Count == 0 ? _rawMessages : _rawMessages.Where(row => !_hiddenMessageKeys.Contains(row.ServerKey) && !_hiddenMessageKeys.Contains(row.TimelineKey) && !_hiddenMessageKeys.Contains(row.Id)).ToList();
        SyncMessages(ThreadPresentation.Build(visible, SelectedChat?.IsGroup == true, _services.Localization.Language, _services.Appearance.DisplayOptions));
    }
    private void ApplyMessages(IEnumerable<Message> rows,IReadOnlyDictionary<string,MessageEntranceKind>? entrances=null) => SetMessages(rows, mergeSnapshot: false,entrances);

    private static bool CanAnimateNewMessage(Message message) => !message.IsReaction
        && !message.IsServiceEvent
        && !message.IsRetracted
        && (MessageSemantics.VisibleText(message.Text).Length>0||message.Media.Count>0);

    /// <summary>
    /// Rebuilds the visible timeline from <paramref name="rows"/>. The merge
    /// itself lives in MessageSemantics.MergeSnapshot (pure + contract-tested):
    /// a late snapshot must not wipe rows that arrived live while it loaded.
    /// </summary>
    private void SetMessages(IEnumerable<Message> rows, bool mergeSnapshot,IReadOnlyDictionary<string,MessageEntranceKind>? entrances=null)
    {
        var scopedRows=rows.Where(row=>!row.IsSeparator&&_selectedRouteIds.Contains(row.ChatId)).ToArray();
        _rawMessages = mergeSnapshot
            ? MessageSemantics.MergeSnapshot(_rawMessages,scopedRows,_selectedRouteIds).ToList()
            : OrderTimeline(scopedRows).ToList();
        var visible=_hiddenMessageKeys.Count==0?_rawMessages:_rawMessages.Where(row=>!_hiddenMessageKeys.Contains(row.ServerKey)&&!_hiddenMessageKeys.Contains(row.TimelineKey)&&!_hiddenMessageKeys.Contains(row.Id)).ToList();
        SyncMessages(ThreadPresentation.Build(visible,SelectedChat?.IsGroup==true,_services.Localization.Language,_services.Appearance.DisplayOptions),entrances);
    }

    /// <summary>
    /// Applies the freshly built presentation list to the bound collection as a
    /// stable keyed diff (update in place / insert / trim) instead of
    /// Clear()+Add(): a full reset makes the ListView drop its scroll position,
    /// which is why sending a message used to jump the thread to the top.
    /// </summary>
    private void SyncMessages(IReadOnlyList<Message> target,IReadOnlyDictionary<string,MessageEntranceKind>? entrances=null)
    {
        if (_services.Connection.TokenRejected) return;
        var inserted = 0;
        var updated = 0;
        var removed = 0;
        var targetKeys = new HashSet<string>(target.Select(row => row.TimelineKey),StringComparer.OrdinalIgnoreCase);
        for (var i = Messages.Count - 1; i >= 0; i--)
        {
            if (!targetKeys.Contains(Messages[i].Value.TimelineKey)) { Messages.RemoveAt(i); removed++; }
        }

        // Resolve identities once. The previous nested scan made one refresh
        // quadratic and amplified rapid-send layout pressure even when only a
        // footer and its neighboring row had changed.
        var existingByKey = new Dictionary<string, MessageRow>(Messages.Count, StringComparer.OrdinalIgnoreCase);
        foreach (var row in Messages) existingByKey.TryAdd(row.Value.TimelineKey, row);

        for (var i = 0; i < target.Count; i++)
        {
            var desired = target[i];
            if (i < Messages.Count && Messages[i].Value.TimelineKey.Equals(desired.TimelineKey, StringComparison.OrdinalIgnoreCase))
            {
                desired = PreserveStructurallyEqualCollections(Messages[i].Value, desired);
                if (Messages[i].Update(desired)) updated++;
                continue;
            }

            if (existingByKey.TryGetValue(desired.TimelineKey, out var existing))
            {
                var currentIndex = Messages.IndexOf(existing);
                if (currentIndex >= 0 && currentIndex != i && i < Messages.Count)
                    Messages.Move(currentIndex, i);
                desired = PreserveStructurallyEqualCollections(existing.Value, desired);
                if (existing.Update(desired)) updated++;
            }
            else
            {
                var entrance = MessageEntranceKind.None;
                if (entrances is not null)
                {
                    entrances.TryGetValue(desired.TimelineKey, out entrance);
                    if (entrance == MessageEntranceKind.None) entrances.TryGetValue(desired.PresentationKey, out entrance);
                    if (entrance == MessageEntranceKind.None && desired.IsSeparator && desired.PresentationKey.StartsWith("separator-", StringComparison.Ordinal))
                        entrances.TryGetValue(string.Concat(desired.ChatId, "\u001f", desired.PresentationKey[10..]), out entrance);
                }
                var row = new MessageRow(desired, entrance);
                Messages.Insert(Math.Min(i, Messages.Count), row);
                existingByKey[desired.TimelineKey] = row;
                inserted++;
            }
        }

        while (Messages.Count > target.Count) { Messages.RemoveAt(Messages.Count - 1); removed++; }
        System.Diagnostics.Debug.WriteLine($"[MessageTimeline] insert={inserted} update={updated} remove={removed} rows={Messages.Count}");
    }

    /// <summary>
    /// ThreadPresentation deliberately creates fresh immutable records. Record equality is
    /// reference-based for IReadOnlyList properties, however, so an otherwise identical
    /// presentation pass used to replace every visible row. Keep the already-bound list
    /// instances when their contents are equal; WinUI then receives changes only for rows
    /// whose visible state actually changed.
    /// </summary>
    private static Message PreserveStructurallyEqualCollections(Message current, Message desired)
    {
        var media = current.Media.SequenceEqual(desired.Media) ? current.Attachments : desired.Attachments;
        var reactions = (current.Reactions ?? []).SequenceEqual(desired.Reactions ?? []) ? current.Reactions : desired.Reactions;
        return desired with { Attachments = media, Reactions = reactions };
    }
    private static IOrderedEnumerable<Message> OrderTimeline(IEnumerable<Message> rows)=>rows
        .OrderBy(row=>row.DateCreated).ThenBy(row=>row.SourceRowId)
        .ThenBy(row=>row.ChatId,StringComparer.OrdinalIgnoreCase).ThenBy(row=>row.Id,StringComparer.OrdinalIgnoreCase);
    private async Task RestorePendingSendsAsync(string chatId,CancellationToken token)
    {
        var raw=_rawMessages.ToList();var changed=false;
        foreach(var upload in await _services.Cache.GetPendingSendsAsync(chatId,token))
        {
            if(raw.Any(row=>row.PresentationKey==upload.TempId))continue;
            if(_outgoing.IsInFlight(upload.TempId))
            {
                if(!upload.IsText&&File.Exists(upload.FilePath))try{await _services.Media.SeedAsync(upload.TempId,upload.FilePath,token);}catch(IOException){}catch(UnauthorizedAccessException){}
                raw.Add(upload.ToMessage(active:true));changed=true;
                continue;
            }
            var restored=upload.State=="queued"?upload with{State="failed"}:upload;
            if(restored!=upload)await _services.Cache.UpdatePendingSendAsync(restored,token);
            if(!restored.IsText&&File.Exists(restored.FilePath))try{await _services.Media.SeedAsync(restored.TempId,restored.FilePath,token);}catch(IOException){}catch(UnauthorizedAccessException){}
            raw.Add(restored.ToMessage());changed=true;
            if(upload.State=="sending")await _services.Cache.UpdatePendingSendAsync(upload with{State="awaiting_confirmation"},token);
        }
        if(changed) {
            var confirmed=raw.Where(row=>!row.IsPending).ToArray();
            await _services.Cache.UpsertMessagesAsync(confirmed,token);
            ApplyMessages(MessageSemantics.MergeSnapshot(raw,confirmed,_selectedRouteIds));
        }
    }
    private void Dispatch(Action action) { if (_services.Connection.TokenRejected) return; if (_dispatcher.HasThreadAccess) action(); else _dispatcher.TryEnqueue(() => { if (!_services.Connection.TokenRejected) action(); }); }

    private void DispatchAsync(Func<Task> action) => Dispatch(() => _ = RunDispatchedAsync(action));

    private async Task RunDispatchedAsync(Func<Task> action)
    {
        try
        {
            if (!_services.Connection.TokenRejected) await action();
        }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            System.Diagnostics.Debug.WriteLine($"[ShellViewModel] dispatched task failed: {error}");
        }
    }
    public async ValueTask DisposeAsync() { _services.ReadState.Changed-=OnReadStateChanged;_services.ChatPreferences.Changed-=OnChatPreferencesChanged;_services.MessagePreferences.Changed-=OnMessagePreferencesChanged;_services.Appearance.DisplayOptionsChanged-=OnDisplayOptionsChanged; _outgoing.Dispose();_selectionCts?.Cancel();_selectionCts?.Dispose();if (_realtime is not null) await _realtime.DisposeAsync(); }
}

public sealed record SavedScrollPosition(string MessageKey, double OffsetFromTop, long UpdatedAt);
