import '../../core/ui/linux_context_actions.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/app_dialog.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:confetti/confetti.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/gestures.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router.dart' show appRouteObserver;
import '../../core/app_controller.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/network/websocket_client.dart';
import '../../core/platform/android_emoji_font.dart';
import '../../core/platform/scroll_capture_service.dart';
import 'realtime_event_helpers.dart' as rt;
import '../../core/theme_controller.dart';
import '../../core/storage/local_cache_store.dart';
import '../../core/storage/media_cache.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../../core/ui/keyboard_insets.dart';
import '../../core/ui/top_banner.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:pasteboard/pasteboard.dart';

import '../contacts/contacts_service.dart';
import 'attachment_panel.dart';
import 'chat_composer_input.dart';
import 'attachment_views.dart';
import 'avatar.dart';
import 'avatar_crop_screen.dart';
import 'chat_service.dart';
import '../settings/message_display_controller.dart';
import 'emoji_catalog.dart';
import 'emoji_text.dart';
import 'image_input_helpers.dart';
import 'message_debug_sheet.dart';
import 'message_display.dart';
import 'message_render.dart';
import 'message_transfer_frame.dart';
import 'media_viewer.dart';
import 'send_effects.dart';
import 'models/chat_summary.dart';
import 'models/merged_chat.dart';
import 'models/message_model.dart';
import 'voice_recorder.dart';
import 'route_label.dart';
import 'store/thread_presentation.dart';
import 'url_preview.dart';
import 'thread_controller.dart';
import 'thread_scroll_memory.dart';

/// Real message thread (C2): history, attachments, optimistic text send, and
/// realtime updates. Clean Material chat UI — not an iMessage clone.
///
/// C21: the screen is opened on a [MergedChat] — a contact-level conversation
/// that may have several real server chats ("routes": iMessage, SMS, …). The
/// thread shows one route at a time (the active route's real `chat.guid`); a
/// route selector in the header switches between them. Sends always target the
/// active route's real GUID with its server-authoritative send capabilities.
class MessageThreadScreen extends StatefulWidget {
  final MergedChat merged;
  final String? initialRouteGuid;
  final int openRequestId;

  /// When true, render as a detail pane (slim header, no Scaffold/back button)
  /// for the two-pane tablet layout.
  final bool embedded;
  final bool flatSplitView;
  final double? embeddedHeaderHeight;

  const MessageThreadScreen({
    super.key,
    required this.merged,
    this.initialRouteGuid,
    this.openRequestId = 0,
    this.embedded = false,
    this.flatSplitView = false,
    this.embeddedHeaderHeight,
  });

  @override
  State<MessageThreadScreen> createState() => _MessageThreadScreenState();
}

class _MessageThreadScreenState extends State<MessageThreadScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin, RouteAware {
  PageRoute<dynamic>? _subscribedRoute;
  bool _coveredByPageRoute = false;
  late ThreadController _controller;
  Object? _presentationSignature;
  List<ThreadViewItem> _presentationItems = const [];
  List<AttachmentModel> _threadImages = const [];
  final _scroll = ScrollController();
  late final ScrollCaptureRegistration _scrollCapture;
  late final LocalCacheStore _cache;
  final Key _centerKey = const ValueKey('thread-center-sliver');
  final GlobalKey _scrollViewportKey = GlobalKey();
  String? _anchorItemKey;
  int _unreadWhileScrolledUp = 0;
  bool _restoringScrollPosition = false;
  final Set<String> _knownMessageKeys = {};
  int _latestKnownTimestamp = 0;
  String? _lastTailItemKey;
  final _composer = TextEditingController();
  final _composerHasText = ValueNotifier<bool>(false);
  final Map<String, GlobalKey> _messageKeys = {};
  late final ConfettiController _confettiController;
  final SendEffectController _sendEffects = SendEffectController();
  final Map<String, int> _effectTriggers = {};
  bool _showJumpToBottom = false;
  String? _flashGuid;
  bool _composerFocused = false;
  bool _hasOtherUnreadChats = false;
  late final AnimationController _timestampRevealController;
  double _timestampRevealProgress = 0;
  bool _timestampRevealDragging = false;
  double _timestampRevealDragX = 0;
  double _timestampRevealDragY = 0;

  // C75: the real, measured height of the bottom overlay (staged strip +
  // composer/voice bar + any open panel). The list padding used a CONSTANT
  // 104/96 baseline while the composer's height actually varies — it grows up
  // to 5 lines while typing, the voice bars are a different height, and the two
  // theme variants differ — so the gap between the newest bubble and the pill
  // changed constantly (忽远忽近). Measuring keeps that gap fixed by
  // construction.
  double _bottomOverlayHeight = 104;

  // C63: entrance animation bookkeeping — only genuinely *new* rows animate.
  // The first loaded render (history) is the baseline and never animates.
  final Set<String> _entranceSeenKeys = {};
  bool _entranceBaselineTaken = false;

  // C64: multi-select. Entering select mode slides incoming bubbles right and
  // reveals check circles on the left — same animated-progress pattern as the
  // timestamp reveal, just mirrored.
  bool _selectMode = false;
  final Set<String> _selectedGuids = {};
  AttachmentModel? _selectedSingleAttachment;
  late final AnimationController _selectModeController;

  // C47: the open thread is the single authority on "the user has seen this
  // conversation". It advances the read watermark for every route on open, on
  // each arriving message (any route), and on resume — while the app is
  // foreground. Ingestion never clears a dot, so this is what makes it clear.
  late Set<String> _routeGuids;
  StreamSubscription<WsEvent>? _seenWsSub;
  StreamSubscription<MessageModel>? _seenDeltaSub;

  /// The real server chat currently being viewed/sent on. Defaults to the
  /// merged conversation's preferred route (iMessage first); switchable when the
  /// contact has more than one route.
  late ChatSummary _active;

