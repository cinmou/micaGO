import 'dart:typed_data';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:image_picker/image_picker.dart';
import 'package:photo_manager/photo_manager.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import 'image_input_helpers.dart';

/// One attachment staged for sending (selected but not yet sent). [sourceId] is
/// the gallery asset id when picked from the media grid, so the grid can show a
/// selected check and toggle it off; null for camera/file picks.
class StagedAttachment {
  final Uint8List? bytes;
  final String? path;
  final int size;
  final Uint8List? thumbnail;
  final double? previewAspectRatio;
  final String filename;
  final String? sourceId;
  final bool isAudioMessage;
  StagedAttachment({
    required Uint8List bytes,
    required this.filename,
    this.previewAspectRatio,
    this.sourceId,
    this.isAudioMessage = false,
  }) : bytes = bytes,
       path = null,
       size = bytes.length,
       thumbnail = null;

  const StagedAttachment.file({
    required this.path,
    required this.size,
    required this.filename,
    this.thumbnail,
    this.previewAspectRatio,
    this.sourceId,
    this.isAudioMessage = false,
  }) : bytes = null;

  StagedAttachment withAspectRatio(double? ratio) {
    if (ratio == null || !ratio.isFinite || ratio <= 0) return this;
    if (path != null) {
      return StagedAttachment.file(
        path: path,
        size: size,
        filename: filename,
        thumbnail: thumbnail,
        previewAspectRatio: ratio,
        sourceId: sourceId,
        isAudioMessage: isAudioMessage,
      );
    }
    return StagedAttachment(
      bytes: bytes!,
      filename: filename,
      previewAspectRatio: ratio,
      sourceId: sourceId,
      isAudioMessage: isAudioMessage,
    );
  }

  Future<Uint8List> readBytes() =>
      path == null ? Future.value(bytes!) : File(path!).readAsBytes();

