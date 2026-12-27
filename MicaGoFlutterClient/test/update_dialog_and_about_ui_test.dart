import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/app/router.dart';
import 'package:mica_go/app/theme.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/network/hidden_preference_sync.dart';
import 'package:mica_go/core/network/update_check.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/core/ui/miuix_theme_widgets.dart';
import 'package:mica_go/core/ui/release_notes_markdown.dart';
import 'package:mica_go/core/ui/update_dialog.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/hidden_preference_status.dart';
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

class _FakeHiddenSync extends HiddenPreferenceSync {
  int syncCalls = 0;

  _FakeHiddenSync({
    required super.cache,
    String? initialErrorKey,
    String? initialErrorMessage,
  }) : super(
         kind: HiddenPreferenceKind.chat,
         api: () => null,
         onChanged: () {},
       ) {
    errorKey = initialErrorKey;
    errorMessage = initialErrorMessage;
  }

  @override
  Future<void> sync() async {
    syncCalls++;
  }
}

const _longMarkdownNotes = '''
## Highlights
- **Fixed** update dialog progress bar visibility
- Added lightweight `Markdown` rendering for [GitHub Releases](https://github.com/cinmou/micaGO/releases)
- Extra line 1
- Extra line 2
- Extra line 3
- Extra line 4
- Extra line 5
- Extra line 6
- Extra line 7
- Extra line 8
- Extra line 9
- Extra line 10
- Extra line 11
- Extra line 12
- Extra line 13
- Extra line 14
- Extra line 15
''';

