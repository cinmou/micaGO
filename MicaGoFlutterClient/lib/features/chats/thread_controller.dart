import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter/foundation.dart';

import '../../core/app_controller.dart';
import '../../core/network/api_client.dart';
import '../../core/network/websocket_client.dart';
import '../../core/storage/media_cache.dart';
import 'attachment_panel.dart' show StagedAttachment;
import 'models/message_model.dart';
import 'realtime_event_helpers.dart' as rt;
import 'store/message_collection.dart';
import '../../core/l10n/app_localizations.dart';

enum ThreadState { loading, loaded, empty, error }

/// Drives one chat thread. Holds a [MessageCollection] (the per-chat store) and
/// *patches* it from REST pages + WebSocket events — it never reloads the whole
/// thread on an event when the payload is complete. Optimistic sends live in the
/// store and reconcile against later server rows.
class ThreadController extends ChangeNotifier {
  final AppController app;
  final String chatGuid;

  /// C68 (beta merged view): additional route guids displayed in this thread.
  /// Sends always go to [chatGuid]; these only widen what is *shown*.
  final Set<String> mergedGuids;

  ThreadController({
    required this.app,
    required this.chatGuid,
    Set<String> mergedGuids = const {},
  }) : mergedGuids = {...mergedGuids}..remove(chatGuid) {
    _lastConnectionHealthy = app.connectionHealthy.value;
    app.tokenRejected.addListener(_onAuthChanged);
    app.addListener(_onConnectionRecovered);
    app.connectionHealthy.addListener(_onConnectionRecovered);
  }

  void _onAuthChanged() {
    if (!app.tokenRejected.value || _disposed) return;
    _reloadDebounce?.cancel();
    _transientRetryTimer?.cancel();
    _transientRetryTimer = null;
    _col.clear();
    error = null;
    notifyListeners();
  }

  bool _waitingForRecovery = false;
  bool _hadServerLoad = false;
  bool _lastConnectionHealthy = false;
  Timer? _transientRetryTimer;
  int _transientRetryAttempt = 0;

  void _onConnectionRecovered() {
    if (_disposed) return;
    final healthy = app.connectionHealthy.value;
    final recoveredEdge = !_lastConnectionHealthy && healthy;
    _lastConnectionHealthy = healthy;
    if (!app.isForeground || app.isForegroundRecovering || !healthy) {
      return;
    }
    if (!_waitingForRecovery && !recoveredEdge && _hadServerLoad) {
      return;
    }
    if (!_waitingForRecovery && !recoveredEdge && app.api == null) {
      return;
    }
    _waitingForRecovery = false;
    _transientRetryTimer?.cancel();
    _transientRetryTimer = null;
    unawaited(load(showSpinner: false));
  }

  void _scheduleTransientRetry() {
    const delays = [1500, 4000];
    if (_disposed ||
        _transientRetryTimer != null ||
        _transientRetryAttempt >= delays.length) {
      return;
    }
    final delay = Duration(milliseconds: delays[_transientRetryAttempt]);
    _transientRetryAttempt++;
    _transientRetryTimer = Timer(delay, () {
      _transientRetryTimer = null;
      if (_disposed || !app.isForeground || app.tokenRejected.value) return;
      unawaited(load(showSpinner: false));
    });
  }

  /// Every chat guid rendered by this thread (primary + merged routes).
  Set<String> get threadGuids => {chatGuid, ...mergedGuids};

  static const int _pageSize = 50;
  static const int defaultAutoHistoryLimit = 200;

  /// Auto-scroll pagination stops once the thread reaches the Mac server's
  /// configured sync window (default 200), switching to an explicit top
  /// "Load more" button for deeper history backfills.
  int get autoHistoryLimit {
    final raw = app.syncSettings?.recentMessagesPerChat;
    if (raw != null && raw >= _pageSize) return raw;
    return defaultAutoHistoryLimit;
  }

  bool get reachedAutoHistoryLimit => _col.ordered.length >= autoHistoryLimit;

  bool get showLoadMoreButton =>
      hasMore && !loadingOlder && reachedAutoHistoryLimit;

  /// True when the loaded slice is an older disjoint historical window
  /// (for example from a saved reading position or search jump) that does not
  /// connect to the live bottom tail.
  bool viewingHistoricalWindow = false;

  ThreadState state = ThreadState.loading;
  String? error;

  final MessageCollection _col = MessageCollection();

  String? _historyCursor;
  bool _historyLoaded = false;
  bool hasMore = true;
  bool loadingOlder = false;

