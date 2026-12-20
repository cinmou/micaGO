import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/app_controller.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/theme_controller.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import 'chat_list_screen.dart';
import 'message_thread_screen.dart';
import 'models/merged_chat.dart';

/// Responsive Chats surface:
/// - **compact** (phone): single pane — tapping a chat pushes the thread.
/// - **wide** (tablet / desktop): two-pane — chat list on the left, the selected
///   thread on the right, with a clean empty state when nothing is selected.
///
/// The selected chat is held in state, so it survives rotation / window resize.
class ChatsPane extends StatefulWidget {
  final ValueListenable<int>? searchRequests;
  final ChatSelectionNotifier? selectionBar;
  final VoidCallback? onSearchRequested;
  final VoidCallback? onOpenSettings;

  const ChatsPane({
    super.key,
    this.searchRequests,
    this.selectionBar,
    this.onSearchRequested,
    this.onOpenSettings,
  });

  @override
  State<ChatsPane> createState() => _ChatsPaneState();
}

class _ChatsPaneState extends State<ChatsPane> {
  MergedChat? _selected;
  List<MergedChat> _visibleChats = const [];
  String? _selectedInitialRouteGuid;
  int _selectedOpenRequestId = 0;
  double _sidebarWidth = isLinuxDesktop ? 320 : _defaultSidebarWidth;
  bool _loadedSidebarWidth = false;
  bool _draggingSplitter = false;

