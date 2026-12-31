import '../models/playback_models.dart';
import '../models/vod_item.dart';
import 'media_quality.dart';

bool originalVariant(StreamVariant v) =>
    !v.isTranscoded && (v.isOriginalDownload || v.label.contains('原画'));

int preferredVariant(List<StreamVariant> variants, String preferred) {
  final label = preferred.trim().toLowerCase();
  final explicit = variants.indexWhere(
    (v) => label.isNotEmpty && v.label.trim().toLowerCase() == label,
  );
  if (explicit >= 0) return explicit;
  var best = 0;
  for (var i = 1; i < variants.length; i++) {
    final candidate = variants[i];
    final current = variants[best];
    if (originalVariant(candidate) != originalVariant(current)) {
      if (originalVariant(candidate)) best = i;
    } else if (MediaQuality.parse(candidate.label).rank >
        MediaQuality.parse(current.label).rank) {
      best = i;
    }
  }
  return best;
}

bool needsQualityConsent(
  StreamVariant selected,
  String explicitLabel,
  MediaQuality expected,
) {
  if (explicitLabel.isNotEmpty && selected.label == explicitLabel) return false;
  if (selected.isTranscoded) return true;
  final height = MediaQuality.parse(selected.label).height;
  return height > 0 && height < expected.height;
}

final _episodeQualities = Expando<MediaQuality>();
MediaQuality fileQuality(PlayEpisode ep) => _episodeQualities[ep] ??=
    MediaQuality.parse(ep.panFileName.isEmpty ? ep.name : ep.panFileName);
MediaQuality episodeQuality(PlaySource route, int index) {
  if (index < 0 || index >= route.episodes.length) {
    return MediaQuality.parse('');
  }
  final file = fileQuality(route.episodes[index]);
  if (file.height > 0) return file;
  return routeQuality(route);
}

final _routeQualities = Expando<MediaQuality>();
MediaQuality routeQuality(PlaySource route) =>
    _routeQualities[route] ??= MediaQuality.parse(route.name);

bool sameTier(MediaQuality current, MediaQuality next) =>
    current.height > 0 &&
    current.height == next.height &&
    current.rank == next.rank;

int? recommendRoute(
  Map<int, Duration> times,
  Map<int, double> speeds,
  Map<int, MediaQuality> qualities,
) {
  final indices = times.keys
      .where((i) => qualities.containsKey(i) && speeds.containsKey(i))
      .toList();
  indices.sort((a, b) {
    final quality = qualities[b]!.rank.compareTo(qualities[a]!.rank);
    if (quality != 0) return quality;
    final speed = (speeds[b] ?? 0).compareTo(speeds[a] ?? 0);
    return speed != 0 ? speed : times[a]!.compareTo(times[b]!);
  });
  return indices.firstOrNull;
}
