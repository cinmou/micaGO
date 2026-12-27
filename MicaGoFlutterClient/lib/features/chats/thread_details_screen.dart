import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/app_controller.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/network/favicon_service.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/storage/media_cache.dart';
import '../../core/theme_controller.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../../core/ui/top_banner.dart';
import '../contacts/contacts_service.dart';
import 'attachment_views.dart';
import 'avatar.dart';
import 'avatar_crop_screen.dart';
import 'chat_service.dart';
import 'image_input_helpers.dart';
import 'media_viewer.dart';
import 'message_render.dart';
import 'models/chat_summary.dart';
import 'models/merged_chat.dart';
import 'models/message_model.dart';
import 'url_preview.dart';

/// Bounded concurrency queue for media-grid thumbnails so fast scrolling never
/// floods the server or UI thread with dozens of simultaneous decodes.
class _MediaGridLoadQueue {
  static const int _maxConcurrent = 4;
  static int _active = 0;
  static final Queue<_QueuedThumbTask> _queue = Queue<_QueuedThumbTask>();

  static _QueuedThumbTask enqueue(Future<Uint8List?> Function() run) {
    final task = _QueuedThumbTask(run);
    // Prioritize most recently mounted (currently visible) tiles first.
    _queue.addFirst(task);
    _pump();
    return task;
  }

  static void _pump() {
    while (_active < _maxConcurrent && _queue.isNotEmpty) {
      final next = _queue.removeFirst();
      if (next.cancelled) continue;
      _active++;
      next._execute().whenComplete(() {
        _active--;
        _pump();
      });
    }
  }
}

class _QueuedThumbTask {
  final Future<Uint8List?> Function() _run;
  final Completer<Uint8List?> _completer = Completer<Uint8List?>();
  bool cancelled = false;

  _QueuedThumbTask(this._run);

  Future<Uint8List?> get future => _completer.future;

  void cancel() {
    cancelled = true;
    if (!_completer.isCompleted) {
      _completer.complete(null);
    }
  }

  Future<void> _execute() async {
    if (cancelled) return;
    try {
      final result = await _run();
      if (!_completer.isCompleted) {
        _completer.complete(cancelled ? null : result);
      }
    } catch (_) {
      if (!_completer.isCompleted) {
        _completer.complete(null);
      }
    }
  }
}

enum _DetailsTab { members, media, files, links }

class _TabPageState {
  String? nextCursor;
  bool hasMore;
  bool loading = false;
  bool failed = false;
  final Set<String> seen;

  _TabPageState({
    this.nextCursor,
    required this.hasMore,
    Set<String>? seen,
  }) : seen = seen ?? <String>{};

  _TabPageState copySnapshot() => _TabPageState(
    nextCursor: nextCursor,
    hasMore: hasMore,
    seen: Set<String>.from(seen),
  );
}

class _DetailsSnapshot {
  final List<AttachmentModel> media;
  final List<AttachmentModel> files;
  final List<String> links;
  final Map<String, _TabPageState> pages;
  final bool localLoaded;

  const _DetailsSnapshot({
    required this.media,
    required this.files,
    required this.links,
    required this.pages,
    required this.localLoaded,
  });
}

/// In-memory LRU snapshot cache for conversation details (mirrors Windows
/// `MediaGalleryCache`): reopening the same contact restores loaded tabs
/// immediately without blanking, then quietly refreshes newly arrived head items.
class ThreadDetailsCache {
  ThreadDetailsCache._();

  static const int _maxEntries = 20;
  static final LinkedHashMap<String, _DetailsSnapshot> _entries =
      LinkedHashMap<String, _DetailsSnapshot>();

  static String keyForRoutes(Iterable<String> routes) {
    final sorted = routes
        .map((r) => r.trim())
        .where((r) => r.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return sorted.join('\u001f');
  }

  static _DetailsSnapshot? read(String key) {
    final hit = _entries.remove(key);
    if (hit != null) _entries[key] = hit;
    return hit;
  }

  static void save(String key, _DetailsSnapshot snapshot) {
    if (key.isEmpty) return;
    _entries.remove(key);
    _entries[key] = snapshot;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
  }

  static void clear() => _entries.clear();
}

/// Redesigned contact/group details screen inspired by Windows's polished
/// `ConversationDetailsPage`: centered hero with subtle blurred portrait
/// backdrop, 4-column quick actions (Mute / Pin / Edit / Search), conditional
/// compact Accounts & Merging card, and in-page segmented tabs (`Members` /
/// `Media` / `Files` / `Links`) backed by true sliver virtualization and
/// per-tab cursor pagination.
class ThreadDetailsScreen extends StatefulWidget {
  final String title;
  final MergedChat merged;
  final ChatSummary active;
  final List<MessageModel> messages;
  final String? Function(String? handle) resolveName;
  final ApiClient? api;
  final ValueChanged<ChatSummary> onSwitchRoute;
  final VoidCallback onMergedDisplayChanged;
  final VoidCallback onOpenSearch;

  const ThreadDetailsScreen({
    super.key,
    required this.title,
    required this.merged,
    required this.active,
    required this.messages,
    required this.resolveName,
    required this.api,
    required this.onSwitchRoute,
    required this.onMergedDisplayChanged,
    required this.onOpenSearch,
  });

