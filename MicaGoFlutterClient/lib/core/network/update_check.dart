/// Release update checker and verified downloader against GitHub Releases.
///
/// Read-only and unauthenticated — it queries the public latest-release API,
/// compares the published version with the running version, matches the asset
/// for the current platform, and optionally downloads + SHA-256-verifies the
/// installer package. Every failure path during checking resolves to
/// [UpdateCheckResult.unknown] so an offline or rate-limited check never blocks
/// or alarms the user.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;

const String kUpdateReleasesApi =
    'https://api.github.com/repos/cinmou/MicaGo/releases/latest';
const String kUpdateReleasesPage =
    'https://github.com/cinmou/MicaGo/releases/latest';

enum UpdateCheckStatus { upToDate, updateAvailable, unknown }

enum UpdatePlatform { android, linux, windows, any }

UpdatePlatform currentUpdatePlatform() {
  if (Platform.isAndroid) return UpdatePlatform.android;
  if (Platform.isLinux) return UpdatePlatform.linux;
  if (Platform.isWindows) return UpdatePlatform.windows;
  return UpdatePlatform.any;
}

class UpdateCheckResult {
  final UpdateCheckStatus status;

  /// The newest published version (no leading `v`), when known.
  final String? latestVersion;

  /// Where to send the user to view release details.
  final String releaseUrl;

  /// Release notes body from GitHub, if provided.
  final String? releaseNotes;

  /// Matched installer asset filename for the current platform, if present.
  final String? assetName;

  /// Direct HTTPS download URL for the matched platform asset, if present.
  final String? assetDownloadUrl;

  /// Size in bytes of the matched platform asset, if known.
  final int? assetSizeBytes;

  /// Expected lowercase SHA-256 hex digest for the asset, if known upfront.
  final String? assetSha256;

  /// Direct HTTPS URL to the release's `SHA256SUMS` file, if published.
  final String? checksumsUrl;

  /// True when either no platform asset list was present in the payload or a
  /// matching asset for the current platform was found.
  final bool hasPlatformAsset;

  const UpdateCheckResult({
    required this.status,
    this.latestVersion,
    this.releaseUrl = kUpdateReleasesPage,
    this.releaseNotes,
    this.assetName,
    this.assetDownloadUrl,
    this.assetSizeBytes,
    this.assetSha256,
    this.checksumsUrl,
    this.hasPlatformAsset = true,
  });

  static const unknown = UpdateCheckResult(status: UpdateCheckStatus.unknown);

  bool get isUpdateAvailable =>
      status == UpdateCheckStatus.updateAvailable &&
      latestVersion != null &&
      latestVersion!.isNotEmpty;

  bool get canDirectDownload =>
      assetDownloadUrl != null &&
      assetDownloadUrl!.startsWith('https://') &&
      assetName != null &&
      assetName!.isNotEmpty;

  String toJsonString() => jsonEncode({
    'status': status.name,
    'latestVersion': latestVersion,
    'releaseUrl': releaseUrl,
    'releaseNotes': releaseNotes,
    'assetName': assetName,
    'assetDownloadUrl': assetDownloadUrl,
    'assetSizeBytes': assetSizeBytes,
    'assetSha256': assetSha256,
    'checksumsUrl': checksumsUrl,
    'hasPlatformAsset': hasPlatformAsset,
  });

