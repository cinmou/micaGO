import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/features/chats/chat_list_controller.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';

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
  final Map<String, ChatSummary> _chats = {};

  @override
  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async {
    final list = _chats.values.toList()
      ..sort((a, b) => (b.lastMessageAt ?? 0).compareTo(a.lastMessageAt ?? 0));
    return list;
  }

  @override
  Future<void> upsertChats(Iterable<ChatSummary> chats) async {
    for (final c in chats) {
      _chats[c.guid] = c;
    }
  }

  @override
  Future<void> applyPendingChatFlags() async {}

  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<void> writeMetadata(String key, String value) async {}
}

class _TestApp extends AppController {
  final ApiClient _api;
  final _MemoryCache _cache;
  _TestApp(this._api, this._cache) : super(store: _MemoryStore());

  @override
  ApiClient? get api => _api;

  @override
  LocalCacheStore get cache => _cache;
}

void main() {
  test('ApiClient.getAllChats paginates with offset and deduplicates', () async {
    final requests = <Uri>[];
    final client = MockClient((req) async {
      requests.add(req.url);
      final limit = int.parse(req.url.queryParameters['limit'] ?? '100');
      final offset = int.parse(req.url.queryParameters['offset'] ?? '0');
      // Simulate 5 chats across 2-item pages, with one overlapping GUID shifted
      // across the page boundary.
      final page = switch (offset) {
        0 => [
          {'guid': 'c-1', 'chatIdentifier': '+1001', 'latestRenderableAt': 500},
          {'guid': 'c-2', 'chatIdentifier': '+1002', 'latestRenderableAt': 400},
        ],
        2 => [
          {'guid': 'c-2', 'chatIdentifier': '+1002', 'latestRenderableAt': 400},
          {'guid': 'c-3', 'chatIdentifier': '+1003', 'latestRenderableAt': 300},
        ],
        4 => [
          {'guid': 'c-4', 'chatIdentifier': '+1004', 'latestRenderableAt': 200},
        ],
        _ => <Map<String, dynamic>>[],
      };
      expect(limit, 2);
      return http.Response(jsonEncode({'data': page}), 200);
    });
    final api = ApiClient(
      baseUrl: 'https://relay.example',
      token: 't',
      httpClient: client,
    );

    final chats = await api.getAllChats(pageSize: 2);
    expect(chats.map((c) => c.guid).toList(), ['c-1', 'c-2', 'c-3', 'c-4']);
    expect(requests.map((u) => u.queryParameters['offset']).toList(), [
      null,
      '2',
      '4',
    ]);
  });

  test(
    'ChatListController.load retains chats beyond the old 100-item default limit',
    () async {
      final serverChats = List.generate(
        135,
        (i) => {
          'guid': 'chat-${i + 1}',
          'chatIdentifier': '+1555000${i.toString().padLeft(4, '0')}',
          'effectiveService': 'imessage',
          'hasRenderableMessages': true,
          'latestRenderableAt': 100000 - i,
        },
      );
      final client = MockClient((req) async {
        final limit = int.parse(req.url.queryParameters['limit'] ?? '100');
        final offset = int.parse(req.url.queryParameters['offset'] ?? '0');
        final slice = serverChats.skip(offset).take(limit).toList();
        return http.Response(jsonEncode({'data': slice}), 200);
      });
      final api = ApiClient(
        baseUrl: 'https://relay.example',
        token: 't',
        httpClient: client,
      );
      final cache = _MemoryCache();
      // Pre-seed chat #120 in cache (the exact case that used to flash on
      // screen from cache and vanish when GET /api/chats defaulted to 100).
      await cache.upsertChats([
        const ChatSummary(
          guid: 'chat-120',
          chatIdentifier: '+15550000119',
          lastMessageAt: 99881,
        ),
      ]);
      final app = _TestApp(api, cache);
      final controller = ChatListController(app);
      addTearDown(controller.dispose);
      addTearDown(app.dispose);

      await controller.load();
      expect(controller.state, ChatListState.loaded);
      expect(controller.chats, hasLength(135));
      expect(controller.chats.any((c) => c.guid == 'chat-120'), isTrue);
      expect(controller.chats.any((c) => c.guid == 'chat-135'), isTrue);
    },
  );
}
