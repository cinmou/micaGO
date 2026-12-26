import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/network/connection_candidate.dart';
import 'package:mica_go/core/network/websocket_client.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/features/chats/chat_list_controller.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/chats/thread_controller.dart';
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

class _FaultConfig {
  Duration defaultLatency = Duration.zero;
  final Map<String, Duration> pathLatency = {};
  final Map<String, int> pathFailStatus = {};
  final Map<String, int> pathFailRemaining = {};
  final Map<String, Completer<void>> pathHold = {};
  bool failAllHttp = false;
  int sendStatus = 200;
  Duration sendLatency = Duration.zero;
  math.Random? chaosRng;
  double chaosFailRate = 0;
  int chaosMaxJitterMs = 0;
}

class _SharedServerState {
  final List<Map<String, dynamic>> messages = [];
  final List<Map<String, dynamic>> advertisedLanUrls = [];
  int cursor = 100;

  void addMessage({
    required String guid,
    required String chatGuid,
    required String text,
    required int dateCreated,
    bool isFromMe = false,
  }) {
    cursor++;
    messages.add({
      'guid': guid,
      'chatGuid': chatGuid,
      'text': text,
      'dateCreated': dateCreated,
      'isFromMe': isFromMe,
      'handleId': isFromMe ? null : '+15550001111',
      'sourceRowId': cursor,
      '_seq': cursor,
    });
  }
}

class _FaultyMicaGoServer {
  final HttpServer server;
  final String pin;
  final String baseUrl;
  final String wsUrl;
  final String token;
  final String deviceId;
  final _FaultConfig faults = _FaultConfig();
  final _SharedServerState shared;

  List<Map<String, dynamic>> get messages => shared.messages;
  int get cursor => shared.cursor;
  final List<WebSocket> sockets = [];

  _FaultyMicaGoServer._({
    required this.server,
    required this.pin,
    required this.token,
    required this.deviceId,
    required this.shared,
  })  : baseUrl = 'https://127.0.0.1:${server.port}',
        wsUrl = 'wss://127.0.0.1:${server.port}/ws';

