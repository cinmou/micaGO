import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../core/app_controller.dart';
import '../../core/network/api_client.dart';
import '../../core/network/websocket_client.dart';
import 'models/chat_summary.dart';
import 'models/message_model.dart';
import 'realtime_event_helpers.dart' as rt;
import '../../core/l10n/app_localizations.dart';

enum ChatListState { idle, loading, loaded, empty, error }

/// Loads and holds the chat list from `GET /api/chats`.
class ChatListController extends ChangeNotifier {
  final AppController app;

  ChatListController(this.app) {
    _lastConnectionHealthy = app.connectionHealthy.value;
    app.tokenRejected.addListener(_onAuthChanged);
    app.pinnedChatsVersion.addListener(_onPinnedChanged);
    app.connectionHealthy.addListener(_onConnectionRecovered);
    app.addListener(_onConnectionRecovered);
  }
  bool _disposed = false;
  bool _started = false;
  bool _serverLoadedOnce = false;
  bool _lastLoadFailed = false;
  bool _lastConnectionHealthy = false;

  void _onConnectionRecovered() {
    if (_disposed || !_started || app.tokenRejected.value) return;
    final healthy = app.connectionHealthy.value;
    final recoveredEdge = !_lastConnectionHealthy && healthy;
    _lastConnectionHealthy = healthy;
    if (!healthy ||
        app.api == null ||
        !app.isForeground ||
        app.isForegroundRecovering) {
      return;
    }
    if (_lastLoadFailed || !_serverLoadedOnce || recoveredEdge) {
      _scheduleServerReload();
    }
  }
  void _onPinnedChanged() {
    if (_disposed) return;
    unawaited(_reloadFromCache());
  }
  void _onAuthChanged() {
    if (!app.tokenRejected.value) return;
    _reloadDebounce?.cancel();
    chats = const [];
    error = null;
    state = ChatListState.empty;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  ChatListState state = ChatListState.idle;
  List<ChatSummary> _chats = const [];
  final Map<String, ({Object request, int through})> _reading = {};
  List<ChatSummary> get chats => _reading.isEmpty
      ? _chats
      : _chats
            .map((chat) {
              final read = _reading[chat.guid];
              // Only clear the messages covered by this action; a later arrival remains unread.
              return read != null && (chat.lastMessageAt ?? 0) <= read.through
                  ? chat.copyWith(hasUnread: false, unreadCount: 0)
                  : chat;
            })
            .toList(growable: false);
  set chats(List<ChatSummary> value) {
    _chats = value;
    unawaited(app.syncNotificationContactCache(value));
  }

  String? error;
  StreamSubscription<WsEvent>? _wsSub;
  StreamSubscription<MessageModel>? _deltaSub;
  StreamSubscription<void>? _reloadSub;
  StreamSubscription<void>? _seenSub;
  Timer? _reloadDebounce;

  /// When true, also request debug-only/noise-only chats from the server.
  bool includeDebug = false;
  int _loadGeneration = 0;
  bool _cacheReloadInFlight = false;
  bool _cacheReloadQueued = false;

  void startRealtime({bool triggerCatchUp = true}) {
    _started = true;
    _wsSub ??= app.ws.events.listen(_onWsEvent);
    // Delta catch-up is already applied to the cache by AppController. Coalesce
    // cache refreshes so a burst of delta messages does one SQLite read instead
    // of N overlapping scans and UI rebuilds.
    _deltaSub ??= app.deltaMessages.listen((_) => _scheduleCacheReload());
    // The test contact toggling on/off adds/removes a chat off-band.
    _reloadSub ??= app.chatListReloads.listen((_) => _scheduleServerReload());
    // The open thread advanced a read watermark (C47) — re-derive the dot from
    // the cache so it clears immediately, even on the tablet two-pane layout
    // where the list stays visible beside the thread.
    _seenSub ??= app.chatSeen.listen((_) => _scheduleCacheReload());
    if (triggerCatchUp) {
      unawaited(app.catchUp(reason: 'chat-list'));
    }
  }

  void _scheduleCacheReload() {
    if (_disposed) return;
    if (_cacheReloadInFlight) {
      _cacheReloadQueued = true;
      return;
    }
    _cacheReloadInFlight = true;
    unawaited(
      _reloadFromCache().whenComplete(() {
        _cacheReloadInFlight = false;
        if (_cacheReloadQueued && !_disposed) {
          _cacheReloadQueued = false;
          _scheduleCacheReload();
        }
      }),
    );
  }

  /// Updates the debug-chats preference and reloads if it changed.
  void setIncludeDebug(bool value) {
    if (includeDebug == value) return;
    includeDebug = value;
    unawaited(load(showSpinner: false));
  }

  /// Loads the chat list. [showSpinner] controls whether to flip into the
  /// loading state (false for a silent pull-to-refresh).
  Future<void> load({bool showSpinner = true}) async {
    _started = true;
    final api = app.api;
    if (api == null) {
      _lastLoadFailed = true;
      final cached = await app.cache.listChats(includeDebug: includeDebug);
      chats = cached;
      state = cached.isEmpty ? ChatListState.error : ChatListState.loaded;
      error = cached.isEmpty
          ? MicaLocalizations.current.t('common.notConnectedServer')
          : null;
      notifyListeners();
      return;
    }

    final generation = ++_loadGeneration;
    final remoteFuture = api.getAllChats(debug: includeDebug);

    if (showSpinner) {
      final cached = await app.cache.listChats(includeDebug: includeDebug);
      if (_disposed || generation != _loadGeneration) {
        unawaited(remoteFuture.then((_) {}, onError: (_) {}));
        return;
      }
      if (cached.isNotEmpty) {
        chats = cached;
        state = ChatListState.loaded;
      } else {
        state = ChatListState.loading;
      }
      error = null;
      notifyListeners();
    }

    try {
      final result = await remoteFuture;
      if (_disposed || generation != _loadGeneration) return;
      await app.cache.upsertChats(result);
      if (_disposed || generation != _loadGeneration) return;
      // Display from the cache, restricted to the chats the server still returns.
      // The cache derives the unread dot (watermark) and pin order, so a full
      // reload, delta, resume, or pull-to-refresh all yield the same correct
      // unread state — independent of FCM / WS / notifications (C43).
      final live = {for (final c in result) c.guid};
      final cached = await app.cache.listChats(includeDebug: includeDebug);
      if (_disposed || generation != _loadGeneration) return;
      chats = cached.where((c) => live.contains(c.guid)).toList();
      state = chats.isEmpty ? ChatListState.empty : ChatListState.loaded;
      error = null;
      _serverLoadedOnce = true;
      _lastLoadFailed = false;
    } on ApiException catch (e) {
      if (_disposed || generation != _loadGeneration) return;
      _lastLoadFailed = true;
      final cached = await app.cache.listChats(includeDebug: includeDebug);
      if (cached.isNotEmpty) {
        chats = cached;
        state = ChatListState.loaded;
        error = null;
      } else {
        state = ChatListState.error;
        error = e.localizedMessage();
      }
    }
    notifyListeners();
  }

  /// C42: hide every route of a (possibly merged) contact, then reload once.
  Future<void> setChatsHidden(Iterable<String> guids, bool hidden) async {
    await app.chatPreferences.setHidden(guids, hidden, syncImmediately: false);
    await _reloadFromCache();
  }

  /// C42: pin/unpin every route of a contact so the merged card sorts to the top.
  Future<void> setPinned(Iterable<String> guids, bool pinned) async {
    await app.setChatsPinned(guids, pinned);
  }

  void _onWsEvent(WsEvent e) {
    switch (e.type) {
      case 'message:new':
      case 'message:update':
        unawaited(_patchMessageEvent(e));
        break;
      case 'message:unsend':
        unawaited(_patchUnsendEvent(e));
        break;
      case 'sync:settings':
        unawaited(app.refreshSyncSettings());
        _scheduleServerReload();
        break;
      default:
        break;
    }
  }

  Future<void> _patchMessageEvent(WsEvent e) async {
    final msg = rt.messageFromWsEvent(e);
    final chatGuid = msg?.chatGuid;
    if (msg == null || chatGuid == null || chatGuid.isEmpty) {
      await app.recordRealtimeFallback(
        missingChatGuid: msg != null,
        malformed: msg == null,
        chatListReload: true,
      );
      _scheduleServerReload();
      return;
    }
    try {
      if (rt.isReactionMessage(msg)) {
        await app.cache.upsertMessage(chatGuid, msg);
        await app.markRealtimeEventApplied(e);
        return;
      }
      final known = await _patchMessage(msg);
      if (!known) return;
      await app.markRealtimeEventApplied(e, localDbWrites: 2);
    } catch (_) {
      await app.recordRealtimeFallback(chatListReload: true);
      _scheduleServerReload();
    }
  }

  Future<bool> _patchMessage(MessageModel msg) async {
    final chatGuid = msg.chatGuid;
    if (chatGuid == null || chatGuid.isEmpty) {
      return false;
    }
    try {
      // Only a genuinely new message bumps the unread count, so a replayed or
      // duplicate event (WS reconnect, FCM catch-up, resume) can never over-count.
      // Checked before upsert; otherwise every message would look known.
      final isNew =
          msg.guid.isEmpty || !await app.cache.hasMessage(chatGuid, msg.guid);
      await app.cache.upsertMessage(chatGuid, msg);
      // C47: ingestion only lights (or leaves) the dot; it never advances the
      // read watermark for someone else's message. The open thread owns marking
      // a chat read (markChatsViewed), so an arriving message can no longer
      // wrongly clear a dot via a stale "active chat". My own messages are seen.
      final seen = msg.isFromMe;
      final known = await app.cache.bumpChatWithMessage(
        msg,
        markUnread: isNew && !seen,
        seen: seen,
      );
      if (!known) {
        await app.recordRealtimeFallback(chatListReload: true);
        _scheduleServerReload();
        return false;
      }
      chats = await app.cache.listChats(includeDebug: includeDebug);
      state = chats.isEmpty ? ChatListState.empty : ChatListState.loaded;
      error = null;
      notifyListeners();
      return true;
    } catch (_) {
      await app.recordRealtimeFallback(chatListReload: true);
      _scheduleServerReload();
      return false;
    }
  }

  Future<void> _reloadFromCache() async {
    final cached = await app.cache.listChats(includeDebug: includeDebug);
    if (_disposed) return;
    if (cached.isEmpty &&
        (state == ChatListState.error ||
            (_lastLoadFailed && !_serverLoadedOnce))) {
      return;
    }
    chats = cached;
    state = chats.isEmpty ? ChatListState.empty : ChatListState.loaded;
    error = null;
    notifyListeners();
  }

  Future<void> _patchUnsendEvent(WsEvent e) async {
    final chatGuid = rt.chatGuidFromWsEvent(e);
    final guid = e.data['guid'] as String?;
    if (chatGuid == null || guid == null) {
      await app.recordRealtimeFallback(
        missingChatGuid: chatGuid == null,
        malformed: guid == null,
        chatListReload: true,
      );
      _scheduleServerReload();
      return;
    }
    try {
      await app.cache.applyUnsend(
        chatGuid,
        guid,
        _asInt(e.data['dateRetracted']),
      );
      chats = await app.cache.listChats(includeDebug: includeDebug);
      await app.markRealtimeEventApplied(e);
      notifyListeners();
    } catch (_) {
      await app.recordRealtimeFallback(chatListReload: true);
      _scheduleServerReload();
    }
  }

  void _scheduleServerReload() {
    _reloadDebounce?.cancel();
    _reloadDebounce = Timer(const Duration(milliseconds: 150), () {
      load(showSpinner: false);
    });
  }

  int? _asInt(Object? value) => value is num ? value.toInt() : null;

  Future<void> markRoutesRead(Iterable<String> guids) async {
    final routes = guids.toSet();
    final request = Object();
    for (final chat in chats) {
      if (routes.contains(chat.guid)) {
        _reading[chat.guid] = (
          request: request,
          through: chat.lastMessageAt ?? 0,
        );
      }
    }
    // The badge and row emphasis change together, before async cache work.
    notifyListeners();
    try {
      await app.markChatsViewed(routes);
    } finally {
      _reading.removeWhere((_, read) => identical(read.request, request));
      if (!_disposed) await _reloadFromCache();
    }
  }

  Future<void> markRoutesUnread(Iterable<String> guids) async {
    await app.readState.markUnread(guids);
    await _reloadFromCache();
  }

  @override
  void dispose() {
    _disposed = true;
    app.tokenRejected.removeListener(_onAuthChanged);
    app.pinnedChatsVersion.removeListener(_onPinnedChanged);
    app.connectionHealthy.removeListener(_onConnectionRecovered);
    app.removeListener(_onConnectionRecovered);
    _reloadDebounce?.cancel();
    _wsSub?.cancel();
    _deltaSub?.cancel();
    _reloadSub?.cancel();
    _seenSub?.cancel();
    super.dispose();
  }
}
