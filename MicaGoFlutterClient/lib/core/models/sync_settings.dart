import 'package:flutter/foundation.dart';

/// Server-authoritative sync settings returned by `GET /api/sync/settings`.
///
/// Preserves unknown server keys in [toJson] because `PUT /api/sync/settings`
/// replaces the full settings object on the server.
@immutable
class SyncSettings {
  final Map<String, dynamic> _raw;

  const SyncSettings._(this._raw);

  factory SyncSettings({
    bool allowSmsSend = false,
    int? recentMessagesPerChat,
    Map<String, dynamic> extra = const {},
  }) {
    final map = Map<String, dynamic>.of(extra);
    map['allowSmsSend'] = allowSmsSend;
    if (recentMessagesPerChat != null) {
      map['recentMessagesPerChat'] = recentMessagesPerChat;
    }
    return SyncSettings._(Map<String, dynamic>.unmodifiable(map));
  }

  factory SyncSettings.fromJson(Map<String, dynamic> json) => SyncSettings._(
    Map<String, dynamic>.unmodifiable(Map<String, dynamic>.of(json)),
  );

  bool get allowSmsSend => _raw['allowSmsSend'] == true;

  int? get recentMessagesPerChat {
    final raw = _raw['recentMessagesPerChat'];
    return raw is num ? raw.toInt() : null;
  }

  SyncSettings copyWith({bool? allowSmsSend, int? recentMessagesPerChat}) {
    final next = Map<String, dynamic>.of(_raw);
    if (allowSmsSend != null) next['allowSmsSend'] = allowSmsSend;
    if (recentMessagesPerChat != null) {
      next['recentMessagesPerChat'] = recentMessagesPerChat;
    }
    return SyncSettings._(Map<String, dynamic>.unmodifiable(next));
  }

  Map<String, dynamic> toJson() => Map<String, dynamic>.of(_raw);
}