  @override
  void initState() {
    super.initState();
    _composer.addListener(_onComposerTextChanged);
    _confettiController = ConfettiController(
      duration: const Duration(milliseconds: 1400),
    );
    _timestampRevealController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (mounted) {
            setState(() {
              _timestampRevealProgress = _timestampRevealController.value;
            });
          }
        });
    _selectModeController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
        )..addListener(() {
          if (mounted) setState(() {});
        });
    _active = _resolveInitialRoute(widget.merged, widget.initialRouteGuid);
    _routeGuids = widget.merged.routes.map((r) => r.guid).toSet();
    final app = context.read<AppController>();
    _cache = app.cache;
    // C64: warm the action-capabilities cache so the first long-press menu is
    // complete and instant.
    final api = app.api;
    if (api != null) prefetchMessageActionCapabilities(api, force: true);
    _controller = _createController(app, _active)
      ..addListener(_onControllerChanged)
      ..start();
    unawaited(_restoreSavedReadingPosition());
    app.setActiveChatGuids(_controller.threadGuids, owner: this);
    WidgetsBinding.instance.addObserver(this);
    // C43/C47: opening a thread is the authoritative read event — advance the
    // read watermark for every route so the unread dot clears, and keep it
    // caught up as messages arrive on any route while the thread is foreground.
    unawaited(app.markChatsViewed(_controller.threadGuids));
    _seenDeltaSub = app.deltaMessages.listen((m) {
      if (m.chatGuid != null && _controller.threadGuids.contains(m.chatGuid)) {
        _markViewedIfForeground(route: m.chatGuid, upTo: m.dateCreated);
      }
      unawaited(_refreshOtherUnreadChats());
    });
    _seenWsSub = app.ws.events.listen((e) {
      if (e.type == 'capabilities:updated') {
        final api = app.api;
        if (api != null) prefetchMessageActionCapabilities(api, force: true);
      }
      final guid = rt.chatGuidFromWsEvent(e);
      if (guid != null && _controller.threadGuids.contains(guid)) {
        _markViewedIfForeground(
          route: guid,
          upTo: rt.messageFromWsEvent(e)?.dateCreated,
        );
      }
      if (e.type == 'message:new' || e.type == 'message:update') {
        unawaited(_refreshOtherUnreadChats());
      }
    });
    _scroll.addListener(_onScroll);
    // The chat area's rounded top corners and the composer overlay would repeat
    // in every stitched tile of a scrolling screenshot.
    _scrollCapture = ScrollCaptureService.register(
      _scroll,
      topInset: () => 24,
      bottomInset: () => _bottomOverlayHeight + _keyboardInset(context),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_refreshOtherUnreadChats());
    });
  }

  ChatSummary _resolveInitialRoute(
    MergedChat merged,
    String? initialRouteGuid,
  ) {
    final target = initialRouteGuid?.trim();
    if (target != null && target.isNotEmpty) {
      for (final route in merged.routes) {
        if (route.guid == target) return route;
      }
    }
    return merged.primary;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && !identical(route, _subscribedRoute)) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didUpdateWidget(covariant MessageThreadScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    _routeGuids = widget.merged.routes.map((r) => r.guid).toSet();
    final requested = widget.initialRouteGuid?.trim();
    if (widget.openRequestId != oldWidget.openRequestId &&
        requested != null &&
        requested.isNotEmpty) {
      final matched = widget.merged.routes
          .where((r) => r.guid == requested)
          .firstOrNull;
      if (matched != null) {
        if (matched.guid != _active.guid) {
          _switchRoute(matched);
        } else {
          _active = matched;
        }
        return;
      }
    }
    final current = widget.merged.routes
        .where((r) => r.guid == _active.guid)
        .firstOrNull;
    if (current != null) {
      _active = current;
    } else {
      _switchRoute(_resolveInitialRoute(widget.merged, widget.initialRouteGuid));
    }
  }

  @override
  void didPushNext() {
    _captureAndSaveReadingPosition();
    _coveredByPageRoute = true;
    _controller.app.clearActiveChatGuids(owner: this);
  }

  @override
  void didPopNext() {
    _coveredByPageRoute = false;
    _controller.app.setActiveChatGuids(_controller.threadGuids, owner: this);
    _markViewedIfForeground();
  }

  /// Advance the read watermark for this contact's routes, but only while the
  /// app is actually in the foreground — a message landing while backgrounded
  /// (even with this thread mounted) must still light the dot (C45/C47).
  void _markViewedIfForeground({String? route, int? upTo}) {
    if (!mounted || _coveredByPageRoute) return;
    final app = context.read<AppController>();
    if (!app.isForeground) return;
    unawaited(
      app
          .markChatsViewed(
            route == null ? _controller.threadGuids : [route],
            upTo: upTo,
          )
          .then((_) => _refreshOtherUnreadChats()),
    );
  }

  Future<void> _refreshOtherUnreadChats() async {
    if (!mounted) return;
    final app = context.read<AppController>();
    final contacts = context.read<ContactsService>();
    final chats = await app.cache.listChats();
    final merged = mergeChatsByContact(chats, contacts.contactIdFor);
    final hasOtherUnread = merged.any(
      (m) =>
          m.hasUnread &&
          !m.routes.any((route) => _routeGuids.contains(route.guid)),
    );
    if (!mounted || hasOtherUnread == _hasOtherUnreadChats) return;
    setState(() => _hasOtherUnreadChats = hasOtherUnread);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _captureAndSaveReadingPosition();
      // C50: close the keyboard before backgrounding. Otherwise a retained focus
      // can leave a stale MediaQuery.viewInsets.bottom on resume — a blank gap
      // above the composer that never collapses until the field is tapped again.
      FocusManager.instance.primaryFocus?.unfocus();
      if (_composerFocused && mounted) {
        setState(() => _composerFocused = false);
      }
    }
    // Resuming with this thread on screen means the user is now looking at it —
    // catch the watermark up so anything that arrived while backgrounded clears,
    // and recompute the layout so any stale bottom inset is dropped.
    if (state == AppLifecycleState.resumed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _markViewedIfForeground();
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  // C21: switch the active send/view route. The thread is bound to a single
  // chat GUID, so we tear down the controller and rebuild it on the new route's
  // real GUID. Staged attachments carry over; the composer text is preserved.
  void _switchRoute(ChatSummary route) {
    if (route.guid == _active.guid) return;
    _captureAndSaveReadingPosition();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    final app = context.read<AppController>();
    setState(() {
      _active = route;
      _resetScrollTrackingState();
      _controller = _createController(app, route)
        ..addListener(_onControllerChanged)
        ..start();
      app.setActiveChatGuids(_controller.threadGuids, owner: this);
      unawaited(app.markChatsViewed(_controller.threadGuids));
    });
    unawaited(_restoreSavedReadingPosition());
  }

  /// C68 (beta): when merged view is on for this contact, the thread displays
  /// every iMessage route together; sends still go to the active route.
  ThreadController _createController(AppController app, ChatSummary route) {
    final imessageGuids = widget.merged.routes
        .where((r) => r.service == ChatService.imessage)
        .map((r) => r.guid)
        .toSet();
    final mergedOn =
        imessageGuids.length > 1 &&
        imessageGuids.contains(route.guid) &&
        app.isMergedDisplayEnabled(widget.merged.localCustomizationKey);
    return ThreadController(
      app: app,
      chatGuid: route.guid,
      mergedGuids: mergedOn ? imessageGuids : const {},
    );
  }

  /// Rebuilds the controller in place after the merged-view toggle changes.
  void _rebuildActiveController() {
    _captureAndSaveReadingPosition();
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    final app = context.read<AppController>();
    setState(() {
      _resetScrollTrackingState();
      _controller = _createController(app, _active)
        ..addListener(_onControllerChanged)
        ..start();
      app.setActiveChatGuids(_controller.threadGuids, owner: this);
      unawaited(app.markChatsViewed(_controller.threadGuids));
    });
    unawaited(_restoreSavedReadingPosition());
  }

  void _resetScrollTrackingState() {
    _anchorItemKey = null;
    _unreadWhileScrolledUp = 0;
    _showJumpToBottom = false;
    _knownMessageKeys.clear();
    _latestKnownTimestamp = 0;
    _lastTailItemKey = null;
    _entranceBaselineTaken = false;
    _entranceSeenKeys.clear();
  }

  @override
  void dispose() {
    _captureAndSaveReadingPosition();
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _seenWsSub?.cancel();
    _seenDeltaSub?.cancel();
    _scroll.removeListener(_onScroll);
    _controller.removeListener(_onControllerChanged);
    _scrollCapture.dispose();
    _controller.dispose();
    _scroll.dispose();
    _composer.dispose();
    _composerHasText.dispose();
    _confettiController.dispose();
    _timestampRevealController.dispose();
    _selectModeController.dispose();
    _sendEffects.dispose();
    _recorder.dispose();
    _controller.app.clearActiveChatGuids(owner: this);
    super.dispose();
  }

  void _onComposerTextChanged() {
    _composerHasText.value = _composer.text.trim().isNotEmpty;
  }

  String get _threadMemoryKey {
    final key = widget.merged.localCustomizationKey;
    return key.isNotEmpty ? key : _active.guid;
  }

  double get _distanceFromBottom {
    if (!_scroll.hasClients) return 0;
    return (_scroll.position.pixels - _scroll.position.minScrollExtent).clamp(
      0.0,
      double.infinity,
    );
  }

  bool get _isScrolledUp =>
      _controller.viewingHistoricalWindow || _distanceFromBottom > 120;

  void _onControllerChanged() {
    if (!mounted) return;
    final msgs = _controller.messages;
    if (msgs.isEmpty) return;

    if (_knownMessageKeys.isEmpty) {
      for (final m in msgs) {
        _knownMessageKeys.add(_controller.presentationKeyFor(m));
        final ts = m.dateCreated ?? 0;
        if (ts > _latestKnownTimestamp) _latestKnownTimestamp = ts;
      }
      return;
    }

    var newIncomingCount = 0;
    var hasNewTailMessage = false;
    var hasNewOutgoing = false;
    var maxTs = _latestKnownTimestamp;

    for (final m in msgs) {
      final key = _controller.presentationKeyFor(m);
      if (_knownMessageKeys.add(key)) {
        final ts = m.dateCreated ?? 0;
        if (ts >= _latestKnownTimestamp) {
          hasNewTailMessage = true;
          if (m.isFromMe) {
            hasNewOutgoing = true;
          } else {
            newIncomingCount++;
          }
        }
        if (ts > maxTs) maxTs = ts;
      }
    }
    _latestKnownTimestamp = maxTs;

    if (!hasNewTailMessage) return;

    if (hasNewOutgoing) {
      // Sending a message always brings the user back to the live bottom.
      if (_anchorItemKey != null || _unreadWhileScrolledUp > 0) {
        setState(() {
          _anchorItemKey = null;
          _unreadWhileScrolledUp = 0;
          _showJumpToBottom = false;
        });
      }
      ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          unawaited(
            _scroll.animateTo(
              _scroll.position.minScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            ),
          );
        }
      });
      return;
    }

    if (_isScrolledUp) {
      // Latch the anchor to the previous bottom item on the first incoming
      // message while scrolled up so newly arrived messages grow downward in
      // the negative sliver without shifting the user's current viewport.
      final needsLatch = _anchorItemKey == null && _lastTailItemKey != null;
      final shift = needsLatch ? _bottomInset(context) : 0.0;
      setState(() {
        if (needsLatch) _anchorItemKey = _lastTailItemKey;
        if (newIncomingCount > 0) _unreadWhileScrolledUp += newIncomingCount;
        _showJumpToBottom = true;
      });
      if (needsLatch && _scroll.hasClients) {
        // Transferring bottomInset from the center sliver to the negative
        // sliver shifts center coordinates by -bottomInset; compensate once so
        // the viewport stays pixel-locked.
        _scroll.position.correctPixels(_scroll.position.pixels - shift);
      }
    } else if (_anchorItemKey != null) {
      // User was near the bottom of a restored anchor — gently follow the new
      // tail message.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          unawaited(
            _scroll.animateTo(
              _scroll.position.minScrollExtent,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
            ),
          );
        }
      });
    }
  }

  Future<void> _restoreSavedReadingPosition() async {
    final memoryKey = _threadMemoryKey;
    final controller = _controller;
    _restoringScrollPosition = true;
    try {
      await ThreadScrollMemory.ensureHydrated(_cache);
      if (!mounted || !identical(_controller, controller)) return;
      final saved = ThreadScrollMemory.read(memoryKey);
      if (saved == null) return;

      final restored = await controller.restoreAroundMessage(saved.messageKey);
      if (!mounted || !identical(_controller, controller) || !restored) return;

      final cleanGuid = saved.messageKey.contains('\u001f')
          ? saved.messageKey.split('\u001f').last
          : saved.messageKey;
      final match = controller.messages
          .where((m) => m.serverKey == saved.messageKey || m.guid == cleanGuid)
          .firstOrNull;
      if (match == null) return;

      // If the saved message is already the newest message and we are on the
      // live tail, staying in standard bottom mode is identical and cleaner.
      final newest = controller.messages.lastOrNull;
      if (!controller.viewingHistoricalWindow &&
          newest != null &&
          newest.serverKey == match.serverKey) {
        ThreadScrollMemory.save(_cache, memoryKey, null);
        return;
      }

      final anchorKey = 'msg:${controller.presentationKeyFor(match)}';
      setState(() {
        _anchorItemKey = anchorKey;
        _showJumpToBottom = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !identical(_controller, controller) || !_scroll.hasClients) {
        return;
      }
      final pos = _scroll.position;
      final target = (-_bottomInset(context) - saved.offsetFromBottom).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    } finally {
      _restoringScrollPosition = false;
    }
  }

  void _captureAndSaveReadingPosition() {
    if (_restoringScrollPosition || !_scroll.hasClients) return;
    if (_presentationItems.isEmpty) return;
    final distanceFromBottom = _distanceFromBottom;
    if (distanceFromBottom < 80 && !_controller.viewingHistoricalWindow) {
      ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
      return;
    }

    final viewportBox =
        _scrollViewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.attached || !viewportBox.hasSize) {
      return;
    }
    final viewportTopLeft = viewportBox.localToGlobal(Offset.zero);
    final viewportTop = viewportTopLeft.dy;
    final composerTop =
        viewportTop + viewportBox.size.height - _bottomInset(context);

    MessageViewItem? best;
    double bestBottom = double.negativeInfinity;

    for (var i = _presentationItems.length - 1; i >= 0; i--) {
      final item = _presentationItems[i];
      if (item is! MessageViewItem) continue;
      final key =
          _messageKeys[item.message.serverKey] ??
          _messageKeys[item.presentationKey];
      final ctx = key?.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final bottom = top + box.size.height;
      // Ignore items completely above the viewport or completely below the
      // composer edge.
      if (bottom <= viewportTop || top >= composerTop) continue;
      if (bottom > bestBottom) {
        bestBottom = bottom;
        best = item;
      }
    }

    if (best == null || best.message.serverKey.isEmpty) return;
    final offset = (composerTop - bestBottom).clamp(-160.0, 160.0);
    ThreadScrollMemory.save(
      _cache,
      _threadMemoryKey,
      ThreadScrollAnchor(
        messageKey: best.message.serverKey,
        offsetFromBottom: offset,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  void _maybeCollapseAnchorAtBottom() {
    if (_restoringScrollPosition ||
        _anchorItemKey == null ||
        _controller.viewingHistoricalWindow ||
        !_scroll.hasClients) {
      return;
    }
    if (_distanceFromBottom < 12) {
      setState(() {
        _anchorItemKey = null;
        _unreadWhileScrolledUp = 0;
        _showJumpToBottom = false;
      });
      _scroll.position.correctPixels(0);
      ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
    }
  }

  // The list is reversed (newest at the bottom), so the *top* of the history is
  // near maxScrollExtent. Auto-load older pages up to the Mac sync window;
  // beyond that, the user taps the top "Load more" button.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final distFromBottom = _distanceFromBottom;
    final clearUnread =
        distFromBottom < 80 &&
        !_controller.viewingHistoricalWindow &&
        _unreadWhileScrolledUp > 0;
    final nextUnread = clearUnread ? 0 : _unreadWhileScrolledUp;
    final showJump =
        distFromBottom > 420 ||
        _controller.viewingHistoricalWindow ||
        nextUnread > 0;
    if ((showJump != _showJumpToBottom || clearUnread) && mounted) {
      setState(() {
        _showJumpToBottom = showJump;
        _unreadWhileScrolledUp = nextUnread;
      });
    }
    final distFromTop = _scroll.position.maxScrollExtent - _scroll.position.pixels;
    if (distFromTop <= 360) {
      _controller.loadOlder(manual: false);
    }
  }

  void _playMessageEffect(MessageSendEffect effect, String effectKey) {
    if (effect == MessageSendEffect.none || effectKey.isEmpty) return;
    // Confetti keeps the dedicated package; the other screen effects play on the
    // top overlay; bubble effects (+ invisible-ink toggle) bump a per-message
    // trigger the bubble listens to.
    if (effect == MessageSendEffect.confetti) {
      _confettiController.play();
      return;
    }
    if (isScreenSendEffect(effect)) {
      _sendEffects.play(effect);
      return;
    }
    setState(() {
      _effectTriggers[effectKey] = (_effectTriggers[effectKey] ?? 0) + 1;
    });
  }

  GlobalKey _messageKey(String presentationKey, String guid) {
    final key = _messageKeys.putIfAbsent(presentationKey, GlobalKey.new);
    if (guid.isNotEmpty) _messageKeys[guid] = key;
    return key;
  }

  Future<void> _scrollToBottom() async {
    ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
    if (_unreadWhileScrolledUp > 0 && mounted) {
      setState(() => _unreadWhileScrolledUp = 0);
    }
    if (_controller.viewingHistoricalWindow) {
      await _controller.jumpToLatest();
      if (!mounted) return;
      setState(() {
        _anchorItemKey = null;
        _showJumpToBottom = false;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted && _scroll.hasClients) {
        _scroll.jumpTo(_scroll.position.minScrollExtent);
      }
      return;
    }
    if (!_scroll.hasClients) return;
    await _scroll.animateTo(
      _scroll.position.minScrollExtent,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
    if (mounted) _maybeCollapseAnchorAtBottom();
  }

  Future<void> _jumpToMessage(String? guid) async {
    if (guid == null || guid.isEmpty) return;
    final cleanGuid = guid.contains('\u001f') ? guid.split('\u001f').last : guid;
    MessageModel? findMatch() {
      final exact = _controller.messages
          .where((m) => m.serverKey == guid || m.guid == cleanGuid)
          .toList();
      return exact.isEmpty ? null : exact.first;
    }

    var match = findMatch();
    if (match == null) {
      final loaded = await _controller.loadAroundMessage(guid);
      if (!mounted) return;
      if (loaded) {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        match = findMatch();
      }
    }
    if (match == null) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.quotedNotLoaded'),
      );
      return;
    }

    final identity = match.serverKey;
    final presentationKey = _controller.presentationKeyFor(match);
    final itemKey = 'msg:$presentationKey';
    BuildContext? targetContext = _messageKeys[identity]?.currentContext;

    if (targetContext == null && _scroll.hasClients) {
      // Anchor the center sliver directly on the target message so even a
      // 500-message thread mounts the exact row on the next frame.
      final idx = _presentationItems.indexWhere((it) => it.key == itemKey);
      if (idx >= 0) {
        if (idx < _presentationItems.length - 1) {
          setState(() {
            _anchorItemKey = itemKey;
            _showJumpToBottom = true;
          });
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted || !_scroll.hasClients) return;
          final pos = _scroll.position;
          _scroll.jumpTo(
            (-_bottomInset(context) * 0.5).clamp(
              pos.minScrollExtent,
              pos.maxScrollExtent,
            ),
          );
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
          targetContext = _messageKeys[identity]?.currentContext;
        } else {
          _scroll.jumpTo(_scroll.position.minScrollExtent);
          await WidgetsBinding.instance.endOfFrame;
          if (!mounted) return;
          targetContext = _messageKeys[identity]?.currentContext;
        }
      }
    }

    if (targetContext == null || !targetContext.mounted) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.quotedNotLoaded'),
      );
      return;
    }
    await Scrollable.ensureVisible(
      targetContext,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      alignment: 0.42,
    );
    if (!mounted) return;
    setState(() => _flashGuid = identity);
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (mounted && _flashGuid == identity) setState(() => _flashGuid = null);
    });
  }

  // C21c: staged attachments selected via the BlueBubbles-style panel, sent on
  // the next Send. The + toggles the panel instead of opening a picker directly.
  bool _attachOpen = false;
  // C24: the emoji panel is now a bottom panel (below the composer), mutually
  // exclusive with the attachment panel.
  bool _emojiOpen = false;
  bool _draggingFiles = false;
  final List<StagedAttachment> _staged = [];

  void _toggleAttachPanel() {
    if (!_canSendAttachments) return;
    if (isLinuxDesktop) {
      unawaited(_pickLinuxFiles());
      return;
    }
    final opening = !_attachOpen;
    if (opening) FocusScope.of(context).unfocus();
    setState(() {
      _attachOpen = opening;
      if (_attachOpen) _emojiOpen = false; // mutually exclusive
    });
  }

  Future<void> _pickLinuxFiles() async {
    try {
      final chatGuid = _active.guid;
      final paths = await LinuxDesktop.pickFiles(
        MicaLocalizations.of(context).t('chat.chooseFiles'),
      );
      await _stageAttachmentPaths(paths, chatGuid);
    } catch (error) {
      if (mounted) {
        TopBanner.show(
          context,
          MicaLocalizations.of(
            context,
          ).t('chat.filesFailed').replaceAll('{error}', '$error'),
          kind: TopBannerKind.error,
        );
      }
    }
  }

  Future<void> _stageAttachmentPaths(
    Iterable<String> paths,
    String chatGuid,
  ) async {
    if (!mounted || _active.guid != chatGuid || !_canSendAttachments) return;
    final picked = <StagedAttachment>[];
    Object? failure;
    for (final path in paths.toSet()) {
      try {
        final uri = Uri.tryParse(path);
        final file = uri?.scheme == 'file' ? File.fromUri(uri!) : File(path);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) {
          throw FileSystemException('Not a readable file', file.path);
        }
        picked.add(
          StagedAttachment.file(
            path: file.path,
            size: stat.size,
            filename: file.uri.pathSegments.last,
          ),
        );
      } catch (error) {
        failure = error;
      }
    }
    if (!mounted || _active.guid != chatGuid || !_canSendAttachments) return;
    if (picked.isNotEmpty) _onPicked(picked);
    if (failure != null) _showAttachmentImportError(failure);
  }

  void _showAttachmentImportError(Object error) {
    TopBanner.show(
      context,
      MicaLocalizations.of(
        context,
      ).t('chat.prepareAttachmentFailed').replaceAll('{error}', '$error'),
      kind: TopBannerKind.error,
    );
  }

  bool _pastingAttachments = false;

  Future<bool> _pasteAttachments() async {
    if (_pastingAttachments) return true;
    _pastingAttachments = true;
    final chatGuid = _active.guid;
    try {
      if (isLinuxDesktop) {
        final native = await LinuxDesktop.readClipboardAttachments();
        if (!mounted || _active.guid != chatGuid) return true;
        if (native != null) {
          if (native.paths.isNotEmpty) {
            if (!_canSendAttachments) {
              TopBanner.show(
                context,
                MicaLocalizations.of(context).t('chat.attachmentsNotAllowed'),
              );
            } else {
              await _stageAttachmentPaths(native.paths, chatGuid);
            }
            return true;
          }
          final bytes = native.imageBytes;
          if (bytes != null && bytes.isNotEmpty) {
            final mime =
                detectImageMimeType(bytes) ?? native.mimeType ?? 'image/png';
            _onKeyboardContentInserted(
              KeyboardInsertedContent(mimeType: mime, uri: '', data: bytes),
            );
            return true;
          }
        }
      }
      // Android clipboard file URIs need ContentResolver access. The existing
      // share channel copies them to the app cache without loading them in RAM.
      final paths = Platform.isAndroid
          ? await const MethodChannel(
                  'micago/share',
                ).invokeListMethod<String>('readClipboardFiles') ??
                const <String>[]
          : await Pasteboard.files();
      if (!mounted || _active.guid != chatGuid) return true;
      if (paths.isNotEmpty) {
        if (!_canSendAttachments) {
          TopBanner.show(
            context,
            MicaLocalizations.of(context).t('chat.attachmentsNotAllowed'),
          );
        } else {
          await _stageAttachmentPaths(paths, chatGuid);
        }
        return true;
      }
      final bytes = await Pasteboard.image;
      if (!mounted || _active.guid != chatGuid) return true;
      if (bytes == null || bytes.isEmpty) return false;
      final mime = detectImageMimeType(bytes) ?? 'image/png';
      _onKeyboardContentInserted(
        KeyboardInsertedContent(mimeType: mime, uri: '', data: bytes),
      );
      return true;
    } on MissingPluginException {
      return false;
    } catch (error) {
      if (mounted && _active.guid == chatGuid) {
        _showAttachmentImportError(error);
      }
      return true;
    } finally {
      _pastingAttachments = false;
    }
  }

  // C24: open/close the bottom emoji panel. Opening it closes the attachment
  // panel and dismisses the keyboard so the panel takes the keyboard's place.
  void _toggleEmojiPanel() {
    final opening = !_emojiOpen;
    if (opening) FocusScope.of(context).unfocus();
    setState(() {
      _emojiOpen = opening;
      if (_emojiOpen) _attachOpen = false;
    });
  }

  // When the user taps into the text field, the keyboard returns — close the
  // bottom panels so they don't overlap.
  void _onInputFocused() {
    if (_emojiOpen || _attachOpen) {
      setState(() {
        _emojiOpen = false;
        _attachOpen = false;
      });
    }
  }

  void _onComposerFocusChanged(bool focused) {
    if (_composerFocused == focused) return;
    setState(() => _composerFocused = focused);
  }

  bool _closeBottomPanelIfOpen() {
    if (!_emojiOpen && !_attachOpen) return false;
    setState(() {
      _emojiOpen = false;
      _attachOpen = false;
    });
    return true;
  }

  // Insert an emoji at the caret (or append), and remember it as a recent.
  void _insertEmoji(String emoji) {
    final sel = _composer.selection;
    final text = _composer.text;
    if (sel.isValid && sel.start >= 0) {
      final newText = text.replaceRange(sel.start, sel.end, emoji);
      _composer.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: sel.start + emoji.length),
      );
    } else {
      _composer.text = text + emoji;
      _composer.selection = TextSelection.collapsed(
        offset: _composer.text.length,
      );
    }
    EmojiPanel.remember(emoji);
  }

  void _onPicked(List<StagedAttachment> picked) {
    _stageValidatedAttachments(picked, collapsePanel: true);
  }

  void _stageValidatedAttachments(
    List<StagedAttachment> incoming, {
    required bool collapsePanel,
    bool closeEmoji = false,
  }) {
    final accepted = <StagedAttachment>[];
    var rejectedOversized = false;
    for (final item in incoming) {
      if (item.size > maxOutgoingAttachmentBytes) {
        rejectedOversized = true;
        continue;
      }
      accepted.add(item);
    }
    if (accepted.isNotEmpty) {
      setState(() {
        _staged.addAll(accepted);
        if (collapsePanel) _attachOpen = false;
        if (closeEmoji) _emojiOpen = false;
      });
      final chatGuid = _active.guid;
      for (final item in accepted) {
        if (item.isImage && item.previewAspectRatio == null) {
          unawaited(_populateStagedAspectRatio(item, chatGuid));
        }
      }
    }
    if (rejectedOversized && mounted) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.attachmentTooLarge'),
        kind: TopBannerKind.error,
      );
    }
  }

  Future<void> _populateStagedAspectRatio(
    StagedAttachment item,
    String chatGuid,
  ) async {
    final ratio = await probeImageAspectRatio(
      bytes: item.bytes,
      path: item.path,
    );
    if (ratio == null || !mounted || _active.guid != chatGuid) return;
    final index = _staged.indexWhere((s) => identical(s, item));
    if (index < 0) return;
    setState(() {
      _staged[index] = _staged[index].withAspectRatio(ratio);
    });
  }

  void _onKeyboardContentInserted(KeyboardInsertedContent content) {
    if (!_canSendAttachments) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.attachmentsNotAllowed'),
      );
      return;
    }
    final bytes = content.data;
    if (bytes == null || bytes.isEmpty) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.keyboardMediaFailed'),
        kind: TopBannerKind.error,
      );
      return;
    }
    final detectedMime = detectImageMimeType(bytes);
    final effectiveMime = detectedMime ?? content.mimeType;
    final filename =
        'keyboard_${DateTime.now().millisecondsSinceEpoch}${extensionForImageMime(effectiveMime)}';
    _stageValidatedAttachments(
      [StagedAttachment(bytes: bytes, filename: filename)],
      collapsePanel: true,
      closeEmoji: true,
    );
  }

  // Toggle a gallery asset in/out of the staged selection (multi-select), like
  // BlueBubbles' tap-to-select. Keeps the panel open so more can be selected.
  final Set<String> _selectingAssets = {};

  Future<void> _toggleAsset(AssetEntity asset) async {
    if (!_selectingAssets.add(asset.id)) return;
    try {
      final existing = _staged.indexWhere((s) => s.sourceId == asset.id);
      if (existing >= 0) {
        setState(() => _staged.removeAt(existing));
        return;
      }
      final file = await asset.originFile;
      if (file == null) return;
      final size = await file.length();
      if (size > maxOutgoingAttachmentBytes) {
        if (mounted) {
          TopBanner.show(
            context,
            MicaLocalizations.of(context).t('chat.attachmentTooLarge'),
            kind: TopBannerKind.error,
          );
        }
        return;
      }
      final aspect = asset.width > 0 && asset.height > 0
          ? asset.width / asset.height
          : 1.0;
      final thumbnail = await asset.thumbnailDataWithSize(
        ThumbnailSize(360, (360 / aspect).round().clamp(1, 1440)),
      );
      final name = await asset.titleAsync;
      if (!mounted) return;
      setState(() {
        _staged.add(
          StagedAttachment.file(
            path: file.path,
            size: size,
            thumbnail: thumbnail,
            previewAspectRatio: aspect,
            filename: name.isNotEmpty ? name : '${asset.id}.jpg',
            sourceId: asset.id,
          ),
        );
      });
    } catch (error) {
      if (mounted) {
        TopBanner.show(
          context,
          MicaLocalizations.of(
            context,
          ).t('chat.prepareAttachmentFailed').replaceAll('{error}', '$error'),
          kind: TopBannerKind.error,
        );
      }
    } finally {
      _selectingAssets.remove(asset.id);
    }
  }

  void _removeStaged(int index) {
    setState(() => _staged.removeAt(index));
  }

  // Send staged attachments (multi) and/or text. Gated by the server's explicit
  // capabilities; the server is the final authority.
  Future<void> _send() async {
    final text = _composer.text.trim();
    final staged = List<StagedAttachment>.from(_staged);
    final controller = _controller;
    if ((text.isNotEmpty && _canSendText) ||
        (staged.isNotEmpty && _canSendAttachments)) {
      if (controller.viewingHistoricalWindow) {
        await controller.jumpToLatest();
      }
      ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
    }
    if (text.isNotEmpty && _canSendText) {
      _composer.clear();
      unawaited(controller.send(text));
    }
    if (staged.isNotEmpty && _canSendAttachments) {
      setState(() => _staged.clear());
      await controller.sendAttachments(staged);
      if (mounted) _showAttachErrorIfAny();
    }
  }

  // C37: voice messages — record to a temp m4a and ship it through the existing
  // send-attachment path. Mic permission is requested on first record.
  final VoiceRecorder _recorder = VoiceRecorder();
  bool _recording = false;
  bool _voiceBusy = false;
  ({Uint8List bytes, String filename})? _pendingVoice;
  Duration _pendingVoiceDuration = Duration.zero;
  List<double> _pendingVoiceLevels = const [];

  Future<void> _startVoice() async {
    if (_recording || _voiceBusy) return;
    if (!_canSendAttachments) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.attachmentsNotAllowed'),
      );
      return;
    }
    setState(() {
      _voiceBusy = true;
      if (isLinuxDesktop) {
        _emojiOpen = false;
        _attachOpen = false;
      }
      _pendingVoice = null;
      _pendingVoiceDuration = Duration.zero;
      _pendingVoiceLevels = const [];
    });
    final ok = await _recorder.start();
    if (!mounted) return;
    setState(() {
      _voiceBusy = false;
      _recording = ok;
    });
    if (!ok) {
      TopBanner.show(
        context,
        isLinuxDesktop
            ? MicaLocalizations.of(context).t('chat.recordingFailed')
            : 'Couldn’t start recording — allow microphone access in Android Settings.',
        kind: TopBannerKind.error,
      );
    }
  }

  Future<void> _stopVoiceForReview() async {
    if (!_recording || _voiceBusy) return;
    setState(() => _voiceBusy = true);
    final duration = _recorder.elapsed.value;
    final levels = List<double>.from(_recorder.levels.value);
    final result = await _recorder.stop();
    if (!mounted) return;
    setState(() {
      _voiceBusy = false;
      _recording = false;
      _pendingVoice = result;
      _pendingVoiceDuration = duration;
      _pendingVoiceLevels = levels;
    });
    if (result == null) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.recordingFailed'),
        kind: TopBannerKind.error,
      );
    }
  }

  Future<void> _sendVoice() async {
    final result = _pendingVoice;
    if (result == null || _voiceBusy) return;
    setState(() => _voiceBusy = true);
    ThreadScrollMemory.save(_cache, _threadMemoryKey, null);
    if (_controller.viewingHistoricalWindow) {
      await _controller.jumpToLatest();
      if (!mounted) return;
    }
    await _controller.sendAttachments([
      StagedAttachment(
        bytes: result.bytes,
        filename: result.filename,
        isAudioMessage: true,
      ),
    ]);
    if (!mounted) return;
    setState(() {
      _voiceBusy = false;
      _pendingVoice = null;
      _pendingVoiceDuration = Duration.zero;
      _pendingVoiceLevels = const [];
    });
    _showAttachErrorIfAny();
  }

  Future<void> _cancelVoice() async {
    if (_recording) {
      await _recorder.cancel();
    }
    if (mounted) {
      setState(() {
        _recording = false;
        _voiceBusy = false;
        _pendingVoice = null;
        _pendingVoiceDuration = Duration.zero;
        _pendingVoiceLevels = const [];
      });
    }
  }

  Future<void> _discardPendingVoice() async {
    if (_voiceBusy) return;
    setState(() {
      _pendingVoice = null;
      _pendingVoiceDuration = Duration.zero;
      _pendingVoiceLevels = const [];
    });
  }

  void _showAttachErrorIfAny() {
    final err = _controller.attachmentError;
    if (err != null) {
      TopBanner.show(
        context,
        MicaLocalizations.of(
          context,
        ).t('chat.attachmentFailed').replaceAll('{error}', err),
        kind: TopBannerKind.error,
      );
      _controller.clearAttachmentError();
    }
  }

  String _resolveTitle(ContactsService contacts) {
    return _active.displayTitle(resolveName: contacts.displayNameFor);
  }

  /// Server-authoritative service for this thread. The chat row is the
  /// conversation authority for UI behavior. Never guessed from the
  /// GUID/handle/phone shape.
  ChatService get _effectiveService => _active.service;

  /// Whether text can be sent right now — the server's explicit capability
  /// (C21c), no client inference. Same source drives the composer + retry.
  bool get _canSendText => _active.canSendText(
    allowSmsSend: context.read<AppController>().allowSmsSend,
  );

  /// Whether attachments can be sent right now — the server's explicit
  /// capability (same source as text today, separate field for the future).
  bool get _canSendAttachments => _active.canSendAttachments(
    allowSmsSend: context.read<AppController>().allowSmsSend,
  );

  @override
  Widget build(BuildContext context) {
    final contacts = context.watch<ContactsService>();
    final prefs = context.watch<MessageDisplayController>().prefs;
    final app = context.watch<AppController>();
    if (_routeGuids.any(app.chatPreferences.isHidden)) {
      if (!widget.embedded) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && ModalRoute.of(context)?.isCurrent == true) {
            Navigator.of(context).pop();
          }
        });
      }
      return const SizedBox.shrink();
    }
    final api = app.api;
    // Server-explicit capability (C21c) — same source as the send gates;
    // rebuilds when the SMS-send setting changes.
    final canSend = _active.canSendText(allowSmsSend: app.allowSmsSend);

    final title = _resolveTitle(contacts);
    final customAvatarPath = app.customAvatarPathFor(
      widget.merged.localCustomizationKey,
    );
    final muted = app.areChatsMuted(_routeGuids);
    final testAvatarAsset =
        widget.merged.routes.any((route) => app.isTestContactChat(route.guid))
        ? AppController.testContactAvatarAsset
        : null;

    final bottomOverlay = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_staged.isNotEmpty)
          StagedAttachmentStrip(items: _staged, onRemove: _removeStaged),
        _recording
            ? _VoiceRecordingBar(
                elapsed: _recorder.elapsed,
                levels: _recorder.levels,
                busy: _voiceBusy,
                onCancel: _cancelVoice,
                onStop: _stopVoiceForReview,
              )
            : _pendingVoice != null
            ? _VoiceReviewBar(
                duration: _pendingVoiceDuration,
                levels: _pendingVoiceLevels,
                busy: _voiceBusy,
                onCancel: _discardPendingVoice,
                onSend: _sendVoice,
              )
            : ListenableBuilder(
                listenable: Listenable.merge([_controller, _composerHasText]),
                builder: (context, _) => _Composer(
                  controller: _composer,
                  service: _effectiveService,
                  serviceCanSend: canSend,
                  // Send is enabled when there's text OR staged attachments.
                  canSend: _composerHasText.value || _staged.isNotEmpty,
                  onSend: _send,
                  attachOpen: _attachOpen,
                  onAttach: _toggleAttachPanel,
                  onVoice: _startVoice,
                  emojiOpen: _emojiOpen,
                  onEmoji: _toggleEmojiPanel,
                  onContentInserted: _onKeyboardContentInserted,
                  onPasteAttachments: _pasteAttachments,
                  onInputFocused: _onInputFocused,
                  onFocusChanged: _onComposerFocusChanged,
                ),
              ),
        // C21/C24: bottom panels live below the composer, taking the keyboard's
        // place. Opening attachments also dismisses the keyboard.
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: _attachOpen
              ? AttachmentPanel(
                  selectedAssetIds: _staged
                      .map((s) => s.sourceId)
                      .whereType<String>()
                      .toList(growable: false),
                  onToggleAsset: _toggleAsset,
                  onPicked: _onPicked,
                  onError: (msg) {
                    if (mounted) {
                      TopBanner.show(context, msg, kind: TopBannerKind.error);
                    }
                  },
                )
              : const SizedBox(width: double.infinity),
        ),
        // C24: emoji panel slides up from the bottom, below the composer —
        // like a keyboard/attachment panel.
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.bottomCenter,
          child: _emojiOpen
              ? EmojiPanel(onPick: _insertEmoji)
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
    final content = Stack(
      children: [
        Positioned.fill(
          child: ListenableBuilder(
            listenable: _controller,
            builder: (context, _) => _buildBody(context, api, contacts, prefs),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          // Keep the jump button above the composer/panel overlay (C50);
          // C68: raised so it clears the composer pill comfortably.
          bottom: math.max(124, _bottomInset(context) + 6),
          child: Center(
            // A scrolling screenshot scrolls far enough to show this button and
            // would stitch it into every tile, so it is removed (not faded) then.
            child: ValueListenableBuilder<bool>(
              valueListenable: ScrollCaptureService.capturing,
              builder: (context, capturing, _) => capturing
                  ? const SizedBox.shrink()
                  : AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      child: _showJumpToBottom
                          ? _JumpToBottomButton(
                              onTap: _scrollToBottom,
                              unreadCount: _unreadWhileScrolledUp,
                            )
                          : const SizedBox.shrink(),
                    ),
            ),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: NotificationListener<ScrollNotification>(
            // Absorb depth-0 scroll notifications from the multiline composer
            // TextField, attachment grid, and emoji grid so clearing/typing in
            // the composer cannot reset GlassAppBar's scroll-under blur surface.
            onNotification: (_) => true,
            child: Padding(
              padding: EdgeInsets.only(bottom: _keyboardInset(context)),
              child: _MeasuredHeight(
                onChanged: _onBottomOverlayHeightChanged,
                child: bottomOverlay,
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConfettiWidget(
                confettiController: _confettiController,
                blastDirection: math.pi / 2,
                blastDirectionality: BlastDirectionality.directional,
                emissionFrequency: 0.08,
                numberOfParticles: 18,
                maxBlastForce: 14,
                minBlastForce: 6,
                gravity: 0.26,
                shouldLoop: false,
              ),
            ),
          ),
        ),
        // Fireworks / balloons / love / lasers / celebration / spotlight / echo.
        Positioned.fill(child: SendEffectOverlay(controller: _sendEffects)),
      ],
    );
    final glass = _isLiquidGlassTheme(context);
    final theme = context.watch<ThemeController>();
    final miuix = theme.useMiuix && !theme.useLinuxTheme;
    final neutralSurfaces =
        theme.useBlackWhite || theme.useLinuxTheme || miuix;
    final scheme = Theme.of(context).colorScheme;
    final headerBg = glass
        ? liquidGlassHeaderColor(context)
        : neutralSurfaces
        ? scheme.surface
        : _accent1_100(scheme);
    final effectiveHeaderBg = _selectMode
        ? (miuix ? scheme.surface : scheme.surfaceContainerHigh)
        : headerBg;
    final decoratedContent = (glass || miuix) && !widget.embedded
        ? _ChatBackground(child: content)
        : DecoratedBox(
            decoration: BoxDecoration(color: effectiveHeaderBg),
            child: ClipRRect(
              borderRadius: widget.flatSplitView
                  ? const BorderRadius.vertical(top: Radius.circular(24))
                  : const BorderRadius.vertical(top: Radius.circular(24)),
              child: _ChatBackground(child: content),
            ),
          );
    final themedContent = isLinuxDesktop
        ? CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () {
                if (_selectMode) _exitSelectMode();
              },
              const SingleActivator(LogicalKeyboardKey.keyV, control: true):
                  () {
                    if (_composerFocused ||
                        !_canSendAttachments ||
                        _selectMode ||
                        ModalRoute.of(context)?.isCurrent == false) {
                      return;
                    }
                    unawaited(_pasteAttachments());
                  },
            },
            child: DropTarget(
              enable:
                  _canSendAttachments &&
                  !_selectMode &&
                  (ModalRoute.of(context)?.isCurrent ?? true),
              onDragEntered: (_) {
                if (mounted && !_draggingFiles) {
                  setState(() => _draggingFiles = true);
                }
              },
              onDragExited: (_) {
                if (mounted && _draggingFiles) {
                  setState(() => _draggingFiles = false);
                }
              },
              onDragDone: (details) {
                if (mounted && _draggingFiles) {
                  setState(() => _draggingFiles = false);
                }
                if (ModalRoute.of(context)?.isCurrent == false) return;
                unawaited(
                  _stageAttachmentPaths(
                    details.files.map((file) => file.path),
                    _active.guid,
                  ),
                );
              },
              child: Stack(
                children: [
                  decoratedContent,
                  if (_draggingFiles)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          margin: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Theme.of(
                              context,
                            ).colorScheme.primary.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Theme.of(
                                context,
                              ).colorScheme.primary.withValues(alpha: 0.65),
                              width: 2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          )
        : decoratedContent;

    // Tapping the name/avatar area opens chat details (C53) — there's no
    // separate details button any more.
    final titleRow = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openDetailsSearch,
      child: Row(
        children: [
          HandleAvatar(
            title: title,
            handle: _active.isGroup ? null : _active.chatIdentifier,
            participantHandles: _active.participants,
            isGroup: _active.isGroup,
            radius: 19,
            localAvatarPath: customAvatarPath,
            assetAvatarPath: testAvatarAsset,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (muted) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.notifications_off_outlined,
                        size: 15,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ],
                ),
                Text(
                  _lastActivityLabel(context),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final selectionBar = _selectMode
        ? _buildMessageSelectionBar(
            context,
            api: api,
            backgroundColor: effectiveHeaderBg,
            asAppBar: !widget.embedded,
            glass: glass && !widget.embedded,
            miuix: miuix && !widget.embedded,
            height: widget.embedded
                ? (widget.embeddedHeaderHeight ?? 72)
                : miuix
                ? MiuixTopAppBarDefaults.smallTopAppBarCenterHeight
                : (glass ? 52.0 : kToolbarHeight),
          )
        : null;

    if (widget.embedded) {
      // Detail pane: slim header instead of an AppBar (the shell owns the bar).
      return KeyboardInsetGuard(
        child: PopScope(
          canPop: !_selectMode && !_attachOpen && !_emojiOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) {
              if (_selectMode) {
                _exitSelectMode();
              } else {
                _closeBottomPanelIfOpen();
              }
            }
          },
          child: Column(
            children: [
              selectionBar ??
                  DecoratedBox(
                    decoration: BoxDecoration(color: headerBg),
                    child: SizedBox(
                      height: widget.embeddedHeaderHeight ?? 72,
                      child: Row(
                        children: [
                          const SizedBox(width: 12),
                          Expanded(child: titleRow),
                          ?_routeSelector(context),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                  ),
              Expanded(child: themedContent),
            ],
          ),
        ),
      );
    }

    final glassTitleRow = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _openDetailsSearch,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          HandleAvatar(
            title: title,
            handle: _active.isGroup ? null : _active.chatIdentifier,
            participantHandles: _active.participants,
            isGroup: _active.isGroup,
            radius: 16,
            localAvatarPath: customAvatarPath,
            assetAvatarPath: testAvatarAsset,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          if (muted) ...[
            const SizedBox(width: 4),
            Icon(
              CupertinoIcons.bell_slash,
              size: 13,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
    final routeBtn = _routeSelector(context);

    return KeyboardInsetGuard(
      child: PopScope(
        canPop: !_selectMode && !_attachOpen && !_emojiOpen,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            if (_selectMode) {
              _exitSelectMode();
            } else {
              _closeBottomPanelIfOpen();
            }
          }
        },
        child: glass
            ? MicaGlassScaffold(
                backgroundColor: liquidGlassChatCanvasColor(context),
                resizeToAvoidBottomInset: false,
                appBar:
                    selectionBar ??
                    buildMicaGlassAppBar(
                      alwaysShowSurface: true,
                      leading: _ThreadBackButton(
                        hasOtherUnread: _hasOtherUnreadChats,
                        glass: true,
                      ),
                      title: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: glassTitleRow,
                      ),
                      actions: [
                        MicaGlassNavButton(
                          tooltip: MicaLocalizations.of(
                            context,
                          ).t('details.title'),
                          icon: const Icon(CupertinoIcons.info),
                          onPressed: _openDetailsSearch,
                        ),
                      ],
                    ),
                body: themedContent,
              )
            : Scaffold(
                backgroundColor: miuix ? scheme.surface : null,
                resizeToAvoidBottomInset: false,
                appBar:
                    selectionBar ??
                    (miuix
                        ? MicaMiuixChatAppBar(
                            title: title,
                            subtitle: _lastActivityLabel(context),
                            avatar: HandleAvatar(
                              title: title,
                              handle: _active.isGroup
                                  ? null
                                  : _active.chatIdentifier,
                              participantHandles: _active.participants,
                              isGroup: _active.isGroup,
                              radius: 17,
                              localAvatarPath: customAvatarPath,
                              assetAvatarPath: testAvatarAsset,
                            ),
                            titleTrailing: muted
                                ? Icon(
                                    Icons.notifications_off_outlined,
                                    size: 14,
                                    color: MiuixTheme.of(
                                      context,
                                    ).colors.onSurfaceVariantSummary,
                                  )
                                : null,
                            onTitleTap: _openDetailsSearch,
                            navigationIcon: _ThreadBackButton(
                              hasOtherUnread: _hasOtherUnreadChats,
                              miuix: true,
                            ),
                            actions: [
                              ?routeBtn,
                              MicaMiuixIconButton(
                                tooltip: MicaLocalizations.of(
                                  context,
                                ).t('details.title'),
                                icon: const Icon(Icons.more_horiz_rounded),
                                onPressed: _openDetailsSearch,
                              ),
                            ],
                          )
                        : AppBar(
                            backgroundColor: headerBg,
                            surfaceTintColor: Colors.transparent,
                            leading: _ThreadBackButton(
                              hasOtherUnread: _hasOtherUnreadChats,
                            ),
                            titleSpacing: 0,
                            title: titleRow,
                            actions: [?routeBtn, const SizedBox(width: 8)],
                          )),
                body: themedContent,
              ),
      ),
    );
  }

  String _lastActivityLabel(BuildContext context) {
    int? ts = _active.lastMessageAt;
    for (final m in _controller.messages) {
      final candidate = m.dateCreated;
      if (candidate != null && (ts == null || candidate > ts)) {
        ts = candidate;
      }
    }
    if (ts == null) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    return _threadTimestampLabel(context, dt);
  }

  // C21u: the top-right action now opens chat details + in-thread search
  // instead of being a bare refresh. Manual refresh still lives inside the
  // sheet (and the thread already auto-refreshes via WS + delta catch-up).
  void _openDetailsSearch() {
    final contacts = context.read<ContactsService>();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ThreadDetailsSheet(
          title: _resolveTitle(contacts),
          merged: widget.merged,
          active: _active,
          messages: _controller.messages,
          resolveName: contacts.displayNameFor,
          api: context.read<AppController>().api,
          onSwitchRoute: _switchRoute,
          onMergedDisplayChanged: _rebuildActiveController,
          onJumpToMessage: (guid) {
            Navigator.of(context).pop();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) unawaited(_jumpToMessage(guid));
            });
          },
        ),
      ),
    );
  }

  // C21/C24: route selector — only when the contact has more than one real
  // chat. The label includes the concrete handle/address so two routes on the
  // same service (e.g. two iMessage numbers/emails) are distinguishable. Picking
  // a route rebinds the thread to that route's real GUID; sends target it with
  // its own server-provided send capabilities.
  Widget? _routeSelector(BuildContext context) {
    final routes = widget.merged.routes;
    if (routes.length < 2) return null;
    final scheme = Theme.of(context).colorScheme;
    final allowSms = context.read<AppController>().allowSmsSend;
    return PopupMenuButton<String>(
      tooltip: MicaLocalizations.of(context).t('chat.sendRoute'),
      icon: Icon(Icons.swap_horiz, color: scheme.onSurfaceVariant),
      onSelected: (guid) {
        final route = routes.firstWhere((r) => r.guid == guid);
        _switchRoute(route);
      },
      itemBuilder: (context) => [
        for (final r in routes)
          PopupMenuItem<String>(
            value: r.guid,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  r.guid == _active.guid
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 18,
                  color: scheme.primary,
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(r.service.label),
                      if (routeHandle(r).isNotEmpty)
                        Text(
                          routeHandle(r),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      Text(
                        routeSendabilityLabel(r, allowSmsSend: allowSms),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: r.canSendText(allowSmsSend: allowSms)
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    ApiClient? api,
    ContactsService contacts,
    MessageDisplayPrefs prefs,
  ) {
    switch (_controller.state) {
      case ThreadState.loading:
        return const Center(child: CircularProgressIndicator());
      case ThreadState.error:
        return _ErrorState(
          message:
              _controller.error ??
              MicaLocalizations.of(context).t('common.failedToLoadMessages'),
          onRetry: () => _controller.load(),
        );
      case ThreadState.empty:
        return RefreshIndicator(
          onRefresh: () => _controller.load(showSpinner: false),
          child: ListView(
            children: [
              const SizedBox(height: 120),
              Center(
                child: Text(
                  MicaLocalizations.of(context).t('chat.noMessagesYet'),
                ),
              ),
            ],
          ),
        );
      case ThreadState.loaded:
        // Precompute the entire view-item list ONCE (classification, labels,
        // reply previews, reactions, effects, delivery visibility, date
        // separators). The hot itemBuilder below only renders.
        final localeTag = Localizations.maybeLocaleOf(context)?.toLanguageTag();
        final use24HourFormat = MediaQuery.alwaysUse24HourFormatOf(context);
        final now = DateTime.now();
        final signature = (
          _controller,
          _controller.messages,
          prefs,
          contacts.index,
          _active.isGroup,
          use24HourFormat,
          localeTag,
          now.year,
          now.month,
          now.day,
        );
        if (_presentationSignature != signature) {
          _presentationSignature = signature;
          _presentationItems = ThreadPresentationBuilder.build(
            messages: _controller.messages,
            prefs: prefs,
            isGroup: _active.isGroup,
            resolveName: contacts.displayNameFor,
            loadingOlder: false,
            use24HourFormat: use24HourFormat,
            localeTag: localeTag,
            resolvePresentationKey: _controller.presentationKeyFor,
          );
          _threadImages = [
            for (final item in _presentationItems)
              if (item is MessageViewItem &&
                  !item.isSystem &&
                  !item.message.isRetracted &&
                  item.message.dateRetracted == null)
                ...item.message.attachments.where((a) => a.canRenderInlineImage),
          ];
        }
        final items = _presentationItems;
        final threadImages = _threadImages;
        if (_anchorItemKey == null) {
          _lastTailItemKey = items.isNotEmpty ? items.last.key : null;
        }
        // C63: the first loaded render seeds the entrance baseline — history
        // must never animate in, only rows that appear after this.
        if (!_entranceBaselineTaken) {
          _entranceBaselineTaken = true;
          for (final m in _controller.messages) {
            _entranceSeenKeys.add(_controller.presentationKeyFor(m));
          }
        }
        final anchorIdx = _anchorItemKey == null
            ? -1
            : items.indexWhere((it) => it.key == _anchorItemKey);
        final anchorActive = anchorIdx >= 0;
        final olderAndAnchor = anchorActive
            ? items.sublist(0, anchorIdx + 1)
            : items;
        final newerItems = anchorActive && anchorIdx < items.length - 1
            ? items.sublist(anchorIdx + 1)
            : const <ThreadViewItem>[];
        final olderRowIndices = <String, int>{
          for (var i = 0; i < olderAndAnchor.length; i++)
            olderAndAnchor[i].key: olderAndAnchor.length - 1 - i,
        };
        final newerRowIndices = <String, int>{
          for (var i = 0; i < newerItems.length; i++) newerItems[i].key: i,
        };

        // Dual-sliver reversed CustomScrollView anchored on `_centerKey`:
        // prepending older history grows upward beyond the center sliver, and
        // incoming messages while scrolled up grow downward in the negative
        // sliver before `_centerKey`, keeping the viewport jump-free in both
        // directions.
        final listView = LayoutBuilder(
          builder: (context, constraints) {
            final paneWidth = constraints.maxWidth;
            // Telegram Desktop style: center the message stream in a comfortable
            // 920px reading column on wide desktop/tablet viewports while keeping
            // the scrollbar anchored at the window edge.
            final horizontalPad = paneWidth > 940
                ? ((paneWidth - 920) / 2) + 12
                : 8.0;
            final floatingGlassTop =
                !widget.embedded && _isLiquidGlassTheme(context);
            final topPad = floatingGlassTop
                ? micaGlassTopClearance(context, extra: 8)
                : 8.0;
            final bottomInset = _bottomInset(context);
            return NotificationListener<ScrollEndNotification>(
              onNotification: (notification) {
                if (notification.depth == 0) {
                  _maybeCollapseAnchorAtBottom();
                  _captureAndSaveReadingPosition();
                }
                return false;
              },
              child: CustomScrollView(
                key: _scrollViewportKey,
                controller: _scroll,
                reverse: true,
                center: _centerKey,
                cacheExtent: 720,
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  if (anchorActive)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        horizontalPad,
                        0,
                        horizontalPad,
                        bottomInset,
                      ),
                      sliver: newerItems.isEmpty
                          ? const SliverToBoxAdapter(child: SizedBox.shrink())
                          : SliverList.builder(
                              itemCount: newerItems.length,
                              findChildIndexCallback: (key) =>
                                  key is ValueKey<String>
                                  ? newerRowIndices[key.value]
                                  : null,
                              itemBuilder: (context, i) {
                                final item = newerItems[i];
                                return KeyedSubtree(
                                  key: ValueKey(item.key),
                                  child: _buildRow(
                                    context,
                                    item,
                                    api,
                                    threadImages,
                                  ),
                                );
                              },
                            ),
                    ),
                  SliverPadding(
                    key: _centerKey,
                    padding: EdgeInsets.fromLTRB(
                      horizontalPad,
                      0,
                      horizontalPad,
                      anchorActive ? 0 : bottomInset,
                    ),
                    sliver: SliverList.builder(
                      itemCount: olderAndAnchor.length,
                      findChildIndexCallback: (key) => key is ValueKey<String>
                          ? olderRowIndices[key.value]
                          : null,
                      itemBuilder: (context, i) {
                        final item =
                            olderAndAnchor[olderAndAnchor.length - 1 - i];
                        return KeyedSubtree(
                          key: ValueKey(item.key),
                          child: _buildRow(context, item, api, threadImages),
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
                      child: _controller.loadingOlder
                          ? const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Center(
                                child: SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              ),
                            )
                          : _controller.showLoadMoreButton
                          ? Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Center(
                                child: _LoadMoreHistoryButton(
                                  onTap: () => unawaited(
                                    _controller.loadOlder(manual: true),
                                  ),
                                ),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  SliverToBoxAdapter(child: SizedBox(height: topPad)),
                ],
              ),
            );
          },
        );
        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: isLinuxDesktop
              ? null
              : _startTimestampRevealDrag,
          onHorizontalDragUpdate: isLinuxDesktop
              ? null
              : _updateTimestampReveal,
          onHorizontalDragEnd: isLinuxDesktop ? null : _releaseTimestampReveal,
          onHorizontalDragCancel: isLinuxDesktop
              ? null
              : _releaseTimestampReveal,
          child: isLinuxDesktop ? SelectionArea(child: listView) : listView,
        );
    }
  }

  // C50: the composer + staged strip + any open panel sit in a bottom overlay
  // stacked over the message list, so the list must reserve matching bottom
  // space or the newest messages hide behind them.
  // C75: that space is the overlay's MEASURED height plus one fixed gap, so the
  // distance from the newest bubble to the pill never changes as the composer
  // grows/shrinks or the bars swap.
  static const double _composerGap = 8;

  double _bottomInset(BuildContext context) =>
      _bottomOverlayHeight + _composerGap + _keyboardInset(context);

  void _onBottomOverlayHeightChanged(double height) {
    // Sub-pixel churn would rebuild forever; only react to real changes.
    if ((height - _bottomOverlayHeight).abs() < 0.5) return;
    if (!mounted) return;
    setState(() => _bottomOverlayHeight = height);
  }

  double _keyboardInset(BuildContext context) {
    return activeKeyboardInset(
      context,
      enabled: _composerFocused && !_attachOpen && !_emojiOpen,
    );
  }

  void _startTimestampRevealDrag(DragStartDetails _) {
    _timestampRevealDragging = false;
    _timestampRevealDragX = 0;
    _timestampRevealDragY = 0;
  }

  void _updateTimestampReveal(DragUpdateDetails details) {
    if (_attachOpen || _emojiOpen || _selectMode) return;
    _timestampRevealDragX += details.delta.dx;
    _timestampRevealDragY += details.delta.dy;
    if (!_timestampRevealDragging) {
      final absX = _timestampRevealDragX.abs();
      final absY = _timestampRevealDragY.abs();
      final horizontalEnough = absX >= 18 && absX > absY * 1.35;
      final revealingDirection = _timestampRevealDragX < 0;
      if (!horizontalEnough || !revealingDirection) return;
      _timestampRevealDragging = true;
    }
    final delta = -details.delta.dx / 72;
    final next = (_timestampRevealProgress + delta).clamp(0.0, 1.0);
    if (next == _timestampRevealProgress) return;
    _timestampRevealController.stop();
    setState(() {
      _timestampRevealProgress = next;
      _timestampRevealController.value = next;
    });
  }

  void _releaseTimestampReveal([DragEndDetails? _]) {
    _timestampRevealDragging = false;
    _timestampRevealDragX = 0;
    _timestampRevealDragY = 0;
    if (_timestampRevealProgress == 0) return;
    _timestampRevealController.animateTo(
      0,
      curve: Curves.easeOutCubic,
      duration: const Duration(milliseconds: 240),
    );
  }

  // --- C64: multi-select (Google Messages / Material 3 top contextual bar) ---

  void _enterSelectMode(String guid, [AttachmentModel? attachment]) {
    if (guid.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _attachOpen = false;
      _emojiOpen = false;
      _selectMode = true;
      _selectedGuids.add(guid);
      _selectedSingleAttachment = _selectedGuids.length == 1
          ? attachment
          : null;
    });
    _selectModeController.animateTo(1, curve: Curves.easeOutCubic);
    if (!isLinuxDesktop) unawaited(HapticFeedback.selectionClick());
    final api = context.read<AppController>().api;
    if (api != null) {
      unawaited(
        _fetchMessageActionCapabilities(api).then((_) {
          if (mounted && _selectMode) setState(() {});
        }),
      );
    }
  }

  void _exitSelectMode() {
    if (!_selectMode && _selectedGuids.isEmpty) return;
    setState(() {
      _selectMode = false;
      _selectedGuids.clear();
      _selectedSingleAttachment = null;
    });
    _selectModeController.animateBack(0, curve: Curves.easeOutCubic);
  }

  void _toggleSelected(String guid) {
    if (guid.isEmpty) return;
    if (!isLinuxDesktop) unawaited(HapticFeedback.selectionClick());
    if (_selectedGuids.contains(guid) && _selectedGuids.length == 1) {
      _exitSelectMode();
      return;
    }
    setState(() {
      if (!_selectedGuids.add(guid)) _selectedGuids.remove(guid);
      _selectedSingleAttachment = null;
    });
  }

  List<MessageModel> _visibleSelectableMessages() => [
    for (final item in _presentationItems)
      if (item is MessageViewItem &&
          !item.isSystem &&
          item.message.serverKey.isNotEmpty)
        item.message,
  ];

  void _selectAllMessages() {
    final all = _visibleSelectableMessages().map((m) => m.serverKey).toSet();
    if (all.isEmpty) return;
    if (!isLinuxDesktop) unawaited(HapticFeedback.selectionClick());
    setState(() {
      _selectMode = true;
      _selectedGuids
        ..clear()
        ..addAll(all);
      _selectedSingleAttachment = null;
    });
    _selectModeController.animateTo(1, curve: Curves.easeOutCubic);
  }

  Future<void> _hideSelected() async {
    final selected = _selectedMessages();
    final guids = selected.map((m) => m.serverKey).toSet();
    if (guids.isEmpty) return;
    final app = context.read<AppController>();
    final prefKeys = selected
        .where((m) => m.guid.isNotEmpty)
        .map((m) => '${m.chatGuid ?? _active.guid}\u001f${m.guid}')
        .toSet();
    final hiddenCount = guids.length;
    _exitSelectMode();
    await _controller.hideMessages(guids);
    if (!mounted) return;
    final strings = MicaLocalizations.of(context);
    final label = hiddenCount == 1
        ? strings.t('chat.messageHidden')
        : strings
              .t('chat.messagesHiddenCount')
              .replaceAll('{count}', '$hiddenCount');
    TopBanner.show(
      context,
      label,
      duration: const Duration(seconds: 5),
      actionLabel: prefKeys.isEmpty ? null : strings.t('chat.undoHide'),
      onAction: prefKeys.isEmpty
          ? null
          : () async {
              await app.messagePreferences.setHidden(prefKeys, false);
            },
    );
  }

  List<MessageModel> _selectedMessages() => _visibleSelectableMessages()
      .where((m) => _selectedGuids.contains(m.serverKey))
      .toList(growable: false);

  bool _canForwardSelected(ApiClient? api) {
    if (api == null || _selectedGuids.isEmpty) return false;
    for (final m in _selectedMessages()) {
      if (m.isRetracted) continue;
      final t = displayText(m)?.trim();
      if ((t != null && t.isNotEmpty) || _forwardableAttachments(m).isNotEmpty) {
        return true;
      }
    }
    return false;
  }

  PreferredSizeWidget _buildMessageSelectionBar(
    BuildContext context, {
    required ApiClient? api,
    required Color backgroundColor,
    required bool asAppBar,
    bool glass = false,
    bool miuix = false,
    required double height,
  }) {
    final visible = _visibleSelectableMessages();
    final selected = visible
        .where((m) => _selectedGuids.contains(m.serverKey))
        .toList(growable: false);
    final selectableTotal = visible.length;
    final single = selected.length == 1 ? selected.single : null;
    final singleText = single == null ? null : displayText(single);
    final singleChatGuid = single?.chatGuid ?? _active.guid;
    final singleAttachment = single == null
        ? null
        : (_selectedSingleAttachment ??
              (single.attachments.length == 1
                  ? single.attachments.single
                  : null));
    final canAttachmentActions =
        api != null &&
        singleAttachment != null &&
        singleAttachment.guid.isNotEmpty &&
        !singleAttachment.guid.startsWith('local-') &&
        !singleAttachment.isLinkPreview;
    final canMutate =
        api != null &&
        single != null &&
        singleChatGuid.isNotEmpty &&
        single.guid.isNotEmpty &&
        !single.guid.startsWith('tmp-') &&
        !single.isRetracted;
    final caps = _messageActionCaps;

    return _MessageSelectionBar(
      count: selected.length,
      totalCount: selectableTotal,
      backgroundColor: backgroundColor,
      asAppBar: asAppBar,
      glass: glass,
      miuix: miuix,
      height: height,
      onClose: _exitSelectMode,
      onCopy: _selectedCopyableText().isEmpty ? null : _copySelected,
      onForward: _canForwardSelected(api)
          ? () => _forwardSelected(api!)
          : null,
      onHide: selected.isEmpty ? null : _hideSelected,
      onSelectAll: _selectAllMessages,
      onSaveAttachment: canAttachmentActions
          ? () async {
              final att = singleAttachment;
              _exitSelectMode();
              await runAttachmentAction(
                context,
                api: api,
                attachment: att,
                action: AttachmentAction.save,
              );
            }
          : null,
      onShareAttachment: canAttachmentActions
          ? () async {
              final att = singleAttachment;
              _exitSelectMode();
              await runAttachmentAction(
                context,
                api: api,
                attachment: att,
                action: AttachmentAction.share,
              );
            }
          : null,
      onOpenAttachment: canAttachmentActions
          ? () async {
              final att = singleAttachment;
              _exitSelectMode();
              await runAttachmentAction(
                context,
                api: api,
                attachment: att,
                action: AttachmentAction.open,
              );
            }
          : null,
      onEdit: (canMutate && caps.edit && single.isFromMe && singleText != null)
          ? () async {
              final msg = single;
              final initial = singleText;
              _exitSelectMode();
              final edited = await _promptForEditedMessage(context, initial);
              if (!context.mounted || edited == null) return;
              await _runMessageAction(
                context,
                () => api.editMessage(singleChatGuid, msg.guid, edited),
                success: MicaLocalizations.of(context).t('chat.editQueued'),
                onChanged: () => _controller.load(showSpinner: false),
              );
            }
          : null,
      onRetract: (canMutate && caps.retract && single.isFromMe)
          ? () async {
              final msg = single;
              _exitSelectMode();
              final ok = await _confirmMessageAction(
                context,
                title: MicaLocalizations.of(context).t('chat.undoSend'),
                body: MicaLocalizations.of(context).t('chat.undoSendBody'),
                confirm: MicaLocalizations.of(context).t('chat.undoSend'),
              );
              if (!context.mounted || !ok) return;
              await _runMessageAction(
                context,
                () => api.retractMessage(singleChatGuid, msg.guid),
                success: MicaLocalizations.of(context).t('chat.undoSendQueued'),
                onChanged: () async {
                  await _controller.load(showSpinner: false);
                  _controller.markRetractedLocally(msg.serverKey);
                },
              );
            }
          : null,
      onDelete: (canMutate && caps.delete)
          ? () async {
              final msg = single;
              _exitSelectMode();
              final ok = await _confirmMessageAction(
                context,
                title: MicaLocalizations.of(context).t('chat.deleteMessage'),
                body: MicaLocalizations.of(context).t('chat.deleteMessageBody'),
                confirm: MicaLocalizations.of(context).t('common.delete'),
              );
              if (!context.mounted || !ok) return;
              await _runMessageAction(
                context,
                () => api.deleteMessage(singleChatGuid, msg.guid),
                success: MicaLocalizations.of(context).t('chat.deleteQueued'),
                onChanged: () async {
                  await _controller.hideMessage(msg.serverKey);
                  await _controller.load(showSpinner: false);
                },
              );
            }
          : null,
    );
  }

  String _selectedCopyableText() {
    if (_selectedGuids.isEmpty) return '';
    final lines = <String>[];
    for (final m in _selectedMessages()) {
      final text = displayText(m)?.trim();
      if (text != null && text.isNotEmpty) lines.add(text);
    }
    return lines.join('\n');
  }

  Future<void> _copySelected() async {
    final text = _selectedCopyableText();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    _exitSelectMode();
    if (!mounted) return;
    TopBanner.show(
      context,
      MicaLocalizations.of(context).t('chat.messageCopied'),
    );
  }

  Future<void> _forwardSelected(ApiClient api) async {
    // Chronological order — forwarded one message at a time.
    final selected = _selectedMessages();
    if (selected.isEmpty) return;
    _exitSelectMode();
    await _forwardMessages(
      context,
      api,
      selected,
      onForwarded: (target) async {
        if (mounted && _routeGuids.contains(target.guid)) {
          await _controller.load(showSpinner: false);
        }
      },
    );
  }

  Widget _buildRow(
    BuildContext context,
    ThreadViewItem item,
    ApiClient? api,
    List<AttachmentModel> threadImages,
  ) {
    if (item is DateSeparatorItem) {
      return _DateSeparator(label: item.label);
    }
    if (item is TimeSeparatorItem) {
      return _DateSeparator(label: item.label);
    }
    if (item is LoadingOlderItem) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    final m = item as MessageViewItem;
    if (m.isSystem) {
      final devMode = context.select<AppController, bool>(
        (a) => a.developerModeEnabled,
      );
      return _SystemRow(
        message: m.message,
        baseLabel:
            m.systemLabel ??
            MicaLocalizations.of(context).t('chat.unsupportedMessage'),
        mergedCount: m.mergedSystemCount,
        isUnknown: m.kind == MessageRenderableKind.unknown,
        onDebug: devMode ? () => showMessageDebugSheet(context, m.message) : null,
      );
    }
    // Wrap media-bearing bubbles in a RepaintBoundary so image decode/paint
    // doesn't invalidate neighbouring rows during scroll.
    final effectKey = m.presentationKey;
    final bubble = _MessageBubble(
      message: m.message,
      api: api,
      threadImages: threadImages,
      isGroup: _active.isGroup,
      senderName: m.senderLabel,
      showSenderName: m.showSenderName,
      showSenderAvatar: m.showSenderAvatar,
      body: m.body,
      reactions: m.reactions,
      stickers: m.stickers,
      reply: m.reply,
      highlighted: m.message.serverKey == _flashGuid,
      effectHint: m.effectHint,
      sendEffect: m.sendEffect,
      effectTrigger: _effectTriggers[effectKey] ?? 0,
      onPlayEffect: m.sendEffect == MessageSendEffect.none
          ? null
          : () => _playMessageEffect(m.sendEffect, effectKey),
      showStatus: !_active.isGroup && m.showStatus,
      timestampRevealProgress: _timestampRevealProgress,
      showBubbleTail: m.showBubbleTail,
      compactWithPrevious: m.compactWithPrevious,
      compactWithNext: m.compactWithNext,
      uploadProgress: m.message.tempId == null
          ? null
          : _controller.uploadProgressOf(m.message.tempId!),
      onRetry: () {
        final t = m.message.tempId;
        if (t != null) _controller.retry(t);
      },
      onReplyTap: (guid) => _jumpToMessage(guid),
      onActions: (position, [attachment]) {
        final serverKey = m.message.serverKey;
        if (!isLinuxDesktop && serverKey.isNotEmpty && m.message.guid.isNotEmpty) {
          if (_selectMode) {
            _toggleSelected(serverKey);
          } else {
            _enterSelectMode(serverKey, attachment);
          }
          return;
        }
        unawaited(
          showMessageActionMenu(
            context,
            m.message,
            position,
            chatGuid: m.message.chatGuid ?? _active.guid,
            api: api,
            attachment: attachment,
            onRetracted: (guid) => _controller.markRetractedLocally(guid),
            onChanged: () => _controller.load(showSpinner: false),
            onHide: () => _controller.hideMessage(m.message.serverKey),
            onDeletePending: (tempId) => _controller.deletePending(tempId),
            onSelect: (guid) => _enterSelectMode(guid, attachment),
          ),
        );
      },
    );
    final keyed = KeyedSubtree(
      key: _messageKey(m.presentationKey, m.message.serverKey),
      child: bubble,
    );
    final row = m.message.hasAttachments
        ? RepaintBoundary(child: keyed)
        : keyed;
    // C63: newly arrived/sent bubbles ease in (fade + small rise) instead of
    // popping into the list. Rows are always wrapped so a mid-animation rebuild
    // can't cut the effect short; only fresh rows actually run it.
    final entrance = _BubbleEntrance(
      animate: _shouldAnimateEntrance(m.message, m.presentationKey),
      fromMe: m.message.isFromMe,
      child: row,
    );
    final guid = m.message.serverKey;
    final withCtrlSelect = isLinuxDesktop && !_selectMode && guid.isNotEmpty
        ? Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) {
              final keys = HardwareKeyboard.instance;
              if (event.buttons == 1 &&
                  (keys.isControlPressed || keys.isMetaPressed)) {
                _enterSelectMode(guid);
              }
            },
            child: entrance,
          )
        : entrance;
    final progress = _selectModeController.value;
    if (progress == 0 && !_selectMode) return withCtrlSelect;
    return _SelectableMessageRow(
      progress: progress,
      active: _selectMode,
      selectable: guid.isNotEmpty,
      selected: _selectedGuids.contains(guid),
      fromMe: m.message.isFromMe,
      onToggle: () => _toggleSelected(guid),
      child: entrance,
    );
  }

  /// True exactly once per fresh row: unseen key + recent timestamp. Marks the
  /// key seen as a side effect so later rebuilds render statically.
  bool _shouldAnimateEntrance(MessageModel message, String key) {
    if (key.isEmpty || !_entranceBaselineTaken) return false;
    if (!_entranceSeenKeys.add(key)) return false;
    final ts = message.dateCreated;
    if (ts == null) return false;
    return DateTime.now().millisecondsSinceEpoch - ts <
        const Duration(seconds: 15).inMilliseconds;
  }
}

/// C63: subtle entrance for a new message row — 240ms fade + 12% rise + a
/// slight scale-up anchored at the bubble's origin side. Rows built with
/// `animate: false` render statically (the controller starts completed).
class _BubbleEntrance extends StatefulWidget {
  final bool animate;
  final bool fromMe;
  final Widget child;
  const _BubbleEntrance({
    required this.animate,
    required this.fromMe,
    required this.child,
  });

  @override
  State<_BubbleEntrance> createState() => _BubbleEntranceState();
}

class _BubbleEntranceState extends State<_BubbleEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
    value: widget.animate ? 0 : 1,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    if (widget.animate) _controller.forward();
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.12),
          end: Offset.zero,
        ).animate(_curve),
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1).animate(_curve),
          alignment: widget.fromMe
              ? Alignment.bottomRight
              : Alignment.bottomLeft,
          child: widget.child,
        ),
      ),
    );
  }
}

