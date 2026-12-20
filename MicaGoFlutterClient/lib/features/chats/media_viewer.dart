import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../../app/linux_window_host.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/media_cache.dart';
import '../../core/theme_controller.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/top_banner.dart';
import 'attachment_views.dart';
import 'models/message_model.dart';

/// Root widget rendered inside the independent Linux GTK media viewer window.
class LinuxMediaWindowApp extends StatelessWidget {
  final ThemeController theme;

  const LinuxMediaWindowApp({super.key, required this.theme});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<ThemeController>.value(
      value: theme,
      child: Consumer<ThemeController>(
        builder: (context, theme, _) {
          return MaterialApp(
            title: 'micaGO',
            debugShowCheckedModeBanner: false,
            themeMode: ThemeMode.dark,
            darkTheme: ThemeData.dark(useMaterial3: true),
            locale: theme.locale,
            supportedLocales: const [
              Locale('en'),
              Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
              Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
            ],
            localizationsDelegates: const [
              MicaLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: ValueListenableBuilder<LinuxMediaRequest?>(
              valueListenable: LinuxMediaWindow.current,
              builder: (context, request, _) {
                if (request == null || request.images.isEmpty) {
                  return const ColoredBox(color: Colors.black);
                }
                return MediaGalleryViewer(
                  key: ValueKey(request.revision),
                  api: request.api,
                  images: request.images,
                  initialIndex: request.initialIndex,
                  standaloneWindow: true,
                );
              },
            ),
          );
        },
      ),
    );
  }
}

/// Full-screen media viewer (Part H): dim background, pinch-zoom, swipe between
/// multiple images, loading + error states. Bytes are fetched via the API
/// client (token travels in the Authorization header, never in a URL or log).
class MediaGalleryViewer extends StatefulWidget {
  final ApiClient api;
  final List<AttachmentModel> images;
  final int initialIndex;
  final Object? heroTag;
  final bool standaloneWindow;

  const MediaGalleryViewer({
    super.key,
    required this.api,
    required this.images,
    this.initialIndex = 0,
    this.heroTag,
    this.standaloneWindow = false,
  });

  static Future<void> open(
    BuildContext context, {
    required ApiClient api,
    required List<AttachmentModel> images,
    int initialIndex = 0,
    Object? heroTag,
  }) async {
    if (isLinuxDesktop &&
        await LinuxMediaWindow.open(
          api: api,
          images: images,
          initialIndex: initialIndex,
        )) {
      return;
    }
    if (!context.mounted) return;
    await Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) => MediaGalleryViewer(
          api: api,
          images: images,
          initialIndex: initialIndex,
          heroTag: heroTag,
        ),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(opacity: curved, child: child);
        },
      ),
    );
  }

  @override
  State<MediaGalleryViewer> createState() => _MediaGalleryViewerState();
}

