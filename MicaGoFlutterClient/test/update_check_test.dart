import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/network/update_check.dart';
import 'package:mica_go/core/storage/secure_store.dart';

class _MemorySecureStore implements SecureStore {
  final Map<String, String> values = {};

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

void main() {
  group('version comparison (C74)', () {
    test('detects a newer release, ignoring a leading v', () {
      expect(isNewerVersion('v0.65.0', '0.64.0'), isTrue);
      expect(isNewerVersion('0.65.0', '0.64.0'), isTrue);
      expect(isNewerVersion('v1.0.0', '0.99.9'), isTrue);
      expect(isNewerVersion('v0.64.1', '0.64.0'), isTrue);
    });

    test('same or older releases are not offered', () {
      expect(isNewerVersion('v0.64.0', '0.64.0'), isFalse);
      expect(isNewerVersion('v0.63.9', '0.64.0'), isFalse);
      // Missing trailing parts count as zero.
      expect(isNewerVersion('v0.64', '0.64.0'), isFalse);
    });

    test('pre-release suffixes compare on the numeric part and stability', () {
      expect(isNewerVersion('v0.65.0-beta.1', '0.64.0'), isTrue);
      expect(isNewerVersion('v0.64.0-beta.1', '0.64.0'), isFalse);
      expect(isNewerVersion('v0.64.0', '0.64.0-beta.1'), isTrue);
      expect(isNewerVersion('v0.64.0-beta.2', '0.64.0-beta.1'), isTrue);
      expect(isNewerVersion('v0.64.0-beta.1', '0.64.0-beta.2'), isFalse);
    });
  });

  group('release payload parsing (C74)', () {
    test('a newer tag reports updateAvailable with its page url', () {
      final result = resultFromReleaseJson(
        '{"tag_name":"v0.65.0","html_url":"https://example.com/r/0.65.0"}',
        '0.64.0',
      );
      expect(result.status, UpdateCheckStatus.updateAvailable);
      expect(result.latestVersion, '0.65.0');
      expect(result.releaseUrl, 'https://example.com/r/0.65.0');
    });

    test('the current tag reports upToDate', () {
      final result = resultFromReleaseJson('{"tag_name":"v0.64.0"}', '0.64.0');
      expect(result.status, UpdateCheckStatus.upToDate);
      expect(result.releaseUrl, kUpdateReleasesPage);
    });

    test('drafts and junk resolve to unknown, never to an update', () {
      expect(
        resultFromReleaseJson(
          '{"tag_name":"v9.9.9","draft":true}',
          '0.64.0',
        ).status,
        UpdateCheckStatus.unknown,
      );
      expect(
        resultFromReleaseJson('not json', '0.64.0').status,
        UpdateCheckStatus.unknown,
      );
      expect(
        resultFromReleaseJson('{"message":"rate limited"}', '0.64.0').status,
        UpdateCheckStatus.unknown,
      );
      expect(
        resultFromReleaseJson(
          '{"tag_name":"v9.9.9","prerelease":true}',
          '0.64.0',
        ).status,
        UpdateCheckStatus.unknown,
      );
    });

    test('matches platform assets, release notes, and SHA256SUMS', () {
      final payload = jsonEncode({
        'tag_name': 'v0.98.0',
        'html_url': 'https://github.com/cinmou/MicaGo/releases/tag/v0.98.0',
        'body': '### Highlights\n- Unified auto-updater\n',
        'assets': [
          {
            'name': 'micaGO-0.98.0-Android.apk',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Android.apk',
            'size': 25165824,
          },
          {
            'name': 'micaGO-0.98.0-Linux.tar.gz',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Linux.tar.gz',
            'size': 31457280,
          },
          {
            'name': 'SHA256SUMS',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/SHA256SUMS',
            'size': 256,
          },
        ],
      });

      final android = resultFromReleaseJson(
        payload,
        '0.97.1',
        platform: UpdatePlatform.android,
      );
      expect(android.status, UpdateCheckStatus.updateAvailable);
      expect(android.assetName, 'micaGO-0.98.0-Android.apk');
      expect(android.canDirectDownload, isTrue);
      expect(android.hasPlatformAsset, isTrue);
      expect(android.releaseNotes, contains('Unified auto-updater'));
      expect(android.checksumsUrl, endsWith('/SHA256SUMS'));

      final linux = resultFromReleaseJson(
        payload,
        '0.97.1',
        platform: UpdatePlatform.linux,
      );
      expect(linux.assetName, 'micaGO-0.98.0-Linux.tar.gz');
      expect(linux.hasPlatformAsset, isTrue);

      final windowsMissing = resultFromReleaseJson(
        payload,
        '0.97.1',
        platform: UpdatePlatform.windows,
      );
      expect(windowsMissing.hasPlatformAsset, isFalse);
      expect(windowsMissing.canDirectDownload, isFalse);
    });

    test('matches split-ABI Android APKs by device ABI preference and falls back safely', () {
      final splitPayload = jsonEncode({
        'tag_name': 'v0.99.6',
        'html_url': 'https://github.com/cinmou/MicaGo/releases/tag/v0.99.6',
        'assets': [
          {
            'name': 'micaGO-0.99.6-Android-armeabi-v7a.apk',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.99.6/micaGO-0.99.6-Android-armeabi-v7a.apk',
            'size': 28000000,
          },
          {
            'name': 'micaGO-0.99.6-Android-arm64-v8a.apk',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.99.6/micaGO-0.99.6-Android-arm64-v8a.apk',
            'size': 32000000,
          },
        ],
      });

      final arm64 = resultFromReleaseJson(
        splitPayload,
        '0.99.5',
        platform: UpdatePlatform.android,
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(arm64.assetName, 'micaGO-0.99.6-Android-arm64-v8a.apk');
      expect(arm64.hasPlatformAsset, isTrue);

      final arm32 = resultFromReleaseJson(
        splitPayload,
        '0.99.5',
        platform: UpdatePlatform.android,
        supportedAbis: const ['armeabi-v7a', 'armeabi'],
      );
      expect(arm32.assetName, 'micaGO-0.99.6-Android-armeabi-v7a.apk');
      expect(arm32.hasPlatformAsset, isTrue);

      // Incompatible ABI (e.g. x86_64-only emulator) should not download ARM APK.
      final x86Only = resultFromReleaseJson(
        splitPayload,
        '0.99.5',
        platform: UpdatePlatform.android,
        supportedAbis: const ['x86_64'],
      );
      expect(x86Only.hasPlatformAsset, isFalse);
      expect(x86Only.canDirectDownload, isFalse);

      // Unknown ABI falls back to arm64-v8a when no universal APK exists.
      final unknownAbi = resultFromReleaseJson(
        splitPayload,
        '0.99.5',
        platform: UpdatePlatform.android,
      );
      expect(unknownAbi.assetName, 'micaGO-0.99.6-Android-arm64-v8a.apk');

      // Legacy universal APK still matches 64-bit devices.
      final legacyPayload = jsonEncode({
        'tag_name': 'v0.98.0',
        'html_url': 'https://github.com/cinmou/MicaGo/releases/tag/v0.98.0',
        'assets': [
          {
            'name': 'micaGO-0.98.0-Android.apk',
            'browser_download_url':
                'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Android.apk',
            'size': 90000000,
          },
        ],
      });
      final legacyMatch = resultFromReleaseJson(
        legacyPayload,
        '0.97.0',
        platform: UpdatePlatform.android,
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(legacyMatch.assetName, 'micaGO-0.98.0-Android.apk');
      expect(legacyMatch.hasPlatformAsset, isTrue);
    });

    test('parses SHA256SUMS lines and round-trips cached results', () {
      const hex =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      const manifest = '# checksums\n$hex  ./micaGO-0.98.0-Android.apk\n';
      expect(parseSha256ForFile(manifest, 'micaGO-0.98.0-Android.apk'), hex);
      expect(parseSha256ForFile(manifest, 'other.apk'), isNull);

      const original = UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        latestVersion: '0.98.0',
        releaseUrl: 'https://github.com/cinmou/MicaGo/releases/tag/v0.98.0',
        releaseNotes: 'Fixes',
        assetName: 'micaGO-0.98.0-Android.apk',
        assetDownloadUrl:
            'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Android.apk',
        assetSizeBytes: 1024,
      );
      final encoded = original.toJsonString();
      final stillNewer = UpdateCheckResult.fromJsonString(encoded, '0.97.1');
      expect(stillNewer?.status, UpdateCheckStatus.updateAvailable);
      expect(stillNewer?.assetName, 'micaGO-0.98.0-Android.apk');

      // Once the user upgrades to 0.98.0, cached result becomes upToDate.
      final afterUpgrade = UpdateCheckResult.fromJsonString(encoded, '0.98.0');
      expect(afterUpgrade?.status, UpdateCheckStatus.upToDate);
    });

    test('downloadAndVerifyUpdate verifies SHA-256 and rejects tampered bytes', () async {
      final bytes = utf8.encode('fake-apk-payload');
      final goodHash = sha256.convert(bytes).toString();
      final badHash = 'f' * 64;

      final dir = await Directory.systemTemp.createTemp('micago-update-test-');
      addTearDown(() => dir.delete(recursive: true));

      final result = UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        latestVersion: '0.98.0',
        assetName: 'micaGO-0.98.0-Android.apk',
        assetDownloadUrl: 'https://example.com/micaGO-0.98.0-Android.apk',
        checksumsUrl: 'https://example.com/SHA256SUMS',
      );

      final goodClient = MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS')) {
          return http.Response('$goodHash  micaGO-0.98.0-Android.apk\n', 200);
        }
        return http.Response.bytes(bytes, 200);
      });
      final dest = File('${dir.path}/micaGO-0.98.0-Android.apk');
      final saved = await downloadAndVerifyUpdate(
        result,
        destinationFile: dest,
        currentVersion: '0.97.1',
        client: goodClient,
        platform: UpdatePlatform.android,
      );
      expect(await saved.readAsBytes(), bytes);

      final badClient = MockClient((req) async {
        if (req.url.path.endsWith('SHA256SUMS')) {
          return http.Response('$badHash  micaGO-0.98.0-Android.apk\n', 200);
        }
        return http.Response.bytes(bytes, 200);
      });
      final badDest = File('${dir.path}/tampered.apk');
      await expectLater(
        downloadAndVerifyUpdate(
          result,
          destinationFile: badDest,
          currentVersion: '0.97.1',
          client: badClient,
          platform: UpdatePlatform.android,
        ),
        throwsA(
          isA<UpdateDownloadException>().having(
            (e) => e.code,
            'code',
            'checksum_mismatch',
          ),
        ),
      );
      expect(await badDest.exists(), isFalse);
      expect(await File('${badDest.path}.part').exists(), isFalse);
    });

