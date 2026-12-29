import 'dart:async';
import 'dart:convert';

import '../../core/storage/local_cache_store.dart';

/// Persisted reading position anchor for a single conversation.
///
/// Stores a message identity ([messageKey]) rather than a raw pixel offset so
/// restoration stays accurate across font-size changes, window resizes, and new
/// incoming messages.
class ThreadScrollAnchor {
  final String messageKey;
  final double offsetFromBottom;
  final int updatedAt;

  const ThreadScrollAnchor({
    required this.messageKey,
    this.offsetFromBottom = 0,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
    'messageKey': messageKey,
    'offsetFromBottom': offsetFromBottom,
    'updatedAt': updatedAt,
  };

  static ThreadScrollAnchor? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = raw['messageKey']?.toString().trim() ?? '';
    if (key.isEmpty) return null;
    final offsetRaw = raw['offsetFromBottom'];
    final offset = offsetRaw is num ? offsetRaw.toDouble() : 0.0;
    final updatedRaw = raw['updatedAt'];
    final updatedAt = updatedRaw is num ? updatedRaw.toInt() : 0;
    return ThreadScrollAnchor(
      messageKey: key,
      offsetFromBottom: offset.isFinite ? offset.clamp(-240.0, 240.0) : 0.0,
      updatedAt: updatedAt,
    );
  }
}

/// Lightweight local-only store for per-conversation reading positions.
///
/// Kept in memory for zero-frame-delay restoration when switching threads and
/// persisted to [LocalCacheStore] metadata (`thread_scroll_positions.v1`) so
/// reading positions survive app restarts.
class ThreadScrollMemory {
  static const String _metadataKey = 'thread_scroll_positions.v1';
  static const int _maxEntries = 100;

  static final Map<String, ThreadScrollAnchor> _anchors = {};
  static bool _hydrated = false;
  static Future<void>? _hydrating;

  static bool get isHydrated => _hydrated;

  /// Synchronous lookup for the saved reading anchor of [threadKey], or `null`
  /// when the user was last at the bottom of the conversation.
  static ThreadScrollAnchor? read(String threadKey) => _anchors[threadKey];

  /// Loads persisted anchors from SQLite metadata once per process.
  static Future<void> ensureHydrated(LocalCacheStore cache) {
    if (_hydrated) return Future<void>.value();
    return _hydrating ??= _hydrateInner(cache);
  }

  static Future<void> _hydrateInner(LocalCacheStore cache) async {
    try {
      final raw = await cache.readMetadata(_metadataKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final threadKey = entry.key.toString();
            if (threadKey.isEmpty || _anchors.containsKey(threadKey)) continue;
            final anchor = ThreadScrollAnchor.fromJson(entry.value);
            if (anchor != null) {
              _anchors[threadKey] = anchor;
            }
          }
        }
      }
    } catch (_) {
      // Corrupt or unavailable metadata must never block opening a thread.
    } finally {
      _hydrated = true;
      _hydrating = null;
    }
  }

  /// Updates [threadKey]'s saved reading anchor. Passing `null` clears it
  /// (indicating the user is at the bottom of the thread).
  static void save(
    LocalCacheStore cache,
    String threadKey,
    ThreadScrollAnchor? anchor,
  ) {
    if (threadKey.isEmpty) return;
    final prev = _anchors[threadKey];
    if (anchor == null) {
      if (prev == null) return;
      _anchors.remove(threadKey);
    } else {
      if (prev != null &&
          prev.messageKey == anchor.messageKey &&
          (prev.offsetFromBottom - anchor.offsetFromBottom).abs() < 4.0) {
        return;
      }
      _anchors[threadKey] = anchor;
      _trim();
    }
    unawaited(_persist(cache));
  }

  static void _trim() {
    if (_anchors.length <= _maxEntries) return;
    final sorted = _anchors.entries.toList()
      ..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    _anchors
      ..clear()
      ..addEntries(sorted.take(_maxEntries));
  }

  static Future<void> _persist(LocalCacheStore cache) async {
    try {
      final payload = {
        for (final entry in _anchors.entries) entry.key: entry.value.toJson(),
      };
      await cache.writeMetadata(_metadataKey, jsonEncode(payload));
    } catch (_) {
      // Best-effort persistence (for example in widget tests with stub stores).
    }
  }

  /// Clears in-memory state (used by sign-out, unpair flows, and tests).
  static void clear() {
    _anchors.clear();
    _hydrated = false;
    _hydrating = null;
  }

  static void resetForTest() => clear();
}
