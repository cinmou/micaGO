import 'dart:async';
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

class _MemStore implements SecureStore {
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

class _MemCache extends LocalCacheStore {
  final List<MessageModel> rows = [];

  @override
  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async {
    final matched = rows.where((m) => m.chatGuid == chatGuid).toList()
      ..sort((a, b) => (b.dateCreated ?? 0).compareTo(a.dateCreated ?? 0));
    if (limit == null || matched.length <= limit) return matched;
    return matched.sublist(0, limit);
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
    final matched = rows
        .where(
          (m) =>
              routeSet.contains(m.chatGuid) &&
              (m.dateCreated ?? 0) <= beforeDateCreated &&
              !excluded.contains(m.guid),
        )
        .toList()
      ..sort((a, b) => (b.dateCreated ?? 0).compareTo(a.dateCreated ?? 0));
    if (matched.length <= limit) return matched;
    return matched.sublist(0, limit);
  }

  @override
  Future<void> mergeServerPage(
    String chatGuid,
    Iterable<MessageModel> messages, {
    bool isNewestPage = false,
  }) async {
    for (final m in messages) {
      rows.removeWhere((e) => e.serverKey == m.serverKey);
      rows.add(m);
    }
  }
}

class _TestApp extends AppController {
  final LocalCacheStore _cache;
  ApiClient? _api;
  final StreamController<MessageModel> _delta =
      StreamController<MessageModel>.broadcast();

  _TestApp(this._cache, {ApiClient? api})
    : _api = api,
      super(store: _MemStore());

  @override
  ApiClient? get api => _api;

  @override
  LocalCacheStore get cache => _cache;

  @override
  Stream<MessageModel> get deltaMessages => _delta.stream;

  void emitDelta(MessageModel msg) => _delta.add(msg);