  @override
  State<ThreadDetailsScreen> createState() => _ThreadDetailsScreenState();
}

class _ThreadDetailsScreenState extends State<ThreadDetailsScreen> {
  static const int _pageSize = 24;
  static const int _headRefreshSize = 18;

  late String _activeGuid = widget.active.guid;
  late bool _pinned = widget.merged.routes.any((r) => r.isPinned);

  final ScrollController _scroll = ScrollController();
  final List<AttachmentModel> _media = [];
  final List<AttachmentModel> _files = [];
  final List<String> _links = [];
  final Map<String, _TabPageState> _pages = {};

  late final List<String> _routeGuids = widget.merged.routes
      .map((r) => r.guid)
      .toList(growable: false);
  late final String _cacheKey = ThreadDetailsCache.keyForRoutes(_routeGuids);
  late final List<String> _participants = widget.active.participants
      .map((p) => p.trim())
      .where((p) => p.isNotEmpty)
      .toSet()
      .toList(growable: false);

  late _DetailsTab _selectedTab = _hasMembers
      ? _DetailsTab.members
      : _DetailsTab.media;
  bool _localLoaded = false;
  Uint8List? _contactBackdropPhoto;

  bool get _hasMembers => widget.active.isGroup && _participants.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _initPages();
    unawaited(_loadBackdropPhoto());
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _saveSnapshot();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    super.dispose();
  }

  void _initPages() {
    final hasApi = widget.api != null;
    for (final kind in const ['media', 'files', 'links']) {
      _pages[kind] = _TabPageState(hasMore: hasApi);
    }
  }

  Future<void> _loadBackdropPhoto() async {
    if (widget.active.isGroup) return;
    final handle = widget.active.chatIdentifier;
    if (handle == null || handle.trim().isEmpty) return;
    final contacts = context.read<ContactsService>();
    if (!contacts.isReady) return;
    try {
      final bytes = await contacts.thumbnailForHandle(handle);
      if (!mounted || bytes == null || bytes.isEmpty) return;
      setState(() => _contactBackdropPhoto = bytes);
    } catch (_) {}
  }

  Future<void> _bootstrap() async {
    final cached = ThreadDetailsCache.read(_cacheKey);
    if (cached != null) {
      _media.addAll(cached.media);
      _files.addAll(cached.files);
      _links.addAll(cached.links);
      _localLoaded = cached.localLoaded;
      for (final entry in cached.pages.entries) {
        _pages[entry.key] = entry.value.copySnapshot()
          ..hasMore = entry.value.hasMore && widget.api != null;
      }
      if (!_hasMembers) {
        _selectedTab = _firstPopulatedTab() ?? _DetailsTab.media;
      }
      if (mounted) setState(() {});
      // Quietly merge newly arrived items at the head without blanking UI.
      await _refreshLocalAndHead();
      return;
    }

    await _loadLocalMessages();
    if (!mounted) return;
    if (!_hasMembers) {
      final populated = _firstPopulatedTab();
      if (populated != null) {
        setState(() => _selectedTab = populated);
      }
    }
    // Load the active remote tab first so opening Details stays snappy.
    final activeKind = _kindForTab(_selectedTab);
    if (activeKind != null) {
      await _loadRemotePage(activeKind);
    }
    if (!mounted) return;
    // If active tab is still empty on a 1:1 chat, probe files/links lightly.
    if (!_hasMembers && _countForTab(_selectedTab) == 0 && widget.api != null) {
      for (final kind in const ['files', 'links']) {
        if (!mounted) return;
        await _loadRemotePage(kind);
        if (_countForTab(_tabForKind(kind)) > 0 &&
            _countForTab(_selectedTab) == 0) {
          setState(() => _selectedTab = _tabForKind(kind));
          break;
        }
      }
    }
  }

  Future<void> _refreshLocalAndHead() async {
    await _loadLocalMessages(prepend: true);
    if (!mounted || widget.api == null) return;
    final activeKind = _kindForTab(_selectedTab);
    if (activeKind != null) {
      await _loadRemoteHead(activeKind);
    }
  }

  Future<void> _loadLocalMessages({bool prepend = false}) async {
    final cache = context.read<AppController>().cache;
    var changed = false;
    await for (final message in cache.threadDetails(
      _routeGuids,
      widget.messages,
      includePlainText: false,
    )) {
      if (!mounted) return;
      if (_ingestMessage(message, prepend: prepend)) {
        changed = true;
      }
    }
    _localLoaded = true;
    if (changed && mounted) {
      _saveSnapshot();
      setState(() {});
    }
  }

  Future<void> _loadRemoteHead(String kind) async {
    final api = widget.api;
    if (api == null) return;
    try {
      final page = await api.getChatMedia(
        _routeGuids,
        kind: kind,
        limit: _headRefreshSize,
      );
      if (!mounted) return;
      var changed = false;
      for (final msg in page.messages) {
        if (_ingestMessage(msg, kindFilter: kind, prepend: true)) {
          changed = true;
        }
      }
      if (changed) {
        _saveSnapshot();
        setState(() {});
      }
    } catch (_) {}
  }

