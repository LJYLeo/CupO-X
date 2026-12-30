import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Measure time to a recognizable media prefix. No cookies, credentials,
/// playlist traversal or unbounded downloads.
class RouteProbe {
  final _clients = <HttpClient>{};
  bool _closed = false;

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close(force: true);
    }
  }

  Future<Duration?> _probe(Uri uri) async {
    if (_closed ||
        uri.userInfo.isNotEmpty ||
        !['http', 'https'].contains(uri.scheme)) {
      return null;
    }
    final client = HttpClient()..autoUncompress = false;
    _clients.add(client);
    final watch = Stopwatch()..start();
    Future<Duration?> read() async {
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-4095');
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final response = await request.close();
      if (![200, 206].contains(response.statusCode)) return null;
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk.take(4096 - bytes.length));
        if (bytes.length >= 512) break;
      }
      final prefix = latin1.decode(bytes);
      if (prefix.startsWith('#EXTM3U') && prefix.contains('\n#EXT') ||
          prefix.startsWith('ftyp', 4) ||
          prefix.startsWith('\x1a\x45\xdf\xa3') ||
          (bytes.length > 188 && bytes[0] == 71 && bytes[188] == 71)) {
        return watch.elapsed;
      }
      return null;
    }

    try {
      return await read().timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
      _clients.remove(client);
    }
  }

  Future<Map<int, Duration>> run(Map<int, Uri> routes) async {
    final queue = routes.entries.take(6).iterator;
    final results = <int, Duration>{};
    Future<void> worker() async {
      while (!_closed && queue.moveNext()) {
        final entry = queue.current;
        final elapsed = await _probe(entry.value);
        if (!_closed && elapsed != null) results[entry.key] = elapsed;
      }
    }

    await Future.wait([worker(), worker()]);
    return results;
  }
}
