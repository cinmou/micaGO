import '../../core/platform/linux_desktop.dart';
import '../../core/ui/linux_context_actions.dart';
import '../../core/ui/top_banner.dart';
import '../../core/ui/app_dialog.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';

import '../../core/app_controller.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/platform/incoming_share_service.dart';
import '../../core/platform/scroll_capture_service.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../contacts/contacts_service.dart';
import '../settings/message_display_controller.dart';
import 'avatar.dart';
import 'chat_list_controller.dart';
import 'chat_service.dart';
import 'emoji_text.dart';
import 'message_render.dart' show chatListPreviewText, chatTimestampLabel;
import 'models/chat_summary.dart';
import 'models/merged_chat.dart';

/// Snapshot of chat-list multi-select state surfaced to the enclosing shell
/// (phone AppBar, tablet/desktop sidebar header, or inline fallback bar).
class ChatSelectionBarState {
  final int count;
  final int totalCount;
  final bool allPinned;
  final bool allMuted;
  final bool anyUnread;
  final VoidCallback onClose;
  final VoidCallback onTogglePin;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleRead;
  final VoidCallback onHide;
  final VoidCallback onSelectAll;

  const ChatSelectionBarState({
    required this.count,
    required this.totalCount,
    required this.allPinned,
    required this.allMuted,
    required this.anyUnread,
    required this.onClose,
    required this.onTogglePin,
    required this.onToggleMute,
    required this.onToggleRead,
    required this.onHide,
    required this.onSelectAll,
  });

  bool sameSummary(ChatSelectionBarState? other) =>
      other != null &&
      count == other.count &&
      totalCount == other.totalCount &&
      allPinned == other.allPinned &&
      allMuted == other.allMuted &&
      anyUnread == other.anyUnread;
}

/// Material 3 / Google Messages contextual action bar for multi-selected chats.
class ChatSelectionBar extends StatelessWidget implements PreferredSizeWidget {
  final ChatSelectionBarState state;
  final Color? backgroundColor;
  final bool asAppBar;
  final bool compact;
  final bool glass;
  final bool miuix;
  final double height;

  const ChatSelectionBar({
    super.key,
    required this.state,
    this.backgroundColor,
    this.asAppBar = false,
    this.compact = false,
    this.glass = false,
    this.miuix = false,
    this.height = kToolbarHeight,
  });

  @override
  Size get preferredSize => Size.fromHeight(
    asAppBar && miuix
        ? MiuixTopAppBarDefaults.smallTopAppBarCenterHeight
        : asAppBar && glass
        ? 52.0
        : height,
  );

