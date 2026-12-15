/// Pure, testable per-chat message store (C7).
///
/// This is the single source of truth for one thread's messages. REST pages and
/// WebSocket events are *patched* into the keyed maps — never a full reload —
/// mirroring BlueBubbles' in-memory `ChatMessages` struct. It has no Flutter or
/// async dependencies so every event/reconciliation case is unit-testable.
///
/// - Confirmed/server messages are keyed by route + `guid`.
/// - Optimistic outgoing messages are keyed by `tempId` until reconciled.
/// - Dedupe is by route + guid (server) and tempId (pending); a pending row is removed
///   when a matching server row arrives (see [shouldReconcileLocalWithServer]).
library;

import '../models/message_model.dart';

class MessageCollection {
  final Map<String, MessageModel> _server = {}; // by route + guid
  final Map<String, MessageModel> _pending = {}; // by tempId
  final Set<String> _discardedTempIds = {};

  /// A confirmed row keeps the optimistic row's presentation identity. This is
  /// deliberately separate from message identity: the server GUID is still
  /// used for actions and updates, while Flutter can update the existing row
  /// in place instead of destroying the loading bubble and inserting a new one.
  final Map<String, String> _presentationKeysByServerGuid = {};

  String presentationKeyFor(MessageModel message) {
    if (message.guid.isNotEmpty) {
      return _presentationKeysByServerGuid[message.serverKey] ??
          message.dedupeKey;
    }
    return message.dedupeKey;
  }

  /// Cached, sorted display list; rebuilt lazily after mutations.
  List<MessageModel>? _orderedCache;

  bool get isEmpty => _server.isEmpty && _pending.isEmpty;
  int get length => _server.length + _pending.length;

  /// Chronological (oldest → newest) display list: confirmed server messages
  /// followed by not-yet-reconciled optimistic sends, stably ordered by
  /// dateCreated then identity.
  List<MessageModel> get ordered {
    return _orderedCache ??= _buildOrdered();
  }

  List<MessageModel> _buildOrdered() {
    final all = <MessageModel>[..._server.values, ..._pending.values];
    all.sort((a, b) {
      final byDate = (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0);
      if (byDate != 0) return byDate;
      // Pending after server at the same instant; otherwise stable by key.
      final ap = a.tempId != null && a.guid.isEmpty ? 1 : 0;
      final bp = b.tempId != null && b.guid.isEmpty ? 1 : 0;
      if (ap != bp) return ap - bp;
      return a.dedupeKey.compareTo(b.dedupeKey);
    });
    return List.unmodifiable(all);
  }

  void _invalidate() => _orderedCache = null;

  MessageModel? serverByGuid(String guid, {String? chatGuid}) {
    if (chatGuid != null) return _server['$chatGuid\u001f$guid'];
    if (_server.containsKey(guid)) return _server[guid];
    final matches = _server.values.where((m) => m.guid == guid).toList();
    return matches.length == 1 ? matches.single : null;
  }

  MessageModel? pendingByTempId(String tempId) => _pending[tempId];

  void clear() {
    _server.clear();
    _pending.clear();
    _discardedTempIds.clear();
    _presentationKeysByServerGuid.clear();
    _invalidate();
  }

  Map<String, MessageModel> snapshot() => Map.of(_server);

  /// Replaces confirmed server rows (preserving pending sends, reconciliation
  /// bookkeeping, and any rows added or mutated since [baseline] while the
  /// fetch was in flight) when a refresh or jump detects a middle gap.
  void replaceServerRows(
    Iterable<MessageModel> page, {
    Map<String, MessageModel>? baseline,
  }) {
    final concurrent = <String, MessageModel>{};
    if (baseline != null) {
      for (final entry in _server.entries) {
        if (!identical(entry.value, baseline[entry.key])) {
          concurrent[entry.key] = entry.value;
        }
      }
    }
    _server
      ..clear()
      ..addAll(concurrent);
    mergeServerPage(page, baseline: baseline, allowNewAttachmentFallback: true);
  }

  void mergeServerPage(
    Iterable<MessageModel> page, {
    Map<String, MessageModel>? baseline,
    bool allowNewAttachmentFallback = false,
  }) {
    final newGuids = <String>{};
    for (final message in page) {
      if (message.guid.isNotEmpty) {
        if (!_server.containsKey(message.serverKey)) {
          newGuids.add(message.serverKey);
        }
        if (baseline != null &&
            !identical(
              _server[message.serverKey],
              baseline[message.serverKey],
            )) {
          continue;
        }
        _server[message.serverKey] = message;
        if (message.tempId != null) {
          _presentationKeysByServerGuid[message.serverKey] = message.tempId!;
          _pending.remove(message.tempId);
        }
      } else if (message.tempId != null) {
        if (!_discardedTempIds.contains(message.tempId) &&
            !_presentationKeysByServerGuid.containsValue(message.tempId)) {
          _pending.putIfAbsent(message.tempId!, () => message);
        }
      }
    }
    _reconcilePending(allowNewAttachmentFallback ? newGuids : const {});
    _invalidate();
  }

