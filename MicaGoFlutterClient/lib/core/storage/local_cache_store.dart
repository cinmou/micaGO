import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../features/chats/message_render.dart' show messagePreviewText;
import '../../features/chats/models/chat_summary.dart';
import '../../features/chats/models/message_model.dart';
import '../../features/chats/store/message_collection.dart'
    show matchingPendingTempId;

class LocalCacheStore {
  bool accessAllowed = true;
  Database? _db;
  String? _path;

  // Bump on any schema OR pipeline-semantics change. C12 (v2): the server now
  // ships a single canonical renderable timeline. Bump this when renderability
  // semantics change, because cached JSON may carry old attachment/noise rows
  // even after the server has learned to filter them.
  // v4: chats.pinned + a hidden_messages tombstone table (C42 pin/hide).
  // v5: chats.last_seen_at + chats.latest_from_me drive the watermark-derived
  // unread dot (C43) — unread is computed from the data, not a fragile counter.
  // v6: route-qualified cache keys preserve distinct account timelines.
  // v7: synchronized manual unread marks remain separate from read watermarks.
  // v8: chats.unread_count integer column avoids decoding every chat JSON blob
  // during upsertChats.
  static const int _schemaVersion = 8;

  // Cache JSON is produced by jsonEncode(MessageModel.toJson()). Use the
  // same predicate for the partial index and query, including on older Android
  // SQLite builds without JSON1.
  static const _detailCandidate = '''
    instr(json, '"attachments":[{') > 0 OR instr(lower(json), 'http://') > 0
    OR instr(lower(json), 'https://') > 0 OR instr(lower(json), 'www.') > 0
  ''';

