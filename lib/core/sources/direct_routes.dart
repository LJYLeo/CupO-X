import '../models/vod_item.dart';
import '../utils/media_type.dart';
import '../utils/episode_version_grouper.dart';
import '../utils/poster_url_sanitizer.dart';
import '../utils/title_cleaner.dart';

final _year = RegExp(r'^(19|20)\d\d$');

final _mediaPath = RegExp(r'\.(m3u8|mp4|mkv|ts|webm)$', caseSensitive: false);

bool directRoute(PlaySource route) =>
    route.episodes.isNotEmpty &&
    route.episodes.every((e) {
      final uri = Uri.tryParse(e.url);
      return !e.isPanLink &&
          uri != null &&
          uri.host.isNotEmpty &&
          (uri.scheme == 'https' || uri.scheme == 'http') &&
          _mediaPath.hasMatch(uri.path);
    });

/// Keep season and part markers. Unknown years and kinds stay separate.
String? directIdentity(VodItem item) {
  final title = TitleCleaner.cleanTitle(item.title)
      .toLowerCase()
      .replaceAll(RegExp(r'[·・\s]'), '');
  if (title.isEmpty || !_year.hasMatch(item.year.trim())) return null;
  final series = isSeriesVod(item);
  if (series == null) return null;
  return '$title|${item.year.trim()}|$series';
}

class DirectGroups {
  final _groups = <String, List<VodItem>>{};
  final _byVod = <String, List<VodItem>>{};
  void clear() {
    _groups.clear();
    _byVod.clear();
  }

  bool showCard(VodItem item, {bool allowDeferred = false}) {
    final id = directIdentity(item);
    if (id == null ||
        (!allowDeferred &&
            (item.playSources.isEmpty ||
                !item.playSources.every(directRoute)))) {
      return true;
    }
    final group = _groups.putIfAbsent(id, () => []);
    if (group.any((v) => v.vodKey == item.vodKey)) return false;
    group.add(item);
    _byVod[item.vodKey] = group;
    return group.length == 1;
  }

  bool contains(VodItem item) => _byVod.containsKey(item.vodKey);

  List<VodItem> alternatives(VodItem item) => [
    for (final v in _byVod[item.vodKey] ?? const <VodItem>[])
      if (v.vodKey != item.vodKey) v,
  ];
}

VodItem withBackups(VodItem primary, List<VodItem> others) {
  if (others.isEmpty) return primary;
  final id = directIdentity(primary);
  if (id == null) return primary;
  final routes = [...primary.playSources];
  final urls = routes
      .map((r) => r.episodes.map((e) => e.url).join('\n'))
      .toSet();
  for (final item in others) {
    if (directIdentity(item) != id) continue;
    for (final r in item.playSources) {
      if (directRoute(r) && urls.add(r.episodes.map((e) => e.url).join('\n'))) {
        routes.add(r.copyWith(name: '${item.siteName} · ${r.name}'));
      }
    }
  }
  return primary.copyWith(playSources: routes);
}

final _episode = RegExp(
  r'^(?:第\s*|ep?\s*)?(\d{1,4})\s*(?:集|话|期)?$',
  caseSensitive: false,
);
final _season = RegExp(r'^s(\d{1,2})[ ._-]*e(\d{1,4})$', caseSensitive: false);
String _episodeKey(String name) {
  final value = name.trim().toLowerCase();
  final pair = _season.firstMatch(value);
  if (pair != null) return 's${int.parse(pair[1]!)}e${int.parse(pair[2]!)}';
  final number = _episode.firstMatch(value);
  return number == null ? value : 'e${int.parse(number[1]!)}';
}

int? matchEpisode(String name, PlaySource target) {
  final key = _episodeKey(name);
  if (key.isEmpty) return null;
  int? found;
  for (var i = 0; i < target.episodes.length; i++) {
    if (_episodeKey(target.episodes[i].name) == key) {
      if (found != null) return null;
      found = i;
    }
  }
  return found;
}