  /// Restores a previously cached check result and re-validates it against
  /// [currentVersion], so upgrading the app automatically clears stale prompts.
  static UpdateCheckResult? fromJsonString(String raw, String currentVersion) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final statusName = decoded['status'] as String?;
      final status = UpdateCheckStatus.values.where((s) => s.name == statusName).firstOrNull;
      if (status == null || status == UpdateCheckStatus.unknown) return null;
      final latest = (decoded['latestVersion'] as String?)?.trim();
      final releaseUrl = _safeHttpsUrl(decoded['releaseUrl'] as String?) ?? kUpdateReleasesPage;
      final effectiveStatus =
          latest != null && latest.isNotEmpty && isNewerVersion(latest, currentVersion)
          ? UpdateCheckStatus.updateAvailable
          : UpdateCheckStatus.upToDate;
      return UpdateCheckResult(
        status: effectiveStatus,
        latestVersion: latest,
        releaseUrl: releaseUrl,
        releaseNotes: _trimmedOrNull(decoded['releaseNotes'] as String?),
        assetName: _trimmedOrNull(decoded['assetName'] as String?),
        assetDownloadUrl: _safeHttpsUrl(decoded['assetDownloadUrl'] as String?),
        assetSizeBytes: (decoded['assetSizeBytes'] as num?)?.toInt(),
        assetSha256: _normalizeSha256(decoded['assetSha256'] as String?),
        checksumsUrl: _safeHttpsUrl(decoded['checksumsUrl'] as String?),
        hasPlatformAsset: decoded['hasPlatformAsset'] as bool? ?? true,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Parses a version string into comparable numeric parts, ignoring a leading
/// `v` and any pre-release/build suffix (`0.64.0-beta.1` → [0, 64, 0]).
List<int> parseVersionParts(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) value = value.substring(1);
  final cut = value.indexOf(RegExp(r'[-+ ]'));
  if (cut > 0) value = value.substring(0, cut);
  return [
    for (final part in value.split('.'))
      int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
  ];
}

String? _extractPrerelease(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) value = value.substring(1);
  final plus = value.indexOf('+');
  if (plus >= 0) value = value.substring(0, plus);
  final dash = value.indexOf('-');
  if (dash < 0 || dash == value.length - 1) return null;
  final pre = value.substring(dash + 1).trim();
  return pre.isEmpty ? null : pre;
}

int _comparePrerelease(String a, String b) {
  final partsA = a.split('.');
  final partsB = b.split('.');
  final len = partsA.length > partsB.length ? partsA.length : partsB.length;
  for (var i = 0; i < len; i++) {
    if (i >= partsA.length) return -1;
    if (i >= partsB.length) return 1;
    final pa = partsA[i];
    final pb = partsB[i];
    if (pa == pb) continue;
    final na = int.tryParse(pa);
    final nb = int.tryParse(pb);
    if (na != null && nb != null) return na.compareTo(nb);
    if (na != null) return -1;
    if (nb != null) return 1;
    return pa.compareTo(pb);
  }
  return 0;
}

/// True when [latest] is strictly newer than [current]. Missing trailing parts
/// count as 0, so `0.64` == `0.64.0`. For equal numeric versions, a stable
/// release is newer than a pre-release (`0.64.0` > `0.64.0-beta.1`), while a
/// pre-release is never newer than the corresponding stable release.
bool isNewerVersion(String latest, String current) {
  final a = parseVersionParts(latest);
  final b = parseVersionParts(current);
  final length = a.length > b.length ? a.length : b.length;
  for (var i = 0; i < length; i++) {
    final left = i < a.length ? a[i] : 0;
    final right = i < b.length ? b[i] : 0;
    if (left != right) return left > right;
  }
  final preA = _extractPrerelease(latest);
  final preB = _extractPrerelease(current);
  if (preA == null && preB == null) return false;
  if (preA == null && preB != null) return true;
  if (preA != null && preB == null) return false;
  return _comparePrerelease(preA!, preB!) > 0;
}

String? _trimmedOrNull(String? value) {
  if (value == null) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? _safeHttpsUrl(String? raw) {
  final trimmed = _trimmedOrNull(raw);
  if (trimmed == null) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme.toLowerCase() != 'https' || uri.host.isEmpty) {
    return null;
  }
  return trimmed;
}

String? _normalizeSha256(String? raw) {
  var value = _trimmedOrNull(raw)?.toLowerCase();
  if (value == null) return null;
  if (value.startsWith('sha256:')) value = value.substring(7).trim();
  if (RegExp(r'^[0-9a-f]{64}$').hasMatch(value)) return value;
  return null;
}

/// Returns the current Android device's supported ABIs in OS preference order
/// (e.g. `['arm64-v8a', 'armeabi-v7a']`), or an empty list on other platforms
/// or if the lookup fails.
Future<List<String>> resolveAndroidSupportedAbis() async {
  if (!Platform.isAndroid) return const [];
  try {
    final info = await DeviceInfoPlugin().androidInfo;
    return [
      for (final abi in info.supportedAbis)
        if (abi.trim().isNotEmpty) abi.trim().toLowerCase(),
    ];
  } catch (_) {
    return const [];
  }
}

