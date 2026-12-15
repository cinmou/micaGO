import '../../core/ui/app_dialog.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/storage/media_cache.dart';
import '../../core/ui/top_banner.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/linux_context_actions.dart';
import 'media_viewer.dart';
import 'models/message_model.dart';
import 'url_preview.dart';

/// Renders a single attachment in a message bubble, choosing the right view by
/// kind. Sending is handled by the composer attachment flow.
///
/// [imageSiblings] are all image attachments in the same message; tapping an
/// image opens the full-screen gallery at this image's [imageIndex] so the user
/// can swipe between them.
class AttachmentView extends StatelessWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final List<AttachmentModel> imageSiblings;
  final int imageIndex;

  /// C64: when set, tile long-presses call this (the thread routes it into the
  /// unified message action menu) instead of the legacy attachment sheet.
  final void Function(Offset globalPosition, AttachmentModel attachment)?
  onLongPress;

  const AttachmentView({
    super.key,
    required this.api,
    required this.attachment,
    this.imageSiblings = const [],
    this.imageIndex = 0,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return KeyedSubtree(
      key:
          attachment.canRenderInlineImage &&
              !attachment.isStickerLike &&
              !attachment.isVideo
          ? const ValueKey('inline-image')
          : ValueKey((api, MediaCache.previewMediaKey(attachment))),
      child: LinuxContextActions(
        onOpen: (position) => _tileLongPress(
          context,
          onLongPress == null ? null : (p) => onLongPress!(p, attachment),
          position,
          api: api,
          attachment: attachment,
        ),
        child: _buildAttachment(context),
      ),
    );
  }

  Widget _buildAttachment(BuildContext context) {
    final overrideAll = onLongPress;
    final override = overrideAll == null
        ? null
        : (Offset position) => overrideAll(position, attachment);
    if (attachment.isOpaquePreviewPayload) {
      return const SizedBox.shrink();
    }
    // C32: stickers (incl. third-party iMessage sticker packs) are handled first
    // and always as a sticker — we try to render the image and, if that fails,
    // show a clean "Sticker" placeholder rather than a broken file/“TIFF” card.
    if (attachment.isStickerLike) {
      return _StickerAttachment(
        api: api,
        attachment: attachment,
        onLongPress: override,
      );
    }
    // A video preview URL points to its poster image, not to an image
    // attachment. Route video before image so incomplete legacy metadata still
    // opens the player when the filename/UTI identifies a movie.
    if (attachment.isVideo) {
      return _VideoAttachment(
        api: api,
        attachment: attachment,
        onLongPress: override,
      );
    }
    if (attachment.canRenderInlineImage) {
      return _ImageAttachment(
        api: api,
        attachment: attachment,
        siblings: imageSiblings.isEmpty ? [attachment] : imageSiblings,
        index: imageIndex,
        onLongPress: override,
      );
    }
    if (attachment.isImage && attachment.needsPreviewConversion) {
      return _PreviewUnavailableAttachment(
        api: api,
        attachment: attachment,
        onLongPress: override,
      );
    }
    if (attachment.isAudio) {
      if (isLinuxDesktop) {
        return _LinuxAudioAttachment(
          api: api,
          attachment: attachment,
          onLongPress: override,
        );
      }
      return _AudioAttachment(
        api: api,
        attachment: attachment,
        onLongPress: override,
      );
    }
    if (attachment.isLocation) {
      return _LocationAttachment(api: api, attachment: attachment);
    }
    if (attachment.isLinkPreview) {
      return _LinkAttachment(attachment: attachment);
    }
    return _FileAttachment(
      api: api,
      attachment: attachment,
      onLongPress: override,
    );
  }
}

enum AttachmentAction { save, share, open }

/// C64: tiles route long-press to the unified message menu when the thread
/// provided an override; standalone contexts (details grid, viewers) keep the
/// legacy sheet.
void _tileLongPress(
  BuildContext context,
  void Function(Offset)? override,
  Offset globalPosition, {
  required ApiClient api,
  required AttachmentModel attachment,
}) {
  if (override != null) {
    override(globalPosition);
    return;
  }
  showAttachmentActions(context, api: api, attachment: attachment);
}

/// C64: runs one attachment action directly (used by the unified message
/// action menu; the legacy [showAttachmentActions] sheet also dispatches here).
Future<void> runAttachmentAction(
  BuildContext context, {
  required ApiClient api,
  required AttachmentModel attachment,
  required AttachmentAction action,
}) async {
  switch (action) {
    case AttachmentAction.save:
      await _saveAttachment(context, api: api, attachment: attachment);
    case AttachmentAction.share:
      await _shareAttachment(context, api: api, attachment: attachment);
    case AttachmentAction.open:
      await openAttachmentExternally(context, api: api, attachment: attachment);
  }
}

