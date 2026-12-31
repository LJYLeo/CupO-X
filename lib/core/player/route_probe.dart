import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Measure response time and a bounded media sample for each route.
///
/// Requests do not follow redirects, use cookies, or copy credentials between
/// the playlist and its first segment. At most six routes and two requests at
/// a time are probed, with no more than 64 KiB read from a media response.
class RouteProbe {
  RouteProbe({this.timeout = const Duration(seconds: 3)});

  static const _manifestLimit = 4096;
  static const _sampleLimit = 64 * 1024;

  final Duration timeout;
  final _clients = <HttpClient>{};
  final _speedsMbps = <int, double>{};
  bool _closed = false;

  /// Measured media sample throughput, in decimal megabits per second.
  ///
  /// Routes without a recognized range-media sample or readable first HLS
  /// segment have no entry. The returned map cannot be modified by callers.
  Map<int, double> get speedsMbps => Map.unmodifiable(_speedsMbps);

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
  }

  HttpClient _newClient() {
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = timeout
      ..idleTimeout = timeout;
    _clients.add(client);
    return client;
  }

  bool _validRequestUri(Uri uri) =>
      !_closed &&
      uri.userInfo.isEmpty &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;

  Future<_Sample?> _fetch(
    Uri uri,
    int byteLimit,
    Set<HttpClient> probeClients,
  ) async {
    if (!_validRequestUri(uri)) return null;

    final client = _newClient();
    probeClients.add(client);
    final watch = Stopwatch()..start();
    try {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.rangeHeader, 'bytes=0-${byteLimit - 1}')
        ..set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        return null;
      }

      final bytes = <int>[];
      await for (final chunk in response) {
        final remaining = byteLimit - bytes.length;
        if (remaining <= 0) break;
        bytes.addAll(chunk.take(remaining));
        if (bytes.length >= byteLimit) break;
      }
      return _Sample(bytes, watch.elapsed);
    } finally {
      client.close(force: true);
      _clients.remove(client);
      probeClients.remove(client);
    }
  }

  int _effectivePort(Uri uri) {
    if (uri.hasPort) return uri.port;
    return uri.scheme == 'https' ? 443 : 80;
  }

  bool _sameOrigin(Uri a, Uri b) =>
      a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
      a.host.toLowerCase() == b.host.toLowerCase() &&
      _effectivePort(a) == _effectivePort(b);

  bool _isHlsManifest(List<int> bytes) {
    final text = latin1.decode(bytes);
    return text.startsWith('#EXTM3U') && text.contains('\n#EXT');
  }

  Uri? _firstHlsSegment(List<int> bytes, Uri playlistUri) {
    final text = latin1.decode(bytes);
    for (final line in text.split('\n')) {
      final value = line.trim();
      if (value.isEmpty || value.startsWith('#')) continue;
      final segment = playlistUri.resolve(value);
      if (!_validRequestUri(segment)) return null;
      if (!_sameOrigin(playlistUri, segment)) return null;
      // Do not walk from a master playlist into a media playlist. This probe
      // makes one request for the first segment listed by a media playlist.
      if (segment.path.toLowerCase().endsWith('.m3u8')) return null;
      return segment;
    }
    return null;
  }

  bool _isMediaSample(List<int> bytes) {
    if (bytes.length >= 8) {
      final boxType = String.fromCharCodes(bytes.sublist(4, 8));
      if (const {'ftyp', 'styp', 'moof'}.contains(boxType)) return true;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x1a &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xdf &&
        bytes[3] == 0xa3) {
      return true;
    }
    return bytes.length > 188 && bytes[0] == 0x47 && bytes[188] == 0x47;
  }

  double? _throughputMbps(_Sample sample) {
    if (sample.bytes.isEmpty || sample.elapsed.inMicroseconds <= 0) return null;
    // bytes * 8 / microseconds is numerically equal to decimal megabits/sec.
    return sample.bytes.length * 8 / sample.elapsed.inMicroseconds;
  }

  Future<_ProbeResult?> _probe(Uri uri) async {
    if (!_validRequestUri(uri)) return null;
    final clients = <HttpClient>{};
    var cancelled = false;

    Future<_ProbeResult?> sampleRoute() async {
      final first = await _fetch(uri, _manifestLimit, clients);
      if (first == null || _closed || cancelled) return null;

      if (_isMediaSample(first.bytes)) {
        final sample = await _fetch(uri, _sampleLimit, clients);
        final speed = sample != null && _isMediaSample(sample.bytes)
            ? _throughputMbps(sample)
            : null;
        return _ProbeResult(first.elapsed, speed);
      }

      if (!_isHlsManifest(first.bytes)) return null;
      final segmentUri = _firstHlsSegment(first.bytes, uri);
      if (segmentUri == null || _closed || cancelled) {
        // Preserve the existing latency result for recognizable playlists,
        // while leaving throughput absent if no first segment can be sampled.
        return _ProbeResult(first.elapsed, null);
      }

      final segment = await _fetch(segmentUri, _sampleLimit, clients);
      if (_closed) return null;
      final speed = segment != null && _isMediaSample(segment.bytes)
          ? _throughputMbps(segment)
          : null;
      return _ProbeResult(first.elapsed, speed);
    }

    try {
      return await sampleRoute().timeout(
        timeout,
        onTimeout: () {
          cancelled = true;
          return null;
        },
      );
    } catch (_) {
      return null;
    } finally {
      cancelled = true;
      for (final client in clients) {
        client.close(force: true);
      }
      _clients.removeAll(clients);
    }
  }

  Future<Map<int, Duration>> run(Map<int, Uri> routes) async {
    _speedsMbps.clear();
    if (_closed) return {};

    final queue = routes.entries.take(6).iterator;
    final results = <int, Duration>{};
    Future<void> worker() async {
      while (!_closed && queue.moveNext()) {
        final entry = queue.current;
        final result = await _probe(entry.value);
        if (!_closed && result != null) {
          results[entry.key] = result.elapsed;
          final speed = result.speedMbps;
          if (speed != null) _speedsMbps[entry.key] = speed;
        }
      }
    }

    await Future.wait([worker(), worker()]);
    return results;
  }
}

class _Sample {
  const _Sample(this.bytes, this.elapsed);

  final List<int> bytes;
  final Duration elapsed;
}

class _ProbeResult {
  const _ProbeResult(this.elapsed, this.speedMbps);

  final Duration elapsed;
  final double? speedMbps;
}