  /// C78: coalesces concurrent load() calls. There are seven triggers (start,
  /// pull-to-refresh, error retry, the debounced WS fallback, post-action
  /// refresh…), and each one used to clear + replace the whole message set, so
  /// two overlapping loads raced and the slower — possibly staler — one won.
  /// AsyncCache.ephemeral runs the body at most once concurrently and lets
  /// every caller await the same result (package:async, Dart team).
  final AsyncCache<void> _loadGate = AsyncCache<void>.ephemeral();

  /// C78: in-flight work must not touch a disposed controller (switching routes
  /// disposes this one while its load is still running).
  bool _disposed = false;

  StreamSubscription<WsEvent>? _wsSub;
  StreamSubscription<MessageModel>? _deltaSub;
  Timer? _reloadDebounce;

  /// Chronological (oldest → newest); the thread view renders it reversed.
  List<MessageModel>? _visibleMessages;
  List<MessageModel>? _visibleSource;

  List<MessageModel> get messages {
    if (app.tokenRejected.value) return const [];
    final source = _col.ordered;
    if (!identical(source, _visibleSource) || _visibleMessages == null) {
      _visibleSource = source;
      _visibleMessages = List.unmodifiable(
        source.where(
          (message) =>
              !app.messagePreferences.isHidden(
                '${message.chatGuid ?? chatGuid}\u001f${message.guid}',
              ) &&
              !app.messagePreferences.isHidden(message.guid),
        ),
      );
    }
    return _visibleMessages!;
  }

  Set<String> _visibleHidden = {};

  void _onMessageVisibilityChanged() {
    if (_disposed) return;
    final hidden = app.messagePreferences.hidden;
    if (setEquals(hidden, _visibleHidden)) return;
    _visibleHidden = Set.of(hidden);
    _visibleMessages = null;
    _notify();
    unawaited(_restoreCachedVisibleMessages());
  }

  Future<void> _restoreCachedVisibleMessages() async {
    try {
      final rows = await _cachedThreadMessages();
      if (_disposed) return;
      _col.mergeServerPage(rows);
      _notify();
    } catch (_) {
      if (!_disposed) rethrow;
    }
  }

  String presentationKeyFor(MessageModel message) =>
      _col.presentationKeyFor(message);

  void start() {
    app.messagePreferences.addListener(_onMessageVisibilityChanged);
    _wsSub = app.ws.events.listen(_onWsEvent);
    // C21: also patch from the delta catch-up (the correctness path), not only
    // WebSocket events. GUID dedup in the collection prevents duplicate bubbles.
    _deltaSub = app.deltaMessages.listen(_onDeltaMessage);
    unawaited(
      load().whenComplete(() {
        if (!_disposed) {
          unawaited(app.catchUp(reason: 'thread:$chatGuid'));
        }
      }),
    );
  }

  /// notifyListeners() that is safe after dispose (C78).
  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  void _onDeltaMessage(MessageModel msg) {
    if (_disposed) return;
    if (!threadGuids.contains(msg.chatGuid) || msg.guid.isEmpty) return;
    _col.upsertServer(msg);
    _sweepAttachmentSendBookkeeping();
    state = ThreadState.loaded;
    _notify();
  }

  /// Cached messages for every guid this thread displays, capped to the
  /// newest [_pageSize] server rows across all routes (plus local pending
  /// sends) so a dormant route from months/years ago never stitches directly
  /// above the active route's latest page with a missing middle gap.
  Future<List<MessageModel>> _cachedThreadMessages() async {
    final perRoute = await Future.wait([
      for (final guid in threadGuids)
        app.cache.listMessages(guid, limit: _pageSize),
    ]);
    final combined = <MessageModel>[
      for (final rows in perRoute) ...rows,
    ];
    if (threadGuids.length <= 1 || combined.length <= _pageSize) {
      return combined;
    }
    final pending = <MessageModel>[];
    final server = <MessageModel>[];
    for (final msg in combined) {
      final isPending = msg.localState != LocalSendState.none &&
          msg.localState != LocalSendState.confirmed;
      if (isPending) {
        pending.add(msg);
      } else {
        server.add(msg);
      }
    }
    server.sort((a, b) {
      final byTime = (b.dateCreated ?? 0).compareTo(a.dateCreated ?? 0);
      if (byTime != 0) return byTime;
      return b.serverKey.compareTo(a.serverKey);
    });
    final capped = server.length > _pageSize
        ? server.sublist(0, _pageSize)
        : server;
    return [...capped, ...pending];
  }

  /// Refreshes the thread. Concurrent callers share one run (see [_loadGate]).
  Future<void> load({bool showSpinner = true}) =>
      _loadGate.fetch(() => _loadInner(showSpinner: showSpinner));

