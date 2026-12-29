import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/chats/thread_controller.dart';
import 'package:mica_go/features/chats/thread_scroll_memory.dart';

class _MemoryStore implements SecureStore {
  final values = <String, String>{};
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

class _MemoryCache extends LocalCacheStore {
  final Map<String, String> metadata = {};
  final List<MessageModel> cachedMessages = [];

  @override
  Future<String?> readMetadata(String key) async => metadata[key];

  @override
  Future<void> writeMetadata(String key, String value) async {
    metadata[key] = value;
  }

  @override
  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async {
    final matched = cachedMessages.where((m) => m.chatGuid == chatGuid).toList()
      ..sort((a, b) => (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0));
    if (limit == null || matched.length <= limit) return matched;
    return matched.sublist(matched.length - limit);
  }

  @override
  Future<List<MessageModel>> listMessagesBefore(
    Iterable<String> routes, {
    required int beforeDateCreated,
    Iterable<String> excludeGuids = const [],
    int limit = 50,
  }) async {
    final routeSet = routes.toSet();
    final excluded = excludeGuids.toSet();
    final matched = cachedMessages
        .where(
          (m) =>
              routeSet.contains(m.chatGuid) &&
              (m.dateCreated ?? 0) <= beforeDateCreated &&
              !excluded.contains(m.guid),
        )
        .toList()
      ..sort((a, b) => (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0));
    if (matched.length <= limit) return matched;
    return matched.sublist(matched.length - limit);
  }

  @override
  Future<void> mergeServerPage(
    String chatGuid,
    Iterable<MessageModel> messages, {
    bool isNewestPage = false,
  }) async {
    for (final m in messages) {
      cachedMessages.removeWhere((e) => e.serverKey == m.serverKey);
      cachedMessages.add(m);
    }
  }
}

class _TestApp extends AppController {
  final ApiClient _api;
  final _MemoryCache _cache;
  SyncSettings? _syncSettings;

  _TestApp(this._api, this._cache, {SyncSettings? syncSettings})
    : _syncSettings = syncSettings,
      super(store: _MemoryStore());

  @override
  ApiClient? get api => _api;

  @override
  LocalCacheStore get cache => _cache;

