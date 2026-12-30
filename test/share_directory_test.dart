import 'dart:io';

import 'package:cupo_x/core/cloud/pan_resolver.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:cupo_x/ui/pages/detail_page.dart';
import 'package:cupo_x/ui/pages/player_page.dart';
import 'package:cupo_x/ui/theme/cupo_theme.dart';
import 'package:cupo_x/ui/widgets/episode_picker_widgets.dart';
import 'package:cupo_x/ui/widgets/tv_focusable.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RetryPanResolver extends PanResolver {
  _RetryPanResolver(StorageService storage) : super(storage: storage);

  final requests = <String>[];

  @override
  Future<List<PlayEpisode>> expandShareEpisodes(
    PlayEpisode shareEpisode,
  ) async {
    requests.add(shareEpisode.url);
    if (requests.length <= 3 || !shareEpisode.url.endsWith('share-one')) {
      throw StateError('Fixture keeps initial shares unresolved.');
    }

    return const [
      PlayEpisode(
        name: 'Fixture 第2集.1080p.mkv',
        url: 'https://pan.quark.cn/s/fixture-share-one',
        panProvider: 'quark',
        panFid: 'file-fid-two',
        panFileName: 'Fixture Series - S01E02.mkv',
      ),
      PlayEpisode(
        name: 'Fixture_s1e1_1080p.mkv',
        url: 'https://pan.quark.cn/s/fixture-share-one',
        panProvider: 'quark',
        panFid: 'file-fid-one',
        panFileName: 'Fixture Series - S01E01.mkv',
        panFileSizeBytes: 9878424781,
      ),
    ];
  }
}

void main() {
  testWidgets(
    'cloud directories only show selectable episodes after video files are found',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync(
        'cupox_share_directory_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final manager = await tester.runAsync(() async {
        final storage = StorageService(supportDirectory: tempDir);
        await storage.init();
        await storage.setQuarkCookie('fixture-cookie=value');
        await storage.setDoubanScrapeEnabled(false);

        final panResolver = _RetryPanResolver(storage);
        final sourceManager = SourceManager(
          storage: storage,
          panResolver: panResolver,
        );
        await sourceManager.init();
        return (manager: sourceManager, panResolver: panResolver);
      });
      expect(manager, isNotNull);
      final initialized = manager!;
      final sourceManager = initialized.manager;
      final panResolver = initialized.panResolver;
      final item = VodItem(
        id: 'fixture-series',
        siteKey: 'fixture',
        siteName: '玩偶哥哥 4K',
        title: 'Fixture Series',
        year: '2024',
        typeName: '剧集',
        remarks: '更新至02集',
        playSources: [
          PlaySource(
            name: '夸克网盘',
            episodes: [
              for (final slug in ['one', 'two', 'three'])
                PlayEpisode(
                  name: '夸克分享',
                  url: 'https://pan.quark.cn/s/fixture-share-$slug',
                  panProvider: 'quark',
                ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: CupoTheme.build(),
          home: DetailPage(
            sourceManager: sourceManager,
            initialItem: item,
            choices: [
              item,
              item.copyWith(id: 'alt', title: 'Fixture Series（臻彩）'),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      final route = tester.widget<CupoFocusPill>(
        find.byKey(const ValueKey('detail_route_0')),
      );
      expect(route.label, contains('3 个目录'));
      expect(find.text('资源来源'), findsOneWidget);
      expect(find.text('播放线路'), findsOneWidget);
      expect(find.text('更新至第2集'), findsOneWidget);
      expect(
        tester.widget<CupoFocusPill>(find.byKey(ValueKey(item.vodKey))).label,
        '玩偶哥哥 4K',
      );
      expect(find.text('玩偶哥哥 4K · 臻彩'), findsOneWidget);
      expect(find.byKey(const ValueKey('detail_episode_tile_0')), findsNothing);
      expect(find.text('S01E01'), findsNothing);
      const urls = [
        'https://pan.quark.cn/s/fixture-share-one',
        'https://pan.quark.cn/s/fixture-share-two',
        'https://pan.quark.cn/s/fixture-share-three',
      ];
      expect(panResolver.requests, urls);

      final retry = find.byKey(const ValueKey('detail_read_directories'));
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();

      final expandedRoute = tester.widget<CupoFocusPill>(
        find.byKey(const ValueKey('detail_route_0')),
      );
      expect(expandedRoute.label, contains('2 个视频 · 2 个目录'));
      expect(find.text('更新至第2集'), findsOneWidget);
      final first = find.text('Fixture Series - S01E01.mkv');
      final second = find.text('Fixture Series - S01E02.mkv');
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      final firstTile = find.ancestor(
        of: first,
        matching: find.byType(EpisodeInteractiveTile),
      );
      final secondTile = find.ancestor(
        of: second,
        matching: find.byType(EpisodeInteractiveTile),
      );
      expect(firstTile, findsOneWidget);
      expect(secondTile, findsOneWidget);
      expect(
        find.descendant(of: firstTile, matching: find.text('9.2 GB')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: secondTile, matching: find.text('9.2 GB')),
        findsNothing,
      );
      expect(
        tester.getTopLeft(first).dx,
        lessThan(tester.getTopLeft(second).dx),
      );
      expect(find.byKey(const ValueKey('detail_episode_tile_2')), findsNothing);
      expect(find.byKey(const ValueKey('detail_episode_tile_3')), findsNothing);
      expect(panResolver.requests, [...urls, ...urls]);
      expect(find.byType(PlayerPage), findsNothing);

      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(panResolver.requests, [...urls, ...urls, urls[1], urls[2]]);
      expect(first, findsOneWidget);
      expect(second, findsOneWidget);
      expect(find.byType(PlayerPage), findsNothing);

      await tester.pumpWidget(const SizedBox());
      sourceManager.dispose();
    },
  );

  test('PlayEpisode persists pan file size and defaults older JSON to zero', () {
    const episode = PlayEpisode(
      name: 'Fixture_s1e1_1080p.mkv',
      url: 'https://pan.quark.cn/s/fixture-share-one',
      panProvider: 'quark',
      panFid: 'file-fid-one',
      panFileSizeBytes: 9878424781,
    );

    final copied = episode.copyWith();
    final restored = PlayEpisode.fromJson(copied.toJson());
    expect(restored.panFileSizeBytes, 9878424781);
    expect(
      PlayEpisode.fromJson({'name': 'Older fixture', 'url': 'fixture-url'})
          .panFileSizeBytes,
      0,
    );
  });
}
