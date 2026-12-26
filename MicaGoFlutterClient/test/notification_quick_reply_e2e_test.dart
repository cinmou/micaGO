import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/network/notification_display.dart';
import 'package:mica_go/core/network/push_logic.dart';
import 'package:mica_go/core/network/push_service.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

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
  Future<void> saveProfile(ConnectionProfile profile) async => _saved = profile;
  @override
  Future<void> clearProfile() async => _saved = null;
  @override
  Future<bool> contactsMatchingEnabled() async => _contactsEnabled;
  @override
  Future<void> setContactsMatchingEnabled(bool enabled) async =>
      _contactsEnabled = enabled;
  @override
  Future<String?> readValue(String key) async => _values[key];
  @override
  Future<void> writeValue(String key, String value) async =>
      _values[key] = value;
  @override
  Future<void> deleteValue(String key) async => _values.remove(key);
}

class _RealHttpOverrides extends HttpOverrides {}

class _SharedTlsFixture {
  final Directory dir;
  final SecurityContext context;
  final String pin;

  _SharedTlsFixture._(this.dir, this.context, this.pin);

  static Future<_SharedTlsFixture> create() async {
    final dir = await Directory.systemTemp.createTemp('micago-notif-tls-');
    final certPath = '${dir.path}/cert.pem';
    final keyPath = '${dir.path}/key.pem';
    final res = await Process.run('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      keyPath,
      '-out',
      certPath,
      '-days',
      '2',
      '-subj',
      '/CN=127.0.0.1',
    ]);
    if (res.exitCode != 0) {
      throw StateError('openssl failed: ${res.stderr}');
    }
    final pem = await File(certPath).readAsString();
    final pin = sha256
        .convert(
          base64Decode(
            pem
                .split('\n')
                .where((l) => l.isNotEmpty && !l.startsWith('-----'))
                .join(),
          ),
        )
        .toString();
    final ctx = SecurityContext()
      ..useCertificateChain(certPath)
      ..usePrivateKey(keyPath);
    return _SharedTlsFixture._(dir, ctx, pin);
  }

  Future<void> dispose() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

class _MockRelayEndpoint {
  final HttpServer server;
  final String baseUrl;
  final String wsUrl;
  int sendStatus = 200;
  int readStateStatus = 200;
  final List<String> sentMessages = [];
  final List<int> patchedReadThroughs = [];
  int requestCount = 0;

  _MockRelayEndpoint._(this.server)
    : baseUrl = 'https://127.0.0.1:${server.port}',
      wsUrl = 'wss://127.0.0.1:${server.port}/ws';

  static Future<_MockRelayEndpoint> start(_SharedTlsFixture tls) async {
    final srv = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls.context,
    );
    final ep = _MockRelayEndpoint._(srv);
    srv.listen((req) {
      unawaited(ep._handle(req).catchError((Object _) {}));
    });
    return ep;
  }

  Future<void> _handle(HttpRequest req) async {
    requestCount++;
    final path = req.uri.path;
    Future<void> jsonResp(int status, Object body) async {
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body));
      await req.response.close();
    }

    if (path.endsWith('/send')) {
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final msg = body['message'] as String;
      if (sendStatus == 200) {
        sentMessages.add(msg);
        await jsonResp(200, {
          'guid': 'srv-reply-${sentMessages.length}',
          'chatGuid': Uri.decodeComponent(
            path.split('/api/chats/').last.split('/send').first,
          ),
          'text': msg,
          'isFromMe': true,
          'dateCreated': DateTime.now().millisecondsSinceEpoch,
        });
        return;
      }
      if (sendStatus == 202) {
        await jsonResp(202, {
          'state': 'sent_unconfirmed',
          'recoverable': true,
          'message': 'Server confirmation timed out',
        });
        return;
      }
      if (sendStatus == 401) {
        await jsonResp(401, {
          'error': {'code': 'unauthorized', 'message': 'Token rejected'},
        });
        return;
      }
      await jsonResp(sendStatus, {
        'error': {'code': 'http_$sendStatus', 'message': 'Error $sendStatus'},
      });
      return;
    }

    if (path == '/api/read-state' && req.method == 'GET') {
      if (readStateStatus != 200) {
        await jsonResp(readStateStatus, {
          'error': {'code': 'http_$readStateStatus', 'message': 'Unavailable'},
        });
        return;
      }
      await jsonResp(200, {'serverId': 'srv-1', 'revision': 1, 'data': []});
      return;
    }

    if (path == '/api/read-state' && req.method == 'PATCH') {
      if (readStateStatus != 200) {
        await jsonResp(readStateStatus, {
          'error': {'code': 'http_$readStateStatus', 'message': 'Unavailable'},
        });
        return;
      }
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final changes = (body['changes'] as List).cast<Map<String, dynamic>>();
      final change = changes.single;
      final through = (change['readThrough'] as num).toInt();
      patchedReadThroughs.add(through);
      await jsonResp(200, {
        'serverId': 'srv-1',
        'revision': 2,
        'data': [
          {
            'chatGuid': change['chatGuid'],
            'readThrough': through,
            'markedUnread': false,
            'unreadRevision': 1,
          },
        ],
      });
      return;
    }

    await jsonResp(404, {'error': {'code': 'not_found', 'message': path}});
  }

  Future<void> close() => server.close(force: true);
}