Future<void> showAttachmentActions(
  BuildContext context, {
  required ApiClient api,
  required AttachmentModel attachment,
}) async {
  final strings = MicaLocalizations.of(context);
  final action = await showAppBottomSheet<AttachmentAction>(
    context: context,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.file_download_outlined),
              title: Text(strings.t('chat.saveAttachment')),
              subtitle: Text(attachment.displayName),
              onTap: () =>
                  Navigator.of(sheetContext).pop(AttachmentAction.save),
            ),
            ListTile(
              leading: const Icon(Icons.ios_share_outlined),
              title: Text(strings.t('chat.shareAttachment')),
              onTap: () =>
                  Navigator.of(sheetContext).pop(AttachmentAction.share),
            ),
            ListTile(
              leading: const Icon(Icons.open_in_new_outlined),
              title: Text(strings.t('chat.openAttachment')),
              onTap: () =>
                  Navigator.of(sheetContext).pop(AttachmentAction.open),
            ),
          ],
        ),
      );
    },
  );
  if (!context.mounted || action == null) return;
  await runAttachmentAction(
    context,
    api: api,
    attachment: attachment,
    action: action,
  );
}

Future<void> _saveAttachment(
  BuildContext context, {
  required ApiClient api,
  required AttachmentModel attachment,
}) async {
  final strings = MicaLocalizations.of(context);
  try {
    TopBanner.show(context, strings.t('chat.savingAttachment'));
    final bytes = await MediaCache.instance.attachmentFull(
      api,
      attachment.guid,
    );
    if (!context.mounted) return;

    final fileName = _attachmentSaveName(attachment);
    String? path;
    try {
      path = await FilePicker.platform.saveFile(
        dialogTitle: strings.t('chat.saveAttachment'),
        fileName: fileName,
        bytes: bytes,
      );
    } on UnsupportedError {
      path = await FilePicker.platform.saveFile(
        dialogTitle: strings.t('chat.saveAttachment'),
        fileName: fileName,
      );
      if (path != null) {
        await File(path).writeAsBytes(bytes, flush: true);
      }
    }
    if (!context.mounted || path == null) return;
    TopBanner.show(context, strings.t('chat.attachmentSaved'));
  } catch (_) {
    if (!context.mounted) return;
    TopBanner.show(
      context,
      strings.t('chat.attachmentSaveFailed'),
      kind: TopBannerKind.error,
    );
  }
}

Future<File> _writeTempAttachment({
  required ApiClient api,
  required AttachmentModel attachment,
}) async {
  final bytes = await MediaCache.instance.attachmentFull(api, attachment.guid);
  final dir = await getTemporaryDirectory();
  final folder = isLinuxDesktop
      ? await dir.createTemp('micago-media-')
      : Directory('${dir.path}/micago-attachments');
  if (!await folder.exists()) {
    await folder.create(recursive: true);
  }
  final file = File('${folder.path}/${_attachmentSaveName(attachment)}');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

Future<void> _shareAttachment(
  BuildContext context, {
  required ApiClient api,
  required AttachmentModel attachment,
}) async {
  final strings = MicaLocalizations.of(context);
  try {
    final file = await _writeTempAttachment(api: api, attachment: attachment);
    if (!context.mounted) return;
    await Share.shareXFiles(
      [XFile(file.path, mimeType: attachment.mimeType)],
      subject: attachment.displayName,
      fileNameOverrides: [_attachmentSaveName(attachment)],
    );
  } catch (_) {
    if (!context.mounted) return;
    TopBanner.show(
      context,
      strings.t('chat.attachmentShareFailed'),
      kind: TopBannerKind.error,
    );
  }
}

Future<void> openAttachmentExternally(
  BuildContext context, {
  required ApiClient api,
  required AttachmentModel attachment,
}) async {
  final strings = MicaLocalizations.of(context);
  try {
    final file = await _writeTempAttachment(api: api, attachment: attachment);
    if (isLinuxDesktop) {
      final opened = await launchUrl(
        Uri.file(file.path),
        mode: LaunchMode.externalApplication,
      );
      if (!opened) throw StateError('No application could open the attachment');
      return;
    }
    final result = await OpenFilex.open(file.path, type: attachment.mimeType);
    if (!context.mounted || result.type == ResultType.done) return;
    TopBanner.show(
      context,
      result.message.isNotEmpty
          ? result.message
          : strings.t('chat.attachmentOpenFailed'),
      kind: TopBannerKind.error,
    );
  } catch (_) {
    if (!context.mounted) return;
    TopBanner.show(
      context,
      strings.t('chat.attachmentOpenFailed'),
      kind: TopBannerKind.error,
    );
  }
}

String _attachmentSaveName(AttachmentModel attachment) {
  final display = attachment.displayName.trim();
  var name = display.isEmpty || display == 'Attachment'
      ? 'attachment-${attachment.guid}'
      : display.split(RegExp(r'[/\\]')).last;
  name = name.replaceAll(RegExp(r'[\x00-\x1F<>:"|?*]'), '_').trim();
  if (name.isEmpty) name = 'attachment-${attachment.guid}';
  if (!name.contains('.')) {
    final ext = _extensionFor(attachment);
    if (ext != null) name = '$name$ext';
  }
  return name;
}

String? _extensionFor(AttachmentModel attachment) {
  final mime = attachment.mimeType ?? attachment.originalMimeType ?? '';
  if (attachment.isVoiceMessage) return '.caf';
  if (mime == 'image/jpeg') return '.jpg';
  if (mime == 'image/png') return '.png';
  if (mime == 'image/gif') return '.gif';
  if (mime == 'image/heic' || mime == 'image/heif') return '.heic';
  if (mime == 'image/tiff') return '.tiff';
  if (mime == 'video/quicktime') return '.mov';
  if (mime == 'video/mp4') return '.mp4';
  if (mime == 'audio/x-m4a' || mime == 'audio/mp4') return '.m4a';
  if (mime == 'audio/x-caf') return '.caf';
  if (mime == 'application/pdf') return '.pdf';
  return null;
}

class _LinkAttachment extends StatelessWidget {
  final AttachmentModel attachment;
  const _LinkAttachment({required this.attachment});

  @override
  Widget build(BuildContext context) {
    return UrlPreviewCard(url: attachment.displayName, compact: true);
  }
}

/// C37: an iMessage shared-location attachment. Apple stores it as a small
/// vlocation text payload carrying an Apple Maps URL; we fetch it, extract the
/// URL, and offer "Open in Maps". A clean card — never a raw/broken file card.
class _LocationAttachment extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  const _LocationAttachment({required this.api, required this.attachment});

  @override
  State<_LocationAttachment> createState() => _LocationAttachmentState();
}