String? _extractApkAbi(String lowerName) {
  if (lowerName.contains('arm64-v8a') ||
      RegExp(r'(^|[-_])arm64([-_.]|$)').hasMatch(lowerName)) {
    return 'arm64-v8a';
  }
  if (lowerName.contains('armeabi-v7a') ||
      RegExp(r'(^|[-_])(armv7|arm32)([-_.]|$)').hasMatch(lowerName)) {
    return 'armeabi-v7a';
  }
  if (lowerName.contains('x86_64')) return 'x86_64';
  if (RegExp(r'(^|[-_])x86([-_.]|$)').hasMatch(lowerName)) return 'x86';
  return null;
}

Map<String, dynamic>? _selectPlatformAsset(
  List<dynamic> assets,
  UpdatePlatform platform, {
  List<String> supportedAbis = const [],
}) {
  final maps = assets.whereType<Map<String, dynamic>>().toList();
  if (maps.isEmpty || platform == UpdatePlatform.any) return null;

  bool matchesExt(String name) => switch (platform) {
    UpdatePlatform.android => name.endsWith('.apk'),
    UpdatePlatform.windows => name.endsWith('.exe'),
    UpdatePlatform.linux => name.endsWith('.tar.gz'),
    UpdatePlatform.any => false,
  };

  bool matchesHint(String name) => switch (platform) {
    UpdatePlatform.android => name.contains('android'),
    UpdatePlatform.windows => name.contains('windows'),
    UpdatePlatform.linux => name.contains('linux'),
    UpdatePlatform.any => false,
  };

  final candidates = <({Map<String, dynamic> asset, String name})>[];
  for (final asset in maps) {
    final name = (asset['name'] as String?)?.trim().toLowerCase() ?? '';
    final url = _safeHttpsUrl(asset['browser_download_url'] as String?);
    if (name.isEmpty || url == null || !matchesExt(name)) continue;
    candidates.add((asset: asset, name: name));
  }
  if (candidates.isEmpty) return null;

  if (platform == UpdatePlatform.android) {
    Map<String, dynamic>? pickByPredicate(bool Function(String name) test) {
      Map<String, dynamic>? fallback;
      for (final c in candidates) {
        if (!test(c.name)) continue;
        if (matchesHint(c.name)) return c.asset;
        fallback ??= c.asset;
      }
      return fallback;
    }

    final normalizedAbis = [
      for (final abi in supportedAbis)
        if (abi.trim().isNotEmpty) abi.trim().toLowerCase(),
    ];
    if (normalizedAbis.isNotEmpty) {
      for (final abi in normalizedAbis) {
        final match = pickByPredicate((name) => _extractApkAbi(name) == abi);
        if (match != null) return match;
      }
      // Fall back to a universal (non-ABI-tagged) APK if present, but never
      // return an incompatible ABI-specific APK.
      return pickByPredicate((name) => _extractApkAbi(name) == null);
    }

    // ABI unknown (e.g. fallback/tests): prefer universal, then arm64-v8a.
    return pickByPredicate((name) => _extractApkAbi(name) == null) ??
        pickByPredicate((name) => _extractApkAbi(name) == 'arm64-v8a') ??
        pickByPredicate((_) => true);
  }

  Map<String, dynamic>? fallback;
  for (final c in candidates) {
    if (matchesHint(c.name)) return c.asset;
    fallback ??= c.asset;
  }
  return fallback;
}

String? _findChecksumsUrl(List<dynamic> assets) {
  for (final asset in assets.whereType<Map<String, dynamic>>()) {
    final name = (asset['name'] as String?)?.trim();
    if (name == null) continue;
    if (name.toUpperCase() == 'SHA256SUMS') {
      final url = _safeHttpsUrl(asset['browser_download_url'] as String?);
      if (url != null) return url;
    }
  }
  return null;
}