  List<Widget> _buildActions(BuildContext context, {bool dense = false}) {
    final strings = MicaLocalizations.of(context);
    final density = dense ? VisualDensity.compact : VisualDensity.standard;
    return [
      IconButton(
        visualDensity: density,
        tooltip: strings.t(state.allPinned ? 'chat.unpin' : 'chat.pin'),
        icon: Icon(
          state.allPinned ? Icons.push_pin : Icons.push_pin_outlined,
        ),
        onPressed: state.onTogglePin,
      ),
      IconButton(
        visualDensity: density,
        tooltip: strings.t(state.allMuted ? 'chat.unmute' : 'chat.mute'),
        icon: Icon(
          state.allMuted
              ? Icons.notifications_outlined
              : Icons.notifications_off_outlined,
        ),
        onPressed: state.onToggleMute,
      ),
      IconButton(
        visualDensity: density,
        tooltip: strings.t(
          state.anyUnread ? 'chat.markRead' : 'chat.markUnread',
        ),
        icon: Icon(
          state.anyUnread
              ? Icons.mark_chat_read_outlined
              : Icons.mark_chat_unread_outlined,
        ),
        onPressed: state.onToggleRead,
      ),
      IconButton(
        visualDensity: density,
        tooltip: strings.t('chat.hide'),
        icon: const Icon(Icons.visibility_off_outlined),
        onPressed: state.onHide,
      ),
      PopupMenuButton<String>(
        tooltip: strings.t('settings.more'),
        icon: const Icon(Icons.more_vert),
        onSelected: (value) {
          if (value == 'select_all') state.onSelectAll();
        },
        itemBuilder: (_) => [
          PopupMenuItem<String>(
            value: 'select_all',
            enabled: state.count < state.totalCount,
            child: Text(strings.t('settings.selectAll')),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final bg = backgroundColor ?? scheme.surfaceContainerHigh;

    if (asAppBar && miuix) {
      return MicaMiuixSmallAppBar(
        key: const ValueKey('chat-selection-appbar'),
        title: '${state.count}',
        navigationIcon: MicaMiuixIconButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(Icons.close_rounded),
          onPressed: state.onClose,
        ),
        actions: _buildActions(context, dense: true),
      );
    }

    if (asAppBar && glass) {
      return buildMicaGlassAppBar(
        key: const ValueKey('chat-selection-appbar'),
        centerTitle: false,
        leading: MicaGlassNavButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(CupertinoIcons.xmark),
          onPressed: state.onClose,
        ),
        title: Text(
          '${state.count}',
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
        key: const ValueKey('chat-selection-appbar'),
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: strings.t('settings.cancel'),
          icon: const Icon(Icons.close),
          onPressed: state.onClose,
        ),
        titleSpacing: 4,
        title: Text(
          '${state.count}',
          style: Theme.of(
            context,
          ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
        actions: _buildActions(context),
      );
    }

    if (compact) {
      return Material(
        key: const ValueKey('chat-selection-bar-compact'),
        color: bg,
        child: SizedBox(
          height: height,
          child: Center(
            child: IconButton(
              tooltip: strings.t('settings.cancel'),
              icon: Badge(
                label: Text('${state.count}'),
                child: const Icon(Icons.close),
              ),
              onPressed: state.onClose,
            ),
          ),
        ),
      );
    }

    return Material(
      key: const ValueKey('chat-selection-bar'),
      color: bg,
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
                onPressed: state.onClose,
              ),
              Text(
                '${state.count}',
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

/// Disposal-aware [ValueNotifier] for [ChatSelectionBarState] so a tearing-down
/// [ChatListScreen] never mutates an already-disposed parent notifier.
class ChatSelectionNotifier extends ValueNotifier<ChatSelectionBarState?> {
  bool _disposed = false;
  bool get isDisposed => _disposed;

  ChatSelectionNotifier([super.value]);

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The chat list: loads `GET /api/chats` and shows loading/empty/error/loaded
/// states with pull-to-refresh. Material 3 list rows (no iMessage styling).
/// Selection is delegated to [onOpen] so the same widget works single-pane
/// (push a thread) and two-pane (select into the detail pane).
class ChatListScreen extends StatefulWidget {
  final void Function(MergedChat merged)? onOpen;
  final void Function(MergedChat merged, String? initialRouteGuid)? onOpenRoute;
  final ValueChanged<List<MergedChat>>? onChatsChanged;
  final ValueListenable<int>? searchRequests;
  final ChatSelectionNotifier? selectionBar;
  final bool compact;
  final bool sidebar;

  const ChatListScreen({
    super.key,
    this.onOpen,
    this.onOpenRoute,
    this.onChatsChanged,
    this.searchRequests,
    this.selectionBar,
    this.compact = false,
    this.sidebar = false,
  }) : assert(onOpen != null || onOpenRoute != null);

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  late final ChatListController _controller;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  String _query = '';
  bool _searchOpen = false;
  bool _selectMode = false;
  final Set<String> _selectedKeys = <String>{};
  List<MergedChat> _latestMerged = const [];
  Timer? _autoRefresh;
  String _registeredShareTargetsKey = '';
  String? _lastLinuxTitle;
  final _scroll = ScrollController();
  late final ScrollCaptureRegistration _scrollCapture;

  @override
  void initState() {
    super.initState();
    _scrollCapture = ScrollCaptureService.register(_scroll);
    final app = context.read<AppController>();
    _controller = ChatListController(app);
    _controller.includeDebug =
        app.developerModeEnabled &&
        context.read<MessageDisplayController>().prefs.showDebugChats;
    _controller.startRealtime(triggerCatchUp: false);
    widget.searchRequests?.addListener(_openSearch);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        _controller.load().whenComplete(() {
          if (mounted) unawaited(app.catchUp(reason: 'chat-list'));
        }),
      );
    });
    // C45: a once-a-minute heartbeat — keeps the relative timestamps ("now" →
    // "1m" → "2h") current as time passes, and silently re-pulls the chat list
    // so the unread dot stays correct even if a realtime/WS event was missed
    // (the dot is derived from server data + the read watermark). This is the
    // phone safety net: WS can drop on mobile, but a refresh restores the dot.
    _autoRefresh = Timer.periodic(
      const Duration(seconds: 60),
      (_) => _heartbeat(),
    );
  }

  void _heartbeat() {
    if (!mounted) return;
    setState(() {}); // re-render relative timestamps even when offline
    final app = context.read<AppController>();
    if (app.isForeground && app.api != null) {
      unawaited(_controller.load(showSpinner: false));
    }
  }

  @override
  void didUpdateWidget(covariant ChatListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.searchRequests != widget.searchRequests) {
      oldWidget.searchRequests?.removeListener(_openSearch);
      widget.searchRequests?.addListener(_openSearch);
    }
    if (oldWidget.selectionBar != widget.selectionBar) {
      final prev = oldWidget.selectionBar;
      if (prev != null && !prev.isDisposed && prev.value != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!prev.isDisposed) prev.value = null;
        });
      }
    }
    if (!oldWidget.compact && widget.compact) {
      _searchCtrl.clear();
      _searchFocus.unfocus();
      _query = '';
      _searchOpen = false;
    }
  }

  @override
  void dispose() {
    final bar = widget.selectionBar;
    if (bar != null && !bar.isDisposed && bar.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!bar.isDisposed) bar.value = null;
      });
    }
    _autoRefresh?.cancel();
    widget.searchRequests?.removeListener(_openSearch);
    _scrollCapture.dispose();
    _scroll.dispose();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _openSearch() {
    if (!mounted) return;
    if (widget.compact) return;
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchCtrl.clear();
    _searchFocus.unfocus();
    setState(() {
      _query = '';
      _searchOpen = false;
    });
  }

  // --- Multi-select (Google Messages / Material 3) ---------------------------

  void _enterSelectMode(MergedChat chat) {
    if (!isLinuxDesktop) HapticFeedback.selectionClick();
    setState(() {
      _selectMode = true;
      _selectedKeys.add(chat.key);
    });
    _syncExternalSelectionBar(immediate: true);
  }

  void _toggleSelected(MergedChat chat) {
    if (!isLinuxDesktop) HapticFeedback.selectionClick();
    setState(() {
      if (!_selectedKeys.add(chat.key)) {
        _selectedKeys.remove(chat.key);
      }
      if (_selectedKeys.isEmpty) {
        _selectMode = false;
      }
    });
    _syncExternalSelectionBar(immediate: true);
  }

  void _exitSelectMode() {
    if (!_selectMode && _selectedKeys.isEmpty) return;
    setState(() {
      _selectMode = false;
      _selectedKeys.clear();
    });
    _syncExternalSelectionBar(immediate: true);
  }

  void _selectAllVisible() {
    if (_latestMerged.isEmpty) return;
    setState(() {
      _selectMode = true;
      for (final m in _latestMerged) {
        _selectedKeys.add(m.key);
      }
    });
    _syncExternalSelectionBar(immediate: true);
  }

  ChatSelectionBarState? _computeSelectionBarState(
    List<MergedChat> merged,
    AppController app,
  ) {
    if (!_selectMode || _selectedKeys.isEmpty) return null;
    final selected = merged
        .where((m) => _selectedKeys.contains(m.key))
        .toList(growable: false);
    if (selected.isEmpty) return null;
    final allPinned = selected.every((m) => m.primary.isPinned);
    final allMuted = selected.every(
      (m) => app.areChatsMuted(m.routes.map((r) => r.guid)),
    );
    final anyUnread = selected.any((m) => m.hasUnread);
    return ChatSelectionBarState(
      count: selected.length,
      totalCount: merged.length,
      allPinned: allPinned,
      allMuted: allMuted,
      anyUnread: anyUnread,
      onClose: _exitSelectMode,
      onTogglePin: () => unawaited(_batchSetPinned(selected, !allPinned)),
      onToggleMute: () => unawaited(_batchSetMuted(selected, !allMuted)),
      onToggleRead: () => unawaited(_batchSetRead(selected, anyUnread)),
      onHide: () => unawaited(_hideManyWithUndo(selected)),
      onSelectAll: _selectAllVisible,
    );
  }

  void _syncExternalSelectionBar({
    List<MergedChat>? merged,
    bool immediate = false,
  }) {
    final notifier = widget.selectionBar;
    if (notifier == null || !mounted) return;
    final list = merged ?? _latestMerged;
    final next = _computeSelectionBarState(list, _controller.app);
    final current = notifier.value;
    if (next == null && current == null) return;
    if (next != null && next.sameSummary(current)) {
      // Refresh callbacks when immediate (e.g. selection changed with same summary).
      if (!immediate) return;
    }
    if (immediate) {
      notifier.value = next;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        notifier.value = _computeSelectionBarState(
          _latestMerged,
          _controller.app,
        );
      });
    }
  }

  Future<void> _batchSetPinned(List<MergedChat> chats, bool pinned) async {
    final guids = [
      for (final c in chats) ...c.routes.map((r) => r.guid),
    ];
    _exitSelectMode();
    if (guids.isEmpty) return;
    try {
      await _controller.setPinned(guids, pinned);
    } catch (_) {
      if (mounted && !_controller.app.tokenRejected.value) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('common.notConnectedServer'),
          kind: TopBannerKind.error,
        );
      }
    }
  }

  Future<void> _batchSetMuted(List<MergedChat> chats, bool muted) async {
    final guids = [
      for (final c in chats) ...c.routes.map((r) => r.guid),
    ];
    _exitSelectMode();
    if (guids.isEmpty) return;
    try {
      await _controller.app.setChatsMuted(guids, muted);
    } catch (_) {
      if (mounted && !_controller.app.tokenRejected.value) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('common.notConnectedServer'),
          kind: TopBannerKind.error,
        );
      }
    }
  }

  Future<void> _batchSetRead(List<MergedChat> chats, bool markRead) async {
    final guids = [
      for (final c in chats) ...c.routes.map((r) => r.guid),
    ];
    _exitSelectMode();
    if (guids.isEmpty) return;
    if (markRead) {
      await _markRoutesRead(guids);
    } else {
      try {
        await _controller.markRoutesUnread(guids);
      } catch (_) {
        if (mounted && !_controller.app.tokenRejected.value) {
          TopBanner.show(
            context,
            MicaLocalizations.of(context).t('common.notConnectedServer'),
            kind: TopBannerKind.error,
          );
        }
      }
    }
  }

  Future<void> _hideManyWithUndo(List<MergedChat> chats) async {
    if (chats.isEmpty) return;
    final guids = [
      for (final c in chats) ...c.routes.map((r) => r.guid),
    ];
    final chatCount = chats.length;
    _exitSelectMode();
    if (!isLinuxDesktop) HapticFeedback.selectionClick();
    try {
      await _controller.setChatsHidden(guids, true);
    } catch (_) {
      if (mounted && !_controller.app.tokenRejected.value) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('common.notConnectedServer'),
        );
      }
      return;
    }
    if (!mounted || _controller.app.tokenRejected.value) return;
    final strings = MicaLocalizations.of(context);
    final app = _controller.app;
    final profile = app.profile;
    final message = chatCount == 1
        ? strings.t('chat.hiddenContact')
        : strings
              .t('chat.hiddenContactsCount')
              .replaceAll('{count}', '$chatCount');
    final notice = TopBanner.show(
      context,
      message,
      duration: const Duration(seconds: 5),
      actionLabel: strings.t('chat.undoHide'),
      onAction: () async {
        if (!app.tokenRejected.value && identical(app.profile, profile)) {
          await app.chatPreferences.setHidden(
            guids,
            false,
            syncImmediately: false,
          );
        }
      },
    );
    unawaited(
      notice.then((_) async {
        if (!app.tokenRejected.value && identical(app.profile, profile)) {
          await app.chatPreferences.sync();
        }
      }),
    );
  }

  void _handleRowTap(MergedChat m) {
    if (_selectMode) {
      _toggleSelected(m);
      return;
    }
    if (isLinuxDesktop) {
      final keys = HardwareKeyboard.instance;
      if (keys.isControlPressed || keys.isMetaPressed) {
        _enterSelectMode(m);
        return;
      }
    }
    _openMerged(m);
  }

  // C22: if a notification tap requested a chat GUID, open the matching merged
  // conversation once and clear the request. Done after the frame so it doesn't
  // navigate during build.
  void _maybeOpenPendingChat(List<MergedChat> merged) {
    final app = context.read<AppController>();
    final guid = app.pendingOpenChat.value;
    if (guid == null || guid.isEmpty) return;
    MergedChat? match;
    for (final m in merged) {
      if (m.routes.any((r) => r.guid == guid)) {
        match = m;
        break;
      }
    }
    if (match == null) return;
    final target = match;
    app.clearPendingOpenChat();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openMerged(target, initialRouteGuid: guid);
    });
  }

  void _registerShareTargets(
    List<MergedChat> merged,
    ContactsService contacts,
  ) {
    final app = context.read<AppController>();
    final targets = merged
        .take(8)
        .map((m) {
          return (
            guid: m.primary.guid,
            title: m.primary.displayTitle(resolveName: contacts.displayNameFor),
            avatarKey: m.localCustomizationKey,
            customAvatarPath: app.customAvatarPathFor(m.localCustomizationKey),
            handle: m.primary.isGroup ? null : m.primary.chatIdentifier,
          );
        })
        .toList(growable: false);
    final key = targets
        .map(
          (t) => '${t.guid}\u0000${t.title}\u0000${t.customAvatarPath ?? ''}',
        )
        .join('\u0001');
    if (key == _registeredShareTargetsKey) return;
    _registeredShareTargetsKey = key;
    unawaited(() async {
      final enriched = <({String guid, String title, String? avatarPath})>[];
      for (final target in targets) {
        enriched.add((
          guid: target.guid,
          title: target.title,
          avatarPath: await app.shareTargetAvatarPath(
            customizationKey: target.avatarKey,
            handle: target.handle,
            title: target.title,
          ),
        ));
      }
      await IncomingShareService.registerShareTargets(enriched);
    }());
  }

  Future<void> _markRoutesRead(Iterable<String> guids) async {
    try {
      await _controller.markRoutesRead(guids);
    } catch (_) {
      if (mounted && !_controller.app.tokenRejected.value) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('common.notConnectedServer'),
          kind: TopBannerKind.error,
        );
      }
    }
  }

  void _openMerged(MergedChat merged, {String? initialRouteGuid}) {
    final app = _controller.app;
    final activeRoute =
        initialRouteGuid != null && initialRouteGuid.trim().isNotEmpty
        ? merged.routes.where((r) => r.guid == initialRouteGuid).firstOrNull ??
              merged.primary
        : merged.primary;
    final visibleRouteGuids = <String>{
      activeRoute.guid,
      if (activeRoute.service == ChatService.imessage &&
          app.isMergedDisplayEnabled(merged.localCustomizationKey))
        ...merged.routes
            .where((r) => r.service == ChatService.imessage)
            .map((r) => r.guid),
    };
    _markRoutesRead(visibleRouteGuids);
    final openRoute = widget.onOpenRoute;
    if (openRoute != null) {
      openRoute(merged, initialRouteGuid);
    } else {
      widget.onOpen!(merged);
    }
  }

  Future<void> _hideWithUndo(MergedChat chat) => _hideManyWithUndo([chat]);

  void _showChatMenu(
    BuildContext context,
    MergedChat m, {
    Offset? position,
  }) async {
    HapticFeedback.selectionClick();
    final strings = MicaLocalizations.of(context);
    final pinned = m.primary.isPinned;
    final guids = m.routes.map((r) => r.guid).toList();
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final anchor = position ?? overlay.localToGlobal(const Offset(40, 80));
    final action = isLinuxDesktop
        ? await showMenu<String>(
            context: context,
            position: RelativeRect.fromRect(
              Rect.fromLTWH(anchor.dx, anchor.dy, 1, 1),
              overlay.localToGlobal(Offset.zero) & overlay.size,
            ),
            items: [
              PopupMenuItem(
                value: m.hasUnread ? 'read' : 'unread',
                child: Text(
                  strings.t(m.hasUnread ? 'chat.markRead' : 'chat.markUnread'),
                ),
              ),
              PopupMenuItem(
                value: 'pin',
                child: Text(strings.t(pinned ? 'chat.unpin' : 'chat.pin')),
              ),
              PopupMenuItem(value: 'hide', child: Text(strings.t('chat.hide'))),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'select',
                child: Text(strings.t('settings.select')),
              ),
            ],
          )
        : await showAppBottomSheet<String>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: Icon(
                      m.hasUnread
                          ? Icons.mark_chat_read_outlined
                          : Icons.mark_chat_unread_outlined,
                    ),
                    title: Text(
                      strings.t(
                        m.hasUnread ? 'chat.markRead' : 'chat.markUnread',
                      ),
                    ),
                    onTap: () =>
                        Navigator.pop(ctx, m.hasUnread ? 'read' : 'unread'),
                  ),
                  ListTile(
                    leading: Icon(
                      pinned ? Icons.push_pin_outlined : Icons.push_pin,
                    ),
                    title: Text(strings.t(pinned ? 'chat.unpin' : 'chat.pin')),
                    onTap: () => Navigator.pop(ctx, 'pin'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.visibility_off_outlined),
                    title: Text(strings.t('chat.hide')),
                    onTap: () => Navigator.pop(ctx, 'hide'),
                  ),
                ],
              ),
            ),
          );
    if (!context.mounted) return;
    switch (action) {
      case 'read':
        await _markRoutesRead(guids);
        break;
      case 'unread':
        await _controller.markRoutesUnread(guids);
        break;
      case 'pin':
        await _controller.setPinned(guids, !pinned);
        break;
      case 'hide':
        await _hideWithUndo(m);
        break;
      case 'select':
        _enterSelectMode(m);
        break;
    }
  }

  List<ChatSummary> _filtered(
    List<ChatSummary> chats,
    ContactsService contacts,
  ) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return chats;
    return chats
        .where((c) {
          final name = c.displayTitle(resolveName: contacts.displayNameFor);
          final hay = [
            c.title,
            name,
            for (final participant in c.participants)
              contacts.displayNameFor(participant) ?? participant,
            c.chatIdentifier ?? '',
            c.service.label,
            c.lastMessagePreview ?? '',
          ].join(' ').toLowerCase();
          return hay.contains(q);
        })
        .toList(growable: false);
  }

  void _syncLinuxWindowTitle(List<MergedChat> merged, AppController app) {
    if (!isLinuxDesktop) return;
    var unread = 0;
    for (final item in merged) {
      if (app.areChatsMuted(item.routes.map((r) => r.guid))) {
        continue;
      }
      if (item.unreadCount > 0) {
        unread += item.unreadCount;
      } else if (item.hasUnread) {
        unread += 1;
      }
    }
    final title = unread > 0 ? '($unread) micaGO' : 'micaGO';
    if (title == _lastLinuxTitle) return;
    _lastLinuxTitle = title;
    unawaited(LinuxDesktop.setMainTitle(title).catchError((Object _) {}));
  }

  @override
  Widget build(BuildContext context) {
    // React to the "show debug chats" preference (only active in Developer mode).
    final devMode = context.select<AppController, bool>(
      (a) => a.developerModeEnabled,
    );
    _controller.setIncludeDebug(
      devMode && context.watch<MessageDisplayController>().prefs.showDebugChats,
    );
    final content = ListenableBuilder(
      listenable: Listenable.merge([
        _controller,
        context.read<AppController>().pendingOpenChat,
      ]),
      builder: (context, _) {
        switch (_controller.state) {
          case ChatListState.idle:
          case ChatListState.loading:
            return const Center(child: CircularProgressIndicator());
          case ChatListState.error:
            final strings = MicaLocalizations.of(context);
            return _ErrorState(
              message:
                  _controller.error ?? strings.t('common.failedToLoadChats'),
              onRetry: () => _controller.load(),
            );
          case ChatListState.empty:
            widget.onChatsChanged?.call(const []);
            _syncLinuxWindowTitle(const [], context.read<AppController>());
            return RefreshIndicator(
              notificationPredicate: (notification) =>
                  !isLinuxDesktop &&
                  defaultScrollNotificationPredicate(notification),
              onRefresh: () => _controller.load(showSpinner: false),
              child: const _EmptyState(),
            );
          case ChatListState.loaded:
            final contacts = context.watch<ContactsService>();
            final app = context.watch<AppController>();
            final chats = _filtered(_controller.chats, contacts);
            // C21: merge a contact's multiple chats (iMessage/SMS routes) into
            // one list entry. Client-side view only; real chat GUIDs are intact.
            final merged = mergeChatsByContact(chats, contacts.contactIdFor);
            _latestMerged = merged;
            widget.onChatsChanged?.call(merged);
            _syncLinuxWindowTitle(merged, app);
            if (_selectMode) {
              final visibleKeys = {for (final m in merged) m.key};
              _selectedKeys.removeWhere((k) => !visibleKeys.contains(k));
              if (_selectedKeys.isEmpty) {
                _selectMode = false;
              }
            }
            _syncExternalSelectionBar(merged: merged);
            final inlineSelectionBar = widget.selectionBar == null
                ? _computeSelectionBarState(merged, app)
                : null;
            _registerShareTargets(merged, contacts);
            // C22: a notification tap requested a specific chat — open it once
            // the list is loaded, then clear the request.
            _maybeOpenPendingChat(merged);
            final floatingGlassHeader =
                !widget.sidebar && maybeIsGlassTheme(context, listen: true);
            final searchVisible = _searchOpen && !widget.compact;
            return Column(
              children: [
                if (floatingGlassHeader &&
                    (searchVisible ||
                        (widget.selectionBar == null &&
                            inlineSelectionBar != null)))
                  SizedBox(height: micaGlassTopClearance(context, extra: 0)),
                if (widget.selectionBar == null)
                  _AnimatedSearchSlot(
                    visible: inlineSelectionBar != null,
                    child: inlineSelectionBar != null
                        ? ChatSelectionBar(
                            state: inlineSelectionBar,
                            compact: widget.compact,
                          )
                        : const SizedBox.shrink(),
                  ),
                _AnimatedSearchSlot(
                  visible: searchVisible,
                  child: _SearchField(
                    controller: _searchCtrl,
                    focusNode: _searchFocus,
                    onChanged: (v) => setState(() => _query = v),
                    onClose: _closeSearch,
                    onRefresh: isLinuxDesktop
                        ? () => _controller.load(showSpinner: false)
                        : null,
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    edgeOffset: floatingGlassHeader && !searchVisible
                        ? micaGlassTopClearance(context, extra: 0)
                        : 0,
                    notificationPredicate: (notification) =>
                        !isLinuxDesktop &&
                        !_selectMode &&
                        defaultScrollNotificationPredicate(notification),
                    onRefresh: () => _controller.load(showSpinner: false),
                    child: merged.isEmpty
                        ? _NoMatches(query: _query)
                        : ListView.separated(
                            controller: _scroll,
                            // A short list doesn't fill the screen, so it would not
                            // scroll and pull-to-refresh could never start.
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              12,
                              floatingGlassHeader
                                  ? (searchVisible
                                        ? 4
                                        : micaGlassTopClearance(
                                            context,
                                            extra: 4,
                                          ))
                                  : 12,
                              12,
                              MediaQuery.paddingOf(context).bottom + 8,
                            ),
                            itemCount: merged.length,
                            separatorBuilder: (_, _) => widget.compact
                                ? const SizedBox(height: 4)
                                : const SizedBox(height: 2),
                            itemBuilder: (context, i) {
                              final m = merged[i];
                              final selected =
                                  _selectMode && _selectedKeys.contains(m.key);
                              if (isLinuxDesktop) {
                                return LinuxContextActions(
                                  onOpen: (position) => _showChatMenu(
                                    context,
                                    m,
                                    position: position,
                                  ),
                                  child: widget.compact
                                      ? _ChatRailRow(
                                          merged: m,
                                          selected: selected,
                                          selectMode: _selectMode,
                                          onTap: () => _handleRowTap(m),
                                        )
                                      : _ChatRow(
                                          merged: m,
                                          sidebar: widget.sidebar,
                                          selected: selected,
                                          selectMode: _selectMode,
                                          onTap: () => _handleRowTap(m),
                                        ),
                                );
                              }
                              if (widget.compact) {
                                return _ChatRailRow(
                                  merged: m,
                                  selected: selected,
                                  selectMode: _selectMode,
                                  onTap: () => _handleRowTap(m),
                                  onLongPress: () => _selectMode
                                      ? _toggleSelected(m)
                                      : _enterSelectMode(m),
                                );
                              }
                              return Dismissible(
                                key: ValueKey('chat-${m.key}'),
                                direction: _selectMode
                                    ? DismissDirection.none
                                    : DismissDirection.horizontal,
                                dismissThresholds: const {
                                  DismissDirection.startToEnd: 0.48,
                                  DismissDirection.endToStart: 0.48,
                                },
                                background: _SwipeBg(
                                  alignment: Alignment.centerLeft,
                                  color: Theme.of(context).colorScheme.primary,
                                  icon: Icons.mark_chat_read_outlined,
                                  label: MicaLocalizations.of(
                                    context,
                                  ).t('chat.markRead'),
                                ),
                                secondaryBackground: _SwipeBg(
                                  alignment: Alignment.centerRight,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.secondary,
                                  icon: Icons.visibility_off_outlined,
                                  label: MicaLocalizations.of(
                                    context,
                                  ).t('chat.hide'),
                                ),
                                confirmDismiss: (direction) async {
                                  if (direction ==
                                      DismissDirection.startToEnd) {
                                    await _markRoutesRead(
                                      m.routes.map((r) => r.guid),
                                    );
                                  } else {
                                    await _hideWithUndo(m);
                                  }
                                  return false;
                                },
                                child: _ChatRow(
                                  merged: m,
                                  sidebar: widget.sidebar,
                                  selected: selected,
                                  selectMode: _selectMode,
                                  onTap: () => _handleRowTap(m),
                                  onLongPress: () => _selectMode
                                      ? _toggleSelected(m)
                                      : _enterSelectMode(m),
                                  onDismissUnread: () => _markRoutesRead(
                                    m.routes.map((r) => r.guid),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ),
              ],
            );
        }
      },
    );
    final guarded = PopScope(
      canPop: !_selectMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectMode) _exitSelectMode();
      },
      child: content,
    );
    if (!isLinuxDesktop) return guarded;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _openSearch,
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_selectMode) {
            _exitSelectMode();
          } else {
            _closeSearch();
          }
        },
        const SingleActivator(LogicalKeyboardKey.f5): () =>
            _controller.load(showSpinner: false),
      },
      child: guarded,
    );
  }
}

