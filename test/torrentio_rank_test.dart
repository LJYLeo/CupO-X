import 'package:cupo_x/core/player/torrentio.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('file resolution takes precedence over a conflicting release title', () {
    const source = TorrentSource(
      hash: 'id',
      label: 'Film 4K',
      fileName: 'Film.1080p.mkv',
      resolution: 2160,
      magnet: 'magnet:',
    );
    expect(source.quality.height, 1080);
  });
  test('prefers 4K, then trackers and seeders within the same tier', () async {
    final streams = [
      _stream(1, title: 'Film 1080p', name: 'Torrentio 👤 99'),
      _stream(2, title: 'Unclassified release'),
      _stream(3, title: 'Film 720p 👤 300', tracker: true),
      _stream(4, title: 'Film 1080p 👥 5', tracker: true),
      _stream(5, title: 'Film 4K'),
      _stream(6, title: 'Film 👤 5', name: 'Torrentio 1080p', tracker: true),
      _stream(7, title: 'Film 1080p 👤 25', tracker: true),
    ];
    final dio = _fixtureDio(streams);
    addTearDown(() => dio.close(force: true));

    final sources = await TorrentioService(dio: dio).streams('tt1234567');

    expect(sources, hasLength(streams.length));
    expect(sources[1].playbackMagnet, sources[1].magnet);
    expect(sources.last.playbackMagnet, contains('&tr='));
    final custom = await TorrentioService(dio: dio).streams(
      'tt1234567',
      manifest: 'https://torrentio.strem.fun/custom/manifest.json',
    );
    expect(custom.last.playbackMagnet, custom.last.magnet);
    expect(sources.map((source) => source.hash), [
      _hash(5), // 4K ahead of faster lower-resolution candidates.
      _hash(7),
      _hash(4),
      _hash(6),
      _hash(1),
      _hash(3),
      _hash(2), // Unknown resolution remains selectable.
    ]);
  });
}

Dio _fixtureDio(List<Map<String, dynamic>> streams) {
  final dio = Dio();
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (request, handler) {
        handler.resolve(
          Response<Map<String, dynamic>>(
            requestOptions: request,
            data: {'streams': streams},
          ),
        );
      },
    ),
  );
  return dio;
}

Map<String, dynamic> _stream(
  int id, {
  required String title,
  String name = 'Torrentio',
  bool tracker = false,
}) => {
  'infoHash': _hash(id),
  'title': title,
  'name': name,
  if (tracker) 'sources': ['tracker:udp://tracker.example:80/announce'],
};

String _hash(int id) => id.toRadixString(16).padLeft(40, '0');