/// Parses a `sha256sum` manifest and returns the expected lowercase hex digest
/// for [fileName], or `null` if not listed.
String? parseSha256ForFile(String body, String fileName) {
  final target = fileName.trim();
  if (target.isEmpty) return null;
  for (final rawLine in const LineSplitter().convert(body)) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
    if (match == null) continue;
    var listedName = match.group(2)!.trim();
    if (listedName.startsWith('./')) listedName = listedName.substring(2);
    if (listedName == target) return match.group(1)!.toLowerCase();
  }
  return null;
}

/// Formats a byte count into a short human-readable string (e.g. `24.3 MB`).
String? formatUpdateSize(int? bytes) {
  if (bytes == null || bytes <= 0) return null;
  const kb = 1024;
  const mb = 1024 * 1024;
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  if (bytes >= kb) return '${(bytes / kb).toStringAsFixed(0)} KB';
  return '$bytes B';
}

/// Pure: turns a releases-API body into a result (no I/O — unit tested).
UpdateCheckResult resultFromReleaseJson(
  String body,
  String currentVersion, {
  UpdatePlatform platform = UpdatePlatform.any,
  List<String> supportedAbis = const [],
}) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return UpdateCheckResult.unknown;
    if (decoded['draft'] == true) return UpdateCheckResult.unknown;
    if (decoded['prerelease'] == true) return UpdateCheckResult.unknown;
    final tag = (decoded['tag_name'] as String?)?.trim();
    if (tag == null || tag.isEmpty) return UpdateCheckResult.unknown;
    final url = _safeHttpsUrl(decoded['html_url'] as String?) ?? kUpdateReleasesPage;
    final latest = tag.startsWith('v') || tag.startsWith('V')
        ? tag.substring(1)
        : tag;
    final notes = _trimmedOrNull(decoded['body'] as String?);
    final rawAssets = decoded['assets'];
    final assets = rawAssets is List ? rawAssets : const <dynamic>[];
    final matched = _selectPlatformAsset(
      assets,
      platform,
      supportedAbis: supportedAbis,
    );
    final checksumsUrl = _findChecksumsUrl(assets);
    final hasPlatformAsset =
        platform == UpdatePlatform.any || assets.isEmpty || matched != null;
    final assetName = _trimmedOrNull(matched?['name'] as String?);
    final assetDownloadUrl = _safeHttpsUrl(matched?['browser_download_url'] as String?);
    final assetSize = (matched?['size'] as num?)?.toInt();
    final assetSha256 = _normalizeSha256(matched?['digest'] as String?);

    return UpdateCheckResult(
      status: isNewerVersion(tag, currentVersion)
          ? UpdateCheckStatus.updateAvailable
          : UpdateCheckStatus.upToDate,
      latestVersion: latest,
      releaseUrl: url,
      releaseNotes: notes,
      assetName: assetName,
      assetDownloadUrl: assetDownloadUrl,
      assetSizeBytes: assetSize,
      assetSha256: assetSha256,
      checksumsUrl: checksumsUrl,
      hasPlatformAsset: hasPlatformAsset,
    );
  } catch (_) {
    return UpdateCheckResult.unknown;
  }
}

Map<String, String> _githubHeaders(UpdatePlatform platform, String currentVersion) {
  final platformTag = switch (platform) {
    UpdatePlatform.android => 'android',
    UpdatePlatform.linux => 'linux',
    UpdatePlatform.windows => 'windows',
    UpdatePlatform.any => 'client',
  };
  return {
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'User-Agent': 'micaGO-$platformTag/$currentVersion',
  };
}

/// Asks GitHub for the newest release. Never throws.
Future<UpdateCheckResult> checkForUpdate(
  String currentVersion, {
  http.Client? client,
  UpdatePlatform? platform,
  List<String>? supportedAbis,
}) async {
  final targetPlatform = platform ?? currentUpdatePlatform();
  final abis = supportedAbis ??
      (targetPlatform == UpdatePlatform.android
          ? await resolveAndroidSupportedAbis()
          : const <String>[]);
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .get(
          Uri.parse(kUpdateReleasesApi),
          headers: _githubHeaders(targetPlatform, currentVersion),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode != 200) return UpdateCheckResult.unknown;
    return resultFromReleaseJson(
      response.body,
      currentVersion,
      platform: targetPlatform,
      supportedAbis: abis,
    );
  } catch (_) {
    return UpdateCheckResult.unknown;
  } finally {
    if (client == null) httpClient.close();
  }
}