class _AnimatedSearchSlot extends StatelessWidget {
  final bool visible;
  final Widget child;

  const _AnimatedSearchSlot({required this.visible, required this.child});

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        reverseDuration: const Duration(milliseconds: 160),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        transitionBuilder: (child, animation) {
          return SizeTransition(
            sizeFactor: animation,
            alignment: AlignmentDirectional.topStart,
            child: FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, -0.18),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
          );
        },
        child: visible
            ? KeyedSubtree(key: const ValueKey('search-open'), child: child)
            : const SizedBox(key: ValueKey('search-closed'), height: 0),
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;
  final VoidCallback? onRefresh;
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClose,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    if (maybeIsMiuixTheme(context, listen: true)) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Row(
          children: [
            Expanded(
              child: MicaMiuixSearchField(
                controller: controller,
                hint: strings.t('chat.searchChats'),
                onChanged: onChanged,
              ),
            ),
            const SizedBox(width: 6),
            if (onRefresh != null)
              MicaMiuixIconButton(
                icon: const Icon(Icons.refresh_rounded),
                tooltip: strings.t('common.refresh'),
                onPressed: onRefresh,
              ),
            MicaMiuixIconButton(
              icon: const Icon(Icons.close_rounded),
              tooltip: strings.t('settings.cancel'),
              onPressed: onClose,
            ),
          ],
        ),
      );
    }
    if (maybeIsGlassTheme(context, listen: true)) {
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
        child: GlassSearchBar(
          controller: controller,
          focusNode: focusNode,
          placeholder: strings.t('chat.searchChats'),
          onChanged: onChanged,
          showsCancelButton: true,
          cancelButtonAlwaysVisible: true,
          onCancel: onClose,
          useOwnLayer: true,
          quality: maybeGlassQuality(context, listen: true),
          searchIconColor: scheme.onSurfaceVariant,
          clearIconColor: scheme.onSurfaceVariant,
          cancelButtonColor: scheme.onSurface,
          textStyle: TextStyle(color: scheme.onSurface, fontSize: 15),
          placeholderStyle: TextStyle(
            color: scheme.onSurfaceVariant,
            fontSize: 15,
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
      child: SearchBar(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        hintText: strings.t('chat.searchChats'),
        leading: const Icon(Icons.search),
        trailing: [
          if (onRefresh != null)
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: strings.t('common.refresh'),
              onPressed: onRefresh,
            ),
          IconButton(
            icon: const Icon(Icons.close),
            onPressed: onClose,
            tooltip: isLinuxDesktop
                ? MaterialLocalizations.of(context).deleteButtonTooltip
                : null,
          ),
        ],
        elevation: const WidgetStatePropertyAll(0),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
      ),
    );
  }
}