  Future<void> _loadInner({required bool showSpinner}) async {
    final api = app.api;
    if (api == null) {
      _waitingForRecovery = true;
      final cached = await _cachedThreadMessages();
      if (_disposed) return;
      if (cached.isNotEmpty) {
        _col.mergeServerPage(cached);
        hasMore = cached.length >= _pageSize;
        state = ThreadState.loaded;
        error = null;
      } else {
        state = ThreadState.error;
        error = MicaLocalizations.current.t('common.notConnected');
      }
      _notify();
      return;
    }
    final generation = app.foregroundGeneration;
    // Start remote fetch immediately so SQLite cache hydration overlaps with
    // network latency instead of serializing them on weak networks.
    final historyFuture = api.getMessageHistory(threadGuids, limit: _pageSize);
    if (showSpinner && _col.isEmpty) {
      final initialBaseline = _col.snapshot();
      final cached = await _cachedThreadMessages();
      if (_disposed) {
        unawaited(historyFuture.then((_) {}, onError: (_) {}));
        return;
      }
      if (cached.isNotEmpty) {
        _col.mergeServerPage(cached, baseline: initialBaseline);
        state = ThreadState.loaded;
      } else {
        state = ThreadState.loading;
      }
      error = null;
      _notify();
    }
    final baseline = _col.snapshot();
    try {
      final page = await historyFuture;
      if (_disposed) return;
      final detectedGap = _hasOfflineMiddleGap(baseline.values, page.messages);
      if (detectedGap && page.hasMore) {
        // Avoid stitching a stale pre-offline slice directly against the latest
        // server page with an invisible hole in between; scrolling up will now
        // walk cleanly back across the missing middle messages.
        _col.replaceServerRows(page.messages, baseline: baseline);
        _historyCursor = page.nextCursor;
        hasMore = page.hasMore;
        _historyLoaded = true;
      } else {
        _col.mergeServerPage(
          page.messages,
          baseline: baseline,
          allowNewAttachmentFallback: true,
        );
        if (!_historyLoaded) {
          _historyCursor = page.nextCursor;
          hasMore = page.hasMore;
          _historyLoaded = true;
        }
      }
      _sweepAttachmentSendBookkeeping();
      state = _col.isEmpty ? ThreadState.empty : ThreadState.loaded;
      error = null;
      _hadServerLoad = true;
      _waitingForRecovery = false;
      _transientRetryAttempt = 0;
      _transientRetryTimer?.cancel();
      _transientRetryTimer = null;
      // Persist to SQLite in the background so fresh server messages render
      // immediately without waiting for flash storage fsync.
      unawaited(_cacheHistory(page.messages).catchError((_) {}));
    } on ApiException catch (e) {
      if (_disposed) return;
      final transient = app.isTransientGatewayError(e);
      final suppressed = app.suppressReadFailure(
        e,
        requestGeneration: generation,
      );
      _waitingForRecovery = suppressed || transient;
      state = _col.isEmpty
          ? (suppressed ? ThreadState.loading : ThreadState.error)
          : ThreadState.loaded;
      error = suppressed ? null : e.localizedMessage(forMessages: true);
      if (suppressed && generation != app.foregroundGeneration) {
        // Run after AsyncCache releases this failed request.
        Timer.run(_onConnectionRecovered);
      } else if (transient &&
          app.isForeground &&
          !app.isForegroundRecovering &&
          app.connectionHealthy.value) {
        // Connection looks healthy now (e.g. transient 502/504 or stale load
        // that timed out after resume finished): auto-retry so cached rows
        // never stay permanently stale.
        _scheduleTransientRetry();
      }
    }
    _notify();
  }

  static bool _hasOfflineMiddleGap(
    Iterable<MessageModel> existing,
    List<MessageModel> latestPage,
  ) {
    if (existing.isEmpty || latestPage.isEmpty) return false;
    final latestGuids = {for (final m in latestPage) m.serverKey};
    int? newestExisting;
    for (final m in existing) {
      if (latestGuids.contains(m.serverKey)) return false;
      final ts = m.dateCreated;
      if (ts != null && (newestExisting == null || ts > newestExisting)) {
        newestExisting = ts;
      }
    }
    int? oldestLatest;
    for (final m in latestPage) {
      final ts = m.dateCreated;
      if (ts != null && (oldestLatest == null || ts < oldestLatest)) {
        oldestLatest = ts;
      }
    }
    return newestExisting != null &&
        oldestLatest != null &&
        oldestLatest > newestExisting;
  }

  Future<void> _cacheHistory(List<MessageModel> messages) async {
    if (messages.isEmpty) return;
    for (final route in threadGuids) {
      final routeMessages = messages
          .where((message) => message.chatGuid == route)
          .toList(growable: false);
      if (routeMessages.isEmpty) continue;
      await app.cache.mergeServerPage(route, routeMessages);
    }
  }