void main() {
  testWidgets(
    'About update card stays horizontal with compact button on narrow MD3 screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final store = _MemoryStore();
      final app = _TestApp(store);
      final theme = ThemeController(store: store);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      await app.checkForUpdates(
        manual: true,
        currentVersionOverride: '1.0.1',
        checker: (_) async => const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          latestVersion: '1.0.2',
          releaseNotes: _longMarkdownNotes,
          assetName: 'micaGO-1.0.2-Android-arm64-v8a.apk',
          assetDownloadUrl:
              'https://github.com/cinmou/micaGO/releases/download/v1.0.2/micaGO-1.0.2-Android-arm64-v8a.apk',
          assetSizeBytes: 24 * 1024 * 1024,
        ),
      );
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
            theme: MicaGoTheme.dark(),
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
      await tester.pumpAndSettle();

      final aboutRow = find.text('About');
      await tester.scrollUntilVisible(aboutRow, 200);
      await tester.ensureVisible(aboutRow);
      await tester.pumpAndSettle();
      await tester.tap(aboutRow);
      await tester.pumpAndSettle();

      final titleFinder = find.text('Update available');
      final buttonFinder = find.widgetWithText(FilledButton, 'View');
      await tester.scrollUntilVisible(titleFinder, 200);
      await tester.ensureVisible(titleFinder);
      await tester.pumpAndSettle();

      final titleRect = tester.getRect(titleFinder);
      final buttonRect = tester.getRect(buttonFinder);
      // Title must stay single-line horizontal (not squeezed into vertical chars)
      // and sit cleanly to the left of the compact View button without overlap.
      expect(titleRect.height, lessThan(40));
      expect(titleRect.width, greaterThan(80));
      expect(buttonRect.width, lessThan(140));
      expect(titleRect.right, lessThanOrEqualTo(buttonRect.left));
    },
  );

  testWidgets(
    'Update dialog pins progress bar outside long Markdown notes, cancels on close, and reuses cached APK',
    (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('micago-dlg-test-');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final payload = utf8.encode('apk-bytes-v102');
      final hash = sha256.convert(payload).toString();
      final result = UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        latestVersion: '1.0.2',
        releaseNotes: _longMarkdownNotes,
        assetName: 'micaGO-1.0.2-Android-arm64-v8a.apk',
        assetDownloadUrl:
            'https://github.com/cinmou/micaGO/releases/download/v1.0.2/micaGO-1.0.2-Android-arm64-v8a.apk',
        assetSizeBytes: payload.length,
        assetSha256: hash,
      );

      final store = _MemoryStore();
      final app = _TestApp(store);
      final theme = ThemeController(store: store);
      addTearDown(() {
        app.dispose();
        theme.dispose();
      });

      var downloadCancelled = false;
      var downloadCalls = 0;
      final downloadCompleter = Completer<File>();
      final openedLinks = <String>[];

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(value: theme),
          ],
          child: MaterialApp(
            theme: MicaGoTheme.dark(),
            supportedLocales: const [Locale('en')],
            localizationsDelegates: const [
              MicaLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => unawaited(
                      showAppUpdateDialog(
                        context,
                        app,
                        result: result,
                        cacheDirResolver: () async => tempDir,
                        supportsInAppInstallOverride: true,
                        canInstallPackagesOverride: () async => true,
                        installApkOverride: (_) async {},
                        openUrlOverride: (url) async => openedLinks.add(url),
                        downloaderOverride: (
                          res, {
                          required destinationFile,
                          required currentVersion,
                          onProgress,
                          isCancelled,
                          client,
                        }) async {
                          downloadCalls++;
                          onProgress?.call(5, payload.length);
                          try {
                            return await downloadCompleter.future;
                          } finally {
                            downloadCancelled = isCancelled?.call() ?? false;
                          }
                        },
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Markdown renderer is active (no raw "## " heading markers).
      expect(find.byType(ReleaseNotesMarkdown), findsOneWidget);
      expect(find.textContaining('## Highlights'), findsNothing);
      expect(find.textContaining('Highlights'), findsOneWidget);

      // Secondary action opens release page via callback.
      await tester.tap(find.text('Open release page'));
      await tester.pump();
      expect(openedLinks, [result.releaseUrl]);

      // Start download and verify progress bar is visible without scrolling.
      await tester.tap(find.text('Download & install'));
      await tester.pump();
      expect(downloadCalls, 1);
      final progressFinder = find.byType(LinearProgressIndicator);
      expect(progressFinder, findsOneWidget);
      final progressRect = tester.getRect(progressFinder);
      final screenRect = Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
      expect(progressRect.bottom, lessThanOrEqualTo(screenRect.bottom));

      // Closing via Cancel aborts the active download.
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      downloadCompleter.completeError(
        const UpdateDownloadException('cancelled', 'Cancelled'),
      );
      await tester.pumpAndSettle();
      expect(downloadCancelled, isTrue);

      // Seed a verified cached APK: reopening the dialog immediately shows
      // Install now and does not re-download.
      final updatesDir = Directory('${tempDir.path}/updates')
        ..createSync(recursive: true);
      final cachedFile = File(
        '${updatesDir.path}/micaGO-1.0.2-Android-arm64-v8a.apk',
      )..writeAsBytesSync(payload);

      var installedPath = '';
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(value: theme),
          ],
          child: MaterialApp(
            theme: MicaGoTheme.dark(),
            supportedLocales: const [Locale('en')],
            localizationsDelegates: const [
              MicaLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () => unawaited(
                      showAppUpdateDialog(
                        context,
                        app,
                        result: result,
                        cacheDirResolver: () async => tempDir,
                        supportsInAppInstallOverride: true,
                        canInstallPackagesOverride: () async => true,
                        installApkOverride: (path) async => installedPath = path,
                        downloaderOverride: (
                          res, {
                          required destinationFile,
                          required currentVersion,
                          onProgress,
                          isCancelled,
                          client,
                        }) async {
                          downloadCalls++;
                          return destinationFile;
                        },
                      ),
                    ),
                    child: const Text('OpenCached'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenCached'));
      await tester.pump();
      // Let chained real OS async I/O (exists -> length -> openRead SHA-256)
      // in _probeCachedPackage complete cleanly under FakeAsync.
      for (var i = 0; i < 10 && find.text('Downloaded').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(find.text('Downloaded'), findsOneWidget);
      expect(find.text('Install now'), findsOneWidget);

      await tester.tap(find.text('Install now'));
      for (var i = 0; i < 10 && installedPath.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(installedPath, cachedFile.path);
      expect(downloadCalls, 1);
    },
  );

  for (final style in AppThemeStyle.values) {
    testWidgets('Update dialog renders cleanly in $style theme', (tester) async {
      final store = _MemoryStore();
      final app = _TestApp(store);
      final theme = ThemeController(store: store);
      await theme.setThemeStyle(style);
      addTearDown(() {
        app.dispose();
        theme.dispose();
      });

      const result = UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        latestVersion: '1.0.2',
        releaseNotes: _longMarkdownNotes,
        assetName: 'micaGO-1.0.2-Android-arm64-v8a.apk',
        assetDownloadUrl:
            'https://github.com/cinmou/micaGO/releases/download/v1.0.2/micaGO-1.0.2-Android-arm64-v8a.apk',
        assetSizeBytes: 24 * 1024 * 1024,
      );

      final miuixColors = resolveMiuixColors(
        brightness: Brightness.dark,
        seedColor: theme.seedColor,
        isBrandDefault: true,
        useBlackWhite: false,
      );

      final home = Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => unawaited(
                showAppUpdateDialog(
                  context,
                  app,
                  result: result,
                  supportsInAppInstallOverride: false,
                ),
              ),
              child: const Text('Show'),
            ),
          ),
        ),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ThemeController>.value(value: theme),
          ],
          child: MaterialApp(
            theme: style == AppThemeStyle.miuix
                ? MicaGoTheme.miuix(miuixColors, Brightness.dark)
                : MicaGoTheme.dark(),
            supportedLocales: const [Locale('en')],
            localizationsDelegates: const [
              MicaLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            builder: (context, child) {
              final content = child ?? const SizedBox.shrink();
              if (style != AppThemeStyle.miuix) return content;
              return MiuixTheme(
                data: MiuixThemeData.dark(colors: miuixColors),
                child: content,
              );
            },
            home: home,
          ),
        ),
      );

      await tester.tap(find.text('Show'));
      await tester.pumpAndSettle();
      expect(find.text('Update available'), findsOneWidget);
      expect(find.byType(ReleaseNotesMarkdown), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'App language sits directly above About (and below Developer mode when enabled)',
    (tester) async {
      final store = _MemoryStore();
      final app = _TestApp(store);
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
            theme: MicaGoTheme.dark(),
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
      await tester.pumpAndSettle();

      // Developer mode disabled: App language is above About.
      await tester.scrollUntilVisible(find.text('About'), 200);
      await tester.pumpAndSettle();
      expect(find.text('Developer mode'), findsNothing);
      final langYOff = tester.getTopLeft(find.text('App language')).dy;
      final aboutYOff = tester.getTopLeft(find.text('About')).dy;
      expect(langYOff, lessThan(aboutYOff));

      // Developer mode enabled: Developer mode -> App language -> About.
      await app.setDeveloperModeEnabled(true);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('About'), 200);
      await tester.pumpAndSettle();
      final devY = tester.getTopLeft(find.text('Developer mode')).dy;
      final langYOn = tester.getTopLeft(find.text('App language')).dy;
      final aboutYOn = tester.getTopLeft(find.text('About')).dy;
      expect(devY, lessThan(langYOn));
      expect(langYOn, lessThan(aboutYOn));
    },
  );

  for (final style in AppThemeStyle.values) {
    testWidgets(
      'HiddenPreferenceStatus renders cleanly with compact retry button in $style theme',
      (tester) async {
        final store = _MemoryStore();
        final theme = ThemeController(store: store);
        await theme.setThemeStyle(style);
        final cache = _TestCache();
        final sync = _FakeHiddenSync(
          cache: cache,
          initialErrorKey: 'prefs.failed',
          initialErrorMessage: 'Hidden state has not synced yet.',
        );
        addTearDown(() {
          theme.dispose();
          sync.dispose();
        });

        final miuixColors = resolveMiuixColors(
          brightness: Brightness.dark,
          seedColor: theme.seedColor,
          isBrandDefault: true,
          useBlackWhite: false,
        );

        await tester.pumpWidget(
          ChangeNotifierProvider<ThemeController>.value(
            value: theme,
            child: MaterialApp(
              theme: style == AppThemeStyle.miuix
                  ? MicaGoTheme.miuix(miuixColors, Brightness.dark)
                  : MicaGoTheme.dark(),
              supportedLocales: const [Locale('en')],
              localizationsDelegates: const [
                MicaLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              builder: (context, child) {
                final content = child ?? const SizedBox.shrink();
                if (style != AppThemeStyle.miuix) return content;
                return MiuixTheme(
                  data: MiuixThemeData.dark(colors: miuixColors),
                  child: content,
                );
              },
              home: Scaffold(
                body: Card(
                  child: HiddenPreferenceStatus(
                    preferences: sync,
                    showTopDivider: true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Hidden state has not synced yet.'), findsOneWidget);
        final retryFinder = find.text('Retry sync');
        expect(retryFinder, findsOneWidget);
        await tester.tap(retryFinder);
        await tester.pump();
        expect(sync.syncCalls, 1);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