class _ChatRailRow extends StatelessWidget {
  final MergedChat merged;
  final bool selected;
  final bool selectMode;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ChatRailRow({
    required this.merged,
    this.selected = false,
    this.selectMode = false,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chat = merged.primary;
    final contacts = context.watch<ContactsService>();
    final (:customAvatarPath, :muted) = context.select<
        AppController,
        ({String? customAvatarPath, bool muted})
    >(
      (app) => (
        customAvatarPath: app.customAvatarPathFor(merged.localCustomizationKey),
        muted: app.areChatsMuted(merged.routes.map((r) => r.guid)),
      ),
    );
    final title = chat.displayTitle(resolveName: contacts.displayNameFor);
    final testAvatarAsset = context.read<AppController>().isTestContactChat(
          chat.guid,
        )
        ? AppController.testContactAvatarAsset
        : null;
    final unreadCount = merged.unreadCount;
    final hasUnread = merged.hasUnread;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: selected
            ? scheme.secondaryContainer
            : hasUnread && !muted
            ? scheme.primaryContainer.withValues(alpha: 0.65)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            height: 60,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => ScaleTransition(
                    scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: selected
                      ? CircleAvatar(
                          key: const ValueKey('selected-check'),
                          radius: 22,
                          backgroundColor: scheme.primary,
                          child: Icon(
                            Icons.check_rounded,
                            color: scheme.onPrimary,
                            size: 22,
                          ),
                        )
                      : HandleAvatar(
                          key: const ValueKey('avatar'),
                          title: title,
                          handle: chat.isGroup ? null : chat.chatIdentifier,
                          participantHandles: chat.participants,
                          isGroup: chat.isGroup,
                          radius: 22,
                          localAvatarPath: customAvatarPath,
                          assetAvatarPath: testAvatarAsset,
                        ),
                ),
                if (hasUnread && !selected)
                  Positioned(
                    top: 9,
                    right: 11,
                    child: muted || unreadCount <= 9
                        ? Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: scheme.surface,
                                width: 2,
                              ),
                            ),
                          )
                        : _UnreadCountPill(count: unreadCount),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NoMatches extends StatelessWidget {
  final String query;
  const _NoMatches({required this.query});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.2),
        const Icon(Icons.search_off, size: 48),
        const SizedBox(height: 12),
        Center(
          child: Text(
            strings.t('chat.noChatMatches').replaceAll('{query}', query),
          ),
        ),
      ],
    );
  }
}