/// C64: one message row in select mode — a check circle on the left, the row
/// content slid right by [progress] for incoming bubbles (mirrors the
/// timestamp-reveal translation) so the indicator never covers incoming
/// messages, while outgoing right-aligned bubbles stay put at full row width.
class _SelectableMessageRow extends StatelessWidget {
  final double progress; // 0..1 select-mode reveal
  final bool active;
  final bool selectable;
  final bool selected;
  final bool fromMe;
  final VoidCallback onToggle;
  final Widget child;

  const _SelectableMessageRow({
    required this.progress,
    required this.active,
    required this.selectable,
    required this.selected,
    required this.fromMe,
    required this.onToggle,
    required this.child,
  });

  static const double _revealWidth = 34;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shifted = Transform.translate(
      offset: Offset(fromMe ? 0 : _revealWidth * progress, 0),
      child: child,
    );
    final content = Stack(
      children: [
        if (selectable)
          Positioned.fill(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Opacity(
                opacity: progress,
                child: Transform.translate(
                  offset: Offset(-14 * (1 - progress), 0),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                      size: 22,
                      color: selected ? scheme.primary : scheme.outline,
                    ),
                  ),
                ),
              ),
            ),
          ),
        shifted,
      ],
    );
    if (!active) return content;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: selectable ? onToggle : null,
      onLongPress: selectable ? onToggle : null,
      child: AbsorbPointer(child: content),
    );
  }
}

