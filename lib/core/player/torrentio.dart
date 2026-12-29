import 'package:dio/dio.dart';

const defaultTorrentioManifest = 'https://torrentio.strem.fun/manifest.json';

class TorrentioService {
  TorrentioService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            ),
          );

  final Dio _dio;

  Future<List<TorrentSource>> streams(
    String imdbId, {
    String manifest = defaultTorrentioManifest,
    int? season,
    int? episode,
    CancelToken? cancelToken,
  }) async {
    final uri = torrentioUri(
      manifest,
      imdbId,
      season: season,
      episode: episode,
    );
    final response = await _dio.getUri<Map<String, dynamic>>(
      uri,
      cancelToken: cancelToken,
    );
    return TorrentSource.parse(response.data ?? {});
  }
}

class TorrentSource {
  const TorrentSource({
    required this.hash,
    required this.label,
    required this.magnet,
    this.fileIndex,
  });

  final String hash;
  final String label;
  final String magnet;
  final int? fileIndex;

  static List<TorrentSource> parse(Map<String, dynamic> json) {
    final streams = json['streams'];
    if (streams is! List) return const [];

    final result = <TorrentSource>[];
    for (final stream in streams) {
      if (stream is! Map) continue;

      final rawHash = stream['infoHash'];
      if (rawHash is! String ||
          !RegExp(r'^[a-fA-F0-9]{40}$').hasMatch(rawHash)) {
        continue;
      }

      final rawFileIndex = stream['fileIdx'];
      if (rawFileIndex != null && (rawFileIndex is! int || rawFileIndex < 0)) {
        continue;
      }
      final fileIndex = rawFileIndex as int?;

      final title = stream['title'];
      final name = stream['name'];
      final label = title is String && title.trim().isNotEmpty
          ? title.trim()
          : name is String && name.trim().isNotEmpty
          ? name.trim()
          : rawHash.toLowerCase();

      final trackers = <String>[];
      final sources = stream['sources'];
      if (sources is List) {
        for (final source in sources) {
          if (source is! String || !source.startsWith('tracker:')) continue;
          final tracker = source.substring('tracker:'.length);
          final trackerUri = Uri.tryParse(tracker);
          if (trackerUri == null ||
              !const {
                'udp',
                'http',
                'https',
              }.contains(trackerUri.scheme.toLowerCase()) ||
              trackerUri.host.isEmpty) {
            continue;
          }
          trackers.add(tracker);
        }
      }

      final magnetParts = <String>['xt=urn:btih:${rawHash.toLowerCase()}'];
      if (label.isNotEmpty) {
        magnetParts.add('dn=${Uri.encodeComponent(label)}');
      }
      for (final tracker in trackers) {
        magnetParts.add('tr=${Uri.encodeComponent(tracker)}');
      }
      if (fileIndex != null) magnetParts.add('so=$fileIndex');

      result.add(
        TorrentSource(
          hash: rawHash.toLowerCase(),
          label: label,
          magnet: 'magnet:?${magnetParts.join('&')}',
          fileIndex: fileIndex,
        ),
      );
    }
    return List.unmodifiable(result);
  }
}

Uri torrentioUri(String manifest, String imdb, {int? season, int? episode}) {
  late final Uri manifestUri;
  try {
    manifestUri = Uri.parse(manifest);
  } on FormatException {
    throw ArgumentError.value(
      manifest,
      'manifest',
      'Must be a Torrentio manifest URL.',
    );
  }

  if (manifestUri.scheme != 'https' ||
      manifestUri.host != 'torrentio.strem.fun' ||
      manifestUri.port != 443 ||
      manifestUri.userInfo.isNotEmpty ||
      manifestUri.hasQuery ||
      manifestUri.hasFragment ||
      !manifestUri.path.endsWith('/manifest.json')) {
    throw ArgumentError.value(
      manifest,
      'manifest',
      'Must be an HTTPS Torrentio manifest URL.',
    );
  }

  if (!RegExp(r'^tt[0-9]+$').hasMatch(imdb)) {
    throw ArgumentError.value(
      imdb,
      'imdb',
      'Must be an IMDb ID in tt123 format.',
    );
  }

  if ((season == null) != (episode == null) ||
      (season != null && season <= 0) ||
      (episode != null && episode <= 0)) {
    throw ArgumentError(
      'Season and episode must both be positive, or both be omitted.',
    );
  }

  final configPath = manifestUri.path.substring(
    0,
    manifestUri.path.length - '/manifest.json'.length,
  );
  final isSeries = season != null;
  final type = isSeries ? 'series' : 'movie';
  final id = isSeries ? '$imdb:$season:$episode' : imdb;
  return Uri.parse(
    'https://torrentio.strem.fun$configPath/stream/$type/$id.json',
  );
}