  @override
  SyncSettings? get syncSettings => _syncSettings;
}

Map<String, dynamic> _msgJson(int i, {String chatGuid = 'chat-1'}) => {
  'guid': 'm-$i',
  'chatGuid': chatGuid,
  'text': 'Message $i',
  'isFromMe': i.isEven,
  'dateCreated': 1700000000000 + i * 1000,
};

void main() {
  group('ThreadScrollMemory', () {
    setUp(ThreadScrollMemory.resetForTest);

    test('saves, reads, clears, and persists anchors via cache metadata', () async {
      final cache = _MemoryCache();
      await ThreadScrollMemory.ensureHydrated(cache);
      expect(ThreadScrollMemory.read('thread-a'), isNull);

      ThreadScrollMemory.save(
        cache,
        'thread-a',
        const ThreadScrollAnchor(
          messageKey: 'm-42',
          offsetFromBottom: 18.5,
          updatedAt: 1000,
        ),
      );
      final live = ThreadScrollMemory.read('thread-a');
      expect(live?.messageKey, 'm-42');
      expect(live?.offsetFromBottom, 18.5);
      // Let fire-and-forget persistence complete.
      await Future<void>.delayed(Duration.zero);
      expect(cache.metadata['thread_scroll_positions.v1'], isNotNull);

      // Simulate cold start re-hydration.
      ThreadScrollMemory.resetForTest();
      await ThreadScrollMemory.ensureHydrated(cache);
      final restored = ThreadScrollMemory.read('thread-a');
      expect(restored?.messageKey, 'm-42');
      expect(restored?.offsetFromBottom, 18.5);

      // Clearing removes the entry and persists.
      ThreadScrollMemory.save(cache, 'thread-a', null);
      expect(ThreadScrollMemory.read('thread-a'), isNull);
      await Future<void>.delayed(Duration.zero);
      ThreadScrollMemory.resetForTest();
      await ThreadScrollMemory.ensureHydrated(cache);
      expect(ThreadScrollMemory.read('thread-a'), isNull);
    });

    test('evicts oldest entries beyond max capacity', () async {
      final cache = _MemoryCache();
      await ThreadScrollMemory.ensureHydrated(cache);
      for (var i = 0; i < 110; i++) {
        ThreadScrollMemory.save(
          cache,
          'thread-$i',
          ThreadScrollAnchor(
            messageKey: 'm-$i',
            offsetFromBottom: 0,
            updatedAt: 1000 + i,
          ),
        );
      }
      expect(ThreadScrollMemory.read('thread-0'), isNull);
      expect(ThreadScrollMemory.read('thread-9'), isNull);
      expect(ThreadScrollMemory.read('thread-10')?.messageKey, 'm-10');
      expect(ThreadScrollMemory.read('thread-109')?.messageKey, 'm-109');
    });
  });

  group('ThreadController two-stage pagination & reading position restore', () {
    test('auto loadOlder stops at autoHistoryLimit and manual loadOlder continues', () async {
      // Build 150 synthetic messages (m-1 oldest .. m-150 newest), server sync limit = 100.
      final all = [for (var i = 1; i <= 150; i++) _msgJson(i)];
      var historyRequests = 0;

      final client = MockClient((req) async {
        expect(req.url.path, '/api/messages/history');
        historyRequests++;
        final before = req.url.queryParameters['before'];
        final limit = int.parse(req.url.queryParameters['limit'] ?? '50');
        final endExclusive = before == null
            ? all.length
            : int.parse(before.replaceFirst('cursor-', ''));
        final start = (endExclusive - limit).clamp(0, all.length);
        final slice = all.sublist(start, endExclusive);
        return http.Response(
          jsonEncode({
            'data': slice,
            'hasMore': start > 0,
            'nextCursor': start > 0 ? 'cursor-$start' : null,
          }),
          200,
        );
      });

      final cache = _MemoryCache();
      final api = ApiClient(
        baseUrl: 'https://relay.example',
        token: 'test',
        httpClient: client,
      );
      final app = _TestApp(
        api,
        cache,
        syncSettings: SyncSettings(recentMessagesPerChat: 100),
      );
      final controller = ThreadController(app: app, chatGuid: 'chat-1');
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.autoHistoryLimit, 100);
      expect(controller.messages.length, 50);
      expect(controller.hasMore, isTrue);
      expect(controller.reachedAutoHistoryLimit, isFalse);
      expect(controller.showLoadMoreButton, isFalse);

      // First auto page brings count to 100 (reaches autoHistoryLimit).
      await controller.loadOlder(manual: false);
      expect(controller.messages.length, 100);
      expect(controller.hasMore, isTrue);
      expect(controller.reachedAutoHistoryLimit, isTrue);
      expect(controller.showLoadMoreButton, isTrue);

      final countBeforeExtraAuto = historyRequests;
      // Further auto-scroll loadOlder calls are no-ops once at the sync limit.
      await controller.loadOlder(manual: false);
      expect(historyRequests, countBeforeExtraAuto);
      expect(controller.messages.length, 100);

      // Explicit manual "Load more" tap loads the next 50 older messages.
      await controller.loadOlder(manual: true);
      expect(historyRequests, countBeforeExtraAuto + 1);
      expect(controller.messages.length, 150);
      expect(controller.hasMore, isFalse);
      expect(controller.showLoadMoreButton, isFalse);
    });

    test('restoreAroundMessage uses around endpoint for old anchors and jumpToLatest restores live tail', () async {
      final latest = [for (var i = 151; i <= 200; i++) _msgJson(i)];
      final aroundOld = [for (var i = 20; i <= 69; i++) _msgJson(i)];

      final client = MockClient((req) async {
        expect(req.url.path, '/api/messages/history');
        final around = req.url.queryParameters['around'];
        if (around == 'm-42') {
          return http.Response(
            jsonEncode({
              'data': aroundOld,
              'hasMore': true,
              'nextCursor': 'cursor-20',
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'data': latest,
            'hasMore': true,
            'nextCursor': 'cursor-151',
          }),
          200,
        );
      });

      final cache = _MemoryCache();
      final api = ApiClient(
        baseUrl: 'https://relay.example',
        token: 'test',
        httpClient: client,
      );
      final app = _TestApp(api, cache);
      final controller = ThreadController(app: app, chatGuid: 'chat-1');
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.autoHistoryLimit, 200);
      expect(controller.viewingHistoricalWindow, isFalse);

      final restored = await controller.restoreAroundMessage('m-42');
      expect(restored, isTrue);
      expect(controller.viewingHistoricalWindow, isTrue);
      expect(controller.messages.any((m) => m.guid == 'm-42'), isTrue);

      await controller.jumpToLatest();
      expect(controller.viewingHistoricalWindow, isFalse);
      expect(controller.messages.last.guid, 'm-200');
    });

    test('restoreAroundMessage reuses local cache without entering historical window', () async {
      final latest = [for (var i = 151; i <= 200; i++) _msgJson(i)];
      var aroundCalls = 0;

      final client = MockClient((req) async {
        if (req.url.queryParameters.containsKey('around')) {
          aroundCalls++;
        }
        return http.Response(
          jsonEncode({
            'data': latest,
            'hasMore': true,
            'nextCursor': 'cursor-151',
          }),
          200,
        );
      });

      final cache = _MemoryCache();
      // Pre-populate local cache with messages m-101..m-200.
      for (var i = 101; i <= 200; i++) {
        cache.cachedMessages.add(MessageModel.fromJson(_msgJson(i)));
      }
      final api = ApiClient(
        baseUrl: 'https://relay.example',
        token: 'test',
        httpClient: client,
      );
      final app = _TestApp(api, cache);
      final controller = ThreadController(app: app, chatGuid: 'chat-1');
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.messages.any((m) => m.guid == 'm-120'), isFalse);

      final restored = await controller.restoreAroundMessage('m-120');
      expect(restored, isTrue);
      expect(aroundCalls, 0);
      expect(controller.viewingHistoricalWindow, isFalse);
      expect(controller.messages.any((m) => m.guid == 'm-120'), isTrue);
      expect(controller.messages.last.guid, 'm-200');
    });
  });
}