    test('reuses verified cached APK without re-downloading and cleans stale files', () async {
      final bytes = utf8.encode('verified-apk-binary-v102');
      final goodHash = sha256.convert(bytes).toString();

      final dir = await Directory.systemTemp.createTemp('micago-update-cache-');
      addTearDown(() => dir.delete(recursive: true));

      final staleApk = File('${dir.path}/micaGO-1.0.1-Android.apk');
      final stalePart = File('${dir.path}/micaGO-1.0.2-Android.apk.1234.part');
      await staleApk.writeAsBytes(utf8.encode('old-version'));
      await stalePart.writeAsBytes(utf8.encode('partial'));

      final dest = File('${dir.path}/micaGO-1.0.2-Android.apk');
      await dest.writeAsBytes(bytes);

      final result = UpdateCheckResult(
        status: UpdateCheckStatus.updateAvailable,
        latestVersion: '1.0.2',
        assetName: 'micaGO-1.0.2-Android.apk',
        assetDownloadUrl: 'https://example.com/micaGO-1.0.2-Android.apk',
        assetSizeBytes: bytes.length,
        assetSha256: goodHash,
      );

      var apkDownloads = 0;
      final client = MockClient((req) async {
        apkDownloads++;
        return http.Response.bytes(bytes, 200);
      });

      final reused = await downloadAndVerifyUpdate(
        result,
        destinationFile: dest,
        currentVersion: '1.0.1',
        client: client,
        platform: UpdatePlatform.android,
      );
      expect(reused.path, dest.path);
      expect(apkDownloads, 0);

      // Corrupted cached file is deleted and freshly downloaded, while stale
      // packages and .part files are cleaned up.
      await dest.writeAsBytes(utf8.encode('corrupted'));
      final redownloaded = await downloadAndVerifyUpdate(
        result,
        destinationFile: dest,
        currentVersion: '1.0.1',
        client: client,
        platform: UpdatePlatform.android,
      );
      expect(apkDownloads, 1);
      expect(await redownloaded.readAsBytes(), bytes);
      expect(await staleApk.exists(), isFalse);
      expect(await stalePart.exists(), isFalse);
    });
  });

  group('AppController auto update checks', () {
    test('defaults enabled, respects toggle and 24h cooldown, manual always runs', () async {
      final store = _MemorySecureStore();
      final app = AppController(store: store);
      expect(app.autoCheckUpdatesEnabled, isTrue);

      var calls = 0;
      var fakeNow = DateTime.utc(2026, 11, 25, 10, 0);
      Future<UpdateCheckResult> fakeChecker(String current) async {
        calls++;
        return const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          latestVersion: '0.98.0',
          releaseUrl: 'https://example.com/r/0.98.0',
        );
      }

      // First automatic check runs and records timestamp.
      final first = await app.checkForUpdates(
        manual: false,
        checker: fakeChecker,
        now: () => fakeNow,
      );
      expect(calls, 1);
      expect(first.status, UpdateCheckStatus.updateAvailable);
      expect(app.latestUpdateCheck?.latestVersion, '0.98.0');

      // Second automatic check within 24h is throttled.
      fakeNow = fakeNow.add(const Duration(hours: 6));
      await app.checkForUpdates(
        manual: false,
        checker: fakeChecker,
        now: () => fakeNow,
      );
      expect(calls, 1);

      // Manual check bypasses the 24h cooldown.
      await app.checkForUpdates(
        manual: true,
        checker: fakeChecker,
        now: () => fakeNow,
      );
      expect(calls, 2);

      // Turning auto-check off persists and skips automatic checks even after 24h.
      await app.setAutoCheckUpdatesEnabled(false);
      expect(app.autoCheckUpdatesEnabled, isFalse);
      expect(store.values[AppController.autoCheckUpdatesStorageKey], '0');

      fakeNow = fakeNow.add(const Duration(hours: 30));
      await app.checkForUpdates(
        manual: false,
        checker: fakeChecker,
        now: () => fakeNow,
      );
      expect(calls, 2);

      // Re-enabling lets the next automatic check run once cooldown elapsed.
      await app.setAutoCheckUpdatesEnabled(true);
      await app.checkForUpdates(
        manual: false,
        checker: fakeChecker,
        now: () => fakeNow,
      );
      expect(calls, 3);
    });

    test('persists cached update across restart and respects skip/dismiss', () async {
      final store = _MemorySecureStore();
      var fakeNow = DateTime.utc(2026, 12, 1, 10, 0);
      final app1 = AppController(store: store);

      await app1.checkForUpdates(
        manual: false,
        currentVersionOverride: '0.97.1',
        now: () => fakeNow,
        checker: (_) async => const UpdateCheckResult(
          status: UpdateCheckStatus.updateAvailable,
          latestVersion: '0.98.0',
          releaseUrl: 'https://github.com/cinmou/MicaGo/releases/tag/v0.98.0',
          releaseNotes: 'Better updater',
          assetName: 'micaGO-0.98.0-Android.apk',
          assetDownloadUrl:
              'https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Android.apk',
        ),
      );
      expect(app1.hasUnignoredUpdate, isTrue);
      expect(app1.shouldShowUpdateBanner, isTrue);

      // Restart 1 hour later (inside 24h cooldown): cached result must survive!
      fakeNow = fakeNow.add(const Duration(hours: 1));
      var networkCalls = 0;
      final app2 = AppController(store: store);
      final restored = await app2.checkForUpdates(
        manual: false,
        currentVersionOverride: '0.97.1',
        now: () => fakeNow,
        checker: (_) async {
          networkCalls++;
          return UpdateCheckResult.unknown;
        },
      );
      expect(networkCalls, 0);
      expect(restored.status, UpdateCheckStatus.updateAvailable);
      expect(app2.hasUnignoredUpdate, isTrue);

      // Session dismiss hides banner without clearing the Settings badge.
      app2.dismissUpdateBannerForSession();
      expect(app2.shouldShowUpdateBanner, isFalse);
      expect(app2.hasUnignoredUpdate, isTrue);

      // Skipping hides both banner and badge for this version.
      await app2.skipUpdateVersion('0.98.0');
      expect(app2.hasUnignoredUpdate, isFalse);
      expect(app2.shouldShowUpdateBanner, isFalse);
    });
  });
}
