import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../storage/media_cache.dart';

/// Pure URL normalization, HTML `<link rel="icon">` discovery, and `.ico` →
/// PNG/BMP normalization so Flutter's image codec can display website favicons
/// reliably across Android and Linux.
String? faviconOriginForUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if ((scheme != 'http' && scheme != 'https') || uri.host.trim().isEmpty) {
    return null;
  }
  final host = uri.host.toLowerCase();
  final defaultPort = scheme == 'https' ? 443 : 80;
  final portPart = uri.hasPort && uri.port != defaultPort ? ':${uri.port}' : '';
  return '$scheme://$host$portPart';
}

String faviconCacheKeyForOrigin(String origin) => 'favicon:v1:$origin';

/// Extracts candidate raster icon URLs from an HTML `<head>` snippet, ordered
/// by preference (explicit PNG/raster icons before generic `.ico`).
List<Uri> extractHtmlIconUrls(String html, Uri baseUri) {
  final linkTagRe = RegExp(r'<link\b[^>]*>', caseSensitive: false);
  final attrRe = RegExp(
    r'''([a-zA-Z_:][-a-zA-Z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))''',
  );
  final scored = <({int priority, Uri uri})>[];
  final seen = <String>{};

  for (final match in linkTagRe.allMatches(html)) {
    final tag = match.group(0)!;
    String? rel;
    String? href;
    String? type;
    for (final attr in attrRe.allMatches(tag)) {
      final name = attr.group(1)!.toLowerCase();
      final value = (attr.group(2) ?? attr.group(3) ?? attr.group(4) ?? '').trim();
      if (name == 'rel') {
        rel = value.toLowerCase();
      } else if (name == 'href') {
        href = value;
      } else if (name == 'type') {
        type = value.toLowerCase();
      }
    }
    if (rel == null || href == null || href.isEmpty) continue;
    final tokens = rel.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toSet();
    final isAppleTouch = tokens.contains('apple-touch-icon') ||
        tokens.contains('apple-touch-icon-precomposed');
    final isIcon = tokens.contains('icon');
    if (!isIcon && !isAppleTouch) continue;
    if (tokens.contains('mask-icon')) continue;
    if (type != null && type.contains('svg')) continue;

    Uri resolved;
    try {
      resolved = baseUri.resolve(href);
    } catch (_) {
      continue;
    }
    final scheme = resolved.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || resolved.host.isEmpty) {
      continue;
    }
    final lowerPath = resolved.path.toLowerCase();
    if (lowerPath.endsWith('.svg')) continue;

    final key = resolved.toString();
    if (!seen.add(key)) continue;

    var priority = 10;
    if (lowerPath.endsWith('.png') || (type?.contains('png') ?? false)) {
      priority = isAppleTouch ? 1 : 0;
    } else if (lowerPath.endsWith('.webp') ||
        lowerPath.endsWith('.jpg') ||
        lowerPath.endsWith('.jpeg')) {
      priority = 2;
    } else if (isAppleTouch) {
      priority = 3;
    } else if (lowerPath.endsWith('.ico')) {
      priority = 4;
    }
    scored.add((priority: priority, uri: resolved));
  }

  scored.sort((a, b) => a.priority.compareTo(b.priority));
  return [for (final item in scored) item.uri];
}

/// Validates raw image bytes and converts `.ico` containers (embedded PNG or
/// uncompressed 24/32-bit DIB) into bytes that Flutter's `Image.memory` decodes
/// natively on both Android and Linux. Returns `null` for HTML/SVG/corrupt data.
Uint8List? extractDisplayableFaviconBytes(Uint8List raw) {
  if (raw.length < 8) return null;

  // PNG: 89 50 4E 47 0D 0A 1A 0A
  if (raw[0] == 0x89 &&
      raw[1] == 0x50 &&
      raw[2] == 0x4E &&
      raw[3] == 0x47 &&
      raw[4] == 0x0D &&
      raw[5] == 0x0A &&
      raw[6] == 0x1A &&
      raw[7] == 0x0A) {
    return raw;
  }
  // JPEG: FF D8 FF
  if (raw[0] == 0xFF && raw[1] == 0xD8 && raw[2] == 0xFF) {
    return raw;
  }
  // GIF: GIF87a / GIF89a
  if (raw[0] == 0x47 &&
      raw[1] == 0x49 &&
      raw[2] == 0x46 &&
      raw[3] == 0x38 &&
      (raw[4] == 0x37 || raw[4] == 0x39) &&
      raw[5] == 0x61) {
    return raw;
  }
  // WebP: RIFF....WEBP
  if (raw.length >= 12 &&
      raw[0] == 0x52 &&
      raw[1] == 0x49 &&
      raw[2] == 0x46 &&
      raw[3] == 0x46 &&
      raw[8] == 0x57 &&
      raw[9] == 0x45 &&
      raw[10] == 0x42 &&
      raw[11] == 0x50) {
    return raw;
  }
  // BMP: BM
  if (raw[0] == 0x42 && raw[1] == 0x4D && raw.length >= 26) {
    return raw;
  }
  // ICO: 00 00 01 00 <count:u16le>
  if (raw[0] == 0x00 &&
      raw[1] == 0x00 &&
      raw[2] == 0x01 &&
      raw[3] == 0x00) {
    return _extractBestImageFromIco(raw);
  }
  return null;
}