  @override
  void dispose() {
    unawaited(_delta.close());
    super.dispose();
  }
}

Map<String, dynamic> _msgJson(
  String guid,
  String chatGuid,
  int ts, {
  int? rowId,
  String? text,
  bool isFromMe = false,
}) => {
  'guid': guid,
  'chatGuid': chatGuid,
  'sourceRowId': rowId ?? ts,
  'dateCreated': ts,
  'text': text ?? 'msg-$guid',
  'isFromMe': isFromMe,
};

MessageModel _msg(
  String guid,
  String chatGuid,
  int ts, {
  String? text,
  bool isFromMe = false,
}) => MessageModel.fromJson(
  _msgJson(guid, chatGuid, ts, text: text, isFromMe: isFromMe),
);

/// Simulates the server's `/api/chats/messages` merged history endpoint with
/// stable `(dateCreated, sourceRowId)` cursor pagination and `around` lookup.
ApiClient _buildMergedServerApi(List<Map<String, dynamic>> dataset) {
  final sorted = [...dataset]
    ..sort((a, b) {
      final byDate = (b['dateCreated'] as int).compareTo(a['dateCreated'] as int);
      if (byDate != 0) return byDate;
      return (b['sourceRowId'] as int).compareTo(a['sourceRowId'] as int);
    });

  return ApiClient(
    baseUrl: 'https://test.local',
    token: 'tok',
    httpClient: MockClient((request) async {
      final routes = request.url.queryParametersAll['chatGuid'] ?? const [];
      final limit = int.tryParse(request.url.queryParameters['limit'] ?? '') ?? 50;
      final before = request.url.queryParameters['before'];
      final around = request.url.queryParameters['around'];

      final scoped = sorted.where((m) => routes.contains(m['chatGuid'])).toList();

      if (around != null && around.isNotEmpty) {
        final idx = scoped.indexWhere((m) => m['guid'] == around);
        if (idx < 0) return http.Response('{"error":"not found"}', 404);
        final start = (idx - limit ~/ 2).clamp(0, scoped.length);
        final end = (start + limit).clamp(0, scoped.length);
        final slice = scoped.sublist(start, end);
        final hasMore = end < scoped.length;
        final cursor = hasMore
            ? '${slice.last['dateCreated']}:${slice.last['sourceRowId']}'
            : '';
        return http.Response(
          jsonEncode({'data': slice, 'nextCursor': cursor, 'hasMore': hasMore}),
          200,
        );
      }

      var filtered = scoped;
      if (before != null && before.isNotEmpty) {
        final parts = before.split(':');
        final bDate = int.parse(parts[0]);
        final bRow = int.parse(parts[1]);
        filtered = scoped.where((m) {
          final d = m['dateCreated'] as int;
          final r = m['sourceRowId'] as int;
          return d < bDate || (d == bDate && r < bRow);
        }).toList();
      }

      final hasMore = filtered.length > limit;
      final slice = hasMore ? filtered.sublist(0, limit) : filtered;
      final cursor = hasMore
          ? '${slice.last['dateCreated']}:${slice.last['sourceRowId']}'
          : '';
      return http.Response(
        jsonEncode({'data': slice, 'nextCursor': cursor, 'hasMore': hasMore}),
        200,
      );
    }),
  );
}

void main() {
  const routePhone = 'iMessage;-;+15550001111';
  const routeEmail = 'iMessage;-;alice@icloud.com';

  test(
    'multi-year gap between two accounts never stitches old dormant route above active route tail in cache',
    () async {
      final cache = _MemCache();
      // Route A (phone): 80 messages in 2026 (ts 2_000_000 .. 2_000_079)
      for (var i = 0; i < 80; i++) {
        cache.rows.add(_msg('a-$i', routePhone, 2000000 + i));
      }
      // Route B (email): 5 messages from 2023 (ts 1_000_000 .. 1_000_004)
      for (var i = 0; i < 5; i++) {
        cache.rows.add(_msg('b-$i', routeEmail, 1000000 + i));
      }

      final app = _TestApp(cache);
      addTearDown(app.dispose);
      // Offline load (api == null)
      final controller = ThreadController(
        app: app,
        chatGuid: routePhone,
        mergedGuids: {routeEmail},
      );
      addTearDown(controller.dispose);

      await controller.load();
      // Initial page must hold ONLY the newest 50 rows (a-30..a-79), NOT b-0..b-4 from 2023!
      expect(controller.messages.length, 50);
      expect(controller.messages.first.guid, 'a-30');
      expect(controller.messages.last.guid, 'a-79');
      expect(controller.hasMore, isTrue);

      // Page 2 offline: pulls a-0..a-29 + b-0..b-4 seamlessly in exact order!
      await controller.loadOlder();
      expect(controller.messages.length, 85);
      expect(controller.messages.first.guid, 'b-0');
      expect(controller.messages[4].guid, 'b-4');
      expect(controller.messages[5].guid, 'a-0');
      expect(controller.messages.last.guid, 'a-79');

      // Verify strictly monotonic chronological ordering with zero duplicates.
      final seen = <String>{};
      for (var i = 0; i < controller.messages.length; i++) {
        expect(seen.add(controller.messages[i].serverKey), isTrue);
        if (i > 0) {
          expect(
            controller.messages[i].dateCreated!,
            greaterThanOrEqualTo(controller.messages[i - 1].dateCreated!),
          );
        }
      }
    },
  );

  test(
    'frequent account switching and same-millisecond cross-route bursts paginate cleanly without loss or duplication',
    () async {
      final dataset = <Map<String, dynamic>>[];
      // 130 messages alternating phone & email across weeks, including
      // intentional same-millisecond collisions across routes at every 10th item.
      for (var i = 0; i < 130; i++) {
        final route = (i % 3 == 0) ? routeEmail : routePhone;
        final ts = (i % 10 == 5)
            ? 1700000000000 + (i - 1) * 3600 * 1000 // exact same ms as previous message on the other route
            : 1700000000000 + i * 3600 * 1000;
        dataset.add(_msgJson('m-$i', route, ts, rowId: 1000 + i));
      }

      final cache = _MemCache();
      final api = _buildMergedServerApi(dataset);
      final app = _TestApp(cache, api: api);
      addTearDown(() {
        api.close();
        app.dispose();
      });

      final controller = ThreadController(
        app: app,
        chatGuid: routePhone,
        mergedGuids: {routeEmail},
      );
      addTearDown(controller.dispose);

      await controller.load();
      expect(controller.messages.length, 50);
      expect(controller.hasMore, isTrue);

      await controller.loadOlder();
      expect(controller.messages.length, 100);
      expect(controller.hasMore, isTrue);

      await controller.loadOlder();
      expect(controller.messages.length, 130);
      expect(controller.hasMore, isFalse);

      // Every single one of the 130 messages must be present exactly once.
      final guids = controller.messages.map((m) => m.guid).toSet();
      expect(guids.length, 130);
      for (var i = 0; i < 130; i++) {
        expect(guids.contains('m-$i'), isTrue);
      }
      // Chronological monotonicity holds across every pair.
      for (var i = 1; i < controller.messages.length; i++) {
        expect(
          controller.messages[i].dateCreated!,
          greaterThanOrEqualTo(controller.messages[i - 1].dateCreated!),
        );
      }
    },
  );

  test(
    'dormant second account waking up after a year appends cleanly via delta and restores historical anchors without gaps',
    () async {
      final dataset = <Map<String, dynamic>>[];
      // 2023 messages on email route (ts 1_680_000_000_000 ..)
      for (var i = 0; i < 10; i++) {
        dataset.add(
          _msgJson('old-email-$i', routeEmail, 1680000000000 + i * 60000, rowId: 10 + i),
        );
      }
      // 2025-2026 messages on phone route (260 messages so old-email sits outside 250-row local window)
      for (var i = 0; i < 260; i++) {
        dataset.add(
          _msgJson('phone-$i', routePhone, 1760000000000 + i * 60000, rowId: 500 + i),
        );
      }

      final cache = _MemCache();
      for (final raw in dataset) {
        cache.rows.add(MessageModel.fromJson(raw));
      }
      final api = _buildMergedServerApi(dataset);
      final app = _TestApp(cache, api: api);
      addTearDown(() {
        api.close();
        app.dispose();
      });

      final controller = ThreadController(
        app: app,
        chatGuid: routePhone,
        mergedGuids: {routeEmail},
      );
      addTearDown(controller.dispose);
      controller.start();
      await controller.load();

      // Restoring an anchor from 2023 on the dormant email route must NOT stitch
      // 2023 directly onto the 2026 tail skipping middle 2025 phone messages;
      // it must enter a disjoint historical window centered around old-email-3.
      final restored = await controller.restoreAroundMessage('old-email-3');
      expect(restored, isTrue);
      expect(controller.viewingHistoricalWindow, isTrue);
      expect(controller.messages.any((m) => m.guid == 'old-email-3'), isTrue);
      expect(controller.messages.any((m) => m.guid == 'phone-259'), isFalse);

      // Jumping back to latest returns to the 2026 live tail cleanly.
      await controller.jumpToLatest();
      expect(controller.viewingHistoricalWindow, isFalse);
      expect(controller.messages.last.guid, 'phone-259');

      // Now the dormant email account wakes up in 2026 with a new message!
      final wakeUp = _msg(
        'wake-email-2026',
        routeEmail,
        1770000000000,
        text: 'Switched back to my iCloud email',
      );
      // Deliver through delta stream on AppController (simulating realtime catch-up)
      app.emitDelta(wakeUp);
      await Future<void>.delayed(Duration.zero);
      expect(controller.messages.last.guid, 'wake-email-2026');
      expect(controller.messages.last.chatGuid, routeEmail);
    },
  );
}