class _MediaGalleryViewerState extends State<MediaGalleryViewer>
    with SingleTickerProviderStateMixin {
  late final PageController _page = PageController(
    initialPage: widget.initialIndex,
  );
  late final AnimationController _dragResetAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Animation<double>? _dragResetTween;
  final Set<int> _activePointers = <int>{};
  late int _index = widget.initialIndex;
  bool _imageZoomed = false;
  bool _chromeVisible = true;
  double _dragOffsetY = 0;
  bool _busyAction = false;

  bool get _multiTouch => _activePointers.length >= 2;

  @override
  void initState() {
    super.initState();
    _dragResetAnim.addListener(() {
      if (_dragResetTween != null && mounted) {
        setState(() => _dragOffsetY = _dragResetTween!.value);
      }
    });
    _prewarmAdjacent(_index);
  }

  void _prewarmAdjacent(int center) {
    for (final delta in const [-1, 1]) {
      final i = center + delta;
      if (i < 0 || i >= widget.images.length) continue;
      unawaited(
        MediaCache.instance
            .attachmentDisplay(widget.api, widget.images[i])
            .then((_) {}, onError: (_, _) {}),
      );
    }
  }

  @override
  void dispose() {
    _dragResetAnim.dispose();
    _page.dispose();
    super.dispose();
  }

  void _animateDragReset() {
    if (_dragOffsetY == 0) return;
    _dragResetTween = Tween<double>(begin: _dragOffsetY, end: 0).animate(
      CurvedAnimation(parent: _dragResetAnim, curve: Curves.easeOutCubic),
    );
    _dragResetAnim.forward(from: 0);
  }

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
  }

  void _close() {
    if (widget.standaloneWindow) {
      unawaited(LinuxMediaWindow.close());
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _copyCurrentImage() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final bytes = await MediaCache.instance.attachmentDisplay(
        widget.api,
        widget.images[_index],
      );
      await LinuxDesktop.copyImage(bytes);
      if (mounted) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('chat.copy'),
          kind: TopBannerKind.info,
        );
      }
    } catch (error) {
      if (mounted) {
        TopBanner.show(context, '$error', kind: TopBannerKind.error);
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _saveCurrentImage() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final attachment = widget.images[_index];
      final strings = MicaLocalizations.of(context);
      final targetPath = await LinuxDesktop.saveFile(
        title: strings.t('chat.saveAttachment'),
        suggestedName: attachment.displayName,
        fromMedia: widget.standaloneWindow,
      );
      if (targetPath == null || targetPath.isEmpty) return;
      final bytes = await MediaCache.instance.attachmentFull(
        widget.api,
        attachment.guid,
      );
      await File(targetPath).writeAsBytes(bytes, flush: true);
      if (mounted) {
        TopBanner.show(
          context,
          strings.t('chat.attachmentSaved'),
          kind: TopBannerKind.info,
        );
      }
    } catch (error) {
      if (mounted) {
        TopBanner.show(context, '$error', kind: TopBannerKind.error);
      }
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  void _navigate(int delta) {
    final next = (_index + delta).clamp(0, widget.images.length - 1);
    if (_page.hasClients && next != _index) {
      _page.animateToPage(
        next,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final multi = widget.images.length > 1;
    final glass = maybeIsGlassTheme(context, listen: true);
    final dragFraction = (_dragOffsetY.abs() / 260).clamp(0.0, 1.0);
    final bgOpacity = (1.0 - dragFraction * 0.72).clamp(0.25, 1.0);
    final scale = (1.0 - dragFraction * 0.16).clamp(0.84, 1.0);
    final allowVerticalDrag =
        !widget.standaloneWindow && !_imageZoomed && !_multiTouch;
    final showChrome = _chromeVisible && _dragOffsetY == 0;
    final content = Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgOpacity),
      body: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          final wasMulti = _multiTouch;
          _activePointers.add(event.pointer);
          if (!wasMulti && _multiTouch) {
            if (_dragOffsetY != 0) _animateDragReset();
            setState(() {});
          }
        },
        onPointerUp: (event) {
          final wasMulti = _multiTouch;
          _activePointers.remove(event.pointer);
          if (wasMulti && !_multiTouch && mounted) setState(() {});
        },
        onPointerCancel: (event) {
          final wasMulti = _multiTouch;
          _activePointers.remove(event.pointer);
          if (wasMulti && !_multiTouch && mounted) setState(() {});
        },
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: allowVerticalDrag
              ? (_) => _dragResetAnim.stop()
              : null,
          onVerticalDragUpdate: allowVerticalDrag
              ? (details) {
                  if (_multiTouch) return;
                  setState(() {
                    _dragOffsetY = (_dragOffsetY + details.delta.dy).clamp(
                      -260.0,
                      360.0,
                    );
                  });
                }
              : null,
          onVerticalDragEnd: allowVerticalDrag
              ? (details) {
                  final velocity = details.primaryVelocity ?? 0;
                  if (_dragOffsetY.abs() > 120 || velocity.abs() > 650) {
                    Navigator.of(context).pop();
                  } else {
                    _animateDragReset();
                  }
                }
              : null,
          onVerticalDragCancel: _animateDragReset,
          child: Stack(
            children: [
              Transform.translate(
                offset: Offset(0, _dragOffsetY),
                child: Transform.scale(
                  scale: scale,
                  child: PageView.builder(
                    controller: _page,
                    physics: _imageZoomed || _multiTouch || _dragOffsetY != 0
                        ? const NeverScrollableScrollPhysics()
                        : const PageScrollPhysics(
                            parent: ClampingScrollPhysics(),
                          ),
                    itemCount: widget.images.length,
                    onPageChanged: (i) {
                      setState(() {
                        _index = i;
                        _imageZoomed = false;
                      });
                      _prewarmAdjacent(i);
                      if (widget.standaloneWindow) {
                        unawaited(
                          LinuxDesktop.setMediaTitle(
                            LinuxMediaWindow.formatTitle(widget.images, i),
                          ).catchError((Object _) {}),
                        );
                      }
                    },
                    itemBuilder: (context, i) => _ZoomableImage(
                      api: widget.api,
                      attachment: widget.images[i],
                      heroTag: i == widget.initialIndex ? widget.heroTag : null,
                      onToggleChrome: _toggleChrome,
                      onZoomChanged: (zoomed) {
                        if (_imageZoomed == zoomed || !mounted) return;
                        setState(() => _imageZoomed = zoomed);
                      },
                    ),
                  ),
                ),
              ),
              if (isLinuxDesktop && multi)
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !showChrome,
                    child: AnimatedOpacity(
                      opacity: showChrome ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            IconButton.filledTonal(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).previousPageTooltip,
                              onPressed: _index > 0
                                  ? () => _navigate(-1)
                                  : null,
                              icon: const Icon(Icons.chevron_left),
                            ),
                            IconButton.filledTonal(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).nextPageTooltip,
                              onPressed: _index < widget.images.length - 1
                                  ? () => _navigate(1)
                                  : null,
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              // Top bar: close + counter + actions, fades smoothly on single-tap.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !showChrome,
                  child: AnimatedOpacity(
                    key: const ValueKey('media-viewer-chrome'),
                    opacity: showChrome ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: glass
                        ? GlassTheme(
                            data: buildMicaGlassThemeData(
                              brightness: Brightness.dark,
                              opacity: maybeGlassOpacity(context, listen: true),
                              quality: maybeGlassQuality(context, listen: true),
                            ),
                            child: SafeArea(
                              bottom: false,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                child: Row(
                                  children: [
                                    MicaGlassCircleButton(
                                      size: 42,
                                      iconColor: Colors.white,
                                      onPressed: () =>
                                          Navigator.of(context).pop(),
                                      icon: const Icon(
                                        CupertinoIcons.xmark,
                                        size: 20,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        widget.images[_index].displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w500,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black54,
                                              blurRadius: 6,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (multi) ...[
                                      const SizedBox(width: 8),
                                      MicaGlassPill(
                                        minHeight: 36,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        child: Text(
                                          '${_index + 1} / ${widget.images.length}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    MicaGlassCircleButton(
                                      size: 42,
                                      iconColor: Colors.white,
                                      tooltip: MaterialLocalizations.of(
                                        context,
                                      ).showMenuTooltip,
                                      icon: const Icon(
                                        CupertinoIcons.ellipsis,
                                        size: 20,
                                      ),
                                      onPressed: () => showAttachmentActions(
                                        context,
                                        api: widget.api,
                                        attachment: widget.images[_index],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          )
                        : Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.black54, Colors.transparent],
                              ),
                            ),
                            child: SafeArea(
                              bottom: false,
                              child: Row(
                                children: [
                                  if (!widget.standaloneWindow)
                                    IconButton(
                                      icon: const Icon(
                                        Icons.close,
                                        color: Colors.white,
                                      ),
                                      onPressed: _close,
                                    )
                                  else
                                    const SizedBox(width: 16),
                                  // C24: show the current file's name in the viewer.
                                  Expanded(
                                    child: Text(
                                      widget.images[_index].displayName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                  if (multi)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: Text(
                                        '${_index + 1} / ${widget.images.length}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  if (isLinuxDesktop) ...[
                                    IconButton(
                                      tooltip:
                                          '${MicaLocalizations.of(context).t('chat.copy')} (Ctrl+C)',
                                      icon: const Icon(
                                        Icons.copy_outlined,
                                        color: Colors.white,
                                      ),
                                      onPressed: _busyAction
                                          ? null
                                          : _copyCurrentImage,
                                    ),
                                    IconButton(
                                      tooltip:
                                          '${MicaLocalizations.of(context).t('chat.saveAttachment')} (Ctrl+S)',
                                      icon: const Icon(
                                        Icons.file_download_outlined,
                                        color: Colors.white,
                                      ),
                                      onPressed: _busyAction
                                          ? null
                                          : _saveCurrentImage,
                                    ),
                                    IconButton(
                                      tooltip: MicaLocalizations.of(
                                        context,
                                      ).t('chat.openAttachment'),
                                      icon: const Icon(
                                        Icons.open_in_new_outlined,
                                        color: Colors.white,
                                      ),
                                      onPressed: () => openAttachmentExternally(
                                        context,
                                        api: widget.api,
                                        attachment: widget.images[_index],
                                      ),
                                    ),
                                  ] else
                                    IconButton(
                                      tooltip: MaterialLocalizations.of(
                                        context,
                                      ).showMenuTooltip,
                                      icon: const Icon(
                                        Icons.more_horiz,
                                        color: Colors.white,
                                      ),
                                      onPressed: () => showAttachmentActions(
                                        context,
                                        api: widget.api,
                                        attachment: widget.images[_index],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!isLinuxDesktop) return content;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _navigate(-1),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _navigate(1),
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): _close,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _saveCurrentImage,
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _copyCurrentImage,
      },
      child: Focus(autofocus: true, child: content),
    );
  }
}

class _ZoomableImage extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final Object? heroTag;
  final ValueChanged<bool>? onZoomChanged;
  final VoidCallback? onToggleChrome;
  const _ZoomableImage({
    required this.api,
    required this.attachment,
    this.heroTag,
    this.onZoomChanged,
    this.onToggleChrome,
  });

  @override
  State<_ZoomableImage> createState() => _ZoomableImageState();
}

class _ZoomableImageState extends State<_ZoomableImage>
    with SingleTickerProviderStateMixin {
  late Future<Uint8List> _future = _load();
  final TransformationController _tc = TransformationController();
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Animation<Matrix4>? _zoomAnim;
  TapDownDetails? _doubleTapDetails;
  Size _viewportSize = Size.zero;
  bool _reportedZoomed = false;

  @override
  void initState() {
    super.initState();
    _anim.addListener(() {
      if (_zoomAnim != null) _tc.value = _zoomAnim!.value;
    });
    _tc.addListener(_onTransformChanged);
  }

  @override
  void dispose() {
    _tc.removeListener(_onTransformChanged);
    _anim.dispose();
    _tc.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final zoomed = _tc.value.getMaxScaleOnAxis() > 1.02;
    if (zoomed == _reportedZoomed) return;
    _reportedZoomed = zoomed;
    if (mounted) setState(() {});
    widget.onZoomChanged?.call(zoomed);
  }

  Future<Uint8List> _load() =>
      MediaCache.instance.attachmentDisplay(widget.api, widget.attachment);

  Matrix4 _clampedTransform(double scale, double tx, double ty) {
    if (scale <= 1.01) return Matrix4.identity();
    var clampedTx = tx;
    var clampedTy = ty;
    if (_viewportSize.width > 0 && _viewportSize.height > 0) {
      final minTx = -_viewportSize.width * (scale - 1);
      final minTy = -_viewportSize.height * (scale - 1);
      clampedTx = tx.clamp(minTx, 0.0);
      clampedTy = ty.clamp(minTy, 0.0);
    }
    return Matrix4.identity()
      ..setEntry(0, 0, scale)
      ..setEntry(1, 1, scale)
      ..setEntry(0, 3, clampedTx)
      ..setEntry(1, 3, clampedTy);
  }

  void _animateTo(Matrix4 target) {
    _zoomAnim = Matrix4Tween(
      begin: _tc.value,
      end: target,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward(from: 0);
  }

  // Double-tap toggles between fit and a 2.5x zoom centered on the tap point,
  // clamped to the viewport bounds so tapping near edges never reveals voids.
  void _handleDoubleTap() {
    final zoomedIn = _tc.value.getMaxScaleOnAxis() > 1.02;
    final Matrix4 target;
    if (zoomedIn) {
      target = Matrix4.identity();
    } else {
      final pos =
          _doubleTapDetails?.localPosition ??
          Offset(_viewportSize.width / 2, _viewportSize.height / 2);
      const scale = 2.5;
      target = _clampedTransform(
        scale,
        -pos.dx * (scale - 1),
        -pos.dy * (scale - 1),
      );
    }
    _animateTo(target);
  }

  void _handlePointerScroll(PointerScrollEvent event) {
    if (!isLinuxDesktop) return;
    final currentScale = _tc.value.getMaxScaleOnAxis();
    final factor = event.scrollDelta.dy < 0 ? 1.18 : (1 / 1.18);
    final nextScale = (currentScale * factor).clamp(1.0, 6.0);
    if ((nextScale - currentScale).abs() < 0.001) return;
    if (nextScale <= 1.01) {
      _tc.value = Matrix4.identity();
      return;
    }
    final ratio = nextScale / currentScale;
    final focal = event.localPosition;
    final cur = _tc.value;
    final nextTx = focal.dx - (focal.dx - cur.entry(0, 3)) * ratio;
    final nextTy = focal.dy - (focal.dy - cur.entry(1, 3)) * ratio;
    _tc.value = _clampedTransform(nextScale, nextTx, nextTy);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List>(
      future: _future,
      initialData: MediaCache.instance.memoryHit(
        MediaCache.previewMediaKey(widget.attachment),
      ),
      builder: (context, snap) {
        if (!snap.hasData && snap.connectionState != ConnectionState.done) {
          return const Center(
            child: CircularProgressIndicator(color: Colors.white),
          );
        }
        if (snap.hasError || snap.data == null) {
          return _ErrorBody(
            name: widget.attachment.displayName,
            onRetry: () => setState(() => _future = _load()),
          );
        }
        final loadingHd = snap.connectionState != ConnectionState.done;
        Widget imageWidget = Image.memory(
          snap.data!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          filterQuality: FilterQuality.medium,
          cacheWidth:
              (MediaQuery.sizeOf(context).width *
                      MediaQuery.devicePixelRatioOf(context) *
                      2)
                  .ceil()
                  .clamp(1, 4096),
          errorBuilder: (_, _, _) {
            return _ErrorBody(
              name: widget.attachment.displayName,
              onRetry: () => setState(() {
                _future = _load();
              }),
            );
          },
        );
        if (widget.heroTag != null) {
          imageWidget = Hero(tag: widget.heroTag!, child: imageWidget);
        }
        return LayoutBuilder(
          builder: (context, constraints) {
            _viewportSize = constraints.biggest;
            return Listener(
              onPointerSignal: (signal) {
                if (signal is PointerScrollEvent) _handlePointerScroll(signal);
              },
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: widget.onToggleChrome,
                    onDoubleTapDown: (d) => _doubleTapDetails = d,
                    onDoubleTap: _handleDoubleTap,
                    onLongPress: () => showAttachmentActions(
                      context,
                      api: widget.api,
                      attachment: widget.attachment,
                    ),
                    child: InteractiveViewer(
                      transformationController: _tc,
                      panEnabled: _reportedZoomed,
                      scaleEnabled: true,
                      minScale: 1.0,
                      maxScale: 6.0,
                      onInteractionStart: (_) {
                        if (_anim.isAnimating) _anim.stop();
                      },
                      onInteractionEnd: (_) {
                        if (_tc.value.getMaxScaleOnAxis() <= 1.02 &&
                            _tc.value != Matrix4.identity()) {
                          _animateTo(Matrix4.identity());
                        }
                      },
                      child: SizedBox.expand(child: Center(child: imageWidget)),
                    ),
                  ),
                  if (loadingHd)
                    const Positioned(
                      right: 16,
                      bottom: 20,
                      child: SafeArea(
                        top: false,
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}

class _ErrorBody extends StatelessWidget {
  final String name;
  final VoidCallback onRetry;
  const _ErrorBody({required this.name, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.broken_image_outlined,
            color: Colors.white70,
            size: 48,
          ),
          const SizedBox(height: 12),
          Text(
            name,
            style: const TextStyle(color: Colors.white70),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(MicaLocalizations.of(context).t('common.retry')),
          ),
        ],
      ),
    );
  }
}

/// C24: full-screen video player for a single video attachment. The stream is
/// fetched with the bearer token in the Authorization header (never in the URL).
/// Failures show a graceful error state — never a blank/broken viewer.
class FullscreenVideo extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  const FullscreenVideo({
    super.key,
    required this.api,
    required this.attachment,
  });

  static Future<void> open(
    BuildContext context, {
    required ApiClient api,
    required AttachmentModel attachment,
  }) {
    if (isLinuxDesktop) {
      return openAttachmentExternally(
        context,
        api: api,
        attachment: attachment,
      );
    }
    return Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, _, _) =>
            FullscreenVideo(api: api, attachment: attachment),
        transitionsBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          );
          return FadeTransition(opacity: curved, child: child);
        },
      ),
    );
  }

  @override
  State<FullscreenVideo> createState() => _FullscreenVideoState();
}

class _FullscreenVideoState extends State<FullscreenVideo>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  VideoPlayerController? _controller;
  File? _playableFile;
  bool _failed = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  int _generation = 0;
  double _dragOffsetY = 0;
  late final AnimationController _dragResetAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
  );
  Animation<double>? _dragResetTween;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dragResetAnim.addListener(() {
      if (_dragResetTween != null && mounted) {
        setState(() => _dragOffsetY = _dragResetTween!.value);
      }
    });
    _init();
  }

  void _animateDragReset() {
    if (_dragOffsetY == 0) return;
    _dragResetTween = Tween<double>(begin: _dragOffsetY, end: 0).animate(
      CurvedAnimation(parent: _dragResetAnim, curve: Curves.easeOutCubic),
    );
    _dragResetAnim.forward(from: 0);
  }

  Future<void> _init() async {
    final generation = ++_generation;
    final previous = _controller;
    setState(() {
      _controller = null;
      _failed = false;
      _controlsVisible = true;
    });
    await previous?.dispose();
    final previousFile = _playableFile;
    _playableFile = null;
    if (previousFile != null && await previousFile.exists()) {
      await previousFile.delete();
    }
    if (!mounted || generation != _generation) return;
    VideoPlayerController? controller;
    File? file;
    try {
      file = await widget.api.downloadPlayableFile(widget.attachment.guid);
      if (!mounted || generation != _generation) {
        await file.delete();
        return;
      }
      _playableFile = file;
      controller = VideoPlayerController.file(file);
      await controller.initialize();
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        await controller.play();
      }
      if (!mounted || generation != _generation) {
        await controller.dispose();
        return;
      }
      setState(() => _controller = controller);
      _scheduleHide();
    } catch (_) {
      await controller?.dispose();
      if (file != null && await file.exists()) await file.delete();
      if (mounted && generation == _generation) setState(() => _failed = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) {
      _hideTimer?.cancel();
      _controller?.pause();
      if (mounted) setState(() => _controlsVisible = true);
    }
  }

  @override
  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
    _hideTimer?.cancel();
    _dragResetAnim.dispose();
    final player = _controller;
    final file = _playableFile;
    unawaited(() async {
      await player?.dispose();
      if (file != null && await file.exists()) await file.delete();
    }());
    super.dispose();
  }

  // Auto-hide the controls a few seconds after they appear while playing.
  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide();
  }

  void _togglePlay() {
    final c = _controller;
    if (c == null) return;
    final ended = c.value.position >= c.value.duration;
    setState(() {
      if (c.value.isPlaying) {
        c.pause();
        _controlsVisible = true; // keep controls visible while paused
      } else {
        if (ended) c.seekTo(Duration.zero);
        c.play();
        _scheduleHide();
      }
    });
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = d.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final glass = maybeIsGlassTheme(context, listen: true);
    final dragFraction = (_dragOffsetY.abs() / 260).clamp(0.0, 1.0);
    final bgOpacity = (1.0 - dragFraction * 0.72).clamp(0.25, 1.0);
    final scale = (1.0 - dragFraction * 0.16).clamp(0.84, 1.0);
    final scaffold = Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgOpacity),
      body: GestureDetector(
        onTap: _failed ? null : _toggleControls,
        onDoubleTap: _failed || controller == null ? null : _togglePlay,
        onVerticalDragStart: (_) => _dragResetAnim.stop(),
        onVerticalDragUpdate: (details) {
          setState(() {
            _dragOffsetY = (_dragOffsetY + details.delta.dy).clamp(
              -260.0,
              360.0,
            );
          });
        },
        onVerticalDragEnd: (details) {
          final velocity = details.primaryVelocity ?? 0;
          if (_dragOffsetY.abs() > 120 || velocity.abs() > 650) {
            Navigator.of(context).pop();
          } else {
            _animateDragReset();
          }
        },
        onVerticalDragCancel: _animateDragReset,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: Transform.scale(
                scale: scale,
                child: Center(
                  child: _failed
                      ? _ErrorBody(
                          name: widget.attachment.displayName,
                          onRetry: _init,
                        )
                      : controller == null
                      ? const CircularProgressIndicator(color: Colors.white)
                      : RepaintBoundary(
                          child: AspectRatio(
                            aspectRatio: controller.value.aspectRatio,
                            child: VideoPlayer(controller),
                          ),
                        ),
                ),
              ),
            ),
            if (controller != null && _dragOffsetY == 0)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, _) => _controls(context, controller),
              )
            else if (controller == null && _dragOffsetY == 0)
              SafeArea(
                child: Align(
                  alignment: Alignment.topLeft,
                  child: glass
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: MicaGlassCircleButton(
                            size: 42,
                            iconColor: Colors.white,
                            icon: const Icon(CupertinoIcons.xmark, size: 20),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        )
                      : IconButton(
                          icon: const Icon(Icons.close, color: Colors.white),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
    if (!glass) return scaffold;
    return GlassTheme(
      data: buildMicaGlassThemeData(
        brightness: Brightness.dark,
        opacity: maybeGlassOpacity(context, listen: true),
        quality: maybeGlassQuality(context, listen: true),
      ),
      child: scaffold,
    );
  }

  Widget _controls(BuildContext context, VideoPlayerController controller) {
    final glass = maybeIsGlassTheme(context, listen: true);
    final ended =
        controller.value.duration > Duration.zero &&
        controller.value.position >= controller.value.duration;
    return Stack(
      children: [
        if (controller.value.isBuffering)
          const Center(child: CircularProgressIndicator(color: Colors.white)),
        // Center play / pause / replay button.
        if (_controlsVisible)
          Center(
            child: glass
                ? MicaGlassCircleButton(
                    size: 64,
                    iconColor: Colors.white,
                    onPressed: _togglePlay,
                    icon: Icon(
                      ended
                          ? CupertinoIcons.arrow_counterclockwise
                          : controller.value.isPlaying
                          ? CupertinoIcons.pause_fill
                          : CupertinoIcons.play_fill,
                      size: 28,
                    ),
                  )
                : IconButton(
                    iconSize: 64,
                    icon: Icon(
                      ended
                          ? Icons.replay_circle_filled
                          : controller.value.isPlaying
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                      color: Colors.white,
                    ),
                    onPressed: _togglePlay,
                  ),
          ),
        // Bottom scrubber + time labels.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: glass
              ? SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: MicaGlassSurface(
                      borderRadius: 24,
                      useOwnLayer: true,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          Text(
                            _fmt(controller.value.position),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                              child: VideoProgressIndicator(
                                controller,
                                allowScrubbing: true,
                                colors: VideoProgressColors(
                                  playedColor: Colors.white,
                                  bufferedColor: Colors.white38,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                            ),
                          ),
                          Text(
                            _fmt(controller.value.duration),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [Colors.black54, Colors.transparent],
                    ),
                  ),
                  child: SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                      child: Row(
                        children: [
                          Text(
                            _fmt(controller.value.position),
                            style: const TextStyle(color: Colors.white),
                          ),
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              child: VideoProgressIndicator(
                                controller,
                                allowScrubbing: true,
                                colors: VideoProgressColors(
                                  playedColor: Colors.white,
                                  bufferedColor: Colors.white38,
                                  backgroundColor: Colors.white24,
                                ),
                              ),
                            ),
                          ),
                          Text(
                            _fmt(controller.value.duration),
                            style: const TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
        ),
        if (_controlsVisible)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: glass
                ? SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          MicaGlassCircleButton(
                            size: 42,
                            iconColor: Colors.white,
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(CupertinoIcons.xmark, size: 20),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.attachment.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                                shadows: [
                                  Shadow(color: Colors.black54, blurRadius: 6),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          MicaGlassCircleButton(
                            size: 42,
                            iconColor: Colors.white,
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).showMenuTooltip,
                            icon: const Icon(
                              CupertinoIcons.ellipsis,
                              size: 20,
                            ),
                            onPressed: () => showAttachmentActions(
                              context,
                              api: widget.api,
                              attachment: widget.attachment,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : Container(
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black54, Colors.transparent],
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          Expanded(
                            child: Text(
                              widget.attachment.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          IconButton(
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).showMenuTooltip,
                            icon: const Icon(
                              Icons.more_horiz,
                              color: Colors.white,
                            ),
                            onPressed: () => showAttachmentActions(
                              context,
                              api: widget.api,
                              attachment: widget.attachment,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
      ],
    );
  }
}