/// Top contextual action bar for multi-selected messages — identical Material 3
/// / Google Messages layout and behavior to [ChatSelectionBar].
class _MessageSelectionBar extends StatelessWidget
    implements PreferredSizeWidget {
  final int count;
  final int totalCount;
  final Color backgroundColor;
  final bool asAppBar;
  final bool glass;
  final bool miuix;
  final double height;
  final VoidCallback onClose;
  final VoidCallback? onCopy;
  final VoidCallback? onForward;
  final VoidCallback? onHide;
  final VoidCallback onSelectAll;
  final VoidCallback? onSaveAttachment;
  final VoidCallback? onShareAttachment;
  final VoidCallback? onOpenAttachment;
  final VoidCallback? onEdit;
  final VoidCallback? onRetract;
  final VoidCallback? onDelete;

  const _MessageSelectionBar({
    required this.count,
    required this.totalCount,
    required this.backgroundColor,
    required this.asAppBar,
    this.glass = false,
    this.miuix = false,
    required this.height,
    required this.onClose,
    required this.onCopy,
    required this.onForward,
    required this.onHide,
    required this.onSelectAll,
    this.onSaveAttachment,
    this.onShareAttachment,
    this.onOpenAttachment,
    this.onEdit,
    this.onRetract,
    this.onDelete,
  });

  @override
  Size get preferredSize => Size.fromHeight(height);

  List<Widget> _buildActions(BuildContext context, {bool dense = false}) {
    final strings = MicaLocalizations.of(context);
    final density = dense ? VisualDensity.compact : VisualDensity.standard;
    final hasExtraSingleActions =
        onSaveAttachment != null ||
        onShareAttachment != null ||
        onOpenAttachment != null ||
        onEdit != null ||
        onRetract != null ||
        onDelete != null;

    return [
      if (onCopy != null)
        IconButton(
          visualDensity: density,
          tooltip: strings.t('chat.copy'),
          icon: const Icon(Icons.copy_outlined),
          onPressed: onCopy,
        ),
      if (onForward != null)
        IconButton(
          visualDensity: density,
          tooltip: strings.t('chat.forward'),
          icon: const Icon(Icons.forward_outlined),
          onPressed: onForward,
        ),
      IconButton(
        visualDensity: density,
        tooltip: strings.t('chat.hideMessage'),
        icon: const Icon(Icons.visibility_off_outlined),
        onPressed: onHide,
      ),
      PopupMenuButton<String>(
        tooltip: strings.t('settings.more'),
        icon: const Icon(Icons.more_vert),
        onSelected: (value) {
          switch (value) {
            case 'select_all':
              onSelectAll();
            case 'save_attachment':
              onSaveAttachment?.call();
            case 'share_attachment':
              onShareAttachment?.call();
            case 'open_attachment':
              onOpenAttachment?.call();
            case 'edit':
              onEdit?.call();
            case 'retract':
              onRetract?.call();
            case 'delete':
              onDelete?.call();
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem<String>(
            value: 'select_all',
            enabled: count < totalCount,
            child: Text(strings.t('settings.selectAll')),
          ),
          if (hasExtraSingleActions) const PopupMenuDivider(),
          if (onSaveAttachment != null)
            PopupMenuItem<String>(
              value: 'save_attachment',
              child: Text(strings.t('chat.saveAttachment')),
            ),
          if (onShareAttachment != null)
            PopupMenuItem<String>(
              value: 'share_attachment',
              child: Text(strings.t('chat.shareAttachment')),
            ),
          if (onOpenAttachment != null)
            PopupMenuItem<String>(
              value: 'open_attachment',
              child: Text(strings.t('chat.openAttachment')),
            ),
          if (onEdit != null)
            PopupMenuItem<String>(
              value: 'edit',
              child: Text(strings.t('common.edit')),
            ),
          if (onRetract != null)
            PopupMenuItem<String>(
              value: 'retract',
              child: Text(strings.t('chat.undoSend')),
            ),
          if (onDelete != null)
            PopupMenuItem<String>(
              value: 'delete',
              child: Text(strings.t('common.delete')),
            ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    if (asAppBar && miuix) {
      return MicaMiuixSmallAppBar(
        key: const ValueKey('message-selection-appbar'),
        title: '$count',
        navigationIcon: MicaMiuixIconButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(Icons.close_rounded),
          onPressed: onClose,
        ),
        actions: _buildActions(context, dense: true),
      );
    }
    if (asAppBar && glass) {
      return buildMicaGlassAppBar(
        key: const ValueKey('message-selection-appbar'),
        centerTitle: false,
        alwaysShowSurface: true,
        leading: MicaGlassNavButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(CupertinoIcons.xmark),
          onPressed: onClose,
        ),
        title: Text(
          '$count',
          style: Theme.of(
            context,
          ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
        ),
        actions: [
          MicaGlassPill(
            minHeight: 42,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: _buildActions(context, dense: true),
            ),
          ),
        ],
      );
    }
    if (asAppBar) {
      return AppBar(
        key: const ValueKey('message-selection-appbar'),
        backgroundColor: backgroundColor,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(Icons.close),
          onPressed: onClose,
        ),
        titleSpacing: 4,
        title: Text(
          '$count',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        actions: _buildActions(context),
      );
    }

    return Material(
      key: const ValueKey('message-selection-bar'),
      color: backgroundColor,
      child: SizedBox(
        height: height,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(
            children: [
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: strings.t('settings.cancel'),
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
              Text(
                '$count',
                style: Theme.of(
                  context,
                ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerEnd,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: _buildActions(context, dense: true),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// C75: reports its child's laid-out height after every layout pass, so the
/// message list can reserve exactly the space the bottom overlay occupies.
class _MeasuredHeight extends StatefulWidget {
  final ValueChanged<double> onChanged;
  final Widget child;
  const _MeasuredHeight({required this.onChanged, required this.child});

  @override
  State<_MeasuredHeight> createState() => _MeasuredHeightState();
}

class _MeasuredHeightState extends State<_MeasuredHeight> {
  final GlobalKey _key = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scheduleReport();
  }

  @override
  void didUpdateWidget(covariant _MeasuredHeight oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleReport();
  }

  void _scheduleReport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _key.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      widget.onChanged(box.size.height);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Every layout pass re-reports: the composer grows line by line while
    // typing, and the voice bars swap in at a different height.
    _scheduleReport();
    return KeyedSubtree(key: _key, child: widget.child);
  }
}

class _JumpToBottomButton extends StatelessWidget {
  final VoidCallback onTap;
  final int unreadCount;

  const _JumpToBottomButton({required this.onTap, this.unreadCount = 0});

  Widget _badge(BuildContext context, Color bg, Color fg) {
    final text = unreadCount > 99 ? '99+' : '$unreadCount';
    return Container(
      margin: const EdgeInsets.only(left: 6),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: fg,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (maybeIsMiuixTheme(context, listen: true)) {
      final colors = MiuixTheme.of(context).colors;
      return MiuixCard(
        cornerRadius: 20,
        onPressed: onTap,
        insideMargin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 18,
              color: colors.primary,
            ),
            const SizedBox(width: 4),
            Text(
              MicaLocalizations.of(context).t('chat.backToBottom'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w600,
                height: 1.0,
              ),
            ),
            if (unreadCount > 0)
              _badge(context, colors.primary, colors.onPrimary),
          ],
        ),
      );
    }
    final glass = _isLiquidGlassTheme(context);
    if (glass) {
      return MicaGlassPill(
        onTap: onTap,
        minHeight: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              CupertinoIcons.chevron_down,
              size: 16,
              color: scheme.primary,
            ),
            const SizedBox(width: 4),
            Text(
              MicaLocalizations.of(context).t('chat.backToBottom'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w600,
                height: 1.0,
              ),
            ),
            if (unreadCount > 0)
              _badge(context, scheme.primary, scheme.onPrimary),
          ],
        ),
      );
    }
    return Material(
      color: scheme.surface.withValues(alpha: 0.92),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      elevation: 4,
      shadowColor: Colors.black.withValues(alpha: 0.20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 18,
                color: scheme.primary,
              ),
              const SizedBox(width: 4),
              Text(
                MicaLocalizations.of(context).t('chat.backToBottom'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w700,
                  height: 1.0,
                ),
              ),
              if (unreadCount > 0)
                _badge(context, scheme.primary, scheme.onPrimary),
            ],
          ),
        ),
      ),
    );
  }
}

class _LoadMoreHistoryButton extends StatelessWidget {
  final VoidCallback onTap;

  const _LoadMoreHistoryButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = MicaLocalizations.of(context).t('chat.loadMore');
    final scheme = Theme.of(context).colorScheme;
    if (maybeIsMiuixTheme(context, listen: true)) {
      final colors = MiuixTheme.of(context).colors;
      return MiuixCard(
        cornerRadius: 18,
        onPressed: onTap,
        insideMargin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: colors.primary,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
        ),
      );
    }
    if (_isLiquidGlassTheme(context)) {
      return MicaGlassPill(
        onTap: onTap,
        minHeight: 34,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w600,
            height: 1.0,
          ),
        ),
      );
    }
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        minimumSize: const Size(0, 34),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.65),
        foregroundColor: scheme.primary,
      ),
      child: Text(label),
    );
  }
}

class _ThreadBackButton extends StatelessWidget {
  final bool hasOtherUnread;
  final bool glass;
  final bool miuix;

  const _ThreadBackButton({
    required this.hasOtherUnread,
    this.glass = false,
    this.miuix = false,
  });

  @override
  Widget build(BuildContext context) {
    final route = ModalRoute.of(context);
    final canPop = route?.canPop ?? Navigator.of(context).canPop();
    if (!canPop) return const SizedBox.shrink();
    if (miuix) {
      return MicaMiuixIconButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context),
        showBadge: hasOtherUnread,
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
      );
    }
    if (glass) {
      return MicaGlassNavButton(
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () => Navigator.maybePop(context),
        showBadge: hasOtherUnread,
        icon: const Icon(CupertinoIcons.back),
      );
    }
    return IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: () => Navigator.maybePop(context),
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          const Icon(Icons.arrow_back),
          if (hasOtherUnread)
            Positioned(
              right: -3,
              top: -3,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF3B30),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.surface,
                    width: 2,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ChatBackground extends StatelessWidget {
  final Widget child;
  const _ChatBackground({required this.child});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeController>();
    final path = theme.chatBackgroundPath;
    if (path == null || path.isEmpty) {
      if (theme.useLiquidGlass) {
        return DecoratedBox(
          decoration: BoxDecoration(color: liquidGlassChatCanvasColor(context)),
          child: child,
        );
      }
      if (theme.useBlackWhite || theme.useLinuxTheme || theme.useMiuix) {
        return DecoratedBox(
          decoration: BoxDecoration(color: scheme.surface),
          child: child,
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(color: _accent1_50(scheme)),
        child: child,
      );
    }

    final file = File(path);
    if (!file.existsSync()) {
      if (theme.useLiquidGlass) {
        return DecoratedBox(
          decoration: BoxDecoration(color: liquidGlassChatCanvasColor(context)),
          child: child,
        );
      }
      if (theme.useBlackWhite || theme.useLinuxTheme || theme.useMiuix) {
        return DecoratedBox(
          decoration: BoxDecoration(color: scheme.surface),
          child: child,
        );
      }
      return DecoratedBox(
        decoration: BoxDecoration(color: _accent1_50(scheme)),
        child: child,
      );
    }
    final brightness = Theme.of(context).brightness;
    final overlay = brightness == Brightness.dark
        ? Colors.black.withValues(alpha: 0.38)
        : Colors.white.withValues(alpha: 0.30);

    return Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(child: Image.file(file, fit: BoxFit.cover)),
        ExcludeSemantics(
          child: DecoratedBox(decoration: BoxDecoration(color: overlay)),
        ),
        child,
      ],
    );
  }
}

Color _accent1_10(ColorScheme scheme) => _isInkWashScheme(scheme)
    ? scheme.surfaceContainerHigh
    : Color.alphaBlend(scheme.primary.withValues(alpha: 0.06), scheme.surface);

Color _accent1_50(ColorScheme scheme) => _isInkWashScheme(scheme)
    ? scheme.surface
    : Color.alphaBlend(scheme.primary.withValues(alpha: 0.10), scheme.surface);

Color _accent1_100(ColorScheme scheme) => Color.alphaBlend(
  scheme.primary.withValues(alpha: _isInkWashScheme(scheme) ? 0.0 : 0.18),
  scheme.surfaceContainerLowest,
);

Color _accent1_500(ColorScheme scheme) => scheme.primary;

Color _accent1_600(ColorScheme scheme) => scheme.primary;

Color _accent1_800(ColorScheme scheme) => scheme.primary;

Color _accent2_600(ColorScheme scheme) => scheme.secondary;

Color _accent2_800(ColorScheme scheme) => Color.alphaBlend(
  scheme.secondary.withValues(alpha: _isInkWashScheme(scheme) ? 1.0 : 0.94),
  scheme.surfaceContainerHighest,
);

Color _accent3_500(ColorScheme scheme) => scheme.tertiary;

Color _accent3_600(ColorScheme scheme) => scheme.tertiary;

bool _isLiquidGlassTheme(BuildContext context) =>
    context.watch<ThemeController>().useLiquidGlass;

bool _isInkWashScheme(ColorScheme scheme) =>
    (scheme.brightness == Brightness.light &&
        scheme.primary == const Color(0xFF111111)) ||
    (scheme.brightness == Brightness.dark &&
        scheme.primary == const Color(0xFFFFFFFF));

Color _glassIncomingBubble(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xFF262629) : const Color(0xFFE9E9EB);
}

enum MessageAction {
  copy,
  forward,
  saveAttachment,
  shareAttachment,
  openAttachment,
  select,
  hide,
  edit,
  retract,
  delete,
  deletePending,
}

// C64: the action menu must open the instant the long-press lands — awaiting
// a full HTTP round-trip first was the "手感" problem. Capabilities are cached
// module-wide (prefetched on thread open, ~always warm); a cold cache waits at
// most 300ms before opening with the last-known set.
MessageActionCapabilities _messageActionCaps =
    const MessageActionCapabilities();
DateTime? _messageActionCapsAt;
Future<MessageActionCapabilities>? _messageActionCapsFetch;
ApiClient? _messageActionCapsApi;
int _messageActionCapsGeneration = 0;

Future<MessageActionCapabilities> _fetchMessageActionCapabilities(
  ApiClient api,
) {
  if (!identical(api, _messageActionCapsApi)) {
    _messageActionCapsApi = api;
    _messageActionCaps = const MessageActionCapabilities();
    _messageActionCapsAt = null;
    _messageActionCapsFetch = null;
    _messageActionCapsGeneration++;
  }
  final generation = _messageActionCapsGeneration;
  final at = _messageActionCapsAt;
  if (at != null &&
      DateTime.now().difference(at) < const Duration(minutes: 2)) {
    return Future.value(_messageActionCaps);
  }
  return _messageActionCapsFetch ??= api
      .getMessageActionCapabilities()
      .then((caps) {
        if (generation != _messageActionCapsGeneration) {
          return _messageActionCaps;
        }
        _messageActionCaps = caps;
        _messageActionCapsAt = DateTime.now();
        return caps;
      })
      .catchError((_) => _messageActionCaps)
      .whenComplete(() {
        if (generation == _messageActionCapsGeneration) {
          _messageActionCapsFetch = null;
        }
      });
}

void prefetchMessageActionCapabilities(ApiClient api, {bool force = false}) {
  if (force) {
    _messageActionCapsAt = null;
    _messageActionCapsFetch = null;
    _messageActionCaps = const MessageActionCapabilities();
    _messageActionCapsGeneration++;
  }
  unawaited(_fetchMessageActionCapabilities(api));
}

Future<void> showMessageActionMenu(
  BuildContext context,
  MessageModel message,
  Offset globalPosition, {
  String? chatGuid,
  ApiClient? api,
  AttachmentModel? attachment,
  void Function(String guid)? onRetracted,
  Future<void> Function()? onChanged,
  Future<void> Function()? onHide,
  Future<void> Function(String tempId)? onDeletePending,
  void Function(String guid)? onSelect,
}) async {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
  final text = displayText(message);
  if (!isLinuxDesktop) unawaited(HapticFeedback.mediumImpact());
  var caps = const MessageActionCapabilities();
  if (api != null && message.guid.isNotEmpty) {
    caps = await _fetchMessageActionCapabilities(api).timeout(
      const Duration(milliseconds: 300),
      onTimeout: () => _messageActionCaps,
    );
  }
  if (!context.mounted) return;
  // The attachment the Save/Share/Open items act on: the long-pressed tile's,
  // else the message's only attachment.
  final actionAttachment =
      attachment ??
      (message.attachments.length == 1 ? message.attachments.single : null);
  final canAttachmentActions =
      api != null &&
      actionAttachment != null &&
      actionAttachment.guid.isNotEmpty &&
      !actionAttachment.guid.startsWith('local-') &&
      !actionAttachment.isLinkPreview;
  final scheme = Theme.of(context).colorScheme;
  final strings = MicaLocalizations.of(context);
  final canForward =
      api != null &&
      !message.isRetracted &&
      ((text?.trim().isNotEmpty ?? false) || message.attachments.isNotEmpty);
  final canMutate =
      api != null &&
      chatGuid != null &&
      chatGuid.isNotEmpty &&
      message.guid.isNotEmpty &&
      !message.guid.startsWith('tmp-') &&
      !message.isRetracted;
  final canRemoveLocal =
      onDeletePending != null &&
      message.guid.isEmpty &&
      message.tempId != null &&
      (message.localState == LocalSendState.failed ||
          deliveryStateFor(message) ==
              MessageDeliveryState.awaitingConfirmation);
  final items = <PopupMenuEntry<MessageAction>>[
    if (text != null)
      PopupMenuItem<MessageAction>(
        value: MessageAction.copy,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.copy),
          title: Text(strings.t('chat.copy')),
        ),
      ),
    if (canForward)
      PopupMenuItem<MessageAction>(
        value: MessageAction.forward,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.forward_outlined),
          title: Text(strings.t('chat.forward')),
        ),
      ),
    if (canAttachmentActions) ...[
      PopupMenuItem<MessageAction>(
        value: MessageAction.saveAttachment,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.file_download_outlined),
          title: Text(strings.t('chat.saveAttachment')),
        ),
      ),
      PopupMenuItem<MessageAction>(
        value: MessageAction.shareAttachment,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.ios_share_outlined),
          title: Text(strings.t('chat.shareAttachment')),
        ),
      ),
      PopupMenuItem<MessageAction>(
        value: MessageAction.openAttachment,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.open_in_new_outlined),
          title: Text(strings.t('chat.openAttachment')),
        ),
      ),
    ],
    if (onSelect != null && message.guid.isNotEmpty)
      PopupMenuItem<MessageAction>(
        value: MessageAction.select,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.checklist),
          title: Text(strings.t('settings.select')),
        ),
      ),
    if (onHide != null && message.guid.isNotEmpty)
      PopupMenuItem<MessageAction>(
        value: MessageAction.hide,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.visibility_off_outlined),
          title: Text(MicaLocalizations.of(context).t('chat.hideMessage')),
        ),
      ),
    if (canMutate && caps.edit && message.isFromMe && text != null)
      PopupMenuItem<MessageAction>(
        value: MessageAction.edit,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.edit_outlined),
          title: Text(MicaLocalizations.of(context).t('common.edit')),
        ),
      ),
    if (canMutate && caps.retract && message.isFromMe)
      PopupMenuItem<MessageAction>(
        value: MessageAction.retract,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.undo),
          title: Text(MicaLocalizations.of(context).t('chat.undoSend')),
        ),
      ),
    if (canMutate && caps.delete)
      PopupMenuItem<MessageAction>(
        value: MessageAction.delete,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.delete_outline),
          title: Text(MicaLocalizations.of(context).t('common.delete')),
        ),
      ),
    if (canRemoveLocal)
      PopupMenuItem<MessageAction>(
        value: MessageAction.deletePending,
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.delete_outline),
          title: Text(strings.t('chat.removeLocalSend')),
        ),
      ),
  ];
  final selected = await showMenu<MessageAction>(
    context: context,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
    color: Color.alphaBlend(
      _accent3_600(scheme).withValues(alpha: 0.08),
      scheme.surface,
    ),
    position: RelativeRect.fromRect(
      Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 1, 1),
      Offset.zero & overlay.size,
    ),
    items: items,
  );
  if (!context.mounted || selected == null) return;
  switch (selected) {
    case MessageAction.copy:
      if (text == null) return;
      await Clipboard.setData(ClipboardData(text: text));
      if (!context.mounted) return;
      TopBanner.show(context, strings.t('chat.messageCopied'));
      break;
    case MessageAction.forward:
      if (api == null) return;
      await _forwardMessage(
        context,
        api,
        message,
        onForwarded: (target) async {
          if (chatGuid != null && target.guid == chatGuid) {
            await onChanged?.call();
          }
        },
      );
      break;
    case MessageAction.saveAttachment:
    case MessageAction.shareAttachment:
    case MessageAction.openAttachment:
      if (api == null || actionAttachment == null) return;
      await runAttachmentAction(
        context,
        api: api,
        attachment: actionAttachment,
        action: switch (selected) {
          MessageAction.saveAttachment => AttachmentAction.save,
          MessageAction.shareAttachment => AttachmentAction.share,
          _ => AttachmentAction.open,
        },
      );
      break;
    case MessageAction.select:
      onSelect?.call(message.serverKey);
      break;
    case MessageAction.hide:
      await onHide?.call();
      if (!context.mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.messageHidden'),
      );
      break;
    case MessageAction.edit:
      if (api == null || chatGuid == null || text == null) return;
      final edited = await _promptForEditedMessage(context, text);
      if (!context.mounted || edited == null) return;
      await _runMessageAction(
        context,
        () => api.editMessage(chatGuid, message.guid, edited),
        success: MicaLocalizations.of(context).t('chat.editQueued'),
        onChanged: onChanged,
      );
      break;
    case MessageAction.retract:
      if (api == null || chatGuid == null) return;
      final ok = await _confirmMessageAction(
        context,
        title: MicaLocalizations.of(context).t('chat.undoSend'),
        body: MicaLocalizations.of(context).t('chat.undoSendBody'),
        confirm: MicaLocalizations.of(context).t('chat.undoSend'),
      );
      if (!context.mounted || !ok) return;
      await _runMessageAction(
        context,
        () => api.retractMessage(chatGuid, message.guid),
        success: MicaLocalizations.of(context).t('chat.undoSendQueued'),
        onChanged: () async {
          await onChanged?.call();
          onRetracted?.call(message.serverKey);
        },
      );
      break;
    case MessageAction.delete:
      if (api == null || chatGuid == null) return;
      final ok = await _confirmMessageAction(
        context,
        title: MicaLocalizations.of(context).t('chat.deleteMessage'),
        body: MicaLocalizations.of(context).t('chat.deleteMessageBody'),
        confirm: MicaLocalizations.of(context).t('common.delete'),
      );
      if (!context.mounted || !ok) return;
      await _runMessageAction(
        context,
        () => api.deleteMessage(chatGuid, message.guid),
        success: MicaLocalizations.of(context).t('chat.deleteQueued'),
        onChanged: () async {
          await onHide?.call();
          await onChanged?.call();
        },
      );
      break;
    case MessageAction.deletePending:
      final tempId = message.tempId;
      if (tempId == null) return;
      await onDeletePending?.call(tempId);
      break;
  }
}

Future<String?> _promptForEditedMessage(
  BuildContext context,
  String initialText,
) async {
  final strings = MicaLocalizations.of(context);
  final result = await showAppTextInput(
    context: context,
    title: strings.t('chat.editMessage'),
    initialText: initialText,
    maxLines: 5,
    cancelLabel: strings.t('common.cancel'),
    confirmLabel: strings.t('common.save'),
  );
  if (result == null || result.isEmpty || result == initialText) return null;
  return result;
}

List<AttachmentModel> _forwardableAttachments(MessageModel message) =>
    message.attachments
        .where(
          (a) =>
              !a.isLinkPreview &&
              a.guid.trim().isNotEmpty &&
              !a.guid.startsWith('local-'),
        )
        .toList(growable: false);

Future<void> _forwardMessage(
  BuildContext context,
  ApiClient api,
  MessageModel message, {
  Future<void> Function(ChatSummary target)? onForwarded,
}) => _forwardMessages(context, api, [message], onForwarded: onForwarded);

/// C64: forwards [messages] (chronological) to one picked target, one message
/// at a time. Skips retracted messages and link-preview metadata blobs, handles
/// `send_confirmation_timeout` on both text and attachment sends, refreshes the
/// current chat immediately when forwarding into it, and runs catch-up.
Future<void> _forwardMessages(
  BuildContext context,
  ApiClient api,
  List<MessageModel> messages, {
  Future<void> Function(ChatSummary target)? onForwarded,
}) async {
  final app = context.read<AppController>();
  final payloads = <({String? text, List<AttachmentModel> attachments})>[];
  for (final message in messages) {
    if (message.isRetracted) continue;
    final text = displayText(message)?.trim();
    final attachments = _forwardableAttachments(message);
    if ((text != null && text.isNotEmpty) || attachments.isNotEmpty) {
      payloads.add((text: text, attachments: attachments));
    }
  }
  if (payloads.isEmpty) {
    TopBanner.show(
      context,
      MicaLocalizations.of(context).t('chat.forwardUnavailable'),
    );
    return;
  }

  final target = await _pickForwardTarget(
    context,
    needsText: payloads.any((p) => p.text?.isNotEmpty ?? false),
    needsAttachments: payloads.any((p) => p.attachments.isNotEmpty),
  );
  if (!context.mounted || target == null) return;

  await _runMessageAction(
    context,
    () async {
      for (final payload in payloads) {
        final text = payload.text;
        if (text != null && text.isNotEmpty) {
          try {
            await api.sendText(
              chatGuid: target.guid,
              tempGuid: _forwardTempGuid('txt'),
              message: text,
            );
          } on ApiException catch (e) {
            // Sent, confirmation still pending — not a failure.
            if (e.code != 'send_confirmation_timeout') rethrow;
          }
        }
        for (final attachment in payload.attachments) {
          final bytes = await MediaCache.instance.attachmentFull(
            api,
            attachment.guid,
          );
          try {
            await api.sendAttachment(
              chatGuid: target.guid,
              tempGuid: _forwardTempGuid('att'),
              bytes: bytes,
              filename: attachment.displayName,
              isAudioMessage: attachment.isVoiceMessage,
            );
          } on ApiException catch (e) {
            if (e.code != 'send_confirmation_timeout') rethrow;
          }
        }
      }
      // Pull the forwarded rows promptly (also covers forwarding into the
      // currently open chat).
      unawaited(app.catchUp(reason: 'forwarded', minInterval: Duration.zero));
    },
    success: MicaLocalizations.of(context).t('chat.forwarded'),
    fallbackError: MicaLocalizations.of(context).t('chat.forwardUnavailable'),
    onChanged: onForwarded == null ? null : () => onForwarded(target),
  );
}

String _forwardTempGuid(String kind) =>
    'tmp-fwd-$kind-${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 20)}';

Future<ChatSummary?> _pickForwardTarget(
  BuildContext context, {
  required bool needsText,
  required bool needsAttachments,
}) async {
  final app = context.read<AppController>();
  final contacts = context.read<ContactsService>();
  final chats = await app.cache.listChats();
  if (!context.mounted) return null;
  final targets = mergeChatsByContact(chats, contacts.contactIdFor)
      .map((m) {
        final route = _forwardRouteFor(
          m,
          allowSmsSend: app.allowSmsSend,
          needsText: needsText,
          needsAttachments: needsAttachments,
          isTestContact: app.isTestContactChat,
        );
        return route == null ? null : (merged: m, route: route);
      })
      .whereType<({MergedChat merged, ChatSummary route})>()
      .toList(growable: false);
  if (targets.isEmpty) {
    TopBanner.show(
      context,
      MicaLocalizations.of(context).t('chat.forwardNoTarget'),
    );
    return null;
  }

  return showAppBottomSheet<ChatSummary>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _ForwardTargetSheet(
      targets: targets,
      app: app,
      contacts: contacts,
    ),
  );
}

class _ForwardTargetSheet extends StatefulWidget {
  final List<({MergedChat merged, ChatSummary route})> targets;
  final AppController app;
  final ContactsService contacts;

  const _ForwardTargetSheet({
    required this.targets,
    required this.app,
    required this.contacts,
  });

  @override
  State<_ForwardTargetSheet> createState() => _ForwardTargetSheetState();
}

