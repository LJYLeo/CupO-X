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
}