  /// Inserts/merges a single server message (message:new / send confirmation).
  /// Patches in place by guid and reconciles any matching optimistic row.
  void upsertServer(MessageModel m) {
    if (m.guid.isEmpty) return;
    final isNew = !_server.containsKey(m.serverKey);
    _server[m.serverKey] = m;
    _reconcileOne(m, isNewRow: isNew);
    _invalidate();
  }

  /// Marks an existing message retracted and clears its displayed content.
  /// Returns false when the guid is unknown (caller may schedule a reload).
  bool applyUnsend(String guid, int? dateRetracted, {String? chatGuid}) {
    final existing = guid.contains('\u001f')
        ? _server[guid]
        : serverByGuid(guid, chatGuid: chatGuid);
    if (existing == null) return false;
    _server[existing.serverKey] = existing.copyWith(
      text: '',
      attachments: const [],
      isRetracted: true,
      dateRetracted: dateRetracted,
      errorCode: 0,
      localState: LocalSendState.confirmed,
    );
    _invalidate();
    return true;
  }

  // --- Optimistic send lifecycle -------------------------------------------

  void addPending(MessageModel optimistic) {
    final t = optimistic.tempId;
    if (t == null) return;
    _pending[t] = optimistic;
    _invalidate();
  }

  void setPendingState(String tempId, LocalSendState state) {
    final p = _pending[tempId];
    if (p == null) return;
    if (p.localState == LocalSendState.sentUnconfirmed &&
        state != LocalSendState.confirmed) {
      return;
    }
    _pending[tempId] = p.copyWith(localState: state);
    _invalidate();
  }

  /// Replaces a pending row's model in place (e.g. the server renamed the file
  /// during a voice conversion and reconciliation must match the new name).
  void replacePending(String tempId, MessageModel updated) {
    if (_pending[tempId] == null) return;
    _pending[tempId] = updated;
    _invalidate();
  }

  /// Replaces an optimistic row with its confirmed server message.
  void confirmPending(String tempId, MessageModel server) {
    _removePendingAsConfirmed(tempId, server);
    if (server.guid.isNotEmpty) _server[server.serverKey] = server;
    _invalidate();
  }

  /// Removes a pending row entirely (e.g. before a retry re-adds it).
  MessageModel? removePending(String tempId) {
    final removed = _pending.remove(tempId);
    _invalidate();
    return removed;
  }

  /// Ignores older cache snapshots of a bubble the user removed.
  bool discardPending(String tempId) {
    if (removePending(tempId) == null) return false;
    _discardedTempIds.add(tempId);
    return true;
  }

  // --- Reconciliation -------------------------------------------------------

  void _reconcilePending(Set<String> newGuids) {
    if (_pending.isEmpty) return;
    final servers = _server.values.toList(growable: false)
      ..sort(_compareMessageTime);
    for (final server in servers) {
      if (_presentationKeysByServerGuid.containsKey(server.serverKey)) continue;
      final tempId = matchingPendingTempId(
        _pending.values,
        server,
        allowAttachmentFallback: newGuids.contains(server.serverKey),
      );
      if (tempId == null) continue;
      _removePendingAsConfirmed(tempId, server);
    }
  }

  void _reconcileOne(MessageModel server, {bool isNewRow = false}) {
    if (_presentationKeysByServerGuid.containsKey(server.serverKey)) return;
    if (_pending.isEmpty) return;
    final tempId = matchingPendingTempId(
      _pending.values,
      server,
      allowAttachmentFallback: isNewRow,
    );
    if (tempId == null) return;
    _removePendingAsConfirmed(tempId, server);
  }

  void _removePendingAsConfirmed(String tempId, MessageModel server) {
    if (server.guid.isEmpty) return;
    final pending = _pending.remove(tempId);
    if (pending == null) return;
    _presentationKeysByServerGuid[server.serverKey] = presentationKeyFor(
      pending,
    );
  }
}

int _compareMessageTime(MessageModel a, MessageModel b) =>
    (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0);

