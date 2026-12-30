import 'dart:io' show Directory;

import 'package:cupo_x/core/metadata/media_meta_service.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:cupo_x/core/utils/http_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/sources/direct_routes.dart';
import 'package:flutter_test/flutter_test.dart';

VodItem posterItem({
  required String site,
  required String poster,
  String year = '2024',
  String type = '电影',
}) => VodItem(
  id: site,
  siteKey: site,
  siteName: site,
  title: 'Sample Title',
  posterUrl: poster,
  year: year,
  typeName: type,
);

class _PosterHttp extends HttpClient {
  final calls = <String>[];

  @override
  Future<dynamic> getJson(
    String url, {
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool mobileUa = false,
    bool allowComments = false,
    Duration? receiveTimeout,
  }) async {
    final path = Uri.parse(url).path;
    calls.add(path);
    Map<String, Object> hit(
      String kind,
      String title,
      String year,
      String id,
    ) => {
      'layout': 'subject',
      'target_type': kind,
      'target': {'id': id, 'title': title, 'year': year},
    };
    if (path.endsWith('/weixin')) {
      return {
        'items': [
          hit('movie', '中国通史', '2013', 'wrongKind'),
          hit('tv', '中国通史', '2020', 'wrongYear'),
          hit('tv', '博物馆里的中国通史', '2013', 'wrongTitle'),
          hit('tv', '中国通史', '2013', '123'),
        ],
      };
    }
    return {
      'title': '中国通史',
      'year': '2013',
      'cover_url': 'https://img3.doubanio.com/cover.jpg',
    };
  }
}

void main() {
  test(
    'exact Douban series poster is reused from disk and respects opt-out',
    () async {
      SharedPreferences.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync('cupox-cover-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final http = _PosterHttp();
      for (final enabled in [true, true, false]) {
        final storage = StorageService(supportDirectory: dir);
        await storage.init();
        await storage.setDoubanScrapeEnabled(enabled);
        final service = MediaMetaService(storage: storage, httpClient: http);
        expect(
          await service.aggregatePoster('中国通史', '2013', true),
          enabled ? 'https://img3.doubanio.com/cover.jpg' : '',
        );
      }
      expect(http.calls, [
        '/rexxar/api/v2/search/weixin',
        '/rexxar/api/v2/tv/123',
      ]);
    },
  );
  test('poster source priority is stable across reverse arrival order', () {
    const genericA = 'https://cdn-a.example/poster.jpg';
    const genericB = 'https://cdn-b.example/poster.jpg';
    const tmdb = 'https://image.tmdb.org/t/p/w500/tmdb.jpg';
    const douban =
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/db.jpg';

    final lowToHigh = AggregatePosters()
      ..add(posterItem(site: 'generic', poster: genericA))
      ..add(posterItem(site: 'tmdb', poster: tmdb))
      ..add(posterItem(site: 'douban', poster: douban));
    expect(lowToHigh.preferred(posterItem(site: 'query', poster: '')), douban);

    final highToLow = AggregatePosters()
      ..add(posterItem(site: 'douban', poster: douban))
      ..add(posterItem(site: 'tmdb', poster: tmdb))
      ..add(posterItem(site: 'generic', poster: genericA));
    expect(highToLow.preferred(posterItem(site: 'query', poster: '')), douban);

    final tied = AggregatePosters()
      ..add(posterItem(site: 'generic-a', poster: genericA))
      ..add(posterItem(site: 'generic-b', poster: genericB));
    expect(tied.preferred(posterItem(site: 'query', poster: '')), genericA);
  });

  test('rejecting the preferred poster falls back to the next source', () {
    const tmdb = 'https://image.tmdb.org/t/p/w500/tmdb.jpg';
    const douban =
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/db.jpg';
    final posters = AggregatePosters()
      ..add(posterItem(site: 'tmdb', poster: tmdb))
      ..add(posterItem(site: 'douban', poster: douban));

    expect(posters.preferred(posterItem(site: 'query', poster: '')), douban);
    expect(posters.reject(douban), isTrue);
    expect(posters.preferred(posterItem(site: 'query', poster: '')), tmdb);
  });

  test('an exact supplied Douban poster outranks an aggregated CDN poster', () {
    const cdn =
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/cdn.jpg';
    const exact =
        'https://img1.doubanio.com/view/photo/s_ratio_poster/public/exact.jpg';
    final item = posterItem(site: 'source', poster: cdn);
    final posters = AggregatePosters()..add(item);

    expect(posters.supply(item, exact), isTrue);
    expect(posters.preferred(item), exact);
    posters.markGroup(item);
    posters.beginSearch();
    posters.add(item);
    expect(posters.isGroup(item), isTrue);
    expect(posters.preferred(item), exact);
    expect(posters.reject(exact), isTrue);
    expect(posters.preferred(item), cdn);
  });

  test('posters stay separate by year and media type', () {
    const movie =
        'https://img3.doubanio.com/view/photo/s_ratio_poster/public/movie.jpg';
    const laterMovie = 'https://cdn.example/poster-2025.jpg';
    const series = 'https://image.tmdb.org/t/p/w500/series.jpg';
    final movie2024 = posterItem(
      site: 'movie-2024',
      poster: movie,
      year: '2024',
      type: '电影',
    );
    final movie2025 = posterItem(
      site: 'movie-2025',
      poster: laterMovie,
      year: '2025',
      type: '电影',
    );
    final series2024 = posterItem(
      site: 'series-2024',
      poster: series,
      year: '2024',
      type: '电视剧',
    );
    final posters = AggregatePosters()
      ..add(movie2024)
      ..add(movie2025)
      ..add(series2024);

    expect(posters.preferred(movie2024), movie);
    expect(posters.preferred(movie2025), laterMovie);
    expect(posters.preferred(series2024), series);
  });
}
