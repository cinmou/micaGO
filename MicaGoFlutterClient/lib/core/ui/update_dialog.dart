import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_controller.dart';
import '../l10n/app_localizations.dart';
import '../network/device_identity.dart';
import '../network/update_check.dart';
import '../platform/app_updater.dart';
import 'app_dialog.dart';
import 'top_banner.dart';

/// Opens the unified update details & installer dialog for [result].
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppController app, {
  UpdateCheckResult? result,
}) {
  final target = result ?? app.latestUpdateCheck;
  if (target == null || !target.isUpdateAvailable) {
    return Future<void>.value();
  }
  return showAppDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(app: app, result: target),
  );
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

  const _UpdateDialog({required this.app, required this.result});

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _receivedBytes = 0;
  int? _totalBytes;
  bool _cancelled = false;
  String? _errorMessage;
  File? _downloadedFile;
  http.Client? _downloadClient;

  bool get _canInAppInstall =>
      AppUpdater.supportsInAppInstall && widget.result.canDirectDownload;

  bool get _busy =>
      _phase == _UpdatePhase.downloading || _phase == _UpdatePhase.verifying;

  void _abortDownload() {
    _cancelled = true;
    _downloadClient?.close();
    _downloadClient = null;
  }

  @override
  void dispose() {
    _abortDownload();
    super.dispose();
  }

  Future<void> _openUrl(String rawUrl) async {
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
    final strings = MicaLocalizations.of(context);
    if (_phase == _UpdatePhase.needsPermission) {
      try {
        await AppUpdater.openInstallPermissionSettings();
        if (!mounted) return;
        setState(() {
          _errorMessage = null;
          _phase = _UpdatePhase.readyToInstall;
        });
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
      await _triggerAndroidInstall(_downloadedFile!);
      return;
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
      final cacheDir = await getTemporaryDirectory();
      final updatesDir = Directory(p.join(cacheDir.path, 'updates'));
      final safeName = p.basename(widget.result.assetName!);
      final dest = File(p.join(updatesDir.path, safeName));

      final file = await downloadAndVerifyUpdate(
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
            if (total != null && received >= total) {
              _phase = _UpdatePhase.verifying;
            }
          });
        },
      );
      if (!mounted) return;
      _downloadedFile = file;
      await _triggerAndroidInstall(file);
    } on UpdateDownloadException catch (error) {
      if (!mounted) return;
      if (error.code == 'cancelled' || _cancelled) {
        Navigator.of(context).pop();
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
      if (_cancelled) {
        Navigator.of(context).pop();
        return;
      }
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
    final allowed = await AppUpdater.canInstallPackages();
    if (!mounted) return;
    if (!allowed) {
      setState(() {
        _phase = _UpdatePhase.needsPermission;
        _errorMessage = strings.t('settings.updatePermissionRequired');
      });
      return;
    }
    try {
      await AppUpdater.installApk(apkFile.path);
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

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final latest = widget.result.latestVersion ?? '';
    final sizeText = formatUpdateSize(widget.result.assetSizeBytes);
    final assetMeta = [
      ?widget.result.assetName,
      ?sizeText,
    ].join(' · ');
    final notes = widget.result.releaseNotes;
    final progressValue =
        _phase == _UpdatePhase.downloading &&
            _totalBytes != null &&
            _totalBytes! > 0
        ? (_receivedBytes / _totalBytes!).clamp(0.0, 1.0)
        : null;

    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 480),
      icon: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Icon(Icons.system_update_alt_rounded, color: scheme.primary),
      ),
      title: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Text(strings.t('settings.updateDialogTitle')),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: scheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  strings
                      .t('settings.updateVersionDiff')
                      .replaceAll('{current}', kAppVersion)
                      .replaceAll('{latest}', latest),
                  style: textTheme.labelLarge?.copyWith(
                    color: scheme.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (assetMeta.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  assetMeta,
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (!widget.result.hasPlatformAsset) ...[
                const SizedBox(height: 8),
                Text(
                  strings.t('settings.updateAssetUnavailable'),
                  style: textTheme.bodySmall?.copyWith(color: scheme.error),
                ),
              ],
              const SizedBox(height: 14),
              Text(
                strings.t('settings.updateReleaseNotes'),
                style: textTheme.titleSmall,
              ),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SelectableText(
                  notes ?? strings.t('settings.updateNoReleaseNotes'),
                  style: textTheme.bodySmall?.copyWith(height: 1.45),
                ),
              ),
              if (_busy) ...[
                const SizedBox(height: 14),
                Text(
                  _progressLabel(strings),
                  style: textTheme.bodySmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: progressValue),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  style: textTheme.bodySmall?.copyWith(
                    color: _phase == _UpdatePhase.needsPermission
                        ? scheme.primary
                        : scheme.error,
                  ),
                ),
                if (_phase == _UpdatePhase.error)
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => _openUrl(widget.result.releaseUrl),
                      child: Text(strings.t('settings.updateOpenRelease')),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
      actions: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppDialogActions(
              confirmLabel: _primaryLabel(strings),
              onConfirm: _busy ? () {} : _startPrimaryAction,
              cancelLabel: _busy
                  ? strings.t('common.cancel')
                  : strings.t('settings.updateLater'),
              onCancel: () {
                if (_busy) {
                  _abortDownload();
                } else {
                  widget.app.dismissUpdateBannerForSession();
                }
                Navigator.of(context).pop();
              },
            ),
            if (!_busy && latest.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: () async {
                      await widget.app.skipUpdateVersion(latest);
                      if (context.mounted) Navigator.of(context).pop();
                    },
                    child: Text(strings.t('settings.updateSkipVersion')),
                  ),
                  TextButton(
                    onPressed: () => _openUrl(widget.result.releaseUrl),
                    child: Text(strings.t('settings.updateOpenRelease')),
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}
