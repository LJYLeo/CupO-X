import 'dart:io';

import 'package:cupo_x/core/models/media_meta.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/player/route_probe.dart';
import 'package:cupo_x/core/sources/direct_routes.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

PlaySource route(List<String> names, [String site = 'a']) => PlaySource(
  name: 'HD',
  episodes: [
    for (final n in names)
      PlayEpisode(name: n, url: 'https://$site.example/$n.m3u8'),
  ],
);
VodItem item(String site) => VodItem(
  id: '1',
  siteKey: site,
  siteName: site,
  title: 'Sample',
  year: '2026',
  typeName: '电视剧',
  playSources: [
    route(['第1集', '第2集'], site),
  ],
);
void main() {
  test(
    'resume re-locates a missing backup without guessing another episode',
    () {
      final routes = [
        route(['第2集', '第1集']),
      ];
      expect(locateResume(routes, 3, 1, 'EP02'), (route: 0, episode: 0));
      expect(locateResume(routes, 0, 0, '第1集'), (route: 0, episode: 1));
      expect(locateResume(routes, 3, 1, '第3集'), isNull);
    },
  );
  test('group only confident direct matches and preserve available routes', () {
    final groups = DirectGroups();
    final a = item('a'), b = item('b');
    expect(groups.showCard(a), isTrue);
    expect(groups.showCard(b), isFalse);
    expect(groups.showCard(item('c').copyWith(year: '2025')), isTrue);
    expect(groups.showCard(item('d').copyWith(year: '')), isTrue);
    expect(groups.showCard(item('e').copyWith(title: 'Sample 第二季')), isTrue);
    expect(groups.showCard(item('f').copyWith(playSources: [])), isTrue);
    expect(groups.alternatives(a), [b]);
    final merged = withBackups(a, [b, b, item('d').copyWith(year: '2024')]);
    expect(merged.playSources.map((s) => s.name), ['HD', 'b · HD']);
    groups.clear();
    expect(groups.alternatives(a), isEmpty);
  });
  test(
    'episode matching rejects missing, ambiguous and different-season episodes',
    () {
      final a = route(['第1集', '第2集']);
      expect(correspondingEpisode(a, 1, route(['EP02', '01'])), 0);
      expect(correspondingEpisode(a, 1, route(['1', '3'])), isNull);
      expect(correspondingEpisode(a, 1, route(['2', '02'])), isNull);
      expect(matchEpisode('S01E02', route(['S02E02'])), isNull);
      expect(correspondingEpisode(route(['正片']), 0, route(['HD'])), 0);
      expect(correspondingEpisode(route(['正片']), 0, route(['预告'])), isNull);
    },
  );
  test('loopback range probes reject HTML and limit work', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var count = 0, active = 0, peak = 0;
    server.listen((req) async {
      count++;
      active++;
      if (active > peak) peak = active;
      expect(
        req.headers.value('range'),
        req.uri.path == '/file.ts' ? 'bytes=0-65535' : 'bytes=0-4095',
      );
      await Future<void>.delayed(const Duration(milliseconds: 15));
      req.response.write(
        req.uri.path == '/0'
            ? '<html>invalid</html>'
            : '#EXTM3U\n#EXTINF:4,\nfile.ts',
      );
      active--;
      await req.response.close();
    });
    final probe = RouteProbe();
    final urls = {
      for (var i = 0; i < 10; i++)
        i: Uri.parse('http://127.0.0.1:${server.port}/$i'),
    };
    final results = await probe.run(urls);
    expect(count, 11); // Six manifests and the five valid first segments.
    expect(peak, lessThanOrEqualTo(2));
    expect(results.keys, unorderedEquals([1, 2, 3, 4, 5]));
    probe.close();
    expect(await probe.run(urls), isEmpty);
  });
  test(
    'concurrent metadata writes persist and clearing cannot resurrect entries',
    () async {
      final dir = await Directory.systemTemp.createTemp('cupo-meta-');
      addTearDown(() => dir.delete(recursive: true));
      final store = StorageService(supportDirectory: dir);
      final meta = MediaMeta(
        cleanTitle: 'sample',
        cachedAt: DateTime.now().millisecondsSinceEpoch,
      );
      await Future.wait([
        for (var i = 0; i < 12; i++) store.writeMediaMeta('$i', meta),
      ]);
      expect(
        await StorageService(supportDirectory: dir).getMediaMetaCacheCount(),
        12,
      );
      final write = store.writeMediaMeta('last', meta);
      await Future<void>.delayed(Duration.zero);
      await store.clearMediaMetaCache();
      await write;
      expect(
        await StorageService(supportDirectory: dir).getMediaMetaCacheCount(),
        0,
      );
    },
  );
}
