import 'package:cupo_x/core/utils/episode_hint.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('episodeHint', () {
    test('reads season and episode from SxxExxx labels', () {
      expect(episodeHint('Show S02E03'), (season: 2, episode: 3));
      expect(episodeHint('Show_s0e1_bonus'), (season: 0, episode: 1));
    });

    test('reads explicit season labels', () {
      expect(episodeHint('Show S02'), (season: 2, episode: null));
      expect(episodeHint('Show Season 2'), (season: 2, episode: null));
      expect(episodeHint('动画 第三季'), (season: 3, episode: null));
      expect(episodeHint('动画 第十二季'), (season: 12, episode: null));
      expect(episodeHint('动画 第2季第3集'), (season: 2, episode: 3));
    });

    test('reads explicit episode labels', () {
      expect(episodeHint('Show EP03'), (season: null, episode: 3));
      expect(episodeHint('Show E03'), (season: null, episode: 3));
      expect(episodeHint('Show 第3集'), (season: null, episode: 3));
      expect(episodeHint('动画 第3话'), (season: null, episode: 3));
    });

    test('ignores movie years, quality numbers, and bare numbers', () {
      expect(episodeHint('Example Movie (2021) 1080p 4K'), (
        season: null,
        episode: null,
      ));
      expect(episodeHint('The 100'), (season: null, episode: null));
      expect(episodeHint('2024 2160p'), (season: null, episode: null));
    });
  });
}