  Future<void> _loadRemotePage(String kind) async {
    final api = widget.api;
    final pageState = _pages[kind];
    if (api == null || pageState == null || pageState.loading || !pageState.hasMore) {
      return;
    }
    setState(() {
      pageState.loading = true;
      pageState.failed = false;
    });
    try {
      final result = await api.getChatMedia(
        _routeGuids,
        kind: kind,
        limit: _pageSize,
        before: pageState.nextCursor,
      );
      if (!mounted) return;
      for (final msg in result.messages) {
        _ingestMessage(msg, kindFilter: kind);
      }
      pageState.nextCursor = result.nextCursor;
      pageState.hasMore = result.hasMore && (result.nextCursor?.isNotEmpty ?? false);
      pageState.failed = false;
      _saveSnapshot();
    } catch (_) {
      if (!mounted) return;
      pageState.failed = true;
    } finally {
      pageState.loading = false;
      if (mounted) setState(() {});
    }
  }

  bool _ingestMessage(
    MessageModel message, {
    String? kindFilter,
    bool prepend = false,
  }) {
    if (message.isRetracted || message.dateRetracted != null) return false;
    final kind = renderableKindFor(message);
    if (kind == MessageRenderableKind.retracted ||
        kind == MessageRenderableKind.unknown) {
      return false;
    }
    var changed = false;
    final wantMedia = kindFilter == null || kindFilter == 'media';
    final wantFiles = kindFilter == null || kindFilter == 'files';
    final wantLinks = kindFilter == null || kindFilter == 'links';

    if (wantLinks) {
      final linkState = _pages['links']!;
      final text = displayText(message);
      final url = text == null ? null : firstUrlInText(text);
      if (url != null && linkState.seen.add(url)) {
        if (prepend) {
          _links.insert(0, url);
        } else {
          _links.add(url);
        }
        changed = true;
      }
    }

    for (final a in message.attachments) {
      if (a.isOpaquePreviewPayload) continue;
      final id = a.guid.isNotEmpty
          ? a.guid
          : '${message.serverKey}:${a.displayName}:${a.totalBytes}';
      if (a.canRenderInlineImage || a.isVideo) {
        if (!wantMedia || a.isStickerLike) continue;
        if (_pages['media']!.seen.add(id)) {
          if (prepend) {
            _media.insert(0, a);
          } else {
            _media.add(a);
          }
          changed = true;
        }
      } else if (a.isLinkPreview) {
        if (!wantLinks) continue;
        final previewUrl = a.displayName.trim();
        if (previewUrl.startsWith('http') &&
            _pages['links']!.seen.add(previewUrl)) {
          if (prepend) {
            _links.insert(0, previewUrl);
          } else {
            _links.add(previewUrl);
          }
          changed = true;
        }
      } else {
        if (!wantFiles) continue;
        if (_pages['files']!.seen.add(id)) {
          if (prepend) {
            _files.insert(0, a);
          } else {
            _files.add(a);
          }
          changed = true;
        }
      }
    }
    return changed;
  }

  void _saveSnapshot() {
    if (_pages.isEmpty) return;
    ThreadDetailsCache.save(
      _cacheKey,
      _DetailsSnapshot(
        media: List<AttachmentModel>.of(_media),
        files: List<AttachmentModel>.of(_files),
        links: List<String>.of(_links),
        pages: {
          for (final entry in _pages.entries)
            entry.key: entry.value.copySnapshot(),
        },
        localLoaded: _localLoaded,
      ),
    );
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final remaining = _scroll.position.maxScrollExtent - _scroll.position.pixels;
    if (remaining > 520) return;
    final kind = _kindForTab(_selectedTab);
    if (kind != null) {
      unawaited(_loadRemotePage(kind));
    }
  }

  void _selectTab(_DetailsTab tab) {
    if (_selectedTab == tab) return;
    setState(() => _selectedTab = tab);
    final kind = _kindForTab(tab);
    if (kind != null) {
      final st = _pages[kind];
      if (st != null && st.hasMore && !st.loading && _countForTab(tab) < _pageSize) {
        unawaited(_loadRemotePage(kind));
      }
    }
  }

  String? _kindForTab(_DetailsTab tab) => switch (tab) {
    _DetailsTab.members => null,
    _DetailsTab.media => 'media',
    _DetailsTab.files => 'files',
    _DetailsTab.links => 'links',
  };

  _DetailsTab _tabForKind(String kind) => switch (kind) {
    'files' => _DetailsTab.files,
    'links' => _DetailsTab.links,
    _ => _DetailsTab.media,
  };

  int _countForTab(_DetailsTab tab) => switch (tab) {
    _DetailsTab.members => _participants.length,
    _DetailsTab.media => _media.length,
    _DetailsTab.files => _files.length,
    _DetailsTab.links => _links.length,
  };

  _DetailsTab? _firstPopulatedTab() {
    if (_media.isNotEmpty) return _DetailsTab.media;
    if (_files.isNotEmpty) return _DetailsTab.files;
    if (_links.isNotEmpty) return _DetailsTab.links;
    return null;
  }

