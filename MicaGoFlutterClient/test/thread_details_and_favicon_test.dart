import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/network/favicon_service.dart';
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
final Uint8List _samplePng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

Uint8List _wrapPngInIco(Uint8List pngBytes, {int width = 32, int height = 32}) {
  final out = Uint8List(6 + 16 + pngBytes.length);
  final data = ByteData.sublistView(out);
  data.setUint16(0, 0, Endian.little); // reserved
  data.setUint16(2, 1, Endian.little); // type = ICO
  data.setUint16(4, 1, Endian.little); // image count = 1
  out[6] = width;
  out[7] = height;
  data.setUint16(10, 1, Endian.little); // planes
  data.setUint16(12, 32, Endian.little); // bitCount
  data.setUint32(14, pngBytes.length, Endian.little);
  data.setUint32(18, 22, Endian.little); // offset
  out.setRange(22, 22 + pngBytes.length, pngBytes);
  return out;
}

Uint8List _build32BitDibIco() {
  // 2x2 uncompressed 32-bit BGRA DIB (ICO stores biHeight = 2 * height = 4)
  const w = 2;
  const h = 2;
  const headerSize = 40;
  const xorSize = w * h * 4;
  const andSize = h * 4; // 1bpp padded to 4 bytes per row
  const dibLen = headerSize + xorSize + andSize;
  final out = Uint8List(6 + 16 + dibLen);
  final data = ByteData.sublistView(out);
  data.setUint16(2, 1, Endian.little); // ICO
  data.setUint16(4, 1, Endian.little); // count = 1
  out[6] = w;
  out[7] = h;
  data.setUint16(10, 1, Endian.little);
  data.setUint16(12, 32, Endian.little);
  data.setUint32(14, dibLen, Endian.little);
  data.setUint32(18, 22, Endian.little);

  const dibOffset = 22;
  data.setUint32(dibOffset + 0, headerSize, Endian.little);
  data.setInt32(dibOffset + 4, w, Endian.little);
  data.setInt32(dibOffset + 8, h * 2, Endian.little); // doubled in ICO
  data.setUint16(dibOffset + 12, 1, Endian.little); // planes
  data.setUint16(dibOffset + 14, 32, Endian.little); // bpp
  data.setUint32(dibOffset + 16, 0, Endian.little); // BI_RGB
  data.setUint32(dibOffset + 20, xorSize, Endian.little);
  // Fill 4 BGRA pixels (solid blue)
  for (var i = 0; i < w * h; i++) {
    final p = dibOffset + headerSize + i * 4;
    out[p] = 0xFF; // B
    out[p + 1] = 0x40; // G
    out[p + 2] = 0x00; // R
    out[p + 3] = 0xFF; // A
  }
  return out;
}

class _StubSecureStore implements SecureStore {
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

class _EmptyCache extends LocalCacheStore {
  @override
  Future<void> open() async {}

  @override
  Stream<MessageModel> threadDetails(
    List<String> routes,
    List<MessageModel> live, {
    bool includePlainText = false,
    int pageSize = 64,
  }) async* {
    for (final m in live) {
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
  group('Favicon parsing & caching', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('micago-favicon-test-');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('extracts PNG from ICO and decodes 32-bit DIB ICO to valid BMP', () async {
      final pngIco = _wrapPngInIco(_samplePng);
      final extractedPng = extractDisplayableFaviconBytes(pngIco);
      expect(extractedPng, isNotNull);
      expect(extractedPng, equals(_samplePng));

      final dibIco = _build32BitDibIco();
      final extractedBmp = extractDisplayableFaviconBytes(dibIco);
      expect(extractedBmp, isNotNull);
      expect(extractedBmp![0], 0x42); // 'B'
      expect(extractedBmp[1], 0x4D); // 'M'
      // Confirm Flutter's actual image codec decodes the converted BMP cleanly.
      final codec = await ui.instantiateImageCodec(extractedBmp);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 2);
      expect(frame.image.height, 2);
      frame.image.dispose();
      codec.dispose();

      // HTML error pages must be rejected.
      final htmlBytes = Uint8List.fromList(utf8.encode('<html>404</html>'));
      expect(extractDisplayableFaviconBytes(htmlBytes), isNull);
    });

    test('discovers PNG icon from HTML link tags and skips SVG', () {
      const html = '''
      <html><head>
        <link rel="icon" type="image/svg+xml" href="/logo.svg">
        <link rel="shortcut icon" href="/legacy.ico">
        <link rel="apple-touch-icon" href="/apple-180.png">
        <link rel="icon" type="image/png" href="/icon-32.png">
      </head></html>
      ''';
      final urls = extractHtmlIconUrls(html, Uri.parse('https://example.org/docs/page'));
      expect(urls.map((u) => u.path).toList(), [
        '/icon-32.png',
        '/apple-180.png',
        '/legacy.ico',
      ]);
    });

    test('coalesces requests, persists to disk, and serves offline from cache', () async {
      final cache = MediaCache();
      await cache.init(directory: tempDir);
      var networkFetches = 0;
      var offline = false;

      final client = MockClient((request) async {
        networkFetches++;
        if (offline) {
          throw const SocketException('offline');
        }
        if (request.url.path == '/favicon.ico') {
          return http.Response('not found', 404);
        }
        if (request.url.path == '/page-a' || request.url.path == '/') {
          return http.Response(
            '<html><head><link rel="icon" href="/assets/icon.png"></head></html>',
            200,
          );
        }
        if (request.url.path == '/assets/icon.png') {
          return http.Response.bytes(_samplePng, 200);
        }
        return http.Response('not found', 404);
      });

      final service = FaviconService(cache: cache, httpClient: client);
      addTearDown(service.close);

      // Concurrent requests for multiple paths on the same origin share 1 fetch.
      final results = await Future.wait([
        service.load('https://docs.example.com/page-a'),
        service.load('https://docs.example.com/page-b'),
        service.load('https://docs.example.com/page-c'),
      ]);
      for (final r in results) {
        expect(r, equals(_samplePng));
      }
      // Exactly 3 HTTP requests total for the single origin: /favicon.ico (404), HTML, /assets/icon.png.
      expect(networkFetches, 3);
      expect(service.memoryHit('https://docs.example.com/other'), equals(_samplePng));

      // Flush disk writes, then simulate cold restart + complete offline state.
      await cache.prune();
      offline = true;
      final coldCache = MediaCache();
      await coldCache.init(directory: tempDir);
      final offlineService = FaviconService(cache: coldCache, httpClient: client);
      addTearDown(offlineService.close);

      final beforeOfflineFetches = networkFetches;
      final diskHit = await offlineService.load('https://docs.example.com/any-article');
      expect(diskHit, equals(_samplePng));
      expect(networkFetches, beforeOfflineFetches);
    });

    test('transient offline failure is not negative-cached and recovers when online', () async {
      final cache = MediaCache();
      await cache.init(directory: tempDir);
      var online = false;

      final client = MockClient((request) async {
        if (!online) throw const SocketException('network down');
        if (request.url.path == '/favicon.ico') {
          return http.Response.bytes(_wrapPngInIco(_samplePng), 200);
        }
        return http.Response('missing', 404);
      });

      final service = FaviconService(cache: cache, httpClient: client);
      addTearDown(service.close);

      expect(await service.load('https://retry.example.com/home'), isNull);
      online = true;
      final recovered = await service.load('https://retry.example.com/home');
      expect(recovered, equals(_samplePng));
    });
  });