class _ChatRow extends StatelessWidget {
  final MergedChat merged;
  final bool sidebar;
  final bool selected;
  final bool selectMode;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDismissUnread;

  const _ChatRow({
    required this.merged,
    required this.onTap,
    this.sidebar = false,
    this.selected = false,
    this.selectMode = false,
    this.onLongPress,
    this.onDismissUnread,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chat = merged.primary;
    final unreadCount = merged.unreadCount;
    // C43: the dot is the watermark-derived state; the count is just the number.
    final hasUnread = merged.hasUnread;
    // Prefer a local contact name (1:1) when contacts matching is enabled.
    final contacts = context.watch<ContactsService>();
    final (:customAvatarPath, :muted) = context.select<
        AppController,
        ({String? customAvatarPath, bool muted})
    >(
      (app) => (
        customAvatarPath: app.customAvatarPathFor(merged.localCustomizationKey),
        muted: app.areChatsMuted(merged.routes.map((r) => r.guid)),
      ),
    );
    final title = chat.displayTitle(resolveName: contacts.displayNameFor);
    final testAvatarAsset = context.read<AppController>().isTestContactChat(
          chat.guid,
        )
        ? AppController.testContactAvatarAsset
        : null;
    final miuix = maybeIsMiuixTheme(context, listen: true);
    final miuixColors = miuix ? MiuixTheme.of(context).colors : null;
    final loudUnread = !selected && hasUnread && !muted;
    final rowColor = selected
        ? (miuix ? miuixColors!.tertiaryContainer : scheme.secondaryContainer)
        : loudUnread
        ? scheme.primary
        : miuix
        ? miuixColors!.surfaceContainer
        : Colors.transparent;
    final onUnread = scheme.onPrimary;
    final primaryTextColor = selected
        ? (miuix
              ? miuixColors!.onTertiaryContainer
              : scheme.onSecondaryContainer)
        : loudUnread
        ? onUnread
        : scheme.onSurface;
    final secondaryTextColor = selected
        ? (miuix
              ? miuixColors!.onTertiaryContainer.withValues(alpha: 0.78)
              : scheme.onSecondaryContainer.withValues(alpha: 0.78))
        : loudUnread
        ? onUnread.withValues(alpha: 0.78)
        : scheme.onSurfaceVariant;
    final horizontalMargin = 0.0;
    final verticalMargin = sidebar
        ? 5.0
        : miuix
        ? 4.0
        : 2.0;
    final horizontalPadding = sidebar ? 16.0 : 14.0;
    final verticalPadding = sidebar ? 12.0 : 10.0;
    final minHeight = sidebar ? 84.0 : 72.0;
    final avatarRadius = sidebar ? 24.0 : 25.0;
    final rowRadius = miuix ? 16.0 : 24.0;
    // C44: a custom row (not ListTile) — ListTile rejects a trailing wider than
    // the tile, which the draggable badge could trip and white-screen the page.
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalMargin,
        vertical: verticalMargin,
      ),
      child: Material(
        key: ValueKey('chat-row-${merged.key}'),
        color: rowColor,
        shape: miuix
            ? const MiuixSquircleBorder(cornerRadius: 16)
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(rowRadius),
              ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(rowRadius),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: horizontalPadding,
                vertical: verticalPadding,
              ),
              child: Row(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) => ScaleTransition(
                      scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                      child: FadeTransition(opacity: anim, child: child),
                    ),
                    child: selected
                        ? CircleAvatar(
                            key: const ValueKey('selected-check'),
                            radius: avatarRadius,
                            backgroundColor: scheme.primary,
                            child: Icon(
                              Icons.check_rounded,
                              color: scheme.onPrimary,
                              size: 24,
                            ),
                          )
                        : HandleAvatar(
                            key: const ValueKey('avatar'),
                            title: title,
                            handle: chat.isGroup ? null : chat.chatIdentifier,
                            participantHandles: chat.participants,
                            isGroup: chat.isGroup,
                            radius: avatarRadius,
                            localAvatarPath: customAvatarPath,
                            assetAvatarPath: testAvatarAsset,
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: EmojiText(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: primaryTextColor,
                                  fontWeight: hasUnread
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                            // C21: route count (iMessage + SMS, etc.).
                            if (merged.isMerged) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.merge_type,
                                size: 13,
                                color: secondaryTextColor,
                              ),
                            ],
                            if (muted) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.notifications_off_outlined,
                                size: 14,
                                color: secondaryTextColor,
                              ),
                            ],
                            if (chat.isArchived) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.archive_outlined,
                                size: 14,
                                color: secondaryTextColor,
                              ),
                            ],
                            if (chat.isPinned) ...[
                              const SizedBox(width: 6),
                              Icon(
                                Icons.push_pin,
                                size: 13,
                                color: secondaryTextColor,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        EmojiText(
                          _subtitle(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: secondaryTextColor),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _trailing(
                    context,
                    hasUnread,
                    unreadCount,
                    unreadForeground: selected
                        ? scheme.onSecondaryContainer
                        : onUnread,
                    muted: muted,
                    selected: selected,
                    selectMode: selectMode,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _subtitle() {
    final preview = chatListPreviewText(
      merged.lastMessagePreview,
      hasMessage: merged.lastMessageAt != null,
    );
    if (preview.isNotEmpty) return preview;
    final chat = merged.primary;
    // For a merged contact, label the available routes (e.g. "iMessage · SMS");
    // otherwise the single service label. Server-authoritative, never guessed.
    final parts = <String>[
      if (merged.isMerged)
        merged.routes
            .map((r) => r.service)
            .where((s) => s != ChatService.unknown)
            .map((s) => s.label)
            .toSet()
            .join(' · ')
      else if (chat.service != ChatService.unknown)
        chat.service.label,
      if (chat.isGroup) MicaLocalizations.current.t('chat.group'),
    ].where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty && chat.chatIdentifier != null) {
      return chat.chatIdentifier!;
    }
    return parts.join(' · ');
  }

  Widget _trailing(
    BuildContext context,
    bool hasUnread,
    int unreadCount, {
    required Color unreadForeground,
    required bool muted,
    required bool selected,
    required bool selectMode,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final time = merged.lastMessageAt;
    if (time == null && !hasUnread) return const SizedBox.shrink();
    final textTheme = Theme.of(context).textTheme;
    // Badge is draggable: flick it away to mark the chat read (C43). Keep the
    // wrapper present in selectMode/Linux with gestures disabled so toggling
    // selection never shifts row height or trailing width.
    final badge = hasUnread
        ? _DraggableUnreadBadge(
            enabled: !isLinuxDesktop && !selectMode,
            onDismiss: onDismissUnread ?? () {},
            child: muted || unreadCount <= 0
                ? const _UnreadDot()
                : _UnreadCountPill(count: unreadCount),
          )
        : null;
    // C45: time on top, badge below, centered on a single vertical line so the
    // badge sits directly under the timestamp.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (time != null)
          Text(
            _formatTime(context, time),
            style: textTheme.bodySmall?.copyWith(
              color: selected
                  ? scheme.onSecondaryContainer.withValues(alpha: 0.85)
                  : hasUnread && !muted
                  ? unreadForeground
                  : scheme.onSurfaceVariant,
              fontWeight: hasUnread ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        if (badge != null) ...[const SizedBox(height: 3), badge],
      ],
    );
  }

  // C46: the last-message timestamp, the way phones show it:
  //   • under 1 min     → "now"
  //   • under 1 hour    → "5m" (relative)
  //   • same day        → clock time, 12h/24h per the system setting (e.g. 06:06)
  //   • within 7 days   → weekday in the app's language (e.g. Monday / 星期一)
  //   • older           → numeric date in the app's locale (e.g. 12/06/2026)
  String _formatTime(BuildContext context, int unixMs) {
    // C65: pass the full language tag — the relative buckets need the script
    // (分钟 vs 分鐘); intl date symbols resolve from the tag the same way.
    return chatTimestampLabel(
      DateTime.fromMillisecondsSinceEpoch(unixMs),
      now: DateTime.now(),
      use24h: MediaQuery.maybeOf(context)?.alwaysUse24HourFormat ?? false,
      locale: Localizations.localeOf(context).toLanguageTag(),
    );
  }
}

class _SwipeBg extends StatelessWidget {
  final Alignment alignment;
  final Color color;
  final IconData icon;
  final String label;
  const _SwipeBg({
    required this.alignment,
    required this.color,
    required this.icon,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final left = alignment == Alignment.centerLeft;
    return Container(
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(24),
      ),
      alignment: alignment,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (left) Icon(icon, color: Colors.white),
          if (left) const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (!left) const SizedBox(width: 8),
          if (!left) Icon(icon, color: Colors.white),
        ],
      ),
    );
  }
}

/// Red number pill (white digits). Shown when hasUnread && unreadCount > 0.
class _UnreadCountPill extends StatelessWidget {
  final int count;

  const _UnreadCountPill({required this.count});

  @override
  Widget build(BuildContext context) {
    final label = count > 9999 ? '9999+' : '$count';
    return Container(
      constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: 6),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFFF3B30), // iOS-style red badge
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w700,
          fontSize: 12,
          height: 1.1,
        ),
      ),
    );
  }
}

