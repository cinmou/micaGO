import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/core/ui/top_banner.dart';
import 'package:mica_go/core/storage/media_cache.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/features/chats/chat_list_screen.dart';
import 'package:mica_go/features/chats/message_thread_screen.dart';
import 'package:mica_go/features/chats/models/merged_chat.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/message_display_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/features/home/connection_notice_host.dart';
import 'package:mica_go/features/chats/chat_list_controller.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';

import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/app/router.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/network/connection_candidate.dart';

class _MemoryStore implements SecureStore {
  ConnectionProfile? _saved;
  final Map<String, String> _values = {};
  bool _contactsEnabled = false;

  @override
  Future<bool> compatibilityStorageEnabled() async => false;
  @override
  Future<void> prepareCredentialStorage({
    Future<bool> Function()? confirmCompatibility,
  }) async {}

  @override
  Future<ConnectionProfile?> loadProfile() async => _saved;

  @override
  Future<void> saveProfile(ConnectionProfile profile) async {
    _saved = profile;
  }

  @override
  Future<void> clearProfile() async {
    _saved = null;
  }

  @override
  Future<bool> contactsMatchingEnabled() async => _contactsEnabled;

  @override
  Future<void> setContactsMatchingEnabled(bool enabled) async {
    _contactsEnabled = enabled;
  }

  @override
  Future<String?> readValue(String key) async => _values[key];

  @override
  Future<void> writeValue(String key, String value) async {
    _values[key] = value;
  }

  @override
  Future<void> deleteValue(String key) async {
    _values.remove(key);
  }
}