class _ForwardTargetSheetState extends State<_ForwardTargetSheet> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strings = MicaLocalizations.of(context);
    final q = _query.trim().toLowerCase();
    final filtered = q.isEmpty
        ? widget.targets
        : widget.targets
              .where((item) {
                final chat = item.merged.primary;
                final title = chat.displayTitle(
                  resolveName: widget.contacts.displayNameFor,
                );
                final hay = [
                  title,
                  chat.chatIdentifier ?? '',
                  item.route.service.label,
                  for (final p in chat.participants)
                    widget.contacts.displayNameFor(p) ?? p,
                ].join(' ').toLowerCase();
                return hay.contains(q);
              })
              .toList(growable: false);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                  strings.t('chat.forwardTo'),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (widget.targets.length > 6)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _searchCtrl,
                    onChanged: (value) => setState(() => _query = value),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: strings.t('chat.searchChats'),
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: _query.isEmpty
                          ? null
                          : IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(() => _query = '');
                              },
                            ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                      ),
                    ),
                  ),
                ),
              Flexible(
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                          child: Text(
                            strings
                                .t('chat.noChatMatches')
                                .replaceAll('{query}', _query),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: scheme.outlineVariant),
                        itemBuilder: (ctx, i) {
                          final item = filtered[i];
                          final chat = item.merged.primary;
                          final title = chat.displayTitle(
                            resolveName: widget.contacts.displayNameFor,
                          );
                          final customAvatarPath = widget.app
                              .customAvatarPathFor(
                                item.merged.localCustomizationKey,
                              );
                          final testAvatarAsset =
                              item.merged.routes.any(
                                (route) =>
                                    widget.app.isTestContactChat(route.guid),
                              )
                              ? AppController.testContactAvatarAsset
                              : null;
                          return ListTile(
                            leading: HandleAvatar(
                              title: title,
                              handle: chat.isGroup ? null : chat.chatIdentifier,
                              participantHandles: chat.participants,
                              isGroup: chat.isGroup,
                              radius: 21,
                              localAvatarPath: customAvatarPath,
                              assetAvatarPath: testAvatarAsset,
                            ),
                            title: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              item.route.service.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            onTap: () => Navigator.of(ctx).pop(item.route),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

ChatSummary? _forwardRouteFor(
  MergedChat merged, {
  required bool allowSmsSend,
  required bool needsText,
  required bool needsAttachments,
  bool Function(String guid)? isTestContact,
}) {
  for (final route in merged.routes) {
    if (needsText && !route.canSendText(allowSmsSend: allowSmsSend)) continue;
    if (needsAttachments &&
        (!route.canSendAttachments(allowSmsSend: allowSmsSend) ||
            (isTestContact?.call(route.guid) ?? false))) {
      continue;
    }
    return route;
  }
  return null;
}

Future<bool> _confirmMessageAction(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
}) async {
  return await showAppDialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(title),
          content: Text(body),
          cancelLabel: MicaLocalizations.of(context).t('common.cancel'),
          onCancel: () => Navigator.pop(context, false),
          confirmLabel: confirm,
          onConfirm: () => Navigator.pop(context, true),
          destructive: true,
        ),
      ) ??
      false;
}

Future<void> _runMessageAction(
  BuildContext context,
  Future<void> Function() run, {
  required String success,
  String? fallbackError,
  Future<void> Function()? onChanged,
}) async {
  try {
    await run();
    await onChanged?.call();
    if (!context.mounted) return;
    TopBanner.show(context, success);
  } on ApiException catch (e) {
    if (!context.mounted) return;
    TopBanner.show(context, e.friendly, kind: TopBannerKind.error);
  } catch (_) {
    if (!context.mounted) return;
    TopBanner.show(
      context,
      fallbackError ??
          MicaLocalizations.of(context).t('common.notConnectedServer'),
      kind: TopBannerKind.error,
    );
  }
}

class _EffectBubble extends StatefulWidget {
  final MessageSendEffect effect;
  final int trigger;
  final Widget child;

  const _EffectBubble({
    required this.effect,
    required this.trigger,
    required this.child,
  });

  @override
  State<_EffectBubble> createState() => _EffectBubbleState();
}

class _EffectBubbleState extends State<_EffectBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _hasPlayed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
    );
  }

  static const _durations = {
    MessageSendEffect.slam: Duration(milliseconds: 640),
    MessageSendEffect.loud: Duration(milliseconds: 900),
    MessageSendEffect.gentle: Duration(milliseconds: 1300),
  };

  @override
  void didUpdateWidget(covariant _EffectBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    final d = _durations[widget.effect];
    if (widget.trigger != oldWidget.trigger && d != null) {
      _hasPlayed = true;
      _controller
        ..duration = d
        ..forward(from: 0);
      if (widget.effect == MessageSendEffect.slam ||
          widget.effect == MessageSendEffect.loud) {
        HapticFeedback.heavyImpact();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasPlayed || !_durations.containsKey(widget.effect)) {
      return widget.child;
    }
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = _controller.value.clamp(0.0, 1.0);
        var scale = 1.0;
        var dx = 0.0;
        var dy = 0.0;
        var rotation = 0.0;
        var opacity = 1.0;
        switch (widget.effect) {
          // Slam: the bubble drops in oversized and tilted, hits with a hard
          // squash (overshoots below 1.0), then springs upright with a quick
          // decaying rattle — Apple's "impact".
          case MessageSendEffect.slam:
            if (t < 0.30) {
              final p = t / 0.30;
              final e = Curves.easeIn.transform(p);
              scale = 1.55 - 0.70 * e; // 1.55 → 0.85
              rotation = -0.16 * (1 - e);
              opacity = 0.25 + 0.75 * p;
            } else {
              final p = (t - 0.30) / 0.70;
              scale = 0.85 + 0.15 * Curves.elasticOut.transform(p);
              final damp = (1 - p) * (1 - p);
              dx = math.sin(p * math.pi * 9) * 6 * damp;
              dy = math.sin(p * math.pi * 7) * 3 * damp;
              rotation = math.sin(p * math.pi * 8) * 0.02 * damp;
            }
          // Loud: pops up big, trembles violently at size, then shrinks back.
          case MessageSendEffect.loud:
            if (t < 0.20) {
              scale = 1 + 0.42 * Curves.easeOutBack.transform(t / 0.20);
            } else if (t < 0.68) {
              final p = (t - 0.20) / 0.48;
              scale = 1.40 + math.sin(p * math.pi * 6) * 0.04;
              final amp = 1 - 0.4 * p;
              dx = math.sin(p * math.pi * 16) * 8 * amp;
              dy = math.cos(p * math.pi * 13) * 4 * amp;
              rotation = math.sin(p * math.pi * 14) * 0.035 * amp;
            } else {
              final p = (t - 0.68) / 0.32;
              scale = 1.40 - 0.40 * Curves.easeInOutCubic.transform(p);
            }
          // Gentle: arrives tiny and rises slowly to full size — understated.
          case MessageSendEffect.gentle:
            final e = Curves.easeOutCubic.transform(t);
            scale = 0.35 + 0.65 * e;
            opacity = (t / 0.30).clamp(0.0, 1.0) * 0.5 + 0.5;
          // Screen effects + invisible ink are handled elsewhere; nothing to
          // animate on the bubble here.
          default:
            break;
        }
        return Opacity(
          opacity: opacity,
          child: Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.rotate(
              angle: rotation,
              child: Transform.scale(scale: scale, child: child),
            ),
          ),
        );
      },
    );
  }
}

/// Apple's "Invisible Ink": the message content is hidden behind a cloud of
/// shimmering grey dust and revealed on tap. Tapping again (or the "Sent with
/// Invisible Ink" label, via [trigger]) hides it once more.
class _InvisibleInkBubble extends StatefulWidget {
  final int trigger;
  final Color coverColor;
  final double radius;
  final Widget child;

  const _InvisibleInkBubble({
    required this.trigger,
    required this.coverColor,
    required this.radius,
    required this.child,
  });

  @override
  State<_InvisibleInkBubble> createState() => _InvisibleInkBubbleState();
}

class _InvisibleInkBubbleState extends State<_InvisibleInkBubble>
    with TickerProviderStateMixin {
  // Continuous twinkle of the dust while hidden.
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 2),
  )..repeat();
  // 0 = fully covered, 1 = fully revealed.
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );
  late final List<_InkParticle> _particles = _buildParticles();

  List<_InkParticle> _buildParticles() {
    final rng = math.Random(widget.hashCode);
    return List.generate(160, (_) {
      return _InkParticle(
        x: rng.nextDouble(),
        y: rng.nextDouble(),
        r: 0.5 + rng.nextDouble() * 1.4,
        phase: rng.nextDouble() * math.pi * 2,
        speed: 0.6 + rng.nextDouble() * 1.6,
        bright: rng.nextBool(),
      );
    });
  }

  @override
  void didUpdateWidget(covariant _InvisibleInkBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger != oldWidget.trigger) _toggle();
  }

  void _toggle() {
    if (_reveal.value > 0.5) {
      _reveal.reverse();
      if (!_shimmer.isAnimating) _shimmer.repeat();
    } else {
      HapticFeedback.selectionClick();
      _reveal.forward();
    }
  }

  @override
  void dispose() {
    _shimmer.dispose();
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: AnimatedBuilder(
            animation: Listenable.merge([_shimmer, _reveal]),
            builder: (context, _) {
              final revealed = _reveal.value >= 0.999;
              // Stop burning CPU on the twinkle once fully revealed.
              if (revealed && _shimmer.isAnimating) _shimmer.stop();
              final overlay = IgnorePointer(
                ignoring: revealed,
                child: CustomPaint(
                  painter: _InkPainter(
                    reveal: _reveal.value,
                    shimmer: _shimmer.value,
                    particles: _particles,
                    cover: widget.coverColor,
                    radius: widget.radius,
                  ),
                ),
              );
              if (revealed) return overlay;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _reveal.forward(),
                child: overlay,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _InkParticle {
  final double x; // normalized 0..1
  final double y;
  final double r;
  final double phase;
  final double speed;
  final bool bright;
  const _InkParticle({
    required this.x,
    required this.y,
    required this.r,
    required this.phase,
    required this.speed,
    required this.bright,
  });
}

class _InkPainter extends CustomPainter {
  final double reveal; // 0 hidden → 1 revealed
  final double shimmer; // 0..1 repeating
  final List<_InkParticle> particles;
  final Color cover;
  final double radius;

  _InkPainter({
    required this.reveal,
    required this.shimmer,
    required this.particles,
    required this.cover,
    required this.radius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (reveal >= 1) return;
    final coverAmount = 1 - Curves.easeInOut.transform(reveal);
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(math.min(radius, size.height / 2)),
    );
    canvas.save();
    canvas.clipRRect(rrect);
    // Opaque-ish base hides the text/photo underneath.
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = cover.withValues(alpha: 0.94 * coverAmount),
    );
    // Twinkling dust. On reveal it scatters upward a little and fades.
    final rise = (1 - coverAmount) * 10;
    final dot = Paint();
    for (final p in particles) {
      final twinkle =
          0.25 +
          0.75 *
              (0.5 + 0.5 * math.sin(shimmer * math.pi * 2 * p.speed + p.phase));
      final a = (twinkle * coverAmount).clamp(0.0, 1.0);
      dot.color = (p.bright ? const Color(0xFFFFFFFF) : const Color(0xFF3A3A3C))
          .withValues(alpha: a * (p.bright ? 0.9 : 0.6));
      canvas.drawCircle(
        Offset(p.x * size.width, p.y * size.height - rise * p.y),
        p.r,
        dot,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) =>
      old.reveal != reveal || old.shimmer != shimmer;
}

class _DateSeparator extends StatelessWidget {
  final String label;
  const _DateSeparator({required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Semantics(
        label: label,
        child: ExcludeSemantics(
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              textHeightBehavior: const TextHeightBehavior(
                applyHeightToFirstAscent: false,
                applyHeightToLastDescent: false,
                leadingDistribution: TextLeadingDistribution.even,
              ),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.15,
                leadingDistribution: TextLeadingDistribution.even,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatefulWidget {
  final MessageModel message;
  final ApiClient? api;
  final List<AttachmentModel> threadImages;
  final bool isGroup;

  /// Precomputed (ThreadPresentationBuilder): sender label (groups only) + body.
  final String? senderName;
  final bool showSenderName;
  final bool showSenderAvatar;
  final String? body;

  /// Part I: whether to render the delivery-status line.
  final bool showStatus;

  final double timestampRevealProgress;
  final bool showBubbleTail;
  final bool compactWithPrevious;
  final bool compactWithNext;

  /// Tapbacks merged onto this message (chips), the quoted reply (if any), and
  /// the send-effect hint label (if any).
  final List<MessageModel> reactions;
  final List<MessageModel> stickers;
  final ReplyPreview? reply;
  final bool highlighted;
  final String? effectHint;
  final MessageSendEffect sendEffect;
  final int effectTrigger;
  final VoidCallback? onPlayEffect;
  final VoidCallback onRetry;
  final ValueChanged<String?> onReplyTap;

  /// C64: unified long-press. [attachment] is set when the press landed on an
  /// attachment tile, so the menu can offer Save/Share/Open for that file.
  final void Function(Offset globalPosition, [AttachmentModel? attachment])
  onActions;

  /// C63: live upload progress for a pending attachment send (0..1); non-null
  /// only while this bubble's message is uploading.
  final ValueListenable<double>? uploadProgress;

  const _MessageBubble({
    required this.message,
    required this.api,
    required this.threadImages,
    required this.isGroup,
    required this.senderName,
    required this.showSenderName,
    required this.showSenderAvatar,
    required this.body,
    required this.showStatus,
    required this.timestampRevealProgress,
    required this.showBubbleTail,
    required this.compactWithPrevious,
    required this.compactWithNext,
    this.reactions = const [],
    this.stickers = const [],
    this.reply,
    required this.highlighted,
    this.effectHint,
    required this.sendEffect,
    required this.effectTrigger,
    this.onPlayEffect,
    required this.onRetry,
    required this.onReplyTap,
    required this.onActions,
    this.uploadProgress,
  });

  @override
  State<_MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<_MessageBubble> {
  int _imageGalleryIndex(
    AttachmentModel attachment,
    List<AttachmentModel> galleryImages,
  ) {
    final direct = galleryImages.indexOf(attachment);
    if (direct >= 0) return direct;
    final guid = attachment.guid;
    if (guid.isNotEmpty) {
      final byGuid = galleryImages.indexWhere((a) => a.guid == guid);
      if (byGuid >= 0) return byGuid;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final message = widget.message;
    final api = widget.api;
    final reactions = widget.reactions;
    final stickers = widget.stickers;
    // Only reactions that resolve to a glyph take space: a chip with nothing to
    // draw must not push the bubble down or force its tail.
    final reactionEmojis = activeReactionEmojis(reactions);
    final reply = widget.reply;
    final effectHint = widget.effectHint;
    final scheme = Theme.of(context).colorScheme;
    final liquidGlass = _isLiquidGlassTheme(context);
    final fromMe = message.isFromMe;
    final showGroupSender = !fromMe && widget.senderName != null;
    final hasMedia =
        !message.isRetracted &&
        message.dateRetracted == null &&
        message.hasAttachments &&
        api != null;
    // C24: emoji-only messages render larger and without the colored bubble
    // (BlueBubbles-style). Mixed text + emoji stays a normal text bubble.
    final body = widget.body;
    final bigEmoji = body != null && !hasMedia && isBigEmoji(body);
    // C27: a media-only message (renderable images/stickers, no text or reply)
    // renders as a clean media bubble — no colored chat bubble wrapping it,
    // matching BlueBubbles. Mixed media + text keeps the normal bubble.
    final attachmentOnly =
        hasMedia && widget.body == null && message.attachments.isNotEmpty;
    final cleanMediaOnly =
        attachmentOnly &&
        message.attachments.every((a) => a.canRenderInlineImage);
    final stickerOnly =
        hasMedia &&
        widget.body == null &&
        message.attachments.isNotEmpty &&
        message.attachments.every((a) => a.isStickerLike);
    final interactiveOnly =
        (message.isInteractiveApp || message.isEmbeddedMedia) &&
        widget.body == null &&
        !hasMedia;
    // C37: handwriting / Digital Touch ship their rendered media as the
    // attachment — show it with no chat bubble behind it (like a sticker).
    final embeddedMedia =
        message.isEmbeddedMedia && hasMedia && widget.body == null;
    final stripBubble =
        bigEmoji ||
        attachmentOnly ||
        cleanMediaOnly ||
        stickerOnly ||
        interactiveOnly ||
        embeddedMedia;
    final miuix = maybeIsMiuixTheme(context, listen: true);
    final miuixColors = miuix ? MiuixTheme.of(context).colors : null;
    final bubbleColor = stripBubble
        ? Colors.transparent
        : miuix
        ? (fromMe ? miuixColors!.primary : miuixColors!.surfaceContainer)
        : liquidGlass
        ? (fromMe ? scheme.primary : _glassIncomingBubble(context))
        : (fromMe ? _accent1_600(scheme) : _accent2_600(scheme));
    final textColor = miuix
        ? (fromMe ? miuixColors!.onPrimary : miuixColors!.onSurfaceContainer)
        : liquidGlass
        ? (fromMe
              ? scheme.onPrimary
              : Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFFF5F5F7)
              : const Color(0xFF111827))
        : (fromMe ? scheme.onPrimary : scheme.onSecondary);

    final messageImages = message.attachments
        .where((a) => a.canRenderInlineImage)
        .toList(growable: false);
    final galleryImages = widget.threadImages.isEmpty
        ? messageImages
        : widget.threadImages;
    // Local copies so Dart can flow-promote the nullable presentation fields.
    final sender = widget.senderName;
    final senderText = sender ?? '';
    final bodyText = widget.body;
    final effect = effectHint;
    final bodyUrls = bodyText == null ? const <String>[] : urlsInText(bodyText);
    final previewUrl = bodyUrls.length == 1 ? bodyUrls.first : null;
    final hasLinkAttachment = message.attachments.any((a) => a.isLinkPreview);
    final tightTop = widget.compactWithPrevious && !widget.showSenderName;
    final tightBottom = widget.compactWithNext && !widget.showStatus;
    final bubbleTopPadding = tightTop ? 0.5 : 2.0;
    final bubbleBottomPadding = tightBottom ? 0.5 : 2.0;
    final groupOutgoingWithoutFooter =
        widget.isGroup && fromMe && !widget.showStatus && effectHint == null;
    final rowTopPadding = tightTop ? 0.5 : 3.0;
    final rowBottomPadding = groupOutgoingWithoutFooter
        ? (tightBottom ? 0.5 : 1.0)
        : (tightBottom ? 0.5 : 3.0);

    final crossAxis = fromMe
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;

    final albumImages = hasMedia
        ? message.attachments
              .where(
                (a) =>
                    a.canRenderInlineImage && !a.isStickerLike && !a.isVideo,
              )
              .toList(growable: false)
        : const <AttachmentModel>[];
    final useAlbumGrid = albumImages.length >= 2;
    final mediaWidgets = <Widget>[
      if (hasMedia && useAlbumGrid)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: MediaAlbumGrid(
            api: api,
            images: albumImages,
            galleryImages: galleryImages,
            galleryIndexFor: (a) => _imageGalleryIndex(a, galleryImages),
            onLongPress: (position, attachment) =>
                widget.onActions(position, attachment),
          ),
        ),
      if (hasMedia)
        for (final a in message.attachments)
          if (!useAlbumGrid ||
              !a.canRenderInlineImage ||
              a.isStickerLike ||
              a.isVideo)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: AttachmentView(
                api: api,
                attachment: a,
                imageSiblings: galleryImages,
                imageIndex: a.canRenderInlineImage
                    ? _imageGalleryIndex(a, galleryImages)
                    : 0,
                onLongPress: (position, attachment) =>
                    widget.onActions(position, attachment),
              ),
            ),
    ];
    final textWidgets = <Widget>[
      if (interactiveOnly) _InteractiveAppCard(message: message),
      if (bodyText != null)
        // Big-emoji messages (≤3 emoji) render bubble-less and were too vertically
        // cramped — give them a little breathing room top and bottom (C54).
        Padding(
          padding: bigEmoji
              ? const EdgeInsets.symmetric(vertical: 6)
              : EdgeInsets.zero,
          child: _LinkedMessageText(
            text: bodyText,
            style: bigEmoji
                ? TextStyle(fontSize: bigEmojiFontSize(bodyText), height: 1.1)
                : TextStyle(
                    color: textColor,
                    fontSize: isLinuxDesktop ? 14.5 : 15.5,
                    height: isLinuxDesktop ? 1.42 : 1.38,
                  ),
            linkColor: textColor,
          ),
        ),
    ];

    // The "Sent with …" affordance sits *below* the bubble (like iMessage), not
    // inside it — the painted bubble must not frame it. Tapping it replays the
    // effect.
    final Widget? effectLabel = effect == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(top: 2, left: 4, right: 4),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPlayEffect,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.auto_awesome,
                    size: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    effect,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
          );

    // Wraps [child] in the painted iMessage bubble (or nothing, when stripped).
    Widget paint(Widget child, {required bool mediaTopPad}) {
      if (stripBubble) return child;
      return CustomPaint(
        painter: _IosBubblePainter(
          color: bubbleColor,
          fromMe: fromMe,
          showTail:
              widget.showBubbleTail ||
              reactionEmojis.isNotEmpty ||
              stickers.isNotEmpty,
          liquidGlass: liquidGlass,
          dark: Theme.of(context).brightness == Brightness.dark,
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, mediaTopPad ? 6 : 8, 16, 8),
          child: child,
        ),
      );
    }

    // C50: a photo/video sent *with* a caption renders as two visual siblings —
    // the media as a bubble-less block, the text in its own chat bubble — instead
    // of being merged into one combined bubble (matches how iMessage stacks them).
    final mixedMediaText = hasMedia && bodyText != null && !stripBubble;
    final Widget bubbleInner;
    if (mixedMediaText) {
      bubbleInner = Column(
        crossAxisAlignment: crossAxis,
        mainAxisSize: MainAxisSize.min,
        children: [
          ...mediaWidgets,
          paint(
            Column(
              crossAxisAlignment: crossAxis,
              mainAxisSize: MainAxisSize.min,
              children: textWidgets,
            ),
            mediaTopPad: false,
          ),
        ],
      );
    } else {
      bubbleInner = paint(
        Column(
          crossAxisAlignment: crossAxis,
          mainAxisSize: MainAxisSize.min,
          children: [...mediaWidgets, ...textWidgets],
        ),
        mediaTopPad: hasMedia && bodyText == null,
      );
    }

    final bubble = Padding(
      padding: EdgeInsets.only(
        top: bubbleTopPadding,
        bottom: bubbleBottomPadding,
      ),
      child: bubbleInner,
    );

    final bubbleWithOverlays = reactionEmojis.isEmpty && stickers.isEmpty
        ? bubble
        : Semantics(
            container: true,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // The chip rides the bubble's top corner (overlapping it by a
                // few px) and must stay inside this row, clear of the bubble
                // above.
                Padding(
                  padding: EdgeInsets.only(top: stickers.isEmpty ? 20 : 22),
                  child: bubble,
                ),
                if (stickers.isNotEmpty && api != null)
                  Positioned(
                    top: -4,
                    right: fromMe ? 4 : null,
                    left: fromMe ? null : 4,
                    child: _AssociatedStickerStrip(
                      api: api,
                      stickers: stickers,
                    ),
                  ),
                if (reactionEmojis.isNotEmpty)
                  Positioned(
                    top: stickers.isEmpty ? 6 : 8,
                    right: fromMe ? null : 4,
                    left: fromMe ? 4 : null,
                    child: _ReactionChips(emojis: reactionEmojis),
                  ),
              ],
            ),
          );

    // Invisible Ink covers the message with shimmering "dust" until tapped;
    // the others are one-shot bubble animations replayed from the label.
    final Widget effectedBubble =
        widget.sendEffect == MessageSendEffect.invisibleInk
        ? _InvisibleInkBubble(
            trigger: widget.effectTrigger,
            coverColor: stripBubble ? const Color(0xFF8E8E93) : bubbleColor,
            radius: stripBubble ? 12 : 18,
            child: bubbleWithOverlays,
          )
        : _EffectBubble(
            effect: widget.sendEffect,
            trigger: widget.effectTrigger,
            child: bubbleWithOverlays,
          );

    // C63: while an attachment send is uploading, overlay a progress ring on
    // the bubble; when it failed, dim the media and show a tappable "not
    // delivered" badge right on it (plus the footer's retry line).
    final uploadProgress = widget.uploadProgress;
    final sendingUpload =
        uploadProgress != null &&
        message.hasAttachments &&
        message.localState == LocalSendState.sending;
    final failedAttachmentSend =
        message.hasAttachments &&
        message.tempId != null &&
        message.localState == LocalSendState.failed;
    final statusBubble = MessageTransferFrame(
      dimmed: failedAttachmentSend,
      overlay: sendingUpload
          ? IgnorePointer(child: _UploadProgressBadge(progress: uploadProgress))
          : failedAttachmentSend
          ? _SendFailedBadge(onRetry: widget.onRetry)
          : null,
      child: effectedBubble,
    );

    final messageColumnBody = Column(
      crossAxisAlignment: fromMe
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showGroupSender && widget.showSenderName && senderText.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 2, top: 2),
            child: Text(
              senderText,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        if (previewUrl != null && !hasLinkAttachment) ...[
          UrlPreviewCard(url: previewUrl),
          const SizedBox(height: 4),
        ],
        if (reply != null)
          _ReplyPreviewBlock(
            reply: reply,
            fromMe: fromMe,
            onTap: () => widget.onReplyTap(reply.targetGuid),
          ),
        statusBubble,
        ?effectLabel,
        // C72: the footer (Sending…/Delivered/Read, timestamps) appears on the
        // newest outgoing row and leaves the previous one — ease both the
        // content swap (side-aligned fade) and the row-height change (so the
        // bubbles above glide instead of jumping when a footer vanishes).
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: fromMe ? Alignment.topRight : Alignment.topLeft,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 160),
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            layoutBuilder: (current, previous) => Stack(
              clipBehavior: Clip.none,
              alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
              children: [...previous, ?current],
            ),
            child: KeyedSubtree(
              key: ValueKey(
                'footer:${widget.showStatus}:'
                '${deliveryStateFor(message).name}:${message.isEdited}',
              ),
              child: _Footer(
                message: message,
                showStatus: widget.showStatus,
                onRetry: widget.onRetry,
              ),
            ),
          ),
        ),
      ],
    );
    // C64: every bubble opens the unified menu on long-press — media bubbles
    // included (their tiles pass the pressed attachment through onActions).
    final messageColumn = LinuxContextActions(
      onOpen: (position) => widget.onActions(position),
      child: Tooltip(
        message: isLinuxDesktop && message.dateCreated != null
            ? _threadTimestampLabel(
                context,
                DateTime.fromMillisecondsSinceEpoch(message.dateCreated!),
              )
            : '',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPressStart: (details) =>
              widget.onActions(details.globalPosition),
          child: messageColumnBody,
        ),
      ),
    );

    final row = showGroupSender
        ? Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _GroupSenderAvatarSlot(
                title: senderText.isNotEmpty
                    ? senderText
                    : (message.handleId ??
                          MicaLocalizations.of(context).t('common.unknown')),
                handle: message.handleId,
                showAvatar: widget.showSenderAvatar,
              ),
              const SizedBox(width: 8),
              Flexible(child: messageColumn),
            ],
          )
        : messageColumn;

    // C77: screen readers previously heard only the raw body text — no sender,
    // no time, no delivery state, and media rows announced nothing at all.
    final semanticLabel = _bubbleSemanticLabel(
      context,
      message: message,
      body: bodyText,
      senderName: showGroupSender ? senderText : null,
      fromMe: fromMe,
      attachmentCount: message.attachments.length,
    );

    final bubbleContent = LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final ratio = showGroupSender ? 0.82 : 0.76;
        final cap = showGroupSender ? 600.0 : 560.0;
        final bubbleMaxWidth = math.min(available * ratio, cap);
        return Align(
          alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: bubbleMaxWidth),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              padding: EdgeInsets.fromLTRB(
                3,
                rowTopPadding,
                3,
                rowBottomPadding,
              ),
              decoration: BoxDecoration(
                color: widget.highlighted
                    ? scheme.tertiary.withValues(alpha: 0.24)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(24),
              ),
              child: row,
            ),
          ),
        );
      },
    );

    final timestamp = message.dateCreated == null
        ? null
        : _timeOnlyTimestampLabel(
            context,
            DateTime.fromMillisecondsSinceEpoch(message.dateCreated!),
          );

    return Semantics(
      container: true,
      label: semanticLabel,
      child: SizedBox(
        width: double.infinity,
        child: Stack(
          alignment: Alignment.centerRight,
          children: [
            if (timestamp != null)
              Positioned.fill(
                child: IgnorePointer(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Opacity(
                      opacity: widget.timestampRevealProgress,
                      child: Transform.translate(
                        offset: Offset(
                          18 * (1 - widget.timestampRevealProgress),
                          0,
                        ),
                        child: _RevealTimestampLabel(label: timestamp),
                      ),
                    ),
                  ),
                ),
              ),
            Transform.translate(
              offset: Offset(
                fromMe ? -56 * widget.timestampRevealProgress : 0,
                0,
              ),
              child: bubbleContent,
            ),
          ],
        ),
      ),
    );
  }
}

