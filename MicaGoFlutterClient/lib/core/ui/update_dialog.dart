import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_controller.dart';
import '../l10n/app_localizations.dart';
import '../network/device_identity.dart';
import '../network/update_check.dart';
import '../platform/app_updater.dart';
import '../platform/linux_desktop.dart';
import 'app_dialog.dart';
import 'glass_theme_widgets.dart';
import 'miuix_theme_widgets.dart';
import 'release_notes_markdown.dart';
import 'top_banner.dart';

bool _updateDialogOpen = false;
_UpdateDialogState? _activeUpdateDialog;

typedef UpdatePackageDownloader =
    Future<File> Function(
      UpdateCheckResult result, {
      required File destinationFile,
      required String currentVersion,
      void Function(int receivedBytes, int? totalBytes)? onProgress,
      bool Function()? isCancelled,
      http.Client? client,
    });

/// Opens the unified, theme-aware update details & installer dialog for
/// [result]. Guarded against duplicate stacked dialogs; closing the dialog
/// cancels any in-flight download.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppController app, {
  UpdateCheckResult? result,
  Future<Directory> Function()? cacheDirResolver,
  bool? supportsInAppInstallOverride,
  Future<bool> Function()? canInstallPackagesOverride,
  Future<void> Function()? openInstallSettingsOverride,
  Future<void> Function(String path)? installApkOverride,
  UpdatePackageDownloader? downloaderOverride,
  Future<void> Function(String url)? openUrlOverride,
}) async {
  final target = result ?? app.latestUpdateCheck;
  if (target == null || !target.isUpdateAvailable) return;
  if (_updateDialogOpen) return;
  _updateDialogOpen = true;
  try {
    await showAppDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => _UpdateDialog(
        app: app,
        result: target,
        cacheDirResolver: cacheDirResolver,
        supportsInAppInstallOverride: supportsInAppInstallOverride,
        canInstallPackagesOverride: canInstallPackagesOverride,
        openInstallSettingsOverride: openInstallSettingsOverride,
        installApkOverride: installApkOverride,
        downloaderOverride: downloaderOverride,
        openUrlOverride: openUrlOverride,
      ),
    );
  } finally {
    _updateDialogOpen = false;
  }
}

enum _UpdatePhase {
  idle,
  downloading,
  verifying,
  needsPermission,
  readyToInstall,
  error,
}

class _UpdateDialog extends StatefulWidget {
  final AppController app;
  final UpdateCheckResult result;
  final Future<Directory> Function()? cacheDirResolver;
  final bool? supportsInAppInstallOverride;
  final Future<bool> Function()? canInstallPackagesOverride;
  final Future<void> Function()? openInstallSettingsOverride;
  final Future<void> Function(String path)? installApkOverride;
  final UpdatePackageDownloader? downloaderOverride;
  final Future<void> Function(String url)? openUrlOverride;

  const _UpdateDialog({
    required this.app,
    required this.result,
    this.cacheDirResolver,
    this.supportsInAppInstallOverride,
    this.canInstallPackagesOverride,
    this.openInstallSettingsOverride,
    this.installApkOverride,
    this.downloaderOverride,
    this.openUrlOverride,
  });

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _receivedBytes = 0;
  int? _totalBytes;
  bool _cancelled = false;
  bool _cachedReady = false;
  String? _errorMessage;
  File? _downloadedFile;
  http.Client? _downloadClient;

  bool get _canInAppInstall =>
      (widget.supportsInAppInstallOverride ?? AppUpdater.supportsInAppInstall) &&
      widget.result.canDirectDownload;

  bool get _busy =>
      _phase == _UpdatePhase.downloading || _phase == _UpdatePhase.verifying;

  @override
  void initState() {
    super.initState();
    _activeUpdateDialog = this;
    WidgetsBinding.instance.addObserver(this);
    if (_canInAppInstall) {
      unawaited(_probeCachedPackage());
    }
  }