  group('ThreadDetailsScreen theme alignment', () {
    Future<void> pumpDetails(
      WidgetTester tester, {
      required AppThemeStyle style,
      required MergedChat merged,
      required ChatSummary active,
    }) async {
      ThreadDetailsCache.clear();
      final store = _StubSecureStore();
      final theme = ThemeController(store: store);
      await theme.setThemeStyle(style);
      final app = _TestApp(store, _EmptyCache());
      final contacts = ContactsService(store: store);
      addTearDown(() {
        app.dispose();
        contacts.dispose();
        theme.dispose();
      });

      await tester.pumpWidget(
        MultiProvider(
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
              title: 'Alice',
              merged: merged,
              active: active,
              messages: const [],
              resolveName: (_) => null,
              api: null,
              onSwitchRoute: (_) {},
              onMergedDisplayChanged: () {},
              onOpenSearch: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final imessageRoute = ChatSummary.fromJson({
      'guid': 'iMessage;-;alice@icloud.com',
      'chatIdentifier': 'alice@icloud.com',
      'effectiveService': 'imessage',
    });
    final smsRoute = ChatSummary.fromJson({
      'guid': 'SMS;-;+15550001111',
      'chatIdentifier': '+15550001111',
      'effectiveService': 'sms',
    });
    final singleImessage = MergedChat(key: 'c1', routes: [imessageRoute]);
    final singleSms = MergedChat(key: 'c2', routes: [smsRoute]);

    testWidgets('MD3 shows service label subtitle and native SegmentedButton', (tester) async {
      await pumpDetails(
        tester,
        style: AppThemeStyle.md3,
        merged: singleImessage,
        active: imessageRoute,
      );
      expect(find.text('iMessage'), findsOneWidget);
      expect(find.text('alice@icloud.com'), findsNothing);
      expect(find.byType(SegmentedButton<Object>), findsNothing);
      // Verify standard Material SegmentedButton is rendered.
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('SegmentedButton<')),
        findsOneWidget,
      );
    });

    testWidgets('Liquid Glass shows SMS label subtitle and MicaGlassSegmentedControl', (tester) async {
      await pumpDetails(
        tester,
        style: AppThemeStyle.liquidGlass,
        merged: singleSms,
        active: smsRoute,
      );
      expect(find.text('SMS'), findsOneWidget);
      expect(find.text('+15550001111'), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('MicaGlassSegmentedControl<')),
        findsOneWidget,
      );
    });

    testWidgets('Miuix shows service label subtitle and MicaMiuixSegmentedControl', (tester) async {
      await pumpDetails(
        tester,
        style: AppThemeStyle.miuix,
        merged: singleImessage,
        active: imessageRoute,
      );
      expect(find.text('iMessage'), findsOneWidget);
      expect(find.text('alice@icloud.com'), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w.runtimeType.toString().startsWith('MicaMiuixSegmentedControl<')),
        findsOneWidget,
      );
    });
  });
}
