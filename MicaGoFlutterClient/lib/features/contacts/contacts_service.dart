import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_contacts/flutter_contacts.dart' as fc;
import 'package:path_provider/path_provider.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/storage/secure_store.dart';
import 'contact_identity.dart';
import 'linux_contact_import.dart';

enum ContactsStatus { disabled, requesting, denied, ready }

/// Local contact matching + optional one-way Mac server contacts & lazy avatar sync.
/// Local contacts (Android system contacts or Linux imported vCards) always take
/// precedence over Mac synced contacts and are never uploaded back to the server.
class ContactsService extends ChangeNotifier {
  final SecureStore store;
  final Future<Directory> Function()? _supportDirProvider;

  ContactsService({
    required this.store,
    Future<Directory> Function()? supportDirProvider,
  }) : _supportDirProvider = supportDirProvider;

  ContactsStatus status = ContactsStatus.disabled;
  ContactIndex index = const ContactIndex.empty();
  String? error;

  List<ContactIdentity> _localContacts = [];
  List<ContactIdentity> _serverContacts = [];
  bool _serverSyncEnabled = true;
  bool _serverFeatureEnabled = true;
  int? _serverRevision;
  Future<void> _serverUpdate = Future<void>.value();

  Future<void> _linuxUpdate = Future<void>.value();
  final _linuxAvatarFiles = <String, String>{};
  final _localIdSet = <String>{};
  final _serverAvatarByEmail = <String, String>{};
  final _serverAvatarByPhone = <String, String>{};
  final _inflightAvatarFetches = <String, Future<Uint8List?>>{};
  final _serverAvatarMisses = <String>{};

  static final _avatarName = RegExp(r'^[a-f0-9]{64}\.png$');
  static final _sha256Hex = RegExp(r'^[a-f0-9]{64}$');
  static const _serverContactsPrefKey =
      'micago.server_contacts_sync_enabled.v1';

  /// Injected by app startup from the live [ApiClient].
  Future<ServerContactsSnapshot?> Function({int? since})? serverContactsFetcher;
  Future<Uint8List?> Function(String hash)? avatarFetcher;

  int get importedContactCount =>
      _localContacts.map((c) => c.id).toSet().length;

  int get syncedContactCount => _serverContacts.length;
  bool get serverSyncEnabled => _serverSyncEnabled;
  bool get serverFeatureEnabled => _serverFeatureEnabled;

  Future<Directory> _supportDir() =>
      _supportDirProvider?.call() ?? getApplicationSupportDirectory();

  Future<File> _linuxContactsFile() async =>
      File('${(await _supportDir()).path}/linux-contacts.json');

  Future<File> _serverContactsFile() async =>
      File('${(await _supportDir()).path}/server-contacts.json');

  Future<Directory> _serverAvatarDir() async =>
      Directory('${(await _supportDir()).path}/server-contact-avatars');

  // Reopening settings during a large import must not start competing writes.
  Future<T> _queueLinuxUpdate<T>(Future<T> Function() update) {
    final operation = _linuxUpdate.then((_) => update());
    _linuxUpdate = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }

  Future<T> _queueServerUpdate<T>(Future<T> Function() update) {
    final operation = _serverUpdate.then((_) => update());
    _serverUpdate = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }

  void _rebuildIndex() {
    final localActive = status == ContactsStatus.ready
        ? _localContacts
        : const <ContactIdentity>[];
    final serverActive = _serverSyncEnabled
        ? _serverContacts
        : const <ContactIdentity>[];

    _localIdSet
      ..clear()
      ..addAll(localActive.map((c) => c.id).where((id) => id.isNotEmpty));

    _serverAvatarByEmail.clear();
    _serverAvatarByPhone.clear();
    for (final c in serverActive) {
      final hash = c.avatarHash;
      if (hash == null || !_sha256Hex.hasMatch(hash)) continue;
      for (final e in c.emails) {
        final key = normalizeEmail(e);
        if (key.isNotEmpty) _serverAvatarByEmail.putIfAbsent(key, () => hash);
      }
      for (final p in c.phones) {
        final key = normalizePhone(p);
        if (key.isNotEmpty) _serverAvatarByPhone.putIfAbsent(key, () => hash);
      }
    }

    // Local contacts are inserted first so putIfAbsent in ContactIndex always
    // prioritizes local names/IDs over Mac synced contacts.
    index = ContactIndex.fromContacts([...localActive, ...serverActive]);
    _thumbCache.clear();
    _thumbMisses.clear();
    _serverAvatarMisses.clear();
  }

