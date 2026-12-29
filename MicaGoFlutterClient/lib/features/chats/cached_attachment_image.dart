import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import '../../core/network/api_client.dart';
import '../../core/storage/media_cache.dart';
import 'models/message_model.dart';

/// Shared attachment preview image loader backed by [MediaCache].
///
/// Reads synchronous [MediaCache.memoryHit] first so scrolled-in tiles paint
/// immediately without placeholder flicker, then falls back to a
/// generation-guarded [MediaCache.attachmentPreview] fetch.
class CachedAttachmentImage extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;

  /// When true, avoids fetching and immediately renders [errorBuilder].
  final bool skipLoad;

  /// When true, keeps displaying previously loaded bytes while a `local-*`
  /// optimistic attachment promotes to its confirmed server guid.
  final bool keepPreviousOnLocalPromotion;

  final Widget Function(BuildContext context, Uint8List bytes) builder;
  final WidgetBuilder placeholderBuilder;
  final WidgetBuilder errorBuilder;

  const CachedAttachmentImage({
    super.key,
    required this.api,
    required this.attachment,
    required this.builder,
    required this.placeholderBuilder,
    required this.errorBuilder,
    this.skipLoad = false,
    this.keepPreviousOnLocalPromotion = false,
  });

  @override
  State<CachedAttachmentImage> createState() => _CachedAttachmentImageState();
}

class _CachedAttachmentImageState extends State<CachedAttachmentImage> {
  Uint8List? _bytes;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant CachedAttachmentImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldKey = MediaCache.previewMediaKey(oldWidget.attachment);
    final newKey = MediaCache.previewMediaKey(widget.attachment);
    if (oldWidget.api != widget.api ||
        oldKey != newKey ||
        oldWidget.skipLoad != widget.skipLoad) {
      final keepPrevious =
          widget.keepPreviousOnLocalPromotion &&
          oldWidget.attachment.guid.startsWith('local-');
      if (!keepPrevious && oldWidget.attachment.guid != widget.attachment.guid) {
        _bytes = null;
      }
      _failed = false;
      _load();
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    if (widget.skipLoad) {
      _failed = true;
      return;
    }
    final key = MediaCache.previewMediaKey(widget.attachment);
    final hit = MediaCache.instance.memoryHit(key);
    _failed = false;
    if (hit != null) {
      if (hit.isEmpty) {
        _failed = true;
      } else {
        _bytes = hit;
      }
      return;
    }
    try {
      final bytes = await MediaCache.instance.attachmentPreview(
        widget.api,
        widget.attachment,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        if (bytes.isEmpty) {
          _failed = true;
        } else {
          _bytes = bytes;
          _failed = false;
        }
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null && bytes.isNotEmpty) {
      return widget.builder(context, bytes);
    }
    if (_failed) {
      return widget.errorBuilder(context);
    }
    return widget.placeholderBuilder(context);
  }
}
