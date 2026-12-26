import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models/connection_profile.dart';
import 'models/server_urls.dart';
import 'network/api_client.dart';
import 'network/chat_preference_sync.dart';
import 'network/message_preference_sync.dart';
import 'network/read_state_sync.dart';
import 'network/connection_candidate.dart';
import 'network/endpoint_utils.dart';
import 'network/device_identity.dart';
import 'network/notification_contact_cache.dart';
import 'network/notification_display.dart'
    show
        clearSystemNotificationState,
        clearSuppressedLinuxNotifications,
        decodeNotificationQuickReplies,
        encodeNotificationQuickReplies,
        localizedDefaultNotificationQuickReplies,
        normalizeNotificationQuickReplies,
        notificationQuickRepliesStorageKey,
        notificationQuickReplyEnabledStorageKey,
        resolveNotificationQuickReplies;
import 'platform/linux_desktop.dart';
import 'l10n/app_localizations.dart';
import 'network/push_logic.dart';
import 'network/unified_push.dart';
import 'network/refresh_coordinator.dart';
import 'network/update_check.dart';
import 'network/websocket_client.dart';
import 'storage/local_cache_store.dart';
import 'storage/media_cache.dart';
import 'storage/secure_store.dart';
import 'ui/top_banner.dart';
import '../features/chats/message_render.dart';
import '../features/chats/models/chat_summary.dart';
import '../features/chats/models/message_model.dart';
import '../features/chats/realtime_event_helpers.dart';

class _CandidateProbeResult {
  final ConnectionCandidate candidate;
  final bool ok;
  final bool credentialRejected;
  final Duration elapsed;

  const _CandidateProbeResult({
    required this.candidate,
    required this.ok,
    this.credentialRejected = false,
    required this.elapsed,
  });

  factory _CandidateProbeResult.ok(
    ConnectionCandidate candidate,
    Duration elapsed,
  ) => _CandidateProbeResult(candidate: candidate, ok: true, elapsed: elapsed);

  factory _CandidateProbeResult.failed(
    ConnectionCandidate candidate,
    Duration elapsed, {
    bool credentialRejected = false,
  }) => _CandidateProbeResult(
    candidate: candidate,
    ok: false,
    elapsed: elapsed,
    credentialRejected: credentialRejected,
  );
}

class RealtimeRefreshDiagnostics {
  String? lastAppliedEventCursor;
  DateTime? lastEventAt;
  DateTime? lastReconnectAt;
  String? lastCatchUpCursor;
  int lastCatchUpResultCount = 0;
  int eventsPatchedDirectly = 0;
  int eventsForcedReload = 0;
  int chatListEventReloads = 0;
  int droppedMissingChatGuid = 0;
  int droppedMalformedEvents = 0;
  int localDbWrites = 0;
  int reconnectCount = 0;
  String? lastReconnectReason;
}

class _NotificationAvatarPaths {
  final String? sender;
  final String? conversation;

  const _NotificationAvatarPaths({this.sender, this.conversation});
}

class ForegroundMessageAlert {
  final String chatGuid;
  final String messageGuid;
  final String title;
  final String? body;
  final String? handle;
  final String? avatarFilePath;
  final bool isGroup;
  final int? timestampMs;

  const ForegroundMessageAlert({
    required this.chatGuid,
    required this.messageGuid,
    required this.title,
    this.body,
    this.handle,
    this.avatarFilePath,
    this.isGroup = false,
    this.timestampMs,
  });
}

/// App-wide state: the active connection profile, the REST client built from
/// it, the realtime WebSocket client, and the last-fetched server endpoints.
///
/// Exposed via `provider` and used as the router's refresh listenable so route
/// guards re-evaluate when the profile is saved or cleared.
class AppController extends ChangeNotifier {
  final SecureStore store;
  final LocalCacheStore cache = LocalCacheStore();
  late final ChatPreferenceSync chatPreferences = ChatPreferenceSync(
    cache: cache,
    api: () => api,
    onChanged: () {
      if (!_chatReloadController.isClosed) _chatReloadController.add(null);
      _clearSuppressedDesktopNotifications();
      notifyListeners();
    },
  );
  late final MessagePreferenceSync messagePreferences = MessagePreferenceSync(
    cache: cache,
    api: () => api,
    onChanged: () {
      _clearSuppressedDesktopNotifications();
      notifyListeners();
    },
  );

  late final ReadStateSync readState = ReadStateSync(
    cache: cache,
    api: () => api,
    onChanged: (positions) async {
      final chats = await cache.listChats(includeHidden: true);
      final clear = clearReadNotification;
      if (clear != null) {
        for (final chat in chats) {
          if (positions.containsKey(chat.guid) &&
              (chat.lastMessageAt ?? 0) <= positions[chat.guid]!) {
            await clear(chat.guid, positions[chat.guid]!);
          }
        }
      }
      if (!_chatSeenController.isClosed) _chatSeenController.add(null);
    },
  );

  static const _customAvatarPrefix = 'custom_avatar:';
  static const inAppNotificationsStorageKey =
      'micago.in_app_notifications_enabled.v1';
  static const notificationPreviewStorageKey = 'micago.notif_preview.v1';
  static const fcmTokenStorageKey = 'micago.fcm_token.v1';
  static const developerModeStorageKey = 'micago.developer_mode.v1';
  static const autoCheckUpdatesStorageKey = 'micago.auto_check_updates.v1';
  static const lastUpdateCheckAtStorageKey = 'micago.last_update_check_at.v1';
  static const cachedUpdateResultStorageKey = 'micago.cached_update_result.v1';
  static const skippedUpdateVersionStorageKey =
      'micago.skipped_update_version.v1';
  static const Duration autoUpdateCheckInterval = Duration(hours: 24);
  static const mergedDisplayStorageKey = 'micago.merged_display.v1';
  final Map<String, String> _customAvatarPaths = {};

  /// The realtime client is long-lived; home screen listens to it directly.
  final WebSocketClient ws = WebSocketClient();

  /// C75: the connection UI is driven by ONE signal. A connection problem must
  /// persist [_connectionProblemDelay] before anything is shown, so opening the
  /// app (or a brief reconnect) never flashes a scary banner — the common
  /// "点进去还没连上就直接报错" case. Cleared the instant the link is healthy.
  final ValueNotifier<bool> connectionProblemConfirmed = ValueNotifier<bool>(
    false,
  );
  final ValueNotifier<bool> tokenRejected = ValueNotifier<bool>(false);
  static const rejectedCredentialKey = 'micago.credential_rejected.v1';
  Future<void>? _rejectionCleanup;

  /// A verified authenticated 401 is terminal for this exact credential.
  void rejectCredential(ConnectionProfile rejected) {
    if (tokenRejected.value || _profile?.token != rejected.token) return;
    tokenRejected.value = true;
    ++_selectionEpoch;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _profile = null;
    _activeCandidate = null;
    _serverReachable = false;
    _syncCursor = null;
    _mutedChats.clear();
    _syncSettings = null;
    _testContactEnabled = null;
    _routeProbes.clear();
    _probingRoutes.clear();
    _switchingRoute = null;
    _foregroundAlertGuids.clear();
    _foregroundAlertGuidOrder.clear();
    pendingOpenChat.value = null;
    _customAvatarPaths.clear();
    cache.accessAllowed = false;
    MediaCache.instance.accessAllowed = false;
    final clearMedia = MediaCache.instance.clear();
    TopBanner.blocked = true;
    TopBanner.dismiss();
    _clearConnectionProblem();
    connectionHealthy.value = false;
    _refresh.dispose();
    unawaited(_applyKeepAlive(false));
    ws.disconnect();
    _closeAllApis();
    _redeemedInvitationCode = null;
    _redeemedProfile = null;
    notifyListeners();
    _rejectionCleanup = () async {
      try {
        await store.writeValue(rejectedCredentialKey, '1');
      } catch (_) {}
      try {
        await store.clearProfile();
        await clearSystemNotificationState();
        await (onServerContactsClearRequested?.call() ?? Future<void>.value());
      } catch (_) {}
      try {
        await cache.clearAll();
      } catch (_) {}
      try {
        await clearMedia;
      } catch (_) {}
    }();
  }

  static const Duration _connectionProblemDelay = Duration(seconds: 10);
  Timer? _connectionProblemTimer;

  /// C26: whether the realtime connection is currently healthy (WS connected).
  /// The notice host clears any sticky "Reconnecting…"/offline banner the moment
  /// this flips true, so a recovered connection never leaves a stale problem
  /// banner on screen — independent of whether the one-shot derivation happened
  /// to emit a transition for the connecting→connected edge.
  final ValueNotifier<bool> connectionHealthy = ValueNotifier<bool>(false);
  bool _serverReachable = false;

  /// C20: the server's authoritative sync settings (incl. allowSmsSend),
  /// fetched on connect. The composer reads [allowSmsSend] from here — the
  /// client never guesses SMS sendability.
  Map<String, dynamic>? _syncSettings;
  bool get allowSmsSend => _syncSettings?['allowSmsSend'] == true;
  Map<String, dynamic>? get syncSettings => _syncSettings;

  ConnectionProfile? _profile;
  ApiClient? _api;
  ConnectionCandidate? _activeCandidate;
  final Map<String, RouteProbe> _routeProbes = {};
  final Set<String> _probingRoutes = {};
  String? _switchingRoute;
  int _selectionEpoch = 0;
  bool _bootstrapped = false;
  DateTime? _lastCatchUpSyncAt;
  bool _catchUpInFlight = false;
  bool _realtimeCatchingUp = false;
  final RealtimeRefreshDiagnostics realtimeDiagnostics =
      RealtimeRefreshDiagnostics();

  /// C20: owns the fallback refresh tier (reconnect backoff + poll while the
  /// socket is down). Realtime + targeted refresh stay in the controllers.
  late final RefreshCoordinator _refresh = RefreshCoordinator(
    reconnect: () => selectReachableCandidate(reason: 'reconnect'),
    checkConnection: _checkRetainedConnection,
    catchUp: (reason) => catchUp(reason: reason, minInterval: Duration.zero),
    wsStatus: () => ws.status,
  );

  AppController({required this.store}) {
    ws.addListener(_onWebSocketStatusChanged);
    // C23: when the server's connection settings change it pushes
    // connection:updated — refresh our candidates so we follow the new LAN/
    // Public URLs without the user rescanning a QR.
    _connSub = ws.events.listen((e) {
      if (tokenRejected.value) return;
      if (e.type == 'sync:rules' && e.data['rules'] is List) {
        final rules = e.data['rules'] as List;
        _mutedChats
          ..clear()
          ..addAll(
            rules
                .whereType<Map>()
                .where(
                  (rule) =>
                      rule['targetKind'] == 'chat' &&
                      rule['pushMode'] == 'muted',
                )
                .map((rule) => rule['targetValue'])
                .whereType<String>(),
          );
        notifyListeners();
      }
      if (e.type == 'sync:rules') _clearSuppressedDesktopNotifications();
      if (e.type == 'read-state:changed') {
        unawaited(readState.sync());
      }
      if (e.type == 'message-preferences:changed') {
        unawaited(messagePreferences.sync());
      }
      if (e.type == 'chat-preferences:changed') {
        unawaited(chatPreferences.sync());
      }
      if (e.type == 'contacts:updated') {
        unawaited(
          (onServerContactsSyncRequested?.call() ?? Future<void>.value())
              .catchError((Object _) {}),
        );
      }
      if (e.type == 'connection:updated') {
        unawaited(refreshServerUrls());
      } else if (e.type == 'message:new') {
        // C31: keep-alive local-notification path (no Firebase required).
        unawaited(_maybeEmitForegroundAlert(e));
        final notification = _maybeNotifyBackgroundMessage(e);
        unawaited(
          isLinuxDesktop
              ? notification.catchError((Object _) {})
              : notification,
        );
      }
    });
  }

  StreamSubscription<WsEvent>? _connSub;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Timer? _connectivityDebounceTimer;
  String? _lastConnectivitySignature;
  bool _connectivityInitStarted = false;

  void _startConnectivityMonitoring() {
    if (_disposed || _connectivityInitStarted || _connectivitySub != null) {
      return;
    }
    _connectivityInitStarted = true;
    unawaited(() async {
      try {
        final connectivity = Connectivity();
        final initial = await connectivity.checkConnectivity();
        if (_disposed) return;
        _lastConnectivitySignature = _connectivitySignature(initial);
        _connectivitySub = connectivity.onConnectivityChanged.listen(
          _onConnectivityChanged,
          onError: (Object _) {},
        );
      } catch (_) {
        // Platform channel unavailable (e.g. headless unit/widget tests).
      }
    }());
  }

  String _connectivitySignature(List<ConnectivityResult> results) {
    final active =
        results
            .where((r) => r != ConnectivityResult.none)
            .map((r) => r.name)
            .toSet()
            .toList()
          ..sort();
    return active.join(',');
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    if (_disposed || tokenRejected.value || !hasProfile) return;
    final signature = _connectivitySignature(results);
    final previous = _lastConnectivitySignature;
    _lastConnectivitySignature = signature;
    if (previous == null || signature == previous || signature.isEmpty) return;
    if (!_foreground) return;
    _connectivityDebounceTimer?.cancel();
    _connectivityDebounceTimer = Timer(const Duration(milliseconds: 600), () {
      if (_disposed || tokenRejected.value || !hasProfile || !_foreground) {
        return;
      }
      unawaited(_handleNetworkHandoff(previous, signature));
    });
  }

  Future<void> _handleNetworkHandoff(String from, String to) async {
    _logConnectionSelection('network handoff $from -> $to');
    if (ws.status == WsStatus.connected) {
      final alive = await _checkRetainedConnection();
      if (_disposed || tokenRejected.value || !hasProfile) return;
      if (alive) {
        // Still reachable, but check whether a better route (e.g. LAN/VPN vs
        // cellular public) is now preferred or whether any messages arrived.
        unawaited(catchUp(reason: 'network-handoff', minInterval: Duration.zero));
        return;
      }
    }
    if (ws.status != WsStatus.connecting) {
      await selectReachableCandidate(reason: 'network-handoff');
    }
  }

  // C31: whether the app is currently foregrounded. Drives notification dedup —
  // a realtime message that arrives while foregrounded is shown by the UI, not as
  // a system notification. The app shell updates this from lifecycle events.
  bool _foreground = true;
  bool get isForeground => _foreground;
  bool _foregroundRecovering = false;
  bool _disposed = false;
  int _foregroundGeneration = 0;
  int get foregroundGeneration => _foregroundGeneration;
  bool get isForegroundRecovering => _foregroundRecovering;

