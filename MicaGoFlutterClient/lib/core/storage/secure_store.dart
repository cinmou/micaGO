import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:micago_credential_storage/micago_credential_storage.dart';

import '../models/connection_profile.dart';
import '../platform/linux_desktop.dart';

/// Persists the connection profile. The bearer token is stored with
/// [FlutterSecureStorage], or explicitly opted-in Android software encryption.
/// Profiles are never written to plain SharedPreferences or logged.
class CredentialStorageException implements Exception {
  const CredentialStorageException();
  String get messageKey => 'pair.secureStorageFailed';
  @override
  String toString() => 'Could not save the device credential securely.';
}

class CompatibilityStorageRequired extends CredentialStorageException {
  const CompatibilityStorageRequired();
  @override
  String get messageKey => 'pair.compatibilityRequired';
}

class LinuxKeyringUnavailable extends CredentialStorageException {
  const LinuxKeyringUnavailable();
  @override
  String get messageKey => 'pair.keyringUnavailable';
}

class LinuxKeyringLocked extends CredentialStorageException {
  const LinuxKeyringLocked();
  @override
  String get messageKey => 'pair.keyringLocked';
}

class SecureStore {
  static const _profileKey = 'micago.connection_profile.v1';
  static const _credentialBackendKey = 'micago.credential_aes_backend.v1';
  static const _hardwareBackendKey = 'micago.credential_hardware_backend.v1';
  static const _softwareBackendKey = 'micago.credential_software_backend.v1';
  bool _prepared = false;
  final HardwareCredentialStorage _hardware;
  final SoftwareCredentialStorage _software;
  static const _contactsKey = 'micago.contacts_matching_enabled.v1';
  static const _fallbackMarkerKey = 'micago.secure_store_fallback.v1';
  static const _fallbackPrefix = 'micago.secure_fallback.';
  // First Android Keystore initialization can take seconds on older devices.
  // A Future timeout cannot cancel the underlying platform write.
  static const _secureTimeout = Duration(seconds: 30);

