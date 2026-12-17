import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/l10n/app_localizations.dart';

/// Computes the initial [BoxFit.cover] logical size of an image inside
/// [frameSize] so panning at 1x zoom can reach the entire source image.
Size computeBackgroundCoverSize(Size imageSize, Size frameSize) {
  if (imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      frameSize.width <= 0 ||
      frameSize.height <= 0) {
    return frameSize;
  }
  final scale = math.max(
    frameSize.width / imageSize.width,
    frameSize.height / imageSize.height,
  );
  return Size(imageSize.width * scale, imageSize.height * scale);
}

/// Returns the centered initial transform placing [coverSize] over [frameSize].
Matrix4 computeCenteredBackgroundTransform(Size coverSize, Size frameSize) {
  final dx = -(coverSize.width - frameSize.width) / 2;
  final dy = -(coverSize.height - frameSize.height) / 2;
  return Matrix4.translationValues(dx, dy, 0);
}

/// Maps the visible crop frame [frameSize] through the inverse of [transform]
/// back to pixel coordinates inside [imageSize].
Rect computeBackgroundCropRect({
  required Size imageSize,
  required Size frameSize,
  required Matrix4 transform,
}) {
  if (imageSize.width <= 0 ||
      imageSize.height <= 0 ||
      frameSize.width <= 0 ||
      frameSize.height <= 0) {
    return Rect.zero;
  }
  final coverSize = computeBackgroundCoverSize(imageSize, frameSize);
  final scale = transform.getMaxScaleOnAxis();
  final safeScale = scale <= 0 || !scale.isFinite ? 1.0 : scale;
  final translation = transform.getTranslation();

  final childLeft = -translation.x / safeScale;
  final childTop = -translation.y / safeScale;
  final childRight = (frameSize.width - translation.x) / safeScale;
  final childBottom = (frameSize.height - translation.y) / safeScale;

  final pxPerLogicalX = imageSize.width / coverSize.width;
  final pxPerLogicalY = imageSize.height / coverSize.height;

  final left = (childLeft * pxPerLogicalX)
      .clamp(0.0, math.max(0.0, imageSize.width - 1.0))
      .toDouble();
  final top = (childTop * pxPerLogicalY)
      .clamp(0.0, math.max(0.0, imageSize.height - 1.0))
      .toDouble();
  final right = (childRight * pxPerLogicalX)
      .clamp(math.min(imageSize.width, left + 1.0), imageSize.width)
      .toDouble();
  final bottom = (childBottom * pxPerLogicalY)
      .clamp(math.min(imageSize.height, top + 1.0), imageSize.height)
      .toDouble();
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Caps the exported crop resolution cleanly at [maxLongEdge] without upscaling.
({int width, int height}) computeBackgroundOutputSize(
  Rect srcRect, {
  int maxLongEdge = 1920,
}) {
  final w = srcRect.width;
  final h = srcRect.height;
  if (w <= 0 || h <= 0) return (width: 1, height: 1);
  final longEdge = math.max(w, h);
  final ratio = longEdge > maxLongEdge ? maxLongEdge / longEdge : 1.0;
  return (
    width: math.max(1, (w * ratio).round()),
    height: math.max(1, (h * ratio).round()),
  );
}

/// Renders the cropped region of [image] into PNG bytes capped at [maxLongEdge].
Future<Uint8List?> cropBackgroundImage(
  ui.Image image, {
  required Size frameSize,
  required Matrix4 transform,
  int maxLongEdge = 1920,
}) async {
  ui.Picture? picture;
  ui.Image? cropped;
  try {
    final imageSize = Size(image.width.toDouble(), image.height.toDouble());
    final srcRect = computeBackgroundCropRect(
      imageSize: imageSize,
      frameSize: frameSize,
      transform: transform,
    );
    final out = computeBackgroundOutputSize(srcRect, maxLongEdge: maxLongEdge);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      image,
      srcRect,
      Rect.fromLTWH(0, 0, out.width.toDouble(), out.height.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    picture = recorder.endRecording();
    cropped = await picture.toImage(out.width, out.height);
    final byteData = await cropped.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
  } finally {
    cropped?.dispose();
    picture?.dispose();
  }
}

/// Interactive full-screen cropper for custom chat wallpapers.
class ChatBackgroundCropScreen extends StatefulWidget {
  final String imagePath;
  final double? targetAspectRatio;

  @visibleForTesting
  final ui.Image? initialImage;

  const ChatBackgroundCropScreen({
    super.key,
    required this.imagePath,
    this.targetAspectRatio,
    this.initialImage,
  });

  static Future<Uint8List?> open(
    BuildContext context,
    String imagePath, {
    double? targetAspectRatio,
  }) {
    return Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ChatBackgroundCropScreen(
          imagePath: imagePath,
          targetAspectRatio: targetAspectRatio,
        ),
      ),
    );
  }

  @override
  State<ChatBackgroundCropScreen> createState() =>
      _ChatBackgroundCropScreenState();
}

