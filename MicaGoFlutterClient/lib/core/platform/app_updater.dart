import 'dart:io';

import 'package:flutter/services.dart';

/// Platform bridge for launching verified in-app package updates on Android.
class AppUpdater {
  AppUpdater._();

  static const MethodChannel _channel = MethodChannel('micago/updater');

  static bool get supportsInAppInstall => Platform.isAndroid;

  static Future<bool> canInstallPackages() async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('canInstallPackages') ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openInstallPermissionSettings() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('openInstallPermissionSettings');
  }

  static Future<void> installApk(String filePath) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('installApk', {'path': filePath});
  }
}
