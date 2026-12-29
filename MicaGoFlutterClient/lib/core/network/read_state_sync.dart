import 'dart:convert';
import 'dart:math';

import '../storage/local_cache_store.dart';
import 'api_client.dart';

class _ReadMark {
  const _ReadMark({required this.markedUnread, required this.unreadRevision});

  final bool markedUnread;
  final int unreadRevision;

  factory _ReadMark.fromMap(Map<Object?, Object?> map) => _ReadMark(
    markedUnread: map['markedUnread'] == true,
    unreadRevision: (map['unreadRevision'] as num?)?.toInt() ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'markedUnread': markedUnread,
    'unreadRevision': unreadRevision,
  };
}

class _PendingReadMark {
  const _PendingReadMark({
    required this.markedUnread,
    required this.baseUnreadRevision,
  });

  final bool markedUnread;
  final int baseUnreadRevision;

  factory _PendingReadMark.fromMap(Map<Object?, Object?> map) =>
      _PendingReadMark(
        markedUnread: map['markedUnread'] == true,
        baseUnreadRevision: (map['baseUnreadRevision'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
    'markedUnread': markedUnread,
    'baseUnreadRevision': baseUnreadRevision,
  };
}

/// Read positions form a monotonic MAX register per route; retries commute.
class ReadStateSync {
  ReadStateSync({
    required this.cache,
    required this.api,
    required this.onChanged,
  });
  final LocalCacheStore cache;
  final ApiClient? Function() api;
  final Future<void> Function(Map<String, int>) onChanged;
  Future<void> _serial = Future.value();
  bool _loaded = false;
  String? _serverId;
  String? _savedState;
  Map<String, int>? _publishedPositions;
  final Map<String, int> _rows = {};
  final Map<String, _ReadMark> _marks = {};
  final Map<String, _PendingReadMark> _pendingMarks = {};
  Map<String, bool> get unreadMarks => {
    for (final entry in _marks.entries) entry.key: entry.value.markedUnread,
    for (final entry in _pendingMarks.entries)
      entry.key: entry.value.markedUnread,
  };
  Map<String, bool>? _publishedMarks;
  final Map<String, int> _pending = {};
  Future<void> _run(Future<void> Function() action) {
    final result = _serial.then((_) async {
      await _load();
      await action();
    });
    _serial = result.then((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<void> _load() async {
    if (_loaded) return;
    final raw = await cache.readMetadata('read_state.v1');
    if (raw != null) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) _decode(decoded);
    }
    _loaded = true;
  }

  void _decode(Map<String, dynamic> state) {
    _serverId = state['serverId'] as String?;
    _rows.clear();
    _pending.clear();
    _marks.clear();
    _pendingMarks.clear();
    final rawMarks = state['marks'];
    if (rawMarks is Map) {
      for (final entry in rawMarks.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map) {
          _marks[key] = _ReadMark.fromMap(value);
        }
      }
    }
    final rawPendingMarks = state['pendingMarks'];
    if (rawPendingMarks is Map) {
      for (final entry in rawPendingMarks.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is Map) {
          _pendingMarks[key] = _PendingReadMark.fromMap(value);
        }
      }
    }
    final rawRows = state['rows'];
    if (rawRows is Map) {
      for (final entry in rawRows.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is num) {
          _rows[key] = value.toInt();
        }
      }
    }
    final rawPending = state['pending'];
    if (rawPending is Map) {
      for (final entry in rawPending.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is String && value is num) {
          _pending[key] = value.toInt();
        }
      }
    }
  }

  String _encode() => jsonEncode({
    'serverId': _serverId,
    'rows': _rows,
    'pending': _pending,
    'marks': {
      for (final entry in _marks.entries) entry.key: entry.value.toJson(),
    },
    'pendingMarks': {
      for (final entry in _pendingMarks.entries)
        entry.key: entry.value.toJson(),
    },
  });
  Future<void> _publish() async {
    final encoded = _encode();
    if (encoded != _savedState) {
      await cache.writeMetadata('read_state.v1', encoded);
      _savedState = encoded;
    }
    final effective = Map<String, int>.of(_rows);
    for (final entry in _pending.entries) {
      effective[entry.key] = max(effective[entry.key] ?? 0, entry.value);
    }
    await cache.applyReadPositions(effective);
    final marks = unreadMarks;
    await cache.applyUnreadMarks(marks);
    final marksChanged =
        _publishedMarks == null ||
        _publishedMarks!.length != marks.length ||
        marks.entries.any((e) => _publishedMarks![e.key] != e.value);
    _publishedMarks = Map.of(marks);
    final prior = _publishedPositions;
    if (marksChanged ||
        prior == null ||
        prior.length != effective.length ||
        effective.entries.any((entry) => prior[entry.key] != entry.value)) {
      _publishedPositions = Map.of(effective);
      await onChanged(effective);
    }
  }

  Future<void> sync() => _run(_sync);
  Future<void> markViewed(Map<String, int> positions) {
    final expected = api();
    return _run(() async {
      final server = _serverId;
      // Unscoped local history is never uploaded to a newly paired server.
      if (_serverId == null) await _sync();
      if (_serverId == null ||
          !identical(expected, api()) ||
          (server != null && server != _serverId)) {
        return;
      }
      for (final entry in positions.entries) {
        if (unreadMarks[entry.key] == true ||
            _pendingMarks.containsKey(entry.key)) {
          _pendingMarks[entry.key] = _PendingReadMark(
            markedUnread: false,
            baseUnreadRevision: _marks[entry.key]?.unreadRevision ?? 0,
          );
        }
        if (entry.value >
            max(_rows[entry.key] ?? 0, _pending[entry.key] ?? 0)) {
          _pending[entry.key] = entry.value;
        }
      }
      if (_pending.isEmpty && _pendingMarks.isEmpty) return;
      await _publish();
      await _sync();
    });
  }

  Future<void> markUnread(Iterable<String> routes) => _run(() async {
    final client = api();
    final scopedServer = _serverId;
    if (_serverId == null) await _sync();
    if (_serverId == null ||
        !identical(client, api()) ||
        (scopedServer != null && scopedServer != _serverId)) {
      return;
    }
    for (final route in routes.toSet()) {
      _pendingMarks[route] = _PendingReadMark(
        markedUnread: true,
        baseUnreadRevision: _marks[route]?.unreadRevision ?? 0,
      );
    }
    await _publish();
    await _sync();
  });

  void _apply(Map<String, dynamic> snapshot) {
    final rawData = snapshot['data'];
    if (rawData is! List) return;
    for (final row in rawData.whereType<Map<String, dynamic>>()) {
      final route = row['chatGuid'];
      if (route is! String || route.isEmpty) continue;
      if (row.containsKey('markedUnread')) {
        final nextRevision = (row['unreadRevision'] as num?)?.toInt() ?? 0;
        final currentRevision = _marks[route]?.unreadRevision ?? 0;
        if (nextRevision >= currentRevision) {
          _marks[route] = _ReadMark(
            markedUnread: row['markedUnread'] == true,
            unreadRevision: nextRevision,
          );
        }
      }
      final readThrough = (row['readThrough'] as num?)?.toInt();
      if (readThrough != null) {
        _rows[route] = max(_rows[route] ?? 0, readThrough);
      }
    }
  }

  Future<void> _sync() async {
    final client = api();
    if (client == null) return;
    try {
      final snapshot = await client.getReadState();
      if (!identical(client, api())) return;
      final server = snapshot['serverId'];
      if (server is! String || server.isEmpty) return;
      if (_serverId != null && _serverId != server) {
        await cache.applyUnreadMarks({
          for (final route in unreadMarks.keys) route: false,
        });
        await cache.writeMetadata('read_state.archived.$_serverId', _encode());
        _rows.clear();
        _pending.clear();
        _marks.clear();
        _pendingMarks.clear();
        final archived = await cache.readMetadata(
          'read_state.archived.$server',
        );
        if (archived != null) {
          final decoded = jsonDecode(archived);
          if (decoded is Map<String, dynamic>) _decode(decoded);
        }
      }
      _serverId = server;
      _apply(snapshot);
      await _publish();
      while ((_pending.isNotEmpty || _pendingMarks.isNotEmpty) &&
          identical(client, api())) {
        final routes = {
          ..._pending.keys,
          ..._pendingMarks.keys,
        }.take(200).toList();
        final batch = {
          for (final route in routes)
            route: _pending[route] ?? _rows[route] ?? 0,
        };
        final markBatch = {
          for (final route in routes)
            if (_pendingMarks.containsKey(route)) route: _pendingMarks[route]!,
        };
        final reply = await client.patchReadState({
          'serverId': server,
          'changes': [
            for (final entry in batch.entries)
              {
                'chatGuid': entry.key,
                'readThrough': entry.value,
                ...?markBatch[entry.key]?.toJson(),
              },
          ],
        });
        if (!identical(client, api()) || reply['serverId'] != server) return;
        _apply(reply);
        for (final entry in batch.entries) {
          if ((_rows[entry.key] ?? 0) >= entry.value) {
            _pending.remove(entry.key);
          }
        }
        for (final entry in markBatch.entries) {
          final current = _marks[entry.key];
          if (current != null &&
              (current.unreadRevision > entry.value.baseUnreadRevision ||
                  current.markedUnread == entry.value.markedUnread)) {
            _pendingMarks.remove(entry.key);
          } else {
            // An older backend cannot acknowledge manual marks. Retain them
            // without spinning or pretending that synchronization succeeded.
            await _publish();
            return;
          }
        }
        await _publish();
      }
    } on ApiException catch (_) {
      /* Retain the durable outbox for retry. */
    } on Exception catch (_) {
      /* Network/storage failures are best effort. */
    }
  }
}
