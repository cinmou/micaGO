import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app/mica_go_app.dart';
import 'app/linux_window_host.dart';
import 'core/platform/android_emoji_font.dart';
import 'core/platform/linux_desktop.dart';
import 'core/app_controller.dart';
import 'core/ui/glass_theme_widgets.dart';
import 'core/ui/keyboard_insets.dart';
import 'core/network/push_service.dart';
import 'core/network/unified_push.dart';
import 'core/storage/secure_store.dart';
import 'core/theme_controller.dart';
import 'features/chats/media_viewer.dart';
import 'features/contacts/contacts_service.dart';
import 'features/settings/message_display_controller.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!isLinuxDesktop) {
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  }
  registerMicaGoFirebaseBackgroundHandler();
  // UnifiedPush delivers killed-app pushes by starting this entrypoint in a
  // headless engine, so its callbacks must exist before anything else.
  installUnifiedPushBackgroundHooks();
  await initializeUnifiedPush();
  if (args.contains('--unifiedpush-bg')) {
    return;
  }
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrint('[Startup] FlutterError: ${details.exception}');
    if (details.stack != null) {
      debugPrintStack(stackTrace: details.stack);
    }
  };
  ui.PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[Startup] Platform error: $error');
    debugPrintStack(stackTrace: stack);
    return true;
  };

  final store = SecureStore();
  final controller = AppController(store: store);
  final contacts = ContactsService(store: store);
  final theme = ThemeController(store: store);
  final messageDisplay = MessageDisplayController(store: store);

  await _startupStep(
    'AppController.bootstrap',
    controller.bootstrap,
    timeout: const Duration(seconds: 6),
  );
  await _startupStep(
    'ContactsService.bootstrap',
    contacts.bootstrap,
    timeout: const Duration(seconds: 3),
  );
  await _startupStep(
    'ThemeController.bootstrap',
    theme.bootstrap,
    timeout: const Duration(seconds: 2),
  );
  if (theme.useLiquidGlass && canUseShaderGlass) {
    await _startupStep(
      'LiquidGlassWidgets.initialize',
      ensureLiquidGlassInitialized,
      timeout: const Duration(seconds: 2),
    );
  }
  await _startupStep(
    'MessageDisplayController.bootstrap',
    messageDisplay.bootstrap,
    timeout: const Duration(seconds: 2),
  );

  // C31: let the controller title local notifications with on-device contact
  // names (resolves live against the contacts index; null when matching is off).
  controller.contactNameResolver = contacts.displayNameFor;
  controller.contactIdResolver = contacts.contactIdFor;
  // C32: and show the contact's avatar in the notification when available.
  controller.contactAvatarResolver = contacts.thumbnailForHandle;
  contacts.serverContactsFetcher = ({int? since}) async =>
      controller.api?.getContacts(since: since);
  contacts.avatarFetcher = (hash) async =>
      controller.api?.getContactAvatarBytes(hash);
  controller.onServerContactsSyncRequested = () => contacts.syncFromServer();
  controller.onServerContactsClearRequested = () =>
      contacts.clearServerContacts();
  if (controller.api != null) {
    unawaited(contacts.syncFromServer().catchError((Object _) {}));
  }

  // C77: one global observer that keeps IME focus/insets honest across
  // lock/unlock (see keyboard_insets.dart).
  KeyboardLifecycle.instance.install();
  unawaited(AndroidUpdatedEmojiFont.loadIfAvailable());

  final app = MicaGoApp(
    controller: controller,
    contacts: contacts,
    theme: theme,
    messageDisplay: messageDisplay,
  );
  if (isLinuxDesktop) {
    runWidget(
      LinuxWindowHost(
        controller: controller,
        mainApp: app,
        settingsApp: MicaGoApp(
          controller: controller,
          contacts: contacts,
          theme: theme,
          messageDisplay: messageDisplay,
          settingsOnly: true,
        ),
        mediaApp: LinuxMediaWindowApp(theme: theme),
      ),
    );
  } else {
    runApp(app);
  }
}

Future<void> _startupStep(
  String name,
  Future<void> Function() run, {
  required Duration timeout,
}) async {
  final started = DateTime.now();
  debugPrint('[Startup] $name started');
  try {
    await run().timeout(timeout);
    final elapsed = DateTime.now().difference(started).inMilliseconds;
    debugPrint('[Startup] $name completed in ${elapsed}ms');
  } on TimeoutException {
    debugPrint('[Startup] $name timed out after ${timeout.inMilliseconds}ms');
  } catch (error, stack) {
    debugPrint('[Startup] $name failed: $error');
    debugPrintStack(stackTrace: stack);
  }
}