  /// Synchronizes visibility for this message; the server retains its content.
  /// Re-reads the visible page from the cache so it disappears immediately.
  Future<void> hideMessage(String guid) => hideMessages([guid]);

  /// C64: batch variant for multi-select — one cache reload for the whole set.
  Future<void> hideMessages(Iterable<String> guids) async {
    final ids = guids.where((g) => g.isNotEmpty).toSet();
    if (ids.isEmpty) return;
    final keys = _col.ordered
        .where((m) => ids.contains(m.serverKey))
        .map((m) => '${m.chatGuid ?? chatGuid}\u001f${m.guid}')
        .toSet();
    await app.messagePreferences.setHidden(keys, true);
    if (_disposed) return;
    state = _col.isEmpty ? ThreadState.empty : ThreadState.loaded;
    _notify();
  }

  Future<void> loadOlder({bool manual = false}) async {
    if (_disposed || loadingOlder || !hasMore) return;
    if (!manual && reachedAutoHistoryLimit) return;
    final api = app.api;
    loadingOlder = true;
    _notify();
    if (api == null || !_historyLoaded) {
      try {
        await _loadOlderFromCache();
      } finally {
        loadingOlder = false;
        _notify();
      }
      return;
    }
    final baseline = _col.snapshot();
    final generation = app.foregroundGeneration;
    try {
      final page = await api.getMessageHistory(
        threadGuids,
        limit: _pageSize,
        before: _historyCursor,
      );
      if (_disposed) return;
      _col.mergeServerPage(page.messages, baseline: baseline);
      _historyCursor = page.nextCursor;
      hasMore = page.hasMore;
      error = null;
      unawaited(_cacheHistory(page.messages).catchError((_) {}));
    } on ApiException catch (e) {
      if (!_disposed) {
        // Keep `hasMore` true on transient server errors so scrolling up can
        // retry once connectivity returns instead of getting permanently stuck.
        final loadedLocal = await _loadOlderFromCache(updateHasMore: false);
        if (!loadedLocal) {
          error = app.suppressReadFailure(e, requestGeneration: generation)
              ? null
              : e.localizedMessage(forMessages: true);
        }
      }
    } finally {
      loadingOlder = false;
      _notify();
    }
  }

  Future<bool> _loadOlderFromCache({bool updateHasMore = true}) async {
    int? oldestTs;
    for (final m in _col.ordered) {
      final ts = m.dateCreated;
      if (ts != null && (oldestTs == null || ts < oldestTs)) {
        oldestTs = ts;
      }
    }
    if (oldestTs == null) {
      if (updateHasMore) hasMore = false;
      return false;
    }
    final boundaryGuids = _col.ordered
        .where((m) => m.dateCreated == oldestTs && m.guid.isNotEmpty)
        .map((m) => m.guid)
        .toList(growable: false);
    final older = await app.cache.listMessagesBefore(
      threadGuids,
      beforeDateCreated: oldestTs,
      excludeGuids: boundaryGuids,
      limit: _pageSize,
    );
    if (_disposed) return false;
    if (older.isEmpty) {
      if (updateHasMore) hasMore = false;
      return false;
    }
    _col.mergeServerPage(older);
    if (updateHasMore) hasMore = older.length >= _pageSize;
    return true;
  }

  /// Loads a context window centered on [messageGuid] from the server (or local
  /// SQLite cache if offline), enabling reply & search jumps into older pages.
  Future<bool> loadAroundMessage(String messageGuid) async {
    final trimmed = messageGuid.trim();
    if (trimmed.isEmpty || _disposed) return false;
    final cleanGuid = trimmed.contains('\u001f')
        ? trimmed.split('\u001f').last
        : trimmed;
    if (_col.ordered.any((m) => m.guid == cleanGuid || m.serverKey == trimmed)) {
      return true;
    }
    final api = app.api;
    if (api != null) {
      final baseline = _col.snapshot();
      try {
        final page = await api.getMessageHistory(
          threadGuids,
          limit: _pageSize,
          around: cleanGuid,
        );
        if (_disposed) return false;
        if (page.messages.isNotEmpty) {
          final existingKeys = {
            for (final m in baseline.values) m.serverKey,
          };
          final overlaps = page.messages.any(
            (m) => existingKeys.contains(m.serverKey),
          );
          if (overlaps || baseline.isEmpty) {
            _col.mergeServerPage(page.messages, baseline: baseline);
            if (baseline.isEmpty) viewingHistoricalWindow = true;
          } else {
            // Avoid stitching a disjoint historical window directly onto the
            // live tail with an invisible gap; keep cursor consistent with the
            // window now displayed.
            _col.replaceServerRows(page.messages, baseline: baseline);
            viewingHistoricalWindow = true;
          }
          _historyCursor = page.nextCursor;
          hasMore = page.hasMore;
          _historyLoaded = true;
          state = ThreadState.loaded;
          _notify();
          unawaited(_cacheHistory(page.messages).catchError((_) {}));
          return _col.ordered.any(
            (m) => m.guid == cleanGuid || m.serverKey == trimmed,
          );
        }
      } catch (_) {}
    }
    // Local SQLite fallback when offline or against older servers.
    for (final route in threadGuids) {
      final all = await app.cache.listMessages(route, limit: 1000);
      if (_disposed) return false;
      final hitIndex = all.indexWhere(
        (m) => m.guid == cleanGuid || m.serverKey == trimmed,
      );
      if (hitIndex >= 0) {
        final start = (hitIndex - 25).clamp(0, all.length);
        final end = (hitIndex + 25).clamp(0, all.length);
        _col.mergeServerPage(all.sublist(start, end));
        state = ThreadState.loaded;
        _notify();
        return true;
      }
    }
    return false;
  }