class _LocationAttachmentState extends State<_LocationAttachment> {
  late final Future<Uri?> _future = _loadMapUrl();

  Future<Uri?> _loadMapUrl() async {
    try {
      final bytes = await MediaCache.instance.attachmentFull(
        widget.api,
        widget.attachment.guid,
      );
      final text = utf8.decode(bytes, allowMalformed: true);
      // The vlocation body contains an Apple Maps URL (and/or a geo: URI).
      final match = RegExp(
        r'(?:https?:\/\/[^\s<>"]*maps[^\s<>"]+|geo:[-0-9.,?&=]+)',
        caseSensitive: false,
      ).firstMatch(text);
      if (match != null) {
        return Uri.tryParse(match.group(0)!.replaceAll(r'\', ''));
      }
    } catch (_) {
      // Fall through to a no-link card.
    }
    return null;
  }

  Future<void> _open(Uri url) async {
    try {
      await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {
      /* best-effort */
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return FutureBuilder<Uri?>(
      future: _future,
      builder: (context, snap) {
        final url = snap.data;
        return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: url == null ? null : () => _open(url),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.location_on, color: scheme.primary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          MicaLocalizations.of(context).t('chat.location'),
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                        Text(
                          url == null
                              ? MicaLocalizations.of(context).t('chat.location')
                              : MicaLocalizations.of(
                                  context,
                                ).t('chat.openInMaps'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (url != null)
                    Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// C24: a video attachment preview — same inline thumbnail treatment as images,
/// with a play affordance over the server-provided Quick Look preview. The video
/// player is still only created on demand in the full-screen viewer.
class _VideoAttachment extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _VideoAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  State<_VideoAttachment> createState() => _VideoAttachmentState();
}

class _VideoAttachmentState extends State<_VideoAttachment> {
  Uint8List? _bytes;
  Future<Uint8List>? _future;

  @override
  void initState() {
    super.initState();
    final cacheKey = MediaCache.previewMediaKey(widget.attachment);
    final cached = MediaCache.instance.memoryHit(cacheKey);
    if (cached != null) {
      _bytes = cached;
    } else {
      _future = _loadBytes();
    }
  }

  Future<Uint8List> _loadBytes() =>
      MediaCache.instance.attachmentPreview(widget.api, widget.attachment);

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null && bytes.isNotEmpty) return _preview(context, bytes);
    final placeholderWidth = MediaQuery.sizeOf(context).width * 0.58;
    final placeholder = _MediaLoadingPlaceholder(
      width: placeholderWidth,
      height: 200,
      icon: Icons.videocam_outlined,
    );
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return placeholder;
        }
        final bytes = snap.data;
        if (snap.hasError || bytes == null || bytes.isEmpty) {
          return _VideoFallbackCard(
            api: widget.api,
            attachment: widget.attachment,
            onLongPress: widget.onLongPress,
          );
        }
        return _preview(context, bytes);
      },
    );
  }

  Widget _preview(BuildContext context, Uint8List bytes) {
    final boxMaxWidth = MediaQuery.sizeOf(context).width * 0.82;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final decodeWidth = (boxMaxWidth * dpr).round().clamp(200, 900);
    return GestureDetector(
      onTap: () => FullscreenVideo.open(
        context,
        api: widget.api,
        attachment: widget.attachment,
      ),
      onLongPressStart: (d) => _tileLongPress(
        context,
        widget.onLongPress,
        d.globalPosition,
        api: widget.api,
        attachment: widget.attachment,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: 306,
          maxWidth: MediaQuery.sizeOf(context).width * 0.738,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Image.memory(
                bytes,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                cacheWidth: decodeWidth,
                filterQuality: FilterQuality.low,
                errorBuilder: (_, _, _) => _VideoFallbackCard(
                  api: widget.api,
                  attachment: widget.attachment,
                  onLongPress: widget.onLongPress,
                ),
              ),
              Container(
                width: 54,
                height: 54,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.38),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: Colors.white,
                  size: 38,
                ),
              ),
              Positioned(
                left: 8,
                right: 8,
                bottom: 8,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.42),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      child: Text(
                        widget.attachment.totalBytes > 0
                            ? _formatSize(widget.attachment.totalBytes)
                            : MicaLocalizations.of(context).t('chat.video'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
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
  }
}

class _VideoFallbackCard extends StatelessWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _VideoFallbackCard({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () =>
          FullscreenVideo.open(context, api: api, attachment: attachment),
      onLongPressStart: (d) => _tileLongPress(
        context,
        onLongPress,
        d.globalPosition,
        api: api,
        attachment: attachment,
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.play_circle_fill, color: scheme.primary, size: 30),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    attachment.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    attachment.totalBytes > 0
                        ? 'Video · ${_formatSize(attachment.totalBytes)}'
                        : 'Video · tap to play',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// C69: skeleton shown while media bytes load (memory miss → disk/network).
/// Shaped like a media bubble so loaded pixels can reveal over it inside the
/// same frame instead of replacing it or opening a second visual bubble.
class _MediaLoadingPlaceholder extends StatelessWidget {
  final double width;
  final double height;
  final double radius;
  final IconData icon;
  const _MediaLoadingPlaceholder({
    required this.width,
    required this.height,
    this.radius = 12,
    this.icon = Icons.image_outlined,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: ColoredBox(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          child: Center(
            child: Icon(
              icon,
              size: 30,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
            ),
          ),
        ),
      ),
    );
  }
}

class _StickerAttachment extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _StickerAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  State<_StickerAttachment> createState() => _StickerAttachmentState();
}

class _StickerAttachmentState extends State<_StickerAttachment> {
  // Use already-cached bytes synchronously so scrolling back doesn't flash a
  // spinner before the sticker reappears (C51).
  Uint8List? _bytes;
  Future<Uint8List>? _future;
  bool _visible = true;

  @override
  void initState() {
    super.initState();
    final cacheKey = MediaCache.previewMediaKey(widget.attachment);
    final cached = MediaCache.instance.memoryHit(cacheKey);
    if (cached != null) {
      _bytes = cached;
    } else {
      _future = _load();
    }
  }

  Future<Uint8List> _load() =>
      MediaCache.instance.attachmentPreview(widget.api, widget.attachment);

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return bytes.isEmpty ? const _StickerPlaceholder() : _sticker(bytes);
    }
    const placeholder = _MediaLoadingPlaceholder(
      width: 120,
      height: 120,
      radius: 14,
      icon: Icons.auto_awesome_outlined,
    );
    return FutureBuilder<Uint8List>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return placeholder;
        }
        if (snap.hasError || snap.data == null || snap.data!.isEmpty) {
          return const _StickerPlaceholder();
        }
        return _sticker(snap.data!);
      },
    );
  }

  Widget _sticker(Uint8List bytes) {
    return GestureDetector(
      onTap: () => setState(() => _visible = !_visible),
      onLongPressStart: (d) => _tileLongPress(
        context,
        widget.onLongPress,
        d.globalPosition,
        api: widget.api,
        attachment: widget.attachment,
      ),
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 150),
        opacity: _visible ? 1 : 0.25,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 144, maxWidth: 144),
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            cacheWidth: 288,
            filterQuality: FilterQuality.none,
            errorBuilder: (_, _, _) => const _StickerPlaceholder(),
          ),
        ),
      ),
    );
  }
}