/// Plain unread dot (no number) in the theme's accent color. Shown when
/// hasUnread is true but there is no tracked count (notifications were off).
class _UnreadDot extends StatelessWidget {
  const _UnreadDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// Makes its [child] badge draggable, iOS-/Telegram-style: long-press to grab,
/// pull it away (it stretches/scales with the pull), and on release past the
/// threshold it plays a pop-and-fade dismiss (marks the chat read); under the
/// threshold it springs back. Dragging never opens the chat.
class _DraggableUnreadBadge extends StatefulWidget {
  final Widget child;
  final VoidCallback onDismiss;
  final bool enabled;
  const _DraggableUnreadBadge({
    required this.child,
    required this.onDismiss,
    this.enabled = true,
  });

  @override
  State<_DraggableUnreadBadge> createState() => _DraggableUnreadBadgeState();
}

class _DraggableUnreadBadgeState extends State<_DraggableUnreadBadge>
    with TickerProviderStateMixin {
  // Release past this distance to dismiss; under it, spring back.
  static const double _threshold = 44;

  Offset _drag = Offset.zero;
  bool _dragging = false;
  bool _dismissing = false;
  bool _pastThreshold = false;

  // Eager (not lazy `late = …`): a lazy field first built inside dispose()
  // touches an inherited widget on a deactivated element and crashes (C44).
  late final AnimationController _spring;
  late final AnimationController _pop;

  @override
  void initState() {
    super.initState();
    _spring = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _pop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
  }

  @override
  void dispose() {
    _spring.dispose();
    _pop.dispose();
    super.dispose();
  }

  /// Grows the badge as it is pulled — ~1.0 at rest up to ~1.35 at the threshold.
  double get _dragScale {
    final t = (_drag.distance / _threshold).clamp(0.0, 1.0);
    return 1.0 + 0.35 * Curves.easeOut.transform(t);
  }

  void _springBack() {
    final from = _drag;
    final anim = Tween<Offset>(
      begin: from,
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _spring, curve: Curves.elasticOut));
    void tick() => setState(() => _drag = anim.value);
    anim.addListener(tick);
    _spring.forward(from: 0).whenComplete(() => anim.removeListener(tick));
  }

