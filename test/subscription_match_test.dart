import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/models/playback_models.dart';
import 'package:cupo_x/core/sources/cinemeta_service.dart';
import 'package:cupo_x/core/sources/subscription_match.dart';
import 'package:cupo_x/core/utils/episode_selection.dart';
import 'package:flutter_test/flutter_test.dart';

VodItem entry(
  String title, {
  String year = '2022',
  String type = '电视剧',
  List<String> files = const [],
}) => VodItem(
  id: '42',
  siteKey: 'cms',
  siteName: 'CMS',
  title: title,
  typeName: type,
  year: year,
  playSources: [
    PlaySource(
      name: 'line',
      episodes: [for (final file in files) PlayEpisode(name: file, url: '')],
    ),
  ],
);
void main() {
  final origin = entry('Example');
  final aired = {
    for (final s in [1, 2])
      s: [
        for (final e in [1, 3, 26])
          CinemetaEpisode(season: s, episode: e, title: ''),
      ],
  };
  test('matches titles conservatively and excludes remakes and movies', () {
    expect(
      subscriptionMatch(origin, entry('Example (2022) 4K')),
      SubscriptionMatch.exact,
    );
    expect(subscriptionMatch(origin, entry('Example', type: '电影')), isNull);
    expect(subscriptionMatch(origin, entry('Example', year: '1989')), isNull);
    expect(subscriptionMatch(origin, entry('Example prequel')), isNull);
    expect(
      subscriptionMatch(origin, entry('Example 第二季', year: '2024')),
      SubscriptionMatch.candidate,
    );
    expect(
      subscriptionMatch(origin, entry('示例'), query: '示例'),
      SubscriptionMatch.candidate,
    );
    expect(
      subscriptionMatch(origin, entry('Example', year: '')),
      SubscriptionMatch.candidate,
    );
  });
  test(
    'season and episode belong to the explicit title or an unambiguous file',
    () {
      expect(
        preferredEpisode(entry('Example 第二季'), aired, null),
        aired[2]!.first,
      );
      expect(
        preferredEpisode(entry('Example S02E26'), aired, null),
        aired[2]!.last,
      );
      expect(
        preferredEpisode(
          entry('Example', files: ['show.S02E03.mp4']),
          aired,
          null,
        ),
        aired[2]![1],
      );
      expect(
        preferredEpisode(entry('Example 第二季第2集'), aired, null),
        aired[2]!.first,
      );
      expect(preferredEpisode(origin, {}, null), isNull);
    },
  );
  test('history fills missing episode only within the correct season', () {
    const history = WatchHistoryItem(
      vodKey: 'cms::42',
      siteKey: 'cms',
      siteName: 'CMS',
      vodId: '42',
      title: 'Example',
      episodeName: 'S02E03',
      updatedAt: 1,
    );
    expect(
      preferredEpisode(
        entry('Example', files: ['S02E26', 'S02E03']),
        aired,
        history,
      ),
      aired[2]![1],
    );
    expect(
      preferredEpisode(entry('Example 第一季'), aired, history),
      aired[1]!.first,
    );
  });
}