  bool isTransientGatewayError(ApiException error) =>
      error.code == 'timeout' ||
      error.code == 'network_error' ||
      error.statusCode == 502 ||
      error.statusCode == 503 ||
      error.statusCode == 504;

  bool suppressReadFailure(
    ApiException error, {
    required int requestGeneration,
  }) =>
      isTransientGatewayError(error) &&
      (!_foreground ||
          _foregroundRecovering ||
          requestGeneration != _foregroundGeneration ||
          !connectionHealthy.value);

  /// C77: the connection watchdog only counts **foreground** time.
  ///
  /// Locking the screen cuts the network and pauses/throttles Dart timers, so a
  /// watchdog that keeps counting while backgrounded fires during the lock and
  /// the "can't reach the server" dialog is already waiting when the user
  /// unlocks — even though the app reconnects fine. Going to the background
  /// therefore cancels the countdown and clears any confirmed problem;
  /// returning to the foreground restarts it from zero, giving the reconnect a
  /// full, honest 10 seconds.
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _foregroundGeneration++;
    if (!value) {
      _clearConnectionProblem();
      return;
    }
    _foregroundRecovering = true;
    _clearConnectionProblem();
  }

  final Set<String> _activeChatGuids = <String>{};
  Object? _activeChatOwner;
  bool isChatActive(String chatGuid) => _activeChatGuids.contains(chatGuid);

  void setActiveChatGuid(String? chatGuid, {Object? owner}) {
    if (chatGuid == null || chatGuid.trim().isEmpty) {
      clearActiveChatGuids(owner: owner);
      return;
    }
    _activeChatOwner = owner;
    _activeChatGuids
      ..clear()
      ..add(chatGuid);
  }

  void setActiveChatGuids(Iterable<String> chatGuids, {Object? owner}) {
    final guids = chatGuids.where((g) => g.trim().isNotEmpty).toList();
    if (guids.isEmpty) {
      clearActiveChatGuids(owner: owner);
      return;
    }
    _activeChatOwner = owner;
    _activeChatGuids
      ..clear()
      ..addAll(guids);
  }

  void clearActiveChatGuids({Object? owner}) {
    if (owner != null && !identical(_activeChatOwner, owner)) return;
    _activeChatOwner = null;
    _activeChatGuids.clear();
  }

  final Set<String> _mutedChats = <String>{};
  bool isChatMuted(String chatGuid) => _mutedChats.contains(chatGuid);
  bool areChatsMuted(Iterable<String> chatGuids) {
    final guids = chatGuids.toList(growable: false);
    return guids.isNotEmpty && guids.every(_mutedChats.contains);
  }

  bool _inAppNotificationsEnabled = false;
  bool _notificationQuickReplyEnabled = true;
  List<String>? _customNotificationQuickReplies;
  bool _linuxTrayEnabled = false;
  bool get linuxTrayEnabled => _linuxTrayEnabled;
  bool _linuxTrayBusy = false;
  bool get linuxTrayBusy => _linuxTrayBusy;

  Future<bool> setLinuxTrayEnabled(bool enabled, {bool save = true}) async {
    if (!isLinuxDesktop || linuxTrayBusy) return false;
    _linuxTrayBusy = true;
    notifyListeners();
    try {
      final strings = MicaLocalizations.current;
      await LinuxDesktop.setTrayEnabled(
        enabled,
        openLabel: strings.t('desktop.open'),
        quitLabel: strings.t('desktop.quit'),
      );
      _linuxTrayEnabled = enabled;
      if (save) {
        await store.writeValue('micago.linux.trayEnabled', enabled ? '1' : '0');
      }
      return true;
    } catch (_) {
      return false;
    } finally {
      _linuxTrayBusy = false;
      notifyListeners();
    }
  }

  bool get inAppNotificationsEnabled => _inAppNotificationsEnabled;

  Future<void> setInAppNotificationsEnabled(bool enabled) async {
    if (_inAppNotificationsEnabled == enabled) return;
    _inAppNotificationsEnabled = enabled;
    await store.writeValue(inAppNotificationsStorageKey, enabled ? '1' : '0');
    notifyListeners();
  }

  bool get notificationQuickReplyEnabled => _notificationQuickReplyEnabled;

  List<String>? get customNotificationQuickReplies =>
      _customNotificationQuickReplies == null
      ? null
      : List<String>.unmodifiable(_customNotificationQuickReplies!);

  List<String> effectiveNotificationQuickReplies(MicaLocalizations strings) =>
      resolveNotificationQuickReplies(
        _customNotificationQuickReplies,
        localizedDefaultNotificationQuickReplies(strings),
      );

  Future<void> setNotificationQuickReplyEnabled(bool enabled) async {
    if (_notificationQuickReplyEnabled == enabled) return;
    _notificationQuickReplyEnabled = enabled;
    await store.writeValue(
      notificationQuickReplyEnabledStorageKey,
      enabled ? '1' : '0',
    );
    notifyListeners();
  }

  Future<void> setCustomNotificationQuickReplies(List<String>? replies) async {
    if (replies == null) {
      _customNotificationQuickReplies = null;
      await store.deleteValue(notificationQuickRepliesStorageKey);
      notifyListeners();
      return;
    }
    final normalized = normalizeNotificationQuickReplies(replies);
    _customNotificationQuickReplies = normalized;
    await store.writeValue(
      notificationQuickRepliesStorageKey,
      encodeNotificationQuickReplies(normalized),
    );
    notifyListeners();
  }

  /// C68 (beta): per-contact "merged view" — show every iMessage route of one
  /// contact in a single thread. Keyed by MergedChat.localCustomizationKey.
  final Set<String> _mergedDisplayKeys = {};
  bool isMergedDisplayEnabled(String key) => _mergedDisplayKeys.contains(key);

  Future<void> setMergedDisplayEnabled(String key, bool enabled) async {
    if (key.isEmpty) return;
    final changed = enabled
        ? _mergedDisplayKeys.add(key)
        : _mergedDisplayKeys.remove(key);
    if (!changed) return;
    await store.writeValue(
      mergedDisplayStorageKey,
      jsonEncode(_mergedDisplayKeys.toList()),
    );
    notifyListeners();
  }

  /// C61: the "tap the version 7 times" developer-mode unlock is persisted, so
  /// the Developer mode entry in Settings survives leaving the page / app
  /// restarts until it's explicitly disabled from the About page.
  bool _developerModeEnabled = false;
  bool get developerModeEnabled => _developerModeEnabled;

  Future<void> setDeveloperModeEnabled(bool enabled) async {
    if (_developerModeEnabled == enabled) return;
    _developerModeEnabled = enabled;
    await store.writeValue(developerModeStorageKey, enabled ? '1' : '0');
    notifyListeners();
  }

  bool _autoCheckUpdatesEnabled = true;
  bool get autoCheckUpdatesEnabled => _autoCheckUpdatesEnabled;

  bool _checkingUpdate = false;
  bool get checkingUpdate => _checkingUpdate;

  UpdateCheckResult? _latestUpdateCheck;
  UpdateCheckResult? get latestUpdateCheck => _latestUpdateCheck;

  String? _skippedUpdateVersion;
  String? get skippedUpdateVersion => _skippedUpdateVersion;

  bool _updateBannerDismissedInSession = false;

  /// True when a newer release with a build for this platform is known.
  bool get hasAvailableUpdate =>
      _latestUpdateCheck?.isUpdateAvailable == true &&
      _latestUpdateCheck!.hasPlatformAsset;

  /// True when an available update has not been explicitly skipped by the user.
  bool get hasUnignoredUpdate =>
      hasAvailableUpdate &&
      _latestUpdateCheck!.latestVersion != _skippedUpdateVersion;

  /// True when the home shell should surface the non-intrusive update banner.
  bool get shouldShowUpdateBanner =>
      hasUnignoredUpdate && !_updateBannerDismissedInSession;

  Future<UpdateCheckResult>? _updateCheckInFlight;

  Future<void> setAutoCheckUpdatesEnabled(bool enabled) async {
    if (_autoCheckUpdatesEnabled == enabled) return;
    _autoCheckUpdatesEnabled = enabled;
    await store.writeValue(autoCheckUpdatesStorageKey, enabled ? '1' : '0');
    notifyListeners();
  }

  void dismissUpdateBannerForSession() {
    if (_updateBannerDismissedInSession) return;
    _updateBannerDismissedInSession = true;
    notifyListeners();
  }

  Future<void> skipUpdateVersion(String version) async {
    final normalized = version.trim();
    if (normalized.isEmpty) return;
    _skippedUpdateVersion = normalized;
    _updateBannerDismissedInSession = true;
    await store.writeValue(skippedUpdateVersionStorageKey, normalized);
    notifyListeners();
  }

  Future<void> clearSkippedUpdateVersion() async {
    if (_skippedUpdateVersion == null) return;
    _skippedUpdateVersion = null;
    await store.deleteValue(skippedUpdateVersionStorageKey);
    notifyListeners();
  }

  /// Checks GitHub releases for a newer build. Automatic checks honor the
  /// About-screen toggle and a 24-hour cooldown; manual taps always run now.
  Future<UpdateCheckResult> checkForUpdates({
    bool manual = false,
    Future<UpdateCheckResult> Function(String currentVersion)? checker,
    DateTime Function()? now,
    String? currentVersionOverride,
  }) async {
    final clock = now ?? DateTime.now;
    final runningVersion = currentVersionOverride ?? kAppVersion;
    if (_latestUpdateCheck == null) {
      final cachedRaw = await store.readValue(cachedUpdateResultStorageKey);
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        _latestUpdateCheck = UpdateCheckResult.fromJsonString(
          cachedRaw,
          runningVersion,
        );
      }
    }
    if (!manual) {
      if (!_autoCheckUpdatesEnabled) {
        return _latestUpdateCheck ?? UpdateCheckResult.unknown;
      }
      final rawLast = await store.readValue(lastUpdateCheckAtStorageKey);
      final lastMs = rawLast == null ? null : int.tryParse(rawLast);
      if (lastMs != null &&
          clock().millisecondsSinceEpoch - lastMs <
              autoUpdateCheckInterval.inMilliseconds) {
        notifyListeners();
        return _latestUpdateCheck ?? UpdateCheckResult.unknown;
      }
    }
    if (_updateCheckInFlight != null) return _updateCheckInFlight!;
    _checkingUpdate = true;
    notifyListeners();
    final future = () async {
      try {
        final previousVersion = _latestUpdateCheck?.latestVersion;
        final result = await (checker ?? checkForUpdate)(runningVersion);
        if (manual ||
            result.status != UpdateCheckStatus.unknown ||
            _latestUpdateCheck == null) {
          _latestUpdateCheck = result;
        }
        if (result.status != UpdateCheckStatus.unknown) {
          await store.writeValue(
            lastUpdateCheckAtStorageKey,
            clock().millisecondsSinceEpoch.toString(),
          );
          await store.writeValue(
            cachedUpdateResultStorageKey,
            result.toJsonString(),
          );
          if (result.isUpdateAvailable &&
              result.latestVersion != previousVersion &&
              result.latestVersion != _skippedUpdateVersion) {
            _updateBannerDismissedInSession = false;
          }
        }
        return result;
      } finally {
        _checkingUpdate = false;
        _updateCheckInFlight = null;
        notifyListeners();
      }
    }();
    _updateCheckInFlight = future;
    return future;
  }

  final StreamController<ForegroundMessageAlert> _foregroundAlertController =
      StreamController<ForegroundMessageAlert>.broadcast();

  Stream<ForegroundMessageAlert> get foregroundMessageAlerts =>
      _foregroundAlertController.stream;

  final Set<String> _foregroundAlertGuids = <String>{};
  final List<String> _foregroundAlertGuidOrder = <String>[];

  void _clearSuppressedDesktopNotifications() {
    if (!isLinuxDesktop) return;
    unawaited(
      clearSuppressedLinuxNotifications(
        (chat, message) =>
            isChatMuted(chat) ||
            chatPreferences.isHidden(chat) ||
            messagePreferences.isHidden('$chat\u001f$message') ||
            messagePreferences.isHidden(message),
      ).catchError((Object _) {}),
    );
  }

  Future<void> setChatsMuted(Iterable<String> chatGuids, bool muted) async {
    final guids = chatGuids
        .map((guid) => guid.trim())
        .where((guid) => guid.isNotEmpty)
        .toSet();
    if (guids.isEmpty) return;
    final api = _api;
    if (api == null) {
      throw const ApiException(
        code: 'not_connected',
        message: 'Connect to the Mac to change conversation notifications.',
      );
    }
    await api.setChatsMuted(guids, muted);
    if (!identical(api, _api)) return;
    for (final guid in guids) {
      if (muted) {
        _mutedChats.add(guid);
      } else {
        _mutedChats.remove(guid);
      }
    }
    _clearSuppressedDesktopNotifications();
    notifyListeners();
  }

  /// Incremented whenever local pin flags change (e.g. from the chat list or
  /// thread details screen) so open chat lists reload smoothly from SQLite.
  final ValueNotifier<int> pinnedChatsVersion = ValueNotifier<int>(0);

  Future<void> setChatsPinned(Iterable<String> chatGuids, bool pinned) async {
    final guids = chatGuids
        .map((guid) => guid.trim())
        .where((guid) => guid.isNotEmpty)
        .toSet();
    if (guids.isEmpty) return;
    for (final guid in guids) {
      await cache.setChatPinned(guid, pinned);
    }
    pinnedChatsVersion.value++;
    notifyListeners();
  }

  /// Called by the app shell on foreground resume (lightweight refresh).
  Future<bool> _checkRetainedConnection() async {
    final client = api;
    if (client == null) return false;
    try {
      await client.authCheck();
      return identical(client, api);
    } on ApiException {
      return false;
    }
  }

  void onResume({bool wasBackgrounded = true}) {
    if (!hasProfile) return;
    final generation = _foregroundGeneration;
    _foregroundRecovering = true;
    _clearConnectionProblem();
    unawaited(() async {
      try {
        if (await store.readValue(rejectedCredentialKey) == '1') {
          if (_profile case final profile?) rejectCredential(profile);
          return;
        }
        await _refresh.onResume(wasBackgrounded: wasBackgrounded);
      } catch (_) {
        // The foreground watchdog owns connectivity notices.
      } finally {
        if (!_disposed && generation == _foregroundGeneration) {
          _foregroundRecovering = false;
          _updateConnectionHealth();
          notifyListeners();
        }
      }
    }());
  }

  ConnectionProfile? get profile => tokenRejected.value ? null : _profile;
  ApiClient? get api => tokenRejected.value ? null : _api;
  ConnectionCandidate? get activeCandidate => _activeCandidate;

  /// Routes in a stable order for Settings (the chosen route is not moved).
  List<ConnectionCandidate> get routeOptions {
    final profile = _profile;
    return profile == null
        ? const []
        : connectionCandidatesForProfile(profile, pinFirst: false);
  }

  /// Route a manual switch is currently connecting to.
  String? get switchingRoute => _switchingRoute;

  bool isProbingRoute(String baseUrl) => _probingRoutes.contains(baseUrl);

  /// Latest reachability check per route base URL.
  Map<String, RouteProbe> get routeProbes => Map.unmodifiable(_routeProbes);
  List<ConnectionCandidate> get connectionCandidates =>
      _profile == null ? const [] : connectionCandidatesForProfile(_profile!);
  bool get hasProfile =>
      !tokenRejected.value && (_profile?.isComplete ?? false);
  bool get bootstrapped => _bootstrapped;
  bool get realtimeCatchingUp => _realtimeCatchingUp;
  String? customAvatarPathFor(String key) => _customAvatarPaths[key];

  Future<String?> shareTargetAvatarPath({
    required String customizationKey,
    String? handle,
    String? title,
  }) async {
    final custom = await _existingCustomAvatarPath(customizationKey);
    if (custom != null) return custom;
    try {
      final bytes = await contactAvatarResolver?.call(handle);
      if (bytes != null && bytes.isNotEmpty) {
        return await _writeAvatarFile(
          handle ?? title ?? customizationKey,
          bytes,
        );
      }
    } catch (_) {
      // Best-effort enhancement; share targets can fall back to the app icon.
    }
    return null;
  }

  /// Loads any persisted profile at startup.
  Future<void> bootstrap() async {
    try {
      await _bootstrapStep(
        'cache.open',
        cache.open,
        timeout: const Duration(seconds: 4),
      );
      await chatPreferences.initialize();
      await messagePreferences.initialize();
      // C63: arm the persistent media disk cache (photos/videos/previews);
      // until/unless this resolves, media falls back to memory+network.
      await _bootstrapStep(
        'media cache init',
        MediaCache.instance.init,
        timeout: const Duration(seconds: 3),
      );
      await _bootstrapStep(
        'load realtime diagnostics',
        _loadRealtimeDiagnostics,
        timeout: const Duration(seconds: 2),
      );
      await _bootstrapStep('load profile', () async {
        if (await store.readValue(rejectedCredentialKey) == '1') {
          tokenRejected.value = true;
          cache.accessAllowed = false;
          MediaCache.instance.accessAllowed = false;
          TopBanner.blocked = true;
          return;
        }
        _profile = await store.loadProfile();
        if (_profile != null && _profile!.deviceId.isEmpty) {
          _profile = null;
          await store.clearProfile();
        }
      }, timeout: const Duration(seconds: 35));
      await _bootstrapStep(
        'load notification preferences',
        _loadNotificationPreferences,
        timeout: const Duration(seconds: 10),
      );
      await _bootstrapStep(
        'load custom avatars',
        _loadCustomAvatars,
        timeout: const Duration(seconds: 4),
      );
      if (_profile != null) {
        _activeCandidate = connectionCandidatesForProfile(
          _profile!,
        ).firstOrNull;
        _logConnectionSelection(
          'bootstrap profile mode=${_profile!.mode.name}',
        );
        _logConnectionSelection(
          'candidates: ${connectionCandidates.join(' | ')}',
        );
      }
      _rebuildApi();
      // C29: restore the keep-alive setting (and re-arm the service if it was on).
      await _bootstrapStep(
        'load keep alive',
        _loadKeepAlive,
        timeout: const Duration(seconds: 10),
      );
    } finally {
      _bootstrapped = true;
      notifyListeners();
    }
  }

  /// Reload storage-backed settings and the server-issued device credential.
  Future<void> reloadAfterRestore() async {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _syncCursor = null;
    _mutedChats.clear();
    await _loadNotificationPreferences();
    await _loadCustomAvatars();
    await _loadKeepAlive();
    _profile = await store.loadProfile();
    _serverReachable = false;
    if (_profile != null && _profile!.deviceId.isEmpty) {
      _profile = null;
      await store.clearProfile();
    }
    _activeCandidate = _profile == null
        ? null
        : connectionCandidatesForProfile(_profile!).firstOrNull;
    _rebuildApi();
    notifyListeners();
    if (_profile != null) {
      unawaited(selectReachableCandidate(reason: 'restore'));
    }
  }

  Future<void> _bootstrapStep(
    String name,
    Future<void> Function() run, {
    required Duration timeout,
  }) async {
    try {
      await run().timeout(timeout);
    } on TimeoutException {
      debugPrint('[Startup] AppController $name timed out');
    } catch (error, stack) {
      debugPrint('[Startup] AppController $name failed: $error');
      debugPrintStack(stackTrace: stack);
    }
  }

  Future<void> _refreshMutedChatsFromServer() async {
    final api = this.api;
    if (api == null) return;
    try {
      final muted = await api.getMutedChatGuids();
      if (tokenRejected.value || !identical(api, this.api)) return;
      _mutedChats
        ..clear()
        ..addAll(muted);
      notifyListeners();
    } on ApiException catch (error) {
      debugPrint(
        'MicaGo mute refresh failed: ${error.code} (${error.statusCode})',
      );
    }
  }

  Future<void> _loadNotificationPreferences() async {
    if (isLinuxDesktop) {
      _linuxTrayEnabled =
          await store.readValue('micago.linux.trayEnabled') == '1';
    }
    _inAppNotificationsEnabled =
        await store.readValue(inAppNotificationsStorageKey) == '1';
    _notificationQuickReplyEnabled =
        await store.readValue(notificationQuickReplyEnabledStorageKey) != '0';
    _customNotificationQuickReplies = decodeNotificationQuickReplies(
      await store.readValue(notificationQuickRepliesStorageKey),
    );
    final savedPreview = (await store.readValue(notificationPreviewStorageKey))
        ?.trim();
    if (savedPreview == 'none' ||
        savedPreview == 'sender' ||
        savedPreview == 'sender_and_text') {
      _notificationPreview = savedPreview!;
    }
    await _restorePersistedPushState();
    // Piggybacks on this small-prefs load step (bootstrap + restore-reload).
    _developerModeEnabled =
        await store.readValue(developerModeStorageKey) == '1';
    _autoCheckUpdatesEnabled =
        await store.readValue(autoCheckUpdatesStorageKey) != '0';
    final skipped = await store.readValue(skippedUpdateVersionStorageKey);
    if (skipped != null &&
        skipped.trim().isNotEmpty &&
        isNewerVersion(skipped, kAppVersion)) {
      _skippedUpdateVersion = skipped.trim();
    } else {
      _skippedUpdateVersion = null;
    }
    final cachedUpdateRaw = await store.readValue(cachedUpdateResultStorageKey);
    if (cachedUpdateRaw != null && cachedUpdateRaw.isNotEmpty) {
      _latestUpdateCheck = UpdateCheckResult.fromJsonString(
        cachedUpdateRaw,
        kAppVersion,
      );
    }
    _mergedDisplayKeys.clear();
    try {
      final raw = await store.readValue(mergedDisplayStorageKey);
      if (raw != null && raw.isNotEmpty) {
        _mergedDisplayKeys.addAll(
          (jsonDecode(raw) as List).whereType<String>(),
        );
      }
    } catch (_) {}
  }

  /// Persists [profile] and activates it as the live connection.
  String? _redeemedInvitationCode;
  ConnectionProfile? _redeemedProfile;

  Future<void> saveAndActivate(
    ConnectionProfile profile, {
    Future<bool> Function()? confirmCompatibility,
  }) async {
    await store.prepareCredentialStorage(
      confirmCompatibility: confirmCompatibility,
    );
    final invitation = profile.pairingCode;
    if (invitation != null) {
      if (_redeemedInvitationCode == invitation && _redeemedProfile != null) {
        profile = _redeemedProfile!;
      } else {
        profile = await redeemPairingProfile(profile);
        // Keep this only in memory until secure persistence succeeds. Retrying
        // a slow/failed Keystore write must not redeem a single-use code twice.
        _redeemedInvitationCode = invitation;
        _redeemedProfile = profile;
      }
    }
    await _rejectionCleanup;
    if (tokenRejected.value) {
      cache.accessAllowed = true;
      try {
        await cache.clearAll();
      } finally {
        cache.accessAllowed = false;
      }
    }
    await store.saveProfile(profile);
    await store.writeValue(rejectedCredentialKey, '0');
    cache.accessAllowed = true;
    MediaCache.instance.accessAllowed = true;
    TopBanner.blocked = false;
    tokenRejected.value = false;
    if (_keepAliveEnabled) unawaited(_applyKeepAlive(true));
    _rejectionCleanup = null;
    _redeemedInvitationCode = null;
    _redeemedProfile = null;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _syncCursor = null;
    _profile = profile;
    _serverReachable = false;
    _activeCandidate = null;
    _logConnectionSelection('save profile mode=${profile.mode.name}');
    _logConnectionSelection(
      'candidates: ${connectionCandidatesForProfile(profile).join(' | ')}',
    );
    _rebuildApi();
    // C29b: pairing is a user-visible connect — arm the 10s cannot-connect error.
    notifyListeners();
    unawaited(selectReachableCandidate(reason: 'profile'));
  }

  @visibleForTesting
  Future<ConnectionProfile> redeemPairingProfile(
    ConnectionProfile profile,
  ) async {
    ConnectionCandidate? selected;
    final routes = await _orderedCandidatesForCurrentNetwork(
      profile,
      connectionCandidatesForProfile(profile),
    );
    for (final candidate in routes) {
      final probe = ApiClient(
        baseUrl: candidate.baseUrl,
        token: '',
        tlsFingerprint: profile.pinFor(candidate.baseUrl),
        timeout: const Duration(seconds: 4),
      );
      try {
        if (await probe.health()) {
          selected = candidate;
          break;
        }
      } catch (_) {
      } finally {
        probe.close();
      }
    }
    if (selected == null) {
      throw StateError('No secure endpoint could be reached.');
    }
    final probe = ApiClient(
      baseUrl: selected.baseUrl,
      token: '',
      tlsFingerprint: profile.pinFor(selected.baseUrl),
    );
    try {
      final result = await probe.redeemPairingCode(profile.pairingCode!);
      final token = result['token'] as String;
      final device = result['deviceId'] as String;
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token) || device.isEmpty) {
        throw StateError('Invalid device credential response.');
      }
      profile = profile.copyWith(
        baseUrl: selected.baseUrl,
        wsUrlOverride: selected.wsUrl,
        selectedBaseUrl: selected.baseUrl,
        token: result['token'] as String,
        deviceId: result['deviceId'] as String,
        pairingCode: null,
      );
    } finally {
      probe.close();
    }
    return profile;
  }

  /// Fetches `GET /api/server/urls` using the active client.
  Future<void> refreshServerUrls() async {
    final api = this.api;
    final expectedProfile = _profile;
    if (api == null || expectedProfile == null) return;
    final urls = await api.getServerUrls();
    if (tokenRejected.value ||
        !identical(api, this.api) ||
        _profile == null ||
        _profile!.token != expectedProfile.token) {
      return;
    }
    await _persistEndpointCandidates(urls, expectedToken: expectedProfile.token);
    if (tokenRejected.value ||
        _profile == null ||
        _profile!.token != expectedProfile.token) {
      return;
    }
    notifyListeners();
    unawaited(_registerDeviceIfPossible());
  }

  Future<void> _persistEndpointCandidates(
    ServerUrls urls, {
    String? expectedToken,
  }) async {
    final profile = _profile;
    if (tokenRejected.value ||
        profile == null ||
        (expectedToken != null && profile.token != expectedToken)) {
      return;
    }
    // C23: skip the rebuild churn when the server's connection config is
    // unchanged (same revision) and we already have candidates stored.
    if (urls.connectionRevision.isNotEmpty &&
        urls.connectionRevision == profile.configRevision &&
        (profile.lanRoutes.isNotEmpty || profile.publicBaseUrl != null)) {
      return;
    }
    final currentLanBases = {
      for (final r in profile.lanRoutes) normalizeBaseUrl(r.baseUrl),
    };
    final serverUsesVisibilityFlags = urls.lan.any(
      (e) => e.hasVisibilityFlags || e.hidden || !e.enabled,
    );
    // C26: keep every visible LAN route. Older servers do not expose the
    // Companion's "hidden LAN" list, so once a client has a filtered LAN set
    // from pairing, do not re-add extra LAN endpoints from /api/server/urls.
    final lanRoutes = [
      for (final e in urls.lan)
        if (e.baseUrl.trim().isNotEmpty &&
            e.isVisible &&
            (profile.deviceId.isEmpty ||
                isSecureEndpointPair(e.baseUrl, e.wsUrl)) &&
            (serverUsesVisibilityFlags ||
                currentLanBases.isEmpty ||
                currentLanBases.contains(normalizeBaseUrl(e.baseUrl))))
          EndpointRef(
            baseUrl: normalizeBaseUrl(e.baseUrl),
            wsUrl: e.wsUrl,
            vpn: e.vpn,
          ),
    ];
    // C75: an empty LAN result is "the server didn't report any right now"
    // (Mac's Wi-Fi still coming up after wake, interface switch, or a query
    // through the public tunnel) — NOT "the user deleted them". Writing the
    // empty set through wiped the stored LAN routes, which is why LAN
    // occasionally vanished from the route list. Keep the last known routes
    // unless the server explicitly marks them hidden/disabled.
    final effectiveLanRoutes = resolvePersistedLanRoutes(
      reported: lanRoutes,
      previous: profile.lanRoutes,
      serverUsesVisibilityFlags: serverUsesVisibilityFlags,
    );
    final pub =
        urls.public?.enabled == true &&
            (profile.deviceId.isEmpty ||
                isSecureEndpointPair(urls.public!.baseUrl, urls.public!.wsUrl))
        ? urls.public
        : null;
    // C26: a manual route pin must survive refresh. Keep the selection if its
    // URL still exists in the new candidate set; otherwise drop it (auto).
    final usableUrls = {
      for (final r in effectiveLanRoutes) normalizeBaseUrl(r.baseUrl),
      if (pub != null) normalizeBaseUrl(pub.baseUrl),
    };
    final keptSelection =
        (profile.selectedBaseUrl != null &&
            usableUrls.contains(normalizeBaseUrl(profile.selectedBaseUrl!)))
        ? profile.selectedBaseUrl
        : null;
    final next = ConnectionProfile(
      baseUrl: profile.baseUrl,
      token: profile.token,
      tlsFingerprint: profile.tlsFingerprint,
      deviceId: profile.deviceId,
      wsUrlOverride: profile.wsUrlOverride,
      lanRoutes: effectiveLanRoutes.isNotEmpty ? effectiveLanRoutes : null,
      selectedBaseUrl: keptSelection,
      publicBaseUrl: pub?.baseUrl,
      publicWsUrl: pub?.wsUrl,
      mode: profile.mode,
      configRevision: urls.connectionRevision,
    );
    _profile = next;
    // Keep the active candidate if it still exists; only reset when it's gone so
    // the displayed/used endpoint doesn't silently jump on a routine refresh.
    final active = _activeCandidate;
    if (active != null &&
        !usableUrls.contains(normalizeBaseUrl(active.baseUrl))) {
      _activeCandidate = null;
    }
    if (tokenRejected.value ||
        _profile == null ||
        _profile!.token != profile.token) {
      return;
    }
    await store.saveProfile(next);
    if (tokenRejected.value ||
        _profile == null ||
        _profile!.token != profile.token) {
      return;
    }
    _rebuildApi();
  }

  /// C85: switch to [baseUrl] now and keep using it until it drops — then
  /// [selectReachableCandidate] falls back and selection is automatic again.
  /// The current route keeps serving until the new one is confirmed.
  Future<RouteSwitchResult> selectRoute(String baseUrl) async {
    final profile = _profile;
    if (profile == null) return RouteSwitchResult.unreachable;
    final normalized = normalizeBaseUrl(baseUrl);
    final next = profile.copyWith(selectedBaseUrl: normalized);
    _profile = next;
    _switchingRoute = normalized;
    _logConnectionSelection('manual route selected: $normalized');
    notifyListeners();
    try {
      await store.saveProfile(next);
      final run = selectReachableCandidate(reason: 'manual-route');
      final epoch = _selectionEpoch;
      final ok = await run;
      if (epoch != _selectionEpoch) return RouteSwitchResult.superseded;
      if (!ok) return RouteSwitchResult.unreachable;
      return _activeCandidate?.baseUrl == normalized
          ? RouteSwitchResult.switched
          : RouteSwitchResult.fellBack;
    } finally {
      if (_switchingRoute == normalized) {
        _switchingRoute = null;
        notifyListeners();
      }
    }
  }

  /// Checks every route in parallel so Settings can show availability and
  /// latency. Does not change the active route.
  Future<void> probeAllRoutes() async {
    final profile = _profile;
    if (profile == null) return;
    await Future.wait([
      for (final candidate in connectionCandidatesForProfile(profile))
        _probeCandidate(profile, candidate),
    ]);
  }

  void _recordRouteProbe(
    ConnectionCandidate candidate, {
    required bool reachable,
    Duration? latency,
  }) {
    _probingRoutes.remove(candidate.baseUrl);
    _routeProbes[candidate.baseUrl] = RouteProbe(
      reachable: reachable,
      latency: latency,
      checkedAt: DateTime.now(),
    );
    notifyListeners();
  }

  /// Opens the realtime WebSocket using the active profile.
  void connectWebSocket() {
    final profile = _profile;
    if (profile == null) return;
    final candidate =
        _activeCandidate ?? connectionCandidatesForProfile(profile).firstOrNull;
    if (candidate == null) return;
    _activeCandidate = candidate;
    _logConnectionSelection(
      'WS connect ${candidate.label}: ${candidate.wsUrl}',
    );
    final platform = serverPlatformFor(defaultTargetPlatform, isWeb: kIsWeb);
    ws.connect(
      candidate.wsUrl,
      profile.token,
      tlsFingerprint: profile.pinFor(candidate.baseUrl),
      metadata: {
        'clientType': 'flutter',
        'platform': platform,
        'appVersion': kAppVersion,
        'name': platform == 'unknown'
            ? 'micaGO Flutter'
            : 'micaGO ${platform[0].toUpperCase()}${platform.substring(1)}',
      },
    );
  }

  /// Foreground startup/resume entry point: test candidates first, then connect.
  /// During the first attempt we suppress scary offline banners unless the attempt
  /// actually fails.
  Future<bool> connectForeground({required String reason}) {
    if (!hasProfile) return Future.value(false);
    _startConnectivityMonitoring();
    return selectReachableCandidate(reason: reason);
  }

  /// Manual retry from the cannot-connect dialog.
  Future<bool> retryInitialConnect() => connectForeground(reason: 'retry');

  /// Connects through the best reachable route (C85).
  ///
  /// A route the user switched to (`selectedBaseUrl`) is tried on its own
  /// first and kept while it connects. When it can't be reached and another
  /// route connects instead, that choice is dropped so selection is automatic
  /// again. Only the newest run may activate a route, so a reconnect that
  /// started earlier can't undo a manual switch.
  Future<bool> selectReachableCandidate({
    required String reason,
    ConnectionCandidateKind? skipKind,
  }) async {
    final profile = _profile;
    if (profile == null) return false;
    final epoch = ++_selectionEpoch;
    final allCandidates = connectionCandidatesForProfile(
      profile,
      pinFirst: false,
    );
    final chosenUrl = profile.selectedBaseUrl?.trim().isNotEmpty == true
        ? normalizeBaseUrl(profile.selectedBaseUrl!)
        : null;
    final chosen = allCandidates
        .where((c) => c.baseUrl == chosenUrl && c.kind != skipKind)
        .firstOrNull;
    _logConnectionSelection(
      'select candidate reason=$reason mode=${profile.mode.name} '
      'chosen=${chosen?.baseUrl ?? 'auto'}',
    );
    _logConnectionSelection('all candidates: ${allCandidates.join(' | ')}');

    final singleCandidate = allCandidates.length == 1;
    final failures = <_CandidateProbeResult>[];
    if (chosen != null) {
      final result = await _probeCandidate(
        profile,
        chosen,
        singleCandidate: singleCandidate,
      );
      failures.add(result);
      if (epoch != _selectionEpoch) return false;
      if (result.ok) {
        _activateReachableCandidate(chosen, reason);
        return true;
      }
      _logConnectionSelection('chosen route unreachable; trying the others');
    }

    final filtered = allCandidates
        .where((c) => c.kind != skipKind && c.baseUrl != chosen?.baseUrl)
        .toList(growable: false);
    final candidates = await _orderedCandidatesForCurrentNetwork(
      profile,
      filtered,
    );
    if (epoch != _selectionEpoch) return false;
    if (skipKind != null || !_sameCandidateOrder(filtered, candidates)) {
      _logConnectionSelection('trying candidates: ${candidates.join(' | ')}');
    }

    var i = 0;
    while (i < candidates.length) {
      final candidate = candidates[i];
      final _CandidateProbeResult result;
      if (candidate.kind == ConnectionCandidateKind.lan) {
        final lanRun = <ConnectionCandidate>[];
        while (i < candidates.length &&
            candidates[i].kind == ConnectionCandidateKind.lan) {
          lanRun.add(candidates[i]);
          i++;
        }
        result = lanRun.length > 1
            ? await _probeLanRun(profile, lanRun)
            : await _probeCandidate(
                profile,
                lanRun.single,
                singleCandidate: singleCandidate,
              );
      } else {
        result = await _probeCandidate(
          profile,
          candidate,
          singleCandidate: singleCandidate,
        );
        i++;
      }
      if (epoch != _selectionEpoch ||
          tokenRejected.value ||
          _profile?.token != profile.token) {
        return false;
      }
      failures.add(result);
      if (result.ok) {
        _dropChosenRoute(chosen, expectedToken: profile.token);
        _activateReachableCandidate(result.candidate, reason);
        return true;
      }
    }
    if (skipKind == null &&
        failures.isNotEmpty &&
        failures.every((result) => result.credentialRejected)) {
      rejectCredential(profile);
      return false;
    }
    _logConnectionSelection('no reachable candidate');
    _serverReachable = false;
    _updateConnectionHealth();
    notifyListeners();
    return false;
  }

  /// C85: the route the user switched to could not be reached and another
  /// route connected, so selection goes back to automatic.
  void _dropChosenRoute(
    ConnectionCandidate? chosen, {
    String? expectedToken,
  }) {
    final profile = _profile;
    final selected = profile?.selectedBaseUrl;
    if (chosen == null ||
        profile == null ||
        selected == null ||
        tokenRejected.value ||
        (expectedToken != null && profile.token != expectedToken)) {
      return;
    }
    if (normalizeBaseUrl(selected) != chosen.baseUrl) return;
    final next = profile.copyWith(selectedBaseUrl: null);
    _profile = next;
    unawaited(store.saveProfile(next));
    _logConnectionSelection(
      'chosen route ${chosen.baseUrl} dropped; automatic',
    );
  }

  Future<List<ConnectionCandidate>> _orderedCandidatesForCurrentNetwork(
    ConnectionProfile profile,
    List<ConnectionCandidate> candidates,
  ) async {
    if (profile.mode != ConnectionMode.auto &&
        profile.mode != ConnectionMode.lanFirst) {
      return candidates;
    }
    if (candidates.length < 2 || !await _isLikelyCellularNetwork()) {
      return candidates;
    }
    return cellularCandidates(candidates);
  }

  Future<bool> _isLikelyCellularNetwork() async {
    try {
      final results = await Connectivity().checkConnectivity();
      return results.contains(ConnectivityResult.mobile) &&
          !results.contains(ConnectivityResult.wifi) &&
          !results.contains(ConnectivityResult.ethernet);
    } catch (error) {
      _logConnectionSelection('connectivity check failed: $error');
      return false;
    }
  }

  bool _sameCandidateOrder(
    List<ConnectionCandidate> a,
    List<ConnectionCandidate> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].baseUrl != b[i].baseUrl || a[i].kind != b[i].kind) return false;
    }
    return true;
  }

  Future<_CandidateProbeResult> _probeLanRun(
    ConnectionProfile profile,
    List<ConnectionCandidate> candidates,
  ) async {
    _logConnectionSelection(
      'checking ${candidates.length} LAN candidates in parallel',
    );
    final results = await Future.wait([
      for (final candidate in candidates) _probeCandidate(profile, candidate),
    ]);
    final reachable = results.where((r) => r.ok).toList()
      ..sort((a, b) => a.elapsed.compareTo(b.elapsed));
    if (reachable.isNotEmpty) {
      final fastest = reachable.first;
      _logConnectionSelection(
        'fastest LAN ${fastest.candidate.baseUrl} '
        '${fastest.elapsed.inMilliseconds}ms',
      );
      return fastest;
    }
    return _CandidateProbeResult.failed(
      candidates.first,
      Duration.zero,
      credentialRejected: results.every((result) => result.credentialRejected),
    );
  }

  Future<_CandidateProbeResult> _probeCandidate(
    ConnectionProfile profile,
    ConnectionCandidate candidate, {
    bool singleCandidate = false,
  }) async {
    _logConnectionSelection(
      'checking ${candidate.label}: ${candidate.baseUrl}',
    );
    _probingRoutes.add(candidate.baseUrl);
    if (!_disposed) notifyListeners();
    final elapsed = Stopwatch()..start();
    // Direct LAN fails fast (4s) when another route exists, while public
    // tunnels, VPNs, and single-route setups allow 8s for high-latency cellular.
    final probeTimeout =
        (candidate.kind != ConnectionCandidateKind.lan ||
            candidate.vpn == true ||
            singleCandidate)
        ? const Duration(seconds: 8)
        : const Duration(seconds: 4);
    final client = ApiClient(
      baseUrl: candidate.baseUrl,
      token: profile.token,
      tlsFingerprint: profile.pinFor(candidate.baseUrl),
      timeout: probeTimeout,
    );
    try {
      final healthy = await client.health();
      if (healthy) {
        await client.authCheck();
        elapsed.stop();
        _logConnectionSelection(
          '${candidate.label} health=true auth=true '
          '${elapsed.elapsedMilliseconds}ms',
        );
        if (!_disposed) {
          _recordRouteProbe(candidate, reachable: true, latency: elapsed.elapsed);
        }
        return _CandidateProbeResult.ok(candidate, elapsed.elapsed);
      }
      elapsed.stop();
      _logConnectionSelection('${candidate.label} health=false');
      if (!_disposed) {
        _recordRouteProbe(candidate, reachable: false);
      }
      return _CandidateProbeResult.failed(candidate, elapsed.elapsed);
    } catch (error) {
      elapsed.stop();
      _logConnectionSelection('${candidate.label} failed: $error');
      if (!_disposed) {
        _recordRouteProbe(candidate, reachable: false);
      }
      return _CandidateProbeResult.failed(
        candidate,
        elapsed.elapsed,
        credentialRejected:
            error is ApiException && error.code == 'unauthorized',
      );
    } finally {
      client.close();
      _probingRoutes.remove(candidate.baseUrl);
    }
  }

  void _activateReachableCandidate(
    ConnectionCandidate candidate,
    String reason,
  ) {
    _activeCandidate = candidate;
    _serverReachable = true;
    _logConnectionSelection('selected ${candidate.label}');
    _rebuildApi();
    // C29b: reached the server → clear any pending cannot-connect error.
    _clearConnectionProblem();
    // C29: register this device as soon as the server is reachable over REST —
    // not only when the WebSocket connects.
    unawaited(_registerDeviceIfPossible());
    unawaited(_refreshMutedChatsFromServer());
    unawaited(refreshNotificationConfig());
    _updateConnectionHealth();
    notifyListeners();
    connectWebSocket();
    unawaited(catchUp(reason: reason, minInterval: Duration.zero));
  }

  bool _catchUpRerunQueued = false;
  bool _catchUpRerunForce = false;
  String? _catchUpRerunReason;

  Future<void> catchUp({
    required String reason,
    Duration minInterval = const Duration(seconds: 4),
  }) async {
    if (_disposed || tokenRejected.value) return;
    final api = _api;
    if (api == null) return;
    if (_catchUpInFlight) {
      // Never drop a post-reconnect or notification-tap catchUp behind an
      // older slow/failing run: coalesce and re-execute once the in-flight pass
      // finishes.
      _catchUpRerunQueued = true;
      if (minInterval == Duration.zero) _catchUpRerunForce = true;
      _catchUpRerunReason = reason;
      return;
    }
    final last = _lastCatchUpSyncAt;
    if (last != null && DateTime.now().difference(last) < minInterval) {
      return;
    }
    _catchUpInFlight = true;
    try {
      // C21: pull delta FIRST in its own isolated step. Push notifications are
      // only dispatched after relay.db already has the message, so delta must
      // never be blocked or skipped if preferences, read-state, or /sync/now
      // time out or return 502/504 on poor networks.
      final firstDeltaOk = await _runDeltaSyncInternal(reason: reason);
      if (_disposed || tokenRejected.value || !identical(api, _api)) {
        if (!_disposed && !tokenRejected.value && _api != null) {
          _catchUpRerunQueued = true;
          _catchUpRerunForce = true;
          _catchUpRerunReason = '$reason:api-changed';
        }
        return;
      }

      // Run preference/read-state/contact syncs independently so a transient
      // failure in one never aborts the rest of catch-up.
      await Future.wait<void>([
        chatPreferences.sync().catchError((Object _) {}),
        messagePreferences.sync().catchError((Object _) {}),
        readState.sync().catchError((Object _) {}),
        (onServerContactsSyncRequested?.call() ?? Future<void>.value())
            .catchError((Object _) {}),
      ]);
      if (_disposed || tokenRejected.value || !identical(api, _api)) return;

      var postSyncDeltaOk = firstDeltaOk;
      try {
        final cursor = realtimeDiagnostics.lastAppliedEventCursor;
        realtimeDiagnostics.lastCatchUpCursor = cursor;
        await cache.writeMetadata('last_catch_up_cursor', cursor ?? '');
        final count = await api.syncNow();
        if (_disposed || tokenRejected.value || !identical(api, _api)) return;
        realtimeDiagnostics.lastCatchUpResultCount = count;
        await cache.writeMetadata('last_catch_up_result_count', '$count');
        if (count > 0 || !firstDeltaOk) {
          postSyncDeltaOk = await _runDeltaSyncInternal(
            reason: '$reason:post-sync',
          );
        }
      } catch (_) {
        // /api/sync/now is best-effort; delta already ran above.
      }

      if (postSyncDeltaOk && !_disposed && !tokenRejected.value) {
        _lastCatchUpSyncAt = DateTime.now();
        await cache.writeMetadata(
          'last_catch_up_time',
          _lastCatchUpSyncAt!.millisecondsSinceEpoch.toString(),
        );
        if (!_disposed) notifyListeners();
      }
    } catch (_) {
      // Foreground catch-up is opportunistic; normal REST loads still surface
      // actionable errors in the views that requested data.
    } finally {
      _catchUpInFlight = false;
      if (_catchUpRerunQueued &&
          !_disposed &&
          !tokenRejected.value &&
          _api != null) {
        final nextReason = _catchUpRerunReason ?? reason;
        final force = _catchUpRerunForce;
        _catchUpRerunQueued = false;
        _catchUpRerunForce = false;
        _catchUpRerunReason = null;
        unawaited(
          catchUp(
            reason: nextReason,
            minInterval: force ? Duration.zero : const Duration(seconds: 4),
          ),
        );
      }
    }
  }

  // --- C21 delta cursor sync (correctness path) --------------------------------

  int? _syncCursor; // persistent; -1/null seeds to "now" on first run
  bool _deltaInFlight = false;
  bool _deltaRerunQueued = false;
  String? _deltaRerunReason;
  Timer? _deltaRetryTimer;
  int _deltaRetryAttempt = 0;
  final StreamController<MessageModel> _deltaController =
      StreamController<MessageModel>.broadcast();

  /// Messages applied by the delta catch-up. Thread/chat-list controllers
  /// subscribe and patch their state (GUID dedup prevents duplicate bubbles).
  Stream<MessageModel> get deltaMessages => _deltaController.stream;

  final StreamController<void> _chatReloadController =
      StreamController<void>.broadcast();

  /// Fires when something off-band changed the chat set (e.g. the test contact
  /// was toggled) and the chat-list controller should reload from the server.
  Stream<void> get chatListReloads => _chatReloadController.stream;

  final StreamController<void> _chatSeenController =
      StreamController<void>.broadcast();

  /// Fires when the open thread advances a chat's read watermark, so the chat
  /// list re-derives the unread dot from the cache immediately.
  Stream<void> get chatSeen => _chatSeenController.stream;

  /// The authoritative "the user is looking at this conversation" signal: marks
  /// every [guids] route seen in the cache (advancing the read watermark) and
  /// notifies the chat list to re-derive the dot. Used by the open thread and
  /// explicit mark-read actions; message ingestion never clears the dot.
  Future<void> markChatsViewed(Iterable<String> guids, {int? upTo}) async {
    final ids = guids.where((g) => g.trim().isNotEmpty).toList(growable: false);
    if (ids.isEmpty) return;
    await cache.markChatsSeen(ids, upTo: upTo);
    final positions = await cache.readPositions(ids);
    unawaited(readState.markViewed(positions));
    // C75: reading a conversation in-app dismisses its notification too. This
    // used to happen ONLY when the user tapped the notification itself
    // (requestOpenChat), so an FCM push stayed in the shade after you opened
    // the app normally and read the message. markChatsViewed is the single
    // "user has seen this" authority (C47), so the dismissal belongs here.
    final clear = clearChatNotification;
    if (clear != null) {
      for (final guid in ids) {
        unawaited(clear(guid));
      }
    }
    if (!_chatSeenController.isClosed) _chatSeenController.add(null);
  }

  /// Fetches everything newer than the persisted cursor and applies it to the
  /// cache + open views, paging until caught up. Idempotent and safe to call on
  /// reconnect, resume, startup, and the fallback poll.
  Future<void> runDeltaSync({required String reason}) async {
    await _runDeltaSyncInternal(reason: reason);
  }

  Future<bool> _runDeltaSyncInternal({required String reason}) async {
    if (_disposed || tokenRejected.value) return false;
    final api = this.api;
    final expectedToken = profile?.token;
    if (api == null) return false;
    if (_deltaInFlight) {
      _deltaRerunQueued = true;
      _deltaRerunReason = reason;
      return false;
    }
    _deltaInFlight = true;
    var succeeded = false;
    final freshForegroundAlerts = <(MessageModel, String)>[];
    bool sessionValid() =>
        !_disposed &&
        !tokenRejected.value &&
        this.api != null &&
        profile?.token == expectedToken;
    try {
      _syncCursor ??= int.tryParse(
        await cache.readMetadata('sync_cursor') ?? '',
      );
      if (!sessionValid()) return false;
      var guard = 0;
      while (guard++ < 20) {
        final delta = await api.fetchDelta(since: _syncCursor);
        if (!sessionValid()) return false;
        for (final msg in delta.messages) {
          if (!sessionValid()) return false;
          final chatGuid = msg.chatGuid;
          if (chatGuid != null && chatGuid.isNotEmpty) {
            final isNew =
                msg.guid.isEmpty || !await cache.hasMessage(chatGuid, msg.guid);
            if (!sessionValid()) return false;
            await cache.upsertMessage(chatGuid, msg);
            // C47: ingestion only ever lights (or leaves) the unread dot — it
            // never advances another party's read watermark. Marking a chat read
            // is owned exclusively by the open thread (markChatsViewed), so a
            // stale "active chat" or a background→resume race can no longer make
            // an arriving message wrongly clear an existing dot. My own messages
            // are inherently seen.
            final seen = msg.isFromMe;
            final knownChat = await cache.bumpChatWithMessage(
              msg,
              markUnread: isNew && !seen,
              seen: seen,
            );
            if (!knownChat && !_chatReloadController.isClosed) {
              _chatReloadController.add(null);
            }
            // C75: collect instead of alerting per message — a catch-up can
            // carry a whole backlog, which used to fire one in-app banner per
            // row ("刷新时疯狂弹出"). One banner per sync pass, below.
            if (isNew) {
              freshForegroundAlerts.add((msg, chatGuid));
            }
          }
          if (!_deltaController.isClosed) _deltaController.add(msg);
        }
        if (!sessionValid()) return false;
        final advanced = delta.cursor != _syncCursor;
        _syncCursor = delta.cursor;
        await cache.writeMetadata('sync_cursor', '${delta.cursor}');
        if (delta.messages.isNotEmpty) notifyListeners();
        if (!delta.hasMore) break;
        if (!advanced) break; // safety: never loop on a non-advancing cursor
      }
      succeeded = true;
      _deltaRetryAttempt = 0;
      _deltaRetryTimer?.cancel();
      _deltaRetryTimer = null;
    } catch (_) {
      // If the socket is connected (so fallback polling is off), schedule a
      // bounded short retry so a transient delta failure cannot leave messages
      // permanently missed until the next manual action.
      if (sessionValid() && ws.status == WsStatus.connected) {
        _scheduleDeltaRetry(reason);
      }
    } finally {
      _deltaInFlight = false;
      if (_deltaRerunQueued && sessionValid()) {
        final nextReason = _deltaRerunReason ?? reason;
        _deltaRerunQueued = false;
        _deltaRerunReason = null;
        unawaited(runDeltaSync(reason: nextReason));
      }
    }
    // C75: one in-app banner for the whole sync — the newest message. A
    // backlog (resume, reconnect, first sync) previously raised a banner per
    // row, which scrolled the alert stack wildly.
    if (freshForegroundAlerts.isNotEmpty && sessionValid()) {
      freshForegroundAlerts.sort(
        (a, b) => (a.$1.dateCreated ?? 0).compareTo(b.$1.dateCreated ?? 0),
      );
      final newest = freshForegroundAlerts.last;
      unawaited(_maybeEmitForegroundMessage(newest.$1, newest.$2));
    }
    return succeeded;
  }

  void _scheduleDeltaRetry(String reason) {
    const delays = [2, 5, 10];
    if (_deltaRetryTimer != null || _deltaRetryAttempt >= delays.length) return;
    final delay = Duration(seconds: delays[_deltaRetryAttempt]);
    _deltaRetryAttempt++;
    _deltaRetryTimer = Timer(delay, () {
      _deltaRetryTimer = null;
      if (_disposed || tokenRejected.value || _api == null) return;
      unawaited(runDeltaSync(reason: '$reason:retry'));
    });
  }

  /// C75: recomputes connection health and (de)arms the single problem
  /// watchdog. Nothing is shown until the problem has lasted
  /// [_connectionProblemDelay]; recovery clears it immediately.
  void _updateConnectionHealth() {
    if (tokenRejected.value || _profile == null) {
      connectionHealthy.value = false;
      _clearConnectionProblem();
      return;
    }
    final healthy = ws.status == WsStatus.connected;
    connectionHealthy.value = healthy;
    if (healthy) {
      _clearConnectionProblem();
      return;
    }
    _armConnectionProblemWatchdog();
  }

  /// Starts (or keeps) the countdown to a confirmed problem. Re-arming while a
  /// countdown is already running must not restart it, otherwise a flapping
  /// socket could postpone the warning forever.
  void _armConnectionProblemWatchdog() {
    // Never count down while backgrounded — see setForeground.
    if (!_foreground ||
        _foregroundRecovering ||
        tokenRejected.value ||
        _profile == null) {
      return;
    }
    if (connectionProblemConfirmed.value) return;
    if (_connectionProblemTimer?.isActive ?? false) return;
    _connectionProblemTimer = Timer(_connectionProblemDelay, () {
      final stillBroken =
          _foreground && ws.status != WsStatus.connected && !_serverReachable;
      if (!stillBroken) {
        _clearConnectionProblem();
        return;
      }
      _logConnectionSelection('connection problem confirmed after 10s');
      connectionProblemConfirmed.value = true;
    });
  }

  void _clearConnectionProblem() {
    _connectionProblemTimer?.cancel();
    _connectionProblemTimer = null;
    if (connectionProblemConfirmed.value) {
      connectionProblemConfirmed.value = false;
    }
  }

  WsStatus? _lastObservedWsStatus;

  void _onWebSocketStatusChanged() {
    if (_lastObservedWsStatus == ws.status) return;
    _lastObservedWsStatus = ws.status;
    if (tokenRejected.value || _profile == null) {
      _updateConnectionHealth();
      return;
    }
    if (ws.status == WsStatus.connected) {
      _serverReachable = true;
      _clearConnectionProblem();
    }
    // Surface a user-visible notice for any status transition (connect, lost,
    // reconnecting, disconnect). De-dup is handled in the pure derivation.
    _updateConnectionHealth();

    if (ws.status == WsStatus.connected) {
      unawaited(refreshServerUrls().catchError((Object _) {}));
      unawaited(_handleWebSocketReconnect().catchError((Object _) {}));
    } else if (ws.status == WsStatus.failed ||
        ws.status == WsStatus.disconnected) {
      _logConnectionSelection(
        'WS ${ws.status.name}: ${ws.lastError ?? 'closed'}',
      );
    }
    // C20: the coordinator owns all reconnect scheduling + the fallback poll —
    // covering clean disconnects and single-mode profiles, which the old
    // failed-only path missed.
    _refresh.onWsStatusChanged(ws.status);
  }

  Future<void> _handleWebSocketReconnect() async {
    if (_disposed || tokenRejected.value) return;
    realtimeDiagnostics.lastReconnectAt = DateTime.now();
    realtimeDiagnostics.reconnectCount++;
    realtimeDiagnostics.lastReconnectReason = 'websocket_connected';
    _realtimeCatchingUp = true;
    try {
      await cache.writeMetadata(
        'last_reconnect_at',
        realtimeDiagnostics.lastReconnectAt!.millisecondsSinceEpoch.toString(),
      );
      if (_disposed) return;
      await cache.writeMetadata(
        'reconnect_count',
        '${realtimeDiagnostics.reconnectCount}',
      );
      if (_disposed) return;
      await cache.writeMetadata('last_reconnect_reason', 'websocket_connected');
      if (_disposed) return;
      notifyListeners();
      unawaited(_registerDeviceIfPossible());
      unawaited(refreshSyncSettings());
      await catchUp(reason: 'websocket', minInterval: Duration.zero);
    } finally {
      _realtimeCatchingUp = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Fetches the server's sync settings (server-authoritative SMS sendability).
  Future<void> refreshSyncSettings() async {
    final api = this.api;
    if (api == null) return;
    try {
      final settings = await api.getSyncSettings();
      if (tokenRejected.value || !identical(api, this.api)) return;
      _syncSettings = settings;
      notifyListeners();
    } on ApiException catch (error) {
      debugPrint(
        'MicaGo sync settings refresh failed: ${error.code} (${error.statusCode})',
      );
    }
  }

  /// Updates "Allow SMS sending through Mac" on the server, then refreshes the
  /// local copy. Returns true on success.
  Future<bool> setAllowSmsSend(bool value) async {
    final api = _api;
    if (api == null) return false;
    final current = _syncSettings ?? await api.getSyncSettings();
    final updated = await api.putSyncSettings({
      ...current,
      'allowSmsSend': value,
    });
    _syncSettings = updated;
    notifyListeners();
    return true;
  }

  /// Whether the offline loopback test contact is on. null = unknown/unavailable
  /// (not yet fetched, or the server doesn't support it).
  bool? _testContactEnabled;
  bool? get testContactEnabled => _testContactEnabled;
  static const _testChatGuids = [
    'iMessage;-;test@micago.cinmou',
    'iMessage;-;micago-test-group@micago.cinmou',
  ];
  static const testContactAvatarAsset = 'lib/Assets/test_contact_avatar.png';

  bool isTestContactChat(String guid) => _testChatGuids.contains(guid);

  /// Fetches the current test-contact state from the server. Best-effort.
  Future<void> refreshTestContact() async {
    final api = this.api;
    if (api == null) return;
    try {
      final config = await api.getTestContactConfig();
      if (tokenRejected.value || !identical(api, this.api)) return;
      if (config.enabled != _testContactEnabled) {
        _testContactEnabled = config.enabled;
        notifyListeners();
      }
    } on ApiException catch (error) {
      debugPrint(
        'MicaGo test contact refresh failed: ${error.code} (${error.statusCode})',
      );
    }
  }

  /// Turns the offline test contact on or off on the server, then nudges the
  /// chat list to reload so the synthetic chat appears/disappears. Returns true
  /// on success.
  Future<bool> setTestContactEnabled(bool value) async {
    final api = _api;
    if (api == null) return false;
    final result = await api.setTestContact(enabled: value);
    if (!result.enabled) {
      await cache.removeChats(_testChatGuids);
    }
    _testContactEnabled = result.enabled;
    notifyListeners();
    if (!_chatReloadController.isClosed) _chatReloadController.add(null);
    return true;
  }

  // C42: hidden-state management for the Settings "release" buttons.

  Future<int> hiddenChatCount() => cache.hiddenChatCount();
  Future<int> hiddenMessageCount() => cache.hiddenMessageCount();
  Future<List<ChatSummary>> hiddenChats() => cache.hiddenChats();
  Future<List<HiddenMessageRecord>> hiddenMessages() => cache.hiddenMessages();

  Future<int> releaseHiddenChats(Iterable<String> guids) async {
    final ids = guids.toSet();
    await chatPreferences.setHidden(ids, false);
    return ids.length;
  }

  Future<int> releaseHiddenMessages(Iterable<String> guids) async {
    final keys = guids.toSet();
    await messagePreferences.setHidden(keys, false);
    return keys.length;
  }

  /// Register the server-issued device identity on the verified active route.
  bool _registerInFlight = false;
  bool _registerRerunQueued = false;
  String? _lastRegisterResult;
  String? _lastSuccessfulRegisterKey;
  DateTime? _lastSuccessfulRegisterAt;

  /// Human-readable summary of the last device-registration attempt (for the
  /// debug diagnostics panel). Never contains the token.
  String? get lastRegisterResult => _lastRegisterResult;

  String _recordRegister(String summary) {
    _lastRegisterResult = '${DateTime.now().toIso8601String()} $summary';
    _logConnectionSelection('device register: $summary');
    if (!_disposed) notifyListeners();
    return _lastRegisterResult!;
  }

  String? _deviceName;

  Future<String> _resolveDeviceName() async =>
      _deviceName ??= await resolveDeviceName();

  Future<String> _registerDeviceIfPossible({bool force = false}) async {
    if (_disposed) return _lastRegisterResult ?? 'disposed';
    if (_registerInFlight) {
      _registerRerunQueued = true;
      return _lastRegisterResult ?? 'queued behind registration';
    }
    final profile = _profile;
    final candidate = _activeCandidate;
    if (profile == null || candidate == null || !_serverReachable) {
      return _recordRegister('waiting for a verified connection');
    }
    final regKey =
        '${candidate.baseUrl}|${profile.deviceId}|$_pushProvider|${_pushToken ?? ''}|$_pushEnabled|$_keepAliveEnabled';
    if (!force &&
        _lastSuccessfulRegisterKey == regKey &&
        _lastSuccessfulRegisterAt != null &&
        DateTime.now().difference(_lastSuccessfulRegisterAt!) <
            const Duration(seconds: 5)) {
      return _lastRegisterResult ?? 'OK ${candidate.label} ${candidate.baseUrl}';
    }
    _registerInFlight = true;
    ApiClient? client;
    try {
      final name = await _resolveDeviceName();
      if (_disposed ||
          _profile?.token != profile.token ||
          _activeCandidate?.baseUrl != candidate.baseUrl) {
        return _recordRegister('registration superseded');
      }
      final body = buildDeviceRegistration(
        name: name,
        platform: serverPlatformFor(defaultTargetPlatform, isWeb: kIsWeb),
        id: profile.deviceId,
        mode: profile.publicBaseUrl == null ? 'lan' : 'lan_public',
        pushProvider: _pushProvider,
        pushToken: _pushToken,
        pushEnabled: _pushEnabled,
        background: _pushEnabled || _keepAliveEnabled,
      );
      client = ApiClient(
        baseUrl: candidate.baseUrl,
        token: profile.token,
        tlsFingerprint: profile.pinFor(candidate.baseUrl),
        onUnauthorized: () {
          if (_serverReachable && _api?.baseUrl == candidate.baseUrl) {
            rejectCredential(profile);
          }
        },
        timeout: const Duration(seconds: 5),
      );
      for (var attempt = 1; ; attempt++) {
        final result = await client.registerDevice(body);
        if (_disposed ||
            _profile?.token != profile.token ||
            _activeCandidate?.baseUrl != candidate.baseUrl) {
          return _recordRegister('registration superseded');
        }
        if (result.status == 200) {
          _lastSuccessfulRegisterKey = regKey;
          _lastSuccessfulRegisterAt = DateTime.now();
          _startDeviceHeartbeat();
          return _recordRegister('OK ${candidate.label} ${candidate.baseUrl}');
        }
        if (result.status != 0 || attempt == 2) {
          return _recordRegister(
            'FAILED ${candidate.label} status=${result.status} ${result.error ?? ""}',
          );
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        if (_disposed ||
            _profile?.token != profile.token ||
            _activeCandidate?.baseUrl != candidate.baseUrl) {
          return _recordRegister('registration superseded');
        }
      }
    } finally {
      client?.close();
      _registerInFlight = false;
      if (_registerRerunQueued && !_disposed) {
        _registerRerunQueued = false;
        unawaited(_registerDeviceIfPossible());
      }
    }
  }

  Future<String> registerDeviceNow() => _registerDeviceIfPossible(force: true);

  /// Read-only connection and cache diagnostics. Never includes credentials.
  Future<String> connectionDiagnostics() async {
    final profile = _profile;
    String cacheSummary;
    try {
      final counts = await cache.diagnostics();
      cacheSummary =
          'cache: ${counts["chatCount"]} chats, ${counts["messageCount"]} messages, ${counts["pendingSendCount"]} pending sends';
    } catch (_) {
      cacheSummary = 'cache: unavailable';
    }
    return [
      'profile: ${profile == null ? "none" : "set"}',
      'deviceId: ${profile?.deviceId ?? "(none)"}',
      'activeBaseUrl: ${_activeCandidate?.baseUrl ?? "(none)"}',
      'apiBaseUrl: ${_api?.baseUrl ?? "(none)"}',
      'ws: ${ws.status.name}',
      'serverReachable: $_serverReachable',
      'candidates: ${connectionCandidates.map((c) => c.baseUrl).join(", ")}',
      if (!isLinuxDesktop)
        'pushProvider: $_pushProvider  pushEnabled: $_pushEnabled  keepAlive: $_keepAliveEnabled',
      'lastRegister: ${_lastRegisterResult ?? "(never attempted)"}',
      cacheSummary,
    ].join('\n');
  }

  // C22: push capability reported on registration, set by PushService once it
  // has (or loses) a push token. Restored from SecureStore during bootstrap so
  // startup/reconnect device registration never wipes an existing server push
  // registration with 'none' while PushService is still starting.
  String? _selectedPushTransport;
  String? get selectedPushTransport => _selectedPushTransport;
  String _pushProvider = 'none';
  String? _pushToken;
  bool _pushEnabled = false;

  Future<void> _restorePersistedPushState() async {
    final storedTransport = (await store.readValue(pushTransportKey))?.trim();
    _selectedPushTransport =
        (storedTransport == null || storedTransport.isEmpty)
        ? null
        : storedTransport;
    if (_selectedPushTransport == 'off') {
      _pushProvider = 'none';
      _pushToken = null;
      _pushEnabled = false;
      return;
    }
    if (_selectedPushTransport?.startsWith('up:') == true) {
      final savedUp = (await store.readValue(unifiedPushTokenKey))?.trim();
      if (savedUp != null && savedUp.isNotEmpty) {
        _pushProvider = 'unifiedpush';
        _pushToken = savedUp;
        _pushEnabled = true;
      } else {
        _pushProvider = 'none';
        _pushToken = null;
        _pushEnabled = false;
      }
      return;
    }
    final savedFcm = (await store.readValue(fcmTokenStorageKey))?.trim();
    if (savedFcm != null && savedFcm.isNotEmpty) {
      _pushProvider = 'fcm';
      _pushToken = savedFcm;
      _pushEnabled = true;
    } else {
      _pushProvider = 'none';
      _pushToken = null;
      _pushEnabled = false;
    }
  }

  /// Persists the user's chosen Android push transport (`up:<pkg>`, `fcm`, or
  /// `off`) and immediately reflects it in memory so Settings never flashes
  /// back to "Off" while the transport initializes or while offline.
  Future<void> setSelectedPushTransport(String choice) async {
    _selectedPushTransport = choice;
    await store.writeValue(pushTransportKey, choice);
    notifyListeners();
  }

  // C31 notification wiring (set during app composition / by PushService).
  // Both are optional: when unset the corresponding behavior simply no-ops.

  /// Resolves a raw handle to an on-device contact name (set from ContactsService
  /// in the app composition root). Used to title local notifications with a real
  /// name rather than a bare phone/email handle.
  String? Function(String? handle)? contactNameResolver;

  /// Resolves a raw handle to the contact's avatar bytes (set from
  /// ContactsService). Used to show the sender's photo in the notification (C32).
  Future<Uint8List?> Function(String? handle)? contactAvatarResolver;
  String? Function(String? handle)? contactIdResolver;
  Future<void> Function()? onServerContactsSyncRequested;
  Future<void> Function()? onServerContactsClearRequested;

  /// Shows a native MessagingStyle local notification through the shared,
  /// already-initialized plugin (set by [PushService] once local notifications
  /// are up, independent of Firebase). The keep-alive path calls this.
  Future<void> Function({
    required String? chatGuid,
    required String messageGuid,
    required String senderName,
    required String conversationTitle,
    String? senderKey,
    String? body,
    String? avatarFilePath,
    String? conversationAvatarFilePath,
    bool isGroup,
    int? timestampMs,
  })?
  showLocalNotification;

  /// Clears a chat's stacked conversation notification + buffer (set by
  /// [PushService]); called when the user opens that chat.
  Future<void> Function(String chatGuid)? clearChatNotification;
  Future<void> Function(String chatGuid, int through)? clearReadNotification;

  // The server's notification preview mode governs how much a local notification
  // shows. We default to the common "sender + text" layout; `none`/`sender` hide
  // the text. (The FCM path is gated server-side; this keeps the local path in
  // step for the default.)
  String _notificationPreview = 'sender_and_text';
  bool get notificationShowsMessageText =>
      _notificationPreview == 'sender_and_text';

  Future<void> refreshNotificationConfig() async {
    final api = this.api;
    if (api == null) return;
    try {
      final config = await api.getNotificationConfig();
      if (tokenRejected.value || !identical(api, this.api)) return;
      final preview = config?.preview.trim();
      if (preview == null || preview.isEmpty) return;
      if (_notificationPreview == preview) return;
      _notificationPreview = preview;
      await store.writeValue(notificationPreviewStorageKey, preview);
      if (isLinuxDesktop) await clearSystemNotificationState();
      notifyListeners();
    } catch (error) {
      debugPrint('MicaGo notification config refresh failed: $error');
    }
  }

  Future<void> setNotificationShowsMessageText(bool enabled) async {
    final api = _api;
    if (api == null) return;
    final next = enabled ? 'sender_and_text' : 'sender';
    if (_notificationPreview == next) return;
    final previous = _notificationPreview;
    _notificationPreview = next;
    await store.writeValue(notificationPreviewStorageKey, next);
    notifyListeners();
    try {
      final updated = await api.setNotificationPreview(next);
      final preview = updated?.preview.trim();
      if (preview != null &&
          preview.isNotEmpty &&
          preview != _notificationPreview) {
        _notificationPreview = preview;
        await store.writeValue(notificationPreviewStorageKey, preview);
        notifyListeners();
      }
      if (isLinuxDesktop) await clearSystemNotificationState();
    } catch (error) {
      _notificationPreview = previous;
      await store.writeValue(notificationPreviewStorageKey, previous);
      notifyListeners();
      debugPrint('MicaGo notification preview update failed: $error');
    }
  }

  // C31 diagnostics -----------------------------------------------------------
  String? _notificationPermission; // 'granted' | 'denied' | null = unknown
  String? get notificationPermission => _notificationPermission;
  void noteNotificationPermission(bool? granted) {
    final v = granted == null ? null : (granted ? 'granted' : 'denied');
    if (_notificationPermission == v) return;
    _notificationPermission = v;
    notifyListeners();
  }

  String? _lastNotificationSource; // timestamped 'FCM' | 'keep-alive'
  String? get lastNotificationSource => _lastNotificationSource;
  void noteNotificationSource(String source) {
    _lastNotificationSource = '${DateTime.now().toIso8601String()} $source';
    notifyListeners();
  }

  String? _lastReplyResult; // timestamped direct-reply outcome
  String? get lastReplyResult => _lastReplyResult;
  void noteReplyResult(String result) {
    _lastReplyResult = '${DateTime.now().toIso8601String()} $result';
    notifyListeners();
  }

  Future<bool> _alreadyRead(String route, MessageModel message) async {
    final at = message.dateCreated;
    if (at == null || at <= 0) return false;
    final positions = await cache.readPositions([route]);
    return at <= (positions[route] ?? 0);
  }

  Future<void> _maybeEmitForegroundAlert(WsEvent e) async {
    final msg = messageFromWsEvent(e);
    if (msg == null) return;
    await _maybeEmitForegroundMessage(msg, chatGuidFromWsEvent(e));
  }

  Future<void> _maybeEmitForegroundMessage(
    MessageModel msg,
    String? chatGuid,
  ) async {
    final guid = (chatGuid ?? msg.chatGuid ?? '').trim();
    if (!_foreground || guid.isEmpty || msg.isFromMe) return;
    if (await _alreadyRead(guid, msg)) return;
    if (isChatActive(guid) ||
        isChatMuted(guid) ||
        chatPreferences.isHidden(guid) ||
        messagePreferences.isHidden('$guid\u001f${msg.guid}') ||
        messagePreferences.isHidden(msg.guid)) {
      return;
    }
    if (isReactionMessage(msg)) return;
    // C75: only genuinely fresh messages raise an in-app banner. A catch-up
    // after being offline delivers old rows as "new to this device"; alerting
    // for those is what made the banner pop for every refreshed message.
    final sentAt = msg.dateCreated;
    if (sentAt != null &&
        DateTime.now().millisecondsSinceEpoch - sentAt >
            const Duration(minutes: 2).inMilliseconds) {
      return;
    }
    final messageGuid = msg.guid.trim();
    if (messageGuid.isNotEmpty && !_rememberForegroundAlertGuid(messageGuid)) {
      return;
    }
    if (_foregroundAlertController.isClosed) return;
    final isGroup = _isGroupChatGuid(guid);
    final contactName = contactNameResolver?.call(msg.handleId);
    final senderName = messageNotificationTitle(
      contactName: contactName,
      handle: msg.handleId,
    );
    final conversationTitle = isGroup
        ? await _groupConversationTitle(msg, guid)
        : senderName;
    final avatars = await _notificationAvatarPaths(
      chatGuid: guid,
      handle: msg.handleId,
      senderName: senderName,
      isGroup: isGroup,
    );
    _foregroundAlertController.add(
      ForegroundMessageAlert(
        chatGuid: guid,
        messageGuid: messageGuid,
        title: conversationTitle,
        body: messagePreviewText(msg),
        handle: msg.handleId,
        avatarFilePath: isLinuxDesktop
            ? avatars.sender ?? avatars.conversation
            : avatars.conversation ?? avatars.sender,
        isGroup: isGroup,
        timestampMs: msg.dateCreated,
      ),
    );
  }

  bool _rememberForegroundAlertGuid(String guid) {
    if (!_foregroundAlertGuids.add(guid)) return false;
    _foregroundAlertGuidOrder.add(guid);
    while (_foregroundAlertGuidOrder.length > 96) {
      _foregroundAlertGuids.remove(_foregroundAlertGuidOrder.removeAt(0));
    }
    return true;
  }

  /// C31/C32: when the app is backgrounded and the keep-alive service is holding
  /// the socket open (no Firebase needed), turn an incoming realtime message into
  /// a native MessagingStyle notification — contact name + avatar, stacked per
  /// chat, same formatting as the FCM path. Foreground messages are shown by the
  /// UI, so this no-ops; the shared per-chat id + message-guid dedup means any
  /// FCM notification for the same message collapses into one.
  Future<void> _maybeNotifyBackgroundMessage(WsEvent e) async {
    if (_foreground || (!isLinuxDesktop && !_keepAliveEnabled)) return;
    final notificationDevice = _profile?.deviceId;
    final show = showLocalNotification;
    if (show == null) return; // local notifications not initialized yet
    final msg = messageFromWsEvent(e);
    if (msg == null || msg.isFromMe) return;
    if (isReactionMessage(msg)) {
      return; // tapbacks shouldn't raise a notification
    }
    final chatGuid = chatGuidFromWsEvent(e);
    if (chatGuid != null &&
        (isChatMuted(chatGuid) ||
            chatPreferences.isHidden(chatGuid) ||
            messagePreferences.isHidden('$chatGuid\u001f${msg.guid}') ||
            messagePreferences.isHidden(msg.guid))) {
      return;
    }
    if (chatGuid != null && await _alreadyRead(chatGuid, msg)) return;
    final isGroup = _isGroupChatGuid(chatGuid);
    final contactName = contactNameResolver?.call(msg.handleId);
    final senderName = messageNotificationTitle(
      contactName: contactName,
      handle: msg.handleId,
    );
    final conversationTitle = isGroup
        ? await _groupConversationTitle(msg, chatGuid)
        : senderName;
    final body = localNotificationBody(
      messagePreviewText(msg),
      _notificationPreview,
    );
    final avatars = await _notificationAvatarPaths(
      chatGuid: chatGuid,
      handle: msg.handleId,
      senderName: senderName,
      isGroup: isGroup,
    );
    if (_foreground ||
        tokenRejected.value ||
        !hasProfile ||
        notificationDevice != _profile?.deviceId ||
        (chatGuid != null &&
            (isChatMuted(chatGuid) ||
                chatPreferences.isHidden(chatGuid) ||
                messagePreferences.isHidden('$chatGuid\u001f${msg.guid}') ||
                messagePreferences.isHidden(msg.guid) ||
                await _alreadyRead(chatGuid, msg)))) {
      return;
    }
    final privateDesktop = isLinuxDesktop && _notificationPreview == 'none';
    await show(
      chatGuid: chatGuid,
      messageGuid: msg.guid,
      senderName: privateDesktop ? 'micaGO' : senderName,
      senderKey: msg.handleId ?? senderName,
      conversationTitle: privateDesktop ? 'micaGO' : conversationTitle,
      body: body,
      avatarFilePath: privateDesktop ? null : avatars.sender,
      conversationAvatarFilePath: privateDesktop ? null : avatars.conversation,
      isGroup: isGroup,
      timestampMs: msg.dateCreated,
    );
    noteNotificationSource(isLinuxDesktop ? 'desktop' : 'keep-alive');
  }

  bool _isGroupChatGuid(String? chatGuid) => (chatGuid ?? '').contains(';+;');

  Future<String> _groupConversationTitle(
    MessageModel msg,
    String? chatGuid,
  ) async {
    final rawTitle = msg.raw?['chatDisplayName'];
    final title = rawTitle is String ? rawTitle.trim() : '';
    if (title.isNotEmpty) return title;
    final groupTitle = msg.groupTitle?.trim() ?? '';
    if (groupTitle.isNotEmpty) return groupTitle;
    final cached = await _cachedChatTitle(chatGuid);
    if (cached != null) return cached;
    final guid = chatGuid?.trim() ?? '';
    if (guid.isNotEmpty && !guid.contains(';+;')) return guid;
    return 'Group chat';
  }

  Future<String?> _cachedChatTitle(String? chatGuid) async {
    final guid = chatGuid?.trim() ?? '';
    if (guid.isEmpty) return null;
    try {
      final chats = await cache.listChats(
        includeDebug: true,
        includeHidden: true,
      );
      for (final chat in chats) {
        if (chat.guid == guid) {
          final title = chat
              .displayTitle(resolveName: contactNameResolver)
              .trim();
          return title.isNotEmpty ? title : null;
        }
      }
    } catch (_) {
      // Cache lookup is best-effort; notification should still be shown.
    }
    return null;
  }

  Future<_NotificationAvatarPaths> _notificationAvatarPaths({
    required String? chatGuid,
    required String? handle,
    required String senderName,
    required bool isGroup,
  }) async {
    final senderCustom = await _customSenderAvatarPath(
      chatGuid: chatGuid,
      handle: handle,
      isGroup: isGroup,
    );
    var sender = senderCustom;
    if (sender == null) {
      try {
        final bytes = await contactAvatarResolver?.call(handle);
        if (bytes != null && bytes.isNotEmpty) {
          sender = await _writeAvatarFile(handle ?? senderName, bytes);
        }
      } catch (_) {
        sender = null;
      }
    }

    final groupAvatar = isGroup
        ? await _existingCustomAvatarPath(_groupAvatarKey(chatGuid))
        : null;
    return _NotificationAvatarPaths(
      sender: sender,
      conversation: groupAvatar ?? (isGroup ? null : sender),
    );
  }

  Future<String?> _customSenderAvatarPath({
    required String? chatGuid,
    required String? handle,
    required bool isGroup,
  }) async {
    final contactId = contactIdResolver?.call(handle)?.trim() ?? '';
    if (contactId.isNotEmpty) {
      final path = await _existingCustomAvatarPath('contact:$contactId');
      if (path != null) return path;
    }
    if (!isGroup) {
      final path = await _existingCustomAvatarPath(_chatAvatarKey(chatGuid));
      if (path != null) return path;
    }
    return null;
  }

  String? _groupAvatarKey(String? chatGuid) {
    final guid = chatGuid?.trim() ?? '';
    return guid.isEmpty ? null : 'group:$guid';
  }

  String? _chatAvatarKey(String? chatGuid) {
    final guid = chatGuid?.trim() ?? '';
    return guid.isEmpty ? null : 'chat:$guid';
  }

  Future<String?> _existingCustomAvatarPath(String? key) async {
    if (key == null || key.isEmpty) return null;
    final path = _customAvatarPaths[key]?.trim() ?? '';
    if (path.isEmpty) return null;
    try {
      return await File(path).exists() ? path : null;
    } catch (_) {
      return null;
    }
  }

  // C60: keep the FCM background isolate's contact cache fresh. The isolate
  // can't reach ContactsService, so the main isolate persists handle →
  // {contact name, avatar file} whenever the chat list is loaded; pushes then
  // show the real name + photo instead of the raw handle. Throttled — the
  // resolution walk + file writes shouldn't run on every silent reload.
  DateTime? _notifContactCacheSyncedAt;
  Set<String> _notifContactCacheHandles = {};
  Future<void> _notifContactCacheWrite = Future.value();

  /// Contact loading may finish after startup or while the server is offline.
  /// Rebuild from local routes immediately when the contacts index changes.
  Future<void> refreshNotificationContactCache() async {
    try {
      final chats = await cache.listChats(
        includeDebug: true,
        includeHidden: true,
      );
      await syncNotificationContactCache(chats, force: true);
    } catch (_) {
      // Background notifications retain the last successfully written cache.
    }
  }

  Future<void> syncNotificationContactCache(
    List<ChatSummary> chats, {
    bool force = false,
  }) {
    // A slow photo read from an older refresh must not overwrite a newer index.
    final update = _notifContactCacheWrite.then(
      (_) => _writeNotificationContacts(chats, force: force),
    );
    _notifContactCacheWrite = update;
    return update;
  }

  Future<void> _writeNotificationContacts(
    List<ChatSummary> chats, {
    required bool force,
  }) async {
    final routes = <String, ChatSummary>{};
    for (final chat in chats) {
      for (final raw in [
        if (!chat.isGroup) chat.chatIdentifier ?? '',
        ...chat.participants,
      ]) {
        final handle = normalizeNotificationHandle(raw);
        if (handle.isEmpty) continue;
        final existing = routes[handle];
        if (existing == null || (existing.isGroup && !chat.isGroup)) {
          routes[handle] = chat;
        }
      }
    }
    final handles = routes.keys.toSet();
    final last = _notifContactCacheSyncedAt;
    if (!force &&
        setEquals(handles, _notifContactCacheHandles) &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 10)) {
      return;
    }
    try {
      final entries = <String, NotificationContact>{};
      Directory? avatarDir;
      for (final route in routes.entries) {
        if (entries.length >= notificationContactCacheMax) break;
        final handle = route.key;
        final chat = route.value;
        final name = contactNameResolver?.call(handle)?.trim();
        // Custom avatar (user-set) wins; else the contact photo, written to a
        // stable file under app support (NOT the purgeable temp dir — the
        // background isolate may read it days later).
        var avatarPath = await _customSenderAvatarPath(
          chatGuid: chat.guid,
          handle: handle,
          isGroup: chat.isGroup,
        );
        if (avatarPath == null) {
          try {
            final bytes = await contactAvatarResolver?.call(handle);
            if (bytes != null && bytes.isNotEmpty) {
              if (avatarDir == null) {
                final support = await getApplicationSupportDirectory();
                avatarDir = Directory(p.join(support.path, 'notif-avatars'));
                await avatarDir.create(recursive: true);
              }
              final safe = sha256.convert(utf8.encode(handle)).toString();
              final file = File(p.join(avatarDir.path, '$safe.png'));
              if (!await file.exists() ||
                  !listEquals(await file.readAsBytes(), bytes)) {
                await file.writeAsBytes(bytes, flush: true);
              }
              avatarPath = file.path;
            }
          } catch (_) {
            // No photo — the name alone is still worth caching.
          }
        }
        if ((name != null && name.isNotEmpty) || avatarPath != null) {
          entries[handle] = NotificationContact(
            name: name,
            avatarPath: avatarPath,
          );
        }
      }
      await writeNotificationContactCache(store, entries);
      _notifContactCacheSyncedAt = DateTime.now();
      _notifContactCacheHandles = handles;
    } catch (_) {
      // Best-effort; pushes fall back to the server-provided name/handle.
    }
  }

  Future<String?> _writeAvatarFile(String key, Uint8List bytes) async {
    try {
      final safe = key.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
      final file = File('${Directory.systemTemp.path}/micago_avatar_$safe.png');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  // C29: optional Android keep-alive foreground service. Persisted; default off.
  // When on, the device reports `background: true` and a foreground service keeps
  // the WebSocket alive. Firebase is NOT required for this.
  static const MethodChannel _keepAliveChannel = MethodChannel(
    'micago/keepalive',
  );
  static const String _keepAlivePrefKey = 'micago.keepalive.v1';
  bool _keepAliveEnabled = false;
  bool get keepAliveEnabled => _keepAliveEnabled;

  /// Turn the keep-alive foreground service on/off, persist the choice, and
  /// re-register so the Companion shows the updated background status.
  Future<void> setKeepAliveEnabled(bool enabled) async {
    _keepAliveEnabled = enabled;
    await store.writeValue(_keepAlivePrefKey, enabled ? '1' : '0');
    await _applyKeepAlive(enabled);
    notifyListeners();
    unawaited(_registerDeviceIfPossible());
  }

  Future<void> _loadKeepAlive() async {
    _keepAliveEnabled = (await store.readValue(_keepAlivePrefKey)) == '1';
    if (_keepAliveEnabled) await _applyKeepAlive(!tokenRejected.value);
  }

  Future<void> _applyKeepAlive(bool enabled) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _keepAliveChannel.invokeMethod(enabled ? 'start' : 'stop');
    } catch (_) {
      // Platform channel unavailable (non-Android / older build) → no-op.
    }
  }

  /// Called by [PushService] when the FCM token is obtained, refreshed, or
  /// cleared. Re-registers this device so the server can wake it (C22).
  Future<void> updatePushRegistration({
    required String provider,
    required String? token,
    required bool enabled,
  }) async {
    _pushProvider = provider;
    _pushToken = token;
    _pushEnabled = enabled;
    if (provider == 'fcm' && enabled && token != null && token.isNotEmpty) {
      unawaited(store.writeValue(fcmTokenStorageKey, token));
    } else if (provider == 'none' && !enabled) {
      unawaited(store.deleteValue(fcmTokenStorageKey));
    }
    notifyListeners();
    await _registerDeviceIfPossible();
  }

  // C27: push status surfaced to the Settings → Notifications card.
  String get pushProvider => _pushProvider;

  /// Distributor host for UnifiedPush ("ntfy.example.com"); null otherwise.
  String? get pushEndpointHost =>
      _pushProvider == 'unifiedpush' ? unifiedPushHost(_pushToken) : null;
  bool get pushEnabled => _pushEnabled;
  bool get pushConfigured => _pushEnabled && (_pushToken?.isNotEmpty ?? false);

  /// C22: a chat GUID requested via a notification tap. The shell listens and
  /// opens the conversation (after a delta sync) when possible.
  final ValueNotifier<String?> pendingOpenChat = ValueNotifier<String?>(null);
  void requestOpenChat(String chatGuid) {
    if (tokenRejected.value) return;
    if (chatGuid.isEmpty || chatPreferences.isHidden(chatGuid)) return;
    pendingOpenChat.value = chatGuid;
    // C32: opening a chat dismisses its stacked conversation notification.
    clearChatNotification?.call(chatGuid);
  }

  /// Notification tap entry point: opens the conversation and actively pulls
  /// missed messages (verifying connection liveness even when the app resumed
  /// via `inactive -> resumed` without passing through `paused`).
  void onNotificationOpened(String chatGuid) {
    requestOpenChat(chatGuid);
    if (!hasProfile || _disposed) return;
    unawaited(_recoverAfterNotificationTap(chatGuid));
  }

  Future<void> _recoverAfterNotificationTap(String chatGuid) async {
    if (_disposed || !hasProfile) return;
    if (ws.status != WsStatus.connected) {
      onResume(wasBackgrounded: true);
      return;
    }
    final ok = await _runDeltaSyncInternal(reason: 'notification-tap:$chatGuid');
    if (_disposed || !hasProfile) return;
    if (!ok && ws.status == WsStatus.connected) {
      final alive = await _checkRetainedConnection();
      if (_disposed || !hasProfile) return;
      if (!alive) {
        await selectReachableCandidate(reason: 'notification-tap-recover');
        return;
      }
    }
    unawaited(
      catchUp(reason: 'notification-tap:$chatGuid', minInterval: Duration.zero),
    );
  }

  void clearPendingOpenChat() => pendingOpenChat.value = null;

  /// Whether the realtime WebSocket is currently connected. Used by the push
  /// path to apply BlueBubbles' dedup rule: if the socket is live it already
  /// delivered the event, so the FCM wake is ignored (C22).
  bool get isRealtimeConnected => ws.status == WsStatus.connected;

  // C21u: keep this device "connected" on the server by refreshing its
  // last-seen time every 30s. When the app/network goes away the ticks stop and
  // the device naturally falls out of the server's connected window.
  Timer? _heartbeatTimer;
  void _startDeviceHeartbeat() {
    _heartbeatTimer ??= Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_sendDeviceHeartbeat());
    });
  }

  Future<void> _sendDeviceHeartbeat() async {
    final id = profile?.deviceId;
    final client = api;
    if (tokenRejected.value || client == null || id == null || id.isEmpty) {
      return;
    }
    try {
      await client.deviceHeartbeat(id);
    } on ApiException catch (error) {
      debugPrint(
        'MicaGo heartbeat failed: ${error.code} (${error.statusCode})',
      );
    }
  }

  Future<bool> markRealtimeEventApplied(
    WsEvent event, {
    int localDbWrites = 1,
  }) async {
    final cursor = realtimeCursorForEvent(event);
    final previous = realtimeDiagnostics.lastAppliedEventCursor;
    if (cursor != null && _shouldAdvanceCursor(previous, cursor)) {
      realtimeDiagnostics.lastAppliedEventCursor = cursor;
      await cache.writeMetadata('last_applied_event_cursor', cursor);
    }
    realtimeDiagnostics.lastEventAt = DateTime.now();
    realtimeDiagnostics.eventsPatchedDirectly++;
    realtimeDiagnostics.localDbWrites += localDbWrites;
    await cache.writeMetadata(
      'last_event_at',
      realtimeDiagnostics.lastEventAt!.millisecondsSinceEpoch.toString(),
    );
    await _writeCounter(
      'events_patched_directly',
      realtimeDiagnostics.eventsPatchedDirectly,
    );
    await _writeCounter(
      'realtime_local_db_writes',
      realtimeDiagnostics.localDbWrites,
    );
    notifyListeners();
    return cursor != null;
  }

  Future<void> recordRealtimeFallback({
    bool missingChatGuid = false,
    bool malformed = false,
    bool chatListReload = false,
  }) async {
    realtimeDiagnostics.eventsForcedReload++;
    if (missingChatGuid) realtimeDiagnostics.droppedMissingChatGuid++;
    if (malformed) realtimeDiagnostics.droppedMalformedEvents++;
    if (chatListReload) realtimeDiagnostics.chatListEventReloads++;
    await _writeCounter(
      'events_forced_reload',
      realtimeDiagnostics.eventsForcedReload,
    );
    await _writeCounter(
      'dropped_missing_chat_guid',
      realtimeDiagnostics.droppedMissingChatGuid,
    );
    await _writeCounter(
      'dropped_malformed_events',
      realtimeDiagnostics.droppedMalformedEvents,
    );
    await _writeCounter(
      'chat_list_event_reloads',
      realtimeDiagnostics.chatListEventReloads,
    );
    notifyListeners();
  }

  Future<void> _writeCounter(String key, int value) =>
      cache.writeMetadata(key, '$value');

  Future<void> _loadRealtimeDiagnostics() async {
    realtimeDiagnostics.lastAppliedEventCursor = await cache.readMetadata(
      'last_applied_event_cursor',
    );
    realtimeDiagnostics.lastCatchUpCursor = await cache.readMetadata(
      'last_catch_up_cursor',
    );
    realtimeDiagnostics.lastReconnectReason = await cache.readMetadata(
      'last_reconnect_reason',
    );
    realtimeDiagnostics.lastEventAt = _dateFromMetadata(
      await cache.readMetadata('last_event_at'),
    );
    realtimeDiagnostics.lastReconnectAt = _dateFromMetadata(
      await cache.readMetadata('last_reconnect_at'),
    );
    realtimeDiagnostics.lastCatchUpResultCount =
        int.tryParse(
          await cache.readMetadata('last_catch_up_result_count') ?? '',
        ) ??
        0;
    realtimeDiagnostics.eventsPatchedDirectly =
        int.tryParse(
          await cache.readMetadata('events_patched_directly') ?? '',
        ) ??
        0;
    realtimeDiagnostics.eventsForcedReload =
        int.tryParse(await cache.readMetadata('events_forced_reload') ?? '') ??
        0;
    realtimeDiagnostics.chatListEventReloads =
        int.tryParse(
          await cache.readMetadata('chat_list_event_reloads') ?? '',
        ) ??
        0;
    realtimeDiagnostics.droppedMissingChatGuid =
        int.tryParse(
          await cache.readMetadata('dropped_missing_chat_guid') ?? '',
        ) ??
        0;
    realtimeDiagnostics.droppedMalformedEvents =
        int.tryParse(
          await cache.readMetadata('dropped_malformed_events') ?? '',
        ) ??
        0;
    realtimeDiagnostics.localDbWrites =
        int.tryParse(
          await cache.readMetadata('realtime_local_db_writes') ?? '',
        ) ??
        0;
    realtimeDiagnostics.reconnectCount =
        int.tryParse(await cache.readMetadata('reconnect_count') ?? '') ?? 0;
  }

  DateTime? _dateFromMetadata(String? raw) {
    final millis = int.tryParse(raw ?? '');
    if (millis == null || millis <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(millis);
  }

  bool _shouldAdvanceCursor(String? previous, String next) {
    if (previous == null || previous.isEmpty) return true;
    final prevNum = _numericCursor(previous);
    final nextNum = _numericCursor(next);
    if (prevNum != null && nextNum != null) return nextNum > prevNum;
    if (prevNum != null && nextNum == null) return false;
    return previous != next;
  }

  int? _numericCursor(String cursor) {
    if (!cursor.startsWith('n:')) return null;
    return int.tryParse(cursor.substring(2));
  }

  /// Clears the saved profile and tears down clients.
  Future<void> signOut() async {
    ++_selectionEpoch;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _profile = null;
    _activeCandidate = null;
    _serverReachable = false;
    _syncCursor = null;
    _mutedChats.clear();
    _syncSettings = null;
    _testContactEnabled = null;
    _routeProbes.clear();
    _probingRoutes.clear();
    _switchingRoute = null;
    _foregroundAlertGuids.clear();
    _foregroundAlertGuidOrder.clear();
    pendingOpenChat.value = null;
    _customAvatarPaths.clear();
    _redeemedInvitationCode = null;
    _redeemedProfile = null;
    _pushProvider = 'none';
    _pushToken = null;
    _pushEnabled = false;
    _clearConnectionProblem();
    connectionHealthy.value = false;
    _refresh.dispose();
    unawaited(_applyKeepAlive(false));
    _closeAllApis();
    ws.disconnect();
    notifyListeners();
    final clearMedia = MediaCache.instance.clear();
    await store.clearProfile();
    await store.deleteValue(unifiedPushTokenKey);
    await store.deleteValue(fcmTokenStorageKey);
    await clearSystemNotificationState();
    await (onServerContactsClearRequested?.call() ?? Future<void>.value());
    await cache.clearAll();
    await clearMedia;
  }

  Future<void> setCustomAvatarBytes(String key, Uint8List bytes) async {
    final normalizedKey = key.trim();
    if (normalizedKey.isEmpty || bytes.isEmpty) return;
    final dir = await getApplicationSupportDirectory();
    final avatarDir = Directory(p.join(dir.path, 'custom-avatars'));
    await avatarDir.create(recursive: true);
    final safeKey = normalizedKey.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final dest = File(p.join(avatarDir.path, '$safeKey.png'));
    await dest.writeAsBytes(bytes, flush: true);
    final previous = _customAvatarPaths[normalizedKey];
    _customAvatarPaths[normalizedKey] = dest.path;
    await cache.writeMetadata('$_customAvatarPrefix$normalizedKey', dest.path);
    if (previous != null && previous != dest.path) {
      _deleteFileQuietly(previous);
    }
    notifyListeners();
  }

  Future<void> clearCustomAvatar(String key) async {
    final normalizedKey = key.trim();
    if (normalizedKey.isEmpty) return;
    final previous = _customAvatarPaths.remove(normalizedKey);
    await cache.deleteMetadata('$_customAvatarPrefix$normalizedKey');
    if (previous != null) {
      _deleteFileQuietly(previous);
    }
    notifyListeners();
  }

  void _deleteFileQuietly(String path) {
    unawaited(() async {
      try {
        await File(path).delete();
      } catch (_) {
        // Best-effort cleanup; stale local avatar files should not block the UI.
      }
    }());
  }

  Future<void> _loadCustomAvatars() async {
    final rows = await cache.readMetadataWithPrefix(_customAvatarPrefix);
    _customAvatarPaths
      ..clear()
      ..addEntries(
        rows.entries.map(
          (entry) => MapEntry(
            entry.key.substring(_customAvatarPrefix.length),
            entry.value,
          ),
        ),
      );
  }

  final List<ApiClient> _retiringApis = [];
  final List<Timer> _retiringApiTimers = [];

  void _retireApi(ApiClient old) {
    _retiringApis.add(old);
    late final Timer timer;
    timer = Timer(const Duration(seconds: 30), () {
      _retiringApiTimers.remove(timer);
      if (_retiringApis.remove(old)) {
        old.close();
      }
    });
    _retiringApiTimers.add(timer);
  }

  void _closeAllApis() {
    _api?.close();
    _api = null;
    for (final timer in _retiringApiTimers) {
      timer.cancel();
    }
    _retiringApiTimers.clear();
    for (final old in _retiringApis) {
      old.close();
    }
    _retiringApis.clear();
  }

  void _rebuildApi() {
    final profile = _profile;
    final candidate = profile == null
        ? null
        : (_activeCandidate ??
              connectionCandidatesForProfile(profile).firstOrNull);
    _activeCandidate = candidate;
    if (profile == null || candidate == null || profile.token.isEmpty) {
      _closeAllApis();
      return;
    }
    final pin = profile.pinFor(candidate.baseUrl);
    final existing = _api;
    if (existing != null &&
        existing.baseUrl == candidate.baseUrl &&
        existing.token == profile.token &&
        existing.tlsFingerprint == pin) {
      // Same verified route and credential: keep the existing client so
      // in-flight sends, uploads, and history reads are never aborted.
      return;
    }
    if (existing != null) {
      if (existing.token != profile.token) {
        existing.close();
      } else {
        // Switching routes with the same valid credential: let in-flight
        // requests finish gracefully instead of tearing down their sockets.
        _retireApi(existing);
      }
    }
    _api = ApiClient(
      baseUrl: candidate.baseUrl,
      token: profile.token,
      tlsFingerprint: pin,
      onUnauthorized: () {
        if (_serverReachable && _api?.baseUrl == candidate.baseUrl) {
          rejectCredential(profile);
        }
      },
    );
  }

  void _logConnectionSelection(String message) {
    final line = '${DateTime.now().toIso8601String()} $message';
    debugPrint('[MicaGo connection] $line');
  }

  @override
  void dispose() {
    _disposed = true;
    chatPreferences.dispose();
    messagePreferences.dispose();
    _heartbeatTimer?.cancel();
    _connectionProblemTimer?.cancel();
    _connectivityDebounceTimer?.cancel();
    _deltaRetryTimer?.cancel();
    unawaited(_connectivitySub?.cancel());
    unawaited(_connSub?.cancel());
    _refresh.dispose();
    unawaited(_deltaController.close());
    unawaited(_chatReloadController.close());
    unawaited(_chatSeenController.close());
    unawaited(_foregroundAlertController.close());
    ws.removeListener(_onWebSocketStatusChanged);
    ws.dispose();
    _closeAllApis();
    connectionProblemConfirmed.dispose();
    tokenRejected.dispose();
    connectionHealthy.dispose();
    unawaited(cache.close());
    super.dispose();
  }
}