int? correspondingEpisode(PlaySource current, int index, PlaySource target) {
  if (index < 0 || index >= current.episodes.length) return null;
  final name = current.episodes[index].name;
  final found = matchEpisode(name, target);
  if (found != null) return found;
  final movie = RegExp(
    r'^(正片|播放|HD|BD|高清|超清|蓝光|4K|[0-9]{3,4}P)$',
    caseSensitive: false,
  );
  if (current.episodes.length == 1 &&
      target.episodes.length == 1 &&
      movie.hasMatch(name.trim()) &&
      movie.hasMatch(target.episodes.first.name.trim())) {
    return 0;
  }
  return null;
}

/// Expanded shares can move between quality groups. Never resume a missing
/// episode by index alone after a regroup.
({int route, int episode})? locateVodResume(
  VodItem item, int route, int episode, String name,
) {
  final result = locateResume(item.playSources, route, episode, name);
  if (result != null || name.isEmpty) return result;
  final match = EpisodeVersionGrouper.locateEpisode(
    item, name, preferredRouteIndex: route,
  );
  if (match == null ||
      !item.playSources[match.routeIndex].episodes[match.episodeIndex].isExpandedPanFile) {
    return null;
  }
  return (route: match.routeIndex, episode: match.episodeIndex);
}

/// A search-only backup may be absent when reopening history from Home.
({int route, int episode})? locateResume(
  List<PlaySource> routes,
  int route,
  int episode,
  String name,
) {
  for (final i in [
    if (route >= 0 && route < routes.length) route,
    for (final i in routes.asMap().keys)
      if (i != route) i,
  ]) {
    final target = routes[i];
    if (i == route &&
        episode >= 0 &&
        episode < target.episodes.length &&
        (name.isEmpty || target.episodes[episode].name == name)) {
      return (route: i, episode: episode);
    }
    final matched = matchEpisode(name, target);
    if (matched != null) return (route: i, episode: matched);
  }
  return null;
}

/// Session cache for aggregate cards only. Never replace a site's own artwork.
class AggregatePosters {
  final _candidates = <String, Map<String, int>>{};
  final _blocked = <String>{};
  final _groups = <String>{};

  void markGroup(VodItem item) {
    final key = directIdentity(item);
    if (key != null && _groups.add(key) && _groups.length > 256) {
      _groups.remove(_groups.first);
    }
  }

  bool isGroup(VodItem item) => _groups.contains(directIdentity(item));

  void clear() {
    _candidates.clear();
    _groups.clear();
    _blocked.clear();
  }

  void beginSearch() {
    _blocked.clear();
    // Keep the best previous cover even if its site times out this time.
    for (final choices in _candidates.values) {
      final best = _best(choices);
      choices.removeWhere((url, _) => url != best);
    }
  }

  void add(VodItem item) => _offer(item, item.posterUrl, false);

  bool supply(VodItem item, String url) => _offer(item, url, true);

  bool _offer(VodItem item, String raw, bool matched) {
    final key = directIdentity(item);
    final url = PosterUrlSanitizer.sanitize(raw);
    if (key == null || url.isEmpty || _blocked.contains(url)) return false;
    final host = Uri.tryParse(url)?.host ?? '';
    bool from(String domain) => host == domain || host.endsWith('.$domain');
    final rank = matched
        ? 4
        : from('doubanio.com') || from('douban.com')
        ? 3
        : from('tmdb.org')
        ? 2
        : host.startsWith('gimg') && from('baidu.com')
        ? 0
        : 1;
    final choices = _candidates.remove(key) ?? <String, int>{};
    _candidates[key] = choices;
    if (_candidates.length > 256) _candidates.remove(_candidates.keys.first);
    if ((choices[url] ?? -1) >= rank) return false;
    choices[url] = rank;
    return true;
  }

  String _best(Map<String, int> choices) {
    var best = '';
    var rank = -1;
    for (final entry in choices.entries) {
      if (entry.value > rank ||
          (entry.value == rank && entry.key.compareTo(best) < 0)) {
        best = entry.key;
        rank = entry.value;
      }
    }
    return best;
  }

  String preferred(VodItem item) {
    final choices = _candidates[directIdentity(item)];
    if (choices != null && choices.isNotEmpty) return _best(choices);
    return _blocked.contains(item.posterUrl) ? '' : item.posterUrl;
  }

  bool reject(String url) {
    _blocked.add(url);
    var changed = false;
    for (final choices in _candidates.values) {
      if (choices.remove(url) != null) changed = true;
    }
    return changed;
  }
}