  static Future<_FaultyMicaGoServer> start({
    String token =
        '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
    String deviceId = 'dev-net-1',
    _SharedServerState? shared,
  }) async {
    final dir = await Directory.systemTemp.createTemp('micago-net-test-');
    final cert = '${dir.path}/test.crt';
    final key = '${dir.path}/test.key';
    final gen = await Process.run('openssl', [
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
      '/CN=127.0.0.1',
    ]);
    if (gen.exitCode != 0) {
      throw StateError('openssl failed: ${gen.stderr}');
    }
    final pem = await File(cert).readAsString();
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
    final tls = SecurityContext()
      ..useCertificateChain(cert)
      ..usePrivateKey(key);
    final srv = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls,
    );
    final instance = _FaultyMicaGoServer._(
      server: srv,
      pin: pin,
      token: token,
      deviceId: deviceId,
      shared: shared ?? _SharedServerState(),
    );
    srv.listen((req) {
      unawaited(instance._handle(req).catchError((Object _) {}));
    });
    return instance;
  }

  void addServerMessage({
    required String guid,
    required String chatGuid,
    required String text,
    required int dateCreated,
    bool isFromMe = false,
  }) {
    shared.addMessage(
      guid: guid,
      chatGuid: chatGuid,
      text: text,
      dateCreated: dateCreated,
      isFromMe: isFromMe,
    );
  }

  void dropAllSockets() {
    for (final ws in List<WebSocket>.from(sockets)) {
      unawaited(ws.close());
    }
  }

  Future<void> _handle(HttpRequest req) async {
    final path = req.uri.path;

    if (path == '/ws') {
      final ws = await WebSocketTransformer.upgrade(req);
      sockets.add(ws);
      ws.listen(
        (_) {},
        onDone: () => sockets.remove(ws),
        onError: (_) => sockets.remove(ws),
      );
      return;
    }

    if (faults.failAllHttp) {
      req.response.statusCode = 502;
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'error': {'code': 'route_dead', 'message': 'Route unreachable'},
        }),
      );
      await req.response.close();
      return;
    }

    final hold = faults.pathHold[path];
    if (hold != null && !hold.isCompleted) {
      await hold.future;
    }

    final latency = faults.pathLatency[path] ?? faults.defaultLatency;
    if (latency > Duration.zero) {
      await Future<void>.delayed(latency);
    }

    final rng = faults.chaosRng;
    if (rng != null && faults.chaosMaxJitterMs > 0) {
      await Future<void>.delayed(
        Duration(milliseconds: rng.nextInt(faults.chaosMaxJitterMs)),
      );
    }
    if (rng != null &&
        faults.chaosFailRate > 0 &&
        (path == '/api/messages/delta' ||
            path == '/api/messages/history' ||
            path == '/api/sync/now') &&
        rng.nextDouble() < faults.chaosFailRate) {
      final code = rng.nextBool() ? 502 : 504;
      req.response.statusCode = code;
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'error': {'code': 'chaos_$code', 'message': 'Chaos HTTP $code'},
        }),
      );
      await req.response.close();
      return;
    }

    final failRem = faults.pathFailRemaining[path];
    if (failRem != null && failRem > 0) {
      faults.pathFailRemaining[path] = failRem - 1;
      final code = faults.pathFailStatus[path] ?? 502;
      req.response.statusCode = code;
      req.response.headers.contentType = ContentType.json;
      req.response.write(
        jsonEncode({
          'error': {'code': 'injected_$code', 'message': 'Injected HTTP $code'},
        }),
      );
      await req.response.close();
      return;
    }

    Future<void> ok(Object body, {int status = 200}) async {
      req.response.statusCode = status;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode(body));
      await req.response.close();
    }

    if (path == '/api/health' || path == '/api/auth/check') {
      await ok({'ok': true});
      return;
    }
    if (path == '/api/server/urls') {
      final lan = shared.advertisedLanUrls.isNotEmpty
          ? shared.advertisedLanUrls
          : [
              {
                'baseUrl': baseUrl,
                'wsUrl': wsUrl,
                'enabled': true,
                'hidden': false,
              },
            ];
      await ok({
        'connectionRevision': 'rev-1',
        'lan': lan,
      });
      return;
    }
    if (path == '/api/server/status') {
      await ok({
        'notifications': {
          'enabled': false,
          'provider': 'none',
          'preview': 'sender_and_text',
        },
      });
      return;
    }
    if (path == '/api/sync/settings') {
      await ok({'allowSmsSend': false, 'recentMessagesPerChat': 200});
      return;
    }
    if (path == '/api/sync/rules') {
      await ok({'rules': []});
      return;
    }
    if (path == '/api/devices/register') {
      await ok({
        'data': {'id': deviceId},
      });
      return;
    }
    if (path.startsWith('/api/devices/') && path.endsWith('/heartbeat')) {
      await ok({'ok': true});
      return;
    }
    if (path == '/api/chat-preferences' ||
        path == '/api/message-preferences' ||
        path == '/api/read-state') {
      await ok({'serverId': 'srv-1', 'version': 1, 'data': []});
      return;
    }
    if (path == '/api/sync/now') {
      await ok({
        'ok': true,
        'diagnostics': {
          'lastInsertedMessages': 0,
          'lastUpdatePassCount': 0,
          'lastUnsentCount': 0,
        },
      });
      return;
    }
    if (path == '/api/chats') {
      final byChat = <String, Map<String, dynamic>>{};
      for (final m in messages) {
        final cg = m['chatGuid'] as String;
        byChat[cg] = {
          'guid': cg,
          'chatIdentifier': '+15550001111',
          'serviceName': 'iMessage',
          'effectiveService': 'imessage',
          'displayName': 'Alice',
          'lastMessageText': m['text'],
          'lastMessageAt': m['dateCreated'],
          'lastMessageGuid': m['guid'],
          'lastMessageFromMe': m['isFromMe'],
        };
      }
      await ok({'data': byChat.values.toList()});
      return;
    }
    if (path == '/api/messages/history') {
      final guids = req.uri.queryParametersAll['chatGuid'] ?? const [];
      final filtered = messages
          .where((m) => guids.contains(m['chatGuid']))
          .toList();
      await ok({'data': filtered, 'hasMore': false, 'nextCursor': null});
      return;
    }
    if (path == '/api/messages/delta') {
      final rawSince = req.uri.queryParameters['since'];
      if (rawSince == null) {
        await ok({
          'messages': [],
          'chatGuids': [],
          'cursor': cursor,
          'hasMore': false,
        });
        return;
      }
      final since = int.parse(rawSince);
      final newer = messages
          .where((m) => (m['_seq'] as int) > since)
          .toList();
      final chatGuids = newer.map((m) => m['chatGuid'] as String).toSet().toList();
      await ok({
        'messages': newer,
        'chatGuids': chatGuids,
        'cursor': cursor,
        'hasMore': false,
      });
      return;
    }
    if (path.endsWith('/send')) {
      if (faults.sendLatency > Duration.zero) {
        await Future<void>.delayed(faults.sendLatency);
      }
      final rawBody = await utf8.decoder.bind(req).join();
      final parsed = jsonDecode(rawBody) as Map<String, dynamic>;
      final text = parsed['message'] as String;
      final chatGuid = Uri.decodeComponent(
        path.split('/api/chats/').last.split('/send').first,
      );
      if (faults.sendStatus != 200) {
        await ok({
          'error': {'code': 'send_error', 'message': 'injected'},
        }, status: faults.sendStatus);
        return;
      }
      final msgGuid = 'srv-out-${DateTime.now().microsecondsSinceEpoch}';
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      addServerMessage(
        guid: msgGuid,
        chatGuid: chatGuid,
        text: text,
        dateCreated: nowMs,
        isFromMe: true,
      );
      await ok(messages.last);
      return;
    }
    await ok({'error': {'code': 'not_found', 'message': path}}, status: 404);
  }

  Future<void> close() async {
    for (final ws in List<WebSocket>.from(sockets)) {
      await ws.close();
    }
    await server.close(force: true);
  }
}