class UpdateDownloadException implements Exception {
  final String code;
  final String message;
  const UpdateDownloadException(this.code, this.message);

  @override
  String toString() => 'UpdateDownloadException($code): $message';
}

/// Streams [file] and computes its lowercase SHA-256 hex digest without
/// buffering the entire installer into memory.
Future<String> computeFileSha256(File file) async {
  final digestCompleter = Completer<Digest>();
  final digestSink = sha256.startChunkedConversion(
    _SingleValueSink<Digest>((digest) {
      if (!digestCompleter.isCompleted) digestCompleter.complete(digest);
    }),
  );
  await for (final chunk in file.openRead()) {
    digestSink.add(chunk);
  }
  digestSink.close();
  return (await digestCompleter.future).toString().toLowerCase();
}

/// Resolves the expected lowercase SHA-256 hex digest for [result.assetName],
/// preferring [result.assetSha256] and falling back to [result.checksumsUrl].
Future<String?> resolveExpectedUpdateSha256(
  UpdateCheckResult result, {
  required String currentVersion,
  http.Client? client,
  UpdatePlatform? platform,
}) async {
  if (result.assetSha256 != null) return result.assetSha256;
  final assetName = result.assetName;
  final checksumsUrl = result.checksumsUrl;
  if (assetName == null || checksumsUrl == null) return null;

  final targetPlatform = platform ?? currentUpdatePlatform();
  final headers = {
    'User-Agent': _githubHeaders(targetPlatform, currentVersion)['User-Agent']!,
  };
  final httpClient = client ?? http.Client();
  try {
    final sumResp = await httpClient
        .get(Uri.parse(checksumsUrl), headers: headers)
        .timeout(const Duration(seconds: 15));
    if (sumResp.statusCode == 200) {
      return parseSha256ForFile(sumResp.body, assetName);
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) httpClient.close();
  }
}

/// Checks whether [destinationFile] already holds a valid copy of [result].
///
/// When [expectedSha256] is provided (or resolved from [result]), verifies the
/// full file digest and deletes corrupted local copies. When no SHA-256 digest
/// is available at all, only reuses a file whose byte length matches
/// [result.assetSizeBytes].
Future<File?> findVerifiedCachedUpdate(
  UpdateCheckResult result, {
  required File destinationFile,
  required String currentVersion,
  String? expectedSha256,
  bool fetchChecksumsIfMissing = true,
  http.Client? client,
  UpdatePlatform? platform,
}) async {
  try {
    if (!await destinationFile.exists()) return null;
    final length = await destinationFile.length();
    if (length <= 0) {
      await destinationFile.delete();
      return null;
    }

    var expected = expectedSha256 ?? result.assetSha256;
    if (expected == null &&
        fetchChecksumsIfMissing &&
        result.checksumsUrl != null) {
      expected = await resolveExpectedUpdateSha256(
        result,
        currentVersion: currentVersion,
        client: client,
        platform: platform,
      );
    }

    if (expected != null) {
      final actual = await computeFileSha256(destinationFile);
      if (actual == expected) return destinationFile;
      try {
        await destinationFile.delete();
      } catch (_) {}
      return null;
    }

    final expectedSize = result.assetSizeBytes;
    if (expectedSize != null && expectedSize > 0 && length == expectedSize) {
      return destinationFile;
    }
    return null;
  } catch (_) {
    return null;
  }
}

