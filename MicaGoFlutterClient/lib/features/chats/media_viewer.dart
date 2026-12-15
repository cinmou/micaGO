import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:video_player/video_player.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/media_cache.dart';
import '../../core/ui/glass_theme_widgets.dart';
import 'attachment_views.dart';
import 'models/message_model.dart';

/// Full-screen media viewer (Part H): dim background, pinch-zoom, swipe between
/// multiple images, loading + error states. Bytes are fetched via the API
/// client (token travels in the Authorization header, never in a URL or log).
class MediaGalleryViewer extends StatefulWidget {
  final ApiClient api;
  final List<AttachmentModel> images;
  final int initialIndex;
  final Object? heroTag;

  const MediaGalleryViewer({
    super.key,
    required this.api,
    required this.images,
    this.initialIndex = 0,
    this.heroTag,
  });

  static Future<void> open(
    BuildContext context, {
    required ApiClient api,
    required List<AttachmentModel> images,
    int initialIndex = 0,
    Object? heroTag,
  }) {
    return Navigator.of(context).push(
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

class _MediaGalleryViewerState extends State<MediaGalleryViewer> {
  late final PageController _page = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;
  bool _imageZoomed = false;
  double _dragOffsetY = 0;

  @override
  void initState() {
    super.initState();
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
    _page.dispose();
    super.dispose();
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
    final content = Scaffold(
      backgroundColor: Colors.black.withValues(alpha: bgOpacity),
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: _imageZoomed
            ? null
            : (details) {
                setState(() {
                  _dragOffsetY = (_dragOffsetY + details.delta.dy).clamp(
                    -260.0,
                    360.0,
                  );
                });
              },
        onVerticalDragEnd: _imageZoomed
            ? null
            : (details) {
                final velocity = details.primaryVelocity ?? 0;
                if (_dragOffsetY.abs() > 120 || velocity.abs() > 650) {
                  Navigator.of(context).pop();
                } else {
                  setState(() => _dragOffsetY = 0);
                }
              },
        onVerticalDragCancel: () {
          if (_dragOffsetY != 0) setState(() => _dragOffsetY = 0);
        },
        child: Stack(
          children: [
            Transform.translate(
              offset: Offset(0, _dragOffsetY),
              child: Transform.scale(
                scale: scale,
                child: PageView.builder(
                  controller: _page,
                  physics: _imageZoomed || _dragOffsetY != 0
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
                  },
                  itemBuilder: (context, i) => _ZoomableImage(
                    api: widget.api,
                    attachment: widget.images[i],
                    heroTag: i == widget.initialIndex ? widget.heroTag : null,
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
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton.filledTonal(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).previousPageTooltip,
                      onPressed: _index > 0 ? () => _navigate(-1) : null,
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
          // Top bar: close + counter, over a subtle gradient for legibility.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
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
                              onPressed: () => Navigator.of(context).pop(),
                              icon: const Icon(CupertinoIcons.xmark, size: 20),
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
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                          // C24: show the current file's name in the viewer.
                          Expanded(
                            child: Text(
                              widget.images[_index].displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          if (isLinuxDesktop)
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
                          if (multi)
                            Padding(
                              padding: const EdgeInsets.only(right: 16),
                              child: Text(
                                '${_index + 1} / ${widget.images.length}',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
          ),
        ],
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
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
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
  const _ZoomableImage({
    required this.api,
    required this.attachment,
    this.heroTag,
    this.onZoomChanged,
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
    widget.onZoomChanged?.call(zoomed);
  }

  Future<Uint8List> _load() =>
      MediaCache.instance.attachmentDisplay(widget.api, widget.attachment);

  // Double-tap toggles between fit and a 2.5x zoom centered on the tap point,
  // animated — the mature gallery behavior.
  void _handleDoubleTap() {
    final zoomedIn = _tc.value.getMaxScaleOnAxis() > 1.01;
    final Matrix4 target;
    if (zoomedIn) {
      target = Matrix4.identity();
    } else {
      final pos = _doubleTapDetails?.localPosition ?? Offset.zero;
      const scale = 2.5;
      // Scale on the diagonal + translate in the last column (avoids the
      // deprecated Matrix4.translate/scale helpers).
      target = Matrix4.identity()
        ..setEntry(0, 0, scale)
        ..setEntry(1, 1, scale)
        ..setEntry(0, 3, -pos.dx * (scale - 1))
        ..setEntry(1, 3, -pos.dy * (scale - 1));
    }
    _zoomAnim = Matrix4Tween(
      begin: _tc.value,
      end: target,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOut));
    _anim.forward(from: 0);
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
    _tc.value = Matrix4.identity()
      ..setEntry(0, 0, nextScale)
      ..setEntry(1, 1, nextScale)
      ..setEntry(0, 3, nextTx)
      ..setEntry(1, 3, nextTy);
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
        return Listener(
          onPointerSignal: (signal) {
            if (signal is PointerScrollEvent) _handlePointerScroll(signal);
          },
          child: Stack(
            children: [
              GestureDetector(
                onDoubleTapDown: (d) => _doubleTapDetails = d,
                onDoubleTap: _handleDoubleTap,
                onLongPress: () => showAttachmentActions(
                  context,
                  api: widget.api,
                  attachment: widget.attachment,
                ),
                child: InteractiveViewer(
                  transformationController: _tc,
                  minScale: 1,
                  maxScale: 6,
                  child: Center(child: imageWidget),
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
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) =>
            FullscreenVideo(api: api, attachment: attachment),
      ),
    );
  }

  @override
  State<FullscreenVideo> createState() => _FullscreenVideoState();
}

class _FullscreenVideoState extends State<FullscreenVideo>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  File? _playableFile;
  bool _failed = false;
  bool _controlsVisible = true;
  Timer? _hideTimer;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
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
    final scaffold = Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTap: _failed ? null : _toggleControls,
        behavior: HitTestBehavior.opaque,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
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
            if (controller != null)
              ValueListenableBuilder<VideoPlayerValue>(
                valueListenable: controller,
                builder: (context, value, _) => _controls(context, controller),
              )
            else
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
                        ],
                      ),
                    ),
                  ),
          ),
      ],
    );
  }
}