Future<int> _unusedLocalPort() async {
  final srv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = srv.port;
  await srv.close();
  return port;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previousOverrides = HttpOverrides.current;
  final shownNotifications = <Map<Object?, Object?>>[];
  final cancelledNotificationIds = <int>[];
  final plugin = FlutterLocalNotificationsPlugin();
  late _SharedTlsFixture tls;
  late Directory dbDir;

  setUpAll(() async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    dbDir = await Directory.systemTemp.createTemp('micago-notif-e2e-db-');
    await databaseFactory.setDatabasesPath(dbDir.path);
    HttpOverrides.global = _RealHttpOverrides();
    tls = await _SharedTlsFixture.create();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('dexterous.com/flutter/local_notifications'),
          (call) async {
            if (call.method == 'show') {
              shownNotifications.add(call.arguments as Map<Object?, Object?>);
            } else if (call.method == 'cancel') {
              final args = call.arguments;
              if (args is int) {
                cancelledNotificationIds.add(args);
              } else if (args is Map && args['id'] is int) {
                cancelledNotificationIds.add(args['id'] as int);
              }
            }
            return true;
          },
        );
    await plugin.initialize(
      const InitializationSettings(
        android: AndroidInitializationSettings('icon'),
      ),
    );
  });

  setUp(() {
    shownNotifications.clear();
    cancelledNotificationIds.clear();
  });

  tearDownAll(() async {
    HttpOverrides.global = previousOverrides;
    await tls.dispose();
    try {
      await dbDir.delete(recursive: true);
    } catch (_) {}
  });

  group('Notification quick reply presets, toggle, and display', () {
    test('toggle OFF omits reply action while keeping mark-as-read', () async {
      await showMessageNotification(
        plugin,
        chatGuid: 'iMessage;-;+15551112222',
        messageGuid: 'm-off-1',
        deviceId: 'dev-1',
        senderName: 'Alice',
        conversationTitle: 'Alice',
        body: 'Hi there',
        timestampMs: 1000,
        quickReplyEnabled: false,
      );
      final android =
          shownNotifications.last['platformSpecifics'] as Map<Object?, Object?>;
      final actions = (android['actions'] as List).cast<Map<Object?, Object?>>();
      expect(actions.map((a) => a['id']), [notificationReadActionId]);
    });

    test('toggle ON populates custom 1..4 presets (trimmed, deduped, capped) and empty list keeps free-form input', () async {
      final normalized = normalizeNotificationQuickReplies([
        '  On my way  ',
        'On my way',
        '',
        'Call me',
        '👍',
        'In a meeting',
        'Fifth ignored',
      ]);
      expect(normalized, ['On my way', 'Call me', '👍', 'In a meeting']);
      expect(
        decodeNotificationQuickReplies(
          encodeNotificationQuickReplies(normalized),
        ),
        normalized,
      );
      expect(
        decodeNotificationQuickReplies(encodeNotificationQuickReplies([])),
        isEmpty,
      );
      expect(decodeNotificationQuickReplies(null), isNull);

      await showMessageNotification(
        plugin,
        chatGuid: 'iMessage;-;+15551112222',
        messageGuid: 'm-custom-1',
        deviceId: 'dev-1',
        senderName: 'Alice',
        conversationTitle: 'Alice',
        body: 'Where are you?',
        timestampMs: 2000,
        quickReplyEnabled: true,
        replyChoices: normalized,
      );
      var android =
          shownNotifications.last['platformSpecifics'] as Map<Object?, Object?>;
      var replyAction = (android['actions'] as List)
          .cast<Map<Object?, Object?>>()
          .firstWhere((a) => a['id'] == notificationReplyActionId);
      expect(replyAction['allowGeneratedReplies'], isTrue);
      var input =
          (replyAction['inputs'] as List).first as Map<Object?, Object?>;
      expect(input['allowFreeFormInput'], isTrue);
      expect(input['choices'], ['On my way', 'Call me', '👍', 'In a meeting']);

      // Explicit empty preset list: still allows free-form typing/voice reply.
      await showMessageNotification(
        plugin,
        chatGuid: 'iMessage;-;+15551112222',
        messageGuid: 'm-empty-1',
        deviceId: 'dev-1',
        senderName: 'Alice',
        conversationTitle: 'Alice',
        body: 'Ping',
        timestampMs: 3000,
        quickReplyEnabled: true,
        replyChoices: const [],
      );
      android =
          shownNotifications.last['platformSpecifics'] as Map<Object?, Object?>;
      replyAction = (android['actions'] as List)
          .cast<Map<Object?, Object?>>()
          .firstWhere((a) => a['id'] == notificationReplyActionId);
      input = (replyAction['inputs'] as List).first as Map<Object?, Object?>;
      expect(input['allowFreeFormInput'], isTrue);
      expect(input['choices'], isEmpty);
    });

    test('localized defaults match English, Simplified Chinese, and Traditional Chinese', () {
      expect(
        localizedDefaultNotificationQuickReplies(
          MicaLocalizations.fromSavedLanguage('english'),
        ),
        ['OK', 'Got it', 'On my way', 'Talk later'],
      );
      expect(
        localizedDefaultNotificationQuickReplies(
          MicaLocalizations.fromSavedLanguage('simplifiedChinese'),
        ),
        ['好的', '收到', '在路上', '稍后回复'],
      );
      expect(
        localizedDefaultNotificationQuickReplies(
          MicaLocalizations.fromSavedLanguage('traditionalChinese'),
        ),
        ['好的', '收到', '在路上', '稍後回覆'],
      );
    });
  });

  group('Background notification actions multi-route fallback & safety', () {
    test('reply falls back from refused dead LAN route to live backup route safely', () async {
      final deadPort = await _unusedLocalPort();
      final backup = await _MockRelayEndpoint.start(tls);
      addTearDown(backup.close);

      final store = _MemoryStore();
      const deviceId = 'dev-bg-1';
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: 'https://127.0.0.1:$deadPort',
          token: 'bg-token-123',
          tlsFingerprint: tls.pin,
          deviceId: deviceId,
          lanRoutes: [
            EndpointRef(
              baseUrl: 'https://127.0.0.1:$deadPort',
              wsUrl: 'wss://127.0.0.1:$deadPort/ws',
            ),
            EndpointRef(
              baseUrl: backup.baseUrl,
              wsUrl: backup.wsUrl,
              vpn: true,
            ),
          ],
          selectedBaseUrl: 'https://127.0.0.1:$deadPort',
          mode: ConnectionMode.lanFirst,
        ),
      );

      final payload = notificationPayload(
        'iMessage;-;+15551112222',
        deviceId,
        readThrough: 5000,
      );
      final result = await sendNotificationReply(
        payload,
        '  On my way!  ',
        storeOverride: store,
      );

      expect(result, 'reply sent');
      expect(backup.sentMessages, ['On my way!']);
    });

    test('reply NEVER falls back to backup route on uncertain post-connect error (202 / 504) to prevent duplicate sends', () async {
      final primary = await _MockRelayEndpoint.start(tls);
      addTearDown(primary.close);
      final backup = await _MockRelayEndpoint.start(tls);
      addTearDown(backup.close);

      final store = _MemoryStore();
      const deviceId = 'dev-bg-2';
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: primary.baseUrl,
          token: 'bg-token-123',
          tlsFingerprint: tls.pin,
          deviceId: deviceId,
          lanRoutes: [
            EndpointRef(baseUrl: primary.baseUrl, wsUrl: primary.wsUrl),
            EndpointRef(
              baseUrl: backup.baseUrl,
              wsUrl: backup.wsUrl,
              vpn: true,
            ),
          ],
          selectedBaseUrl: primary.baseUrl,
          mode: ConnectionMode.lanFirst,
        ),
      );

      final payload = notificationPayload('iMessage;-;+15551112222', deviceId);

      // Case 1: 202 send_confirmation_timeout
      primary.sendStatus = 202;
      expect(
        await sendNotificationReply(payload, 'No duplicates', storeOverride: store),
        'reply pending',
      );
      expect(backup.requestCount, 0);

      // Case 2: 504 gateway timeout
      primary.sendStatus = 504;
      expect(
        await sendNotificationReply(payload, 'No duplicates 2', storeOverride: store),
        'reply pending',
      );
      expect(backup.requestCount, 0);

      // Case 3: 401 unauthorized -> rejected without trying backup or wiping profile
      primary.sendStatus = 401;
      expect(
        await sendNotificationReply(payload, 'Rejected', storeOverride: store),
        'reply rejected',
      );
      expect(backup.requestCount, 0);
      expect(await store.loadProfile(), isNotNull);
    });

    test('mark-as-read idempotently falls back across 502/refused primary route to live backup and saves read position', () async {
      final primary = await _MockRelayEndpoint.start(tls);
      addTearDown(primary.close);
      final backup = await _MockRelayEndpoint.start(tls);
      addTearDown(backup.close);
      primary.readStateStatus = 502;

      final store = _MemoryStore();
      final cache = LocalCacheStore();
      await cache.open();
      addTearDown(cache.close);

      const deviceId = 'dev-bg-read';
      const chatGuid = 'iMessage;-;+15551112222';
      await cache.upsertChats([
        const ChatSummary(
          guid: chatGuid,
          chatIdentifier: '+15551112222',
          serviceName: 'iMessage',
          effectiveService: 'imessage',
          lastMessageAt: 7777,
        ),
      ]);
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: primary.baseUrl,
          token: 'bg-token-123',
          tlsFingerprint: tls.pin,
          deviceId: deviceId,
          lanRoutes: [
            EndpointRef(baseUrl: primary.baseUrl, wsUrl: primary.wsUrl),
            EndpointRef(
              baseUrl: backup.baseUrl,
              wsUrl: backup.wsUrl,
              vpn: true,
            ),
          ],
          selectedBaseUrl: primary.baseUrl,
          mode: ConnectionMode.lanFirst,
        ),
      );

      final payload = notificationPayload(chatGuid, deviceId, readThrough: 7777);
      final result = await markNotificationRead(
        payload,
        storeOverride: store,
        cacheOverride: cache,
      );

      expect(result, 'read saved');
      expect(backup.patchedReadThroughs, [7777]);
      expect((await cache.readPositions([chatGuid]))[chatGuid], 7777);
    });

    test('handleNotificationReply shows localized failure status in saved language and clears stale status on subsequent success', () async {
      final server = await _MockRelayEndpoint.start(tls);
      addTearDown(server.close);

      final store = _MemoryStore();
      const deviceId = 'dev-bg-status';
      const chatGuid = 'iMessage;-;+15559998888';
      await store.writeValue('micago.theme.lang', 'simplifiedChinese');
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: server.baseUrl,
          token: 'bg-token-123',
          tlsFingerprint: tls.pin,
          deviceId: deviceId,
          mode: ConnectionMode.lanFirst,
        ),
      );

      final payload = notificationPayload(chatGuid, deviceId, readThrough: 9000);
      final statusId = notificationIdForMessage('reply-status:$chatGuid');

      // 1) Uncertain 202 -> shows Simplified Chinese pending notice.
      server.sendStatus = 202;
      expect(
        await handleNotificationReply(
          payload,
          '好的',
          storeOverride: store,
          pluginOverride: plugin,
        ),
        'reply pending',
      );
      expect(shownNotifications, hasLength(1));
      expect(shownNotifications.last['id'], statusId);
      expect(
        shownNotifications.last['body'],
        MicaLocalizations.fromSavedLanguage(
          'simplifiedChinese',
        ).t('notif.replyPending'),
      );

      // 2) Subsequent reply succeeds -> cancels stale reply-status notification.
      server.sendStatus = 200;
      expect(
        await handleNotificationReply(
          payload,
          '收到',
          storeOverride: store,
          pluginOverride: plugin,
        ),
        'reply sent',
      );
      expect(server.sentMessages, ['收到']);
      expect(cancelledNotificationIds, contains(statusId));
    });
  });
}