  String? _serverAvatarHashForHandle(String? handle) {
    if (!_serverSyncEnabled) return null;
    final h = handle?.trim() ?? '';
    if (h.isEmpty) return null;
    if (isEmailHandle(h)) {
      return _serverAvatarByEmail[normalizeEmail(h)];
    }
    final key = normalizePhone(h);
    if (key.isEmpty) return null;
    return _serverAvatarByPhone[key];
  }

  Future<int> importLinuxVCard(String text) async {
    if (!isLinuxDesktop) throw UnsupportedError('Linux only');
    return _queueLinuxUpdate(() async {
      final staging = await Directory.systemTemp.createTemp('micago-contacts-');
      try {
        final result = await _mergeTextInBackground(
          text,
          _localContacts,
          staging.path,
        );
        await _saveLinuxContacts(result);
        return result.imported;
      } finally {
        await staging.delete(recursive: true);
      }
    });
  }

  Future<({int imported, int skipped, int photoErrors})> importLinuxVCardFile(
    String path,
  ) async {
    if (!isLinuxDesktop) throw UnsupportedError('Linux only');
    return _queueLinuxUpdate(() async {
      final staging = await Directory.systemTemp.createTemp('micago-contacts-');
      try {
        final result = await _mergeFileInBackground(
          path,
          _localContacts,
          staging.path,
        );
        final photoErrors = await _saveLinuxContacts(result);
        return (
          imported: result.imported,
          skipped: result.skipped,
          photoErrors: photoErrors,
        );
      } finally {
        await staging.delete(recursive: true);
      }
    });
  }