/// Clean fallback for an un-renderable sticker — a small labelled chip, never a
/// broken/empty file card.
class _StickerPlaceholder extends StatelessWidget {
  const _StickerPlaceholder();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.auto_awesome_outlined,
            size: 18,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Text(
            MicaLocalizations.of(context).t('chat.sticker'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
      ),
    );
  }
}

class _PreviewUnavailableAttachment extends StatelessWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _PreviewUnavailableAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      onLongPressStart: (d) => _tileLongPress(
        context,
        onLongPress,
        d.globalPosition,
        api: api,
        attachment: attachment,
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_not_supported_outlined,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(MicaLocalizations.of(context).t('chat.tiffImage')),
                  Text(
                    MicaLocalizations.of(context).t('chat.previewUnavailable'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (attachment.displayName != 'Attachment')
                    Text(
                      attachment.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  if (attachment.totalBytes > 0)
                    Text(
                      _formatSize(attachment.totalBytes),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImageAttachment extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final List<AttachmentModel> siblings;
  final int index;
  final void Function(Offset)? onLongPress;
  const _ImageAttachment({
    required this.api,
    required this.attachment,
    required this.siblings,
    required this.index,
    this.onLongPress,
  });

  @override
  State<_ImageAttachment> createState() => _ImageAttachmentState();
}

/// Computes a visually balanced bubble size for a chat image across portrait,
/// square, landscape, and extreme aspect ratios.
///
/// Tall portraits keep the 306px ceiling (e.g. 1:2 -> 153x306), while square
/// images shrink to a 228x228 cap and wide images cap at 276px width so no
/// orientation dominates the timeline.
Size computeChatImageSize({
  required double? rawAspect,
  required double availableWidth,
}) {
  final bubbleMaxWidth = availableWidth.clamp(0.0, 276.0);
  if (rawAspect == null || !rawAspect.isFinite || rawAspect <= 0) {
    final width = (200.0 * (4 / 3)).clamp(0.0, bubbleMaxWidth);
    return Size(width, width / (4 / 3));
  }
  final aspect = rawAspect.clamp(0.45, 2.2);
  // Smoothly reduce max height from 306 (portrait <= 0.5) to 228 (square >= 1.0)
  // so 1:1 images match the visual area of portrait photos instead of becoming
  // oversized 306x306 blocks.
  final squareBlend = ((aspect - 0.5) / 0.5).clamp(0.0, 1.0);
  final maxHeight = 306.0 - 78.0 * squareBlend;
  final width = (maxHeight * aspect).clamp(0.0, bubbleMaxWidth);
  return Size(width, width / aspect);
}

class _ImageAttachmentState extends State<_ImageAttachment> {
  final Object _heroTag = UniqueKey();
  Uint8List? _bytes;
  double? _aspect;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _ImageAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.api != widget.api ||
        MediaCache.previewMediaKey(oldWidget.attachment) !=
            MediaCache.previewMediaKey(widget.attachment)) {
      if (!oldWidget.attachment.guid.startsWith('local-') &&
          oldWidget.attachment.guid != widget.attachment.guid) {
        _bytes = null;
        _aspect = null;
      }
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final attachment = widget.attachment;
    final cache = MediaCache.instance;
    final key = MediaCache.previewMediaKey(attachment);
    _failed = false;
    final cachedAspect = cache.aspectRatioFor(key);
    _aspect ??= cachedAspect;
    final cachedBytes = cache.memoryHit(key);
    if (cachedBytes != null && cachedAspect != null) {
      _bytes = cachedBytes;
      _aspect ??= cachedAspect;
      return;
    }
    try {
      final bytes =
          cachedBytes ?? await cache.attachmentPreview(widget.api, attachment);
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      late double aspect;
      try {
        final descriptor = await ui.ImageDescriptor.encoded(buffer);
        try {
          aspect = descriptor.width / descriptor.height;
        } finally {
          descriptor.dispose();
        }
      } finally {
        buffer.dispose();
      }
      cache.rememberAspectRatio(key, aspect);
      if (!mounted || generation != _generation) return;
      setState(() {
        _aspect ??= aspect;
        _bytes = bytes;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = (MediaQuery.sizeOf(context).width * 0.738).clamp(
          0.0,
          constraints.maxWidth,
        );
        final isLongImage = _aspect != null && _aspect! < 0.40;
        final size = computeChatImageSize(
          rawAspect: _aspect,
          availableWidth: maxWidth,
        );
        final width = size.width;
        final height = size.height;
        final bytes = _bytes;
        final placeholder = _MediaLoadingPlaceholder(
          width: width,
          height: height,
        );
        final imageBox = SizedBox(
          width: width,
          height: height,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (_failed)
                  const Center(child: Icon(Icons.broken_image_outlined))
                else if (bytes == null)
                  placeholder
                else
                  Image.memory(
                    bytes,
                    width: width,
                    height: height,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    cacheWidth:
                        (width * MediaQuery.devicePixelRatioOf(context))
                            .round()
                            .clamp(1, 1280),
                    filterQuality: FilterQuality.medium,
                    frameBuilder: (context, child, frame, synchronous) =>
                        frame != null || synchronous ? child : placeholder,
                    errorBuilder: (_, _, _) => const Center(
                      child: Icon(Icons.broken_image_outlined),
                    ),
                  ),
                if (isLongImage && !_failed && bytes != null)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.56),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        child: Text(
                          MicaLocalizations.of(context).t('chat.longImage'),
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
        return GestureDetector(
          onTap: _failed
              ? () {
                  setState(() {
                    _load();
                  });
                }
              : () => MediaGalleryViewer.open(
                  context,
                  api: widget.api,
                  images: widget.siblings,
                  initialIndex: widget.index,
                  heroTag: _heroTag,
                ),
          onLongPressStart: (details) => _tileLongPress(
            context,
            widget.onLongPress,
            details.globalPosition,
            api: widget.api,
            attachment: widget.attachment,
          ),
          child: Hero(tag: _heroTag, child: imageBox),
        );
      },
    );
  }
}

/// Compact multi-image album grid (2/3/4/5-9+ photos) matching Telegram/WeChat
/// chat timelines instead of stacking photos vertically.
class MediaAlbumGrid extends StatelessWidget {
  final ApiClient api;
  final List<AttachmentModel> images;
  final List<AttachmentModel> galleryImages;
  final int Function(AttachmentModel) galleryIndexFor;
  final void Function(Offset globalPosition, AttachmentModel attachment)?
  onLongPress;

  const MediaAlbumGrid({
    super.key,
    required this.api,
    required this.images,
    required this.galleryImages,
    required this.galleryIndexFor,
    this.onLongPress,
  });

  static const double _gap = 2;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = (MediaQuery.sizeOf(context).width * 0.738)
            .clamp(0.0, constraints.maxWidth)
            .clamp(0.0, 276.0);
        if (maxWidth <= 0) return const SizedBox.shrink();
        final visibleCount = images.length > 9 ? 9 : images.length;
        final overflow = images.length - visibleCount;

        Widget tile(
          int index, {
          required double width,
          required double height,
          int extraBadge = 0,
        }) {
          final attachment = images[index];
          return _AlbumImageTile(
            key: ValueKey((api, MediaCache.previewMediaKey(attachment))),
            api: api,
            attachment: attachment,
            siblings: galleryImages.isEmpty ? images : galleryImages,
            galleryIndex: galleryIndexFor(attachment),
            width: width,
            height: height,
            extraBadge: extraBadge,
            onLongPress: onLongPress == null
                ? null
                : (pos) => onLongPress!(pos, attachment),
          );
        }

        Widget grid;
        if (visibleCount == 2) {
          final tileW = (maxWidth - _gap) / 2;
          final tileH = tileW * 0.96;
          grid = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile(0, width: tileW, height: tileH),
              const SizedBox(width: _gap),
              tile(1, width: tileW, height: tileH),
            ],
          );
        } else if (visibleCount == 3) {
          final topH = (maxWidth * 9 / 16).clamp(110.0, 172.0);
          final bottomW = (maxWidth - _gap) / 2;
          grid = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              tile(0, width: maxWidth, height: topH),
              const SizedBox(height: _gap),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  tile(1, width: bottomW, height: bottomW * 0.85),
                  const SizedBox(width: _gap),
                  tile(2, width: bottomW, height: bottomW * 0.85),
                ],
              ),
            ],
          );
        } else if (visibleCount == 4) {
          final tileSize = (maxWidth - _gap) / 2;
          grid = Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  tile(0, width: tileSize, height: tileSize),
                  const SizedBox(width: _gap),
                  tile(1, width: tileSize, height: tileSize),
                ],
              ),
              const SizedBox(height: _gap),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  tile(2, width: tileSize, height: tileSize),
                  const SizedBox(width: _gap),
                  tile(3, width: tileSize, height: tileSize),
                ],
              ),
            ],
          );
        } else {
          final cols = 3;
          final tileSize = (maxWidth - _gap * (cols - 1)) / cols;
          final rows = <Widget>[];
          for (var rowStart = 0; rowStart < visibleCount; rowStart += cols) {
            final rowEnd = (rowStart + cols).clamp(0, visibleCount);
            if (rows.isNotEmpty) rows.add(const SizedBox(height: _gap));
            rows.add(
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = rowStart; i < rowEnd; i++) ...[
                    if (i > rowStart) const SizedBox(width: _gap),
                    tile(
                      i,
                      width: tileSize,
                      height: tileSize,
                      extraBadge: i == visibleCount - 1 ? overflow : 0,
                    ),
                  ],
                ],
              ),
            );
          }
          grid = Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: rows,
          );
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: SizedBox(width: maxWidth, child: grid),
        );
      },
    );
  }
}

