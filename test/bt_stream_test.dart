import 'dart:io';
import 'dart:convert';

import 'package:cupo_x/core/player/bt_stream.dart';
import 'package:cupo_x/core/player/torrentio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:libtorrent_dart/libtorrent_dart.dart';

void main() {
  test(
    'local verified torrent serves ranges across piece boundaries',
    () async {
      final dir = Directory.systemTemp.createTempSync();
      final session = createSession();
      final stream = BtStream();
      final client = HttpClient()..findProxy = (_) => 'DIRECT';
      try {
        await File('${dir.path}/x.mp4').writeAsString('a' * 16384 + 'b' * 900);
        final handle = session.addTorrentData(
          torrentData: base64Decode(
            'ZDQ6aW5mb2Q2Omxlbmd0aGkxNzI4NGU0Om5hbWU1OngubXA0MTI6cGllY2UgbGVuZ3RoaTE2Mzg0ZTY6cGllY2VzNDA6Ev80e08n1p4fMo5vS1Vz42ZuEi8OiCHTcQUSnU3RrcXFQdWmINZqxGVl',
          ),
          savePath: dir.path,
        );
        for (var i = 0; i < 100 && !handle.havePiece(1); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(handle.havePiece(1), isTrue);
        // The second session starts with only a magnet and a loopback peer.
        const hash = '85ef3afd0baad3c2af7ee73cf50a229dd4c62d34';
        final source = TorrentSource(
          hash: hash,
          label: 'fixture',
          magnet:
              'magnet:?xt=urn:btih:$hash&x.pe=127.0.0.1:${session.listenPort}',
        );
        final cancelled = BtStream();
        await expectLater(
          cancelled
              .open(source, series: false, onBuffering: () => cancelled.close())
              .timeout(const Duration(seconds: 15)),
          throwsStateError,
        );
        await cancelled.close();
        var startedBuffering = false;
        final url = await stream
            .open(
              source,
              series: false,
              onBuffering: () => startedBuffering = true,
            )
            .timeout(const Duration(seconds: 15));
        expect(startedBuffering, isTrue);
        for (final (range, status, body) in [
          ('bytes=16382-16386', 206, 'aabbb'),
          ('bytes=-3', 206, 'bbb'),
          ('bytes=20000-', 416, ''),
        ]) {
          final req = await client.getUrl(Uri.parse(url));
          req.headers.set('range', range);
          final res = await req.close();
          expect(res.statusCode, status);
          expect(await utf8.decoder.bind(res).join(), body);
        }
      } finally {
        client.close(force: true);
        await stream.close();
        session.close();
        await dir.delete(recursive: true);
      }
    },
  );

  test('rotates a two-piece budget and verifies backward seeks', () async {
    final dir = Directory.systemTemp.createTempSync();
    final session = createSession();
    final stream = BtStream(cacheBytes: 10 * 1024 * 1024);
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final file = File('${dir.path}/y.mp4');
      for (var i = 0; i < 4; i++) {
        await file.writeAsBytes(List.filled(1048576, i), mode: FileMode.append);
      }
      final seed = session.addTorrentData(
        torrentData: base64Decode(
          'ZDQ6aW5mb2Q2Omxlbmd0aGk0MTk0MzA0ZTQ6bmFtZTU6eS5tcDQxMjpwaWVjZSBsZW5ndGhpMTA0ODU3NmU2OnBpZWNlczgwOjtx9D/zD0sVtc2F3Z6V68foTrWjWd2qAS7FYHIYj0kV1Nn2szUksxcxNONbcndaKNfnJC4HdwmvRcO56YQidmE2vfpqUjxlOjwVkHVQgwsLZWU=',
        ),
        savePath: dir.path,
      );
      for (var n = 0; n < 100 && !seed.havePiece(3); n++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(seed.havePiece(3), isTrue);
      const hash = '56535db6c258c9e9396ba88e88c98e53dfd59f41';
      final url = await stream.open(
        TorrentSource(
          hash: hash,
          label: 'roll',
          magnet:
              'magnet:?xt=urn:btih:$hash&x.pe=127.0.0.1:${session.listenPort}',
        ),
        series: false,
      );
      final root = Directory('${Directory.systemTemp.path}/cupox-bt-cache');
      final original = root.listSync().single.path;
      for (final i in [0, 3, 1]) {
        final start = i * 1048576;
        final request = await client.getUrl(Uri.parse(url));
        request.headers.set('range', 'bytes=$start-${start + 7}');
        final response = await request.close();
        expect(await response.expand((b) => b).toList(), List.filled(8, i));
        if (i == 3) expect(root.listSync().single.path, isNot(original));
      }
      await stream.close();
      expect(root.listSync(), isEmpty);
    } finally {
      client.close(force: true);
      await stream.close();
      session.close();
      await dir.delete(recursive: true);
    }
  });
}