  Future<void> open() async {
    if (_db != null) return;
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.linux ||
            defaultTargetPlatform == TargetPlatform.windows)) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }
    final dir = await getDatabasesPath();
    _path = p.join(dir, 'micago_client_cache.db');
    _db = await openDatabase(
      _path!,
      version: _schemaVersion,
      onCreate: (db, _) => _createSchema(db),
      onUpgrade: (db, oldVersion, _) async {
        if (oldVersion < 5) {
          await _rebuildSchema(db);
        } else {
          final existingColumns = {
            for (final row in await db.rawQuery('PRAGMA table_info(chats)'))
              if (row['name'] is String) row['name'] as String,
          };
          if (oldVersion < 7 && !existingColumns.contains('marked_unread')) {
            await db.execute(
              'ALTER TABLE chats ADD COLUMN marked_unread INTEGER NOT NULL DEFAULT 0',
            );
          }
          if (oldVersion < 8 && !existingColumns.contains('unread_count')) {
            await db.execute(
              'ALTER TABLE chats ADD COLUMN unread_count INTEGER NOT NULL DEFAULT 0',
            );
          }
          // Preserve cached history, pending sends and durable preference queues.
          if (oldVersion < 6) {
            await db.execute(
              "UPDATE messages SET key=chat_guid || char(31) || CASE WHEN guid IS NOT NULL AND guid!='' THEN 'guid:' || guid ELSE 'temp:' || temp_id END",
            );
          }
        }
      },
      onDowngrade: (db, _, _) => _rebuildSchema(db),
      onOpen: (db) async {
        await db.execute('''
          CREATE INDEX IF NOT EXISTS idx_messages_details
          ON messages(chat_guid, date_created)
          WHERE $_detailCandidate
        ''');
        await db.execute(
          'CREATE TABLE IF NOT EXISTS send_confirmations (chat_guid TEXT NOT NULL, temp_id TEXT NOT NULL, server_guid TEXT NOT NULL, PRIMARY KEY(chat_guid, temp_id), UNIQUE(chat_guid, server_guid))',
        );
        await db.execute(
          "CREATE INDEX IF NOT EXISTS idx_messages_pending ON messages(chat_guid,temp_id) WHERE guid IS NULL OR guid=''",
        );
      },
    );
  }

  String? get databasePath => _path;
  int get schemaVersion => _schemaVersion;

  Future<void> _createSchema(Database db) async {
    await db.execute('''
CREATE TABLE chats (
  guid TEXT PRIMARY KEY,
  json TEXT NOT NULL,
  latest_renderable_at INTEGER,
  hidden INTEGER NOT NULL DEFAULT 0,
  always_visible INTEGER NOT NULL DEFAULT 0,
  pinned INTEGER NOT NULL DEFAULT 0,
  marked_unread INTEGER NOT NULL DEFAULT 0,
  unread_count INTEGER NOT NULL DEFAULT 0,
  last_seen_at INTEGER NOT NULL DEFAULT 0,
  latest_from_me INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL
);
''');
    // Tombstones for client-side message hiding. Kept out of the messages table
    // so a server re-sync (delete + reinsert) never resurrects a hidden message.
    await db.execute('''
CREATE TABLE hidden_messages (
  guid TEXT PRIMARY KEY
);
''');
    await db.execute('''
CREATE TABLE messages (
  key TEXT PRIMARY KEY,
  guid TEXT,
  temp_id TEXT,
  chat_guid TEXT NOT NULL,
  json TEXT NOT NULL,
  local_state TEXT NOT NULL,
  date_created INTEGER,
  updated_at INTEGER NOT NULL
);
''');
    await db.execute(
      'CREATE INDEX messages_chat_date ON messages(chat_guid, date_created);',
    );
    await db.execute('CREATE INDEX messages_guid ON messages(guid);');
    await db.execute('CREATE INDEX messages_temp ON messages(temp_id);');
    await db.execute('''
CREATE TABLE metadata (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL,
  updated_at INTEGER NOT NULL
);
''');
  }

  // Destructive rebuild: discard any rows persisted under an older pipeline so
  // pre-C12 noise rows cannot survive, then recreate the current schema.
  Future<void> _rebuildSchema(Database db) async {
    await db.execute('DROP TABLE IF EXISTS messages;');
    await db.execute('DROP TABLE IF EXISTS chats;');
    await db.execute('DROP TABLE IF EXISTS metadata;');
    await db.execute('DROP TABLE IF EXISTS hidden_messages;');
    await _createSchema(db);
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Future<void> clearAll() async {
    final db = await _ready();
    await db.delete('messages');
    await db.delete('send_confirmations');
    await db.delete('chats');
    await db.delete(
      'metadata',
      where:
          "key NOT LIKE 'chat_preferences.%' AND key NOT LIKE 'message_preferences.%' AND key NOT LIKE 'read_state.%' AND key != 'chat_visibility.v1'",
    );
  }

  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async {
    if (!accessAllowed) return [];
    final db = await _ready();
    // Pinned chats sort to the top; within each group, newest activity first.
    final rows = await db.query(
      'chats',
      orderBy:
          'pinned DESC, COALESCE(latest_renderable_at, 0) DESC, updated_at DESC',
    );
    final hidden = await effectiveHiddenChatGuids();
    if (!accessAllowed) return [];
    return rows
        .map(_chatFromRow)
        .where((chat) => includeDebug || chat.hasRenderableMessages)
        .where((chat) => includeHidden || !hidden.contains(chat.guid))
        .toList(growable: false);
  }

  /// Fast unread probe used by the open thread's back-button badge — inspects
  /// only unread rows instead of decoding and merging every cached chat.
  Future<bool> hasOtherUnreadChats(Set<String> excludeGuids) async {
    if (!accessAllowed) return false;
    final db = await _ready();
    final hidden = await effectiveHiddenChatGuids();
    if (!accessAllowed) return false;
    final rows = await db.query(
      'chats',
      columns: const ['guid', 'json', 'always_visible'],
      where:
          'marked_unread = 1 OR (COALESCE(latest_renderable_at, 0) > last_seen_at AND latest_from_me = 0)',
    );
    if (!accessAllowed) return false;
    for (final row in rows) {
      final guid = row['guid'] as String?;
      if (guid == null || excludeGuids.contains(guid) || hidden.contains(guid)) {
        continue;
      }
      if ((row['always_visible'] as int? ?? 0) != 0) return true;
      try {
        final raw = jsonDecode(row['json'] as String) as Map<String, dynamic>;
        if (ChatSummary.fromJson(raw).hasRenderableMessages) return true;
      } catch (_) {}
    }
    return false;
  }

  Future<void> upsertChats(Iterable<ChatSummary> chats) async {
    final db = await _ready();
    final existingRows = await db.query(
      'chats',
      columns: const ['guid', 'unread_count'],
      where: 'unread_count > 0',
    );
    final existingUnread = <String, int>{
      for (final row in existingRows)
        if (row['guid'] is String && (row['unread_count'] as int? ?? 0) > 0)
          row['guid'] as String: row['unread_count'] as int,
    };
    final batch = db.batch();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final chat in chats) {
      final mergedUnread = chat.unreadCount ?? existingUnread[chat.guid];
      final next = mergedUnread == null
          ? chat
          : chat.copyWith(unreadCount: mergedUnread);
      // ON CONFLICT DO UPDATE (not REPLACE) so the local flag columns survive a
      // server refresh. last_seen_at is set ONLY on first insert (= the chat's
      // current latest) so existing history starts "seen" — it is intentionally
      // absent from the UPDATE clause so later messages become unread.
      batch.rawInsert(
        '''
INSERT INTO chats (guid, json, latest_renderable_at, latest_from_me, last_seen_at, unread_count, updated_at)
VALUES (?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(guid) DO UPDATE SET
  json = excluded.json,
  latest_renderable_at = excluded.latest_renderable_at,
  latest_from_me = excluded.latest_from_me,
  unread_count = excluded.unread_count,
  updated_at = excluded.updated_at
''',
        [
          next.guid,
          jsonEncode(next.toJson()),
          next.lastMessageAt,
          next.latestFromMe ? 1 : 0,
          next.lastMessageAt ?? 0,
          mergedUnread ?? 0,
          now,
        ],
      );
    }
    await batch.commit(noResult: true);
    final state = await readMetadata('read_state.v1');
    if (state != null) {
      final decoded = jsonDecode(state) as Map<String, dynamic>;
      final marks = <String, bool>{};
      for (final field in ['marks', 'pendingMarks']) {
        for (final entry in ((decoded[field] as Map?) ?? {}).entries) {
          marks[entry.key as String] =
              (entry.value as Map)['markedUnread'] == true;
        }
      }
      await applyUnreadMarks(marks);
    }
  }

  Future<void> removeChats(Iterable<String> guids) async {
    final ids = guids.where((g) => g.trim().isNotEmpty).toSet();
    if (ids.isEmpty) return;
    final db = await _ready();
    final batch = db.batch();
    for (final guid in ids) {
      batch.delete('messages', where: 'chat_guid = ?', whereArgs: [guid]);
      batch.delete('chats', where: 'guid = ?', whereArgs: [guid]);
    }
    await batch.commit(noResult: true);
  }

  Future<Set<String>> legacyHiddenChatGuids() async {
    final db = await _ready();
    final rows = await db.query('chats', columns: ['guid'], where: 'hidden=1');
    return rows.map((row) => row['guid'] as String).toSet();
  }

  Future<Set<String>> effectiveHiddenChatGuids() async {
    final raw = await readMetadata('chat_visibility.v1');
    return raw == null
        ? legacyHiddenChatGuids()
        : (jsonDecode(raw) as List).cast<String>().toSet();
  }

  Future<void> applyChatVisibility(Set<String> hidden) async {
    await writeMetadata('chat_visibility.v1', jsonEncode(hidden.toList()));
    final db = await _ready();
    final batch = db.batch();
    batch.update('chats', {'hidden': 0});
    for (final guid in hidden) {
      batch.update('chats', {'hidden': 1}, where: 'guid=?', whereArgs: [guid]);
    }
    await batch.commit(noResult: true);
  }

  // C42: pin/hide management. pinned/hidden live in columns so a server upsert
  // (which only rewrites the json blob) never resets them.

  Future<void> setChatPinned(String guid, bool pinned) async {
    final db = await _ready();
    await db.update(
      'chats',
      {'pinned': pinned ? 1 : 0},
      where: 'guid = ?',
      whereArgs: [guid],
    );
  }

  Future<int> hiddenChatCount() async {
    if (!accessAllowed) return 0;
    return (await effectiveHiddenChatGuids()).length;
  }

  Future<List<ChatSummary>> hiddenChats() async {
    if (!accessAllowed) return [];
    final hidden = await effectiveHiddenChatGuids();
    final db = await _ready();
    final rows = await db.query(
      'chats',
      orderBy: 'COALESCE(latest_renderable_at,0) DESC',
    );
    final known = {
      for (final row in rows) row['guid'] as String: _chatFromRow(row),
    };
    if (!accessAllowed) return [];
    return [for (final guid in hidden) known[guid] ?? ChatSummary(guid: guid)];
  }

  /// Hides a single message on the client only (a tombstone; the server copy is
  /// untouched). Idempotent.
  Future<void> setMessageHidden(String guid, bool hidden) async {
    if (guid.isEmpty) return;
    final db = await _ready();
    if (hidden) {
      await db.insert('hidden_messages', {
        'guid': guid,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    } else {
      await db.delete('hidden_messages', where: 'guid = ?', whereArgs: [guid]);
    }
  }

  Future<int> hiddenMessageCount() async {
    if (!accessAllowed) return 0;
    final db = await _ready();
    final r = await db.rawQuery('SELECT COUNT(*) AS n FROM hidden_messages');
    if (!accessAllowed) return 0;
    return (r.first['n'] as int?) ?? 0;
  }

  Future<List<HiddenMessageRecord>> hiddenMessages() async {
    if (!accessAllowed) return [];
    final db = await _ready();
    final rows = await db.rawQuery('''
SELECT
  hm.guid AS hidden_guid,
  m.json AS message_json,
  m.chat_guid AS chat_guid,
  c.json AS chat_json
FROM hidden_messages hm
LEFT JOIN messages m ON (m.chat_guid || char(31) || m.guid) = hm.guid OR (instr(hm.guid,char(31))=0 AND m.guid = hm.guid)
LEFT JOIN chats c ON c.guid = m.chat_guid
ORDER BY COALESCE(m.date_created, 0) DESC, hm.guid ASC
''');
    if (!accessAllowed) return [];
    return rows
        .map((row) {
          MessageModel? message;
          ChatSummary? chat;
          final messageJson = row['message_json'] as String?;
          if (messageJson != null && messageJson.isNotEmpty) {
            try {
              message = MessageModel.fromJson(
                (jsonDecode(messageJson) as Map).cast<String, dynamic>(),
              );
            } catch (_) {
              message = null;
            }
          }
          final chatJson = row['chat_json'] as String?;
          if (chatJson != null && chatJson.isNotEmpty) {
            try {
              chat = ChatSummary.fromJson(
                (jsonDecode(chatJson) as Map).cast<String, dynamic>(),
              );
            } catch (_) {
              chat = null;
            }
          }
          return HiddenMessageRecord(
            guid: row['hidden_guid'] as String,
            message: message,
            chat: chat,
          );
        })
        .toList(growable: false);
  }

  /// The set of client-hidden message guids, to filter server-fetched pages that
  /// bypass the cache read.
  Future<void> applyMessageVisibility(Set<String> keys) async {
    final db = await _ready();
    await db.transaction((tx) async {
      await tx.delete('hidden_messages');
      for (final key in keys) {
        await tx.insert('hidden_messages', {'guid': key});
      }
    });
  }

  Future<Set<String>> hiddenMessageGuids() async {
    final db = await _ready();
    final rows = await db.query('hidden_messages', columns: const ['guid']);
    return {for (final r in rows) r['guid'] as String};
  }

  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async {
    if (!accessAllowed) return [];
    final db = await _ready();
    // Exclude client-hidden messages (tombstoned in hidden_messages).
    final rows = await db.query(
      'messages',
      where:
          'chat_guid = ? AND (guid IS NULL OR guid NOT IN (SELECT guid FROM hidden_messages) AND (chat_guid || char(31) || guid) NOT IN (SELECT guid FROM hidden_messages))',
      whereArgs: [chatGuid],
      orderBy: 'date_created DESC, updated_at DESC',
      limit: limit,
    );
    if (!accessAllowed) return [];
    return rows.map(_messageFromRow).toList(growable: false);
  }

  /// Paginates older locally cached messages across [routes] when offline.
  /// Uses `<=` plus [excludeGuids] so bursts sharing the exact boundary
  /// `date_created` millisecond are never skipped.
  Future<List<MessageModel>> listMessagesBefore(
    Iterable<String> routes, {
    required int beforeDateCreated,
    Iterable<String> excludeGuids = const [],
    int limit = 50,
  }) async {
    final routeList = routes.where((r) => r.isNotEmpty).toSet().toList();
    if (!accessAllowed || routeList.isEmpty || limit <= 0) return [];
    final excluded = excludeGuids.where((g) => g.isNotEmpty).toSet().toList();
    final db = await _ready();
    final routePlaceholders = List.filled(routeList.length, '?').join(',');
    final whereParts = <String>[
      'chat_guid IN ($routePlaceholders)',
      excluded.isEmpty ? 'date_created < ?' : 'date_created <= ?',
      '(guid IS NULL OR guid NOT IN (SELECT guid FROM hidden_messages) AND (chat_guid || char(31) || guid) NOT IN (SELECT guid FROM hidden_messages))',
    ];
    final args = <Object?>[...routeList, beforeDateCreated];
    if (excluded.isNotEmpty) {
      final exPlaceholders = List.filled(excluded.length, '?').join(',');
      whereParts.add('(guid IS NULL OR guid NOT IN ($exPlaceholders))');
      args.addAll(excluded);
    }
    final rows = await db.query(
      'messages',
      where: whereParts.join(' AND '),
      whereArgs: args,
      orderBy: 'date_created DESC, updated_at DESC, rowid DESC',
      limit: limit,
    );
    if (!accessAllowed) return [];
    return rows.map(_messageFromRow).toList(growable: false);
  }

  // Merge the already ordered cache pages with the live thread. A live edit
  // or retraction supersedes the cached version even if it has no media left.
  Stream<MessageModel> threadDetails(
    List<String> routes,
    List<MessageModel> live, {
    bool includePlainText = false,
    int pageSize = 64,
  }) async* {
    if (!accessAllowed || routes.isEmpty) return;
    final db = await _ready();
    final current = {for (final m in live) m.dedupeKey: m};
    final sorted = current.values.toList()
      ..sort((a, b) => (b.dateCreated ?? 0).compareTo(a.dateCreated ?? 0));
    var next = 0;
    final placeholders = List.filled(routes.length, '?').join(',');
    var cursor = '';
    List<Object> args = [];
    while (accessAllowed) {
      final rows = await db.query(
        'messages',
        columns: ['rowid', 'date_created', 'json', 'chat_guid', 'local_state'],
        where:
            '''
          chat_guid IN ($placeholders)
          AND (guid IS NULL OR guid NOT IN (SELECT guid FROM hidden_messages)
            AND (chat_guid || char(31) || guid) NOT IN (SELECT guid FROM hidden_messages))
          ${includePlainText ? '' : 'AND ($_detailCandidate)'}
          $cursor
        ''',
        whereArgs: [...routes, ...args],
        orderBy: 'date_created DESC, rowid DESC',
        limit: pageSize,
      );
      if (!accessAllowed) return;
      for (final row in rows) {
        final message = _messageFromRow(row);
        if (current.containsKey(message.dedupeKey)) continue;
        while (next < sorted.length &&
            (sorted[next].dateCreated ?? 0) >= (message.dateCreated ?? 0)) {
          yield sorted[next++];
        }
        yield message;
      }
      if (rows.length < pageSize) break;
      final date = rows.last['date_created'] as int?;
      final rowId = rows.last['rowid'] as int;
      if (date == null) {
        cursor = 'AND date_created IS NULL AND rowid < ?';
        args = [rowId];
      } else {
        cursor =
            'AND (date_created < ? OR (date_created = ? AND rowid < ?) OR date_created IS NULL)';
        args = [date, date, rowId];
      }
    }
    while (accessAllowed && next < sorted.length) {
      yield sorted[next++];
    }
  }

  Future<List<MessageModel>> listAllMessages(String chatGuid) =>
      listMessages(chatGuid, limit: null);

  Future<bool> hasMessage(String chatGuid, String guid) async {
    if (!accessAllowed) return false;
    if (guid.isEmpty) return false;
    final db = await _ready();
    final rows = await db.query(
      'messages',
      columns: const ['key'],
      where: 'chat_guid = ? AND guid = ?',
      whereArgs: [chatGuid, guid],
      limit: 1,
    );
    if (!accessAllowed) return false;
    return rows.isNotEmpty;
  }

  /// Adds or updates a fetched page without dropping older cached history.
  /// Thread refreshes use this so media fetched through pagination remains
  /// available to the details aggregation after the next refresh.
  Future<void> mergeServerPage(
    String chatGuid,
    Iterable<MessageModel> messages,
  ) async {
    final db = await _ready();
    await db.transaction(
      (tx) => _mergeConfirmedMessages(tx, chatGuid, messages),
    );
  }

  Future<void> upsertMessage(String chatGuid, MessageModel message) async {
    await mergeServerPage(chatGuid, [message]);
  }

  static const int _sqlInChunkSize = 500;

  Future<void> _mergeConfirmedMessages(
    Transaction tx,
    String chatGuid,
    Iterable<MessageModel> messages,
  ) async {
    final incoming = [
      for (final message in messages)
        if (!message.isDebugOnly) message,
    ];
    if (incoming.isEmpty) return;

    final pending = (await tx.query(
      'messages',
      where:
          "chat_guid=? AND (guid IS NULL OR guid='') AND temp_id IS NOT NULL",
      whereArgs: [chatGuid],
    )).map(_messageFromRow).toList();

    final serverGuids = <String>{
      for (final m in incoming)
        if (m.guid.isNotEmpty) m.guid,
    }.toList(growable: false);
    final claimedByServerGuid = <String, String>{};
    for (var i = 0; i < serverGuids.length; i += _sqlInChunkSize) {
      final chunk = serverGuids.sublist(
        i,
        i + _sqlInChunkSize > serverGuids.length
            ? serverGuids.length
            : i + _sqlInChunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await tx.query(
        'send_confirmations',
        columns: const ['server_guid', 'temp_id'],
        where: 'chat_guid = ? AND server_guid IN ($placeholders)',
        whereArgs: [chatGuid, ...chunk],
      );
      for (final r in rows) {
        claimedByServerGuid[r['server_guid'] as String] =
            r['temp_id'] as String;
      }
    }

    final pendingTempIds = <String>{
      for (final m in incoming)
        if (m.guid.isEmpty && m.tempId != null && m.tempId!.isNotEmpty)
          m.tempId!,
    }.toList(growable: false);
    final confirmedTempIds = <String>{...claimedByServerGuid.values};
    for (var i = 0; i < pendingTempIds.length; i += _sqlInChunkSize) {
      final chunk = pendingTempIds.sublist(
        i,
        i + _sqlInChunkSize > pendingTempIds.length
            ? pendingTempIds.length
            : i + _sqlInChunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await tx.query(
        'send_confirmations',
        columns: const ['temp_id'],
        where: 'chat_guid = ? AND temp_id IN ($placeholders)',
        whereArgs: [chatGuid, ...chunk],
      );
      for (final r in rows) {
        confirmedTempIds.add(r['temp_id'] as String);
      }
    }

    final batch = tx.batch();
    for (final message in incoming) {
      var row = message;
      if (message.guid.isNotEmpty) {
        final tempId =
            claimedByServerGuid[message.guid] ??
            message.tempId ??
            matchingPendingTempId(
              pending,
              message,
              allowAttachmentFallback: false,
            );
        if (tempId != null) {
          claimedByServerGuid[message.guid] = tempId;
          confirmedTempIds.add(tempId);
          batch.insert('send_confirmations', {
            'chat_guid': chatGuid,
            'temp_id': tempId,
            'server_guid': message.guid,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          batch.delete(
            'messages',
            where: "chat_guid=? AND temp_id=? AND (guid IS NULL OR guid='')",
            whereArgs: [chatGuid, tempId],
          );
          pending.removeWhere((p) => p.tempId == tempId);
          row = message.copyWith(
            tempId: tempId,
            localState: LocalSendState.confirmed,
          );
        }
      } else if (message.tempId != null &&
          confirmedTempIds.contains(message.tempId)) {
        continue;
      }
      _batchUpsertMessages(batch, chatGuid, [row]);
    }
    await batch.commit(noResult: true);
  }

  /// Advances a chat's latest-message state from an incoming/outgoing message.
  ///
  /// [seen] (the message is mine OR its chat is open) also advances the read
  /// watermark so the chat does not light an unread dot; otherwise the watermark
  /// is left behind so the chat reads as unread (C43). [markUnread] only bumps
  /// the auxiliary numeric count — the dot itself is derived from the watermark.
  Future<bool> bumpChatWithMessage(
    MessageModel message, {
    bool markUnread = false,
    bool seen = false,
  }) async {
    final chatGuid = message.chatGuid;
    if (chatGuid == null || chatGuid.isEmpty) return false;
    final db = await _ready();
    final rows = await db.query(
      'chats',
      where: 'guid = ?',
      whereArgs: [chatGuid],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    final chat = _chatFromRow(rows.first);
    final at = message.dateCreated;
    if (at == null) return true;
    final current = chat.lastMessageAt ?? 0;
    if (at < current) return true;
    final unreadCount = seen
        ? 0
        : markUnread
        ? (chat.unreadCount ?? 0) + 1
        : chat.unreadCount;
    final bumped = chat.copyWith(
      lastMessageAt: at,
      lastMessagePreview: _previewForMessage(message),
      unreadCount: unreadCount,
      latestFromMe: message.isFromMe,
      hasRenderableMessages: true,
      unsupportedOnly: false,
      hiddenReason: '',
    );
    final values = <String, Object?>{
      'json': jsonEncode(bumped.toJson()),
      'latest_renderable_at': at,
      'latest_from_me': message.isFromMe ? 1 : 0,
      'unread_count': unreadCount ?? 0,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    // Only advance the watermark when the user has effectively seen it.
    if (seen) values['last_seen_at'] = at;
    await db.update('chats', values, where: 'guid = ?', whereArgs: [chatGuid]);
    return true;
  }

  /// Marks chats as read: the watermark catches up to the latest message, which
  /// clears the derived unread dot, and the auxiliary count is zeroed. Called on
  /// chat open, mark-as-read, and the drag-to-dismiss badge gesture (C43).
  ///
  /// [upTo] (C47) advances the watermark to at least that timestamp even if the
  /// chat row's `latest_renderable_at` has not yet been bumped for the message
  /// the caller just observed. This makes "the open thread marks itself read"
  /// independent of whether the chat-list ingestion (which writes
  /// `latest_renderable_at`) or this call wins the race for the same WS/delta
  /// event — otherwise the watermark could settle behind the new message and
  /// leave a stale dot lit while the user is looking at the conversation.
  Future<Map<String, int>> readPositions(Iterable<String> routes) async {
    final ids = routes.where((r) => r.isNotEmpty).toSet().toList(growable: false);
    if (ids.isEmpty) return {};
    final db = await _ready();
    final positions = <String, int>{};
    for (var i = 0; i < ids.length; i += _sqlInChunkSize) {
      final chunk = ids.sublist(
        i,
        i + _sqlInChunkSize > ids.length ? ids.length : i + _sqlInChunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        'chats',
        columns: const ['guid', 'last_seen_at'],
        where: 'guid IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final row in rows) {
        positions[row['guid'] as String] = (row['last_seen_at'] as int?) ?? 0;
      }
    }
    return positions;
  }

  Future<void> applyUnreadMarks(Map<String, bool> marks) async {
    if (marks.isEmpty) return;
    final db = await _ready();
    final batch = db.batch();
    for (final entry in marks.entries) {
      batch.update(
        'chats',
        {'marked_unread': entry.value ? 1 : 0},
        where: 'guid=?',
        whereArgs: [entry.key],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> applyReadPositions(Map<String, int> positions) async {
    if (positions.isEmpty) return;
    final db = await _ready();
    final batch = db.batch();
    for (final entry in positions.entries) {
      batch.rawUpdate(
        'UPDATE chats SET last_seen_at=MAX(COALESCE(last_seen_at,0),?) WHERE guid=? AND COALESCE(last_seen_at,0)<?',
        [entry.value, entry.key, entry.value],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> markChatsSeen(Iterable<String> guids, {int? upTo}) async {
    final ids = guids.where((g) => g.isNotEmpty).toSet().toList(growable: false);
    if (ids.isEmpty) return;
    final db = await _ready();
    final batch = db.batch();
    final now = DateTime.now().millisecondsSinceEpoch;
    for (var i = 0; i < ids.length; i += _sqlInChunkSize) {
      final chunk = ids.sublist(
        i,
        i + _sqlInChunkSize > ids.length ? ids.length : i + _sqlInChunkSize,
      );
      final placeholders = List.filled(chunk.length, '?').join(',');
      final rows = await db.query(
        'chats',
        where: 'guid IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final row in rows) {
        final guid = row['guid'] as String;
        final latestAt = (row['latest_renderable_at'] as int?) ?? 0;
        final lastSeenAt = (row['last_seen_at'] as int?) ?? 0;
        // Never regress the watermark; cover a not-yet-bumped arrival via [upTo].
        final seenAt = [
          latestAt,
          lastSeenAt,
          upTo ?? 0,
        ].reduce((a, b) => a > b ? a : b);
        final chat = _chatFromRow(row).copyWith(unreadCount: 0);
        batch.update(
          'chats',
          {
            'json': jsonEncode(chat.toJson()),
            'last_seen_at': seenAt,
            'marked_unread': 0,
            'unread_count': 0,
            'updated_at': now,
          },
          where: 'guid = ?',
          whereArgs: [guid],
        );
      }
    }
    await batch.commit(noResult: true);
  }

  Future<void> addPending(String chatGuid, MessageModel message) async {
    await upsertMessage(chatGuid, message);
  }

  Future<void> setPendingState(String tempId, LocalSendState state) async {
    final db = await _ready();
    final rows = await db.query(
      'messages',
      where: "temp_id = ? AND (guid IS NULL OR guid='')",
      whereArgs: [tempId],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final current = _messageFromRow(rows.first);
    if (current.localState == LocalSendState.sentUnconfirmed &&
        state != LocalSendState.confirmed) {
      return;
    }
    final msg = current.copyWith(localState: state);
    await db.update(
      'messages',
      {
        'json': jsonEncode(msg.toJson()),
        'local_state': state.name,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: "temp_id = ? AND (guid IS NULL OR guid='')",
      whereArgs: [tempId],
    );
  }

  Future<void> deletePending(String tempId) async {
    final db = await _ready();
    await db.delete(
      'messages',
      where: "temp_id = ? AND (guid IS NULL OR guid='')",
      whereArgs: [tempId],
    );
  }

  Future<void> confirmPending(
    String chatGuid,
    String tempId,
    MessageModel server,
  ) async {
    await mergeServerPage(chatGuid, [
      server.copyWith(tempId: tempId, localState: LocalSendState.confirmed),
    ]);
  }

  Future<void> applyUnsend(
    String chatGuid,
    String guid,
    int? dateRetracted,
  ) async {
    final db = await _ready();
    final rows = await db.query(
      'messages',
      where: 'chat_guid = ? AND guid = ?',
      whereArgs: [chatGuid, guid],
      limit: 1,
    );
    if (rows.isEmpty) return;
    final msg = _messageFromRow(rows.first).copyWith(
      text: '',
      attachments: const [],
      isRetracted: true,
      dateRetracted: dateRetracted,
      errorCode: 0,
      localState: LocalSendState.confirmed,
    );
    await upsertMessage(chatGuid, msg);
  }

  /// SQLite serializes notification preview updates across Flutter engines.
  Future<String> updateMetadata(
    String key,
    String Function(String?) update,
  ) async {
    final db = await _ready();
    return db.transaction((txn) async {
      final rows = await txn.query(
        'metadata',
        where: 'key = ?',
        whereArgs: [key],
        limit: 1,
      );
      final value = update(
        rows.isEmpty ? null : rows.first['value'] as String?,
      );
      await txn.insert('metadata', {
        'key': key,
        'value': value,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      return value;
    });
  }

  Future<void> writeMetadata(String key, String value) async {
    final db = await _ready();
    await db.insert('metadata', {
      'key': key,
      'value': value,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<String?> readMetadata(String key) async {
    final db = await _ready();
    final rows = await db.query(
      'metadata',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<Map<String, String>> readMetadataWithPrefix(String prefix) async {
    final db = await _ready();
    final rows = await db.query(
      'metadata',
      columns: const ['key', 'value'],
      where: 'key LIKE ?',
      whereArgs: ['$prefix%'],
    );
    return {
      for (final row in rows)
        if (row['key'] is String && row['value'] is String)
          row['key'] as String: row['value'] as String,
    };
  }

  Future<void> deleteMetadata(String key) async {
    final db = await _ready();
    await db.delete('metadata', where: 'key = ?', whereArgs: [key]);
  }

  Future<Map<String, Object?>> diagnostics() async {
    final db = await _ready();
    Future<int> count(String table) async =>
        Sqflite.firstIntValue(
          await db.rawQuery('SELECT COUNT(*) FROM $table'),
        ) ??
        0;
    return {
      'path': _path,
      'schemaVersion': _schemaVersion,
      'chatCount': await count('chats'),
      'messageCount': await count('messages'),
      'pendingSendCount':
          Sqflite.firstIntValue(
            await db.rawQuery(
              "SELECT COUNT(*) FROM messages WHERE local_state != 'confirmed'",
            ),
          ) ??
          0,
      'lastCatchUpTime': await readMetadata('last_catch_up_time'),
      'lastAppliedEventCursor': await readMetadata('last_applied_event_cursor'),
      'lastEventAt': await readMetadata('last_event_at'),
      'lastReconnectAt': await readMetadata('last_reconnect_at'),
      'lastCatchUpCursor': await readMetadata('last_catch_up_cursor'),
      'lastCatchUpResultCount': await readMetadata(
        'last_catch_up_result_count',
      ),
      'eventsPatchedDirectly':
          await readMetadata('events_patched_directly') ?? '0',
      'eventsForcedReload': await readMetadata('events_forced_reload') ?? '0',
      'chatListEventReloads':
          await readMetadata('chat_list_event_reloads') ?? '0',
      'droppedMissingChatGuid':
          await readMetadata('dropped_missing_chat_guid') ?? '0',
      'droppedMalformedEvents':
          await readMetadata('dropped_malformed_events') ?? '0',
      'realtimeLocalDbWrites':
          await readMetadata('realtime_local_db_writes') ?? '0',
      'reconnectCount': await readMetadata('reconnect_count') ?? '0',
      'lastReconnectReason': await readMetadata('last_reconnect_reason'),
    };
  }

  Future<Database> _ready() async {
    await open();
    return _db!;
  }

  void _batchUpsertMessages(
    Batch batch,
    String chatGuid,
    Iterable<MessageModel> messages,
  ) {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final message in messages) {
      // The local cache is the renderable timeline only. The server already
      // filters debug-only/noise rows from the thread API and the realtime feed,
      // so this is defense-in-depth: a noise row can never enter the normal
      // thread even if one slips through. The raw timeline lives behind the
      // server's Message Inspector API, not in this cache.
      if (message.isDebugOnly) continue;
      if (message.guid.isEmpty && (message.tempId?.isEmpty ?? true)) continue;
      final route = message.chatGuid ?? chatGuid;
      final identity = message.guid.isNotEmpty
          ? 'guid:${message.guid}'
          : 'temp:${message.tempId}';
      final key = '$route\u001f$identity';
      batch.insert('messages', {
        'key': key,
        'guid': message.guid,
        'temp_id': message.tempId,
        'chat_guid': message.chatGuid ?? chatGuid,
        'json': jsonEncode(message.toJson(chatGuidFallback: chatGuid)),
        'local_state': message.localState.name,
        'date_created': message.dateCreated,
        'updated_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  ChatSummary _chatFromRow(Map<String, Object?> row) {
    final raw = jsonDecode(row['json'] as String) as Map<String, dynamic>;
    final pinned = (row['pinned'] as int? ?? 0) != 0;
    final alwaysVisible = (row['always_visible'] as int? ?? 0) != 0;
    final latestAt = (row['latest_renderable_at'] as int?) ?? 0;
    final lastSeenAt = (row['last_seen_at'] as int?) ?? 0;
    final latestFromMe = (row['latest_from_me'] as int? ?? 0) != 0;
    // C43: the unread dot is derived here from the data — the chat's latest
    // renderable message is newer than this client last saw, and not from me.
    final markedUnread = (row['marked_unread'] as int? ?? 0) != 0;
    final hasUnread = markedUnread || (latestAt > lastSeenAt && !latestFromMe);
    // pinned/hasUnread/latestFromMe live in columns (survive server upserts);
    // fold them into the model.
    final merged = {
      ...raw,
      'isPinned': pinned,
      'hasUnread': hasUnread,
      if (markedUnread) 'unreadCount': 0,
      'latestRenderableFromMe': latestFromMe,
      if (alwaysVisible && raw['hasRenderableMessages'] != true)
        'hasRenderableMessages': true,
    };
    return ChatSummary.fromJson(merged);
  }

  MessageModel _messageFromRow(Map<String, Object?> row) {
    final raw = jsonDecode(row['json'] as String) as Map<String, dynamic>;
    return MessageModel.fromJson(raw).copyWith(
      chatGuid: row['chat_guid'] as String?,
      localState: LocalSendState.values.firstWhere(
        (s) => s.name == row['local_state'],
        orElse: () => LocalSendState.confirmed,
      ),
    );
  }

  String _previewForMessage(MessageModel message) {
    return messagePreviewText(message);
  }
}

class HiddenMessageRecord {
  final String guid;
  final MessageModel? message;
  final ChatSummary? chat;

  const HiddenMessageRecord({
    required this.guid,
    required this.message,
    required this.chat,
  });
}