/// C77: one spoken sentence per bubble — who sent it, what it says (or what it
/// carries), when, and its delivery state.
String _bubbleSemanticLabel(
  BuildContext context, {
  required MessageModel message,
  required String? body,
  required String? senderName,
  required bool fromMe,
  required int attachmentCount,
}) {
  final strings = MicaLocalizations.of(context);
  final parts = <String>[
    fromMe
        ? strings.t('chat.a11ySentByYou')
        : (senderName != null && senderName.isNotEmpty
              ? senderName
              : strings.t('chat.a11yReceived')),
  ];
  if (body != null && body.trim().isNotEmpty) {
    parts.add(body.trim());
  } else if (attachmentCount > 0) {
    parts.add(
      attachmentCount == 1
          ? strings.t('chat.a11yAttachment')
          : strings
                .t('chat.a11yAttachments')
                .replaceAll('{n}', '$attachmentCount'),
    );
  }
  final ts = message.dateCreated;
  if (ts != null) {
    parts.add(
      _threadTimestampLabel(context, DateTime.fromMillisecondsSinceEpoch(ts)),
    );
  }
  if (fromMe) {
    final state = deliveryStateFor(message);
    final key = switch (state) {
      MessageDeliveryState.sending => 'chat.sending',
      MessageDeliveryState.awaitingConfirmation => 'chat.awaitingConfirmation',
      MessageDeliveryState.sent => 'chat.sent',
      MessageDeliveryState.delivered => 'chat.delivered',
      MessageDeliveryState.read => 'chat.read',
      MessageDeliveryState.failed => 'chat.notDelivered',
      _ => null,
    };
    if (key != null) parts.add(strings.t(key));
  }
  return parts.join(', ');
}

class _IosBubblePainter extends CustomPainter {
  final Color color;
  final bool fromMe;
  final bool showTail;
  final bool liquidGlass;
  final bool dark;

  const _IosBubblePainter({
    required this.color,
    required this.fromMe,
    required this.showTail,
    this.liquidGlass = false,
    this.dark = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bodyRect = Offset.zero & size;
    final radius = Radius.circular(math.min(18, size.height / 2));
    final RRect body;
    if (!showTail) {
      body = RRect.fromRectAndRadius(bodyRect, radius);
    } else {
      final softBottom = Radius.circular(math.min(18, size.height / 2));
      final pointedBottom = Radius.circular(math.min(8, size.height / 4));
      body = RRect.fromRectAndCorners(
        bodyRect,
        topLeft: radius,
        topRight: radius,
        bottomLeft: fromMe ? softBottom : pointedBottom,
        bottomRight: fromMe ? pointedBottom : softBottom,
      );
    }

    if (!liquidGlass) {
      canvas.drawRRect(body, Paint()..color = color);
      return;
    }

    final fillGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: fromMe
          ? [color.withValues(alpha: 0.86), color.withValues(alpha: 0.94)]
          : dark
          ? [
              const Color(0xFF2C2C2E).withValues(alpha: 0.74),
              const Color(0xFF1C1C1E).withValues(alpha: 0.86),
            ]
          : [
              Colors.white.withValues(alpha: 0.90),
              const Color(0xFFF2F5FA).withValues(alpha: 0.78),
            ],
    );
    canvas.drawRRect(
      body,
      Paint()..shader = fillGradient.createShader(bodyRect),
    );

    final strokeGradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.white.withValues(
          alpha: fromMe ? (dark ? 0.34 : 0.44) : (dark ? 0.24 : 0.88),
        ),
        Colors.white.withValues(
          alpha: fromMe ? 0.08 : (dark ? 0.05 : 0.24),
        ),
      ],
    );
    canvas.drawRRect(
      body.deflate(0.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = strokeGradient.createShader(bodyRect),
    );
  }

  @override
  bool shouldRepaint(covariant _IosBubblePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.fromMe != fromMe ||
      oldDelegate.showTail != showTail ||
      oldDelegate.liquidGlass != liquidGlass ||
      oldDelegate.dark != dark;
}

/// C63: centered progress ring + percentage over an uploading attachment.
class _UploadProgressBadge extends StatelessWidget {
  final ValueListenable<double> progress;
  const _UploadProgressBadge({required this.progress});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: ValueListenableBuilder<double>(
          valueListenable: progress,
          builder: (context, value, _) {
            final clamped = value.clamp(0.0, 1.0);
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    // An indeterminate ring right at 0 (connecting) and once
                    // the body is fully written (waiting on the server reply).
                    value: clamped <= 0.01 || clamped >= 0.99 ? null : clamped,
                    strokeWidth: 2.4,
                    color: Colors.white,
                    backgroundColor: Colors.white24,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${(clamped * 100).round()}%',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// C63: "not delivered" badge over a failed attachment send; tap retries.
class _SendFailedBadge extends StatelessWidget {
  final VoidCallback onRetry;
  const _SendFailedBadge({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onRetry,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.errorContainer,
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [
            BoxShadow(
              color: Colors.black26,
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 16, color: scheme.error),
              const SizedBox(width: 6),
              Text(
                MicaLocalizations.of(context).t('chat.notDelivered'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onErrorContainer,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupSenderAvatarSlot extends StatelessWidget {
  final String title;
  final String? handle;
  final bool showAvatar;

  const _GroupSenderAvatarSlot({
    required this.title,
    required this.handle,
    required this.showAvatar,
  });

  @override
  Widget build(BuildContext context) {
    const size = 40.0;
    if (!showAvatar) {
      return const SizedBox(width: size, height: size);
    }
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: HandleAvatar(
          title: title,
          handle: handle,
          isGroup: false,
          radius: 18,
        ),
      ),
    );
  }
}

/// Compact reaction chips overlaid on the target bubble (merged tapbacks).
class _ReactionChips extends StatelessWidget {
  final List<String> emojis;
  const _ReactionChips({required this.emojis});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The chip floats over the bubble corner. On stripped/transparent bubbles
    // (emoji, files, media) it sits directly on the chat background, so give it a
    // shadow + solid surface + border so it stays visible on any background (C54)
    // — previously it blended into light backgrounds and looked absent.
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.22),
            blurRadius: 4,
            offset: const Offset(0, 1),
          ),
        ],
      ),
      child: Text(emojis.join(' '), style: const TextStyle(fontSize: 12)),
    );
  }
}

class _InteractiveAppCard extends StatelessWidget {
  final MessageModel message;
  const _InteractiveAppCard({required this.message});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isPoll = message.isApplePoll;
    final isDigitalTouch = message.isDigitalTouch;
    final isHandwritten = message.isHandwritten;
    final title = isPoll
        ? MicaLocalizations.of(context).t('chat.pollTitle')
        : isDigitalTouch
        ? MicaLocalizations.of(context).t('chat.digitalTouchMessage')
        : isHandwritten
        ? MicaLocalizations.of(context).t('chat.handwrittenMessage')
        : MicaLocalizations.of(context).t('chat.unsupportedApp');
    final subtitle = isPoll
        ? MicaLocalizations.of(context).t('chat.pollUnavailable')
        : isDigitalTouch
        ? MicaLocalizations.of(context).t('chat.digitalTouchMedia')
        : isHandwritten
        ? MicaLocalizations.of(context).t('chat.handwrittenMedia')
        : message.payloadDataPresent
        ? MicaLocalizations.of(context).t('chat.interactiveMessage')
        : MicaLocalizations.of(context).t('chat.unsupportedInteractive');
    final icon = isPoll
        ? Icons.how_to_vote_outlined
        : isDigitalTouch
        ? Icons.gesture_outlined
        : isHandwritten
        ? Icons.draw_outlined
        : Icons.apps_outlined;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(icon, color: scheme.primary, size: 24),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// BlueBubbles-style associated stickers: sticker messages (associated type
/// 1000) are rendered as a compact, transparent strip over the target bubble.
class _AssociatedStickerStrip extends StatelessWidget {
  final ApiClient api;
  final List<MessageModel> stickers;
  const _AssociatedStickerStrip({required this.api, required this.stickers});

  @override
  Widget build(BuildContext context) {
    final attachments = [
      for (final message in stickers)
        if (!message.isRetracted && message.dateRetracted == null)
          for (final attachment in message.attachments)
            if (attachment.isStickerLike) attachment,
    ];
    if (attachments.isEmpty) return const SizedBox.shrink();
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.6,
        maxHeight: 90,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final attachment in attachments)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: AttachmentView(api: api, attachment: attachment),
              ),
          ],
        ),
      ),
    );
  }
}

/// Quoted reply preview shown above the message body.
class _ReplyPreviewBlock extends StatelessWidget {
  final ReplyPreview reply;
  final bool fromMe;
  final VoidCallback onTap;

  const _ReplyPreviewBlock({
    required this.reply,
    required this.fromMe,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label = reply.targetLoaded
        ? (reply.text ?? MicaLocalizations.of(context).t('common.attachment'))
        : MicaLocalizations.of(context).t('chat.replyingTo');
    final bubbleColor = scheme.surface.withValues(alpha: 0.72);
    final textColor = scheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Opacity(
        opacity: 0.88,
        child: Transform.scale(
          scale: 0.92,
          alignment: fromMe ? Alignment.centerRight : Alignment.centerLeft,
          child: Material(
            color: bubbleColor,
            borderRadius: BorderRadius.circular(18),
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.reply, size: 14, color: textColor),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (reply.targetLoaded && reply.sender.isNotEmpty)
                            Text(
                              reply.sender,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelSmall
                                  ?.copyWith(
                                    color: textColor,
                                    fontWeight: FontWeight.w700,
                                  ),
                            ),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(
                              context,
                            ).textTheme.bodySmall?.copyWith(color: textColor),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A subtle, centered row for service/system/unknown items — never a broken
/// bubble. Tap opens the Message Debug inspector (Part A) so we can see why an
/// item is unsupported, without dumping raw payloads into the conversation.
class _SystemRow extends StatelessWidget {
  final MessageModel message;

  /// Precomputed (ThreadPresentationBuilder): the row label, merge count, and
  /// whether this is an unsupported/unknown row.
  final String baseLabel;
  final int mergedCount;
  final bool isUnknown;
  final VoidCallback? onDebug;
  const _SystemRow({
    required this.message,
    required this.baseLabel,
    this.mergedCount = 1,
    required this.isUnknown,
    this.onDebug,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // When consecutive system rows were merged, show a compact count.
    final label = mergedCount > 1
        ? '$baseLabel · +${mergedCount - 1} more'
        : baseLabel;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 24),
      child: Center(
        child: InkWell(
          onTap: onDebug,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isUnknown)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(
                      Icons.help_outline,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                Flexible(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontStyle: isUnknown
                          ? FontStyle.italic
                          : FontStyle.normal,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Footer extends StatelessWidget {
  final MessageModel message;

  /// Whether to render a delivery-status word (latest outgoing only, Part I).
  final bool showStatus;

  final VoidCallback onRetry;
  const _Footer({
    required this.message,
    required this.showStatus,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final footerStyle = _footerTextStyle(context);
    final state = deliveryStateFor(message);

    final strings = MicaLocalizations.of(context);
    // Failed is always actionable, regardless of position.
    if (state == MessageDeliveryState.failed) {
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: GestureDetector(
          onTap: onRetry,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 13, color: scheme.error),
              const SizedBox(width: 4),
              Text(
                strings.t('chat.failedTapRetry'),
                style: footerStyle.copyWith(color: scheme.error),
              ),
            ],
          ),
        ),
      );
    }

    // Incoming messages never render a footer. Their timestamps remain
    // available through the centered separators and horizontal reveal.
    if (!message.isFromMe) return const SizedBox.shrink();

    final parts = <String>[];
    final ts = message.dateCreated;
    // Read is anchored to when this message was sent, not dateRead. Other
    // states intentionally carry no timestamp; message times remain available
    // through separators and the horizontal reveal gesture.
    if (state == MessageDeliveryState.read && showStatus) {
      parts.add(strings.t('chat.read'));
      if (ts != null) {
        final sentAt = DateTime.fromMillisecondsSinceEpoch(ts);
        parts.add(_timeOnlyTimestampLabel(context, sentAt));
      }
    }
    if (editedMarker(message) != null) parts.add(strings.t('chat.edited'));
    // A local send that still needs confirmation stays visible in every mode.
    if (showStatus || state == MessageDeliveryState.awaitingConfirmation) {
      switch (state) {
        case MessageDeliveryState.sending:
          parts.add(strings.t('chat.sending'));
          break;
        case MessageDeliveryState.awaitingConfirmation:
          parts.add(strings.t('chat.awaitingConfirmation'));
          break;
        case MessageDeliveryState.sent:
          parts.add(strings.t('chat.sent'));
          break;
        case MessageDeliveryState.read:
          break;
        case MessageDeliveryState.delivered:
          parts.add(strings.t('chat.delivered'));
          break;
        case MessageDeliveryState.incoming:
        case MessageDeliveryState.failed:
        case MessageDeliveryState.unknown:
          break;
      }
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    final label = parts.join(' · ');
    return Padding(
      padding: const EdgeInsets.only(top: 2, left: 10, right: 10),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        reverseDuration: const Duration(milliseconds: 120),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) =>
            FadeTransition(opacity: animation, child: child),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.centerRight,
          children: [...previousChildren, ?currentChild],
        ),
        child: Text(label, key: ValueKey(label), style: footerStyle),
      ),
    );
  }
}

TextStyle _footerTextStyle(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  final base =
      Theme.of(context).textTheme.labelSmall ?? const TextStyle(fontSize: 11);
  return base.copyWith(
    color: scheme.onSurfaceVariant,
    fontWeight: FontWeight.w600,
    height: 1.15,
    letterSpacing: 0,
  );
}

class _RevealTimestampLabel extends StatelessWidget {
  final String label;

  const _RevealTimestampLabel({required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 2),
      child: Text(
        label,
        maxLines: 1,
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: scheme.onSurface.withValues(alpha: 0.76),
          fontWeight: FontWeight.w800,
          shadows: [
            Shadow(
              color: scheme.surface.withValues(alpha: 0.64),
              blurRadius: 6,
            ),
          ],
        ),
      ),
    );
  }
}

String _threadTimestampLabel(BuildContext context, DateTime dt) {
  final localeTag =
      Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';
  final use24HourFormat = MediaQuery.alwaysUse24HourFormatOf(context);
  return threadTimestampLabel(
    dt,
    now: DateTime.now(),
    use24h: use24HourFormat,
    locale: localeTag,
  );
}

String _timeOnlyTimestampLabel(BuildContext context, DateTime dt) {
  final localeTag =
      Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en';
  final use24HourFormat = MediaQuery.alwaysUse24HourFormatOf(context);
  return timeOnlyTimestampLabel(dt, use24h: use24HourFormat, locale: localeTag);
}

class _LinkedMessageText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final Color linkColor;

  const _LinkedMessageText({
    required this.text,
    required this.style,
    required this.linkColor,
  });

  @override
  State<_LinkedMessageText> createState() => _LinkedMessageTextState();
}

class _LinkedMessageTextState extends State<_LinkedMessageText> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan>? _spans;
  static final RegExp _shibuyaEmoji = RegExp(r'\uE50A');

  @override
  void initState() {
    super.initState();
    _spans = _buildSpans();
  }

  @override
  void didUpdateWidget(covariant _LinkedMessageText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.style != widget.style ||
        oldWidget.linkColor != widget.linkColor) {
      _disposeRecognizers();
      _spans = _buildSpans();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final inheritedFallback = DefaultTextStyle.of(
      context,
    ).style.fontFamilyFallback;
    final textStyle = withCompatSymbolFallback(
      widget.style,
      inheritedFallback: inheritedFallback,
    );
    final hasLinks = urlPreviewRegex.hasMatch(widget.text);
    final hasShibuya = _shibuyaEmoji.hasMatch(widget.text);
    Widget content(BuildContext textContext) {
      if (!hasLinks && !hasShibuya) {
        return Text(widget.text, style: textStyle);
      }
      var richStyle = DefaultTextStyle.of(textContext).style.merge(textStyle);
      if (MediaQuery.boldTextOf(textContext)) {
        richStyle = richStyle.copyWith(fontWeight: FontWeight.bold);
      }
      return RichText(
        textScaler: MediaQuery.textScalerOf(textContext),
        text: TextSpan(style: richStyle, children: _spans ?? const []),
        selectionRegistrar: isLinuxDesktop
            ? SelectionContainer.maybeOf(textContext)
            : null,
        selectionColor: isLinuxDesktop
            ? Theme.of(textContext).colorScheme.primary.withValues(alpha: 0.25)
            : null,
      );
    }

    return content(context);
  }

  List<InlineSpan> _buildSpans() {
    final spans = <InlineSpan>[];
    final tokens =
        [
          for (final match in urlPreviewRegex.allMatches(widget.text))
            _MessageTextToken(
              match.start,
              match.end,
              _MessageTextTokenKind.link,
            ),
          for (final match in _shibuyaEmoji.allMatches(widget.text))
            _MessageTextToken(
              match.start,
              match.end,
              _MessageTextTokenKind.shibuya,
            ),
        ]..sort((a, b) {
          final byStart = a.start.compareTo(b.start);
          if (byStart != 0) return byStart;
          return b.end.compareTo(a.end);
        });
    var cursor = 0;
    for (final token in tokens) {
      if (token.start < cursor) continue;
      if (token.start > cursor) {
        spans.add(TextSpan(text: widget.text.substring(cursor, token.start)));
      }
      final raw = widget.text.substring(token.start, token.end);
      if (token.kind == _MessageTextTokenKind.shibuya) {
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: _ShibuyaEmoji(style: widget.style),
          ),
        );
        cursor = token.end;
        continue;
      }
      final url = normalizePreviewUrl(raw);
      final recognizer = TapGestureRecognizer()
        ..onTap = () async {
          final uri = Uri.tryParse(url);
          if (uri != null) {
            await launchUrl(uri, mode: LaunchMode.externalApplication);
          }
        };
      _recognizers.add(recognizer);
      spans.add(
        TextSpan(
          text: raw,
          style: widget.style?.copyWith(
            color: widget.linkColor,
            decoration: TextDecoration.underline,
          ),
          recognizer: recognizer,
        ),
      );
      cursor = token.end;
    }
    if (cursor < widget.text.length) {
      spans.add(TextSpan(text: widget.text.substring(cursor)));
    }
    return spans;
  }

  void _disposeRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }
}

@visibleForTesting
TextStyle withCompatSymbolFallback(
  TextStyle? style, {
  List<String>? inheritedFallback,
  String? extraEmojiFont,
}) {
  const compatFamily = 'MicaGoCompatSymbols';
  final updatedEmoji =
      extraEmojiFont ?? AndroidUpdatedEmojiFont.loadedFamily.value;
  final fallback = <String>[
    ...?style?.fontFamilyFallback,
    ...?inheritedFallback,
  ];
  if (isLinuxDesktop) {
    return (style ?? const TextStyle()).copyWith(
      fontFamily: style?.fontFamily ?? 'sans-serif',
      fontFamilyFallback: <String>{
        'Noto Color Emoji',
        compatFamily,
        ...fallback,
      }.toList(growable: false),
    );
  }
  return (style ?? const TextStyle()).copyWith(
    fontFamilyFallback: <String>{
      compatFamily,
      if (updatedEmoji != null && updatedEmoji.isNotEmpty) updatedEmoji,
      ...fallback,
    }.toList(growable: false),
  );
}

enum _MessageTextTokenKind { link, shibuya }

class _MessageTextToken {
  final int start;
  final int end;
  final _MessageTextTokenKind kind;

  const _MessageTextToken(this.start, this.end, this.kind);
}

class _ShibuyaEmoji extends StatelessWidget {
  final TextStyle? style;

  const _ShibuyaEmoji({required this.style});

