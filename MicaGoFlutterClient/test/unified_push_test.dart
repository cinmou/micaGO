import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/network/push_logic.dart';
import 'package:mica_go/core/network/unified_push.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';

class _NoopCache extends LocalCacheStore {
  @override
  Future<void> open() async {}

  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<Map<String, String>> readMetadataWithPrefix(String prefix) async => {};
}

class _TestApp extends AppController {
  final _NoopCache _cache = _NoopCache();
  _TestApp(SecureStore store) : super(store: store);

  @override
  LocalCacheStore get cache => _cache;
}

class _MemStore implements SecureStore {
  final Map<String, String> values = {};

  @override
  Future<ConnectionProfile?> loadProfile() async => null;

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> writeValue(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> deleteValue(String key) async {
    values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('subscription token carries endpoint and WebPush keys', () {
    final token = unifiedPushToken(
      ' https://ntfy.example.com/upAbCdEfGhIjKl?up=1 ',
      'BCVxsr7N',
      'BTBZMqHH',
    );
    expect(jsonDecode(token!), {
      'endpoint': 'https://ntfy.example.com/upAbCdEfGhIjKl?up=1',
      'p256dh': 'BCVxsr7N',
      'auth': 'BTBZMqHH',
    });
    expect(unifiedPushHost(token), 'ntfy.example.com');
  });

  test('endpoint without encryption keys is not registrable', () {
    expect(unifiedPushToken('https://x.example/a', null, 'a'), isNull);
    expect(unifiedPushToken('https://x.example/a', 'k', ''), isNull);
    expect(unifiedPushToken('', 'k', 'a'), isNull);
  });

  test('decrypted payload decodes to the shared FCM data map', () {
    final bytes = Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'type': 'message:new',
          'title': 'Alice',
          'body': '你好',
          'chatGuid': 'chat-1',
          'messageGuid': 'm-1',
        }),
      ),
    );
    final data = unifiedPushData(bytes, true)!;
    expect(data['title'], 'Alice');
    expect(pushShouldNotify(data), isTrue);
    expect(pushChatGuid(data), 'chat-1');
  });

  test('undecrypted or non-JSON content is never shown', () {
    final bytes = Uint8List.fromList(utf8.encode('{"title":"x"}'));
    expect(unifiedPushData(bytes, false), isNull);
    expect(unifiedPushData(Uint8List.fromList([0xff, 0x00]), true), isNull);
    expect(
      unifiedPushData(Uint8List.fromList(utf8.encode('[1,2]')), true),
      isNull,
    );
  });

  test('distributor labels', () {
    expect(distributorLabel('io.heckel.ntfy'), 'ntfy');
    expect(distributorLabel(micaGoAndroidPackage), 'Google Play Web Push');
    expect(distributorLabel('$micaGoAndroidPackage.dev'), 'Google Play Web Push');
    expect(distributorLabel('org.example.other'), 'org.example.other');
  });

  test(
    'AppController restores persisted UnifiedPush transport, token, and preview across reload',
    () async {
      final store = _MemStore();
      final savedToken = unifiedPushToken(
        'https://ntfy.example.com/topic',
        'BCVxsr7N',
        'BTBZMqHH',
      )!;
      store.values[pushTransportKey] = 'up:io.heckel.ntfy';
      store.values[unifiedPushTokenKey] = savedToken;
      store.values[AppController.notificationPreviewStorageKey] = 'sender';
      store.values[AppController.inAppNotificationsStorageKey] = '1';

      final app = _TestApp(store);
      addTearDown(app.dispose);
      await app.bootstrap();

      expect(app.selectedPushTransport, 'up:io.heckel.ntfy');
      expect(app.pushConfigured, isTrue);
      expect(app.pushProvider, 'unifiedpush');
      expect(app.pushEndpointHost, 'ntfy.example.com');
      expect(app.notificationShowsMessageText, isFalse);
      expect(app.inAppNotificationsEnabled, isTrue);
    },
  );

  test(
    'AppController persists FCM token on registration and restores it across reload',
    () async {
      final store = _MemStore();
      final app1 = _TestApp(store);
      await app1.setSelectedPushTransport('fcm');
      await app1.updatePushRegistration(
        provider: 'fcm',
        token: 'fcm-token-123',
        enabled: true,
      );
      app1.dispose();

      final app2 = _TestApp(store);
      addTearDown(app2.dispose);
      await app2.bootstrap();

      expect(app2.selectedPushTransport, 'fcm');
      expect(app2.pushConfigured, isTrue);
      expect(app2.pushProvider, 'fcm');
    },
  );
}