class _AlbumImageTile extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final List<AttachmentModel> siblings;
  final int galleryIndex;
  final double width;
  final double height;
  final int extraBadge;
  final void Function(Offset)? onLongPress;

  const _AlbumImageTile({
    super.key,
    required this.api,
    required this.attachment,
    required this.siblings,
    required this.galleryIndex,
    required this.width,
    required this.height,
    this.extraBadge = 0,
    this.onLongPress,
  });

  @override
  State<_AlbumImageTile> createState() => _AlbumImageTileState();
}

class _AlbumImageTileState extends State<_AlbumImageTile> {
  final Object _heroTag = UniqueKey();
  Uint8List? _bytes;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final key = MediaCache.previewMediaKey(widget.attachment);
    final cached = MediaCache.instance.memoryHit(key);
    _failed = false;
    if (cached != null) {
      _bytes = cached;
      return;
    }
    try {
      final bytes = await MediaCache.instance.attachmentPreview(
        widget.api,
        widget.attachment,
      );
      if (!mounted || generation != _generation) return;
      setState(() => _bytes = bytes);
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    final placeholder = _MediaLoadingPlaceholder(
      width: widget.width,
      height: widget.height,
      radius: 0,
    );
    final tile = SizedBox(
      width: widget.width,
      height: widget.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_failed)
            const ColoredBox(
              color: Color(0x22808080),
              child: Center(child: Icon(Icons.broken_image_outlined)),
            )
          else if (bytes == null)
            placeholder
          else
            Image.memory(
              bytes,
              width: widget.width,
              height: widget.height,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: (widget.width * MediaQuery.devicePixelRatioOf(context))
                  .round()
                  .clamp(1, 720),
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => const ColoredBox(
                color: Color(0x22808080),
                child: Center(child: Icon(Icons.broken_image_outlined)),
              ),
            ),
          if (widget.extraBadge > 0)
            ColoredBox(
              color: Colors.black.withValues(alpha: 0.48),
              child: Center(
                child: Text(
                  '+${widget.extraBadge}',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    return LinuxContextActions(
      onOpen: (position) => _tileLongPress(
        context,
        widget.onLongPress,
        position,
        api: widget.api,
        attachment: widget.attachment,
      ),
      child: GestureDetector(
        onTap: _failed
            ? () => setState(_load)
            : () => MediaGalleryViewer.open(
                context,
                api: widget.api,
                images: widget.siblings,
                initialIndex: widget.galleryIndex,
                heroTag: _heroTag,
              ),
        onLongPressStart: (details) => _tileLongPress(
          context,
          widget.onLongPress,
          details.globalPosition,
          api: widget.api,
          attachment: widget.attachment,
        ),
        child: Hero(tag: _heroTag, child: tile),
      ),
    );
  }
}

class _LinuxAudioAttachment extends StatefulWidget {
  const _LinuxAudioAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;

  @override
  State<_LinuxAudioAttachment> createState() => _LinuxAudioAttachmentState();
}

class _LinuxAudioAttachmentState extends State<_LinuxAudioAttachment> {
  bool _busy = false;

  Future<void> _open() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await openAttachmentExternally(
        context,
        api: widget.api,
        attachment: widget.attachment,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    onLongPressStart: (details) => _tileLongPress(
      context,
      widget.onLongPress,
      details.globalPosition,
      api: widget.api,
      attachment: widget.attachment,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: ListTile(
        leading: _busy
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : const Icon(Icons.play_circle_outline),
        title: Text(
          widget.attachment.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(MicaLocalizations.of(context).t('desktop.openMedia')),
        onTap: _busy ? null : _open,
      ),
    ),
  );
}

class _AudioAttachment extends StatefulWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _AudioAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  State<_AudioAttachment> createState() => _AudioAttachmentState();
}

class _AudioAttachmentState extends State<_AudioAttachment> {
  final AudioPlayer _player = AudioPlayer();
  File? _playableFile;
  bool _loaded = false;
  bool _failed = false;

  @override
  void dispose() {
    final file = _playableFile;
    unawaited(() async {
      await _player.dispose();
      if (file != null && await file.exists()) await file.delete();
    }());
    super.dispose();
  }

  Future<void> _toggle() async {
    try {
      if (!_loaded) {
        final file = await widget.api.downloadPlayableFile(
          widget.attachment.guid,
        );
        if (!mounted) {
          await file.delete();
          return;
        }
        _playableFile = file;
        await _player.setFilePath(file.path);
        _loaded = true;
      }
      if (_player.playing) {
        await _player.pause();
      } else {
        // Restart if finished.
        if (_player.processingState == ProcessingState.completed) {
          await _player.seek(Duration.zero);
        }
        await _player.play();
      }
      if (mounted) setState(() {});
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.18),
      scheme.surface,
    );
    final fg = scheme.onSurface;
    return GestureDetector(
      onLongPressStart: (d) => _tileLongPress(
        context,
        widget.onLongPress,
        d.globalPosition,
        api: widget.api,
        attachment: widget.attachment,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: 260,
          maxWidth: _audioCardMaxWidth(context),
          minHeight: 64,
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: StreamBuilder<PlayerState>(
              stream: _player.playerStateStream,
              builder: (context, stateSnap) {
                final playing = stateSnap.data?.playing ?? false;
                return StreamBuilder<Duration?>(
                  stream: _player.durationStream,
                  builder: (context, durationSnap) {
                    final duration = durationSnap.data ?? _player.duration;
                    return StreamBuilder<Duration>(
                      stream: _player.positionStream,
                      builder: (context, positionSnap) {
                        final position = positionSnap.data ?? _player.position;
                        final progress =
                            duration == null || duration.inMilliseconds <= 0
                            ? 0.0
                            : (position.inMilliseconds /
                                      duration.inMilliseconds)
                                  .clamp(0.0, 1.0)
                                  .toDouble();
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Material(
                              color: scheme.surface.withValues(alpha: 0.80),
                              shape: const CircleBorder(),
                              child: IconButton(
                                tooltip: _failed
                                    ? MicaLocalizations.of(
                                        context,
                                      ).t('chat.audioUnavailable')
                                    : playing
                                    ? MicaLocalizations.of(
                                        context,
                                      ).t('chat.pause')
                                    : MicaLocalizations.of(
                                        context,
                                      ).t('chat.play'),
                                onPressed: _failed ? null : _toggle,
                                color: scheme.primary,
                                icon: Icon(
                                  _failed
                                      ? Icons.error_outline
                                      : playing
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _AudioWaveform(
                                progress: progress,
                                color: fg,
                                activeColor: scheme.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              _failed
                                  ? '--:--'
                                  : _formatDuration(duration ?? position),
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  double _audioCardMaxWidth(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 840) return 420;
    final maxWidth = width * 0.76;
    return maxWidth < 260 ? 260 : maxWidth;
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds;
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }
}

class _AudioWaveform extends StatelessWidget {
  final double progress;
  final Color color;
  final Color activeColor;

  const _AudioWaveform({
    required this.progress,
    required this.color,
    required this.activeColor,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _AudioWaveformPainter(
        progress: progress,
        color: color,
        activeColor: activeColor,
      ),
      child: const SizedBox(height: 30),
    );
  }
}

class _AudioWaveformPainter extends CustomPainter {
  final double progress;
  final Color color;
  final Color activeColor;

  const _AudioWaveformPainter({
    required this.progress,
    required this.color,
    required this.activeColor,
  });

  static const List<double> _levels = [
    0.16,
    0.20,
    0.18,
    0.24,
    0.22,
    0.28,
    0.26,
    0.34,
    0.48,
    0.62,
    0.74,
    0.68,
    0.56,
    0.50,
    0.44,
    0.58,
    0.66,
    0.52,
    0.48,
    0.72,
    0.80,
    0.74,
    0.78,
    0.76,
    0.70,
    0.60,
    0.52,
    0.48,
    0.42,
    0.36,
    0.30,
    0.26,
    0.22,
    0.18,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final inactive = Paint()
      ..color = color.withValues(alpha: 0.46)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    final active = Paint()
      ..color = activeColor.withValues(alpha: 0.88)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    final gap = size.width / _levels.length;
    final center = size.height / 2;
    final activeCutoff = progress.clamp(0.0, 1.0) * size.width;
    for (var i = 0; i < _levels.length; i++) {
      final height = 5 + _levels[i] * (size.height - 8);
      final x = gap * i + gap / 2;
      canvas.drawLine(
        Offset(x, center - height / 2),
        Offset(x, center + height / 2),
        x <= activeCutoff ? active : inactive,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _AudioWaveformPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.color != color ||
        oldDelegate.activeColor != activeColor;
  }
}

class _FileAttachment extends StatelessWidget {
  final ApiClient api;
  final AttachmentModel attachment;
  final void Function(Offset)? onLongPress;
  const _FileAttachment({
    required this.api,
    required this.attachment,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.18),
      scheme.surface,
    );
    final fg = scheme.onSurface;
    final meta = [
      _extensionLabel(attachment),
      if (attachment.totalBytes > 0) _humanSize(attachment.totalBytes),
    ].where((s) => s.isNotEmpty).join('  ');
    return GestureDetector(
      onLongPressStart: (d) => _tileLongPress(
        context,
        onLongPress,
        d.globalPosition,
        api: api,
        attachment: attachment,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = constraints.maxWidth.isFinite
              ? math.min(constraints.maxWidth, 340.0)
              : _fileCardMaxWidth(context);
          final minW = math.min(210.0, maxW);
          return ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: minW,
              maxWidth: maxW,
              minHeight: 58,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 9,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: scheme.surface.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: Icon(_iconFor(attachment), color: fg, size: 22),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            attachment.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleSmall
                                ?.copyWith(
                                  color: fg,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                          if (meta.isNotEmpty) ...[
                            const SizedBox(height: 1),
                            Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (!isLinuxDesktop)
                      IconButton(
                        tooltip: MicaLocalizations.of(
                          context,
                        ).t('chat.attachmentActions'),
                        color: scheme.onSurfaceVariant,
                        visualDensity: VisualDensity.compact,
                        onPressed: () => showAttachmentActions(
                          context,
                          api: api,
                          attachment: attachment,
                        ),
                        icon: const Icon(Icons.more_vert, size: 18),
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  IconData _iconFor(AttachmentModel a) {
    if (a.isVideo) return Icons.movie_outlined;
    if (a.isSticker) return Icons.emoji_emotions_outlined;
    final mime = a.mimeType ?? '';
    if (mime == 'application/pdf') return Icons.picture_as_pdf_outlined;
    if (mime.startsWith('text/')) return Icons.description_outlined;
    return Icons.insert_drive_file_outlined;
  }

  double _fileCardMaxWidth(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final proportionalWidth = width * 0.78;
    final maxWidth = width >= 840 ? 560.0 : proportionalWidth;
    return maxWidth < 260 ? 260 : maxWidth;
  }

  String _humanSize(int bytes) => _formatSize(bytes);

  String _extensionLabel(AttachmentModel a) {
    final name = a.displayName;
    final idx = name.lastIndexOf('.');
    if (idx >= 0 && idx < name.length - 1) {
      return name.substring(idx + 1).toUpperCase();
    }
    final mime = a.mimeType ?? a.originalMimeType ?? '';
    final slash = mime.indexOf('/');
    if (slash >= 0 && slash < mime.length - 1) {
      return mime.substring(slash + 1).toUpperCase();
    }
    return a.displayKind == 'unknown' ? 'FILE' : a.displayKind.toUpperCase();
  }
}

String _formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}
