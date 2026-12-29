import '../models/vod_item.dart';
import '../utils/episode_hint.dart';
import '../utils/media_type.dart';
import '../utils/title_cleaner.dart';

enum SubscriptionMatch { exact, candidate }

String subscriptionTitle(String title) => TitleCleaner.cleanTitle(title)
    .replaceFirst(
      RegExp(
        r'\s*(?:第[一二三四五六七八九十百零两\d]+季(?:第\d+集)?|\bSeason\s*\d+|\bS\d{1,2}(?:E\d+)?)\s*$',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

/// A translated search term is a lead, not proof of identity. Keep each
/// station's own ID for resolution, cloud credentials and watch history.
SubscriptionMatch? subscriptionMatch(
  VodItem origin,
  VodItem hit, {
  String? query,
}) {
  final series = isSeriesVod(origin);
  final other = isSeriesVod(hit);
  if (series != null && other != null && series != other) return null;
  final name = TitleCleaner.normalizeKey(subscriptionTitle(hit.title));
  if (name.isEmpty) return null;
  final same =
      name == TitleCleaner.normalizeKey(subscriptionTitle(origin.title));
  if (!same &&
      name != TitleCleaner.normalizeKey(subscriptionTitle(query ?? ''))) {
    return null;
  }
  final year = TitleCleaner.extractYear(origin.year);
  final hitYear = TitleCleaner.parse(hit.title, hit.year).year;
  final laterSeason =
      series == true && (episodeHint(hit.title).season ?? 1) > 1;
  if (year.isNotEmpty && hitYear.isNotEmpty && year != hitYear) {
    // A series start year and the release year of a later season can differ.
    if (!laterSeason || hitYear.compareTo(year) < 0) return null;
    return SubscriptionMatch.candidate;
  }
  return same && other == series && year.isNotEmpty && year == hitYear
      ? SubscriptionMatch.exact
      : SubscriptionMatch.candidate;
}