class _ChatBackgroundCropScreenState extends State<ChatBackgroundCropScreen> {
  final TransformationController _transform = TransformationController();
  ui.Image? _decodedImage;
  Size? _lastFrameSize;
  bool _loading = true;
  bool _saving = false;
  bool _loadFailed = false;
  bool _showBubbles = true;

  @override
  void initState() {
    super.initState();
    if (widget.initialImage != null) {
      _decodedImage = widget.initialImage;
      _loading = false;
    } else {
      _decodeImage();
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    if (widget.initialImage == null) {
      _decodedImage?.dispose();
    }
    super.dispose();
  }

  Future<void> _decodeImage() async {
    ui.Codec? codec;
    try {
      final bytes = await File(widget.imagePath).readAsBytes();
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _decodedImage = frame.image;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    } finally {
      codec?.dispose();
    }
  }

  double _resolvedAspectRatio(BuildContext context) {
    final explicit = widget.targetAspectRatio;
    if (explicit != null && explicit.isFinite && explicit > 0) {
      return explicit.clamp(0.42, 1.85);
    }
    final size = MediaQuery.sizeOf(context);
    if (size.height <= 0 || size.width <= 0) return 9 / 19.5;
    return (size.width / size.height).clamp(0.42, 1.85);
  }

  void _ensureInitialTransform(Size imageSize, Size frameSize) {
    if (_lastFrameSize == frameSize) return;
    final firstLayout = _lastFrameSize == null;
    _lastFrameSize = frameSize;
    final cover = computeBackgroundCoverSize(imageSize, frameSize);
    final next = computeCenteredBackgroundTransform(cover, frameSize);
    if (firstLayout) {
      _transform.value = next;
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _transform.value = next;
      });
    }
  }

  void _resetTransform() {
    final image = _decodedImage;
    final frameSize = _lastFrameSize;
    if (image == null || frameSize == null) return;
    final cover = computeBackgroundCoverSize(
      Size(image.width.toDouble(), image.height.toDouble()),
      frameSize,
    );
    _transform.value = computeCenteredBackgroundTransform(cover, frameSize);
  }

  Future<void> _confirmCrop() async {
    final image = _decodedImage;
    final frameSize = _lastFrameSize;
    if (_saving || image == null || frameSize == null) return;
    setState(() => _saving = true);
    try {
      final bytes = await cropBackgroundImage(
        image,
        frameSize: frameSize,
        transform: _transform.value,
      );
      if (!mounted) return;
      if (bytes == null) {
        setState(() => _saving = false);
        return;
      }
      Navigator.of(context).pop(bytes);
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final aspectRatio = _resolvedAspectRatio(context);
    final isDarkApp = Theme.of(context).brightness == Brightness.dark;
    final chatVeil = isDarkApp
        ? Colors.black.withValues(alpha: 0.38)
        : Colors.white.withValues(alpha: 0.30);

    return Theme(
      data: ThemeData.dark(useMaterial3: true),
      child: Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          title: Text(strings.t('settings.cropBackground')),
          actions: [
            TextButton(
              onPressed: (_saving || _decodedImage == null)
                  ? null
                  : _confirmCrop,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      strings.t('chat.useCrop'),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Center(
                    child: _loading
                        ? const CircularProgressIndicator(color: Colors.white)
                        : _loadFailed || _decodedImage == null
                        ? Text(
                            strings.t('chat.imageUnusable'),
                            style: const TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          )
                        : AspectRatio(
                            aspectRatio: aspectRatio,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final frameSize = constraints.biggest;
                                final imageSize = Size(
                                  _decodedImage!.width.toDouble(),
                                  _decodedImage!.height.toDouble(),
                                );
                                final coverSize = computeBackgroundCoverSize(
                                  imageSize,
                                  frameSize,
                                );
                                _ensureInitialTransform(imageSize, frameSize);

                                return ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      InteractiveViewer(
                                        transformationController: _transform,
                                        constrained: false,
                                        boundaryMargin: EdgeInsets.zero,
                                        minScale: 1.0,
                                        maxScale: 4.0,
                                        child: SizedBox(
                                          width: coverSize.width,
                                          height: coverSize.height,
                                          child: RawImage(
                                            image: _decodedImage,
                                            fit: BoxFit.fill,
                                            filterQuality: FilterQuality.medium,
                                          ),
                                        ),
                                      ),
                                      if (_showBubbles)
                                        IgnorePointer(
                                          child: ColoredBox(
                                            color: chatVeil,
                                            child: _CropSampleBubbles(
                                              isDark: isDarkApp,
                                              incoming: strings.t(
                                                'settings.bgPreviewIncoming',
                                              ),
                                              outgoing: strings.t(
                                                'settings.bgPreviewOutgoing',
                                              ),
                                            ),
                                          ),
                                        ),
                                      const IgnorePointer(
                                        child: CustomPaint(
                                          painter: _CropGridPainter(),
                                        ),
                                      ),
                                      IgnorePointer(
                                        child: DecoratedBox(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              20,
                                            ),
                                            border: Border.all(
                                              color: Colors.white.withValues(
                                                alpha: 0.78,
                                              ),
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      strings.t('settings.cropBackgroundHint'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: _decodedImage == null
                              ? null
                              : () => setState(
                                  () => _showBubbles = !_showBubbles,
                                ),
                          style: TextButton.styleFrom(
                            foregroundColor: _showBubbles
                                ? Colors.white
                                : Colors.white60,
                            backgroundColor: _showBubbles
                                ? Colors.white.withValues(alpha: 0.16)
                                : Colors.white.withValues(alpha: 0.06),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          icon: Icon(
                            _showBubbles
                                ? CupertinoIcons.chat_bubble_2_fill
                                : CupertinoIcons.chat_bubble_2,
                            size: 16,
                          ),
                          label: Text(
                            strings.t('settings.cropPreviewBubbles'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        TextButton.icon(
                          onPressed: _decodedImage == null
                              ? null
                              : _resetTransform,
                          style: TextButton.styleFrom(
                            foregroundColor: Colors.white,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.08,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          icon: const Icon(Icons.refresh, size: 16),
                          label: Text(strings.t('settings.cropReset')),
                        ),
                      ],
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

class _CropSampleBubbles extends StatelessWidget {
  final bool isDark;
  final String incoming;
  final String outgoing;

  const _CropSampleBubbles({
    required this.isDark,
    required this.incoming,
    required this.outgoing,
  });

  @override
  Widget build(BuildContext context) {
    final incomingBg = isDark
        ? const Color(0xFF2C2C2E).withValues(alpha: 0.90)
        : Colors.white.withValues(alpha: 0.92);
    final incomingFg = isDark ? Colors.white : const Color(0xFF1C1C1E);
    const outgoingBg = Color(0xFF007AFF);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: incomingBg,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  topRight: Radius.circular(16),
                  bottomRight: Radius.circular(16),
                  bottomLeft: Radius.circular(6),
                ),
              ),
              child: Text(
                incoming,
                style: TextStyle(
                  color: incomingFg,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: const BoxDecoration(
                color: outgoingBg,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(16),
                  topRight: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                  bottomRight: Radius.circular(6),
                ),
              ),
              child: Text(
                outgoing,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CropGridPainter extends CustomPainter {
  const _CropGridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.24)
      ..strokeWidth = 0.75;
    for (var i = 1; i <= 2; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