  Future<int> _saveLinuxContacts(LinuxContactImportResult result) async {
    final file = await _linuxContactsFile();
    await file.parent.create(recursive: true);
    final avatarDirectory = Directory(
      '${file.parent.path}/linux-contact-avatars',
    );
    final importedAvatars = <String, String>{};
    var photoErrors = result.photoErrors;
    for (final photo in result.stagedPhotos.entries) {
      for (final path in photo.value.reversed) {
        Uint8List bytes;
        try {
          bytes = await _contactThumbnail(path);
        } catch (_) {
          photoErrors++;
          continue;
        }
        await avatarDirectory.create(recursive: true);
        final name = '${sha256.convert(bytes)}.png';
        final avatar = File('${avatarDirectory.path}/$name');
        if (!await avatar.exists()) {
          final temporary = File('${avatar.path}.tmp');
          await temporary.writeAsBytes(bytes, flush: true);
          await temporary.rename(avatar.path);
        }
        importedAvatars[photo.key] = name;
        break;
      }
    }
    final contacts = [
      for (final contact in result.contacts)
        ContactIdentity(
          id: contact.id,
          displayName: contact.displayName,
          phones: contact.phones,
          emails: contact.emails,
          avatarFile: importedAvatars[contact.id] ?? contact.avatarFile,
        ),
    ];
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode([
        for (final c in contacts)
          {
            'id': c.id,
            'name': c.displayName,
            'phones': c.phones,
            'emails': c.emails,
            if (c.avatarFile != null) 'avatar': c.avatarFile,
          },
      ]),
      flush: true,
    );
    await temporary.rename(file.path);
    await store.setContactsMatchingEnabled(true);
    _localContacts = contacts;
    _refreshLinuxAvatars();
    status = ContactsStatus.ready;
    error = null;
    _rebuildIndex();
    notifyListeners();
    // The index is committed before obsolete immutable images are removed.
    if (await avatarDirectory.exists()) {
      final retained = _linuxAvatarFiles.values.toSet();
      await for (final entry in avatarDirectory.list(followLinks: false)) {
        if (entry is File && !retained.contains(entry.uri.pathSegments.last)) {
          try {
            await entry.delete();
          } on FileSystemException {
            /* Retry on the next import. */
          }
        }
      }
    }
    return photoErrors;
  }

  void _refreshLinuxAvatars() {
    _linuxAvatarFiles.clear();
    for (final contact in _localContacts) {
      final name = contact.avatarFile;
      if (name != null && _avatarName.hasMatch(name)) {
        _linuxAvatarFiles[contact.id] = name;
      }
    }
  }

  bool get isLocalReady => status == ContactsStatus.ready;
  bool get isReady =>
      status == ContactsStatus.ready ||
      (_serverSyncEnabled && _serverContacts.isNotEmpty);
  bool get isSupported =>
      isLinuxDesktop ||
      !kIsWeb &&
          switch (defaultTargetPlatform) {
            TargetPlatform.android ||
            TargetPlatform.iOS ||
            TargetPlatform.macOS => true,
            _ => false,
          };

  /// On launch: load cached Mac server contacts (if enabled) and silently load
  /// local contacts if previously enabled. Never prompts for permissions here.
  Future<void> bootstrap() async {
    try {
      _serverSyncEnabled =
          (await store.readValue(_serverContactsPrefKey)) != '0';
    } catch (_) {
      _serverSyncEnabled = true;
    }
    await _loadCachedServerContacts();

    if (isLinuxDesktop) {
      try {
        final file = await _linuxContactsFile();
        if (await file.exists()) {
          final rows = jsonDecode(await file.readAsString()) as List;
          _localContacts = rows
              .map(
                (row) => ContactIdentity(
                  id: row['id'] as String,
                  displayName: row['name'] as String,
                  phones: (row['phones'] as List).cast<String>(),
                  emails: (row['emails'] as List).cast<String>(),
                  avatarFile: row['avatar'] as String?,
                ),
              )
              .toList();
        }
        _refreshLinuxAvatars();
        if (await store.contactsMatchingEnabled() &&
            _localContacts.isNotEmpty) {
          status = ContactsStatus.ready;
        } else {
          status = ContactsStatus.disabled;
        }
      } catch (_) {
        status = ContactsStatus.denied;
        error = MicaLocalizations.current.t('contacts.readFailed');
      }
      _rebuildIndex();
      notifyListeners();
      return;
    }
    if (!isSupported || !await store.contactsMatchingEnabled()) {
      status = ContactsStatus.disabled;
      _rebuildIndex();
      notifyListeners();
      return;
    }
    try {
      if (await fc.FlutterContacts.permissions.has(fc.PermissionType.read)) {
        await _load();
      } else {
        status = ContactsStatus.disabled;
        _rebuildIndex();
      }
    } catch (_) {
      status = ContactsStatus.disabled;
      _rebuildIndex();
    }
    notifyListeners();
  }

  Future<void> _loadCachedServerContacts() async {
    try {
      final file = await _serverContactsFile();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return;
      _serverRevision = (decoded['revision'] as num?)?.toInt();
      _serverFeatureEnabled = decoded['syncEnabled'] != false;
      final raw = decoded['contacts'];
      if (raw is List) {
        _serverContacts = [
          for (final item in raw)
            if (item is Map)
              ContactIdentity(
                id: (item['id'] as String?) ?? '',
                displayName: (item['name'] as String?) ?? '',
                phones: ((item['phones'] as List?) ?? const []).cast<String>(),
                emails: ((item['emails'] as List?) ?? const []).cast<String>(),
                avatarHash: item['avatarHash'] as String?,
              ),
        ];
      }
    } catch (_) {
      _serverContacts = [];
      _serverRevision = null;
    }
  }

  /// Fetches the Sync-Control-filtered Mac contacts snapshot from the server.
  /// Thumbnails are NOT pre-fetched here — they load lazily per visible row.
  Future<void> syncFromServer({bool force = false}) async {
    final fetcher = serverContactsFetcher;
    if (fetcher == null || !_serverSyncEnabled) return;
    await _queueServerUpdate(() async {
      if (!_serverSyncEnabled) return;
      final snap = await fetcher(since: force ? null : _serverRevision);
      if (snap == null) return;
      _serverFeatureEnabled = snap.syncEnabled;
      _serverRevision = snap.revision;
      if (snap.unchanged) {
        return;
      }
      if (!snap.syncEnabled) {
        await _clearServerContactsUnlocked(keepRevision: true);
        return;
      }
      final next = <ContactIdentity>[];
      for (final rec in snap.contacts) {
        final phones = <String>[];
        final emails = <String>[];
        for (final addr in rec.addresses) {
          if (isEmailHandle(addr)) {
            emails.add(addr);
          } else {
            phones.add(addr);
          }
        }
        if (phones.isEmpty && emails.isEmpty) continue;
        next.add(
          ContactIdentity(
            id: rec.id,
            displayName: rec.name,
            phones: phones,
            emails: emails,
            avatarHash: rec.avatarHash,
          ),
        );
      }
      _serverContacts = next;
      await _persistServerContacts(next);
      _rebuildIndex();
      notifyListeners();
      await _pruneServerAvatars(next);
    });
  }

  Future<void> _persistServerContacts(List<ContactIdentity> contacts) async {
    try {
      final file = await _serverContactsFile();
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode({
          'revision': _serverRevision ?? 0,
          'syncEnabled': _serverFeatureEnabled,
          'contacts': [
            for (final c in contacts)
              {
                'id': c.id,
                'name': c.displayName,
                'phones': c.phones,
                'emails': c.emails,
                if (c.avatarHash != null) 'avatarHash': c.avatarHash,
              },
          ],
        }),
        flush: true,
      );
      await tmp.rename(file.path);
    } catch (_) {
      // Non-fatal: in-memory contacts remain active.
    }
  }

  Future<void> _pruneServerAvatars(List<ContactIdentity> contacts) async {
    try {
      final dir = await _serverAvatarDir();
      if (!await dir.exists()) return;
      final retained = {
        for (final c in contacts)
          if (c.avatarHash != null && _sha256Hex.hasMatch(c.avatarHash!))
            '${c.avatarHash!}.img',
      };
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File && !retained.contains(entry.uri.pathSegments.last)) {
          try {
            await entry.delete();
          } on FileSystemException {}
        }
      }
    } catch (_) {}
  }

  Future<void> setServerSyncEnabled(bool enabled) async {
    _serverSyncEnabled = enabled;
    await store.writeValue(_serverContactsPrefKey, enabled ? '1' : '0');
    if (!enabled) {
      await clearServerContacts();
      return;
    }
    _rebuildIndex();
    notifyListeners();
    await syncFromServer(force: true);
  }

  /// Clears synced Mac contacts & cached server avatars without touching local
  /// Android system contacts or Linux imported vCards.
  Future<void> clearServerContacts() => _queueServerUpdate(
    () => _clearServerContactsUnlocked(keepRevision: false),
  );

  Future<void> _clearServerContactsUnlocked({required bool keepRevision}) async {
    _serverContacts = [];
    if (!keepRevision) {
      _serverRevision = null;
      _serverFeatureEnabled = true;
    }
    try {
      final file = await _serverContactsFile();
      for (final candidate in [file, File('${file.path}.tmp')]) {
        if (await candidate.exists()) await candidate.delete();
      }
      final dir = await _serverAvatarDir();
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
    _rebuildIndex();
    notifyListeners();
  }

  /// Prompts for read-only local contacts permission and loads on success.
  Future<void> enable() async {
    if (isLinuxDesktop) {
      await _queueLinuxUpdate(() async {
        if (_localContacts.isEmpty) return;
        await store.setContactsMatchingEnabled(true);
        status = ContactsStatus.ready;
        _rebuildIndex();
        notifyListeners();
      });
      return;
    }
    status = ContactsStatus.requesting;
    error = null;
    notifyListeners();

    fc.PermissionStatus result;
    try {
      result = await fc.FlutterContacts.permissions.request(
        fc.PermissionType.read,
      );
    } catch (_) {
      status = ContactsStatus.denied;
      error = MicaLocalizations.current.t('contacts.permissionFailed');
      notifyListeners();
      return;
    }

    final granted =
        result == fc.PermissionStatus.granted ||
        result == fc.PermissionStatus.limited;
    if (!granted) {
      status = ContactsStatus.denied;
      await store.setContactsMatchingEnabled(false);
      _rebuildIndex();
      notifyListeners();
      return;
    }

    await store.setContactsMatchingEnabled(true);
    await _load();
    notifyListeners();
  }

  /// Turns local contact matching off and clears local contact cache (does not
  /// delete Mac synced contacts).
  Future<void> disable() =>
      isLinuxDesktop ? _queueLinuxUpdate(_disable) : _disable();

  Future<void> _disable() async {
    if (isLinuxDesktop) {
      final file = await _linuxContactsFile();
      for (final candidate in [file, File('${file.path}.tmp')]) {
        if (await candidate.exists()) await candidate.delete();
      }
      final avatars = Directory('${file.parent.path}/linux-contact-avatars');
      if (await avatars.exists()) await avatars.delete(recursive: true);
      _localContacts = [];
      _linuxAvatarFiles.clear();
    } else {
      _localContacts = [];
    }
    await store.setContactsMatchingEnabled(false);
    status = ContactsStatus.disabled;
    _rebuildIndex();
    notifyListeners();
  }

  Future<void> openSettings() => fc.FlutterContacts.permissions.openSettings();

  /// Display name for a handle/identifier, or null when unmatched.
  String? displayNameFor(String? handle) => index.displayNameFor(handle);

  /// Stable contact id for a handle (normalized phone/email), or null when
  /// contacts are off or the handle has no confident match.
  String? contactIdFor(String? handle) =>
      isReady ? index.contactIdFor(handle) : null;

  // Cache thumbnails in memory. Local Linux images and Mac server images also
  // live on disk keyed by content SHA-256.
  final Map<String, Uint8List> _thumbCache = {};
  final Set<String> _thumbMisses = {};
  int _version = 0;

  int get version => _version;

  @override
  void notifyListeners() {
    _version++;
    super.notifyListeners();
  }

  /// Synchronous memory-cache hit for a handle's thumbnail, or null if not yet
  /// loaded into memory.
  Uint8List? cachedThumbnailForHandle(String? handle) {
    if (!isReady) return null;
    final id = index.contactIdFor(handle);
    if (id != null && id.isNotEmpty) {
      final hit = _thumbCache[id];
      if (hit != null && hit.isNotEmpty) return hit;
    }
    final serverHash = _serverAvatarHashForHandle(handle);
    if (serverHash != null) {
      final hit = _thumbCache['srv:$serverHash'];
      if (hit != null && hit.isNotEmpty) return hit;
    }
    return null;
  }

  /// Lazily loads a contact's low-res thumbnail for a handle, cached in memory
  /// and on disk. Tries local contact photo first, then falls back to Mac
  /// server-synced avatar (fetched lazily only when a visible row asks for it).
  Future<Uint8List?> thumbnailForHandle(String? handle) async {
    if (!isReady) return null;
    final id = index.contactIdFor(handle);
    if (id != null && id.isNotEmpty) {
      if (_thumbCache.containsKey(id)) return _thumbCache[id];
      if (!_thumbMisses.containsKeyOrMissing(id) && _localIdSet.contains(id)) {
        final localBytes = await _loadLocalThumbnail(id);
        if (localBytes != null && localBytes.isNotEmpty) {
          _rememberThumb(id, localBytes);
          return localBytes;
        }
        _thumbMisses.add(id);
      }
    }

    // Fall back to Mac synced avatar (lazy fetch by SHA-256 hash).
    final serverHash = _serverAvatarHashForHandle(handle);
    if (serverHash == null) return null;
    final cacheKey = 'srv:$serverHash';
    if (_thumbCache.containsKey(cacheKey)) return _thumbCache[cacheKey];
    if (_serverAvatarMisses.contains(serverHash)) return null;

    final bytes = await _loadServerAvatar(serverHash);
    if (bytes != null && bytes.isNotEmpty) {
      _rememberThumb(cacheKey, bytes);
      if (id != null && id.isNotEmpty) _rememberThumb(id, bytes);
      return bytes;
    }
    return null;
  }

  void _rememberThumb(String key, Uint8List bytes) {
    if (_thumbCache.length >= 160) {
      _thumbCache.remove(_thumbCache.keys.first);
    }
    _thumbCache[key] = bytes;
  }

  Future<Uint8List?> _loadLocalThumbnail(String id) async {
    if (isLinuxDesktop) {
      final name = _linuxAvatarFiles[id];
      if (name == null) return null;
      try {
        final contacts = await _linuxContactsFile();
        final bytes = await File(
          '${contacts.parent.path}/linux-contact-avatars/$name',
        ).readAsBytes();
        if (!isLocalReady || _linuxAvatarFiles[id] != name) return null;
        return bytes;
      } on FileSystemException {
        return null;
      }
    }
    try {
      final contact = await fc.FlutterContacts.get(
        id,
        properties: const {fc.ContactProperty.photoThumbnail},
      );
      return contact?.photo?.thumbnail;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _loadServerAvatar(String hash) {
    final existing = _inflightAvatarFetches[hash];
    if (existing != null) return existing;
    final future = _loadServerAvatarInner(hash);
    _inflightAvatarFetches[hash] = future;
    future.whenComplete(() => _inflightAvatarFetches.remove(hash));
    return future;
  }

  Future<Uint8List?> _loadServerAvatarInner(String hash) async {
    try {
      final dir = await _serverAvatarDir();
      final file = File('${dir.path}/$hash.img');
      if (await file.exists()) {
        final diskBytes = await file.readAsBytes();
        if (diskBytes.isNotEmpty) return diskBytes;
      }
      final fetcher = avatarFetcher;
      if (fetcher == null) return null;
      final fetched = await fetcher(hash);
      if (fetched == null || fetched.isEmpty) {
        _serverAvatarMisses.add(hash);
        return null;
      }
      try {
        await dir.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsBytes(fetched, flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
      return fetched;
    } catch (_) {
      return null;
    }
  }

  Future<void> _load() async {
    try {
      final raw = await fc.FlutterContacts.getAll(
        properties: const {
          fc.ContactProperty.name,
          fc.ContactProperty.phone,
          fc.ContactProperty.email,
        },
      );
      _localContacts = raw
          .map(
            (c) => ContactIdentity(
              id: c.id ?? '',
              displayName: c.displayName ?? '',
              phones: c.phones.map((p) => p.number).toList(growable: false),
              emails: c.emails.map((e) => e.address).toList(growable: false),
            ),
          )
          .where((c) => c.displayName.trim().isNotEmpty)
          .toList(growable: false);
      status = ContactsStatus.ready;
      error = null;
      _rebuildIndex();
    } catch (_) {
      status = ContactsStatus.denied;
      error = MicaLocalizations.current.t('contacts.readFailed');
      _rebuildIndex();
    }
  }
}

extension on Set<String> {
  bool containsKeyOrMissing(String key) => contains(key);
}

// Keep isolate closures outside the service so queued Futures are not captured.
Future<LinuxContactImportResult> _mergeTextInBackground(
  String text,
  List<ContactIdentity> existing,
  String photoDirectory,
) => Isolate.run(
  () => mergeLinuxVCard(text, existing, photoDirectory: photoDirectory),
);

Future<LinuxContactImportResult> _mergeFileInBackground(
  String path,
  List<ContactIdentity> existing,
  String photoDirectory,
) => Isolate.run(
  () => mergeLinuxVCardFile(path, existing, photoDirectory: photoDirectory),
);

Future<Uint8List> _contactThumbnail(String path) async {
  final buffer = await ui.ImmutableBuffer.fromFilePath(path);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final scale = math.min(
      1.0,
      256 / math.max(descriptor.width, descriptor.height),
    );
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (descriptor.width * scale).round()),
      targetHeight: math.max(1, (descriptor.height * scale).round()),
    );
    image = (await codec.getNextFrame()).image;
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw const FormatException('Cannot encode contact photo');
    }
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