  @override
  void dispose() {
    if (identical(_activeUpdateDialog, this)) {
      _activeUpdateDialog = null;
      _updateDialogOpen = false;
    }
    WidgetsBinding.instance.removeObserver(this);
    _abortDownload();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _phase == _UpdatePhase.needsPermission &&
        _downloadedFile != null) {
      unawaited(_recheckInstallPermissionAndInstall());
    }
  }

  void _abortDownload() {
    _cancelled = true;
    _downloadClient?.close();
    _downloadClient = null;
  }

  Future<Directory> _resolveUpdatesDir() async {
    final cacheDir = await (widget.cacheDirResolver ?? getTemporaryDirectory)();
    return Directory(p.join(cacheDir.path, 'updates'));
  }

  Future<void> _probeCachedPackage() async {
    final assetName = widget.result.assetName;
    if (assetName == null || assetName.isEmpty) return;
    try {
      final updatesDir = await _resolveUpdatesDir();
      final safeName = p.basename(assetName);
      unawaited(cleanupStaleUpdateFiles(updatesDir, keepFileName: safeName));
      final dest = File(p.join(updatesDir.path, safeName));
      final cached = await findVerifiedCachedUpdate(
        widget.result,
        destinationFile: dest,
        currentVersion: kAppVersion,
        // Avoid extra network latency when merely opening the dialog; if
        // checksumsUrl is needed and assetSha256 is absent, downloadAndVerifyUpdate
        // will still verify and reuse the file on tap.
        fetchChecksumsIfMissing: false,
      );
      if (!mounted || cached == null || _phase != _UpdatePhase.idle) return;
      setState(() {
        _downloadedFile = cached;
        _cachedReady = true;
        _phase = _UpdatePhase.readyToInstall;
      });
    } catch (_) {}
  }

  Future<void> _recheckInstallPermissionAndInstall() async {
    final file = _downloadedFile;
    if (file == null || !mounted) return;
    final allowed = await (widget.canInstallPackagesOverride ??
        AppUpdater.canInstallPackages)();
    if (!mounted || !allowed) return;
    setState(() {
      _errorMessage = null;
      _phase = _UpdatePhase.readyToInstall;
    });
    await _triggerAndroidInstall(file);
  }

  Future<void> _openUrl(String rawUrl) async {
    if (widget.openUrlOverride != null) {
      await widget.openUrlOverride!(rawUrl);
      return;
    }
    final uri = Uri.tryParse(rawUrl);
    if (uri == null ||
        !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('settings.openLinkFailed'),
        kind: TopBannerKind.error,
      );
    }
  }

  Future<void> _startPrimaryAction() async {
    if (_busy) return;
    final strings = MicaLocalizations.of(context);
    if (_phase == _UpdatePhase.needsPermission) {
      try {
        await (widget.openInstallSettingsOverride ??
            AppUpdater.openInstallPermissionSettings)();
        if (!mounted) return;
        // Re-check immediately in case permission was already granted; if not,
        // stay on needsPermission and auto-recheck when returning from Settings.
        final allowed = await (widget.canInstallPackagesOverride ??
            AppUpdater.canInstallPackages)();
        if (!mounted) return;
        if (allowed && _downloadedFile != null) {
          setState(() {
            _errorMessage = null;
            _phase = _UpdatePhase.readyToInstall;
          });
          await _triggerAndroidInstall(_downloadedFile!);
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _phase = _UpdatePhase.error;
          _errorMessage = strings.t('settings.updateDownloadFailed');
        });
      }
      return;
    }

    if (_phase == _UpdatePhase.readyToInstall && _downloadedFile != null) {
      if (await _downloadedFile!.exists()) {
        await _triggerAndroidInstall(_downloadedFile!);
        return;
      }
      if (!mounted) return;
      setState(() {
        _downloadedFile = null;
        _cachedReady = false;
        _phase = _UpdatePhase.idle;
      });
    }

    if (!_canInAppInstall) {
      final url = widget.result.canDirectDownload
          ? widget.result.assetDownloadUrl!
          : widget.result.releaseUrl;
      widget.app.dismissUpdateBannerForSession();
      await _openUrl(url);
      if (mounted) Navigator.of(context).pop();
      return;
    }

    setState(() {
      _cancelled = false;
      _errorMessage = null;
      _receivedBytes = 0;
      _totalBytes = widget.result.assetSizeBytes;
      _phase = _UpdatePhase.downloading;
    });

    final client = http.Client();
    _downloadClient?.close();
    _downloadClient = client;

    try {
      final updatesDir = await _resolveUpdatesDir();
      final safeName = p.basename(widget.result.assetName!);
      final dest = File(p.join(updatesDir.path, safeName));

      final downloader = widget.downloaderOverride ?? downloadAndVerifyUpdate;
      final file = await downloader(
        widget.result,
        destinationFile: dest,
        currentVersion: kAppVersion,
        client: client,
        isCancelled: () => _cancelled || !mounted,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _receivedBytes = received;
            _totalBytes = total;
            if (total != null && total > 0 && received >= total) {
              _phase = _UpdatePhase.verifying;
            }
          });
        },
      );
      if (!mounted) return;
      _downloadedFile = file;
      _cachedReady = true;
      await _triggerAndroidInstall(file);
    } on UpdateDownloadException catch (error) {
      if (!mounted) return;
      if (error.code == 'cancelled' || _cancelled) {
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = error.code == 'checksum_mismatch'
            ? strings.t('settings.updateChecksumFailed')
            : strings.t('settings.updateDownloadFailed');
      });
    } catch (_) {
      if (!mounted) return;
      if (_cancelled) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = strings.t('settings.updateDownloadFailed');
      });
    } finally {
      if (identical(_downloadClient, client)) {
        _downloadClient = null;
      }
      client.close();
    }
  }

  Future<void> _triggerAndroidInstall(File apkFile) async {
    final strings = MicaLocalizations.of(context);
    final allowed = await (widget.canInstallPackagesOverride ??
        AppUpdater.canInstallPackages)();
    if (!mounted) return;
    if (!allowed) {
      setState(() {
        _phase = _UpdatePhase.needsPermission;
        _errorMessage = strings.t('settings.updatePermissionRequired');
      });
      return;
    }
    try {
      await (widget.installApkOverride ?? AppUpdater.installApk)(apkFile.path);
      if (!mounted) return;
      widget.app.dismissUpdateBannerForSession();
      Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = strings.t('settings.updateDownloadFailed');
      });
    }
  }

  void _handleSecondaryAction() {
    if (_busy) {
      _abortDownload();
    } else {
      widget.app.dismissUpdateBannerForSession();
    }
    Navigator.of(context).pop();
  }

  String _primaryLabel(MicaLocalizations strings) {
    if (_phase == _UpdatePhase.needsPermission) {
      return strings.t('settings.updateOpenSettings');
    }
    if (_phase == _UpdatePhase.readyToInstall) {
      return strings.t('settings.updateInstallNow');
    }
    if (_canInAppInstall) {
      return strings.t('settings.updateDownloadInstall');
    }
    if (widget.result.canDirectDownload) {
      return strings.t('settings.updateDownload');
    }
    return strings.t('settings.updateOpenRelease');
  }

  String _progressLabel(MicaLocalizations strings) {
    if (_phase == _UpdatePhase.verifying) {
      return strings.t('settings.updateVerifying');
    }
    final total = _totalBytes;
    if (total != null && total > 0) {
      final percent = ((_receivedBytes / total) * 100).clamp(0, 100).round();
      return strings
          .t('settings.updateDownloading')
          .replaceAll('{percent}', '$percent');
    }
    return strings.t('settings.updateDownloadingUnknown');
  }

  String? _progressBytesLabel() {
    if (_phase != _UpdatePhase.downloading) return null;
    final receivedText = formatUpdateSize(_receivedBytes);
    final totalText = formatUpdateSize(_totalBytes);
    if (receivedText != null && totalText != null) {
      return '$receivedText / $totalText';
    }
    return receivedText;
  }

  @override
  Widget build(BuildContext context) {
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    final glass =
        !isLinuxDesktop && !miuix && maybeIsGlassTheme(context, listen: true);
    final strings = MicaLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final textTheme = theme.textTheme;
    final mediaHeight = MediaQuery.sizeOf(context).height;
    final notesMaxHeight = math.max(120.0, math.min(260.0, mediaHeight * 0.34));

    final miuixTheme = miuix ? MiuixTheme.of(context) : null;
    final miuixColors = miuixTheme?.colors;

    final Color titleColor;
    final Color bodyColor;
    final Color mutedColor;
    final Color accentColor;
    final Color errorColor;
    final Color pillBg;
    final Color pillFg;
    final Color notesBg;
    final Color codeBg;
    final Color dividerColor;
    final Color progressTrackColor;

    if (miuixColors != null) {
      titleColor = miuixColors.onBackground;
      bodyColor = miuixColors.onBackground;
      mutedColor = miuixColors.onSurfaceVariantSummary;
      accentColor = miuixColors.primary;
      errorColor = miuixColors.error;
      pillBg = miuixColors.primary.withValues(alpha: 0.14);
      pillFg = miuixColors.primary;
      notesBg = miuixColors.surfaceContainer;
      codeBg = miuixColors.background.withValues(alpha: 0.8);
      dividerColor = miuixColors.dividerLine;
      progressTrackColor = miuixColors.primary.withValues(alpha: 0.16);
    } else if (glass) {
      final dark = theme.brightness == Brightness.dark;
      titleColor = scheme.onSurface;
      bodyColor = scheme.onSurface;
      mutedColor = scheme.onSurfaceVariant;
      accentColor = scheme.primary;
      errorColor = scheme.error;
      pillBg = scheme.primary.withValues(alpha: dark ? 0.24 : 0.14);
      pillFg = dark ? scheme.onSurface : scheme.primary;
      notesBg = (dark ? Colors.white : Colors.black).withValues(
        alpha: dark ? 0.08 : 0.05,
      );
      codeBg = (dark ? Colors.white : Colors.black).withValues(
        alpha: dark ? 0.12 : 0.08,
      );
      dividerColor = scheme.outlineVariant.withValues(alpha: 0.5);
      progressTrackColor = scheme.primary.withValues(alpha: 0.18);
    } else {
      titleColor = scheme.onSurface;
      bodyColor = scheme.onSurface;
      mutedColor = scheme.onSurfaceVariant;
      accentColor = scheme.primary;
      errorColor = scheme.error;
      pillBg = scheme.secondaryContainer;
      pillFg = scheme.onSecondaryContainer;
      notesBg = scheme.surfaceContainerHighest.withValues(alpha: 0.55);
      codeBg = scheme.surfaceContainerHighest;
      dividerColor = scheme.outlineVariant.withValues(alpha: 0.6);
      progressTrackColor = scheme.primary.withValues(alpha: 0.16);
    }

    final latest = widget.result.latestVersion ?? '';
    final sizeText = formatUpdateSize(widget.result.assetSizeBytes);
    final assetMeta = [?widget.result.assetName, ?sizeText].join(' · ');
    final notes = widget.result.releaseNotes;
    final progressValue =
        _phase == _UpdatePhase.downloading &&
            _totalBytes != null &&
            _totalBytes! > 0
        ? (_receivedBytes / _totalBytes!).clamp(0.0, 1.0)
        : null;
    final progressBytes = _progressBytesLabel();

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(Icons.system_update_alt_rounded, color: accentColor, size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                strings.t('settings.updateDialogTitle'),
                style: (miuixTheme?.textStyles.title4 ?? textTheme.titleLarge)
                    ?.copyWith(color: titleColor, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: pillBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                strings
                    .t('settings.updateVersionDiff')
                    .replaceAll('{current}', kAppVersion)
                    .replaceAll('{latest}', latest),
                style: textTheme.labelLarge?.copyWith(
                  color: pillFg,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (_cachedReady && !_busy)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: accentColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.check_circle_outline_rounded,
                      size: 14,
                      color: accentColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      strings.t('settings.updateCachedTag'),
                      style: textTheme.labelSmall?.copyWith(
                        color: accentColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
        if (assetMeta.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            assetMeta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: mutedColor),
          ),
        ],
        if (!widget.result.hasPlatformAsset) ...[
          const SizedBox(height: 6),
          Text(
            strings.t('settings.updateAssetUnavailable'),
            style: textTheme.bodySmall?.copyWith(color: errorColor),
          ),
        ],
      ],
    );

    final notesSection = Flexible(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            strings.t('settings.updateReleaseNotes'),
            style: textTheme.titleSmall?.copyWith(
              color: titleColor,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Flexible(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: notesMaxHeight),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: notesBg,
                  borderRadius: BorderRadius.circular(miuix ? 14 : 12),
                ),
                clipBehavior: Clip.antiAlias,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(12),
                  child: notes != null && notes.trim().isNotEmpty
                      ? ReleaseNotesMarkdown(
                          text: notes,
                          baseStyle: textTheme.bodySmall,
                          textColor: bodyColor,
                          mutedColor: mutedColor,
                          accentColor: accentColor,
                          codeBackgroundColor: codeBg,
                          dividerColor: dividerColor,
                          onTapLink: (url) => unawaited(_openUrl(url)),
                        )
                      : Text(
                          strings.t('settings.updateNoReleaseNotes'),
                          style: textTheme.bodySmall?.copyWith(
                            color: mutedColor,
                            height: 1.45,
                          ),
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );

    final statusSection = _buildFixedStatusSection(
      strings: strings,
      textTheme: textTheme,
      accentColor: accentColor,
      errorColor: errorColor,
      mutedColor: mutedColor,
      progressTrackColor: progressTrackColor,
      progressValue: progressValue,
      progressBytes: progressBytes,
    );

    final actionsSection = _buildActionsSection(
      context: context,
      strings: strings,
      miuix: miuix,
      glass: glass,
      latest: latest,
      mutedColor: mutedColor,
    );

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        const SizedBox(height: 14),
        notesSection,
        if (statusSection != null) ...[
          const SizedBox(height: 12),
          statusSection,
        ],
        const SizedBox(height: 16),
        actionsSection,
      ],
    );

    final Widget dialogShell;
    if (miuix && miuixColors != null) {
      dialogShell = Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: MiuixDialogDefaults.outsideMargin.width,
          vertical: MiuixDialogDefaults.outsideMargin.height,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: MiuixDialogDefaults.maxWidth,
          ),
          child: Material(
            color: miuixColors.background,
            shape: const MiuixSquircleBorder(
              cornerRadius: MiuixDialogDefaults.cornerRadius,
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: MiuixDialogDefaults.insideMargin.width,
                vertical: MiuixDialogDefaults.insideMargin.height,
              ),
              child: body,
            ),
          ),
        ),
      );
    } else if (glass) {
      dialogShell = Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: MicaGlassSurface(
            borderRadius: 28,
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            child: Material(type: MaterialType.transparency, child: body),
          ),
        ),
      );
    } else {
      final dialogTheme = theme.dialogTheme;
      final shape =
          dialogTheme.shape ??
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(isLinuxDesktop ? 12 : 28),
          );
      dialogShell = Dialog(
        backgroundColor:
            dialogTheme.backgroundColor ?? scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
            child: body,
          ),
        ),
      );
    }

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _busy) {
          _abortDownload();
        }
      },
      child: dialogShell,
    );
  }

  Widget? _buildFixedStatusSection({
    required MicaLocalizations strings,
    required TextTheme textTheme,
    required Color accentColor,
    required Color errorColor,
    required Color mutedColor,
    required Color progressTrackColor,
    required double? progressValue,
    required String? progressBytes,
  }) {
    if (_busy) {
      return KeyedSubtree(
        key: const ValueKey('update-dialog-progress-section'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _progressLabel(strings),
                    style: textTheme.bodySmall?.copyWith(
                      color: accentColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (progressBytes != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    progressBytes,
                    style: textTheme.labelSmall?.copyWith(color: mutedColor),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progressValue,
                minHeight: 6,
                color: accentColor,
                backgroundColor: progressTrackColor,
              ),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      final isPermission = _phase == _UpdatePhase.needsPermission;
      final tone = isPermission ? accentColor : errorColor;
      return Container(
        key: const ValueKey('update-dialog-status-section'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isPermission
                      ? Icons.security_update_warning_rounded
                      : Icons.error_outline_rounded,
                  size: 18,
                  color: tone,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _errorMessage!,
                    style: textTheme.bodySmall?.copyWith(
                      color: tone,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            if (_phase == _UpdatePhase.error) ...[
              const SizedBox(height: 4),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: () => unawaited(_openUrl(widget.result.releaseUrl)),
                  child: Text(strings.t('settings.updateOpenRelease')),
                ),
              ),
            ],
          ],
        ),
      );
    }

    if (_cachedReady && _phase == _UpdatePhase.readyToInstall) {
      return Container(
        key: const ValueKey('update-dialog-cached-ready-section'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: accentColor.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              Icons.verified_outlined,
              size: 18,
              color: accentColor,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                strings.t('settings.updateReadyCached'),
                style: textTheme.bodySmall?.copyWith(
                  color: accentColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return null;
  }

  Widget _buildActionsSection({
    required BuildContext context,
    required MicaLocalizations strings,
    required bool miuix,
    required bool glass,
    required String latest,
    required Color mutedColor,
  }) {
    final primaryLabel = _primaryLabel(strings);
    final secondaryLabel = _busy
        ? strings.t('common.cancel')
        : strings.t('settings.updateLater');
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;

    final Widget mainButtons;
    if (miuix) {
      final secondaryBtn = MicaMiuixButton(
        label: secondaryLabel,
        minHeight: 46,
        expand: true,
        onPressed: _handleSecondaryAction,
      );
      final primaryBtn = MicaMiuixButton(
        label: primaryLabel,
        primary: true,
        minHeight: 46,
        expand: true,
        onPressed: _busy ? null : _startPrimaryAction,
      );
      mainButtons = narrow || largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [secondaryBtn, const SizedBox(height: 10), primaryBtn],
            )
          : Row(
              children: [
                Expanded(child: secondaryBtn),
                const SizedBox(width: 12),
                Expanded(child: primaryBtn),
              ],
            );
    } else if (glass) {
      final secondaryBtn = MicaGlassButton(
        label: secondaryLabel,
        height: 44,
        expand: true,
        onPressed: _handleSecondaryAction,
      );
      final primaryBtn = MicaGlassButton(
        label: primaryLabel,
        prominent: true,
        height: 44,
        expand: true,
        onPressed: _busy ? null : _startPrimaryAction,
      );
      mainButtons = narrow || largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [secondaryBtn, const SizedBox(height: 10), primaryBtn],
            )
          : Row(
              children: [
                Expanded(child: secondaryBtn),
                const SizedBox(width: 10),
                Expanded(child: primaryBtn),
              ],
            );
    } else {
      mainButtons = AppDialogActions(
        confirmLabel: primaryLabel,
        onConfirm: _busy ? null : _startPrimaryAction,
        cancelLabel: secondaryLabel,
        onCancel: _handleSecondaryAction,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        mainButtons,
        if (!_busy && latest.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: mutedColor,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () async {
                  await widget.app.skipUpdateVersion(latest);
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: Text(strings.t('settings.updateSkipVersion')),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: mutedColor,
                  visualDensity: VisualDensity.compact,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: () => unawaited(_openUrl(widget.result.releaseUrl)),
                child: Text(strings.t('settings.updateOpenRelease')),
              ),
            ],
          ),
        ],
      ],
    );
  }
}