Future<AppController> _bootApp(_FaultyMicaGoServer server) async {
  final store = _MemoryStore();
  await store.saveProfile(
    ConnectionProfile(
      baseUrl: server.baseUrl,
      wsUrlOverride: server.wsUrl,
      token: server.token,
      tlsFingerprint: server.pin,
      deviceId: server.deviceId,
      mode: ConnectionMode.lanFirst,
    ),
  );
  final app = AppController(store: store);
  await app.bootstrap();
  return app;
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) return;
    await Future<void>.delayed(const Duration(milliseconds: 25));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previousOverrides = HttpOverrides.current;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    HttpOverrides.global = _RealHttpOverrides();
  });

  setUp(() async {
    final dbDir = await Directory.systemTemp.createTemp('micago-net-db-');
    await databaseFactory.setDatabasesPath(dbDir.path);
    addTearDown(() async {
      try {
        await dbDir.delete(recursive: true);
      } catch (_) {}
    });
  });

  tearDownAll(() {
    HttpOverrides.global = previousOverrides;
  });

  group('Poor-network & notification-tap recovery regressions', () {
    test('A1: post-reconnect catchUp reruns after an older slow/failing catchUp finishes', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-old-1',
        chatGuid: chatGuid,
        text: 'Old message',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-old-1'));

      app.setForeground(false);
      for (final s in List<WebSocket>.from(server.sockets)) {
        await s.close();
      }
      await _waitUntil(() => app.ws.status != WsStatus.connected);

      server.addServerMessage(
        guid: 'm-notif-1',
        chatGuid: chatGuid,
        text: 'Message from notification',
        dateCreated: 2000,
      );

      final hold = Completer<void>();
      server.faults.pathHold['/api/messages/delta'] = hold;
      server.faults.pathFailStatus['/api/messages/delta'] = 502;
      server.faults.pathFailRemaining['/api/messages/delta'] = 1;

      app.setForeground(true);
      final staleCatchUp = app.catchUp(
        reason: 'thread:$chatGuid',
        minInterval: Duration.zero,
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(await app.connectForeground(reason: 'resume'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);

      hold.complete();
      await staleCatchUp;
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-notif-1'));

      expect(thread.messages.any((m) => m.guid == 'm-notif-1'), isTrue);
    });

    test('A2: /api/sync/now or preference 504 never blocks delta catch-up', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-old-1',
        chatGuid: chatGuid,
        text: 'Old message',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-old-1'));

      server.addServerMessage(
        guid: 'm-notif-2',
        chatGuid: chatGuid,
        text: 'Already in relay.db',
        dateCreated: 2000,
      );
      server.faults.pathFailStatus['/api/chat-preferences'] = 502;
      server.faults.pathFailRemaining['/api/chat-preferences'] = 1;
      server.faults.pathFailStatus['/api/sync/now'] = 504;
      server.faults.pathFailRemaining['/api/sync/now'] = 1;

      await app.catchUp(reason: 'resume', minInterval: Duration.zero);
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-notif-2'));

      expect(thread.messages.any((m) => m.guid == 'm-notif-2'), isTrue);
    });

    test('A3: onNotificationOpened actively fetches new messages even without paused lifecycle', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-old-1',
        chatGuid: chatGuid,
        text: 'Old message',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-old-1'));

      // New message arrives while WS missed the frame (no paused lifecycle transition).
      server.addServerMessage(
        guid: 'm-notif-3',
        chatGuid: chatGuid,
        text: 'Tapped from shade',
        dateCreated: 2000,
      );

      app.onNotificationOpened(chatGuid);
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-notif-3'));

      expect(app.pendingOpenChat.value, chatGuid);
      expect(thread.messages.any((m) => m.guid == 'm-notif-3'), isTrue);
    });

    test('A4/A5: ThreadController recovers automatically after transient 502/504 on history without requiring a send', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-old-1',
        chatGuid: chatGuid,
        text: 'Cached old message',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');
      await app.cache.upsertMessage(
        chatGuid,
        MessageModel.fromJson(server.messages.first),
      );

      server.addServerMessage(
        guid: 'm-notif-4',
        chatGuid: chatGuid,
        text: 'Refreshes without sending',
        dateCreated: 2000,
      );

      // Fail both initial history and initial delta once while WS is healthy.
      server.faults.pathFailStatus['/api/messages/history'] = 502;
      server.faults.pathFailRemaining['/api/messages/history'] = 1;
      server.faults.pathFailStatus['/api/messages/delta'] = 502;
      server.faults.pathFailRemaining['/api/messages/delta'] = 1;
      server.faults.pathFailStatus['/api/sync/now'] = 502;
      server.faults.pathFailRemaining['/api/sync/now'] = 1;

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();

      // Should recover automatically via bounded retry without user sending anything.
      await _waitUntil(
        () => thread.messages.any((m) => m.guid == 'm-notif-4'),
        timeout: const Duration(seconds: 6),
      );

      expect(thread.messages.any((m) => m.guid == 'm-notif-4'), isTrue);
    });

    test('A6: ThreadController opened while app.api == null reloads once connected', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-old-1',
        chatGuid: chatGuid,
        text: 'Old cached',
        dateCreated: 1000,
      );
      server.addServerMessage(
        guid: 'm-notif-6',
        chatGuid: chatGuid,
        text: 'New on server',
        dateCreated: 2000,
      );

      final store = _MemoryStore();
      final app = AppController(store: store);
      addTearDown(app.dispose);
      await app.cache.open();
      await app.cache.upsertMessage(
        chatGuid,
        MessageModel.fromJson(server.messages.first),
      );

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-old-1'));

      await store.saveProfile(
        ConnectionProfile(
          baseUrl: server.baseUrl,
          wsUrlOverride: server.wsUrl,
          token: server.token,
          tlsFingerprint: server.pin,
          deviceId: server.deviceId,
          mode: ConnectionMode.lanFirst,
        ),
      );
      await app.bootstrap();
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-notif-6'));

      expect(thread.messages.any((m) => m.guid == 'm-notif-6'), isTrue);
    });

    test('A7: ChatListController automatically recovers after initial 502 when connection becomes healthy', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-1',
        chatGuid: chatGuid,
        text: 'Hello',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);

      server.faults.pathFailStatus['/api/chats'] = 502;
      server.faults.pathFailRemaining['/api/chats'] = 1;

      final listCtrl = ChatListController(app);
      addTearDown(listCtrl.dispose);
      listCtrl.startRealtime();
      await listCtrl.load();
      expect(listCtrl.state, ChatListState.error);

      expect(await app.connectForeground(reason: 'reconnect'), isTrue);
      await _waitUntil(
        () => listCtrl.state == ChatListState.loaded && listCtrl.chats.isNotEmpty,
      );

      expect(listCtrl.state, ChatListState.loaded);
      expect(listCtrl.chats.map((c) => c.guid), contains(chatGuid));
    });

    test('B2: reconnecting on the same route reuses ApiClient without aborting an in-flight send', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-1',
        chatGuid: chatGuid,
        text: 'Seed',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-1'));

      server.faults.sendLatency = const Duration(milliseconds: 500);
      final sendFuture = thread.send('In-flight message');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect(await app.connectForeground(reason: 'reconnect'), isTrue);
      await sendFuture;

      final sent = thread.messages
          .where((m) => m.text == 'In-flight message')
          .toList();
      expect(sent, hasLength(1));
      expect(sent.single.localState, LocalSendState.confirmed);
    });

    test('B3: single/public high-latency route (4.2s RTT) connects cleanly under 8s probe timeout', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      server.faults.pathLatency['/api/health'] = const Duration(
        milliseconds: 4200,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);

      expect(await app.connectForeground(reason: 'high-latency'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      expect(app.ws.status, WsStatus.connected);
    });

    test('T1: cross-route switch (LAN -> backup LAN) mid-send gracefully retires old ApiClient without aborting in-flight send', () async {
      final shared = _SharedServerState();
      final certDir = await Directory.systemTemp.createTemp('micago-dual-tls-');
      addTearDown(() async {
        try {
          await certDir.delete(recursive: true);
        } catch (_) {}
      });
      final certPath = '${certDir.path}/shared.crt';
      final keyPath = '${certDir.path}/shared.key';
      final gen = await Process.run('openssl', [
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
      expect(gen.exitCode, 0);
      final pem = await File(certPath).readAsString();
      final sharedPin = sha256
          .convert(
            base64Decode(
              pem
                  .split('\n')
                  .where((l) => l.isNotEmpty && !l.startsWith('-----'))
                  .join(),
            ),
          )
          .toString();
      final tls = SecurityContext()
        ..useCertificateChain(certPath)
        ..usePrivateKey(keyPath);

      Future<_FaultyMicaGoServer> bindWithSharedTls() async {
        final srv = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          tls,
        );
        final instance = _FaultyMicaGoServer._(
          server: srv,
          pin: sharedPin,
          token:
              '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
          deviceId: 'dev-dual-1',
          shared: shared,
        );
        srv.listen((req) {
          unawaited(instance._handle(req).catchError((Object _) {}));
        });
        return instance;
      }

      final routeA = await bindWithSharedTls();
      addTearDown(routeA.close);
      final routeB = await bindWithSharedTls();
      addTearDown(routeB.close);
      shared.advertisedLanUrls.addAll([
        {
          'baseUrl': routeA.baseUrl,
          'wsUrl': routeA.wsUrl,
          'enabled': true,
          'hidden': false,
        },
        {
          'baseUrl': routeB.baseUrl,
          'wsUrl': routeB.wsUrl,
          'enabled': true,
          'hidden': false,
          'vpn': true,
        },
      ]);

      const chatGuid = 'iMessage;-;+15550001111';
      shared.addMessage(
        guid: 'm-seed',
        chatGuid: chatGuid,
        text: 'Seed',
        dateCreated: 1000,
      );

      final store = _MemoryStore();
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: routeA.baseUrl,
          wsUrlOverride: routeA.wsUrl,
          token: routeA.token,
          tlsFingerprint: sharedPin,
          deviceId: routeA.deviceId,
          lanRoutes: [
            EndpointRef(baseUrl: routeA.baseUrl, wsUrl: routeA.wsUrl),
            EndpointRef(baseUrl: routeB.baseUrl, wsUrl: routeB.wsUrl, vpn: true),
          ],
          selectedBaseUrl: routeA.baseUrl,
          mode: ConnectionMode.lanFirst,
        ),
      );
      final app = AppController(store: store);
      addTearDown(app.dispose);
      await app.bootstrap();
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      expect(app.api?.baseUrl, routeA.baseUrl);

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-seed'));

      // Start a slow send on routeA, then switch active route to routeB mid-flight!
      routeA.faults.sendLatency = const Duration(milliseconds: 500);
      final sendFuture = thread.send('Cross-route in-flight');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final switched = await app.selectRoute(routeB.baseUrl);
      expect(switched, RouteSwitchResult.switched);
      expect(app.api?.baseUrl, routeB.baseUrl);

      await sendFuture;
      final sent = thread.messages
          .where((m) => m.text == 'Cross-route in-flight')
          .toList();
      expect(sent, hasLength(1));
      expect(sent.single.localState, LocalSendState.confirmed);
    });

    test('T2: notification tap on zombie WS over dead route fails over to backup route and loads missed message', () async {
      final shared = _SharedServerState();
      final certDir = await Directory.systemTemp.createTemp('micago-failover-');
      addTearDown(() async {
        try {
          await certDir.delete(recursive: true);
        } catch (_) {}
      });
      final certPath = '${certDir.path}/shared.crt';
      final keyPath = '${certDir.path}/shared.key';
      final gen = await Process.run('openssl', [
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
      expect(gen.exitCode, 0);
      final pem = await File(certPath).readAsString();
      final sharedPin = sha256
          .convert(
            base64Decode(
              pem
                  .split('\n')
                  .where((l) => l.isNotEmpty && !l.startsWith('-----'))
                  .join(),
            ),
          )
          .toString();
      final tls = SecurityContext()
        ..useCertificateChain(certPath)
        ..usePrivateKey(keyPath);

      Future<_FaultyMicaGoServer> bindRoute() async {
        final srv = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          tls,
        );
        final instance = _FaultyMicaGoServer._(
          server: srv,
          pin: sharedPin,
          token:
              '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
          deviceId: 'dev-failover',
          shared: shared,
        );
        srv.listen((req) {
          unawaited(instance._handle(req).catchError((Object _) {}));
        });
        return instance;
      }

      final deadLan = await bindRoute();
      addTearDown(deadLan.close);
      final liveBackup = await bindRoute();
      addTearDown(liveBackup.close);
      shared.advertisedLanUrls.addAll([
        {
          'baseUrl': deadLan.baseUrl,
          'wsUrl': deadLan.wsUrl,
          'enabled': true,
          'hidden': false,
        },
        {
          'baseUrl': liveBackup.baseUrl,
          'wsUrl': liveBackup.wsUrl,
          'enabled': true,
          'hidden': false,
          'vpn': true,
        },
      ]);

      const chatGuid = 'iMessage;-;+15550001111';
      shared.addMessage(
        guid: 'm-home',
        chatGuid: chatGuid,
        text: 'Before leaving home',
        dateCreated: 1000,
      );

      final store = _MemoryStore();
      await store.saveProfile(
        ConnectionProfile(
          baseUrl: deadLan.baseUrl,
          wsUrlOverride: deadLan.wsUrl,
          token: deadLan.token,
          tlsFingerprint: sharedPin,
          deviceId: deadLan.deviceId,
          lanRoutes: [
            EndpointRef(baseUrl: deadLan.baseUrl, wsUrl: deadLan.wsUrl),
            EndpointRef(
              baseUrl: liveBackup.baseUrl,
              wsUrl: liveBackup.wsUrl,
              vpn: true,
            ),
          ],
          selectedBaseUrl: deadLan.baseUrl,
          mode: ConnectionMode.lanFirst,
        ),
      );
      final app = AppController(store: store);
      addTearDown(app.dispose);
      await app.bootstrap();
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-home'));

      // Simulate walking out of Wi-Fi: deadLan stops answering HTTP while its
      // open WS is still silently half-open (ws.status == WsStatus.connected).
      deadLan.faults.failAllHttp = true;
      shared.addMessage(
        guid: 'm-5g-notif',
        chatGuid: chatGuid,
        text: 'Arrived on 5G!',
        dateCreated: 2000,
      );

      expect(app.ws.status, WsStatus.connected);
      app.onNotificationOpened(chatGuid);

      await _waitUntil(
        () =>
            app.api?.baseUrl == liveBackup.baseUrl &&
            thread.messages.any((m) => m.guid == 'm-5g-notif'),
        timeout: const Duration(seconds: 6),
      );

      expect(app.api?.baseUrl, liveBackup.baseUrl);
      expect(thread.messages.any((m) => m.guid == 'm-5g-notif'), isTrue);
    });

    test('T3: runDeltaSync transient 502 while WS stays connected auto-retries and delivers missed message', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-initial',
        chatGuid: chatGuid,
        text: 'Initial',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-initial'));

      server.addServerMessage(
        guid: 'm-delta-retry',
        chatGuid: chatGuid,
        text: 'Delivered by 2s auto-retry',
        dateCreated: 2000,
      );
      server.faults.pathFailStatus['/api/messages/delta'] = 502;
      server.faults.pathFailRemaining['/api/messages/delta'] = 1;

      // WS stays connected (fallback poll is OFF); first delta fails with 502.
      await app.runDeltaSync(reason: 'transient-test');
      expect(app.ws.status, WsStatus.connected);
      expect(thread.messages.any((m) => m.guid == 'm-delta-retry'), isFalse);

      // Bounded 2s retry fires automatically without WS reconnect or user action.
      await _waitUntil(
        () => thread.messages.any((m) => m.guid == 'm-delta-retry'),
        timeout: const Duration(seconds: 5),
      );
      expect(thread.messages.any((m) => m.guid == 'm-delta-retry'), isTrue);
    });

    test('T4: chaos simulation (jitter + 20% 502/504 + periodic WS drops) converges with 0 lost and 0 duplicate messages', () async {
      final server = await _FaultyMicaGoServer.start();
      addTearDown(server.close);
      const chatGuid = 'iMessage;-;+15550001111';
      server.addServerMessage(
        guid: 'm-chaos-0',
        chatGuid: chatGuid,
        text: 'Start',
        dateCreated: 1000,
      );

      final app = await _bootApp(server);
      addTearDown(app.dispose);
      expect(await app.connectForeground(reason: 'startup'), isTrue);
      await _waitUntil(() => app.ws.status == WsStatus.connected);
      await app.runDeltaSync(reason: 'seed');

      final thread = ThreadController(app: app, chatGuid: chatGuid);
      addTearDown(thread.dispose);
      thread.start();
      await _waitUntil(() => thread.messages.any((m) => m.guid == 'm-chaos-0'));

      // Enable deterministic chaos: jitter + 20% transient 502/504.
      server.faults.chaosRng = math.Random(42);
      server.faults.chaosFailRate = 0.20;
      server.faults.chaosMaxJitterMs = 120;

      final sendFutures = <Future<void>>[];
      for (var i = 1; i <= 10; i++) {
        server.addServerMessage(
          guid: 'm-in-$i',
          chatGuid: chatGuid,
          text: 'Incoming $i',
          dateCreated: 1000 + i * 100,
        );
        if (i == 3 || i == 7) {
          server.dropAllSockets();
        }
        if (i <= 4) {
          sendFutures.add(thread.send('Outgoing $i'));
        }
        if (i % 2 == 0) {
          unawaited(app.catchUp(reason: 'chaos-$i', minInterval: Duration.zero));
        }
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }

      await Future.wait(sendFutures);

      // Network stabilizes after the elevator/subway tunnel; reconnect & converge.
      server.faults.chaosFailRate = 0;
      server.faults.chaosMaxJitterMs = 0;
      if (app.ws.status != WsStatus.connected) {
        await app.connectForeground(reason: 'post-chaos');
      }
      await app.catchUp(reason: 'post-chaos', minInterval: Duration.zero);
      await _waitUntil(
        () =>
            thread.messages.where((m) => m.guid.startsWith('m-in-')).length ==
            10,
        timeout: const Duration(seconds: 6),
      );

      final msgs = thread.messages;
      final serverGuids = msgs
          .where((m) => m.guid.isNotEmpty)
          .map((m) => m.guid)
          .toList();
      expect(
        serverGuids.toSet().length,
        serverGuids.length,
        reason: 'must have zero duplicate server GUIDs',
      );
      for (var i = 1; i <= 10; i++) {
        expect(
          msgs.any((m) => m.guid == 'm-in-$i'),
          isTrue,
          reason: 'missing incoming message m-in-$i',
        );
      }
      for (var i = 1; i <= 4; i++) {
        final out = msgs.where((m) => m.text == 'Outgoing $i').toList();
        expect(out, hasLength(1), reason: 'duplicate or missing Outgoing $i');
        expect(out.single.localState, LocalSendState.confirmed);
      }
    });
  });
}
