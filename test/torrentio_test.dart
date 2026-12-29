import 'package:cupo_x/core/player/torrentio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('torrentioUri', () {
    test('builds movie URLs from a root manifest', () {
      expect(
        torrentioUri(
          'https://torrentio.strem.fun/manifest.json',
          'tt1234567',
        ).toString(),
        'https://torrentio.strem.fun/stream/movie/tt1234567.json',
      );
    });

    test('preserves a configured manifest path and builds series URLs', () {
      expect(
        torrentioUri(
          'https://torrentio.strem.fun/abc123/manifest.json',
          'tt1234567',
          season: 2,
          episode: 5,
        ).toString(),
        'https://torrentio.strem.fun/abc123/stream/series/tt1234567:2:5.json',
      );
    });

    test(
      'rejects non-Torrentio manifests, invalid IDs, and incomplete series IDs',
      () {
        expect(
          () => torrentioUri(
            'http://torrentio.strem.fun/manifest.json',
            'tt1234567',
          ),
          throwsArgumentError,
        );
        expect(
          () =>
              torrentioUri('https://other.example/manifest.json', 'tt1234567'),
          throwsArgumentError,
        );
        expect(
          () => torrentioUri(
            'https://torrentio.strem.fun/not-manifest.json',
            'tt1234567',
          ),
          throwsArgumentError,
        );
        expect(
          () => torrentioUri(
            'https://torrentio.strem.fun/manifest.json',
            'imdb123',
          ),
          throwsArgumentError,
        );
        expect(
          () => torrentioUri(
            'https://torrentio.strem.fun/manifest.json',
            'tt1234567',
            season: 1,
          ),
          throwsArgumentError,
        );
        expect(
          () => torrentioUri(
            'https://torrentio.strem.fun/manifest.json',
            'tt1234567',
            season: 0,
            episode: 1,
          ),
          throwsArgumentError,
        );
      },
    );
  });

  group('TorrentSource.parse', () {
    test('builds encoded magnets from valid streams and tracker sources', () {
      final sources = TorrentSource.parse({
        'streams': [
          {
            'infoHash': 'ABCDEF0123456789ABCDEF0123456789ABCDEF01',
            'title': 'Film & more',
            'name': 'Torrentio',
            'fileIdx': 3,
            'sources': [
              'tracker:udp://tracker.example:80/announce?x=1&y=2',
              'tracker:ftp://tracker.example/announce',
              'not-a-tracker',
            ],
          },
          {'infoHash': 'invalid'},
          {
            'infoHash': '1111111111111111111111111111111111111111',
            'fileIdx': -1,
          },
        ],
      });

      expect(sources, hasLength(1));
      expect(sources.single.hash, 'abcdef0123456789abcdef0123456789abcdef01');
      expect(sources.single.label, 'Film & more');
      expect(sources.single.fileIndex, 3);
      expect(
        sources.single.magnet,
        'magnet:?xt=urn:btih:abcdef0123456789abcdef0123456789abcdef01'
        '&dn=Film%20%26%20more'
        '&tr=udp%3A%2F%2Ftracker.example%3A80%2Fannounce%3Fx%3D1%26y%3D2'
        '&so=3',
      );
    });

    test(
      'uses a nonempty name when title is missing and tolerates absent streams',
      () {
        final sources = TorrentSource.parse({
          'streams': [
            {
              'infoHash': '1111111111111111111111111111111111111111',
              'name': 'Fallback label',
            },
          ],
        });

        expect(sources.single.label, 'Fallback label');
        expect(sources.single.fileIndex, isNull);
        expect(TorrentSource.parse({}), isEmpty);
      },
    );
  });
}
