import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/media_cache.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';
import 'package:mica_go/features/chats/models/merged_chat.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/chats/thread_details_screen.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:provider/provider.dart';

/// Valid 1x1 red PNG image bytes.
final Uint8List _validPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _StubStore implements SecureStore {
  final values = <String, String>{};
  @override
  Future<String?> readValue(String key) async => values[key];
  @override
  Future<void> writeValue(String key, String value) async =>
      values[key] = value;
  @override
  Future<void> deleteValue(String key) async => values.remove(key);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DetailsLocalCache extends LocalCacheStore {
  final List<MessageModel> seeded;
  _DetailsLocalCache(this.seeded);

  @override
  Future<void> open() async {}

  @override
  Stream<MessageModel> threadDetails(
    List<String> routes,
    List<MessageModel> live, {
    bool includePlainText = false,
    int pageSize = 64,
  }) async* {
    for (final m in seeded) {
      yield m;
    }
  }
}

class _TestApp extends AppController {
  final LocalCacheStore _cache;
  _TestApp(SecureStore store, this._cache) : super(store: store);

  @override
  LocalCacheStore get cache => _cache;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('micago-media-net-test-');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test(
    'media thumbnails write to disk cache, coalesce concurrent loads, and serve offline without remote fetches',
    () async {
      final cache = MediaCache();
      await cache.init(directory: tempDir);

      var remoteThumbFetches = 0;
      var offline = false;
      var simulatedLatency = const Duration(milliseconds: 60);

      final api = ApiClient(
        baseUrl: 'https://mac.local',
        token: 'tok',
        httpClient: MockClient((request) async {
          await Future<void>.delayed(simulatedLatency);
          if (offline) {
            throw const SocketException('network unreachable');
          }
          if (request.url.path.contains('/attachments/')) {
            remoteThumbFetches++;
            return http.Response.bytes(
              _validPng,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(api.close);

      final att = AttachmentModel.fromJson({
        'guid': 'att-photo-1',
        'transferName': 'sunset.jpg',
        'mimeType': 'image/jpeg',
        'totalBytes': 120000,
        'attachmentKind': 'image',
        'isPreviewableImage': true,
      });

      // 5 concurrent thumbnail requests for the same attachment coalesce into 1 remote call.
      final concurrent = await Future.wait(
        List.generate(5, (_) => cache.attachmentPreview(api, att)),
      );
      expect(remoteThumbFetches, 1);
      for (final bytes in concurrent) {
        expect(bytes, equals(_validPng));
      }

      // Ensure disk write completed and verify the cache file physically exists on disk.
      await cache.prune();
      final cachedFile = File(
        '${tempDir.path}/${fileNameForMediaKey(MediaCache.previewMediaKey(att))}',
      );
      expect(await cachedFile.exists(), isTrue);
      expect(await cachedFile.readAsBytes(), equals(_validPng));

      // Simulate cold restart (empty memory LRU) + completely offline network.
      offline = true;
      simulatedLatency = Duration.zero;
      final coldCache = MediaCache();
      await coldCache.init(directory: tempDir);

      final fromDiskOffline = await coldCache.attachmentPreview(api, att);
      expect(fromDiskOffline, equals(_validPng));
      expect(remoteThumbFetches, 1); // ZERO remote calls on disk cache hit!
    },
  );

  test(
    'weak network failures do not corrupt disk cache and recover cleanly once network returns',
    () async {
      final cache = MediaCache();
      await cache.init(directory: tempDir);

      var failMode = true;
      var attempts = 0;
      final api = ApiClient(
        baseUrl: 'https://mac.local',
        token: 'tok',
        httpClient: MockClient((request) async {
          attempts++;
          if (failMode) {
            return http.Response('{"error":"gateway timeout"}', 504);
          }
          return http.Response.bytes(
            _validPng,
            200,
            headers: {'content-type': 'image/png'},
          );
        }),
      );
      addTearDown(api.close);

      final att = AttachmentModel.fromJson({
        'guid': 'att-weak-net-1',
        'transferName': 'mountain.png',
        'mimeType': 'image/png',
        'totalBytes': 8000,
        'attachmentKind': 'image',
        'isPreviewableImage': true,
      });

      // Under weak network / 504, fetch fails without polluting memory or disk.
      await expectLater(
        cache.attachmentPreview(api, att),
        throwsA(isA<ApiException>()),
      );
      await cache.prune();
      expect(cache.memoryHit(MediaCache.previewMediaKey(att)), isNull);
      expect(await tempDir.list().toList(), isEmpty);

      // Network recovers -> retry succeeds, caches to memory & disk, subsequent reads hit cache.
      failMode = false;
      final recovered = await cache.attachmentPreview(api, att);
      expect(recovered, equals(_validPng));
      final attemptsAfterRecovery = attempts;

      // Second read hits memory cache without touching network.
      final cachedAgain = await cache.attachmentPreview(api, att);
      expect(cachedAgain, equals(_validPng));
      expect(attempts, attemptsAfterRecovery);
    },
  );

  testWidgets(
    'ThreadDetailsScreen media grid renders cached images and avoids re-fetching on reopen or offline',
    (tester) async {
      ThreadDetailsCache.clear();
      await MediaCache.instance.clear();
      var thumbFetches = 0;
      var offline = false;

      final mediaMsg = MessageModel.fromJson({
        'guid': 'msg-img-1',
        'chatGuid': 'iMessage;-;bob@icloud.com',
        'dateCreated': 1765000000000,
        'attachments': [
          {
            'guid': 'att-details-grid-1',
            'transferName': 'photo.png',
            'mimeType': 'image/png',
            'totalBytes': 4096,
            'attachmentKind': 'image',
            'isPreviewableImage': true,
          },
        ],
      });

      final api = ApiClient(
        baseUrl: 'https://mac.local',
        token: 'tok',
        httpClient: MockClient((request) async {
          if (offline) {
            throw const SocketException('offline');
          }
          if (request.url.path == '/api/chats/media') {
            return http.Response(
              jsonEncode({'data': [mediaMsg.toJson()], 'hasMore': false}),
              200,
            );
          }
          if (request.url.path.contains('/attachments/att-details-grid-1')) {
            thumbFetches++;
            return http.Response.bytes(
              _validPng,
              200,
              headers: {'content-type': 'image/png'},
            );
          }
          return http.Response('not found', 404);
        }),
      );
      addTearDown(() async {
        api.close();
        ThreadDetailsCache.clear();
      });

      final route = ChatSummary.fromJson({
        'guid': 'iMessage;-;bob@icloud.com',
        'chatIdentifier': 'bob@icloud.com',
        'effectiveService': 'imessage',
      });
      final merged = MergedChat(key: 'bob', routes: [route]);

      final store = _StubStore();
      final theme = ThemeController(store: store);
      final app = _TestApp(store, _DetailsLocalCache([mediaMsg]));
      final contacts = ContactsService(store: store);
      addTearDown(() {
        app.dispose();
        contacts.dispose();
        theme.dispose();
      });

      Widget buildApp() => MultiProvider(
        providers: [
          ChangeNotifierProvider<AppController>.value(value: app),
          ChangeNotifierProvider<ThemeController>.value(value: theme),
          ChangeNotifierProvider<ContactsService>.value(value: contacts),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: const [
            MicaLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          home: ThreadDetailsScreen(
            title: 'Bob',
            merged: merged,
            active: route,
            messages: [mediaMsg],
            resolveName: (_) => null,
            api: api,
            onSwitchRoute: (_) {},
            onMergedDisplayChanged: () {},
            onOpenSearch: () {},
          ),
        ),
      );

      // First open: fetches thumbnail once and renders an Image widget.
      await tester.pumpWidget(buildApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 50));
      expect(thumbFetches, 1);
      expect(find.byType(Image), findsOneWidget);

      // Go completely offline and reopen ThreadDetailsScreen from scratch.
      offline = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.pumpWidget(buildApp());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Still displays the cached Image with ZERO additional remote fetches!
      expect(thumbFetches, 1);
      expect(find.byType(Image), findsOneWidget);
      await MediaCache.instance.clear();
    },
  );
}