/// Removes stale update packages and orphaned `.part` files inside [updatesDir],
/// optionally keeping [keepFileName] (the active target package). Never throws.
Future<void> cleanupStaleUpdateFiles(
  Directory updatesDir, {
  String? keepFileName,
}) async {
  try {
    if (!await updatesDir.exists()) return;
    await for (final entity in updatesDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final name = entity.uri.pathSegments.isEmpty
          ? ''
          : entity.uri.pathSegments.last;
      if (name.isEmpty) continue;
      final isPart = name.endsWith('.part');
      final isKeep = keepFileName != null && name == keepFileName;
      if (isPart || !isKeep) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  } catch (_) {}
}

/// Downloads [result.assetDownloadUrl] into [destinationFile] while computing
/// its SHA-256 digest and reporting progress. When [reuseVerifiedFile] is true
/// and [destinationFile] already exists with a matching checksum (or matching
/// size when no checksum is published), returns it immediately without
/// re-downloading.
Future<File> downloadAndVerifyUpdate(
  UpdateCheckResult result, {
  required File destinationFile,
  required String currentVersion,
  void Function(int receivedBytes, int? totalBytes)? onProgress,
  bool Function()? isCancelled,
  http.Client? client,
  UpdatePlatform? platform,
  bool reuseVerifiedFile = true,
}) async {
  final downloadUrl = result.assetDownloadUrl;
  final assetName = result.assetName;
  if (downloadUrl == null || !downloadUrl.startsWith('https://') || assetName == null) {
    throw const UpdateDownloadException('no_asset', 'No direct download asset is available.');
  }

  final targetPlatform = platform ?? currentUpdatePlatform();
  final headers = {'User-Agent': _githubHeaders(targetPlatform, currentVersion)['User-Agent']!};
  final httpClient = client ?? http.Client();
  final partFile = File(
    '${destinationFile.path}.${DateTime.now().microsecondsSinceEpoch}.part',
  );

  try {
    final expectedSha256 = await resolveExpectedUpdateSha256(
      result,
      currentVersion: currentVersion,
      client: httpClient,
      platform: targetPlatform,
    );

    if (isCancelled?.call() == true) {
      throw const UpdateDownloadException('cancelled', 'Download cancelled.');
    }

    if (reuseVerifiedFile) {
      final cached = await findVerifiedCachedUpdate(
        result,
        destinationFile: destinationFile,
        currentVersion: currentVersion,
        expectedSha256: expectedSha256,
        fetchChecksumsIfMissing: false,
        client: httpClient,
        platform: targetPlatform,
      );
      if (cached != null) {
        final size = await cached.length();
        onProgress?.call(size, size);
        return cached;
      }
    }

    await destinationFile.parent.create(recursive: true);
    final keepName = destinationFile.uri.pathSegments.isEmpty
        ? null
        : destinationFile.uri.pathSegments.last;
    await cleanupStaleUpdateFiles(
      destinationFile.parent,
      keepFileName: keepName,
    );
    if (await partFile.exists()) await partFile.delete();

    final request = http.Request('GET', Uri.parse(downloadUrl));
    request.headers.addAll(headers);
    final response = await httpClient
        .send(request)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw UpdateDownloadException(
        'http_${response.statusCode}',
        'Download failed with HTTP ${response.statusCode}.',
      );
    }

    final totalBytes = response.contentLength ?? result.assetSizeBytes;
    var received = 0;
    final digestCompleter = Completer<Digest>();
    final digestSink = sha256.startChunkedConversion(
      _SingleValueSink<Digest>((digest) {
        if (!digestCompleter.isCompleted) digestCompleter.complete(digest);
      }),
    );

    final sink = partFile.openWrite();
    try {
      await for (final chunk in response.stream.timeout(const Duration(seconds: 30))) {
        if (isCancelled?.call() == true) {
          throw const UpdateDownloadException('cancelled', 'Download cancelled.');
        }
        sink.add(chunk);
        digestSink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, totalBytes);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    digestSink.close();
    final actualSha256 = (await digestCompleter.future).toString().toLowerCase();

    if (expectedSha256 != null && actualSha256 != expectedSha256) {
      throw const UpdateDownloadException(
        'checksum_mismatch',
        'Downloaded package failed SHA-256 verification.',
      );
    }

    if (await destinationFile.exists()) {
      await destinationFile.delete();
    }
    return await partFile.rename(destinationFile.path);
  } catch (error) {
    try {
      if (await partFile.exists()) await partFile.delete();
    } catch (_) {}
    if (error is UpdateDownloadException) rethrow;
    throw UpdateDownloadException('download_failed', error.toString());
  } finally {
    if (client == null) httpClient.close();
  }
}

class _SingleValueSink<T> implements Sink<T> {
  final void Function(T value) onValue;
  _SingleValueSink(this.onValue);

  @override
  void add(T data) => onValue(data);

  @override
  void close() {}
}
