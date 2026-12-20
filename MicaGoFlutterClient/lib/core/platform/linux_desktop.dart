import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool get isLinuxDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;

class LinuxDesktop {
  static const _channel = MethodChannel('micago/linux_desktop');

  static void attachWindowFocusHandler(
    void Function(ui.ViewFocusEvent) onFocus, {
    void Function(int viewId)? onViewShown,
    VoidCallback? onMediaClosed,
  }) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'viewFocus') {
        final arguments = call.arguments as Map;
        final viewId = arguments['viewId'] as int;
        if (!ui.PlatformDispatcher.instance.views.any(
          (view) => view.viewId == viewId,
        )) {
          return;
        }
        onFocus(
          ui.ViewFocusEvent(
            viewId: viewId,
            state: arguments['focused'] == true
                ? ui.ViewFocusState.focused
                : ui.ViewFocusState.unfocused,
            direction: ui.ViewFocusDirection.undefined,
          ),
        );
      } else if (call.method == 'viewShown') {
        final arguments = call.arguments as Map;
        final viewId = arguments['viewId'] as int;
        if (!ui.PlatformDispatcher.instance.views.any(
          (view) => view.viewId == viewId,
        )) {
          return;
        }
        onViewShown?.call(viewId);
      } else if (call.method == 'mediaClosed') {
        onMediaClosed?.call();
      }
    });
  }

  static void detachWindowFocusHandler() => _channel.setMethodCallHandler(null);

  static Future<void> show() async {
    if (!isLinuxDesktop) return;
    await _channel.invokeMethod<void>('show');
  }

  static Future<void> quit() => _channel.invokeMethod<void>('quit');

  static Future<void> ensureCredentialStorage() =>
      _channel.invokeMethod<void>('ensureCredentialStorage');

  static Future<void> setTrayEnabled(
    bool enabled, {
    required String openLabel,
    required String quitLabel,
  }) => _channel.invokeMethod<void>('setTrayEnabled', {
    'enabled': enabled,
    'openLabel': openLabel,
    'quitLabel': quitLabel,
  });

  static Future<void> openSettings(String title) =>
      _channel.invokeMethod<void>('openSettings', {'title': title});

  static Future<void> closeSettings() =>
      _channel.invokeMethod<void>('closeSettings');

  static Future<int?> openMedia(String title) =>
      _channel.invokeMethod<int>('openMedia', {'title': title});

  static Future<void> closeMedia() =>
      _channel.invokeMethod<void>('closeMedia');

  static Future<void> setMainTitle(String title) async {
    if (!isLinuxDesktop) return;
    await _channel.invokeMethod<void>('setMainTitle', title);
  }

  static Future<void> setMediaTitle(String title) async {
    if (!isLinuxDesktop) return;
    await _channel.invokeMethod<void>('setMediaTitle', title);
  }

  static Future<String?> saveFile({
    required String title,
    String? suggestedName,
    bool fromMedia = false,
  }) => _channel.invokeMethod<String>('saveFile', {
    'title': title,
    'suggestedName': ?suggestedName,
    'fromMedia': fromMedia,
  });

  static Future<void> copyImage(Uint8List bytes) =>
      _channel.invokeMethod<void>('copyImage', bytes);

  static Future<List<String>> pickFiles(String title) async =>
      await _channel.invokeListMethod<String>('pickFiles', title) ?? const [];

  static Future<String?> pickContactFile(String title) =>
      _channel.invokeMethod<String>('pickContactFile', title);

  /// Reads files or raw image bytes from the Linux clipboard asynchronously
  /// via GTK3 (with Wayland `wl-paste` fallback). Returns `null` when the
  /// clipboard has no file/image payload or when the runner does not implement
  /// the method (e.g. in unit tests).
  static Future<LinuxClipboardAttachments?> readClipboardAttachments() async {
    try {
      final raw = await _channel.invokeMethod<Object?>(
        'readClipboardAttachments',
      );
      if (raw is! Map) return null;
      final paths = (raw['paths'] as List?)
          ?.whereType<String>()
          .toList(growable: false);
      if (paths != null && paths.isNotEmpty) {
        return LinuxClipboardAttachments(paths: paths);
      }
      final bytes = raw['bytes'];
      if (bytes is Uint8List && bytes.isNotEmpty) {
        return LinuxClipboardAttachments(
          imageBytes: bytes,
          mimeType: raw['mimeType'] as String?,
        );
      }
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}

class LinuxClipboardAttachments {
  final List<String> paths;
  final Uint8List? imageBytes;
  final String? mimeType;

  const LinuxClipboardAttachments({
    this.paths = const [],
    this.imageBytes,
    this.mimeType,
  });
}
