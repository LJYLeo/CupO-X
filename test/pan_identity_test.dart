import 'package:cupo_x/core/models/site_config.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/sources/direct_routes.dart';
import 'package:cupo_x/core/sources/pan_site_engine.dart';
import 'package:cupo_x/core/utils/media_type.dart';
import 'package:flutter_test/flutter_test.dart';

const site = SiteConfig(
  key: 'pan',
  name: '测试',
  type: SiteType.panHtml,
  apiUrl: 'https://example.org',
);
String card(
  String id,
  String year,
  String kind,
  String edition,
  String director,
) =>
    '''
<div class="module-search-item">
<a class="video-serial" href="/voddetail/$id.html" title="哈利·波特与魔法石$edition">高清</a>
<div class="video-info-aux"><span class="video-tag-icon">$kind</span><a>$year</a>&nbsp;<a>英国</a></div>
<div class="video-info-items">导演：<div class="video-info-actor"><a>$director</a></div></div>
</div>''';

void main() {
  final engine = PanSiteEngine();
  test('same-title show editions group across and within sites without absorbing the movie', () {
    final hits = engine.parseSearchHtml(
      card('1', '2026', '玩偶剧集', '', '甲') +
          card('2', '2026', '臻彩视界', '（臻彩）', '甲') +
          card('3', '2001', '玩偶电影', '', '乙'),
      site,
    );
    final other = engine
        .parseSearchHtml(
          '''<div class="module-card-item"><div class="module-card-item-class">剧集</div>
 <a href="/detail/4.html" title="哈利波特与魔法石"></a>
 <div class="module-card-item-info"><div class="module-card-item-title">哈利波特与魔法石</div>
 <div class="module-info-item-content">2026<span>/</span>美国</div></div></div>''',
          site,
        )
        .single
        .copyWith(siteKey: 'other');
    expect(hits.map((v) => v.year), ['2026', '2026', '2001']);
    expect(hits.map((v) => isSeriesVod(v)), [true, true, false]);
    final groups = DirectGroups();
    expect(
      [...hits, other].map((v) => groups.showCard(v, allowDeferred: true)),
      [true, false, true, false],
    );
    expect(groups.alternatives(hits.first).map((v) => v.id), [
      '/voddetail/2.html',
      '/detail/4.html',
    ]);
    expect(groups.alternatives(hits.last), isEmpty);
    final index = SearchPosterIndex();
    final movie = index.add([hits.last]);
    index.add([hits.first.copyWith(posterUrl: 'https://example.org/show.jpg')]);
    expect(movie.first.posterUrl, isEmpty);
  });
  test('detail reads isolated year and category rather than relying on fallback metadata', () {
    final detail = engine.parseDetailHtml(
      '''<h1>同名</h1><div class="video-info-aux"><span class="video-tag-icon">玩偶剧集</span><a>2026</a><a>美国</a></div>''',
      site,
      '1',
    );
    expect(detail.year, '2026');
    expect(isSeriesVod(detail), isTrue);
  });
}
