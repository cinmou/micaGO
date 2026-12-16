import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:micago_credential_storage/micago_credential_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/storage/secure_store.dart';

class _SlowSecurePlatform extends TestFlutterSecureStoragePlatform {
  _SlowSecurePlatform() : super({});
  bool failWrite = false;
  bool failRsa = false;
  bool corruptReads = false;
  PlatformException? platformError;
  int writes = 0;
  int reads = 0;
  final aesData = <String, String>{};
  bool _aes(Map<String, String> options) =>
      options['storageNamespace'] == 'micago_credentials_aes_v1';
  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    reads++;
    if (platformError != null) throw platformError!;
    if (corruptReads) return null;
    return (_aes(options) ? aesData : data)[key];
  }

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    (_aes(options) ? aesData : data).remove(key);
  }

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    writes++;
    if (platformError != null) throw platformError!;
    if (failWrite || (failRsa && !_aes(options))) {
      throw StateError('Keystore unavailable');
    }
    if (_aes(options)) {
      aesData[key] = value;
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    await super.write(key: key, value: value, options: options);
  }
}

class _HardwareStore extends HardwareCredentialStorage {
  String? value;
  bool fail = false;
  int probes = 0;
  int writes = 0;
  int reads = 0;
  @override
  Future<void> probe() async {
    probes++;
    if (fail) throw StateError('hardware unavailable');
  }

  @override
  Future<String?> read() async {
    reads++;
    if (fail) throw StateError('hardware unavailable');
    return value;
  }

  @override
  Future<void> write(String raw) async {
    writes++;
    if (fail) throw StateError('hardware unavailable');
    value = raw;
  }

  @override
  Future<void> delete() async {
    value = null;
  }
}