Uint8List? _extractBestImageFromIco(Uint8List raw) {
  if (raw.length < 6) return null;
  final data = ByteData.sublistView(raw);
  final count = data.getUint16(4, Endian.little);
  if (count == 0 || count > 64) return null;
  if (raw.length < 6 + count * 16) return null;

  Uint8List? bestPng;
  int bestPngScore = -1;
  Uint8List? bestBmp;
  int bestBmpScore = -1;

  for (var i = 0; i < count; i++) {
    final entryOffset = 6 + i * 16;
    final w = raw[entryOffset] == 0 ? 256 : raw[entryOffset];
    final h = raw[entryOffset + 1] == 0 ? 256 : raw[entryOffset + 1];
    final bytesInRes = data.getUint32(entryOffset + 8, Endian.little);
    final imageOffset = data.getUint32(entryOffset + 12, Endian.little);
    if (bytesInRes < 8 || imageOffset < 6 || imageOffset + bytesInRes > raw.length) {
      continue;
    }
    final slice = Uint8List.sublistView(raw, imageOffset, imageOffset + bytesInRes);
    // Prefer icons near 32-64px without picking huge 256px when a crisp icon exists.
    final edge = w >= h ? w : h;
    final score = edge <= 64 ? edge * 10 : (640 - (edge - 64));

    if (slice.length >= 8 &&
        slice[0] == 0x89 &&
        slice[1] == 0x50 &&
        slice[2] == 0x4E &&
        slice[3] == 0x47) {
      if (score > bestPngScore) {
        bestPngScore = score;
        bestPng = Uint8List.fromList(slice);
      }
      continue;
    }

    final converted = _dibToBmp(slice);
    if (converted != null && score > bestBmpScore) {
      bestBmpScore = score;
      bestBmp = converted;
    }
  }

  return bestPng ?? bestBmp;
}

/// Wraps an uncompressed 24-bit or 32-bit ICO BITMAPINFOHEADER DIB into a
/// standard BMP file (fixing the doubled ICO height that accounts for the AND mask).
Uint8List? _dibToBmp(Uint8List dib) {
  if (dib.length < 40) return null;
  final hdr = ByteData.sublistView(dib);
  final headerSize = hdr.getUint32(0, Endian.little);
  if (headerSize < 40 || headerSize > dib.length) return null;
  final width = hdr.getInt32(4, Endian.little);
  final rawHeight = hdr.getInt32(8, Endian.little);
  final bitCount = hdr.getUint16(14, Endian.little);
  final compression = hdr.getUint32(16, Endian.little);
  if (width <= 0 || width > 512) return null;
  if (rawHeight < 2 || rawHeight > 1024 || rawHeight.isOdd) return null;
  if ((bitCount != 32 && bitCount != 24) || compression != 0) return null;

  final height = rawHeight ~/ 2;
  final rowStride = ((width * bitCount + 31) ~/ 32) * 4;
  final xorSize = rowStride * height;
  if (headerSize + xorSize > dib.length) return null;

  final totalLength = 14 + headerSize + xorSize;
  final out = Uint8List(totalLength);
  final outData = ByteData.sublistView(out);
  // BITMAPFILEHEADER
  out[0] = 0x42; // 'B'
  out[1] = 0x4D; // 'M'
  outData.setUint32(2, totalLength, Endian.little);
  outData.setUint32(10, 14 + headerSize, Endian.little);
  // Copy DIB header + XOR pixel data (excluding trailing AND mask)
  out.setRange(14, totalLength, dib, 0);
  // Patch biHeight to actual image height and biSizeImage to XOR size
  outData.setInt32(14 + 8, height, Endian.little);
  outData.setUint32(14 + 20, xorSize, Endian.little);
  return out;
}

class _NoFaviconException implements Exception {
  const _NoFaviconException();
}

/// Fetches and caches website favicons through [MediaCache] (memory LRU + atomic
/// disk persistence + in-flight request coalescing + bounded concurrency).
class FaviconService {
  FaviconService({
    MediaCache? cache,
    http.Client? httpClient,
    Duration timeout = const Duration(seconds: 5),
    Duration negativeTtl = const Duration(minutes: 10),
    int maxIconBytes = 256 * 1024,
    int maxHtmlBytes = 64 * 1024,
  }) : _cache = cache ?? MediaCache.instance,
       _http = httpClient ?? http.Client(),
       _ownsClient = httpClient == null,
       _timeout = timeout,
       _negativeTtl = negativeTtl,
       _maxIconBytes = maxIconBytes,
       _maxHtmlBytes = maxHtmlBytes;