  void _beginDismiss() {
    HapticFeedback.mediumImpact();
    setState(() => _dismissing = true);
    _pop.forward(from: 0).whenComplete(() {
      if (mounted) widget.onDismiss(); // parent rebuild then drops the badge
    });
  }

  @override
  Widget build(BuildContext context) {
    // Fixed minimum hit box fits inside the 72dp row without stretching it.
    final badge = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 24, minHeight: 26),
      child: Center(widthFactor: 1, heightFactor: 1, child: widget.child),
    );
    if (!widget.enabled) return badge;

    // Pop-and-fade: keep flinging in the drag direction, scale up, fade out.
    if (_dismissing) {
      return AnimatedBuilder(
        animation: _pop,
        builder: (context, _) {
          final t = Curves.easeOut.transform(_pop.value);
          final dir = _drag.distance == 0
              ? Offset.zero
              : _drag / _drag.distance;
          final offset = _drag + dir * (30 * t);
          final scale = (_dragScale + 0.25) - 0.1 * t;
          return Opacity(
            opacity: 1 - t,
            child: Transform.translate(
              offset: offset,
              child: Transform.scale(scale: scale, child: badge),
            ),
          );
        },
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPressStart: (_) {
        _spring.stop();
        HapticFeedback.selectionClick();
        setState(() => _dragging = true);
      },
      onLongPressMoveUpdate: (d) {
        final past = d.localOffsetFromOrigin.distance > _threshold;
        if (past != _pastThreshold) {
          _pastThreshold = past;
          HapticFeedback.lightImpact(); // tick when crossing the dismiss line
        }
        setState(() => _drag = d.localOffsetFromOrigin);
      },
      onLongPressEnd: (_) {
        setState(() => _dragging = false);
        if (_drag.distance > _threshold) {
          _beginDismiss();
        } else {
          _springBack();
        }
        _pastThreshold = false;
      },
      child: Transform.translate(
        offset: _drag,
        child: Transform.scale(
          scale: _dragging ? _dragScale : 1.0,
          child: badge,
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(height: MediaQuery.of(context).size.height * 0.25),
        const Icon(Icons.chat_bubble_outline, size: 56),
        const SizedBox(height: 12),
        Center(child: Text(MicaLocalizations.of(context).t('chat.noChatsYet'))),
        const SizedBox(height: 4),
        Center(
          child: Text(
            MicaLocalizations.of(context).t('chat.pullToRefresh'),
            style: Theme.of(context).textTheme.bodySmall,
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