class _SoftwareStore extends SoftwareCredentialStorage {
  String? value;
  bool fail = false;
  int probes = 0;
  @override
  Future<void> probe() async {
    probes++;
    if (fail) throw StateError('unavailable');
  }

  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String raw) async {
    if (fail) throw StateError('unavailable');
    value = raw;
  }

  @override
  Future<void> delete() async {
    value = null;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _SlowSecurePlatform secure;
  late SharedPreferencesAsync prefs;
  late SecureStore store;
  late _SoftwareStore software;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final oldSecure = FlutterSecureStoragePlatform.instance;
    final oldPrefs = SharedPreferencesAsyncPlatform.instance;
    addTearDown(() {
      FlutterSecureStoragePlatform.instance = oldSecure;
      SharedPreferencesAsyncPlatform.instance = oldPrefs;
    });
    secure = _SlowSecurePlatform();
    FlutterSecureStoragePlatform.instance = secure;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    prefs = SharedPreferencesAsync();
    software = _SoftwareStore();
    store = SecureStore(fallback: prefs, software: software);
  });
  final profile = ConnectionProfile(
    baseUrl: 'https://relay.example',
    token: 'test-secret',
    deviceId: 'test-device',
  );

  test(
    'Linux activates Secret Service before probing and loading credentials',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      const channel = MethodChannel('micago/linux_desktop');
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      secure.data['micago.connection_profile.v1'] = jsonEncode(
        profile.toJson(),
      );
      await store.prepareCredentialStorage();
      expect(calls.single.method, 'ensureCredentialStorage');
      expect(secure.writes, 1);
      expect(secure.data.keys, ['micago.connection_profile.v1']);
      final restored = await store.loadProfile();
      expect(restored!.deviceId, profile.deviceId);
      expect(calls, hasLength(2));
      expect(
        await prefs.getBool('micago.credential_software_backend.v1'),
        isNot(true),
      );
    },
  );

  test(
    'Linux unavailable service fails preflight without touching credentials',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      const channel = MethodChannel('micago/linux_desktop');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'SecretServiceUnavailable');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      secure.data['micago.connection_profile.v1'] = jsonEncode(
        profile.toJson(),
      );
      await expectLater(
        store.prepareCredentialStorage(),
        throwsA(isA<LinuxKeyringUnavailable>()),
      );
      expect(secure.writes, 0);
      expect(
        secure.data['micago.connection_profile.v1'],
        jsonEncode(profile.toJson()),
      );
      expect(await prefs.getKeys(), isEmpty);
    },
  );

  test('Linux locked keyring gives a distinct retryable failure', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    const channel = MethodChannel('micago/linux_desktop');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    secure.platformError = PlatformException(code: 'KeyringLocked');
    await expectLater(
      store.prepareCredentialStorage(),
      throwsA(isA<LinuxKeyringLocked>()),
    );
    expect(await prefs.getKeys(), isEmpty);
    secure.platformError = null;
    await store.prepareCredentialStorage();
    await store.saveProfile(profile);
    expect((await store.loadProfile())!.deviceId, profile.deviceId);
  });
  test(
    'preflight failure requires consent and cancellation stores no credential',
    () async {
      secure.failWrite = true;
      await expectLater(
        store.prepareCredentialStorage(),
        throwsA(isA<CompatibilityStorageRequired>()),
      );
      await expectLater(
        store.prepareCredentialStorage(confirmCompatibility: () async => false),
        throwsA(isA<CompatibilityStorageRequired>()),
      );
      expect(await store.compatibilityStorageEnabled(), false);
      expect(software.value, isNull);
      expect(software.probes, 0);
    },
  );
  test(
    'explicit software opt-in survives restart and rejection prevents restoration',
    () async {
      secure.failWrite = true;
      var prompts = 0;
      await store.prepareCredentialStorage(
        confirmCompatibility: () async {
          prompts++;
          return true;
        },
      );
      await store.saveProfile(profile);
      expect(await store.compatibilityStorageEnabled(), true);
      expect(secure.data, isEmpty);
      expect(secure.aesData, isEmpty);
      expect(
        await prefs.getString(
          'micago.secure_fallback.micago.connection_profile.v1',
        ),
        isNull,
      );
      final restarted = SecureStore(fallback: prefs, software: software);
      await restarted.prepareCredentialStorage(
        confirmCompatibility: () async {
          prompts++;
          return true;
        },
      );
      expect(prompts, 1);
      expect((await restarted.loadProfile())!.token, profile.token);
      await restarted.writeValue('micago.credential_rejected.v1', '1');
      expect(await restarted.loadProfile(), isNull);
      await restarted.clearProfile();
      expect(software.value, isNull);
    },
  );
  test(
    'selected software mode never resurrects RSA or AES credentials',
    () async {
      await store.saveProfile(profile);
      secure.failWrite = true;
      await store.prepareCredentialStorage(
        confirmCompatibility: () async => true,
      );
      software.value = '{corrupt';
      expect(await store.loadProfile(), isNull);
      software.value = null;
      expect(await store.loadProfile(), isNull);
      await store.clearProfile();
      expect(secure.data, isEmpty);
      expect(secure.aesData, isEmpty);
    },
  );
  test(
    'software storage failure does not select compatibility or activate',
    () async {
      secure.failWrite = true;
      software.fail = true;
      await expectLater(
        store.prepareCredentialStorage(confirmCompatibility: () async => true),
        throwsStateError,
      );
      expect(await store.compatibilityStorageEnabled(), false);
    },
  );

  test(
    'slow Keystore initialization saves securely without the old 900ms failure',
    () async {
      await store.saveProfile(profile);
      expect((await store.loadProfile())!.deviceId, 'test-device');
      expect(await prefs.getKeys(), {'micago.credential_aes_backend.v1'});
    },
  );
  test(
    'persisted rejection marker prevents restoring the old profile',
    () async {
      await store.saveProfile(profile);
      await store.writeValue('micago.credential_rejected.v1', '1');
      expect(await store.loadProfile(), isNull);
    },
  );

  test(
    'RSA provider failure uses isolated AES and restores after restart',
    () async {
      secure.failRsa = true;
      await store.saveProfile(profile);
      expect(secure.data, isEmpty);
      expect(secure.aesData, isNotEmpty);
      expect(await prefs.getBool('micago.credential_aes_backend.v1'), true);
      final restarted = SecureStore(fallback: prefs);
      expect((await restarted.loadProfile())!.token, profile.token);
      await restarted.clearProfile();
      expect(await restarted.loadProfile(), isNull);
      expect(secure.aesData, isEmpty);
    },
  );

  test('selected AES store never resurrects an older RSA credential', () async {
    await store.saveProfile(profile);
    await prefs.setBool('micago.credential_aes_backend.v1', true);
    expect(await store.loadProfile(), isNull);
  });

  test('write must be verified by an exact read before activation', () async {
    secure.corruptReads = true;
    await expectLater(
      store.saveProfile(profile),
      throwsA(isA<CredentialStorageException>()),
    );
    expect(await prefs.getKeys(), isEmpty);
  });

  test('Keystore failure never persists a plaintext credential', () async {
    secure.failWrite = true;
    await expectLater(
      store.saveProfile(profile),
      throwsA(isA<CredentialStorageException>()),
    );
    expect(secure.data, isEmpty);
    expect(await prefs.getKeys(), isEmpty);
  });

  test(
    'software credential mode bypasses broken Keystore for push preferences and background loads',
    () async {
      // Simulate an already-paired device upgraded from an older version where
      // only the software backend flag was persisted (no fallback marker yet).
      await prefs.setBool('micago.credential_software_backend.v1', true);
      software.value = jsonEncode(profile.toJson());
      secure.platformError = PlatformException(
        code: 'KEYSTORE_BROKEN',
        message: 'AndroidKeyStore failed',
      );
      secure.reads = 0;
      secure.writes = 0;

      final backgroundStore = SecureStore(fallback: prefs, software: software);
      await backgroundStore.writeValue(
        'micago.push.transport.v1',
        'up:com.micago.message.mica_go',
      );
      await backgroundStore.writeValue(
        'micago.fcm_options.v1',
        '{"projectId":"demo"}',
      );
      await backgroundStore.writeValue(
        'micago.unifiedpush.token.v1',
        '{"endpoint":"https://fcm.googleapis.com/wp/abc"}',
      );

      expect(
        await backgroundStore.readValue('micago.push.transport.v1'),
        'up:com.micago.message.mica_go',
      );
      expect(
        await backgroundStore.readValue('micago.fcm_options.v1'),
        '{"projectId":"demo"}',
      );
      expect(
        await backgroundStore.readValue('micago.unifiedpush.token.v1'),
        '{"endpoint":"https://fcm.googleapis.com/wp/abc"}',
      );
      expect((await backgroundStore.loadProfile())?.deviceId, profile.deviceId);
      expect(secure.reads, 0);
      expect(secure.writes, 0);
    },
  );

  test(
    'Android prefers dedicated hardware KeyStore backend across restarts without touching flutter_secure_storage',
    () async {
      final hardware = _HardwareStore();
      final hwStore = SecureStore(
        fallback: prefs,
        hardware: hardware,
        software: software,
      );
      await hwStore.prepareCredentialStorage();
      await hwStore.saveProfile(profile);

      expect(hardware.probes, 1);
      expect(hardware.writes, 1);
      expect(secure.writes, 0);
      expect(await hwStore.compatibilityStorageEnabled(), isFalse);

      // Simulate 2nd and 3rd cold launches.
      for (var launch = 2; launch <= 3; launch++) {
        final restarted = SecureStore(
          fallback: prefs,
          hardware: hardware,
          software: software,
        );
        final restored = await restarted.loadProfile();
        expect(restored?.deviceId, profile.deviceId);
        expect(restored?.token, profile.token);
      }
      expect(secure.reads, 0);
      expect(secure.writes, 0);
    },
  );

  test(
    'legacy flutter_secure_storage profile migrates transparently to hardware backend on load',
    () async {
      final hardware = _HardwareStore();
      secure.data['micago.connection_profile.v1'] = jsonEncode(
        profile.toJson(),
      );
      final upgrading = SecureStore(
        fallback: prefs,
        hardware: hardware,
        software: software,
      );
      final restored = await upgrading.loadProfile();
      expect(restored?.deviceId, profile.deviceId);
      // Allow the unawaited migration microtask to finish.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(hardware.value, isNotNull);
      expect(secure.data['micago.connection_profile.v1'], isNull);

      final nextLaunch = SecureStore(
        fallback: prefs,
        hardware: hardware,
        software: software,
      );
      secure.reads = 0;
      expect((await nextLaunch.loadProfile())?.token, profile.token);
      expect(secure.reads, 0);
    },
  );

  test(
    'healthy hardware KeyStore rescues a device previously trapped in compatibility mode on re-pair',
    () async {
      final hardware = _HardwareStore();
      await prefs.setBool('micago.credential_software_backend.v1', true);
      software.value = jsonEncode(profile.toJson());
      final trappedStore = SecureStore(
        fallback: prefs,
        hardware: hardware,
        software: software,
      );
      expect(await trappedStore.compatibilityStorageEnabled(), isTrue);

      await trappedStore.prepareCredentialStorage();
      expect(await trappedStore.compatibilityStorageEnabled(), isFalse);
      await trappedStore.saveProfile(profile);
      expect(hardware.value, isNotNull);
      expect(software.value, isNull);
    },
  );

  test(
    'Android non-secret preferences stay in SharedPreferencesAsync without hitting flutter_secure_storage',
    () async {
      final hardware = _HardwareStore();
      final androidStore = SecureStore(
        fallback: prefs,
        hardware: hardware,
        software: software,
      );
      await androidStore.writeValue('micago.theme.mode', 'dark');
      expect(await androidStore.readValue('micago.theme.mode'), 'dark');
      expect(secure.reads, 0);
      expect(secure.writes, 0);
    },
  );
}
