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
    final data = response.data ?? {};
    final sources = TorrentSource.parse(
      data,
      publicDiscovery: manifest == defaultTorrentioManifest,
    );
    if (sources.length < 2) return sources;
    final hasTrackers = [for (final s in sources) s.magnet.contains('&tr=')];
    final ranked = sources.toList();
    final positionsByResolution = <int, List<int>>{};
    for (var index = 0; index < sources.length; index++) {
      final resolution = sources[index].resolution;
      if (resolution == null) continue;
      positionsByResolution.putIfAbsent(resolution, () => []).add(index);
    }

    for (final positions in positionsByResolution.values) {
      if (positions.length < 2) continue;

      final candidates = positions.toList()
        ..sort((left, right) {
          if (hasTrackers[left] != hasTrackers[right]) {
            return hasTrackers[left] ? -1 : 1;
          }

          final leftSeeders = sources[left].seeders;
          final rightSeeders = sources[right].seeders;
          if (leftSeeders != null && rightSeeders == null) return -1;
          if (leftSeeders == null && rightSeeders != null) return 1;
          if (leftSeeders != null && rightSeeders != null) {
            final seederCompare = rightSeeders.compareTo(leftSeeders);
            if (seederCompare != 0) return seederCompare;
          }
          return left.compareTo(right);
        });

      final sourcesInRankOrder = [
        for (final index in candidates) sources[index],
      ];
      for (var index = 0; index < positions.length; index++) {
        ranked[positions[index]] = sourcesInRankOrder[index];
      }
    }

    return List.unmodifiable(ranked);
  }
}

int? _torrentioResolution(Map stream) {
  final text = [
    stream['title'],
    stream['name'],
  ].whereType<String>().join('\n').toLowerCase();
  if (RegExp(r'\b(?:8k|4320p?)\b').hasMatch(text)) return 4320;
  if (RegExp(r'\b(?:4k|uhd|2160p?)\b').hasMatch(text)) return 2160;
  if (RegExp(r'\b(?:2k|1440p?)\b').hasMatch(text)) return 1440;
  if (RegExp(r'\b1080p?\b').hasMatch(text)) return 1080;
  if (RegExp(r'\b720p?\b').hasMatch(text)) return 720;
  if (RegExp(r'\b576p?\b').hasMatch(text)) return 576;
  if (RegExp(r'\b480p?\b').hasMatch(text)) return 480;
  if (RegExp(r'\b360p?\b').hasMatch(text)) return 360;
  return null;
}

int? _torrentioSeeders(Map stream) {
  final text = [stream['title'], stream['name']].whereType<String>().join('\n');
  final patterns = [
    RegExp(r'(?:👤|👥)\s*[:：]?\s*(\d[\d,]*)'),
    RegExp(r'\bseeders?\s*[:=]?\s*(\d[\d,]*)\b', caseSensitive: false),
    RegExp(r'\bseeds?\s*[:=]?\s*(\d[\d,]*)\b', caseSensitive: false),
    RegExp(r'\b(\d[\d,]*)\s*seeders?\b', caseSensitive: false),
  ];
  for (final pattern in patterns) {
    final match = pattern.firstMatch(text);
    if (match == null) continue;
    return int.tryParse(match.group(1)!.replaceAll(',', ''));
  }
  return null;
}

class TorrentSource {
  const TorrentSource({
    required this.hash,
    required this.label,
    required this.magnet,
    this.fileIndex,
    this.fileName,
    this.publicDiscovery = false,
    this.resolution,
    this.seeders,
  });

  final int? resolution;
  final int? seeders;
  final bool publicDiscovery;
  String get playbackMagnet {
    if (!publicDiscovery || magnet.contains('&tr=')) return magnet;
    return magnet +
        [
          'udp://tracker.opentrackr.org:1337/announce',
          'udp://open.stealth.si:80/announce',
          'udp://tracker.torrent.eu.org:451/announce',
        ].map((url) => '&tr=${Uri.encodeComponent(url)}').join();
  }

  final String hash;
  final String label;
  final String magnet;
  final int? fileIndex;
  final String? fileName;

  static List<TorrentSource> parse(
    Map<String, dynamic> json, {
    bool publicDiscovery = false,
  }) {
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
      final hints = stream['behaviorHints'];
      final rawFileName = hints is Map ? hints['filename'] : null;
      final fileName = rawFileName is String ? rawFileName.trim() : '';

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
          resolution: _torrentioResolution(stream),
          seeders: _torrentioSeeders(stream),
          publicDiscovery: publicDiscovery,
          hash: rawHash.toLowerCase(),
          label: label,
          magnet: 'magnet:?${magnetParts.join('&')}',
          fileIndex: fileIndex,
          fileName: fileName.isEmpty ? null : fileName,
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