void main() {
  test(
    'route rejection is isolated, registration follows the healthy route, and complete revocation still works',
    () async {
      final previousHttpOverrides = HttpOverrides.current;
      HttpOverrides.global = _RealHttpOverrides();
      addTearDown(() => HttpOverrides.global = previousHttpOverrides);
      final dir = await Directory.systemTemp.createTemp('micago-route-auth-');
      final cert = '${dir.path}/test.crt';
      final key = '${dir.path}/test.key';
      final generated = await Process.run('openssl', [
        'req',
        '-x509',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-keyout',
        key,
        '-out',
        cert,
        '-days',
        '2',
        '-subj',
        '/CN=micago-test',
      ]);
      expect(generated.exitCode, 0);
      final pem = await File(cert).readAsString();
      final pin = sha256
          .convert(
            base64Decode(
              pem
                  .split('\n')
                  .where((line) => line.isNotEmpty && !line.startsWith('-----'))
                  .join(),
            ),
          )
          .toString();
      final tls = SecurityContext()
        ..useCertificateChain(cert)
        ..usePrivateKey(key);
      final servers = <HttpServer>[];
      final statuses = <int, int>{};
      final registered = <int, int>{};
      addTearDown(() async {
        for (final server in servers) {
          await server.close(force: true);
        }
        await dir.delete(recursive: true);
        MediaCache.instance.accessAllowed = true;
        TopBanner.blocked = false;
      });
      Future<EndpointRef> endpoint(int status) async {
        final server = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          tls,
        );
        servers.add(server);
        statuses[server.port] = status;
        server.listen((request) async {
          request.response.headers.contentType = ContentType.json;
          switch (request.uri.path) {
            case '/api/health':
              request.response.write('{"ok":true}');
            case '/api/auth/check':
              request.response.statusCode = statuses[server.port]!;
              request.response.write(
                statuses[server.port] == 200
                    ? '{"ok":true}'
                    : '{"error":{"code":"${statuses[server.port] == 401 ? 'unauthorized' : 'auth_unavailable'}"}}',
              );
            case '/api/devices/register':
              registered[server.port] = (registered[server.port] ?? 0) + 1;
              request.response.write('{"data":{"id":"device"}}');
            case '/api/server/urls':
              request.response.statusCode = statuses[server.port] == 401
                  ? 401
                  : 404;
              request.response.write('{"error":{"code":"unauthorized"}}');
            default:
              request.response.statusCode = 404;
              request.response.write('{}');
          }
          await request.response.close();
        });
        return EndpointRef(
          baseUrl: 'https://127.0.0.1:${server.port}',
          wsUrl: 'wss://127.0.0.1:${server.port}/ws',
        );
      }

      final stale = await endpoint(401);
      final healthy = await endpoint(200);
      Future<_RouteTestApp> makeApp() async {
        final app = _RouteTestApp(store: _MemoryStore());
        addTearDown(app.dispose);
        await app.saveAndActivate(
          ConnectionProfile(
            baseUrl: stale.baseUrl,
            token: 'test-credential',
            deviceId: 'device',
            tlsFingerprint: pin,
            lanRoutes: [stale, healthy],
          ),
        );
        return app;
      }

      final app = await makeApp();
      // Startup metadata may run before route selection. Its first restored
      // route is not yet authoritative about this credential.
      await expectLater(app.api!.getServerUrls(), throwsA(isA<ApiException>()));
      expect(app.hasProfile, isTrue);
      await app.probeAllRoutes();
      expect(app.tokenRejected.value, isFalse);
      expect(await app.runSelection(), isTrue);
      expect(app.api?.baseUrl, healthy.baseUrl);
      await app.registerDeviceNow();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(app.hasProfile, isTrue);
      expect(registered[Uri.parse(stale.baseUrl).port] ?? 0, 0);
      expect(registered[Uri.parse(healthy.baseUrl).port], greaterThan(0));
      statuses[Uri.parse(healthy.baseUrl).port] = 503;
      final offline = await makeApp();
      expect(await offline.runSelection(), isFalse);
      expect(offline.hasProfile, isTrue);
      expect(offline.tokenRejected.value, isFalse);
      statuses[Uri.parse(healthy.baseUrl).port] = 401;
      final revoked = await makeApp();
      expect(await revoked.runSelection(), isFalse);
      expect(revoked.tokenRejected.value, isTrue);
      expect(revoked.profile, isNull);
    },
  );

  test(
    'sleep and resume suppress transient read errors, never authentication',
    () {
      final app = AppController(store: _MemoryStore());
      addTearDown(app.dispose);
      final generation = app.foregroundGeneration;
      app.setForeground(false);
      expect(
        app.suppressReadFailure(
          const ApiException(message: 'test', code: 'timeout'),
          requestGeneration: generation,
        ),
        isTrue,
      );
      app.setForeground(true);
      expect(app.isForegroundRecovering, isTrue);
      expect(
        app.suppressReadFailure(
          const ApiException(message: 'test', code: 'network_error'),
          requestGeneration: generation,
        ),
        isTrue,
      );
      expect(
        app.suppressReadFailure(
          const ApiException(
            message: 'test',
            code: 'unauthorized',
            statusCode: 401,
          ),
          requestGeneration: generation,
        ),
        isFalse,
      );
      expect(
        app.suppressReadFailure(
          const ApiException(message: 'test', code: 'invalid_response'),
          requestGeneration: generation,
        ),
        isFalse,
      );
    },
  );

  testWidgets('rejected session cannot navigate back to cached home', (
    tester,
  ) async {
    final app = _PairingApp(store: _MemoryStore());
    final profile = ConnectionProfile(
      baseUrl: 'https://relay.example',
      token: 'credential',
      deviceId: 'device',
    );
    await app.saveAndActivate(profile);
    app.rejectCredential(profile);
    final router = createRouter(app);
    addTearDown(router.dispose);
    addTearDown(app.dispose);
    addTearDown(() {
      MediaCache.instance.accessAllowed = true;
      TopBanner.blocked = false;
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: app,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    router.go(Routes.home);
    await tester.pumpAndSettle();
    expect(router.routeInformationProvider.value.uri.path, Routes.connection);
    expect(find.byType(ChatListScreen), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('left swipe hides with undo and right swipe marks read', (
    tester,
  ) async {
    final store = _MemoryStore();
    final cache = _ChatFixtureCache();
    cache.metadata['read_state.v1'] =
        '{"serverId":"test-server","rows":{"row":100},"pending":{},"marks":{},"pendingMarks":{}}';
    cache.metadata['chat_preferences.v1'] =
        '{"serverId":"test-server","revision":0,"rows":[],"queue":[],"conflicts":[],"legacy":[]}';
    cache.rows = [ChatSummary(guid: 'row', hasUnread: true, unreadCount: 1)];
    final app = _CachedApp(store: store, fixture: cache);
    final contacts = ContactsService(store: store);
    final display = MessageDisplayController(store: store);
    addTearDown(app.dispose);
    addTearDown(contacts.dispose);
    addTearDown(display.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<AppController>.value(value: app),
          ChangeNotifierProvider<ContactsService>.value(value: contacts),
          ChangeNotifierProvider<MessageDisplayController>.value(
            value: display,
          ),
        ],
        child: MaterialApp(
          home: Scaffold(body: ChatListScreen(onOpen: (_) {})),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('chat-row-chat:row'));
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-selection-bar')), findsOneWidget);
    expect(find.byTooltip('Mark read'), findsOneWidget);
    expect(
      find.byTooltip(MicaLocalizations.current.t('chat.pin')),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Mark read'));
    await tester.pumpAndSettle();
    expect(cache.rows.single.hasUnread, false);
    expect(find.byKey(const ValueKey('chat-selection-bar')), findsNothing);
    await tester.drag(row, const Offset(650, 0));
    await tester.pumpAndSettle();
    expect(app.chatPreferences.isHidden('row'), false);
    await tester.longPress(row);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Mark unread'), findsOneWidget);
    await tester.tap(find.byTooltip('Mark unread'));
    await tester.pumpAndSettle();
    expect(cache.rows.single.hasUnread, true);
    await tester.drag(row, const Offset(650, 0));
    await tester.pumpAndSettle();
    expect(cache.rows.single.hasUnread, false);
    await tester.drag(row, const Offset(-650, 0));
    await tester.pumpAndSettle();
    expect(app.chatPreferences.isHidden('row'), true);
    expect(row, findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(
      find.text(MicaLocalizations.current.t('chat.hiddenContact')),
      findsOneWidget,
    );
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(app.chatPreferences.isHidden('row'), false);
    expect(row, findsOneWidget);
    await tester.drag(row, const Offset(-650, 0));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Undo'), findsNothing);
    expect(app.chatPreferences.isHidden('row'), true);
    expect(tester.takeException(), isNull);
    TopBanner.dismiss();
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'chat list multi-select toggles rows, selects all, and batch hides with undo',
    (tester) async {
      final store = _MemoryStore();
      final cache = _ChatFixtureCache();
      cache.metadata['read_state.v1'] =
          '{"serverId":"test-server","rows":{"a":100,"b":100,"c":100},"pending":{},"marks":{},"pendingMarks":{}}';
      cache.metadata['chat_preferences.v1'] =
          '{"serverId":"test-server","revision":0,"rows":[],"queue":[],"conflicts":[],"legacy":[]}';
      cache.rows = [
        ChatSummary(
          guid: 'a',
          chatIdentifier: '+1001',
          displayName: 'Alice',
          isGroupRaw: false,
          hasUnread: true,
          unreadCount: 2,
        ),
        ChatSummary(
          guid: 'b',
          chatIdentifier: '+1002',
          displayName: 'Bob',
          isGroupRaw: false,
          hasUnread: false,
          unreadCount: 0,
        ),
        ChatSummary(
          guid: 'c',
          chatIdentifier: '+1003',
          displayName: 'Carol',
          isGroupRaw: false,
          hasUnread: true,
          unreadCount: 1,
        ),
      ];
      final app = _CachedApp(store: store, fixture: cache);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      var opened = 0;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ContactsService>.value(value: contacts),
            ChangeNotifierProvider<MessageDisplayController>.value(
              value: display,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: ChatListScreen(onOpen: (_) => opened++)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rowA = find.byKey(const ValueKey('chat-row-chat:a'));
      final rowB = find.byKey(const ValueKey('chat-row-chat:b'));

      // Long-press enters multi-select with 1 selected.
      await tester.longPress(rowA);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-selection-bar')), findsOneWidget);
      expect(find.text('1'), findsWidgets);

      // Tapping another row selects it instead of opening the thread.
      await tester.tap(rowB);
      await tester.pumpAndSettle();
      expect(opened, 0);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-selection-bar')),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );

      // Batch mark read clears unread on selected rows and exits select mode.
      await tester.tap(find.byTooltip('Mark read'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-selection-bar')), findsNothing);
      expect(cache.rows.firstWhere((r) => r.guid == 'a').hasUnread, false);
      expect(cache.rows.firstWhere((r) => r.guid == 'c').hasUnread, true);

      // Enter select mode again, tap Select All from overflow, and batch hide with Undo.
      await tester.longPress(rowA);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(MicaLocalizations.current.t('settings.more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(MicaLocalizations.current.t('settings.selectAll')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chat-selection-bar')),
          matching: find.text('3'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip(MicaLocalizations.current.t('chat.hide')));
      await tester.pumpAndSettle();
      expect(app.chatPreferences.isHidden('a'), true);
      expect(app.chatPreferences.isHidden('b'), true);
      expect(app.chatPreferences.isHidden('c'), true);
      expect(find.text('Hidden 3 chats'), findsOneWidget);

      // Undo restores all three hidden chats.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(app.chatPreferences.isHidden('a'), false);
      expect(app.chatPreferences.isHidden('b'), false);
      expect(app.chatPreferences.isHidden('c'), false);

      // Deselecting the last selected item exits multi-select automatically.
      await tester.longPress(rowA);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-selection-bar')), findsOneWidget);
      await tester.tap(rowA);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('chat-selection-bar')), findsNothing);

      expect(tester.takeException(), isNull);
      TopBanner.dismiss();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'dragging unread badge clears its row before a slow cache write',
    (tester) async {
      final store = _MemoryStore();
      final cache = _SlowReadCache();
      cache.rows = [
        const ChatSummary(guid: 'drag-row', hasUnread: true, unreadCount: 3),
      ];
      final app = _CachedApp(store: store, fixture: cache);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ContactsService>.value(value: contacts),
            ChangeNotifierProvider<MessageDisplayController>.value(
              value: display,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: ChatListScreen(onOpen: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('chat-row-chat:drag-row'));
      expect(tester.widget<Material>(row).color, isNot(Colors.transparent));
      final center = tester.getCenter(find.text('3'));
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(center + const Offset(-80, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('3'), findsNothing);
      expect(tester.widget<Material>(row).color, Colors.transparent);
      expect(
        cache.rows.single.hasUnread,
        true,
        reason: 'cache write is still pending',
      );
      cache.ready.complete();
      await tester.pumpAndSettle();
      expect(cache.rows.single.hasUnread, false);
      expect(tester.widget<Material>(row).color, Colors.transparent);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'manual read clears badge and emphasis while cache is pending, preserves new arrivals',
    () async {
      final cache = _SlowReadCache();
      cache.rows = [
        const ChatSummary(
          guid: 'row',
          hasUnread: true,
          unreadCount: 3,
          lastMessageAt: 100,
        ),
      ];
      final app = _CachedApp(store: _MemoryStore(), fixture: cache);
      final list = ChatListController(app);
      addTearDown(app.dispose);
      addTearDown(list.dispose);
      list.chats = cache.rows;
      final marking = list.markRoutesRead(['row']);
      expect(list.chats.single.hasUnread, false);
      expect(list.chats.single.unreadCount, 0);
      list.chats = [
        list.chats.single.copyWith(
          lastMessageAt: 200,
          hasUnread: true,
          unreadCount: 1,
        ),
      ];
      expect(list.chats.single.hasUnread, true);
      cache.ready.completeError(StateError('cache unavailable'));
      await expectLater(marking, throwsStateError);
      expect(list.chats.single.hasUnread, true);
      expect(list.chats.single.unreadCount, 3);
    },
  );

  testWidgets(
    'read-watermark state clears row emphasis despite stale unread count',
    (tester) async {
      final store = _MemoryStore();
      final cache = _ChatFixtureCache();
      final app = _CachedApp(store: store, fixture: cache);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);
      final unread = ChatSummary(guid: 'row', hasUnread: true, unreadCount: 3);
      Future<void> show(ChatSummary chat, String key) async {
        cache.rows = [chat];
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AppController>.value(value: app),
              ChangeNotifierProvider<ContactsService>.value(value: contacts),
              ChangeNotifierProvider<MessageDisplayController>.value(
                value: display,
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: ChatListScreen(key: ValueKey(key), onOpen: (_) {}),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(unread, 'unread');
      expect(
        tester
            .widget<Material>(find.byKey(const ValueKey('chat-row-chat:row')))
            .color,
        isNot(Colors.transparent),
      );
      await show(unread.copyWith(hasUnread: false), 'read');
      expect(
        tester
            .widget<Material>(find.byKey(const ValueKey('chat-row-chat:row')))
            .color,
        Colors.transparent,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'unread badge does not inflate row size or shift dimensions in multi-select mode',
    (tester) async {
      final store = _MemoryStore();
      final cache = _ChatFixtureCache()
        ..rows = [
          ChatSummary(
            guid: 'read-row',
            chatIdentifier: '+1001',
            displayName: 'Alice',
            isGroupRaw: false,
            lastMessageAt: DateTime.now().millisecondsSinceEpoch,
          ),
          ChatSummary(
            guid: 'unread-row',
            chatIdentifier: '+1002',
            displayName: 'Bob',
            isGroupRaw: false,
            hasUnread: true,
            unreadCount: 3,
            lastMessageAt: DateTime.now().millisecondsSinceEpoch,
          ),
        ];
      final app = _CachedApp(store: store, fixture: cache);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ContactsService>.value(value: contacts),
            ChangeNotifierProvider<MessageDisplayController>.value(
              value: display,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(body: ChatListScreen(onOpen: (_) {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final readRow = find.byKey(const ValueKey('chat-row-chat:read-row'));
      final unreadRow = find.byKey(const ValueKey('chat-row-chat:unread-row'));
      final readSize = tester.getSize(readRow);
      final unreadSize = tester.getSize(unreadRow);
      final badgeBefore = tester.getRect(find.text('3'));
      expect(unreadSize, readSize);

      await tester.longPress(readRow);
      await tester.pumpAndSettle();

      expect(tester.getSize(readRow), readSize);
      expect(tester.getSize(unreadRow), unreadSize);
      expect(tester.getRect(find.text('3')).left, badgeBefore.left);
      expect(tester.getRect(find.text('3')).right, badgeBefore.right);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'rejection locks records and ignores stale rejection from an older profile',
    () async {
      final store = _MemoryStore();
      final app = _PairingApp(store: store);
      addTearDown(app.dispose);
      addTearDown(() {
        MediaCache.instance.accessAllowed = true;
        TopBanner.blocked = false;
      });
      final profile = ConnectionProfile(
        baseUrl: 'https://relay.example',
        token: 'current-credential',
        deviceId: 'device',
      );
      await app.saveAndActivate(profile);
      final list = ChatListController(app);
      addTearDown(list.dispose);
      list.chats = [ChatSummary(guid: 'private-history')];
      app.rejectCredential(profile.copyWith(token: 'old-credential'));
      expect(app.tokenRejected.value, isFalse);
      app.connectionProblemConfirmed.value = true;
      app.rejectCredential(profile);
      expect(app.hasProfile, isFalse);
      expect(app.profile, isNull);
      expect(app.api, isNull);
      expect(app.tokenRejected.value, isTrue);
      expect(app.connectionProblemConfirmed.value, isFalse);
      expect(list.chats, isEmpty);
      expect(await app.cache.listChats(), isEmpty);
      expect(await app.cache.listMessages('private-history'), isEmpty);
      expect(MediaCache.instance.accessAllowed, isFalse);
      for (
        var i = 0;
        i < 10 && store._values[AppController.rejectedCredentialKey] != '1';
        i++
      ) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(store._values[AppController.rejectedCredentialKey], '1');
    },
  );

  testWidgets(
    'persistent retry notice sits below the title bar in a compact card',
    (tester) async {
      final app = _PairingApp(store: _MemoryStore());
      addTearDown(app.dispose);
      final strings = MicaLocalizations.current;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: app,
          child: MaterialApp(
            home: ConnectionNoticeHost(
              child: Scaffold(
                appBar: AppBar(title: const Text('micaGO')),
                body: const SizedBox.expand(key: Key('notice-body')),
              ),
            ),
          ),
        ),
      );
      final bodyTop = tester
          .getTopLeft(find.byKey(const Key('notice-body')))
          .dy;
      final titleBottom = tester.getBottomLeft(find.byType(AppBar)).dy;
      app.connectionProblemConfirmed.value = true;
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      final label = find.text(strings.t('connection.serverUnavailable'));
      expect(label, findsOneWidget);
      expect(
        tester.getTopLeft(label).dy,
        greaterThanOrEqualTo(titleBottom + 8),
      );
      expect(
        tester.getTopLeft(find.byKey(const Key('notice-body'))).dy,
        bodyTop,
      );
      final material = find
          .ancestor(of: label, matching: find.byType(Material))
          .first;
      expect(tester.getSize(material).height, lessThanOrEqualTo(64));
      expect(tester.getSize(material).width, lessThanOrEqualTo(560));
      final card = tester.widget<Material>(material);
      expect(card.borderRadius, BorderRadius.circular(14));
      app.connectionProblemConfirmed.value = false;
      await tester.pumpAndSettle();
      expect(label, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('offline notice never opens a dialog; rejection takes priority', (
    tester,
  ) async {
    final app = _PairingApp(store: _MemoryStore());
    final profile = ConnectionProfile(
      baseUrl: 'https://relay.example',
      token: 'credential',
      deviceId: 'device',
    );
    await app.saveAndActivate(profile);
    addTearDown(app.dispose);
    addTearDown(() {
      MediaCache.instance.accessAllowed = true;
      TopBanner.blocked = false;
    });
    await tester.pumpWidget(
      ChangeNotifierProvider<AppController>.value(
        value: app,
        child: MaterialApp(
          home: const ConnectionNoticeHost(
            child: Scaffold(body: Text('screen')),
          ),
        ),
      ),
    );
    app.connectionProblemConfirmed.value = true;
    await tester.pumpAndSettle();
    final strings = MicaLocalizations.current;
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.text(strings.t('connection.serverUnavailable')),
      findsOneWidget,
    );
    app.rejectCredential(profile);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.text(strings.t('connection.tokenRejectedTitle')),
      findsOneWidget,
    );
    expect(find.text(strings.t('connection.cannotReachTitle')), findsNothing);
    expect(find.text(strings.t('common.retry')), findsNothing);
    expect(find.text(strings.t('common.dismiss')), findsNothing);
    await tester.tap(find.text(strings.t('connection.pairAgain')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(strings.t('connection.tokenRejectedBody')), findsNothing);
    expect(find.text(strings.t('connection.pairAgain')), findsNothing);
    expect(tester.getTopLeft(find.text('screen')).dy, 0);
    expect(find.text(strings.t('connection.serverUnavailable')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'failed storage preflight never redeems the single-use invitation',
    () async {
      final app = _PairingApp(store: _UnavailableStore());
      addTearDown(app.dispose);
      await expectLater(
        app.saveAndActivate(
          ConnectionProfile(
            baseUrl: 'https://relay.example',
            token: '',
            pairingCode: 'unused',
          ),
        ),
        throwsA(isA<CompatibilityStorageRequired>()),
      );
      expect(app.redemptions, 0);
      expect(app.profile, isNull);
    },
  );

  test(
    'retry after secure save failure reuses the redeemed device credential',
    () async {
      final store = _FailOnceStore();
      final app = _PairingApp(store: store);
      addTearDown(app.dispose);
      final invitation = ConnectionProfile(
        baseUrl: 'https://relay.example',
        token: 'invitation',
        pairingCode: 'invitation',
      );
      await expectLater(
        app.saveAndActivate(invitation),
        throwsA(isA<CredentialStorageException>()),
      );
      expect(app.profile, isNull);
      expect(app.redemptions, 1);
      await app.saveAndActivate(invitation);
      expect(app.redemptions, 1);
      expect(app.profile!.deviceId, 'test-device');
      expect(store._saved!.pairingCode, isNull);
      expect(store._saved!.token, 'test-device-credential');
    },
  );

  test(
    'offline batch mute preserves every route in a merged conversation',
    () async {
      final controller = AppController(store: _MemoryStore());
      const routes = ['iMessage;+1', 'iMessage;email@example.com', 'SMS;+1'];

      await expectLater(
        controller.setChatsMuted(routes, true),
        throwsA(
          isA<ApiException>().having(
            (error) => error.code,
            'code',
            'not_connected',
          ),
        ),
      );
      for (final route in routes) {
        expect(controller.isChatMuted(route), isFalse);
      }
    },
  );

  testWidgets(
    'merged chat tap only marks opened route read and notification tap opens target sub-route',
    (tester) async {
      final store = _MemoryStore();
      final fixture = _ChatFixtureCache()
        ..rows = const [
          ChatSummary(
            guid: 'iMessage;-;+15550001',
            chatIdentifier: '+15550001',
            displayName: 'Alice',
            effectiveService: 'imessage',
            lastMessageAt: 100,
            lastMessagePreview: 'hi imsg',
            hasUnread: true,
          ),
          ChatSummary(
            guid: 'SMS;-;+15550001',
            chatIdentifier: '+15550001',
            displayName: 'Alice',
            effectiveService: 'sms',
            lastMessageAt: 200,
            lastMessagePreview: 'hi sms',
            hasUnread: true,
          ),
        ];
      final app = _CachedApp(store: store, fixture: fixture);
      final contacts = _FixedContacts(store: store, id: 'contact-alice');
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      final opened = <(MergedChat, String?)>[];
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AppController>.value(value: app),
            ChangeNotifierProvider<ContactsService>.value(value: contacts),
            ChangeNotifierProvider<MessageDisplayController>.value(
              value: display,
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: const [MicaLocalizations.delegate],
            home: Scaffold(
              body: ChatListScreen(
                onOpenRoute: (merged, routeGuid) =>
                    opened.add((merged, routeGuid)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Alice').first);
      await tester.pumpAndSettle();

      expect(opened, hasLength(1));
      expect(opened.single.$2, isNull);
      expect(
        fixture.rows
            .firstWhere((r) => r.guid == 'iMessage;-;+15550001')
            .hasUnread,
        isFalse,
      );
      expect(
        fixture.rows.firstWhere((r) => r.guid == 'SMS;-;+15550001').hasUnread,
        isTrue,
      );

      // Notification tap targeting the SMS sub-route must pass initialRouteGuid
      // and mark that sub-route read.
      app.requestOpenChat('SMS;-;+15550001');
      await tester.pumpAndSettle();

      expect(opened, hasLength(2));
      expect(opened.last.$2, 'SMS;-;+15550001');
      expect(
        fixture.rows.firstWhere((r) => r.guid == 'SMS;-;+15550001').hasUnread,
        isFalse,
      );
    },
  );

  testWidgets(
    'MessageThreadScreen covered by PageRoute pauses read marking and restores activeChatGuids on pop',
    (tester) async {
      const recorder = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recorder,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        ),
      );
      final store = _MemoryStore();
      final fixture = _ChatFixtureCache();
      final app = _ThreadRouteTestApp(store: store, fixture: fixture);
      final theme = ThemeController(store: store);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      const routeGuid = 'iMessage;-;+15550009';
      final navKey = GlobalKey<NavigatorState>();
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
          child: MaterialApp(
            navigatorKey: navKey,
            navigatorObservers: [appRouteObserver],
            localizationsDelegates: const [MicaLocalizations.delegate],
            home: const MessageThreadScreen(
              merged: MergedChat(
                key: routeGuid,
                routes: [
                  ChatSummary(
                    guid: routeGuid,
                    effectiveService: 'imessage',
                    canSendTextRaw: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(app.isChatActive(routeGuid), isTrue);
      final viewedBeforeCover = app.viewedCalls.length;

      // Push a covering PageRoute.
      navKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('top')),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(app.isChatActive(routeGuid), isFalse);

      // Incoming delta message while covered must NOT mark the thread viewed.
      app.emitDelta(
        MessageModel.fromJson({
          'guid': 'm-covered',
          'chatGuid': routeGuid,
          'text': 'hidden behind page',
          'dateCreated': 500,
        }),
      );
      await tester.pump();
      expect(app.viewedCalls.length, viewedBeforeCover);

      // Pop covering PageRoute: activeChatGuids and read marking resume.
      navKey.currentState!.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(app.isChatActive(routeGuid), isTrue);
      expect(app.viewedCalls.length, greaterThan(viewedBeforeCover));
    },
  );
}

class _FixedContacts extends ContactsService {
  _FixedContacts({required super.store, required this.id});
  final String id;
  @override
  String? contactIdFor(String? handle) =>
      (handle?.isNotEmpty ?? false) ? id : null;
  @override
  String? displayNameFor(String? handle) => 'Alice';
}

class _ThreadRouteTestApp extends _CachedApp {
  _ThreadRouteTestApp({required super.store, required super.fixture});
  final _delta = StreamController<MessageModel>.broadcast();
  final List<List<String>> viewedCalls = [];

  @override
  Stream<MessageModel> get deltaMessages => _delta.stream;

  void emitDelta(MessageModel msg) => _delta.add(msg);

  @override
  Future<void> markChatsViewed(Iterable<String> guids, {int? upTo}) async {
    viewedCalls.add(guids.toList());
    await super.markChatsViewed(guids, upTo: upTo);
  }

  @override
  void dispose() {
    unawaited(_delta.close());
    super.dispose();
  }
}

class _FailOnceStore extends _MemoryStore {
  int attempts = 0;
  @override
  Future<void> saveProfile(ConnectionProfile profile) async {
    if (++attempts == 1) throw const CredentialStorageException();
    await super.saveProfile(profile);
  }
}

class _PairingApp extends AppController {
  @override
  bool get bootstrapped => true;
  _PairingApp({required super.store});
  int redemptions = 0;
  @override
  Future<ConnectionProfile> redeemPairingProfile(
    ConnectionProfile profile,
  ) async {
    redemptions++;
    return profile.copyWith(
      token: 'test-device-credential',
      deviceId: 'test-device',
      pairingCode: null,
    );
  }

  @override
  Future<bool> selectReachableCandidate({
    required String reason,
    ConnectionCandidateKind? skipKind,
  }) async => true;
}

class _ChatFixtureCache extends LocalCacheStore {
  List<ChatSummary> rows = [];
  final metadata = <String, String>{};
  Set<String> hidden = {};
  @override
  Future<void> applyReadPositions(Map<String, int> positions) async {}

  @override
  Future<void> applyUnreadMarks(Map<String, bool> marks) async {
    rows = rows
        .map(
          (row) => marks.containsKey(row.guid)
              ? row.copyWith(hasUnread: marks[row.guid], unreadCount: 0)
              : row,
        )
        .toList();
  }

  @override
  Future<String?> readMetadata(String key) async => metadata[key];
  @override
  Future<void> writeMetadata(String key, String value) async {
    metadata[key] = value;
  }

  @override
  Future<Set<String>> legacyHiddenChatGuids() async => {};
  @override
  Future<void> applyChatVisibility(Set<String> values) async {
    hidden = values;
  }

  @override
  Future<void> markChatsSeen(Iterable<String> guids, {int? upTo}) async {
    rows = rows
        .map(
          (row) => guids.contains(row.guid)
              ? row.copyWith(hasUnread: false, unreadCount: 0)
              : row,
        )
        .toList();
  }

  @override
  Future<Map<String, int>> readPositions(Iterable<String> routes) async => {
    for (final route in routes) route: 100,
  };
  @override
  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async => accessAllowed
      ? rows
            .where((row) => includeHidden || !hidden.contains(row.guid))
            .toList()
      : [];

  @override
  Future<bool> hasOtherUnreadChats(Set<String> excludeGuids) async => false;

  @override
  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async => const [];
}

class _CachedApp extends AppController {
  _CachedApp({required super.store, required this.fixture});
  final _ChatFixtureCache fixture;
  @override
  LocalCacheStore get cache => fixture;
}

class _UnavailableStore extends _MemoryStore {
  @override
  Future<void> prepareCredentialStorage({
    Future<bool> Function()? confirmCompatibility,
  }) async {
    throw const CompatibilityStorageRequired();
  }
}

class _SlowReadCache extends _ChatFixtureCache {
  final ready = Completer<void>();
  @override
  Future<void> markChatsSeen(Iterable<String> guids, {int? upTo}) async {
    await ready.future;
    await super.markChatsSeen(guids, upTo: upTo);
  }
}

class _RouteTestApp extends AppController {
  _RouteTestApp({required super.store});
  @override
  Future<bool> selectReachableCandidate({
    required String reason,
    ConnectionCandidateKind? skipKind,
  }) async => true;
  Future<bool> runSelection() =>
      super.selectReachableCandidate(reason: 'route-test');
  @override
  void connectWebSocket() {}
  @override
  Future<void> catchUp({
    required String reason,
    Duration minInterval = const Duration(seconds: 4),
  }) async {}
}

class _RealHttpOverrides extends HttpOverrides {}