  /// Restores a saved reading anchor without forcing a disjoint jump when the
  /// target message is already inside the local SQLite sync window.
  Future<bool> restoreAroundMessage(String messageGuid) async {
    final trimmed = messageGuid.trim();
    if (trimmed.isEmpty || _disposed) return false;
    final cleanGuid = trimmed.contains('\u001f')
        ? trimmed.split('\u001f').last
        : trimmed;
    if (_col.ordered.any((m) => m.guid == cleanGuid || m.serverKey == trimmed)) {
      return true;
    }
    final localLimit = autoHistoryLimit + _pageSize;
    final combined = <MessageModel>[];
    for (final route in threadGuids) {
      combined.addAll(await app.cache.listMessages(route, limit: localLimit));
    }
    if (_disposed) return false;
    if (combined.isNotEmpty) {
      combined.sort((a, b) {
        final byTime = (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0);
        if (byTime != 0) return byTime;
        return a.serverKey.compareTo(b.serverKey);
      });
      // For multi-route merged threads, keep only the contiguous newest
      // [localLimit] slice across all routes; older messages on a dormant
      // route must load via [loadAroundMessage] rather than stitching across
      // an unloaded gap in a busier route.
      final contiguous = threadGuids.length > 1 && combined.length > localLimit
          ? combined.sublist(combined.length - localLimit)
          : combined;
      final hitIndex = contiguous.indexWhere(
        (m) => m.guid == cleanGuid || m.serverKey == trimmed,
      );
      if (hitIndex >= 0) {
        // Include everything from 25 messages older than the anchor through
        // the latest cached message so the user can smoothly scroll down to
        // the bottom without hitting a gap.
        final start = (hitIndex - 25).clamp(0, contiguous.length);
        _col.mergeServerPage(contiguous.sublist(start));
        hasMore = start > 0 || combined.length >= localLimit;
        state = ThreadState.loaded;
        _notify();
        return true;
      }
    }
    return loadAroundMessage(messageGuid);
  }

  /// Returns to the live tail after viewing a disjoint historical window.
  Future<void> jumpToLatest() async {
    if (_disposed) return;
    if (!viewingHistoricalWindow) return;
    viewingHistoricalWindow = false;
    _historyLoaded = false;
    _historyCursor = null;
    await load(showSpinner: false);
  }

  Future<void> send(String text) async {
    final trimmed = text.trim();
    final api = app.api;
    if (trimmed.isEmpty || api == null) return;

    final tempId = 'tmp-${DateTime.now().microsecondsSinceEpoch}';
    final optimistic = MessageModel.optimistic(
      tempId: tempId,
      text: trimmed,
      dateCreated: DateTime.now().millisecondsSinceEpoch,
    ).copyWith(chatGuid: chatGuid);
    _col.addPending(optimistic);
    await app.cache.addPending(chatGuid, optimistic);
    state = ThreadState.loaded;
    _notify();

    try {
      final confirmed = await api.sendText(
        chatGuid: chatGuid,
        tempGuid: tempId,
        message: trimmed,
      );
      if (app.tokenRejected.value || app.api == null) return;
      _col.confirmPending(tempId, confirmed);
      await app.cache.confirmPending(chatGuid, tempId, confirmed);
    } on ApiException catch (e) {
      if (app.tokenRejected.value || app.api == null) return;
      final nextState = _sendStateForError(e);
      _col.setPendingState(tempId, nextState);
      await app.cache.setPendingState(tempId, nextState);
      if (nextState != LocalSendState.failed) {
        _scheduleReload();
      }
    } catch (_) {
      if (app.tokenRejected.value || app.api == null) return;
      _col.setPendingState(tempId, LocalSendState.failed);
      await app.cache.setPendingState(tempId, LocalSendState.failed);
    }
    _notify();
  }