  Future<Uint8List> previewBytes() async {
    if (thumbnail != null) return thumbnail!;
    if (!isImage) return Uint8List(0);
    final buffer = path != null
        ? await ui.ImmutableBuffer.fromFilePath(path!)
        : await ui.ImmutableBuffer.fromUint8List(bytes!);
    try {
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final width = descriptor.width.clamp(1, 720);
        final codec = await descriptor.instantiateCodec(targetWidth: width);
        try {
          final frame = await codec.getNextFrame();
          try {
            final data = await frame.image.toByteData(
              format: ui.ImageByteFormat.png,
            );
            if (data == null) {
              throw StateError('Could not encode attachment preview');
            }
            return data.buffer.asUint8List();
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  bool get isImage {
    final n = filename.toLowerCase();
    if (n.endsWith('.jpg') ||
        n.endsWith('.jpeg') ||
        n.endsWith('.png') ||
        n.endsWith('.gif') ||
        n.endsWith('.heic') ||
        n.endsWith('.heif') ||
        n.endsWith('.bmp') ||
        n.endsWith('.webp')) {
      return true;
    }
    final raw = bytes;
    return raw != null && detectImageMimeType(raw) != null;
  }

  bool get isVideo {
    final n = filename.toLowerCase();
    return n.endsWith('.mov') ||
        n.endsWith('.mp4') ||
        n.endsWith('.m4v') ||
        n.endsWith('.3gp') ||
        n.endsWith('.webm') ||
        n.endsWith('.mkv') ||
        n.endsWith('.avi');
  }

  String get extensionBadge {
    final dot = filename.lastIndexOf('.');
    if (dot <= 0 || dot == filename.length - 1) return 'FILE';
    final ext = filename.substring(dot + 1).trim().toUpperCase();
    return ext.length > 5 ? ext.substring(0, 5) : ext;
  }
}

/// BlueBubbles-style attachment panel (adapted from
/// `text_field_attachment_picker.dart`): the **+** opens this in-composer panel
/// showing a horizontal grid of **recent gallery media** (via photo_manager)
/// preceded by Camera / Files action tiles. Tapping a thumbnail toggles
/// it into the staged selection (check overlay), matching BB's multi-select.
/// Permission states (granted / limited / denied / permanently denied) are
/// handled; the generic file picker is always available as a fallback.
class AttachmentPanel extends StatefulWidget {
  /// Currently-staged asset ids in selection order (to render numbered badges).
  final Iterable<String> selectedAssetIds;

  /// Toggle a gallery asset in/out of the staged selection.
  final Future<void> Function(AssetEntity asset) onToggleAsset;

  /// Files / camera picks (already-loaded bytes).
  final void Function(List<StagedAttachment>) onPicked;

  /// Surface a permission/error message to the user.
  final void Function(String message) onError;

  const AttachmentPanel({
    super.key,
    required this.selectedAssetIds,
    required this.onToggleAsset,
    required this.onPicked,
    required this.onError,
  });

  /// The panel's on-screen height, so the thread can reserve matching bottom
  /// space in the message list (C50). Kept in sync with [build].
  static double panelHeightFor(BuildContext context) =>
      (MediaQuery.sizeOf(context).height * 0.34).clamp(248.0, 310.0);

  @override
  State<AttachmentPanel> createState() => _AttachmentPanelState();
}

class _AttachmentPanelState extends State<AttachmentPanel> {
  List<AssetEntity> _recent = const [];
  PermissionState? _permission;
  bool _loading = true;
  bool _pickerBusy = false;

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  bool get _hasNativeGallery => Platform.isAndroid || Platform.isIOS;

  Future<void> _loadRecent() async {
    if (!_hasNativeGallery) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    // Like BB: request extended permission (covers iOS limited library) and
    // load the most recent gallery items for the grid.
    try {
      final ps = await PhotoManager.requestPermissionExtend();
      if (!mounted) return;
      _permission = ps;
      if (!ps.hasAccess) {
        setState(() => _loading = false);
        return;
      }
      final albums = await PhotoManager.getAssetPathList(
        onlyAll: true,
        type: RequestType.common, // images + videos
        filterOption: FilterOptionGroup(
          orders: const [
            OrderOption(type: OrderOptionType.createDate, asc: false),
          ],
        ),
      );
      if (albums.isNotEmpty) {
        _recent = await albums.first.getAssetListRange(start: 0, end: 31);
      }
    } catch (e) {
      if (!mounted) return;
      widget.onError(
        MicaLocalizations.current
            .t('chat.recentMediaFailed')
            .replaceAll('{error}', '$e'),
      );
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _pickCamera() async {
    if (_pickerBusy) return;
    _pickerBusy = true;
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: ImageSource.camera);
      if (file == null || !mounted) return;
      final size = await file.length();
      if (!mounted) return;
      widget.onPicked([
        StagedAttachment.file(path: file.path, size: size, filename: file.name),
      ]);
    } catch (e) {
      if (!mounted) return;
      widget.onError(
        MicaLocalizations.current
            .t('chat.cameraFailed')
            .replaceAll('{error}', '$e'),
      );
    } finally {
      _pickerBusy = false;
    }
  }

  Future<void> _pickFiles() async {
    if (_pickerBusy) return;
    _pickerBusy = true;
    try {
      final result = await FilePicker.platform.pickFiles(
        withData: false,
        allowMultiple: true,
      );
      final picked = <StagedAttachment>[];
      for (final f in result?.files ?? const <PlatformFile>[]) {
        final path = f.path;
        if (path != null) {
          picked.add(
            StagedAttachment.file(path: path, size: f.size, filename: f.name),
          );
        }
      }
      if (mounted && picked.isNotEmpty) widget.onPicked(picked);
    } catch (e) {
      if (!mounted) return;
      widget.onError(
        MicaLocalizations.current
            .t('chat.filesFailed')
            .replaceAll('{error}', '$e'),
      );
    } finally {
      _pickerBusy = false;
    }
  }

  Future<void> _pickMoreImages() async {
    if (_pickerBusy) return;
    _pickerBusy = true;
    try {
      final files = await ImagePicker().pickMultiImage();
      final picked = <StagedAttachment>[];
      for (final file in files) {
        picked.add(
          StagedAttachment.file(
            path: file.path,
            size: await file.length(),
            filename: file.name,
          ),
        );
      }
      if (mounted && picked.isNotEmpty) widget.onPicked(picked);
    } catch (e) {
      if (!mounted) return;
      widget.onError(
        MicaLocalizations.current
            .t('chat.photoPickerFailed')
            .replaceAll('{error}', '$e'),
      );
    } finally {
      _pickerBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    final height = AttachmentPanel.panelHeightFor(context);
    final inner = Column(
      children: [
        SizedBox(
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
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : CustomScrollView(
                  scrollDirection: Axis.horizontal,
                  slivers: [
                    // Leading action tiles (always available).
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(8, 0, 0, 8),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisExtent: 108,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                            ),
                        delegate: SliverChildListDelegate([
                          // C21: Camera + Files only. The standalone "Video" tile was
                          // removed — recent videos are pickable straight from the
                          // grid below (they carry a play badge and send like any
                          // other attachment).
                          if (_hasNativeGallery)
                            _ActionTile(
                              icon: glass
                                  ? CupertinoIcons.camera
                                  : Icons.photo_camera_outlined,
                              label: MicaLocalizations.of(
                                context,
                              ).t('chat.camera'),
                              onTap: _pickCamera,
                            ),
                          if (!_hasNativeGallery)
                            _ActionTile(
                              icon: glass
                                  ? CupertinoIcons.photo_on_rectangle
                                  : Icons.photo_library_outlined,
                              label: MicaLocalizations.of(
                                context,
                              ).t('chat.photos'),
                              onTap: _pickMoreImages,
                            ),
                          _ActionTile(
                            icon: glass
                                ? CupertinoIcons.folder
                                : Icons.folder_open_outlined,
                            label: MicaLocalizations.of(
                              context,
                            ).t('chat.files'),
                            onTap: _pickFiles,
                          ),
                          if (_permission == PermissionState.limited)
                            _ActionTile(
                              icon: Icons.add_photo_alternate_outlined,
                              label: MicaLocalizations.of(
                                context,
                              ).t('chat.morePhotos'),
                              onTap: () => PhotoManager.presentLimited(),
                            ),
                        ]),
                      ),
                    ),
                    const SliverPadding(padding: EdgeInsets.only(left: 8)),
                    // Recent gallery media grid (the BlueBubbles hallmark).
                    if (_permission?.hasAccess ?? false)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(0, 0, 8, 8),
                        sliver: SliverGrid(
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 2,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                              ),
                          delegate: SliverChildBuilderDelegate((context, i) {
                            if (i == _recent.length) {
                              return _MorePhotosTile(onTap: _pickMoreImages);
                            }
                            final asset = _recent[i];
                            final selectedList = widget.selectedAssetIds
                                .toList(growable: false);
                            final orderIndex = selectedList.indexOf(asset.id);
                            return _MediaTile(
                              asset: asset,
                              selected: orderIndex >= 0,
                              selectionOrder: orderIndex >= 0
                                  ? orderIndex + 1
                                  : null,
                              onTap: () => widget.onToggleAsset(asset),
                            );
                          }, childCount: _recent.length + 1),
                        ),
                      )
                    else if (_hasNativeGallery)
                      SliverToBoxAdapter(
                        child: _PermissionPrompt(
                          state: _permission,
                          onPickPhotos: _pickMoreImages,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
    if (glass) {
      final dark = Theme.of(context).brightness == Brightness.dark;
      return Container(
        key: const ValueKey('attachment-panel-flush'),
        height: height,
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
          ),
          border: Border(
            top: BorderSide(
              color: dark
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.black.withValues(alpha: 0.06),
              width: 0.5,
            ),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(top: false, child: inner),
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
          child: SizedBox(height: height, child: inner),
        ),
      );
    }
    // MD3: original flush bottom drawer extending behind the gesture bar.
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(18),
          topRight: Radius.circular(18),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SafeArea(top: false, child: inner),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 108,
      child: Material(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 28, color: scheme.onPrimary),
              const SizedBox(height: 6),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onPrimary,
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

class _MediaTile extends StatefulWidget {
  final AssetEntity asset;
  final bool selected;
  final int? selectionOrder;
  final VoidCallback onTap;
  const _MediaTile({
    required this.asset,
    required this.selected,
    this.selectionOrder,
    required this.onTap,
  });

  @override
  State<_MediaTile> createState() => _MediaTileState();
}

class _MediaTileState extends State<_MediaTile> {
  Uint8List? _thumb;

  @override
  void initState() {
    super.initState();
    widget.asset.thumbnailDataWithSize(const ThumbnailSize.square(360)).then((
      data,
    ) {
      if (mounted) setState(() => _thumb = data);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 96,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _thumb != null
                  ? Image.memory(_thumb!, fit: BoxFit.cover)
                  : Container(color: scheme.surface),
            ),
            // Video badge.
            if (widget.asset.type == AssetType.video && !widget.selected)
              const Positioned(
                right: 4,
                bottom: 4,
                child: Icon(
                  Icons.play_circle_fill,
                  color: Colors.white,
                  size: 22,
                ),
              ),
            // Selected check overlay (BB-style).
            if (widget.selected)
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: scheme.primary.withValues(alpha: 0.35),
                ),
                alignment: Alignment.topRight,
                padding: const EdgeInsets.all(4),
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: scheme.primary,
                  child: widget.selectionOrder != null
                      ? Text(
                          '${widget.selectionOrder}',
                          style: TextStyle(
                            color: scheme.onPrimary,
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : Icon(Icons.check, size: 14, color: scheme.onPrimary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _MorePhotosTile extends StatelessWidget {
  final VoidCallback onTap;
  const _MorePhotosTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 96,
      child: Material(
        color: scheme.primary,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.photo_library_outlined, color: scheme.onPrimary),
              const SizedBox(height: 6),
              Text(
                MicaLocalizations.of(context).t('chat.more'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onPrimary,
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

class _PermissionPrompt extends StatelessWidget {
  final PermissionState? state;
  final VoidCallback? onPickPhotos;
  const _PermissionPrompt({required this.state, this.onPickPhotos});

  @override
  Widget build(BuildContext context) {
    final denied =
        state == PermissionState.denied || state == PermissionState.restricted;
    return SizedBox(
      width: 240,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.photo_library_outlined, size: 28),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text(
                denied
                    ? MicaLocalizations.of(context).t('chat.photoAccessOff')
                    : MicaLocalizations.of(context).t('chat.photoAccessAsk'),
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (onPickPhotos != null)
                  FilledButton.tonal(
                    onPressed: onPickPhotos,
                    child: Text(MicaLocalizations.of(context).t('chat.photos')),
                  ),
                TextButton(
                  onPressed: () => PhotoManager.openSetting(),
                  child: Text(
                    MicaLocalizations.of(context).t('common.openSettings'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal preview strip of staged attachments with per-item remove.
class StagedAttachmentStrip extends StatelessWidget {
  final List<StagedAttachment> items;
  final void Function(int index) onRemove;
  const StagedAttachmentStrip({
    super.key,
    required this.items,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalBytes = items.fold<int>(0, (sum, item) => sum + item.size);
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    final row = Row(
      children: [
        Expanded(
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 8),
            itemBuilder: (context, i) {
              final item = items[i];
              final isVisual = item.isImage || item.isVideo;
              final Widget tile;
              if (item.isImage) {
                tile = _buildVisualTile(
                  context,
                  scheme,
                  item,
                  isVideo: false,
                );
              } else if (item.isVideo) {
                tile = _buildVisualTile(context, scheme, item, isVideo: true);
              } else {
                tile = _buildFileTile(context, scheme, item);
              }
              return Stack(
                clipBehavior: Clip.none,
                children: [
                  item.isImage
                      ? GestureDetector(
                          onTap: () => _previewStagedImage(context, item),
                          child: tile,
                        )
                      : tile,
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Material(
                      color: Colors.black.withValues(alpha: 0.62),
                      shape: const CircleBorder(),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => onRemove(i),
                        child: const SizedBox(
                          width: 22,
                          height: 22,
                          child: Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (isVisual && item.isVideo)
                    Positioned(
                      left: 5,
                      bottom: 5,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.64),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 12,
                                color: Colors.white,
                              ),
                              SizedBox(width: 2),
                              Text(
                                'VIDEO',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.3,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
        if (items.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(right: 10, left: 4),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: scheme.secondaryContainer,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      '${items.length}',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                    Text(
                      formatCompactBytes(totalBytes),
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSecondaryContainer.withValues(
                          alpha: 0.8,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
    if (glass) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
        child: SizedBox(
          height: 88,
          child: MicaGlassSurface(
            borderRadius: 22,
            useOwnLayer: true,
            child: row,
          ),
        ),
      );
    }
    if (miuix) {
      final colors = MiuixTheme.of(context).colors;
      return Container(
        height: 88,
        decoration: BoxDecoration(
          color: colors.surfaceContainer,
          border: Border(
            top: BorderSide(color: colors.dividerLine, width: 0.5),
          ),
        ),
        child: row,
      );
    }
    if (isLinuxDesktop) {
      return Container(
        height: 88,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerLow,
          border: Border(
            top: BorderSide(
              color: scheme.outlineVariant.withValues(alpha: 0.45),
              width: 0.75,
            ),
          ),
        ),
        child: row,
      );
    }
    // MD3: opaque concentric rounded-rectangle floating island above the composer.
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      child: Container(
        height: 88,
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(22),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 12,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: row,
      ),
    );
  }

  Widget _buildVisualTile(
    BuildContext context,
    ColorScheme scheme,
    StagedAttachment item, {
    required bool isVideo,
  }) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final cachePx = (72 * dpr).ceil();
    Widget media;
    if (item.thumbnail != null || (item.isImage && item.bytes != null)) {
      media = Image.memory(
        item.thumbnail ?? item.bytes!,
        width: 72,
        height: 72,
        cacheWidth: cachePx,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _visualFallback(scheme, isVideo),
      );
    } else if (item.isImage && item.path != null) {
      media = Image.file(
        File(item.path!),
        width: 72,
        height: 72,
        cacheWidth: cachePx,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _visualFallback(scheme, isVideo),
      );
    } else {
      media = _visualFallback(scheme, isVideo);
    }
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
          width: 0.8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          media,
          if (isVideo && item.thumbnail != null)
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                ),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(
                    Icons.play_arrow_rounded,
                    size: 18,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _visualFallback(ColorScheme scheme, bool isVideo) => Container(
    width: 72,
    height: 72,
    color: isVideo
        ? scheme.inverseSurface.withValues(alpha: 0.82)
        : scheme.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Icon(
      isVideo ? Icons.videocam_rounded : Icons.broken_image_outlined,
      color: isVideo ? scheme.onInverseSurface : scheme.onSurfaceVariant,
      size: 26,
    ),
  );

  Widget _buildFileTile(
    BuildContext context,
    ColorScheme scheme,
    StagedAttachment item,
  ) {
    return Container(
      width: 164,
      height: 72,
      padding: const EdgeInsets.fromLTRB(10, 8, 28, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.55),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: scheme.primaryContainer,
              borderRadius: BorderRadius.circular(10),
            ),
            alignment: Alignment.center,
            child: Text(
              item.extensionBadge,
              maxLines: 1,
              style: TextStyle(
                color: scheme.onPrimaryContainer,
                fontSize: 10,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.filename,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${item.extensionBadge} · ${formatCompactBytes(item.size)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> _previewStagedImage(
  BuildContext context,
  StagedAttachment item,
) {
  final Widget image = item.path != null
      ? Image.file(File(item.path!), fit: BoxFit.contain)
      : item.bytes != null
      ? Image.memory(item.bytes!, fit: BoxFit.contain)
      : item.thumbnail != null
      ? Image.memory(item.thumbnail!, fit: BoxFit.contain)
      : const Icon(Icons.broken_image_outlined, color: Colors.white70);
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black87,
    builder: (dialogContext) => Dialog.fullscreen(
      backgroundColor: Colors.black,
      child: Stack(
        children: [
          Positioned.fill(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 5,
              child: Center(child: image),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.of(dialogContext).pop(),
                  ),
                  Expanded(
                    child: Text(
                      item.filename,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