  static const double _tabletBreakpoint = 840;
  static const double _collapsedSidebarWidth = 80;
  static const double _compactThreshold = 160;
  static const double _minExpandedSidebarWidth = 280;
  static const double _defaultSidebarWidth = 360;
  static const double _maxSidebarWidth = 480;
  double get _tabletHeaderHeight => isLinuxDesktop ? 56 : 72;
  String get _sidebarWidthKey =>
      isLinuxDesktop ? 'linux_sidebar_width' : 'tablet_sidebar_width';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loadedSidebarWidth) return;
    _loadedSidebarWidth = true;
    final cache = context.read<AppController>().cache;
    cache.readMetadata(_sidebarWidthKey).then((value) {
      if (!mounted || value == null) return;
      final parsed = double.tryParse(value);
      if (parsed == null) return;
      setState(() {
        _sidebarWidth = parsed.clamp(_collapsedSidebarWidth, _maxSidebarWidth);
      });
    });
  }

  bool get _compactSidebar => _sidebarWidth < _compactThreshold;

  void _updateSidebarWidth(double delta) {
    setState(() {
      _sidebarWidth = (_sidebarWidth + delta).clamp(
        _collapsedSidebarWidth,
        _maxSidebarWidth,
      );
    });
  }

  void _settleSidebarWidth() {
    final next = _sidebarWidth < _compactThreshold
        ? _collapsedSidebarWidth
        : _sidebarWidth.clamp(_minExpandedSidebarWidth, _maxSidebarWidth);
    setState(() {
      _draggingSplitter = false;
      _sidebarWidth = next;
    });
    context.read<AppController>().cache.writeMetadata(
      _sidebarWidthKey,
      next.toStringAsFixed(1),
    );
  }

  void _stepChat(int delta) {
    if (_visibleChats.isEmpty) return;
    final currentIndex = _selected == null
        ? -1
        : _visibleChats.indexWhere((c) => c.key == _selected!.key);
    final nextIndex = currentIndex < 0
        ? (delta > 0 ? 0 : _visibleChats.length - 1)
        : (currentIndex + delta).clamp(0, _visibleChats.length - 1);
    final next = _visibleChats[nextIndex];
    if (next.key != _selected?.key) {
      setState(() {
        _selected = next;
        _selectedInitialRouteGuid = null;
        _selectedOpenRequestId++;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    if (_selected?.routes.any(
          (route) => app.chatPreferences.isHidden(route.guid),
        ) ==
        true) {
      _selected = null;
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final tablet = constraints.maxWidth >= _tabletBreakpoint;

        if (!tablet) {
          return ChatListScreen(
            searchRequests: widget.searchRequests,
            selectionBar: widget.selectionBar,
            onOpenRoute: (merged, initialRouteGuid) =>
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => MessageThreadScreen(
                      merged: merged,
                      initialRouteGuid: initialRouteGuid,
                    ),
                  ),
                ),
          );
        }

        final scheme = Theme.of(context).colorScheme;
        final theme = context.watch<ThemeController>();
        final glass = theme.useLiquidGlass;
        final miuix = theme.useMiuix && !theme.useLinuxTheme;
        final neutralSurfaces =
            theme.useBlackWhite || theme.useLinuxTheme || miuix;
        final headerBg = glass
            ? liquidGlassHeaderColor(context)
            : neutralSurfaces
            ? scheme.surface
            : _chatsAccent1_100(scheme);
        final pageDecoration = glass
            ? liquidGlassPageDecoration(context)
            : BoxDecoration(
                color: neutralSurfaces
                    ? scheme.surface
                    : _chatsAccent1_50(scheme),
              );
        final compact = _compactSidebar;
        final splitView = Row(
          children: [
            AnimatedContainer(
              duration: _draggingSplitter
                  ? Duration.zero
                  : const Duration(milliseconds: 160),
              curve: Curves.easeOutCubic,
              width: _sidebarWidth,
              color: headerBg,
              child: Column(
                children: [
                  _TabletSidebarHeader(
                    compact: compact,
                    height: _tabletHeaderHeight,
                    selectionBar: widget.selectionBar,
                    onSearch: widget.onSearchRequested,
                    onSettings: widget.onOpenSettings,
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(24),
                      ),
                      child: DecoratedBox(
                        decoration: pageDecoration,
                        child: ChatListScreen(
                          searchRequests: compact
                              ? null
                              : widget.searchRequests,
                          selectionBar: widget.selectionBar,
                          compact: compact,
                          sidebar: true,
                          onChatsChanged: (chats) => _visibleChats = chats,
                          onOpenRoute: (merged, initialRouteGuid) => setState(() {
                            _selected = merged;
                            _selectedInitialRouteGuid = initialRouteGuid;
                            _selectedOpenRequestId++;
                          }),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _SplitHandle(
              dragging: _draggingSplitter,
              onDragStart: () => setState(() => _draggingSplitter = true),
              onDragUpdate: _updateSidebarWidth,
              onDragEnd: _settleSidebarWidth,
            ),
            Expanded(
              child: _selected == null
                  ? const _NoSelection()
                  : MessageThreadScreen(
                      key: ValueKey(_selected!.key),
                      merged: _selected!,
                      initialRouteGuid: _selectedInitialRouteGuid,
                      openRequestId: _selectedOpenRequestId,
                      embedded: true,
                      flatSplitView: true,
                      embeddedHeaderHeight: _tabletHeaderHeight,
                    ),
            ),
          ],
        );
        if (!isLinuxDesktop) return splitView;
        return CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true): () =>
                _stepChat(-1),
            const SingleActivator(LogicalKeyboardKey.arrowDown, alt: true):
                () => _stepChat(1),
          },
          child: splitView,
        );
      },
    );
  }
}

class _TabletSidebarHeader extends StatelessWidget {
  final bool compact;
  final double height;
  final ValueListenable<ChatSelectionBarState?>? selectionBar;
  final VoidCallback? onSearch;
  final VoidCallback? onSettings;

  const _TabletSidebarHeader({
    required this.compact,
    required this.height,
    this.selectionBar,
    required this.onSearch,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    if (selectionBar != null) {
      return ValueListenableBuilder<ChatSelectionBarState?>(
        valueListenable: selectionBar!,
        builder: (context, selection, _) {
          if (selection != null) {
            return ChatSelectionBar(
              state: selection,
              compact: compact,
              height: height,
            );
          }
          return _buildNormalHeader(context);
        },
      );
    }
    return _buildNormalHeader(context);
  }

  Widget _buildNormalHeader(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeController>();
    final hasUpdateBadge = context.select<AppController, bool>(
      (a) => a.hasUnignoredUpdate,
    );
    final glass = theme.useLiquidGlass;
    final miuix = theme.useMiuix && !theme.useLinuxTheme;
    final headerColor = glass
        ? liquidGlassHeaderColor(context)
        : (theme.useBlackWhite || theme.useLinuxTheme || miuix)
        ? scheme.surface
        : _chatsAccent1_100(scheme);
    if (compact) {
      return DecoratedBox(
        decoration: BoxDecoration(color: headerColor),
        child: SizedBox(
          height: height,
          child: Center(
            child: miuix
                ? MicaMiuixIconButton(
                    tooltip: strings.t('nav.settings'),
                    icon: const Icon(Icons.settings_outlined),
                    showBadge: hasUpdateBadge,
                    onPressed: onSettings,
                  )
                : glass
                ? MicaGlassNavButton(
                    tooltip: strings.t('nav.settings'),
                    icon: const Icon(CupertinoIcons.settings),
                    showBadge: hasUpdateBadge,
                    onPressed: onSettings,
                  )
                : IconButton(
                    tooltip: strings.t('nav.settings'),
                    icon: Badge(
                      isLabelVisible: hasUpdateBadge,
                      child: const Icon(Icons.settings_outlined),
                    ),
                    onPressed: onSettings,
                  ),
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(color: headerColor),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            const SizedBox(width: 12),
            if (miuix)
              MicaMiuixIconButton(
                tooltip: MicaLocalizations.of(context).t('chat.search'),
                icon: const Icon(Icons.search_rounded),
                onPressed: onSearch,
              )
            else if (glass)
              MicaGlassNavButton(
                tooltip: MicaLocalizations.of(context).t('chat.search'),
                icon: const Icon(CupertinoIcons.search),
                onPressed: onSearch,
              )
            else
              IconButton(
                tooltip: MicaLocalizations.of(context).t('chat.search'),
                icon: const Icon(Icons.search),
                onPressed: onSearch,
              ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                'micaGO',
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: (glass || miuix) ? FontWeight.w600 : null,
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (miuix)
              MicaMiuixIconButton(
                tooltip: strings.t('nav.settings'),
                icon: const Icon(Icons.settings_outlined),
                showBadge: hasUpdateBadge,
                onPressed: onSettings,
              )
            else if (glass)
              MicaGlassNavButton(
                tooltip: strings.t('nav.settings'),
                icon: const Icon(CupertinoIcons.settings),
                showBadge: hasUpdateBadge,
                onPressed: onSettings,
              )
            else
              IconButton(
                tooltip: strings.t('nav.settings'),
                icon: Badge(
                  isLabelVisible: hasUpdateBadge,
                  child: const Icon(Icons.settings_outlined),
                ),
                onPressed: onSettings,
              ),
            const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}

class _SplitHandle extends StatefulWidget {
  final bool dragging;
  final VoidCallback onDragStart;
  final ValueChanged<double> onDragUpdate;
  final VoidCallback onDragEnd;

  const _SplitHandle({
    required this.dragging,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
  });

  @override
  State<_SplitHandle> createState() => _SplitHandleState();
}

class _SplitHandleState extends State<_SplitHandle> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeController>();
    final active = _hovering || widget.dragging;
    final idleColor = theme.useLiquidGlass
        ? liquidGlassHeaderColor(context)
        : (theme.useBlackWhite || theme.useLinuxTheme || theme.useMiuix)
        ? scheme.surface
        : _chatsAccent1_100(scheme);
    final activeColor = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.18),
      idleColor,
    );
    return MouseRegion(
      cursor: SystemMouseCursors.resizeLeftRight,
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) => widget.onDragStart(),
        onHorizontalDragUpdate: (details) =>
            widget.onDragUpdate(details.delta.dx),
        onHorizontalDragEnd: (_) => widget.onDragEnd(),
        onHorizontalDragCancel: widget.onDragEnd,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: active ? 8 : 6,
          alignment: Alignment.center,
          color: active ? activeColor : idleColor,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: active ? 4 : 2,
            height: double.infinity,
            color: active
                ? scheme.primary.withValues(alpha: 0.20)
                : Colors.transparent,
          ),
        ),
      ),
    );
  }
}

Color _chatsAccent1_50(ColorScheme scheme) =>
    Color.alphaBlend(scheme.primary.withValues(alpha: 0.10), scheme.surface);

Color _chatsAccent1_100(ColorScheme scheme) => Color.alphaBlend(
  scheme.primary.withValues(alpha: 0.18),
  scheme.surfaceContainerLowest,
);

class _NoSelection extends StatelessWidget {
  const _NoSelection();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.forum_outlined, size: 56, color: scheme.outline),
          const SizedBox(height: 12),
          Text(
            MicaLocalizations.of(context).t('chat.selectChat'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
