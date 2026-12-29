import '../models/playback_models.dart';
import '../models/vod_item.dart';
import '../sources/cinemeta_service.dart';
import 'episode_hint.dart';

/// Use episode numbers, never playlist offsets (providers may reverse or skip episodes).
CinemetaEpisode? preferredEpisode(
  VodItem vod,
  Map<int, List<CinemetaEpisode>> aired,
  WatchHistoryItem? history,
) {
  if (aired.isEmpty) return null;
  final title = episodeHint(vod.title);
  final seasons = <int>{};
  final numbers = <int>{};
  for (final route in vod.playSources) {
    for (final file in route.episodes) {
      final hint = episodeHint('${file.panFileName} ${file.name}');
      if (hint.season != null) seasons.add(hint.season!);
      if (hint.episode != null) numbers.add(hint.episode!);
    }
  }
  final past = episodeHint(history?.episodeName ?? '');
  final season = title.season ?? seasons.singleOrNull ?? past.season;
  final options = aired[season] ?? aired.values.first;
  if (season != null && !aired.containsKey(season)) return options.first;
  final number =
      title.episode ??
      numbers.singleOrNull ??
      (past.season == null || past.season == options.first.season
          ? past.episode
          : null);
  return options.where((e) => e.episode == number).firstOrNull ?? options.first;
}