  @override
  Widget build(BuildContext context) {
    final size =
        ((style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 16)
                    .clamp(12.0, 96.0)
                as num)
            .toDouble();
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: size * 0.04),
      child: Image.asset(
        'lib/Assets/MicaGoC.icon/Assets/shibuya_e50a.png',
        width: size * 1.12,
        height: size * 1.12,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

/// C21u composer: a **floating capsule** bar (not a full-width bottom bar) with
/// C37: replaces the composer while a voice message is being recorded — a red
/// pulse, an elapsed timer, and Cancel / Send.
class _VoiceRecordingBar extends StatefulWidget {
  final ValueNotifier<Duration> elapsed;
  final ValueNotifier<List<double>> levels;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onStop;
  const _VoiceRecordingBar({
    required this.elapsed,
    required this.levels,
    required this.busy,
    required this.onCancel,
    required this.onStop,
  });

  @override
  State<_VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<_VoiceRecordingBar> {
  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_isLiquidGlassTheme(context)) {
      final bar = Container(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            MicaGlassCircleButton(
              tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
              onPressed: widget.busy ? null : widget.onCancel,
              iconColor: scheme.onSurface,
              icon: const Icon(Icons.delete_outline),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MicaGlassSurface(
                borderRadius: 28,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      _RecordingDot(color: scheme.error),
                      const SizedBox(width: 8),
                      Expanded(
                        child: ValueListenableBuilder<List<double>>(
                          valueListenable: widget.levels,
                          builder: (context, levels, _) => _VoiceWaveform(
                            levels: levels,
                            color: scheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      ValueListenableBuilder<Duration>(
                        valueListenable: widget.elapsed,
                        builder: (context, d, _) => Text(
                          _fmt(d),
                          style: TextStyle(
                            color: scheme.onSurface,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            widget.busy
                ? const SizedBox(
                    width: 52,
                    height: 52,
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : MicaGlassCircleButton(
                    tooltip: MicaLocalizations.of(context).t('chat.stop'),
                    onPressed: widget.onStop,
                    color: scheme.primary,
                    iconColor: scheme.onPrimary,
                    icon: const Icon(Icons.stop),
                  ),
          ],
        ),
      );
      return SafeArea(top: false, child: RepaintBoundary(child: bar));
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final outerColor = dark ? _accent2_800(scheme) : _accent1_500(scheme);
    final inputColor = _accent1_10(scheme);
    final inputIconColor = _accent1_800(scheme);
    final bar = Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              decoration: BoxDecoration(
                color: outerColor,
                borderRadius: BorderRadius.circular(32),
                boxShadow: [
                  BoxShadow(
                    color: outerColor.withValues(alpha: 0.22),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).cancelButtonLabel,
                    onPressed: widget.busy ? null : widget.onCancel,
                    color: scheme.onPrimary,
                    icon: const Icon(Icons.delete_outline),
                  ),
                  Expanded(
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: inputColor,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Row(
                        children: [
                          _RecordingDot(color: scheme.error),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ValueListenableBuilder<List<double>>(
                              valueListenable: widget.levels,
                              builder: (context, levels, _) => _VoiceWaveform(
                                levels: levels,
                                color: inputIconColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          ValueListenableBuilder<Duration>(
                            valueListenable: widget.elapsed,
                            builder: (context, d, _) => Text(
                              _fmt(d),
                              style: TextStyle(
                                color: inputIconColor,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          widget.busy
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton.filled(
                  tooltip: MicaLocalizations.of(context).t('chat.stop'),
                  style: IconButton.styleFrom(
                    backgroundColor: _accent3_500(scheme),
                    foregroundColor: scheme.onTertiary,
                    fixedSize: const Size(52, 52),
                  ),
                  onPressed: widget.onStop,
                  icon: const Icon(Icons.stop),
                ),
        ],
      ),
    );
    return SafeArea(top: false, child: RepaintBoundary(child: bar));
  }
}

class _VoiceReviewBar extends StatelessWidget {
  final Duration duration;
  final List<double> levels;
  final bool busy;
  final VoidCallback onCancel;
  final VoidCallback onSend;
  const _VoiceReviewBar({
    required this.duration,
    required this.levels,
    required this.busy,
    required this.onCancel,
    required this.onSend,
  });

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (_isLiquidGlassTheme(context)) {
      final bar = Container(
        margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            MicaGlassCircleButton(
              tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
              onPressed: busy ? null : onCancel,
              iconColor: scheme.onSurface,
              icon: const Icon(Icons.delete_outline),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: MicaGlassSurface(
                borderRadius: 28,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: SizedBox(
                  height: 52,
                  child: Row(
                    children: [
                      Icon(Icons.graphic_eq, color: scheme.primary, size: 20),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _VoiceWaveform(
                          levels: levels,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _fmt(duration),
                        style: TextStyle(
                          color: scheme.onSurface,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            busy
                ? const SizedBox(
                    width: 52,
                    height: 52,
                    child: Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  )
                : MicaGlassCircleButton(
                    tooltip: MicaLocalizations.of(context).t('chat.send'),
                    onPressed: onSend,
                    prominent: true,
                    color: scheme.primary,
                    iconColor: scheme.onPrimary,
                    icon: const Icon(CupertinoIcons.arrow_up),
                  ),
          ],
        ),
      );
      return SafeArea(top: false, child: RepaintBoundary(child: bar));
    }
    final dark = Theme.of(context).brightness == Brightness.dark;
    final outerColor = dark ? _accent2_800(scheme) : _accent1_500(scheme);
    final inputColor = _accent1_10(scheme);
    final inputIconColor = _accent1_800(scheme);
    final bar = Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Row(
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              decoration: BoxDecoration(
                color: outerColor,
                borderRadius: BorderRadius.circular(32),
                boxShadow: [
                  BoxShadow(
                    color: outerColor.withValues(alpha: 0.22),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).cancelButtonLabel,
                    onPressed: busy ? null : onCancel,
                    color: scheme.onPrimary,
                    icon: const Icon(Icons.delete_outline),
                  ),
                  Expanded(
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: inputColor,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.graphic_eq,
                            color: inputIconColor,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _VoiceWaveform(
                              levels: levels,
                              color: inputIconColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            _fmt(duration),
                            style: TextStyle(
                              color: inputIconColor,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          busy
              ? const Padding(
                  padding: EdgeInsets.all(10),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              : IconButton.filled(
                  tooltip: MicaLocalizations.of(context).t('chat.send'),
                  style: IconButton.styleFrom(
                    backgroundColor: _accent3_500(scheme),
                    foregroundColor: scheme.onTertiary,
                    fixedSize: const Size(52, 52),
                  ),
                  onPressed: onSend,
                  icon: const Icon(Icons.send),
                ),
        ],
      ),
    );
    return SafeArea(top: false, child: RepaintBoundary(child: bar));
  }
}

class _RecordingDot extends StatefulWidget {
  final Color color;
  const _RecordingDot({required this.color});

  @override
  State<_RecordingDot> createState() => _RecordingDotState();
}

class _RecordingDotState extends State<_RecordingDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: Tween<double>(
        begin: 0.45,
        end: 1,
      ).animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut)),
      child: Icon(Icons.fiber_manual_record, color: widget.color, size: 12),
    );
  }
}

class _VoiceWaveform extends StatelessWidget {
  final List<double> levels;
  final Color color;
  const _VoiceWaveform({required this.levels, required this.color});

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _VoiceWaveformPainter(levels: levels, color: color),
      child: const SizedBox(height: 28),
    );
  }
}

class _VoiceWaveformPainter extends CustomPainter {
  final List<double> levels;
  final Color color;
  const _VoiceWaveformPainter({required this.levels, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.78)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    const bars = 28;
    final values = levels.isEmpty
        ? List<double>.filled(bars, 0.08)
        : levels.length >= bars
        ? levels.sublist(levels.length - bars)
        : [...List<double>.filled(bars - levels.length, 0.08), ...levels];
    final gap = size.width / bars;
    final center = size.height / 2;
    for (var i = 0; i < bars; i++) {
      final normalized = values[i].clamp(0.04, 1.0);
      final height = 4 + normalized * (size.height - 8);
      final x = gap * i + gap / 2;
      canvas.drawLine(
        Offset(x, center - height / 2),
        Offset(x, center + height / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _VoiceWaveformPainter oldDelegate) =>
      oldDelegate.levels != levels || oldDelegate.color != color;
}

/// `+` on the left, a themed "Message" capsule in the centre (voice inside when
/// idle/empty, emoji when focused), and a send button outside on the right.
/// Colors come from the Material scheme (surface / surfaceContainer / onSurface)
/// so dark mode stays dark and light mode stays light. The emoji button opens a
/// small native inline emoji picker that inserts at the cursor. Small animations
/// cover the capsule float/focus and the voice↔emoji swap.
class _Composer extends StatefulWidget {
  final TextEditingController controller;
  final ChatService service;
  // Whether this service is sendable (iMessage, or SMS when the server setting
  // is on). Read-only services show a label instead of an enabled composer.
  final bool serviceCanSend;
  final bool canSend;
  final VoidCallback onSend;
  final bool attachOpen;
  final VoidCallback onAttach;
  final VoidCallback onVoice;
  // C24: the emoji panel is owned by the parent (a bottom panel). The composer
  // just reports taps on the emoji button and keeps it visible while open.
  final bool emojiOpen;
  final VoidCallback onEmoji;
  final ValueChanged<KeyboardInsertedContent> onContentInserted;
  final Future<bool> Function() onPasteAttachments;
  final VoidCallback onInputFocused;
  final ValueChanged<bool> onFocusChanged;

  const _Composer({
    required this.controller,
    required this.service,
    required this.serviceCanSend,
    required this.canSend,
    required this.onSend,
    required this.attachOpen,
    required this.onAttach,
    required this.onVoice,
    required this.emojiOpen,
    required this.onEmoji,
    required this.onContentInserted,
    required this.onPasteAttachments,
    required this.onInputFocused,
    required this.onFocusChanged,
  });

  @override
  State<_Composer> createState() => _ComposerState();
}

enum _LinuxComposerAction { files, record }

class _ComposerState extends State<_Composer> {
  final FocusNode _focus = FocusNode();
  final _attachButtonKey = GlobalKey();

  Future<void> _openAttachmentMenu() async {
    if (!isLinuxDesktop) {
      widget.onAttach();
      return;
    }
    final button =
        _attachButtonKey.currentContext!.findRenderObject() as RenderBox;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final rectangle = Rect.fromPoints(
      button.localToGlobal(Offset.zero, ancestor: overlay),
      button.localToGlobal(
        button.size.bottomRight(Offset.zero),
        ancestor: overlay,
      ),
    );
    final strings = MicaLocalizations.of(context);
    final action = await showMenu<_LinuxComposerAction>(
      context: context,
      position: RelativeRect.fromRect(rectangle, Offset.zero & overlay.size),
      items: [
        PopupMenuItem(
          value: _LinuxComposerAction.files,
          child: Text(strings.t('chat.chooseFiles')),
        ),
        PopupMenuItem(
          value: _LinuxComposerAction.record,
          child: Text(strings.t('chat.recordAudio')),
        ),
      ],
    );
    if (!mounted) return;
    switch (action) {
      case _LinuxComposerAction.files:
        widget.onAttach();
      case _LinuxComposerAction.record:
        widget.onVoice();
      case null:
        break;
    }
  }

  String get _hintText => switch (widget.service) {
    ChatService.imessage => 'iMessage',
    ChatService.sms => MicaLocalizations.of(context).t('chat.composerSms'),
    ChatService.rcs => 'RCS',
    ChatService.unknown => MicaLocalizations.of(context).t('common.message'),
  };

  @override
  void initState() {
    super.initState();
    // Rebuild on focus change so the voice↔emoji swap animates; tapping into the
    // field (keyboard returns) closes the bottom emoji panel.
    _focus.addListener(() {
      widget.onFocusChanged(_focus.hasFocus);
      if (_focus.hasFocus) widget.onInputFocused();
      setState(() {});
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // SMS/RCS/unknown (and SMS when the server setting is off) are readable but
    // read-only: show a label instead of an enabled composer, per the
    // server-authoritative service + setting.
    if (!widget.serviceCanSend) {
      return SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline, size: 14, color: scheme.outline),
              const SizedBox(width: 6),
              Text(
                '${widget.service.label} · Read only',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: scheme.outline),
              ),
            ],
          ),
        ),
      );
    }

    if (maybeIsMiuixTheme(context, listen: true)) {
      return _buildMiuixComposer(context);
    }

    if (_isLiquidGlassTheme(context)) {
      return _buildLiquidComposer(context);
    }

    final dark = Theme.of(context).brightness == Brightness.dark;
    final outerColor = dark ? _accent2_800(scheme) : _accent1_500(scheme);
    final attachIconColor = context.watch<ThemeController>().useLinuxTheme
        ? (dark ? scheme.onSurface : scheme.onPrimary)
        : dark
        ? _accent1_50(scheme)
        : scheme.onPrimary;
    final inputColor = _accent1_10(scheme);
    final inputIconColor = _accent1_800(scheme);
    final onInput = scheme.onSurface;
    final hintColor = scheme.onSurface.withValues(alpha: 0.68);
    // Linux keeps emoji visible even when the input is unfocused.
    final showEmoji = isLinuxDesktop || _focus.hasFocus || widget.emojiOpen;

    final panelOpen = widget.attachOpen || widget.emojiOpen;
    final bar = Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
              decoration: BoxDecoration(
                color: outerColor,
                borderRadius: BorderRadius.circular(32),
                boxShadow: [
                  BoxShadow(
                    color: outerColor.withValues(alpha: 0.22),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  IconButton(
                    key: _attachButtonKey,
                    onPressed: _openAttachmentMenu,
                    tooltip: MicaLocalizations.of(
                      context,
                    ).t('chat.attachments'),
                    color: attachIconColor,
                    icon: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 150),
                      transitionBuilder: (child, anim) =>
                          ScaleTransition(scale: anim, child: child),
                      child: Icon(
                        widget.attachOpen ? Icons.close : Icons.add,
                              key: ValueKey(widget.attachOpen),
                            ),
                          ),
                        ),
                  Expanded(
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOut,
                      constraints: const BoxConstraints(minHeight: 48),
                      padding: const EdgeInsets.only(left: 18, right: 4),
                      decoration: BoxDecoration(
                        color: inputColor,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: _inputField(
                              onInput,
                              hintColor,
                              inputIconColor,
                            ),
                          ),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            transitionBuilder: (child, anim) => ScaleTransition(
                              scale: anim,
                              child: FadeTransition(
                                opacity: anim,
                                child: child,
                              ),
                            ),
                            child: showEmoji
                                ? IconButton(
                                    key: const ValueKey('emoji'),
                                    tooltip: MicaLocalizations.of(
                                      context,
                                    ).t('chat.emoji'),
                                    visualDensity: VisualDensity.compact,
                                    color: widget.emojiOpen
                                        ? _accent3_500(scheme)
                                        : inputIconColor,
                                    icon: const Icon(
                                      Icons.emoji_emotions_outlined,
                                      size: 22,
                                    ),
                                    onPressed: widget.onEmoji,
                                  )
                                : IconButton(
                                    key: const ValueKey('voice'),
                                    tooltip: MicaLocalizations.of(
                                      context,
                                    ).t('chat.voiceMessage'),
                                    visualDensity: VisualDensity.compact,
                                    color: inputIconColor,
                                    icon: const Icon(Icons.mic_none, size: 22),
                                    onPressed: widget.onVoice,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedScale(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            scale: widget.canSend ? 1.0 : 0.85,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 150),
              opacity: widget.canSend ? 1.0 : 0.5,
              child: IconButton.filled(
                style: IconButton.styleFrom(
                  backgroundColor: _accent3_500(scheme),
                  foregroundColor: scheme.onTertiary,
                  fixedSize: const Size(52, 52),
                ),
                onPressed: widget.canSend ? widget.onSend : null,
                icon: const Icon(Icons.send),
              ),
            ),
          ),
        ],
      ),
    );
    // SafeArea bottom is only applied when no bottom panel is open so the gap
    // between the composer and AttachmentPanel / EmojiPanel / IME keyboard is
    // identical (8dp).
    return SafeArea(
      top: false,
      bottom: !panelOpen,
      child: RepaintBoundary(child: bar),
    );
  }

  Widget _inputField(
    Color onInput,
    Color hintColor,
    Color inputIconColor, {
    bool stableLineHeight = false,
  }) =>
      ChatComposerInput(
        controller: widget.controller,
        focusNode: _focus,
        textColor: onInput,
        hintColor: hintColor,
        cursorColor: inputIconColor,
        hint: _hintText,
        onContentInserted: widget.onContentInserted,
        onPasteAttachments: widget.onPasteAttachments,
        onSend: widget.canSend ? widget.onSend : null,
        stableLineHeight: stableLineHeight,
      );

  Widget _buildLiquidComposer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final onInput = scheme.onSurface;
    final hintColor = scheme.onSurface.withValues(alpha: 0.58);
    final inputIconColor = scheme.onSurfaceVariant;
    final showEmoji = isLinuxDesktop || _focus.hasFocus || widget.emojiOpen;
    final glassQuality = maybeGlassQuality(context, listen: true);
    final panelOpen = widget.attachOpen || widget.emojiOpen;

    final bar = Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          MicaGlassCircleButton(
            key: _attachButtonKey,
            size: 46,
            useOwnLayer: true,
            tooltip: MicaLocalizations.of(context).t('chat.attachments'),
            onPressed: _openAttachmentMenu,
            icon: AnimatedSwitcher(
              duration: const Duration(milliseconds: 150),
              transitionBuilder: (child, anim) =>
                  ScaleTransition(scale: anim, child: child),
              child: Icon(
                widget.attachOpen ? CupertinoIcons.xmark : CupertinoIcons.plus,
                key: ValueKey(widget.attachOpen),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: MicaGlassSurface(
              key: ValueKey('composer-input-$glassQuality'),
              useOwnLayer: true,
              quality: glassQuality,
              borderRadius: 24,
              padding: const EdgeInsets.only(left: 16, right: 4),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 46),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: _inputField(onInput, hintColor, scheme.primary),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale: anim,
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: showEmoji
                          ? IconButton(
                              key: const ValueKey('emoji-liquid'),
                              tooltip: MicaLocalizations.of(
                                context,
                              ).t('chat.emoji'),
                              visualDensity: VisualDensity.compact,
                              color: widget.emojiOpen
                                  ? scheme.primary
                                  : inputIconColor,
                              icon: const Icon(
                                Icons.emoji_emotions_outlined,
                                size: 22,
                              ),
                              onPressed: widget.onEmoji,
                            )
                          : IconButton(
                              key: const ValueKey('voice-liquid'),
                              tooltip: MicaLocalizations.of(
                                context,
                              ).t('chat.voiceMessage'),
                              visualDensity: VisualDensity.compact,
                              color: inputIconColor,
                              icon: const Icon(Icons.mic_none, size: 22),
                              onPressed: widget.onVoice,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          AnimatedScale(
            duration: const Duration(milliseconds: 150),
            curve: Curves.easeOut,
            scale: widget.canSend ? 1.0 : 0.88,
            child: MicaGlassCircleButton(
              size: 46,
              useOwnLayer: true,
              tooltip: MicaLocalizations.of(context).t('chat.send'),
              onPressed: widget.canSend ? widget.onSend : null,
              prominent: widget.canSend,
              color: widget.canSend ? scheme.primary : null,
              iconColor: widget.canSend
                  ? scheme.onPrimary
                  : scheme.onSurfaceVariant,
              icon: const Icon(CupertinoIcons.arrow_up),
            ),
          ),
        ],
      ),
    );
    return SafeArea(
      top: false,
      bottom: !panelOpen,
      child: RepaintBoundary(child: bar),
    );
  }

  Widget _buildMiuixComposer(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final onInput = colors.onSurfaceContainer;
    final hintColor = colors.onSurfaceVariantSummary;
    final inputIconColor = colors.onSurfaceVariantActions;
    final showEmoji = isLinuxDesktop || _focus.hasFocus || widget.emojiOpen;
    final panelOpen = widget.attachOpen || widget.emojiOpen;

    // SafeArea bottom is inside the surface container (Option B: HyperOS native
    // edge-to-edge flush bar extending behind the gesture pill).
    final bar = Container(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(
          top: BorderSide(color: colors.dividerLine, width: 0.5),
        ),
      ),
      child: SafeArea(
        top: false,
        bottom: !panelOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              MicaMiuixIconButton(
                key: _attachButtonKey,
                size: 42,
                backgroundColor: colors.secondaryVariant,
                iconColor: colors.onSurface,
                tooltip: MicaLocalizations.of(context).t('chat.attachments'),
                onPressed: _openAttachmentMenu,
                icon: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 150),
                  transitionBuilder: (child, anim) =>
                      ScaleTransition(scale: anim, child: child),
                  child: Icon(
                    widget.attachOpen
                        ? Icons.close_rounded
                        : Icons.add_rounded,
                    key: ValueKey(widget.attachOpen),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: colors.secondaryVariant,
                    shape: const MiuixSquircleBorder(cornerRadius: 21),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 42),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 16, right: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: _inputField(
                              onInput,
                              hintColor,
                              colors.primary,
                              stableLineHeight: true,
                            ),
                          ),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            transitionBuilder: (child, anim) => ScaleTransition(
                              scale: anim,
                              child: FadeTransition(opacity: anim, child: child),
                            ),
                            child: showEmoji
                                ? IconButton(
                                    key: const ValueKey('emoji-miuix'),
                                    tooltip: MicaLocalizations.of(
                                      context,
                                    ).t('chat.emoji'),
                                    visualDensity: VisualDensity.compact,
                                    color: widget.emojiOpen
                                        ? colors.primary
                                        : inputIconColor,
                                    icon: const Icon(
                                      Icons.emoji_emotions_outlined,
                                      size: 22,
                                    ),
                                    onPressed: widget.onEmoji,
                                  )
                                : IconButton(
                                    key: const ValueKey('voice-miuix'),
                                    tooltip: MicaLocalizations.of(
                                      context,
                                    ).t('chat.voiceMessage'),
                                    visualDensity: VisualDensity.compact,
                                    color: inputIconColor,
                                    icon: const Icon(Icons.mic_none, size: 22),
                                    onPressed: widget.onVoice,
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MicaMiuixIconButton(
                size: 42,
                tooltip: MicaLocalizations.of(context).t('chat.send'),
                onPressed: widget.canSend ? widget.onSend : null,
                backgroundColor: widget.canSend
                    ? colors.primary
                    : colors.secondaryVariant,
                iconColor: widget.canSend
                    ? colors.onPrimary
                    : colors.onSurfaceVariantActions,
                icon: const Icon(Icons.arrow_upward_rounded),
              ),
            ],
          ),
        ),
      ),
    );
    return RepaintBoundary(child: bar);
  }
}

/// C24: a bottom emoji panel (keyboard-style) — rounded top corners, theme-aware
/// background, a recents row, category tabs, and a curated multi-category emoji
/// set (no plugin). Taps insert at the composer's cursor; picks are remembered
/// as recents. Works in dark/light and narrow/wide layouts (the grid reflows by
/// available width).
class EmojiPanel extends StatefulWidget {
  final void Function(String emoji) onPick;
  const EmojiPanel({super.key, required this.onPick});

  // In-memory most-recently-used list (most recent first), shared across threads
  // for the session. Simple + dependency-free.
  static final List<String> _recents = <String>[];
  static void remember(String emoji) {
    _recents.remove(emoji);
    _recents.insert(0, emoji);
    if (_recents.length > 24) _recents.removeRange(24, _recents.length);
  }

  static const Map<String, List<String>> categories = kEmojiCategories;

  @override
  State<EmojiPanel> createState() => _EmojiPanelState();
}

class _EmojiPanelState extends State<EmojiPanel> {
  static const double _minHeight = 240;
  static const double _initialHeight = 280;
  static const double _maxScreenFraction = 0.58;

  String _category = EmojiPanel.categories.keys.first;
  double _height = _initialHeight;
  int _maxUnicodeVersion = initialSupportedEmojiUnicodeVersion();

  @override
  void initState() {
    super.initState();
    unawaited(_loadSupportedEmojiVersion());
  }

  Future<void> _loadSupportedEmojiVersion() async {
    final version = await resolveSupportedEmojiUnicodeVersion();
    if (mounted && version != _maxUnicodeVersion) {
      setState(() => _maxUnicodeVersion = version);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    final outerBottomMargin = glass ? 8.0 : 0.0;
    final maxHeight =
        (MediaQuery.sizeOf(context).height * _maxScreenFraction -
                outerBottomMargin)
            .clamp(0.0, double.infinity);
    final minHeight = maxHeight < _minHeight ? maxHeight : _minHeight;
    final panelHeight = _height.clamp(minHeight, maxHeight).toDouble();
    final hasRecents = EmojiPanel._recents.isNotEmpty;
    final visibleCategories = emojiCategoriesForUnicodeVersion(
      _maxUnicodeVersion,
    );
    final emoji = _category == 'Recent'
        ? EmojiPanel._recents
        : (visibleCategories[_category] ?? const <String>[]);
    final panelBody = Column(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragUpdate: (details) {
            setState(() {
              _height = (_height - details.delta.dy)
                  .clamp(minHeight, maxHeight)
                  .toDouble();
            });
          },
          child: SizedBox(
            height: 20,
            child: Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
          ),
        ),
        // Category tabs (Recent first when available).
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            children: [
              if (hasRecents)
                _CategoryTab(
                  icon: Icons.history,
                  selected: _category == 'Recent',
                  onTap: () => setState(() => _category = 'Recent'),
                ),
              for (final entry in EmojiPanel.categories.entries)
                _CategoryTab(
                  icon: _iconFor(entry.key),
                  selected: _category == entry.key,
                  onTap: () => setState(() => _category = entry.key),
                ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: GridView.extent(
            // Reflows by width → works in narrow + wide layouts.
            maxCrossAxisExtent: 48,
            padding: const EdgeInsets.all(8),
            physics: const BouncingScrollPhysics(),
            children: [
              for (final e in emoji)
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => widget.onPick(e),
                  child: Center(
                    child: Text(e, style: const TextStyle(fontSize: 26)),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
    if (glass) {
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: SizedBox(
            height: panelHeight,
            child: MicaGlassSurface(
              borderRadius: 26,
              useOwnLayer: true,
              child: panelBody,
            ),
          ),
        ),
      );
    }
    if (miuix) {
      final colors = MiuixTheme.of(context).colors;
      return Container(
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border(
            top: BorderSide(color: colors.dividerLine, width: 0.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(height: panelHeight, child: panelBody),
        ),
      );
    }
    // MD3: original flush bottom drawer extending behind the gesture bar.
    return Container(
      height: panelHeight,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(top: false, child: panelBody),
    );
  }

  IconData _iconFor(String category) {
    switch (category) {
      case 'Smileys':
        return Icons.emoji_emotions_outlined;
      case 'Gestures':
        return Icons.back_hand_outlined;
      case 'Hearts':
        return Icons.favorite_border;
      case 'Animals':
        return Icons.pets_outlined;
      case 'Food':
        return Icons.restaurant_outlined;
      case 'Activities':
        return Icons.sports_basketball_outlined;
      case 'Travel':
        return Icons.directions_car_outlined;
      case 'Objects':
        return Icons.lightbulb_outline;
      default:
        return Icons.tag;
    }
  }
}

class _CategoryTab extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  const _CategoryTab({
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: IconButton(
        onPressed: onTap,
        visualDensity: VisualDensity.compact,
        icon: Icon(
          icon,
          size: 20,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// C21u: chat details + in-thread search, opened from the thread's top-right
/// action. Shows the contact's routes (server-authoritative service per route),
/// shared media/files/links, and an in-thread search box.
class _ThreadDetailsSheet extends StatefulWidget {
  final String title;
  final MergedChat merged;
  final ChatSummary active;
  final List<MessageModel> messages;
  final String? Function(String? handle) resolveName;
  final ApiClient? api;
  final ValueChanged<ChatSummary> onSwitchRoute;
  final VoidCallback onMergedDisplayChanged;
  final ValueChanged<String> onJumpToMessage;

  const _ThreadDetailsSheet({
    required this.title,
    required this.merged,
    required this.active,
    required this.messages,
    required this.resolveName,
    required this.api,
    required this.onSwitchRoute,
    required this.onMergedDisplayChanged,
    required this.onJumpToMessage,
  });

  @override
  State<_ThreadDetailsSheet> createState() => _ThreadDetailsSheetState();
}

class _ThreadDetailsSheetState extends State<_ThreadDetailsSheet> {
  late String _activeGuid = widget.active.guid;
  final _media = <AttachmentModel>[];
  final _files = <AttachmentModel>[];
  final _links = <String>{};

  Stream<MessageModel> _messages({bool search = false}) =>
      context.read<AppController>().cache.threadDetails(
        widget.merged.routes.map((r) => r.guid).toList(),
        widget.messages,
        includePlainText: search,
      );

  @override
  void initState() {
    super.initState();
    unawaited(_loadDetails());
  }

  Future<void> _loadDetails() async {
    final seen = <String>{};
    final linkPreviews = <String>{};

    void ingestMessage(MessageModel message) {
      if (message.isRetracted || message.dateRetracted != null) return;
      final kind = renderableKindFor(message);
      if (kind == MessageRenderableKind.retracted ||
          kind == MessageRenderableKind.unknown) {
        return;
      }
      if (_links.length < 40) {
        final text = displayText(message);
        final url = text == null ? null : firstUrlInText(text);
        if (url != null) _links.add(url);
      }
      for (final a in message.attachments) {
        if (a.isOpaquePreviewPayload ||
            (a.guid.isNotEmpty && !seen.add(a.guid))) {
          continue;
        }
        if (a.canRenderInlineImage || a.isVideo) {
          if (!a.isStickerLike) _media.add(a);
        } else if (!a.isLinkPreview && _files.length < 60) {
          _files.add(a);
        }
        if (a.isLinkPreview && linkPreviews.length < 40) {
          linkPreviews.add(a.displayName);
        }
      }
    }

    await for (final message in _messages()) {
      if (!mounted) return;
      ingestMessage(message);
    }

    // Supplement with server-side full-history index when online (gracefully
    // skipped on older servers that do not expose /api/chats/media).
    final api = widget.api;
    if (api != null) {
      final routes = widget.merged.routes.map((r) => r.guid).toList();
      for (final kind in const ['media', 'files', 'links']) {
        try {
          final page = await api.getChatMedia(routes, kind: kind, limit: 60);
          if (!mounted) return;
          for (final message in page.messages) {
            ingestMessage(message);
          }
        } catch (_) {}
      }
    }

    if (!mounted) return;
    setState(() {
      final remaining = (40 - _links.length).clamp(0, 40);
      _links.addAll(linkPreviews.difference(_links).take(remaining));
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final app = context.watch<AppController>();
    final api = widget.api;
    final avatarKey = widget.merged.localCustomizationKey;
    final customAvatarPath = app.customAvatarPathFor(avatarKey);
    final routeGuids = widget.merged.routes.map((r) => r.guid).toList();
    final muted = app.areChatsMuted(routeGuids);
    final media = _media.take(11).toList(growable: false);
    final images = _media
        .where((a) => a.canRenderInlineImage)
        .toList(growable: false);
    final files = _files;
    final linkUrls = _links;
    final insets = activeKeyboardInset(context);
    final theme = context.watch<ThemeController>();
    final glass = theme.useLiquidGlass;
    final miuix = theme.useMiuix && !theme.useLinuxTheme;
    final neutralSurfaces =
        theme.useBlackWhite || theme.useLinuxTheme || miuix;
    final headerBg = glass
        ? liquidGlassHeaderColor(context)
        : neutralSurfaces
        ? scheme.surface
        : _accent1_100(scheme);
    final pageDecoration = glass
        ? liquidGlassPageDecoration(context)
        : BoxDecoration(
            color: neutralSurfaces ? scheme.surface : _accent1_50(scheme),
          );
    final strings = MicaLocalizations.of(context);
    final isGroup = widget.active.isGroup;
    final detailSubtitle = isGroup
        ? strings.t('details.groupChat')
        : widget.active.chatIdentifier;
    final imessageRoutes = widget.merged.routes
        .where((r) => r.service == ChatService.imessage)
        .toList(growable: false);
    final mergedKey = widget.merged.localCustomizationKey;
    final participants = widget.active.participants
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty)
        .toSet()
        .toList(growable: false);

    final detailsBody = Builder(
      builder: (bodyContext) => SafeArea(
        top: false,
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            glass && !isLinuxDesktop
                ? micaGlassTopClearance(bodyContext, extra: 6)
                : 12,
            16,
            24 + insets + MediaQuery.paddingOf(bodyContext).bottom,
          ),
          children: [
                  Row(
                    children: [
                      HandleAvatar(
                        title: widget.title,
                        handle: widget.active.isGroup
                            ? null
                            : widget.active.chatIdentifier,
                        participantHandles: widget.active.participants,
                        isGroup: widget.active.isGroup,
                        radius: 22,
                        localAvatarPath: customAvatarPath,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.title,
                              style: Theme.of(context).textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (detailSubtitle != null &&
                                detailSubtitle.isNotEmpty)
                              Text(
                                detailSubtitle,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: () => _pickCustomAvatar(avatarKey),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: Text(
                          customAvatarPath == null
                              ? strings.t('details.setAvatar')
                              : strings.t('details.changeAvatar'),
                        ),
                      ),
                      if (customAvatarPath != null)
                        OutlinedButton.icon(
                          onPressed: () => _clearCustomAvatar(avatarKey),
                          icon: const Icon(Icons.delete_outline),
                          label: Text(strings.t('details.removeAvatar')),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    strings.t('details.actions'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  MicaGlassSwitchTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(strings.t('details.mute')),
                    subtitle: Text(strings.t('details.muteBody')),
                    value: muted,
                    onChanged: (value) async {
                      try {
                        await app.setChatsMuted(routeGuids, value);
                      } on ApiException catch (error) {
                        if (context.mounted) {
                          TopBanner.show(context, error.friendly);
                        }
                      }
                    },
                  ),
                  const Divider(height: 24),
                  Text(
                    isGroup
                        ? strings.t('details.accounts')
                        : strings.t('details.routes'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 4),
                  if (isGroup) ...[
                    for (final handle in participants)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: HandleAvatar(
                          title: widget.resolveName(handle) ?? handle,
                          handle: handle,
                          radius: 16,
                        ),
                        title: Text(widget.resolveName(handle) ?? handle),
                        subtitle: widget.resolveName(handle) != null
                            ? Text(handle)
                            : null,
                      ),
                    if (participants.isEmpty)
                      Text(
                        strings.t('details.noAccounts'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ] else
                    for (final r in widget.merged.routes)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          r.guid == _activeGuid
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 18,
                          color: scheme.primary,
                        ),
                        title: Text(r.service.label),
                        subtitle: r.chatIdentifier != null
                            ? Text(r.chatIdentifier!)
                            : null,
                        selected: r.guid == _activeGuid,
                        selectedTileColor: scheme.primary.withValues(
                          alpha: 0.08,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        onTap: () {
                          setState(() => _activeGuid = r.guid);
                          widget.onSwitchRoute(r);
                        },
                      ),
                  // C68 (beta): merge every iMessage route of this contact into
                  // one displayed thread. Sends still use the selected route.
                  if (!isGroup && imessageRoutes.length > 1)
                    MicaGlassSwitchTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(strings.t('details.mergedDisplay')),
                      subtitle: Text(strings.t('details.mergedDisplayBody')),
                      value: app.isMergedDisplayEnabled(mergedKey),
                      onChanged: (value) async {
                        await app.setMergedDisplayEnabled(mergedKey, value);
                        widget.onMergedDisplayChanged();
                      },
                    ),
                  const Divider(height: 24),
                  if (api != null && media.isNotEmpty) ...[
                    Text(
                      strings.t('chat.media'),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    _DetailsMediaGrid(
                      api: api,
                      media: media,
                      images: images,
                      extraCount: _media.length - media.length,
                      onShowAll: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _AllMediaScreen(
                            api: api,
                            title: widget.title,
                            media: _media,
                          ),
                        ),
                      ),
                    ),
                    const Divider(height: 24),
                  ],
                  if (linkUrls.isNotEmpty) ...[
                    Text(
                      strings.t('details.links'),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 4),
                    for (final url in linkUrls)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.link),
                        title: Text(
                          url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Uri.tryParse(url)?.host.isNotEmpty == true
                            ? Text(Uri.parse(url).host)
                            : null,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        onTap: () async {
                          final uri = Uri.tryParse(url);
                          if (uri == null ||
                              !(uri.scheme == 'http' ||
                                  uri.scheme == 'https')) {
                            return;
                          }
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        },
                      ),
                    const Divider(height: 24),
                  ],
                  if (api != null && files.isNotEmpty) ...[
                    Text(
                      strings.t('details.files'),
                      style: Theme.of(context).textTheme.labelLarge,
                    ),
                    const SizedBox(height: 8),
                    for (final a in files)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          a.isAudio
                              ? Icons.graphic_eq
                              : a.isLocation
                              ? Icons.location_on_outlined
                              : Icons.insert_drive_file_outlined,
                        ),
                        title: Text(
                          a.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          a.totalBytes > 0
                              ? '${a.displayKind} · ${formatCompactBytes(a.totalBytes)}'
                              : a.displayKind,
                        ),
                        trailing: isLinuxDesktop
                            ? IconButton(
                                tooltip: MaterialLocalizations.of(
                                  context,
                                ).showMenuTooltip,
                                icon: const Icon(Icons.more_horiz),
                                onPressed: () => showAttachmentActions(
                                  context,
                                  api: api,
                                  attachment: a,
                                ),
                              )
                            : null,
                        onTap: () => showAttachmentActions(
                          context,
                          api: api,
                          attachment: a,
                        ),
                        onLongPress: () => showAttachmentActions(
                          context,
                          api: api,
                          attachment: a,
                        ),
                      ),
                    const Divider(height: 24),
                  ],
                ],
              ),
            ),
            );
    if (miuix && !isLinuxDesktop) {
      final mc = MiuixTheme.of(context).colors;
      return MicaMiuixScaffold(
        containerColor: mc.surface,
        topBar: MicaMiuixSmallAppBar(
          title: MicaLocalizations.of(context).t('details.title'),
          navigationIcon: Navigator.of(context).canPop()
              ? MicaMiuixIconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          actions: [
            MicaMiuixIconButton(
              tooltip: MicaLocalizations.of(context).t('chat.search'),
              icon: const Icon(Icons.search_rounded),
              onPressed: _showDetailsSearchSheet,
            ),
          ],
        ),
        content: (contentPadding) => ListView(
          padding: EdgeInsets.fromLTRB(
            12,
            contentPadding.top + 8,
            12,
            contentPadding.bottom + 24 + insets,
          ),
          children: [
            // HyperOS centered contact hero card.
            MiuixCard(
              insideMargin: const EdgeInsets.fromLTRB(16, 20, 16, 16),
              child: Column(
                children: [
                  HandleAvatar(
                    title: widget.title,
                    handle: widget.active.isGroup
                        ? null
                        : widget.active.chatIdentifier,
                    participantHandles: widget.active.participants,
                    isGroup: widget.active.isGroup,
                    radius: 38,
                    localAvatarPath: customAvatarPath,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: mc.onSurface,
                    ),
                  ),
                  if (detailSubtitle != null && detailSubtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      detailSubtitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: mc.onSurfaceVariantSummary,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      MicaMiuixButton(
                        minHeight: 38,
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: customAvatarPath == null
                            ? strings.t('details.setAvatar')
                            : strings.t('details.changeAvatar'),
                        onPressed: () => _pickCustomAvatar(avatarKey),
                      ),
                      if (customAvatarPath != null)
                        MicaMiuixButton(
                          minHeight: 38,
                          destructive: true,
                          insideMargin: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          icon: const Icon(Icons.delete_outline),
                          label: strings.t('details.removeAvatar'),
                          onPressed: () => _clearCustomAvatar(avatarKey),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            // Row of 3 HyperOS squircle quick-action tiles.
            Row(
              children: [
                Expanded(
                  child: MicaMiuixQuickTile(
                    active: muted,
                    icon: Icon(
                      muted
                          ? Icons.notifications_off_rounded
                          : Icons.notifications_none_rounded,
                    ),
                    label: strings.t('details.mute'),
                    onPressed: () async {
                      try {
                        await app.setChatsMuted(routeGuids, !muted);
                      } on ApiException catch (error) {
                        if (context.mounted) {
                          TopBanner.show(context, error.friendly);
                        }
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            // Routes / Group members grouped card.
            MicaMiuixSectionCard(
              title: isGroup
                  ? strings.t('details.accounts')
                  : strings.t('details.routes'),
              insertDividers: true,
              children: [
                if (isGroup) ...[
                  if (participants.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        strings.t('details.noAccounts'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: mc.onSurfaceVariantSummary,
                        ),
                      ),
                    )
                  else
                    for (final handle in participants)
                      MiuixBasicComponent(
                        title: widget.resolveName(handle) ?? handle,
                        summary: widget.resolveName(handle) != null
                            ? handle
                            : null,
                        startAction: wrapMiuixStartAction(
                          HandleAvatar(
                            title: widget.resolveName(handle) ?? handle,
                            handle: handle,
                            radius: 17,
                          ),
                          width: 36,
                        ),
                      ),
                ] else ...[
                  for (final r in widget.merged.routes)
                    MiuixRadioButtonPreference(
                      title: r.service.label,
                      summary: r.chatIdentifier,
                      selected: r.guid == _activeGuid,
                      radioButtonLocation: MiuixRadioButtonLocation.end,
                      onClick: () {
                        setState(() => _activeGuid = r.guid);
                        widget.onSwitchRoute(r);
                      },
                    ),
                  if (imessageRoutes.length > 1)
                    MiuixSwitchPreference(
                      title: strings.t('details.mergedDisplay'),
                      summary: strings.t('details.mergedDisplayBody'),
                      value: app.isMergedDisplayEnabled(mergedKey),
                      onChanged: (value) async {
                        await app.setMergedDisplayEnabled(mergedKey, value);
                        widget.onMergedDisplayChanged();
                      },
                    ),
                ],
              ],
            ),
            if (api != null && media.isNotEmpty) ...[
              const SizedBox(height: 8),
              MicaMiuixSectionCard(
                title: strings.t('chat.media'),
                insideMargin: const EdgeInsets.all(10),
                children: [
                  _DetailsMediaGrid(
                    api: api,
                    media: media,
                    images: images,
                    extraCount: _media.length - media.length,
                    onShowAll: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _AllMediaScreen(
                          api: api,
                          title: widget.title,
                          media: _media,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (linkUrls.isNotEmpty) ...[
              const SizedBox(height: 8),
              MicaMiuixSectionCard(
                title: strings.t('details.links'),
                insertDividers: true,
                children: [
                  for (final url in linkUrls)
                    MiuixArrowPreference(
                      title: url,
                      summary: Uri.tryParse(url)?.host.isNotEmpty == true
                          ? Uri.parse(url).host
                          : null,
                      startAction: wrapMiuixStartAction(
                        Icon(
                          Icons.link_rounded,
                          size: 20,
                          color: mc.primary,
                        ),
                      ),
                      onClick: () async {
                        final uri = Uri.tryParse(url);
                        if (uri == null ||
                            !(uri.scheme == 'http' || uri.scheme == 'https')) {
                          return;
                        }
                        await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                      },
                    ),
                ],
              ),
            ],
            if (api != null && files.isNotEmpty) ...[
              const SizedBox(height: 8),
              MicaMiuixSectionCard(
                title: strings.t('details.files'),
                insertDividers: true,
                children: [
                  for (final a in files)
                    MiuixArrowPreference(
                      title: a.displayName,
                      summary: a.totalBytes > 0
                          ? '${a.displayKind} · ${formatCompactBytes(a.totalBytes)}'
                          : a.displayKind,
                      startAction: wrapMiuixStartAction(
                        Icon(
                          a.isAudio
                              ? Icons.graphic_eq_rounded
                              : a.isLocation
                              ? Icons.location_on_outlined
                              : Icons.insert_drive_file_outlined,
                          size: 20,
                          color: mc.primary,
                        ),
                      ),
                      onClick: () => showAttachmentActions(
                        context,
                        api: api,
                        attachment: a,
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      );
    }
    if (glass && !isLinuxDesktop) {
      final glassDetailsBody = Builder(
        builder: (bodyContext) => SafeArea(
          top: false,
          bottom: false,
          child: ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              micaGlassTopClearance(bodyContext, extra: 12),
              16,
              28 + insets + MediaQuery.paddingOf(bodyContext).bottom,
            ),
            children: [
              // Apple iOS 27 Messages centered contact hero.
              Column(
                children: [
                  HandleAvatar(
                    title: widget.title,
                    handle: widget.active.isGroup
                        ? null
                        : widget.active.chatIdentifier,
                    participantHandles: widget.active.participants,
                    isGroup: widget.active.isGroup,
                    radius: 42,
                    localAvatarPath: customAvatarPath,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    widget.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  if (detailSubtitle != null && detailSubtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      detailSubtitle,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      MicaGlassButton(
                        height: 36,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        icon: const Icon(CupertinoIcons.photo, size: 16),
                        label: customAvatarPath == null
                            ? strings.t('details.setAvatar')
                            : strings.t('details.changeAvatar'),
                        onPressed: () => _pickCustomAvatar(avatarKey),
                      ),
                      if (customAvatarPath != null)
                        MicaGlassButton(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          destructive: true,
                          icon: const Icon(CupertinoIcons.trash, size: 16),
                          label: strings.t('details.removeAvatar'),
                          onPressed: () => _clearCustomAvatar(avatarKey),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Row of 3 floating Liquid Glass quick-action tiles.
              Row(
                children: [
                  Expanded(
                    child: MicaGlassQuickTile(
                      active: muted,
                      icon: Icon(
                        muted
                            ? CupertinoIcons.bell_slash_fill
                            : CupertinoIcons.bell,
                      ),
                      label: strings.t('details.mute'),
                      onPressed: () async {
                        try {
                          await app.setChatsMuted(routeGuids, !muted);
                        } on ApiException catch (error) {
                          if (context.mounted) {
                            TopBanner.show(context, error.friendly);
                          }
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              // Routes / Group members inset-grouped card.
              MicaGlassSectionCard(
                title: isGroup
                    ? strings.t('details.accounts')
                    : strings.t('details.routes'),
                dividerIndent: 52,
                children: [
                  if (isGroup) ...[
                    if (participants.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          strings.t('details.noAccounts'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      for (final handle in participants)
                        ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 2,
                          ),
                          leading: HandleAvatar(
                            title: widget.resolveName(handle) ?? handle,
                            handle: handle,
                            radius: 17,
                          ),
                          title: Text(widget.resolveName(handle) ?? handle),
                          subtitle: widget.resolveName(handle) != null
                              ? Text(handle)
                              : null,
                        ),
                  ] else ...[
                    for (final r in widget.merged.routes)
                      ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        leading: Icon(
                          r.service == ChatService.imessage
                              ? CupertinoIcons.chat_bubble_fill
                              : CupertinoIcons.chat_bubble_text_fill,
                          size: 20,
                          color: r.service == ChatService.imessage
                              ? scheme.primary
                              : const Color(0xFF34C759),
                        ),
                        title: Text(
                          r.service.label,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        subtitle: r.chatIdentifier != null
                            ? Text(r.chatIdentifier!)
                            : null,
                        trailing: r.guid == _activeGuid
                            ? Icon(
                                CupertinoIcons.check_mark,
                                size: 18,
                                color: scheme.primary,
                              )
                            : null,
                        onTap: () {
                          setState(() => _activeGuid = r.guid);
                          widget.onSwitchRoute(r);
                        },
                      ),
                    if (imessageRoutes.length > 1)
                      MicaGlassSwitchTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        title: Text(strings.t('details.mergedDisplay')),
                        subtitle: Text(strings.t('details.mergedDisplayBody')),
                        value: app.isMergedDisplayEnabled(mergedKey),
                        onChanged: (value) async {
                          await app.setMergedDisplayEnabled(mergedKey, value);
                          widget.onMergedDisplayChanged();
                        },
                      ),
                  ],
                ],
              ),
              if (api != null && media.isNotEmpty) ...[
                const SizedBox(height: 18),
                MicaGlassSectionCard(
                  title: strings.t('chat.media'),
                  padding: const EdgeInsets.all(10),
                  insertDividers: false,
                  children: [
                    _DetailsMediaGrid(
                      api: api,
                      media: media,
                      images: images,
                      extraCount: _media.length - media.length,
                      onShowAll: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _AllMediaScreen(
                            api: api,
                            title: widget.title,
                            media: _media,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (linkUrls.isNotEmpty) ...[
                const SizedBox(height: 18),
                MicaGlassSectionCard(
                  title: strings.t('details.links'),
                  dividerIndent: 52,
                  children: [
                    for (final url in linkUrls)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        leading: Icon(
                          CupertinoIcons.link,
                          size: 20,
                          color: scheme.primary,
                        ),
                        title: Text(
                          url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Uri.tryParse(url)?.host.isNotEmpty == true
                            ? Text(Uri.parse(url).host)
                            : null,
                        trailing: Icon(
                          CupertinoIcons.chevron_forward,
                          size: 16,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                        onTap: () async {
                          final uri = Uri.tryParse(url);
                          if (uri == null ||
                              !(uri.scheme == 'http' ||
                                  uri.scheme == 'https')) {
                            return;
                          }
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        },
                      ),
                  ],
                ),
              ],
              if (api != null && files.isNotEmpty) ...[
                const SizedBox(height: 18),
                MicaGlassSectionCard(
                  title: strings.t('details.files'),
                  dividerIndent: 52,
                  children: [
                    for (final a in files)
                      ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 2,
                        ),
                        leading: Icon(
                          a.isAudio
                              ? CupertinoIcons.waveform
                              : a.isLocation
                              ? CupertinoIcons.location_solid
                              : CupertinoIcons.doc_fill,
                          size: 20,
                          color: scheme.primary,
                        ),
                        title: Text(
                          a.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          a.totalBytes > 0
                              ? '${a.displayKind} · ${formatCompactBytes(a.totalBytes)}'
                              : a.displayKind,
                        ),
                        trailing: Icon(
                          CupertinoIcons.chevron_forward,
                          size: 16,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                        onTap: () => showAttachmentActions(
                          context,
                          api: api,
                          attachment: a,
                        ),
                        onLongPress: () => showAttachmentActions(
                          context,
                          api: api,
                          attachment: a,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
      return MicaGlassScaffold(
        backgroundColor: liquidGlassPageColor(context),
        appBar: buildMicaGlassAppBar(
          leading: Navigator.of(context).canPop()
              ? MicaGlassNavButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(CupertinoIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          title: Text(
            MicaLocalizations.of(context).t('details.title'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          actions: [
            MicaGlassNavButton(
              tooltip: MicaLocalizations.of(context).t('chat.search'),
              icon: const Icon(CupertinoIcons.search),
              onPressed: _showDetailsSearchSheet,
            ),
          ],
        ),
        body: glassDetailsBody,
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(MicaLocalizations.of(context).t('details.title')),
        backgroundColor: headerBg,
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            tooltip: MicaLocalizations.of(context).t('chat.search'),
            icon: const Icon(Icons.search),
            onPressed: _showDetailsSearchSheet,
          ),
        ],
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(color: headerBg),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: DecoratedBox(decoration: pageDecoration, child: detailsBody),
        ),
      ),
    );
  }

  Future<void> _showDetailsSearchSheet() {
    return showAppBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ThreadSearchSheet(
        messages: () => _messages(search: true),
        api: widget.api,
        routes: widget.merged.routes.map((r) => r.guid).toList(),
        resolveName: widget.resolveName,
        onSelect: (guid) {
          Navigator.of(context).pop();
          widget.onJumpToMessage(guid);
        },
      ),
    );
  }

  Future<void> _pickCustomAvatar(String avatarKey) async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
    );
    if (image == null) return;
    if (!mounted) return;
    final cropped = await AvatarCropScreen.open(context, image.path);
    if (cropped == null) return;
    if (!mounted) return;
    try {
      await context.read<AppController>().setCustomAvatarBytes(
        avatarKey,
        cropped,
      );
      if (!mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.localAvatarUpdated'),
      );
    } catch (_) {
      if (!mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.imageUnusable'),
      );
    }
  }

  Future<void> _clearCustomAvatar(String avatarKey) async {
    await context.read<AppController>().clearCustomAvatar(avatarKey);
    if (!mounted) return;
    TopBanner.show(
      context,
      MicaLocalizations.of(context).t('chat.localAvatarRemoved'),
    );
  }
}

class _ThreadSearchSheet extends StatefulWidget {
  final Stream<MessageModel> Function() messages;
  final ApiClient? api;
  final List<String> routes;
  final String? Function(String? handle) resolveName;
  final ValueChanged<String> onSelect;

  const _ThreadSearchSheet({
    required this.messages,
    this.api,
    this.routes = const [],
    required this.resolveName,
    required this.onSelect,
  });

  @override
  State<_ThreadSearchSheet> createState() => _ThreadSearchSheetState();
}

class _ThreadSearchSheetState extends State<_ThreadSearchSheet> {
  final _search = TextEditingController();
  String _query = '';
  List<MessageModel> results = const [];
  StreamSubscription<MessageModel>? _searching;
  int _searchGen = 0;

  void _searchFor(String input) {
    _searching?.cancel();
    final gen = ++_searchGen;
    final query = input.trim().toLowerCase();
    setState(() {
      _query = input;
      results = const [];
      _searching = null;
    });
    if (query.isEmpty) return;
    final merged = <String, MessageModel>{};

    void publish() {
      if (!mounted || gen != _searchGen) return;
      final list = merged.values.toList()
        ..sort((a, b) => (b.dateCreated ?? 0).compareTo(a.dateCreated ?? 0));
      setState(() => results = list);
    }

    _searching = widget
        .messages()
        .where(
          (m) =>
              (displayText(m) ?? m.text ?? '').toLowerCase().contains(query) ||
              m.attachments.any(
                (a) => a.displayName.toLowerCase().contains(query),
              ),
        )
        .listen(
          (m) => merged[m.serverKey] = m,
          onDone: () {
            if (!mounted || gen != _searchGen) return;
            _searching = null;
            publish();
          },
        );

    final api = widget.api;
    if (api != null) {
      unawaited(() async {
        try {
          final page = await api.searchMessages(
            input.trim(),
            routes: widget.routes,
            limit: 50,
          );
          if (!mounted || gen != _searchGen) return;
          for (final m in page.messages) {
            merged.putIfAbsent(m.serverKey, () => m);
          }
          publish();
        } catch (_) {}
      }());
    }
  }

  @override
  void dispose() {
    _searching?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strings = MicaLocalizations.of(context);
    final q = _query.trim();
    final insets = activeKeyboardInset(context);

    final height = math.min(
      MediaQuery.sizeOf(context).height * 0.72,
      math.max(120.0, MediaQuery.sizeOf(context).height - insets - 100),
    );
    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: insets),
      child: SizedBox(
        height: height,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              children: [
                TextField(
                  controller: _search,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: strings.t('chat.searchConversation'),
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: scheme.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(18),
                      borderSide: BorderSide(color: scheme.primary),
                    ),
                    filled: true,
                    fillColor: scheme.surface.withValues(alpha: 0.86),
                    isDense: true,
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              _search.clear();
                              _searchFor('');
                            },
                          ),
                  ),
                  onChanged: _searchFor,
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: _searching != null
                      ? const LinearProgressIndicator()
                      : Text(
                          q.isEmpty
                              ? strings.t('chat.searchPrompt')
                              : results.isEmpty
                              ? strings.t('chat.searchNoMatches')
                              : strings
                                    .t('chat.searchMatchCount')
                                    .replaceAll('{count}', '${results.length}'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView.builder(
                    itemCount: results.length,
                    itemBuilder: (context, i) {
                      final m = results[i];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          displayText(m) ?? m.text ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          _subtitle(m),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        onTap: () => widget.onSelect(m.guid),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _subtitle(MessageModel m) {
    final who = m.isFromMe
        ? MicaLocalizations.of(context).t('chat.you')
        : (widget.resolveName(m.handleId) ??
              m.handleId ??
              MicaLocalizations.of(context).t('chat.them'));
    final ts = m.dateCreated;
    if (ts == null) return who;
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    String two(int n) => n.toString().padLeft(2, '0');
    return '$who · ${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }
}

class _DetailsMediaGrid extends StatelessWidget {
  final ApiClient api;
  final List<AttachmentModel> media;
  final List<AttachmentModel> images;

  /// How many more media items exist beyond [media]; when > 0 a final
  /// "show all" tile is appended (C53).
  final int extraCount;
  final VoidCallback onShowAll;

  const _DetailsMediaGrid({
    required this.api,
    required this.media,
    required this.images,
    required this.extraCount,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    final showAll = extraCount > 0;
    return GridView.builder(
      padding: EdgeInsets.zero,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: media.length + (showAll ? 1 : 0),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 150,
        mainAxisSpacing: 8,
        crossAxisSpacing: 8,
        childAspectRatio: 1,
      ),
      itemBuilder: (context, i) {
        if (showAll && i == media.length) {
          return _ShowAllMediaTile(extra: extraCount, onTap: onShowAll);
        }
        return _DetailsMediaTile(
          api: api,
          attachment: media[i],
          images: images,
          imageIndex: media[i].canRenderInlineImage
              ? images.indexOf(media[i])
              : 0,
        );
      },
    );
  }
}

/// The final "+N / show all" tile in the details media grid (C53).
class _ShowAllMediaTile extends StatelessWidget {
  final int extra;
  final VoidCallback onTap;
  const _ShowAllMediaTile({required this.extra, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.grid_view_rounded, color: scheme.primary),
            const SizedBox(height: 6),
            Text(
              '+$extra',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: scheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              MicaLocalizations.of(context).t('chat.showAllMedia'),
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-screen view of every photo/video shared in the thread (C53).
class _AllMediaScreen extends StatelessWidget {
  final ApiClient api;
  final String title;
  final List<AttachmentModel> media;
  const _AllMediaScreen({
    required this.api,
    required this.title,
    required this.media,
  });

  @override
  Widget build(BuildContext context) {
    final images = media
        .where((a) => a.canRenderInlineImage)
        .toList(growable: false);
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    if (miuix) {
      return MicaMiuixScaffold(
        containerColor: MiuixTheme.of(context).colors.surface,
        topBar: MicaMiuixSmallAppBar(
          title: '$title · ${MicaLocalizations.of(context).t('chat.media')}',
          navigationIcon: Navigator.of(context).canPop()
              ? MicaMiuixIconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
        ),
        content: (contentPadding) => GridView.builder(
          padding: EdgeInsets.fromLTRB(
            8,
            contentPadding.top + 8,
            8,
            contentPadding.bottom + 8,
          ),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 130,
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 1,
          ),
          itemCount: media.length,
          itemBuilder: (context, i) => _DetailsMediaTile(
            api: api,
            attachment: media[i],
            images: images,
            imageIndex: media[i].canRenderInlineImage
                ? images.indexOf(media[i])
                : 0,
          ),
        ),
      );
    }
    if (glass) {
      return MicaGlassScaffold(
        backgroundColor: liquidGlassPageColor(context),
        appBar: buildMicaGlassAppBar(
          leading: Navigator.of(context).canPop()
              ? MicaGlassNavButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(CupertinoIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          title: Text(
            '$title · ${MicaLocalizations.of(context).t('chat.media')}',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        body: Builder(
          builder: (bodyContext) => GridView.builder(
            padding: EdgeInsets.fromLTRB(
              8,
              micaGlassTopClearance(bodyContext, extra: 6),
              8,
              MediaQuery.paddingOf(bodyContext).bottom + 8,
            ),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 130,
              mainAxisSpacing: 6,
              crossAxisSpacing: 6,
              childAspectRatio: 1,
            ),
            itemCount: media.length,
            itemBuilder: (context, i) => _DetailsMediaTile(
              api: api,
              attachment: media[i],
              images: images,
              imageIndex: media[i].canRenderInlineImage
                  ? images.indexOf(media[i])
                  : 0,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '$title · ${MicaLocalizations.of(context).t('chat.media')}',
        ),
      ),
      body: GridView.builder(
        padding: EdgeInsets.fromLTRB(
          8,
          8,
          8,
          MediaQuery.paddingOf(context).bottom + 8,
        ),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 130,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          childAspectRatio: 1,
        ),
        itemCount: media.length,
        itemBuilder: (context, i) => _DetailsMediaTile(
          api: api,
          attachment: media[i],
          images: images,
          imageIndex: media[i].canRenderInlineImage
              ? images.indexOf(media[i])
              : 0,
        ),
      ),
    );
  }
}

class _DetailsMediaTile extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final List<AttachmentModel> images;
  final int imageIndex;

  const _DetailsMediaTile({
    required this.api,
    required this.attachment,
    required this.images,
    required this.imageIndex,
  });

  @override
  State<_DetailsMediaTile> createState() => _DetailsMediaTileState();
}

class _DetailsMediaTileState extends State<_DetailsMediaTile> {
  late final Future<Uint8List?> _future = _loadPreview();

  Future<Uint8List?> _loadPreview() async {
    if (!widget.attachment.canRenderInlineImage && !widget.attachment.isVideo) {
      return null;
    }
    return MediaCache.instance.attachmentPreview(widget.api, widget.attachment);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (widget.attachment.canRenderInlineImage) {
            MediaGalleryViewer.open(
              context,
              api: widget.api,
              images: widget.images,
              initialIndex: widget.imageIndex,
            );
          } else if (widget.attachment.isVideo) {
            FullscreenVideo.open(
              context,
              api: widget.api,
              attachment: widget.attachment,
            );
          }
        },
        onSecondaryTap: isLinuxDesktop
            ? () => showAttachmentActions(
                context,
                api: widget.api,
                attachment: widget.attachment,
              )
            : null,
        onLongPress: () => showAttachmentActions(
          context,
          api: widget.api,
          attachment: widget.attachment,
        ),
        child: FutureBuilder<Uint8List?>(
          future: _future,
          builder: (context, snap) {
            final bytes = snap.data;
            if (snap.connectionState != ConnectionState.done) {
              return const Center(
                child: CircularProgressIndicator(strokeWidth: 2),
              );
            }
            if (snap.hasError || bytes == null || bytes.isEmpty) {
              return _DetailsMediaFallback(attachment: widget.attachment);
            }
            return Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  cacheWidth: 420,
                ),
                if (widget.attachment.isVideo)
                  Center(
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.38),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.play_arrow_rounded,
                        size: 30,
                        color: Colors.white,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _DetailsMediaFallback extends StatelessWidget {
  final AttachmentModel attachment;
  const _DetailsMediaFallback({required this.attachment});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: Icon(
            attachment.isVideo
                ? Icons.play_circle_fill
                : Icons.broken_image_outlined,
            size: attachment.isVideo ? 42 : 28,
            color: attachment.isVideo
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
        if (attachment.isVideo)
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: Text(
              attachment.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_outlined,
              size: 48,
              color: Theme.of(context).colorScheme.error,
            ),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: Text(MicaLocalizations.of(context).t('common.retry')),
            ),
          ],
        ),
      ),
    );
  }
}