  static final FaviconService instance = FaviconService();

  final MediaCache _cache;
  final http.Client _http;
  final bool _ownsClient;
  final Duration _timeout;
  final Duration _negativeTtl;
  final int _maxIconBytes;
  final int _maxHtmlBytes;
  final Map<String, DateTime> _negativeOrigins = {};

  /// Synchronous memory cache lookup for zero-flicker list rendering.
  Uint8List? memoryHit(String rawUrl) {
    final origin = faviconOriginForUrl(rawUrl);
    if (origin == null) return null;
    return _cache.memoryHit(faviconCacheKeyForOrigin(origin));
  }

  /// Loads a displayable favicon from memory → disk → network.
  /// Returns `null` silently on missing icons or network errors.
  Future<Uint8List?> load(String rawUrl) async {
    final origin = faviconOriginForUrl(rawUrl);
    if (origin == null) return null;
    final key = faviconCacheKeyForOrigin(origin);
    final mem = _cache.memoryHit(key);
    if (mem != null && mem.isNotEmpty) return mem;

    final negativeAt = _negativeOrigins[origin];
    if (negativeAt != null &&
        DateTime.now().difference(negativeAt) < _negativeTtl) {
      return null;
    }

    final parsedUrl = Uri.tryParse(rawUrl.trim());
    try {
      final bytes = await _cache.load(
        key,
        () => _fetchForOrigin(origin, parsedUrl),
      );
      _negativeOrigins.remove(origin);
      return bytes.isEmpty ? null : bytes;
    } on _NoFaviconException {
      _negativeOrigins[origin] = DateTime.now();
      return null;
    } catch (_) {
      // Transient/offline failures are not negative-cached so retrying later
      // works once connectivity returns.
      return null;
    }
  }

  void clearNegativeCache() => _negativeOrigins.clear();

  void close() {
    if (_ownsClient) {
      _http.close();
    }
  }

  Future<Uint8List> _fetchForOrigin(String origin, Uri? pageUri) async {
    final originUri = Uri.parse(origin);
    var sawHttpResponse = false;

    final icoUri = originUri.replace(path: '/favicon.ico', query: null);
    final icoResult = await _downloadBounded(icoUri, _maxIconBytes);
    if (icoResult.sawResponse) sawHttpResponse = true;
    if (icoResult.bytes != null) {
      final normalized = extractDisplayableFaviconBytes(icoResult.bytes!);
      if (normalized != null) return normalized;
    }

    final htmlTarget = pageUri ?? originUri;
    final htmlResult = await _downloadBounded(
      htmlTarget,
      _maxHtmlBytes,
      accept: 'text/html,application/xhtml+xml;q=0.9,*/*;q=0.1',
    );
    if (htmlResult.sawResponse) sawHttpResponse = true;
    if (htmlResult.bytes != null && htmlResult.bytes!.isNotEmpty) {
      final html = utf8.decode(htmlResult.bytes!, allowMalformed: true);
      final candidates = extractHtmlIconUrls(html, htmlTarget);
      for (final candidate in candidates.take(3)) {
        final iconResult = await _downloadBounded(candidate, _maxIconBytes);
        if (iconResult.sawResponse) sawHttpResponse = true;
        if (iconResult.bytes != null) {
          final normalized = extractDisplayableFaviconBytes(iconResult.bytes!);
          if (normalized != null) return normalized;
        }
      }
    }

    if (sawHttpResponse) {
      throw const _NoFaviconException();
    }
    throw const SocketException('Favicon host unreachable');
  }

  Future<({Uint8List? bytes, bool sawResponse})> _downloadBounded(
    Uri uri,
    int maxBytes, {
    String accept = 'image/png,image/webp,image/x-icon,image/*;q=0.8,*/*;q=0.1',
  }) async {
    try {
      final req = http.Request('GET', uri)
        ..followRedirects = true
        ..maxRedirects = 3
        ..headers['Accept'] = accept
        ..headers['User-Agent'] = 'micaGO';
      final response = await _http.send(req).timeout(_timeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await response.stream.drain<void>().timeout(
          const Duration(seconds: 1),
          onTimeout: () {},
        );
        return (bytes: null, sawResponse: true);
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(_timeout)) {
        final remaining = maxBytes - builder.length;
        if (remaining <= 0) break;
        if (chunk.length <= remaining) {
          builder.add(chunk);
        } else {
          builder.add(chunk.sublist(0, remaining));
          break;
        }
      }
      return (bytes: builder.takeBytes(), sawResponse: true);
    } catch (_) {
      return (bytes: null, sawResponse: false);
    }
  }
}