  LocalSendState _sendStateForError(ApiException e) {
    final base = e.sendState;
    // When the app already knows the server link is down (e.g. tunnel/proxy
    // returning 502 because the Mac origin is offline), mark failed for retry
    // rather than leaving messages stuck on "waiting for confirmation".
    if (base == LocalSendState.pending &&
        e.statusCode == 502 &&
        !app.connectionHealthy.value) {
      return LocalSendState.failed;
    }
    return base;
  }

  Future<void> retry(String tempId) async {
    await load(showSpinner: false);
    if (_disposed || _col.pendingByTempId(tempId) == null) return;
    // C63: failed attachment sends retry with their staged bytes.
    final staged = _pendingAttachmentSends[tempId];
    if (staged != null) {
      if (attachmentSending) return;
      _col.removePending(tempId);
      _cleanupAttachmentSend(tempId);
      await app.cache.deletePending(tempId);
      _notify();
      await sendAttachments([staged]);
      return;
    }
    final removed = _col.removePending(tempId);
    final text = removed?.text;
    await app.cache.deletePending(tempId);
    if (text == null) {
      // Unrecoverable reopened attachment pending row (staged bytes were
      // cleared on dispose): clean it out cleanly instead of leaving a zombie.
      state = _col.isEmpty ? ThreadState.empty : ThreadState.loaded;
      _notify();
      return;
    }
    _notify();
    await send(text);
  }

  Future<void> deletePending(String tempId) async {
    if (!_col.discardPending(tempId)) return;
    _cleanupAttachmentSend(tempId);
    await app.cache.deletePending(tempId);
    state = _col.isEmpty ? ThreadState.empty : ThreadState.loaded;
    _notify();
  }

  void markRetractedLocally(String guid, {int? dateRetracted}) {
    if (guid.isEmpty) return;
    final applied = _col.applyUnsend(
      guid,
      dateRetracted ?? DateTime.now().millisecondsSinceEpoch,
    );
    if (!applied) return;
    state = ThreadState.loaded;
    _notify();
  }

  // C63 attachment send: each staged file gets an optimistic bubble that
  // renders the local bytes immediately (pinned in the media cache under
  // `local-<tempId>`), with a live upload progress bar; failures mark the
  // bubble failed (tap to retry) instead of only a snackbar. The server can't
  // echo `tempGuid` for attachments (202 optimistic, no send:match), so the
  // pending row reconciles against the confirmed server row by file identity
  // (see shouldReconcileLocalWithServer / attachmentSendMatches).
  bool attachmentSending = false;
  String? attachmentError;

  /// Staged bytes for in-flight/failed attachment sends, kept for retry and
  /// released after the server row reconciles.
  final Map<String, StagedAttachment> _pendingAttachmentSends = {};
  final Map<String, ValueNotifier<double>> _uploadProgress = {};

  /// Upload progress (0..1) for a pending attachment send, or null.
  ValueNotifier<double>? uploadProgressOf(String tempId) =>
      _uploadProgress[tempId];

  final List<({String tempId, StagedAttachment item, MessageModel optimistic})>
  _attachmentUploadQueue = [];
  bool _drainingAttachments = false;

  /// C21c: BlueBubbles-style multi-select, conservative send path — each staged
  /// attachment is sent as its own request. Additional batches queued while an
  /// upload is in progress appear immediately as pending bubbles and upload
  /// sequentially without dropping user taps.
  Future<void> sendAttachments(List<StagedAttachment> items) async {
    final api = app.api;
    if (api == null || items.isEmpty) return;
    attachmentSending = true;
    attachmentError = null;

    // C71: stage EVERY bubble up front — a multi-file batch shows all its
    // pending bubbles (with progress rings) immediately.
    final baseMs = DateTime.now().millisecondsSinceEpoch;
    final baseMicro = DateTime.now().microsecondsSinceEpoch;
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      // Index suffix keeps ids unique and preserves the staged order.
      final tempId = 'tmp-att-${baseMicro + i}';
      final optimistic = MessageModel.optimisticAttachment(
        tempId: tempId,
        filename: item.filename,
        totalBytes: item.size,
        dateCreated: baseMs + i,
      ).copyWith(chatGuid: chatGuid);
      _pendingAttachmentSends[tempId] = item;
      _uploadProgress[tempId] = ValueNotifier<double>(0);
      // C66: *pin* the local bytes (non-evictable, synchronous) so the bubble
      // renders instantly — a pending guid must never fall into the
      // spinner/network path. Unpinned in _cleanupAttachmentSend.
      MediaCache.instance.registerLocal(
        MessageModel.localAttachmentGuid(tempId),
        preview: item.thumbnail,
        loadPreview: item.previewBytes,
        loadOriginal: item.readBytes,
      );
      final aspect = item.previewAspectRatio;
      if (aspect != null) {
        MediaCache.instance.rememberAspectRatio(
          MessageModel.localAttachmentGuid(tempId),
          aspect,
        );
      }
      _col.addPending(optimistic);
      unawaited(app.cache.addPending(chatGuid, optimistic));
      _attachmentUploadQueue.add((
        tempId: tempId,
        item: item,
        optimistic: optimistic,
      ));
    }
    state = ThreadState.loaded;
    _notify();

