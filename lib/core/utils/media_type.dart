import '../models/vod_item.dart';
import 'title_cleaner.dart';

final _numberedEpisode = RegExp(
  r'(?:(?:^|[^a-z0-9])(?:S\d{1,2}[ ._-]*E\d{1,4}|EP?\d{1,4})(?![a-z0-9])|第\s*\d{1,4}\s*[集话])',
  caseSensitive: false,
);
final _seriesType = RegExp(
  r'电视剧|剧集|连续剧|电视动画|迷你剧|短剧|国产剧|欧美剧|港剧|台剧|韩剧|日剧|美剧|英剧|泰剧|动画剧集|\b(?:series|tv)\b',
  caseSensitive: false,
);
final _movieType = RegExp(
  r'电影|(?:动作|喜剧|爱情|科幻|恐怖|剧情|战争|犯罪|悬疑|惊悚|灾难|冒险|历史|奇幻)片|\bmovie\b',
  caseSensitive: false,
);
final _episodeRemark = RegExp(r'(?:第|全|更新至?\s*第?)\s*\d+\s*集');

/// Explicit numbering identifies episodes even when a provider mislabels a
/// series. A route can have multiple movie editions, so its length is unused.
Iterable<String> numberedEpisodePrefixes(VodItem item) sync* {
  for (final source in item.playSources) {
    for (final episode in source.episodes) {
      for (final name in [episode.panFileName, episode.name]) {
        final marker = _numberedEpisode.firstMatch(name);
        if (marker != null) {
          yield name.substring(0, marker.start);
          break;
        }
      }
    }
  }
}

bool? isSeriesVod(VodItem item, {bool? hasNumberedEpisodes}) {
  if ((hasNumberedEpisodes ?? numberedEpisodePrefixes(item).isNotEmpty) ||
      _seriesType.hasMatch(item.typeName) ||
      _episodeRemark.hasMatch(item.remarks) ||
      TitleCleaner.parse(item.title).season.isNotEmpty) {
    return true;
  }
  if (_movieType.hasMatch(item.typeName)) return false;
  return null;
}
