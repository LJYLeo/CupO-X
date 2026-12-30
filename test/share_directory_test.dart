import 'dart:convert';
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

class _FixturePanResolver extends PanResolver {
  _FixturePanResolver(StorageService storage, this.expansions)
      : super(storage: storage);

  final Map<String, List<PlayEpisode>> expansions;
  final requests = <String>[];

  @override
  Future<List<PlayEpisode>> expandShareEpisodes(
    PlayEpisode shareEpisode,
  ) async {
    requests.add(shareEpisode.url);
    return expansions[shareEpisode.url] ?? const [];
  }
}

_FixturePanResolver _fixture(Map<String, List<PlayEpisode>> expansions) =>
    _FixturePanResolver(StorageService(), expansions);

PlayEpisode _quarkFile(String url, String fid, String fileName, int size) => PlayEpisode(
      name: fileName,
      url: url,
      panProvider: 'quark',
      panFid: fid,
      panFileName: fileName,
      panFileSizeBytes: size,
      panFileToken: 'token-$fid',
      panStoken: 'stoken-$fid',
    );

PlayEpisode _quarkShare(String slug) => PlayEpisode(
      name: '夸克分享',
      url: 'https://pan.quark.cn/s/$slug',
      panProvider: 'quark',
    );

void main() {
  test('Quark shares merge matching files and retain alternatives', () async {
    const firstUrl = 'https://pan.quark.cn/s/fixture-dedup-one';
    const secondUrl = 'https://pan.quark.cn/s/fixture-dedup-two';
    const unresolvedUrl = 'https://pan.quark.cn/s/fixture-dedup-unresolved';
    final fixture = _fixture({
      firstUrl: [
        _quarkFile(firstUrl, 'first-e01', 'Fixture S01E01.mkv', 9878424781),
        _quarkFile(firstUrl, 'first-e02', 'Fixture S01E02.mkv', 8878424781),
      ],
      secondUrl: [
        _quarkFile(secondUrl, 'second-e01', 'Fixture S01E01.mkv', 9878424781),
        _quarkFile(secondUrl, 'second-e02', 'Fixture S01E02.mkv', 8878424781),
      ],
      unresolvedUrl: const [],
    });
    final manager = SourceManager(storage: fixture.storage, panResolver: fixture);
    addTearDown(manager.dispose);

    final unresolvedDirectory = _quarkShare('fixture-dedup-unresolved');
    final expanded = await manager.expandPanRoute(
      PlaySource(
        name: 'Quark fixture',
        episodes: [
          _quarkShare('fixture-dedup-one'),
          _quarkShare('fixture-dedup-two'),
          unresolvedDirectory,
        ],
      ),
    );

    expect(fixture.requests, [firstUrl, secondUrl, unresolvedUrl]);
    expect(expanded.episodes, hasLength(3));
    final firstEpisode = expanded.episodes[0];
    final secondEpisode = expanded.episodes[1];
    expect(firstEpisode.panFileName, 'Fixture S01E01.mkv');
    expect(firstEpisode.panFid, 'first-e01');
    expect(firstEpisode.quarkAlternatives, hasLength(1));
    expect(firstEpisode.quarkAlternatives.single.panFid, 'second-e01');
    expect(firstEpisode.quarkAlternatives.single.url, secondUrl);
    expect(
      firstEpisode.quarkAlternatives.single.panFileToken,
      'token-second-e01',
    );
    expect(secondEpisode.panFileName, 'Fixture S01E02.mkv');
    expect(secondEpisode.panFid, 'first-e02');
    expect(secondEpisode.quarkAlternatives, hasLength(1));
    expect(secondEpisode.quarkAlternatives.single.panFid, 'second-e02');
    expect(expanded.episodes.last, same(unresolvedDirectory));

    final restored = PlaySource.fromJson(
      jsonDecode(jsonEncode(expanded.toJson())) as Map<String, dynamic>,
    );
    expect(restored.episodes, hasLength(3));
    expect(restored.episodes[0].panFid, 'first-e01');
    expect(restored.episodes[0].quarkAlternatives, hasLength(1));
    expect(restored.episodes[0].quarkAlternatives.single.panFid, 'second-e01');
    expect(
      restored.episodes[0].quarkAlternatives.single.panFileToken,
      'token-second-e01',
    );
    expect(restored.episodes[1].quarkAlternatives.single.panFid, 'second-e02');
    expect(restored.episodes.last.url, unresolvedUrl);
    expect(await manager.expandPanRoute(restored), same(restored));
    expect(fixture.requests.last, unresolvedUrl);
  });

  test('Quark dedup requires matching known metadata across shares', () async {
    const firstUrl = 'https://pan.quark.cn/s/fixture-guards-one';
    const secondUrl = 'https://pan.quark.cn/s/fixture-guards-two';
    const unresolvedUrl = 'https://pan.quark.cn/s/fixture-guards-unresolved';
    final fixture = _fixture({
      firstUrl: [
        _quarkFile(firstUrl, 'shared-fid', 'same-fid.mkv', 0),
        _quarkFile(firstUrl, 'first-bytes', 'different-bytes.mkv', 101),
        _quarkFile(firstUrl, 'first-name', 'first-name.mkv', 202),
        _quarkFile(firstUrl, 'first-unknown-size', 'unknown-size.mkv', 0),
        _quarkFile(firstUrl, 'same-share-one', 'same-share.mkv', 303),
        _quarkFile(firstUrl, 'same-share-two', 'same-share.mkv', 303),
      ],
      secondUrl: [
        _quarkFile(secondUrl, 'shared-fid', 'same-fid.mkv', 0),
        _quarkFile(secondUrl, 'second-bytes', 'different-bytes.mkv', 102),
        _quarkFile(secondUrl, 'second-name', 'second-name.mkv', 202),
        _quarkFile(secondUrl, 'second-unknown-size', 'unknown-size.mkv', 0),
      ],
      unresolvedUrl: const [],
    });
    final manager = SourceManager(storage: fixture.storage, panResolver: fixture);
    addTearDown(manager.dispose);

    final expanded = await manager.expandPanRoute(
      PlaySource(
        name: 'Quark guard fixture',
        episodes: [
          _quarkShare('fixture-guards-one'),
          _quarkShare('fixture-guards-two'),
          _quarkShare('fixture-guards-unresolved'),
        ],
      ),
    );

    expect(expanded.episodes, hasLength(10));
    final files = expanded.episodes
        .where((ep) => ep.isExpandedPanFile)
        .toList();
    expect(files, hasLength(9));
    final sameFid = files.where((ep) => ep.panFid == 'shared-fid').single;
    expect(sameFid.quarkAlternatives, hasLength(1));
    expect(sameFid.quarkAlternatives.single.panFid, 'shared-fid');
    expect(
      files.where((ep) => ep.panFileName == 'different-bytes.mkv'),
      hasLength(2),
    );
    expect(
      files.where((ep) => ep.panFileName.endsWith('-name.mkv')),
      hasLength(2),
    );
    expect(
      files.where((ep) => ep.panFileName == 'unknown-size.mkv'),
      hasLength(2),
    );
    expect(
      files.where((ep) => ep.panFileName == 'same-share.mkv'),
      hasLength(2),
    );
    expect(expanded.episodes.last.url, unresolvedUrl);
  });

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

  testWidgets(
    'detail progress follows the selected source without changing source labels',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final tempDir = Directory.systemTemp.createTempSync(
        'cupox_detail_progress_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final sourceManager = await tester.runAsync(() async {
        final storage = StorageService(supportDirectory: tempDir);
        await storage.init();
        await storage.setDoubanScrapeEnabled(false);
        final manager = SourceManager(
          storage: storage,
          panResolver: _FixturePanResolver(storage, const {}),
        );
        await manager.init();
        return manager;
      });
      expect(sourceManager, isNotNull);
      final manager = sourceManager!;
      addTearDown(manager.dispose);

      const route = PlaySource(
        name: 'Fixture Route',
        episodes: [
          PlayEpisode(
            name: 'Episode 1',
            url: 'https://fixture.invalid/episode-1',
          ),
        ],
      );
      const updating = VodItem(
        id: 'updating',
        siteKey: 'fixture',
        siteName: 'Fixture Feed',
        title: 'Fixture Series',
        year: '2024',
        remarks: '更新至02集',
        playSources: [route],
      );
      final complete30 = updating.copyWith(
        id: 'complete30',
        remarks: '全30集',
      );
      final complete = updating.copyWith(id: 'complete', remarks: '完结');
      final unknown = updating.copyWith(id: 'unknown', remarks: '');
      final choices = [updating, complete30, complete, unknown];
      var selected = updating;

      await tester.pumpWidget(
        MaterialApp(
          theme: CupoTheme.build(),
          home: StatefulBuilder(
            builder: (_, update) => DetailPage(
              key: ValueKey('page-${selected.vodKey}'),
              sourceManager: manager,
              initialItem: selected,
              choices: choices,
              onChoose: (hit) => update(() => selected = hit),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      void expectSourceLabelsHaveNoProgress() {
        for (final choice in choices) {
          final pill = tester.widget<CupoFocusPill>(
            find.byKey(ValueKey(choice.vodKey)),
          );
          expect(pill.label, isNot(contains('更新至')));
          expect(pill.label, isNot(contains('全30集')));
          expect(pill.label, isNot(contains('完结')));
        }
      }

      Future<void> choose(VodItem item) async {
        final target = find.byKey(ValueKey(item.vodKey));
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final yearPosition = tester.getTopLeft(find.text('2024'));
      final updatePosition = tester.getTopLeft(find.text('更新至第2集'));
      final sourcePosition = tester.getTopLeft(find.text('资源来源'));
      expect((yearPosition.dy - updatePosition.dy).abs(), lessThan(24));
      expect(updatePosition.dy, lessThan(sourcePosition.dy));
      expect(find.text('更新至第2集'), findsOneWidget);
      expectSourceLabelsHaveNoProgress();

      await choose(complete30);
      expect(find.text('已完结 · 全30集'), findsOneWidget);
      expect(find.text('更新至第2集'), findsNothing);
      expectSourceLabelsHaveNoProgress();

      await choose(complete);
      expect(find.text('已完结'), findsOneWidget);
      expect(find.text('已完结 · 全30集'), findsNothing);
      expectSourceLabelsHaveNoProgress();

      await choose(unknown);
      expect(find.text('已完结'), findsNothing);
      expect(find.text('已完结 · 全30集'), findsNothing);
      expect(find.text('更新至第2集'), findsNothing);
      expectSourceLabelsHaveNoProgress();

      await tester.pumpWidget(const SizedBox());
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
