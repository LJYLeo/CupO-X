import 'dart:async';
import 'dart:io';

import 'package:cupo_x/core/models/playback_models.dart';
import 'package:cupo_x/core/models/site_config.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/sources/cinemeta_service.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:cupo_x/ui/pages/detail_page.dart';
import 'package:cupo_x/ui/theme/cupo_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Manager extends SourceManager {
  _Manager({required super.storage});
  final requests = <String, Completer<VodItem>>{};
  @override
  List<SiteConfig> get sites => const [
    SiteConfig(
      key: 'a',
      name: 'CMS',
      type: SiteType.cmsJson,
      apiUrl: 'https://example.org',
    ),
  ];
  VodItem hit(String id, {String year = '2020'}) => VodItem(
    id: id,
    siteKey: 'a',
    siteName: 'CMS',
    title: 'Fixture',
    year: year,
    typeName: '电影',
    playSources: [
      PlaySource(
        name: 'line$id',
        episodes: [
          const PlayEpisode(name: '正片', url: 'https://example.org/video.mp4'),
        ],
      ),
    ],
  );
  @override
  Stream<SearchChunk> aggregateSearch(
    String keyword, {
    int concurrency = 4,
    List<SiteConfig>? sitesOverride,
  }) => Stream.value(
    SearchChunk(
      siteKey: 'a',
      siteName: 'CMS',
      isPanSite: false,
      items: [
        hit('1'),
        hit('2'),
        hit('2'),
        hit('3', year: '1990'),
      ],
    ),
  );
  @override
  Future<VodItem> loadDetail(VodItem item, {bool expandPanShares = true}) {
    return (requests[item.id] = Completer<VodItem>()).future;
  }
}

void main() {
  testWidgets(
    'Cinemeta matches without loading details and ignores stale responses',
    (t) async {
      SharedPreferences.setMockInitialValues({});
      final dir = Directory.systemTemp.createTempSync();
      final manager = _Manager(storage: StorageService(supportDirectory: dir));
      addTearDown(() {
        manager.dispose();
        dir.deleteSync(recursive: true);
      });
      await t.runAsync(manager.init);
      await t.pumpWidget(
        MaterialApp(
          theme: CupoTheme.build(),
          home: DetailPage(
            sourceManager: manager,
            initialItem: const VodItem(
              id: 'tt1234567',
              siteKey: CinemetaService.siteKey,
              siteName: 'Cinemeta',
              title: 'Fixture',
              year: '2020',
              typeName: '电影',
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Finder key(String k) => find.byKey(ValueKey(k));
      expect(key('subscription_a::2'), findsOneWidget);
      expect(key('subscription_a::3'), findsNothing);
      expect(manager.requests, isEmpty);
      for (final id in ['1', '2']) {
        final target = key('subscription_a::$id');
        await t.ensureVisible(target);
        await t.pump();
        await t.tap(target);
        await t.pump();
      }
      for (final id in ['2', '1']) {
        manager.requests[id]!.complete(
          manager.hit(id).copyWith(remarks: id == '2' ? '更新至02期' : '已完结'),
        );
        await t.pump();
      }
      await t.pumpAndSettle();
      expect(find.textContaining('line2'), findsOneWidget);
      expect(find.textContaining('line1'), findsNothing);
      expect(find.text('更新至第2期'), findsOneWidget);
      expect(find.text('已完结'), findsNothing);
      final torrentioSource = key('detail_source_torrentio');
      await t.ensureVisible(torrentioSource);
      await t.pump();
      await t.tap(torrentioSource);
      await t.pumpAndSettle();
      expect(find.text('BT 播放'), findsOneWidget);
      expect(find.text('更新至第2期'), findsNothing);
      expect(find.byKey(const ValueKey('detail_route_0')), findsNothing);
      expect(find.text('播放正片'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
