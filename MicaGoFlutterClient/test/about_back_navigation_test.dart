import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/app/router.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/message_display_controller.dart';
import 'package:provider/provider.dart';

class _MemoryStore implements SecureStore {
  final Map<String, String> values = {};
  ConnectionProfile? profile;
  bool contactsEnabled = false;

  @override
  Future<void> clearProfile() async => profile = null;

  @override
  Future<bool> contactsMatchingEnabled() async => contactsEnabled;

  @override
  Future<void> deleteValue(String key) async => values.remove(key);

  @override
  Future<bool> compatibilityStorageEnabled() async => false;

  @override
  Future<void> prepareCredentialStorage({
    Future<bool> Function()? confirmCompatibility,
  }) async {}

  @override
  Future<ConnectionProfile?> loadProfile() async => profile;

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> saveProfile(ConnectionProfile profile) async =>
      this.profile = profile;

  @override
  Future<void> setContactsMatchingEnabled(bool enabled) async =>
      contactsEnabled = enabled;

  @override
  Future<void> writeValue(String key, String value) async =>
      values[key] = value;
}

class _TestCache extends LocalCacheStore {
  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<void> writeMetadata(String key, String value) async {}

  @override
  Future<Set<String>> legacyHiddenChatGuids() async => const {};

  @override
  Future<void> applyChatVisibility(Set<String> hidden) async {}

  @override
  Future<int> hiddenChatCount() async => 0;

  @override
  Future<int> hiddenMessageCount() async => 0;
}

class _TestApp extends AppController {
  final _TestCache _cache = _TestCache();

  _TestApp(SecureStore store) : super(store: store);

  @override
  LocalCacheStore get cache => _cache;
}

void main() {
  testWidgets(
    'dismissing Exit developer mode dialog on About keeps system back inside app',
    (tester) async {
      final frameworkHandlesBackCalls = <bool>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemNavigator.setFrameworkHandlesBack') {
            frameworkHandlesBackCalls.add(call.arguments as bool);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final store = _MemoryStore();
      final app = _TestApp(store);
      await app.setDeveloperModeEnabled(true);
      final theme = ThemeController(store: store);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      final router = createRouter(app, settingsOnly: true);
      addTearDown(() {
        router.dispose();
        app.dispose();
        theme.dispose();
        contacts.dispose();
        display.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(value: theme),
            ChangeNotifierProvider<ContactsService>.value(value: contacts),
            ChangeNotifierProvider<MessageDisplayController>.value(
              value: display,
            ),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            supportedLocales: const [Locale('en')],
            localizationsDelegates: const [
              MicaLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
          ),
        ),
      );
      // Mark app lifecycle as resumed so WidgetsApp reports
      // SystemNavigator.setFrameworkHandlesBack notifications as on Android.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      // About no longer shows the "Developer mode enabled" status row.
      final aboutRow = find.text('About');
      await tester.scrollUntilVisible(aboutRow, 200);
      await tester.ensureVisible(aboutRow);
      await tester.pumpAndSettle();
      await tester.tap(aboutRow);
      await tester.pumpAndSettle();
      expect(find.text('github.com/cinmou/micaGO'), findsOneWidget);
      expect(find.text('Developer mode enabled'), findsNothing);
      expect(frameworkHandlesBackCalls.last, isTrue);

      // System back pops About -> Settings (does NOT exit the app).
      final didPopAbout = await router.routerDelegate.popRoute();
      await tester.pumpAndSettle();
      expect(didPopAbout, isTrue);
      expect(find.text('About'), findsOneWidget);
      expect(frameworkHandlesBackCalls.last, isFalse);

      // Open Developer mode subpage from Settings.
      final devRow = find.text('Developer mode');
      await tester.scrollUntilVisible(devRow, 200);
      await tester.ensureVisible(devRow);
      await tester.pumpAndSettle();
      await tester.tap(devRow);
      await tester.pumpAndSettle();
      final disableButton = find.text('Turn off developer mode');
      await tester.scrollUntilVisible(disableButton, 200);
      await tester.ensureVisible(disableButton);
      await tester.pumpAndSettle();
      expect(disableButton, findsOneWidget);
      expect(frameworkHandlesBackCalls.last, isTrue);

      // 1) Open Exit developer mode dialog and cancel: back must stay handled.
      await tester.tap(disableButton);
      await tester.pumpAndSettle();
      expect(find.text('Exit developer mode?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Exit developer mode?'), findsNothing);
      expect(find.text('Turn off developer mode'), findsOneWidget);
      expect(frameworkHandlesBackCalls.last, isTrue);

      // 2) Open Exit developer mode dialog and confirm: exits developer mode
      //    and pops back to Settings root cleanly.
      await tester.tap(find.text('Turn off developer mode'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exit'));
      await tester.pumpAndSettle();
      expect(app.developerModeEnabled, isFalse);
      expect(find.text('Developer mode'), findsNothing);
      expect(find.text('About'), findsOneWidget);
      expect(frameworkHandlesBackCalls.last, isFalse);
    },
  );
}