/// Matches one pending send. Conversion matching requires one unambiguous upload.
String? matchingPendingTempId(
  Iterable<MessageModel> pending,
  MessageModel server, {
  bool allowAttachmentFallback = true,
}) {
  final candidates = pending.where((m) => m.tempId != null).toList();
  if (candidates.isEmpty) return null;

  final exact = candidates
      .where((m) => shouldReconcileLocalWithServer(m, server))
      .toList(growable: false);
  if (exact.isNotEmpty) return _closestPending(exact, server).tempId;

  if (!allowAttachmentFallback ||
      !server.isFromMe ||
      _hasComparableText(server) ||
      server.attachments.isEmpty ||
      server.dateCreated == null) {
    return null;
  }
  final fallback = candidates
      .where((m) {
        final at = m.dateCreated;
        return m.isFromMe &&
            (m.chatGuid == null ||
                server.chatGuid == null ||
                m.chatGuid == server.chatGuid) &&
            m.hasAttachments &&
            !_hasComparableText(m) &&
            m.localState != LocalSendState.failed &&
            at != null &&
            (at - server.dateCreated!).abs() <=
                const Duration(minutes: 5).inMilliseconds;
      })
      .toList(growable: false);
  // C70: the fallback must be unambiguous. With several sends in flight
  // (multi-image batches land within the same second) "closest by time" is a
  // coin flip — a wrong guess swapped whole bubbles. Identity matching above
  // handles the normal case; conversions reconcile only when exactly one
  // pending could be the source.
  if (fallback.length != 1) return null;
  return fallback.single.tempId;
}

MessageModel _closestPending(
  List<MessageModel> candidates,
  MessageModel server,
) {
  final serverAt = server.dateCreated ?? 0;
  candidates.sort((a, b) {
    final byDistance = ((a.dateCreated ?? 0) - serverAt).abs().compareTo(
      ((b.dateCreated ?? 0) - serverAt).abs(),
    );
    if (byDistance != 0) return byDistance;
    return (a.dateCreated ?? 0).compareTo(b.dateCreated ?? 0);
  });
  return candidates.first;
}

/// True when an optimistic local send should be replaced by a server message —
/// matched by guid, tempId, (chat-scoped) identical text, or attachment file
/// identity (C63 — attachment sends get no `send:match`), each within a time
/// window. Prevents showing both a pending bubble and its confirmed server row.
bool shouldReconcileLocalWithServer(MessageModel local, MessageModel server) {
  if (local.chatGuid != null &&
      server.chatGuid != null &&
      local.chatGuid != server.chatGuid) {
    return false;
  }
  if (!local.isFromMe || !server.isFromMe || server.guid.isEmpty) return false;
  if (local.guid.isNotEmpty && local.guid == server.guid) return true;
  if (local.tempId != null && local.tempId == server.tempId) return true;
  final localAt = local.dateCreated;
  final serverAt = server.dateCreated;
  if (localAt == null || serverAt == null) return false;
  final apart = (localAt - serverAt).abs();
  // C63: pending attachment sends (no text) reconcile by file identity; the
  // window is wider than text because the upload + AppleScript send + sync can
  // take a while for large files.
  //
  // C67: "has text" here means *visible* text. chat.db stores attachment
  // messages with the object-replacement character (U+FFFC) in the text
  // column and the server passes it through — treating that as a caption made
  // every photo send fail to reconcile (two bubbles until the thread was
  // reopened, which drops the memory-only pending row).
  if (local.hasAttachments && !_hasComparableText(local)) {
    return apart <= const Duration(minutes: 5).inMilliseconds &&
        !_hasComparableText(server) &&
        attachmentSendMatches(local, server);
  }
  final localText = _normaliseComparableText(local.text);
  final serverText = _normaliseComparableText(server.text);
  if (localText.isEmpty || localText != serverText) return false;
  return apart <= const Duration(minutes: 2).inMilliseconds;
}

/// Visible-text semantics shared by every reconciliation check: strips the
/// attachment placeholder (U+FFFC), replacement char (U+FFFD), BOM (U+FEFF),
/// and emoji presentation variation selectors (U+FE0E/U+FE0F) before trimming,
/// so an attachment-only row is recognized as such and emoji presentation
/// differences between keyboards and macOS Messages still reconcile cleanly.
String _normaliseComparableText(String? text) => (text ?? '')
    .replaceAll('\uFFFC', ' ')
    .replaceAll('\uFFFD', ' ')
    .replaceAll('\uFEFF', '')
    .replaceAll('\uFE0E', '')
    .replaceAll('\uFE0F', '')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .toLowerCase();

bool _hasComparableText(MessageModel m) =>
    _normaliseComparableText(m.text).isNotEmpty;