  final FlutterSecureStorage _storage;
  final SharedPreferencesAsync _fallback;
  final FlutterSecureStorage _androidCompatibility;
  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  // On Android, prefer the dedicated non-biometric AndroidKeyStore AES-256-GCM
  // AtomicFile backend (_hardware) to avoid flutter_secure_storage's
  // migrateWithBackup/biometric pitfalls and cross-engine SharedPreferences
  // races. Keep _storage (with migrateWithBackup disabled) for one-time legacy
  // credential migration and desktop/iOS platforms.
  SecureStore({
    FlutterSecureStorage? storage,
    SharedPreferencesAsync? fallback,
    HardwareCredentialStorage? hardware,
    SoftwareCredentialStorage? software,
  }) : _storage =
           storage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(
               resetOnError: false,
               migrateWithBackup: false,
             ),
           ),
       _androidCompatibility = const FlutterSecureStorage(
         aOptions: AndroidOptions(
           storageNamespace: 'micago_credentials_aes_v1',
           keyCipherAlgorithm: KeyCipherAlgorithm.RSA_ECB_PKCS1Padding,
           storageCipherAlgorithm: StorageCipherAlgorithm.AES_CBC_PKCS7Padding,
           resetOnError: false,
           migrateOnAlgorithmChange: false,
         ),
       ),
       _fallback = fallback ?? SharedPreferencesAsync(),
       _hardware = hardware ?? HardwareCredentialStorage(),
       _software = software ?? SoftwareCredentialStorage();

  Future<bool> compatibilityStorageEnabled() async =>
      _isAndroid && (await _fallback.getBool(_softwareBackendKey) ?? false);

  /// Probe before redeeming an invitation. Existing credential slots are untouched.
  Future<void> prepareCredentialStorage({
    Future<bool> Function()? confirmCompatibility,
  }) async {
    if (isLinuxDesktop) {
      try {
        await LinuxDesktop.ensureCredentialStorage().timeout(_secureTimeout);
        await _probeCredentialStorage(_storage);
        return;
      } catch (error) {
        throw _linuxStorageFailure(error);
      }
    }
    if (!_isAndroid || _prepared) return;
    // Always probe the dedicated non-biometric AndroidKeyStore backend first.
    // This also rescues normal devices that were previously trapped in
    // software compatibility mode due to flutter_secure_storage failures.
    try {
      await _hardware.probe().timeout(_secureTimeout);
      await _fallback.setBool(_hardwareBackendKey, true);
      if (await _fallback.getBool(_softwareBackendKey) == true) {
        await _fallback.setBool(_softwareBackendKey, false);
      }
      _prepared = true;
      return;
    } on TimeoutException {
      throw const CredentialStorageException();
    } catch (_) {
      // Hardware KeyStore plugin unavailable (e.g. broken ROM or unit test).
    }
    if (await compatibilityStorageEnabled()) {
      await _software.probe().timeout(_secureTimeout);
      _prepared = true;
      return;
    }
    final useAes = await _fallback.getBool(_credentialBackendKey);
    final candidates = useAes == true
        ? [_androidCompatibility]
        : [_storage, _androidCompatibility];
    for (final candidate in candidates) {
      try {
        await _probeCredentialStorage(candidate);
        await _fallback.setBool(
          _credentialBackendKey,
          identical(candidate, _androidCompatibility),
        );
        _prepared = true;
        return;
      } on TimeoutException {
        throw const CredentialStorageException();
      } catch (_) {
        // Try the isolated fallback namespace before requesting compatibility mode.
      }
    }
    if (confirmCompatibility == null || !await confirmCompatibility()) {
      throw const CompatibilityStorageRequired();
    }
    await _software.probe().timeout(_secureTimeout);
    await _fallback.setBool(_softwareBackendKey, true);
    await _fallback.setBool(_fallbackMarkerKey, true);
    _prepared = true;
  }

  Future<void> _probeCredentialStorage(FlutterSecureStorage storage) async {
    final nonce = List.generate(16, (_) => Random.secure().nextInt(256));
    final key = 'micago.credential_probe.${base64UrlEncode(nonce)}';
    final value = base64UrlEncode(nonce);
    try {
      await storage.write(key: key, value: value).timeout(_secureTimeout);
      if (await storage.read(key: key).timeout(_secureTimeout) != value) {
        throw const CredentialStorageException();
      }
    } finally {
      unawaited(storage.delete(key: key).catchError((_) {}));
    }
  }

  CredentialStorageException _linuxStorageFailure(Object error) {
    if (error is PlatformException) {
      if (error.code == 'KeyringLocked') return const LinuxKeyringLocked();
      if (error.code == 'SecretServiceUnavailable') {
        return const LinuxKeyringUnavailable();
      }
    }
    return const CredentialStorageException();
  }

  /// Loads the saved profile, or null if none / unreadable.
  Future<ConnectionProfile?> loadProfile() async {
    try {
      if (isLinuxDesktop) {
        await LinuxDesktop.ensureCredentialStorage().timeout(_secureTimeout);
      }
      if (await readValue('micago.credential_rejected.v1') == '1') return null;
      if (await compatibilityStorageEnabled()) {
        final raw = await _software.read().timeout(_secureTimeout);
        if (raw == null) return null;
        return ConnectionProfile.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      }
      if (_isAndroid) {
        final hardwareActive =
            await _fallback.getBool(_hardwareBackendKey) ?? false;
        try {
          final hwRaw = await _hardware.read().timeout(_secureTimeout);
          if (hwRaw != null && hwRaw.isNotEmpty) {
            final decoded = jsonDecode(hwRaw);
            if (decoded is Map<String, dynamic>) {
              if (!hardwareActive) {
                await _fallback.setBool(_hardwareBackendKey, true);
              }
              await _cleanupLegacyProfile();
              return ConnectionProfile.fromJson(decoded);
            }
          }
          // An explicit hardware backend selection never falls through to an
          // older legacy store.
          if (hardwareActive) return null;
        } on TimeoutException {
          rethrow;
        } catch (_) {
          if (hardwareActive) return null;
        }
      }
      final mode = _isAndroid
          ? await _fallback.getBool(_credentialBackendKey)
          : false;
      String? raw;
      try {
        raw = await (mode == true ? _androidCompatibility : _storage)
            .read(key: _profileKey)
            .timeout(_secureTimeout);
      } on TimeoutException {
        rethrow;
      } catch (_) {
        if (!_isAndroid || mode != null) rethrow;
      }
      // Recover a verified AES write interrupted before its non-secret selector
      // was saved. An explicit selector never falls through to an older store.
      if (_isAndroid && mode == null && raw == null) {
        raw = await _androidCompatibility
            .read(key: _profileKey)
            .timeout(_secureTimeout);
        if (raw != null) await _fallback.setBool(_credentialBackendKey, true);
      }
      await _cleanupLegacyProfile();
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final profile = ConnectionProfile.fromJson(decoded);
        if (_isAndroid) {
          unawaited(_migrateLegacyProfileToHardware(raw));
        }
        return profile;
      }
      return null;
    } catch (_) {
      // Corrupt/unreadable storage should not crash the app.
      return null;
    }
  }

  Future<void> _migrateLegacyProfileToHardware(String raw) async {
    try {
      await _hardware.write(raw).timeout(_secureTimeout);
      final verified = await _hardware.read().timeout(_secureTimeout);
      if (verified != raw) return;
      await _fallback.setBool(_hardwareBackendKey, true);
      for (final legacy in [_storage, _androidCompatibility]) {
        try {
          await legacy.delete(key: _profileKey).timeout(_secureTimeout);
        } catch (_) {}
      }
    } catch (_) {
      // Best-effort migration: legacy profile remains readable if unavailable.
    }
  }

  Future<void> saveProfile(ConnectionProfile profile) async {
    final encoded = jsonEncode(profile.toJson());
    if (await compatibilityStorageEnabled()) {
      try {
        await _software.write(encoded).timeout(_secureTimeout);
        if (await _software.read().timeout(_secureTimeout) != encoded) {
          throw const CredentialStorageException();
        }
        await _cleanupLegacyProfile();
        return;
      } catch (_) {
        _prepared = false;
        throw const CredentialStorageException();
      }
    }
    if (_isAndroid) {
      final hardwareActive =
          await _fallback.getBool(_hardwareBackendKey) ?? false;
      try {
        await _hardware.write(encoded).timeout(_secureTimeout);
        final saved = await _hardware.read().timeout(_secureTimeout);
        if (saved != encoded) throw const CredentialStorageException();
        await _fallback.setBool(_hardwareBackendKey, true);
        if (await _fallback.getBool(_softwareBackendKey) == true) {
          await _fallback.setBool(_softwareBackendKey, false);
        }
        try {
          await _software.delete().timeout(_secureTimeout);
        } catch (_) {}
        for (final legacy in [_storage, _androidCompatibility]) {
          try {
            await legacy.delete(key: _profileKey).timeout(_secureTimeout);
          } catch (_) {}
        }
        await _cleanupLegacyProfile();
        return;
      } on TimeoutException {
        throw const CredentialStorageException();
      } catch (_) {
        if (hardwareActive) {
          _prepared = false;
          throw const CredentialStorageException();
        }
        // Hardware channel unavailable (e.g. broken ROM or unit test without
        // native channel); fall through to FlutterSecureStorage candidates.
      }
    }
    final useCompatibility =
        _isAndroid && (await _fallback.getBool(_credentialBackendKey) ?? false);
    final candidates = useCompatibility
        ? [_androidCompatibility]
        : [_storage, if (_isAndroid) _androidCompatibility];
    for (final candidate in candidates) {
      try {
        await candidate
            .write(key: _profileKey, value: encoded)
            .timeout(_secureTimeout);
        final saved = await candidate
            .read(key: _profileKey)
            .timeout(_secureTimeout);
        if (saved != encoded) throw const CredentialStorageException();
        if (_isAndroid) {
          await _fallback.setBool(
            _credentialBackendKey,
            identical(candidate, _androidCompatibility),
          );
        }
        await _cleanupLegacyProfile();
        return;
      } on TimeoutException {
        // A timed-out platform write is still running; do not race it with
        // another backend on the same plugin worker thread.
        throw const CredentialStorageException();
      } catch (error) {
        if (isLinuxDesktop) throw _linuxStorageFailure(error);
        // Try the plugin's independent AES Keystore implementation on Android.
      }
    }
    _prepared = false;
    throw const CredentialStorageException();
  }

  Future<void> clearProfile() async {
    final softwareActive = await compatibilityStorageEnabled();
    final hardwareActive =
        _isAndroid && (await _fallback.getBool(_hardwareBackendKey) ?? false);
    // Clear software and hardware credentials even if the legacy store throws.
    Object? activeError;
    if (_isAndroid) {
      try {
        await _hardware.delete().timeout(_secureTimeout);
      } catch (error) {
        if (hardwareActive && !softwareActive) activeError = error;
      }
      try {
        await _software.delete().timeout(_secureTimeout);
      } catch (error) {
        if (softwareActive) activeError = error;
      }
    }
    final useAes =
        _isAndroid && (await _fallback.getBool(_credentialBackendKey) ?? false);
    for (final candidate in [_storage, if (_isAndroid) _androidCompatibility]) {
      try {
        await candidate.delete(key: _profileKey).timeout(_secureTimeout);
      } catch (error) {
        if (!softwareActive &&
            !hardwareActive &&
            identical(candidate, useAes ? _androidCompatibility : _storage)) {
          activeError = error;
        }
      }
    }
    await _cleanupLegacyProfile();
    _prepared = false;
    if (activeError != null) throw activeError;
  }

  Future<void> _cleanupLegacyProfile() async {
    try {
      await _deleteFallback(_profileKey);
    } catch (_) {}
  }

  /// Whether the user has opted into local contacts matching (a simple flag —
  /// the contact book itself is never persisted).
  Future<bool> contactsMatchingEnabled() async {
    try {
      return (await _read(_contactsKey)) == '1';
    } catch (_) {
      return false;
    }
  }

  Future<void> setContactsMatchingEnabled(bool enabled) async {
    await _write(_contactsKey, enabled ? '1' : '0');
  }

  /// Generic small-value storage for non-secret preferences (theme, language).
  Future<String?> readValue(String key) async {
    try {
      return await _read(key);
    } catch (_) {
      return null;
    }
  }

  Future<void> writeValue(String key, String value) async {
    if (key == _profileKey) {
      throw ArgumentError('Use saveProfile for credentials.');
    }
    await _write(key, value);
  }

  Future<void> deleteValue(String key) async {
    await _delete(key);
  }

  Future<String?> _read(String key) async {
    if (_isAndroid) {
      final cached = await _readFallback(key);
      if (cached != null) return cached;
      if (await _fallbackEnabled()) return null;
      try {
        final legacy = await _storage.read(key: key).timeout(_secureTimeout);
        if (legacy != null) await _writeFallback(key, legacy);
        return legacy;
      } catch (error) {
        await _enableFallback(error);
        return null;
      }
    }
    if (await _fallbackEnabled()) {
      return _readFallback(key);
    }
    final String? secureValue;
    try {
      secureValue = await _storage.read(key: key).timeout(_secureTimeout);
    } catch (error) {
      await _enableFallback(error);
      return _readFallback(key);
    }
    // Outside the try: a fallback-store failure must not be mistaken for a
    // secure-storage failure (which would switch fallback mode on).
    return secureValue ?? _readFallback(key);
  }

  Future<void> _write(String key, String value) async {
    if (_isAndroid) {
      // Keep non-secret preferences in SharedPreferencesAsync on Android so
      // theme/language/notification reads never contend with AndroidKeyStore.
      await _writeFallback(key, value);
      return;
    }
    if (await _fallbackEnabled()) {
      await _writeFallback(key, value);
      return;
    }
    try {
      await _storage.write(key: key, value: value).timeout(_secureTimeout);
      // Only non-secret preferences use this fallback mirror. Device
      // credentials are handled exclusively by saveProfile above.
      await _writeFallback(key, value);
    } catch (error) {
      await _enableFallback(error);
      await _writeFallback(key, value);
    }
  }

  Future<void> _delete(String key) async {
    await _deleteFallback(key);
    if (await _fallbackEnabled()) return;
    try {
      await _storage.delete(key: key).timeout(_secureTimeout);
    } catch (error) {
      await _enableFallback(error);
    }
  }

  Future<bool> _hardwareStorageEnabled() async =>
      _isAndroid && (await _fallback.getBool(_hardwareBackendKey) ?? false);

  Future<bool> _fallbackEnabled() async =>
      ((await _fallback.getBool(_fallbackMarkerKey)) ?? false) ||
      await compatibilityStorageEnabled() ||
      await _hardwareStorageEnabled();

  Future<void> _enableFallback(Object error) async {
    if (kDebugMode) {
      debugPrint('[SecureStore] Using non-secret preference fallback.');
    }
    await _fallback.setBool(_fallbackMarkerKey, true);
  }

  Future<String?> _readFallback(String key) =>
      _fallback.getString(_fallbackPrefix + key);

  Future<void> _writeFallback(String key, String value) =>
      _fallback.setString(_fallbackPrefix + key, value);

  Future<void> _deleteFallback(String key) =>
      _fallback.remove(_fallbackPrefix + key);
}
