import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:cupo_x/core/player/route_probe.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _mp4Sample(int size) {
  final bytes = Uint8List(size);
  bytes.setRange(4, 8, 'ftyp'.codeUnits);
  return bytes;
}

Uint8List _transportStreamSample(int size) {
  final bytes = Uint8List(size)..fillRange(0, size, 0x20);
  for (var index = 0; index < size; index += 188) {
    bytes[index] = 0x47;
  }
  return bytes;
}

Future<void> _replyWithRange(HttpRequest request, List<int> payload) async {
  final range = request.headers.value(HttpHeaders.rangeHeader);
  final requestedEnd = range == null
      ? payload.length - 1
      : int.parse(range.substring(range.indexOf('-') + 1));
  final end = requestedEnd < payload.length ? requestedEnd : payload.length - 1;
  final sample = payload.sublist(0, end + 1);
  request.response.statusCode = HttpStatus.partialContent;
  request.response.headers.set(
    HttpHeaders.contentRangeHeader,
    'bytes 0-$end/${payload.length}',
  );
  request.response.add(sample);
  await request.response.close();
}

void main() {
  test(
    'range media gets a bounded real sample throughput measurement',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final ranges = <String?>[];
      final payload = _mp4Sample(16 * 1024);
      server.listen((request) async {
        ranges.add(request.headers.value(HttpHeaders.rangeHeader));
        expect(request.headers.value('authorization'), isNull);
        expect(request.headers.value('cookie'), isNull);
        if (ranges.length == 2) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await _replyWithRange(request, payload);
      });

      final probe = RouteProbe();
      addTearDown(probe.close);
      final results = await probe.run({
        7: Uri.parse('http://127.0.0.1:${server.port}/movie.mp4'),
      });

      expect(results.keys, [7]);
      expect(ranges, ['bytes=0-4095', 'bytes=0-65535']);
      expect(probe.speedsMbps[7], isA<double>());
      expect(probe.speedsMbps[7], greaterThan(0));
    },
  );

  test('HLS throughput samples only the same-origin first segment', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final manifestRanges = <String?>[];
    final segmentRanges = <String?>[];
    final payload = _transportStreamSample(32 * 1024);
    server.listen((request) async {
      if (request.uri.path == '/playlist.m3u8') {
        manifestRanges.add(request.headers.value(HttpHeaders.rangeHeader));
        request.response.statusCode = HttpStatus.partialContent;
        request.response.write(
          '#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:4,\nsegment.ts\n#EXT-X-ENDLIST\n',
        );
        await request.response.close();
        return;
      }

      segmentRanges.add(request.headers.value(HttpHeaders.rangeHeader));
      expect(request.uri.query, isEmpty);
      expect(request.headers.value('authorization'), isNull);
      expect(request.headers.value('cookie'), isNull);
      await _replyWithRange(request, payload);
    });

    final probe = RouteProbe();
    addTearDown(probe.close);
    final results = await probe.run({
      3: Uri.parse(
        'http://127.0.0.1:${server.port}/playlist.m3u8?token=playlist-only',
      ),
    });

    expect(results.keys, [3]);
    expect(manifestRanges, ['bytes=0-4095']);
    expect(segmentRanges, ['bytes=0-65535']);
    expect(probe.speedsMbps[3], greaterThan(0));
  });

  test('cross-origin HLS segment is never requested', () async {
    final segmentServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => segmentServer.close(force: true));
    var segmentRequests = 0;
    segmentServer.listen((request) async {
      segmentRequests++;
      await _replyWithRange(request, _transportStreamSample(4096));
    });

    final playlistServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => playlistServer.close(force: true));
    playlistServer.listen((request) async {
      request.response.statusCode = HttpStatus.partialContent;
      request.response.write(
        '#EXTM3U\n#EXTINF:4,\n'
        'http://127.0.0.1:${segmentServer.port}/segment.ts\n',
      );
      await request.response.close();
    });

    final probe = RouteProbe();
    addTearDown(probe.close);
    final results = await probe.run({
      1: Uri.parse('http://127.0.0.1:${playlistServer.port}/index.m3u8'),
    });

    expect(results.keys, [1]);
    expect(segmentRequests, 0);
    expect(probe.speedsMbps, isEmpty);
  });

  test('request timeout returns promptly and leaves no speed result', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requestReceived = Completer<void>();
    server.listen((request) {
      if (!requestReceived.isCompleted) requestReceived.complete();
    });

    final probe = RouteProbe(timeout: const Duration(milliseconds: 50));
    addTearDown(probe.close);
    final watch = Stopwatch()..start();
    final run = probe.run({
      0: Uri.parse('http://127.0.0.1:${server.port}/stalled.mp4'),
    });
    await requestReceived.future.timeout(const Duration(seconds: 1));
    final results = await run.timeout(const Duration(seconds: 1));

    expect(results, isEmpty);
    expect(watch.elapsed, lessThan(const Duration(milliseconds: 500)));
    expect(probe.speedsMbps, isEmpty);
  });

  test('close cancels active requests', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final requestReceived = Completer<void>();
    server.listen((request) {
      if (!requestReceived.isCompleted) requestReceived.complete();
    });

    final probe = RouteProbe(timeout: const Duration(seconds: 2));
    final run = probe.run({
      9: Uri.parse('http://127.0.0.1:${server.port}/stalled.mp4'),
    });
    await requestReceived.future.timeout(const Duration(seconds: 1));
    probe.close();

    expect(await run.timeout(const Duration(seconds: 1)), isEmpty);
    expect(probe.speedsMbps, isEmpty);
  });
}