    if (_drainingAttachments) return;
    _drainingAttachments = true;
    var anySent = false;
    try {
      while (_attachmentUploadQueue.isNotEmpty) {
        final staged = _attachmentUploadQueue.removeAt(0);
        final tempId = staged.tempId;
        final item = staged.item;
        final optimistic = staged.optimistic;
        // The user may have deleted this pending while it was queued.
        if (_col.pendingByTempId(tempId) == null) continue;
        final activeApi = app.api;
        if (activeApi == null) {
          _col.setPendingState(tempId, LocalSendState.failed);
          final failedRow = _col.pendingByTempId(tempId);
          if (failedRow != null) {
            unawaited(app.cache.addPending(chatGuid, failedRow));
          }
          _notify();
          continue;
        }
        final progress = _uploadProgress[tempId];

        try {
          final sentFilename = await activeApi.sendAttachment(
            chatGuid: chatGuid,
            tempGuid: tempId,
            bytes: item.bytes,
            filePath: item.path,
            filename: item.filename,
            isAudioMessage: item.isAudioMessage,
            onSendProgress: (sent, total) {
              if (!_disposed &&
                  identical(_uploadProgress[tempId], progress) &&
                  total > 0) {
                progress?.value = sent / total;
              }
            },
          );
          anySent = true;
          // Upload done; the row is now "sent, awaiting the server row". If the
          // server renamed the file (voice conversion), match on the new name.
          var updated = optimistic.copyWith(
            localState: LocalSendState.sentUnconfirmed,
          );
          if (sentFilename != null &&
              sentFilename.isNotEmpty &&
              sentFilename != item.filename) {
            updated = updated.copyWith(
              attachments: [
                for (final a in updated.attachments)
                  AttachmentModel(
                    guid: a.guid,
                    downloadUrl: a.downloadUrl,
                    filename: sentFilename,
                    transferName: sentFilename,
                    totalBytes: a.totalBytes,
                    attachmentKind: a.attachmentKind,
                    displayKind: a.displayKind,
                    isPreviewableImage: a.isPreviewableImage,
                  ),
              ],
            );
          }
          if (_col.pendingByTempId(tempId) != null) {
            _col.replacePending(tempId, updated);
            unawaited(app.cache.addPending(chatGuid, updated));
            _notify();
          }
        } on ApiException catch (e) {
          if (_col.pendingByTempId(tempId) != null) {
            final nextState = _sendStateForError(e);
            attachmentError = nextState == LocalSendState.failed
                ? e.friendly
                : null;
            _col.setPendingState(tempId, nextState);
            final updatedRow = _col.pendingByTempId(tempId);
            if (updatedRow != null) {
              unawaited(app.cache.addPending(chatGuid, updatedRow));
            }
            if (nextState != LocalSendState.failed) {
              _scheduleReload();
            }
          }
          _notify();
        } catch (e) {
          attachmentError = '$e';
          _col.setPendingState(tempId, LocalSendState.failed);
          final failedRow = _col.pendingByTempId(tempId);
          if (failedRow != null) {
            unawaited(app.cache.addPending(chatGuid, failedRow));
          }
          _notify();
        }
      }
    } finally {
      _drainingAttachments = false;
      attachmentSending = false;
      _notify();
    }
    if (anySent) {
      // One catch-up after the sequence; the rows also arrive via message:new.
      await app.catchUp(reason: 'attachment_sent', minInterval: Duration.zero);
    }
  }

  /// C70: confirmed images are server-authoritative. Reconciliation lives
  /// solely in MessageCollection; this sweep just releases staged bytes,
  /// progress notifiers, and pinned local bytes once a pending row is gone.
  /// Failed pendings keep their row (and bytes) for retry.
  void _sweepAttachmentSendBookkeeping() {
    if (_pendingAttachmentSends.isEmpty) return;
    for (final tempId in _pendingAttachmentSends.keys.toList()) {
      if (_col.pendingByTempId(tempId) == null) {
        _cleanupAttachmentSend(tempId);
      }
    }
  }

  void _cleanupAttachmentSend(String tempId) {
    _pendingAttachmentSends.remove(tempId);
    _uploadProgress.remove(tempId)?.dispose();
    MediaCache.instance.unpinLocal(MessageModel.localAttachmentGuid(tempId));
    unawaited(app.cache.deletePending(tempId));
  }

  void clearAttachmentError() {
    if (attachmentError == null) return;
    attachmentError = null;
    _notify();
  }

  void _onWsEvent(WsEvent e) {
    switch (e.type) {
      case 'send:match':
        final tempId = e.data['tempGuid'] as String?;
        final msg = e.data['message'];
        if (tempId != null &&
            msg is Map<String, dynamic> &&
            _col.pendingByTempId(tempId) != null) {
          final confirmed = MessageModel.fromJson(msg);
          if (confirmed.chatGuid != null &&
              !threadGuids.contains(confirmed.chatGuid)) {
            break;
          }
          _col.confirmPending(tempId, confirmed);
          _sweepAttachmentSendBookkeeping();
          unawaited(
            app.cache.confirmPending(
              confirmed.chatGuid ?? chatGuid,
              tempId,
              confirmed,
            ),
          );
          unawaited(app.markRealtimeEventApplied(e));
          _notify();
        }
        break;
      case 'send:error':
        final tempId = e.data['tempGuid'] as String?;
        final code = e.data['code'] as String?;
        final recoverable =
            e.data['recoverable'] == true ||
            e.data['state'] == 'sent_unconfirmed' ||
            code == 'send_confirmation_timeout';
        if (tempId != null && _col.pendingByTempId(tempId) != null) {
          _col.setPendingState(
            tempId,
            recoverable
                ? LocalSendState.sentUnconfirmed
                : LocalSendState.failed,
          );
          unawaited(
            app.cache.setPendingState(
              tempId,
              recoverable
                  ? LocalSendState.sentUnconfirmed
                  : LocalSendState.failed,
            ),
          );
          if (recoverable) {
            _scheduleReload();
          }
          _notify();
        }
        break;
      case 'message:new':
      case 'message:update':
        final msg = rt.messageFromWsEvent(e);
        if (msg == null || msg.chatGuid == null) {
          unawaited(
            app.recordRealtimeFallback(
              missingChatGuid: msg != null && msg.chatGuid == null,
              malformed: msg == null,
            ),
          );
          _scheduleReload();
          break;
        }
        if (threadGuids.contains(msg.chatGuid)) {
          _col.upsertServer(msg);
          _sweepAttachmentSendBookkeeping();
          unawaited(
            app.cache
                .upsertMessage(msg.chatGuid ?? chatGuid, msg)
                .then(
                  (_) => app.markRealtimeEventApplied(e),
                  onError: (_) => app.recordRealtimeFallback(),
                ),
          );
          state = ThreadState.loaded;
          _notify();
        }
        break;
      case 'message:unsend':
        final eventChat = rt.chatGuidFromWsEvent(e);
        if (eventChat == null) {
          unawaited(app.recordRealtimeFallback(missingChatGuid: true));
          _scheduleReload();
          break;
        }
        if (threadGuids.contains(eventChat)) {
          final guid = e.data['guid'] as String?;
          final dateRetracted = _asInt(e.data['dateRetracted']);
          if (guid == null ||
              !_col.applyUnsend(guid, dateRetracted, chatGuid: eventChat)) {
            unawaited(app.recordRealtimeFallback(malformed: guid == null));
            _scheduleReload();
          } else {
            unawaited(
              app.cache
                  .applyUnsend(eventChat, guid, dateRetracted)
                  .then((_) => app.markRealtimeEventApplied(e)),
            );
            _notify();
          }
        }
        break;
      default:
        break;
    }
  }

  void _scheduleReload() {
    _reloadDebounce?.cancel();
    _reloadDebounce = Timer(const Duration(milliseconds: 400), () {
      load(showSpinner: false);
    });
  }

  @override
  void dispose() {
    app.tokenRejected.removeListener(_onAuthChanged);
    app.removeListener(_onConnectionRecovered);
    app.connectionHealthy.removeListener(_onConnectionRecovered);
    app.messagePreferences.removeListener(_onMessageVisibilityChanged);
    _disposed = true;
    _reloadDebounce?.cancel();
    _transientRetryTimer?.cancel();
    _wsSub?.cancel();
    _deltaSub?.cancel();
    for (final n in _uploadProgress.values) {
      n.dispose();
    }
    _uploadProgress.clear();
    for (final tempId in _pendingAttachmentSends.keys) {
      MediaCache.instance.unpinLocal(MessageModel.localAttachmentGuid(tempId));
    }
    _pendingAttachmentSends.clear();
    super.dispose();
  }
}

int? _asInt(Object? v) => v is num ? v.toInt() : null;