  Future<void> _toggleMute(AppController app, bool currentlyMuted) async {
    try {
      await app.setChatsMuted(_routeGuids, !currentlyMuted);
    } on ApiException catch (error) {
      if (mounted) TopBanner.show(context, error.friendly);
    }
  }

  Future<void> _togglePin(AppController app) async {
    final next = !_pinned;
    setState(() => _pinned = next);
    await app.setChatsPinned(_routeGuids, next);
  }

  Future<void> _showAvatarEditMenu(
    String avatarKey,
    String? customAvatarPath,
  ) async {
    final strings = MicaLocalizations.of(context);
    final hasCustom = customAvatarPath != null && customAvatarPath.isNotEmpty;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(
                hasCustom
                    ? strings.t('details.changeAvatar')
                    : strings.t('details.setAvatar'),
              ),
              onTap: () => Navigator.of(sheetCtx).pop('pick'),
            ),
            if (hasCustom)
              ListTile(
                leading: Icon(
                  Icons.restore_rounded,
                  color: Theme.of(sheetCtx).colorScheme.error,
                ),
                title: Text(
                  strings.t('details.restoreAvatar'),
                  style: TextStyle(color: Theme.of(sheetCtx).colorScheme.error),
                ),
                onTap: () => Navigator.of(sheetCtx).pop('clear'),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'pick') {
      await _pickCustomAvatar(avatarKey);
    } else if (choice == 'clear') {
      await _clearCustomAvatar(avatarKey);
    }
  }

  Future<void> _pickCustomAvatar(String avatarKey) async {
    final image = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 92,
    );
    if (image == null || !mounted) return;
    final cropped = await AvatarCropScreen.open(context, image.path);
    if (cropped == null || !mounted) return;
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

  ImageProvider? _backdropImageProvider(String? customAvatarPath) {
    final custom = customAvatarPath?.trim() ?? '';
    if (custom.isNotEmpty) {
      final file = File(custom);
      if (file.existsSync()) {
        return ResizeImage(FileImage(file), width: 96);
      }
    }
    final bytes = _contactBackdropPhoto;
    if (bytes != null && bytes.isNotEmpty) {
      return ResizeImage(MemoryImage(bytes), width: 96);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final app = context.watch<AppController>();
    final theme = context.watch<ThemeController>();
    final strings = MicaLocalizations.of(context);
    final glass = !isLinuxDesktop && theme.useLiquidGlass;
    final miuix = !isLinuxDesktop && theme.useMiuix && !theme.useLinuxTheme;

    final avatarKey = widget.merged.localCustomizationKey;
    final customAvatarPath = app.customAvatarPathFor(avatarKey);
    final muted = app.areChatsMuted(_routeGuids);
    final isGroup = widget.active.isGroup;
    final currentRoute = widget.merged.routes.firstWhere(
      (r) => r.guid == _activeGuid,
      orElse: () => widget.active,
    );
    final detailSubtitle = isGroup
        ? '${strings.t('details.groupChat')} · ${_participants.length}'
        : currentRoute.service.label;
    final imessageRoutes = widget.merged.routes
        .where((r) => r.service == ChatService.imessage)
        .toList(growable: false);
    final showRoutesCard = !isGroup && widget.merged.routes.length > 1;
    final backdropProvider = _backdropImageProvider(customAvatarPath);

    final tabs = <_DetailsTab>[
      if (_hasMembers) _DetailsTab.members,
      _DetailsTab.media,
      _DetailsTab.files,
      _DetailsTab.links,
    ];
    if (!tabs.contains(_selectedTab)) {
      _selectedTab = tabs.first;
    }

    final pageBg = glass
        ? liquidGlassPageColor(context)
        : miuix
        ? MiuixTheme.of(context).colors.surface
        : scheme.surface;

    Widget buildScrollable({
      required double topPadding,
      required double bottomPadding,
    }) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final horizontalPad = width > 960
              ? ((width - 920) / 2) + 16
              : (miuix ? 12.0 : 16.0);
          final activeKind = _kindForTab(_selectedTab);
          final activePageState = activeKind == null ? null : _pages[activeKind];
          final images = _media
              .where((a) => a.canRenderInlineImage)
              .toList(growable: false);

          return CustomScrollView(
            controller: _scroll,
            cacheExtent: 480,
            slivers: [
              // 1. Centered Hero with optional soft blurred portrait backdrop
              SliverToBoxAdapter(
                child: _DetailsHeroHeader(
                  title: widget.title,
                  subtitle: detailSubtitle,
                  isGroup: isGroup,
                  handle: isGroup ? null : widget.active.chatIdentifier,
                  participantHandles: widget.active.participants,
                  customAvatarPath: customAvatarPath,
                  backdropImage: backdropProvider,
                  surfaceColor: pageBg,
                  topPadding: topPadding,
                  horizontalPadding: horizontalPad,
                  muted: muted,
                  pinned: _pinned,
                  glass: glass,
                  miuix: miuix,
                  onMute: () => unawaited(_toggleMute(app, muted)),
                  onPin: () => unawaited(_togglePin(app)),
                  onEdit: () =>
                      unawaited(_showAvatarEditMenu(avatarKey, customAvatarPath)),
                  onSearch: widget.onOpenSearch,
                ),
              ),

              // 2. Conditional 1:1 Accounts & Merging card
              if (showRoutesCard)
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPad,
                    4,
                    horizontalPad,
                    12,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: _RoutesCard(
                      routes: widget.merged.routes,
                      activeGuid: _activeGuid,
                      canMerge: imessageRoutes.length > 1,
                      mergedEnabled: app.isMergedDisplayEnabled(avatarKey),
                      glass: glass,
                      miuix: miuix,
                      onSelectRoute: (route) {
                        setState(() => _activeGuid = route.guid);
                        widget.onSwitchRoute(route);
                      },
                      onToggleMerged: (value) async {
                        await app.setMergedDisplayEnabled(avatarKey, value);
                        widget.onMergedDisplayChanged();
                      },
                    ),
                  ),
                ),

              // 3. In-page Segmented Pill Tabs
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  showRoutesCard ? 0 : 4,
                  horizontalPad,
                  12,
                ),
                sliver: SliverToBoxAdapter(
                  child: _DetailsSegmentedTabs(
                    tabs: tabs,
                    selected: _selectedTab,
                    glass: glass,
                    miuix: miuix,
                    labelFor: (tab) => switch (tab) {
                      _DetailsTab.members => strings.t('details.accounts'),
                      _DetailsTab.media => strings.t('chat.media'),
                      _DetailsTab.files => strings.t('details.files'),
                      _DetailsTab.links => strings.t('details.links'),
                    },
                    onSelect: _selectTab,
                  ),
                ),
              ),

              // 4. Active Tab Content (true sliver virtualization)
              if (_selectedTab == _DetailsTab.members)
                _buildMembersSliver(horizontalPad, glass: glass, miuix: miuix)
              else if (_selectedTab == _DetailsTab.media)
                _buildMediaSliver(
                  horizontalPad,
                  images: images,
                  api: widget.api,
                )
              else if (_selectedTab == _DetailsTab.files)
                _buildFilesSliver(
                  horizontalPad,
                  api: widget.api,
                  glass: glass,
                  miuix: miuix,
                )
              else
                _buildLinksSliver(horizontalPad, glass: glass, miuix: miuix),

              // 5. Paging footer / Retry / Empty state
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  16,
                  horizontalPad,
                  bottomPadding + 28,
                ),
                sliver: SliverToBoxAdapter(
                  child: _buildTabFooter(
                    activeKind: activeKind,
                    pageState: activePageState,
                    itemCount: _countForTab(_selectedTab),
                    strings: strings,
                  ),
                ),
              ),
            ],
          );
        },
      );
    }

    if (miuix) {
      final mc = MiuixTheme.of(context).colors;
      return MicaMiuixScaffold(
        containerColor: mc.surface,
        topBar: MicaMiuixSmallAppBar(
          title: strings.t('details.title'),
          navigationIcon: Navigator.of(context).canPop()
              ? MicaMiuixIconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
        ),
        content: (contentPadding) => buildScrollable(
          topPadding: contentPadding.top + 8,
          bottomPadding: contentPadding.bottom,
        ),
      );
    }

    if (glass) {
      return MicaGlassScaffold(
        backgroundColor: pageBg,
        appBar: buildMicaGlassAppBar(
          leading: Navigator.of(context).canPop()
              ? MicaGlassNavButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(CupertinoIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          title: Text(
            strings.t('details.title'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        body: Builder(
          builder: (bodyCtx) => buildScrollable(
            topPadding: micaGlassTopClearance(bodyCtx, extra: 8),
            bottomPadding: MediaQuery.paddingOf(bodyCtx).bottom,
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: pageBg,
      appBar: AppBar(
        title: Text(strings.t('details.title')),
        backgroundColor: pageBg,
        surfaceTintColor: Colors.transparent,
      ),
      body: buildScrollable(
        topPadding: 8,
        bottomPadding: MediaQuery.paddingOf(context).bottom,
      ),
    );
  }

  Widget _buildMembersSliver(
    double horizontalPad, {
    required bool glass,
    required bool miuix,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      sliver: SliverList.separated(
        itemCount: _participants.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final handle = _participants[index];
          final name = widget.resolveName(handle) ?? handle;
          final subtitle = widget.resolveName(handle) != null ? handle : null;
          return _DetailsItemSurface(
            glass: glass,
            miuix: miuix,
            child: ListTile(
              dense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 2,
              ),
              leading: HandleAvatar(title: name, handle: handle, radius: 18),
              title: Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
              ),
              subtitle: subtitle == null
                  ? null
                  : Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMediaSliver(
    double horizontalPad, {
    required List<AttachmentModel> images,
    required ApiClient? api,
  }) {
    if (api == null || _media.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      sliver: SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 136,
          mainAxisSpacing: 5,
          crossAxisSpacing: 5,
          childAspectRatio: 1,
        ),
        itemCount: _media.length,
        itemBuilder: (context, index) {
          final attachment = _media[index];
          final imageIdx = attachment.canRenderInlineImage
              ? images.indexOf(attachment)
              : 0;
          return RepaintBoundary(
            child: _FastMediaTile(
              key: ValueKey('media:${attachment.guid}:$index'),
              api: api,
              attachment: attachment,
              images: images,
              imageIndex: imageIdx < 0 ? 0 : imageIdx,
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilesSliver(
    double horizontalPad, {
    required ApiClient? api,
    required bool glass,
    required bool miuix,
  }) {
    if (api == null || _files.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final scheme = Theme.of(context).colorScheme;
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      sliver: SliverList.separated(
        itemCount: _files.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final a = _files[index];
          final meta = a.totalBytes > 0
              ? '${a.displayKind} · ${formatCompactBytes(a.totalBytes)}'
              : a.displayKind;
          return _DetailsItemSurface(
            glass: glass,
            miuix: miuix,
            onTap: () => showAttachmentActions(context, api: api, attachment: a),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.75,
                      ),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      a.isAudio
                          ? Icons.graphic_eq_rounded
                          : a.isLocation
                          ? Icons.location_on_outlined
                          : Icons.insert_drive_file_outlined,
                      size: 18,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w500),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          meta,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.open_in_new_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLinksSliver(
    double horizontalPad, {
    required bool glass,
    required bool miuix,
  }) {
    if (_links.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final scheme = Theme.of(context).colorScheme;
    return SliverPadding(
      padding: EdgeInsets.symmetric(horizontal: horizontalPad),
      sliver: SliverList.separated(
        itemCount: _links.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (context, index) {
          final url = _links[index];
          final uri = Uri.tryParse(url);
          final host = uri?.host ?? '';
          return _DetailsItemSurface(
            glass: glass,
            miuix: miuix,
            onTap: () async {
              if (uri == null ||
                  !(uri.scheme == 'http' || uri.scheme == 'https')) {
                return;
              }
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  _LinkFaviconBadge(
                    key: ValueKey('favicon:$url'),
                    url: url,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          url,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(fontWeight: FontWeight.w500),
                        ),
                        if (host.isNotEmpty) ...[
                          const SizedBox(height: 1),
                          Text(
                            host,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Icon(
                    Icons.open_in_new_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTabFooter({
    required String? activeKind,
    required _TabPageState? pageState,
    required int itemCount,
    required MicaLocalizations strings,
  }) {
    final scheme = Theme.of(context).colorScheme;
    if (pageState != null && pageState.loading) {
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
    if (pageState != null && pageState.failed && activeKind != null) {
      return Center(
        child: TextButton.icon(
          onPressed: () => unawaited(_loadRemotePage(activeKind)),
          icon: const Icon(Icons.refresh_rounded, size: 18),
          label: Text(strings.t('common.retry')),
        ),
      );
    }
    if (itemCount == 0 && _localLoaded) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text(
            strings.t('details.tabEmpty'),
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }
}

class _DetailsHeroHeader extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool isGroup;
  final String? handle;
  final List<String> participantHandles;
  final String? customAvatarPath;
  final ImageProvider? backdropImage;
  final Color surfaceColor;
  final double topPadding;
  final double horizontalPadding;
  final bool muted;
  final bool pinned;
  final bool glass;
  final bool miuix;
  final VoidCallback onMute;
  final VoidCallback onPin;
  final VoidCallback onEdit;
  final VoidCallback onSearch;

  const _DetailsHeroHeader({
    required this.title,
    required this.subtitle,
    required this.isGroup,
    required this.handle,
    required this.participantHandles,
    required this.customAvatarPath,
    required this.backdropImage,
    required this.surfaceColor,
    required this.topPadding,
    required this.horizontalPadding,
    required this.muted,
    required this.pinned,
    required this.glass,
    required this.miuix,
    required this.onMute,
    required this.onPin,
    required this.onEdit,
    required this.onSearch,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final strings = MicaLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    Widget actionTile({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
      bool active = false,
    }) {
      if (miuix) {
        return MicaMiuixQuickTile(
          active: active,
          icon: Icon(icon),
          label: label,
          onPressed: onTap,
        );
      }
      if (glass) {
        return MicaGlassQuickTile(
          active: active,
          icon: Icon(icon),
          label: label,
          onPressed: onTap,
        );
      }
      final bg = active
          ? scheme.primaryContainer
          : scheme.surfaceContainerHighest.withValues(alpha: 0.7);
      final fg = active ? scheme.onPrimaryContainer : scheme.onSurface;
      return Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 11),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: fg),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: fg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final heroContent = Padding(
      padding: EdgeInsets.fromLTRB(
        horizontalPadding,
        topPadding + 10,
        horizontalPadding,
        16,
      ),
      child: Column(
        children: [
          HandleAvatar(
            title: title,
            handle: handle,
            participantHandles: participantHandles,
            isGroup: isGroup,
            radius: 46,
            localAvatarPath: customAvatarPath,
          ),
          const SizedBox(height: 12),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
              letterSpacing: -0.2,
            ),
          ),
          if (subtitle.trim().isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: actionTile(
                  icon: glass
                      ? (muted
                            ? CupertinoIcons.bell_slash_fill
                            : CupertinoIcons.bell)
                      : (muted
                            ? Icons.notifications_off_rounded
                            : Icons.notifications_none_rounded),
                  label: muted
                      ? strings.t('details.unmuteShort')
                      : strings.t('details.muteShort'),
                  active: muted,
                  onTap: onMute,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: actionTile(
                  icon: glass
                      ? (pinned ? CupertinoIcons.pin_fill : CupertinoIcons.pin)
                      : (pinned
                            ? Icons.push_pin_rounded
                            : Icons.push_pin_outlined),
                  label: pinned
                      ? strings.t('details.unpinShort')
                      : strings.t('details.pinShort'),
                  active: pinned,
                  onTap: onPin,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: actionTile(
                  icon: glass ? CupertinoIcons.pencil : Icons.edit_outlined,
                  label: strings.t('details.edit'),
                  onTap: onEdit,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: actionTile(
                  icon: glass ? CupertinoIcons.search : Icons.search_rounded,
                  label: strings.t('chat.search'),
                  onTap: onSearch,
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (backdropImage == null) return heroContent;

    return Stack(
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: ClipRect(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: Opacity(
                      opacity: isDark ? 0.28 : 0.22,
                      child: Image(
                        image: backdropImage!,
                        fit: BoxFit.cover,
                        filterQuality: FilterQuality.low,
                      ),
                    ),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          surfaceColor.withValues(alpha: 0.15),
                          surfaceColor.withValues(alpha: 0.72),
                          surfaceColor,
                        ],
                        stops: const [0.0, 0.72, 1.0],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        heroContent,
      ],
    );
  }
}

class _RoutesCard extends StatelessWidget {
  final List<ChatSummary> routes;
  final String activeGuid;
  final bool canMerge;
  final bool mergedEnabled;
  final bool glass;
  final bool miuix;
  final ValueChanged<ChatSummary> onSelectRoute;
  final ValueChanged<bool> onToggleMerged;

  const _RoutesCard({
    required this.routes,
    required this.activeGuid,
    required this.canMerge,
    required this.mergedEnabled,
    required this.glass,
    required this.miuix,
    required this.onSelectRoute,
    required this.onToggleMerged,
  });

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    if (miuix) {
      return MicaMiuixSectionCard(
        title: strings.t('details.routes'),
        insertDividers: true,
        children: [
          for (final r in routes)
            MiuixRadioButtonPreference(
              title: r.service.label,
              summary: r.chatIdentifier,
              selected: r.guid == activeGuid,
              radioButtonLocation: MiuixRadioButtonLocation.end,
              onClick: () => onSelectRoute(r),
            ),
          if (canMerge)
            MiuixSwitchPreference(
              title: strings.t('details.mergedDisplay'),
              summary: strings.t('details.mergedDisplayBody'),
              value: mergedEnabled,
              onChanged: onToggleMerged,
            ),
        ],
      );
    }
    if (glass) {
      return MicaGlassSectionCard(
        title: strings.t('details.routes'),
        dividerIndent: 16,
        children: [
          for (final r in routes)
            ListTile(
              dense: true,
              title: Text(r.service.label),
              subtitle: r.chatIdentifier == null
                  ? null
                  : Text(r.chatIdentifier!),
              trailing: r.guid == activeGuid
                  ? Icon(
                      CupertinoIcons.checkmark,
                      size: 18,
                      color: Theme.of(context).colorScheme.primary,
                    )
                  : null,
              onTap: () => onSelectRoute(r),
            ),
          if (canMerge)
            MicaGlassSwitchTile(
              title: Text(strings.t('details.mergedDisplay')),
              subtitle: Text(strings.t('details.mergedDisplayBody')),
              value: mergedEnabled,
              onChanged: onToggleMerged,
            ),
        ],
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              strings.t('details.routes'),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          for (final r in routes)
            ListTile(
              dense: true,
              title: Text(r.service.label),
              subtitle: r.chatIdentifier == null
                  ? null
                  : Text(r.chatIdentifier!),
              trailing: r.guid == activeGuid
                  ? Icon(Icons.check_rounded, size: 18, color: scheme.primary)
                  : null,
              onTap: () => onSelectRoute(r),
            ),
          if (canMerge)
            SwitchListTile(
              dense: true,
              title: Text(strings.t('details.mergedDisplay')),
              subtitle: Text(strings.t('details.mergedDisplayBody')),
              value: mergedEnabled,
              onChanged: onToggleMerged,
            ),
        ],
      ),
    );
  }
}

class _DetailsSegmentedTabs extends StatelessWidget {
  final List<_DetailsTab> tabs;
  final _DetailsTab selected;
  final bool glass;
  final bool miuix;
  final String Function(_DetailsTab) labelFor;
  final ValueChanged<_DetailsTab> onSelect;

  const _DetailsSegmentedTabs({
    required this.tabs,
    required this.selected,
    required this.glass,
    required this.miuix,
    required this.labelFor,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final items = [
      for (final tab in tabs) (value: tab, label: labelFor(tab)),
    ];
    if (miuix) {
      return MicaMiuixSegmentedControl<_DetailsTab>(
        items: items,
        selected: selected,
        onChanged: onSelect,
      );
    }
    if (glass) {
      return MicaGlassSegmentedControl<_DetailsTab>(
        items: items,
        selected: selected,
        onChanged: onSelect,
      );
    }
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<_DetailsTab>(
        segments: [
          for (final item in items)
            ButtonSegment<_DetailsTab>(
              value: item.value,
              label: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        selected: {selected},
        onSelectionChanged: (values) => onSelect(values.single),
      ),
    );
  }
}

class _LinkFaviconBadge extends StatefulWidget {
  final String url;

  const _LinkFaviconBadge({super.key, required this.url});

  @override
  State<_LinkFaviconBadge> createState() => _LinkFaviconBadgeState();
}

class _LinkFaviconBadgeState extends State<_LinkFaviconBadge> {
  Uint8List? _bytes;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _LinkFaviconBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    final hit = FaviconService.instance.memoryHit(widget.url);
    if (hit != null && hit.isNotEmpty) {
      _bytes = hit;
      return;
    }
    final gen = ++_generation;
    unawaited(
      FaviconService.instance.load(widget.url).then((bytes) {
        if (!mounted || gen != _generation) return;
        if (bytes != null && bytes.isNotEmpty) {
          setState(() => _bytes = bytes);
        }
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bytes = _bytes;
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: scheme.primaryContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      alignment: Alignment.center,
      child: bytes != null
          ? Image.memory(
              bytes,
              width: 20,
              height: 20,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => Icon(
                Icons.link_rounded,
                size: 18,
                color: scheme.primary,
              ),
            )
          : Icon(
              Icons.link_rounded,
              size: 18,
              color: scheme.primary,
            ),
    );
  }
}

class _DetailsItemSurface extends StatelessWidget {
  final bool glass;
  final bool miuix;
  final VoidCallback? onTap;
  final Widget child;

  const _DetailsItemSurface({
    required this.glass,
    required this.miuix,
    this.onTap,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = miuix
        ? MiuixTheme.of(context).colors.surfaceContainer
        : glass
        ? scheme.surfaceContainerHigh.withValues(alpha: 0.65)
        : scheme.surfaceContainerLow;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? child : InkWell(onTap: onTap, child: child),
    );
  }
}

/// Fast, non-janky media tile:
/// - Synchronous memory-cache hit on frame 0 (no shimmer/spinner flicker).
/// - Bounded max-4 concurrent thumbnail fetch queue with offscreen cancellation.
/// - Static placeholder while loading (no 20 animating CircularProgressIndicators).
/// - Decodes at `cacheWidth: 320` with `FilterQuality.low`.
class _FastMediaTile extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final List<AttachmentModel> images;
  final int imageIndex;

  const _FastMediaTile({
    super.key,
    required this.api,
    required this.attachment,
    required this.images,
    required this.imageIndex,
  });

  @override
  State<_FastMediaTile> createState() => _FastMediaTileState();
}

class _FastMediaTileState extends State<_FastMediaTile> {
  Uint8List? _bytes;
  bool _failed = false;
  _QueuedThumbTask? _task;

  @override
  void initState() {
    super.initState();
    _kickLoad();
  }

  @override
  void didUpdateWidget(covariant _FastMediaTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.attachment.guid != widget.attachment.guid) {
      _task?.cancel();
      _bytes = null;
      _failed = false;
      _kickLoad();
    }
  }

  @override
  void dispose() {
    _task?.cancel();
    super.dispose();
  }

  void _kickLoad() {
    final att = widget.attachment;
    if (!att.canRenderInlineImage && !att.isVideo) {
      _failed = true;
      return;
    }
    final hit = MediaCache.instance.memoryHit(MediaCache.previewMediaKey(att));
    if (hit != null && hit.isNotEmpty) {
      _bytes = hit;
      return;
    }
    final task = _MediaGridLoadQueue.enqueue(() async {
      try {
        return await MediaCache.instance.attachmentPreview(widget.api, att);
      } catch (_) {
        return null;
      }
    });
    _task = task;
    task.future.then((data) {
      if (!mounted || task.cancelled) return;
      setState(() {
        if (data != null && data.isNotEmpty) {
          _bytes = data;
          _failed = false;
        } else {
          _failed = true;
        }
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final att = widget.attachment;
    return Material(
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          if (att.canRenderInlineImage) {
            MediaGalleryViewer.open(
              context,
              api: widget.api,
              images: widget.images,
              initialIndex: widget.imageIndex,
            );
          } else if (att.isVideo) {
            FullscreenVideo.open(
              context,
              api: widget.api,
              attachment: att,
            );
          }
        },
        onSecondaryTap: isLinuxDesktop
            ? () => showAttachmentActions(
                context,
                api: widget.api,
                attachment: att,
              )
            : null,
        onLongPress: () => showAttachmentActions(
          context,
          api: widget.api,
          attachment: att,
        ),
        child: _bytes != null
            ? Stack(
                fit: StackFit.expand,
                children: [
                  Image.memory(
                    _bytes!,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth: 320,
                    filterQuality: FilterQuality.low,
                  ),
                  if (att.isVideo)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              )
            : _failed
            ? Center(
                child: Icon(
                  att.isVideo
                      ? Icons.videocam_outlined
                      : Icons.broken_image_outlined,
                  size: 22,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              )
            : const SizedBox.expand(),
      ),
    );
  }
}
