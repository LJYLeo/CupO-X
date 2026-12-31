import 'dart:io';

import 'package:cupo_x/core/player/bt_stream.dart';
import 'package:cupo_x/core/player/torrentio.dart';
import 'package:cupo_x/core/sources/cinemeta_service.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:cupo_x/ui/pages/player_page.dart';
import 'package:cupo_x/ui/pages/torrentio_page.dart';
import 'package:cupo_x/ui/theme/cupo_theme.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestBtStream extends BtStream {
  _TestBtStream(this.events);

  final List<String> events;

  @override
  Future<String> open(
    TorrentSource source, {
    required bool series,
    void Function()? onBuffering,
  }) async {
    expect(series, isTrue);
    events.add('open ${source.label}');
    return 'http://127.0.0.1:56789/video.mp4';
  }

  @override
  Future<void> close() async {
    events.add('close');
  }
}

void main() {
  testWidgets(
    'Torrentio shows aired episodes and lets viewers pick a new source',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final directory = Directory.systemTemp.createTempSync(
        'cupox_episode_test_',
      );
      final storage = StorageService(supportDirectory: directory);
      final events = <String>[];
      final dio = Dio();
      final title = CinemetaTitle.fromJson({
        'id': 'tt1234567',
        'name': 'Fixture Series',
        'type': 'series',
      });
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final path = request.uri.path;
            final data = switch (path) {
              '/meta/series/tt1234567.json' => {
                'meta': {
                  'id': title.id,
                  'name': title.title,
                  'type': 'series',
                  'videos': [
                    {
                      'season': 1,
                      'episode': 1,
                      'released': '2000-01-01T00:00:00Z',
                    },
                    {'season': 1, 'episode': 2},
                    {
                      'season': 1,
                      'episode': 3,
                      'released': '2999-01-01T00:00:00Z',
                    },
                  ],
                },
              },
              '/stream/series/tt1234567:1:1.json' => {
                'streams': [_source('Pilot 1080p'), _source('Pilot 4K')],
              },
              '/stream/series/tt1234567:1:2.json' => {
                'streams': [
                  _source('Episode Two 4K'),
                  {
                    ..._source('Episode Two 1080p'),
                    'behaviorHints': {'filename': 'Fixture.S01E02.1080p.mkv'},
                  },
                ],
              },
              _ => <String, dynamic>{},
            };
            if (path.startsWith('/stream/')) {
              events.add(path.split(':').last.split('.').first);
            }
            handler.resolve(Response(requestOptions: request, data: data));
          },
        ),
      );
      final manager = SourceManager(
        storage: storage,
        cinemetaService: CinemetaService(dio: dio),
        torrentioService: TorrentioService(dio: dio),
      );
      addTearDown(() {
        manager.dispose();
        dio.close(force: true);
        directory.deleteSync(recursive: true);
      });
      await tester.runAsync(manager.init);
      await tester.pumpWidget(
        MaterialApp(
          theme: CupoTheme.build(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TorrentioSources(
                vod: title.toVodItem(),
                manager: manager,
                createBtStream: () => _TestBtStream(events),
                buildPlayer:
                    (vod, index, requestSource, changeSource, resumeMs) =>
                        PlayerPage.vod(
                          sourceManager: manager,
                          vod: vod,
                          initialEpisodeIndex: index,
                          onRequestEpisodeSource: requestSource,
                          initialPositionMs: resumeMs,
                          onChangePlaybackSource: changeSource,
                          testDisableNativePlayer: true,
                        ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('S01E01'), findsOneWidget);
      expect(find.text('S01E02'), findsOneWidget);
      expect(find.text('S01E03'), findsNothing);
      expect(events, isEmpty);

      await tester.tap(find.text('S01E01'));
      await tester.pumpAndSettle();
      expect(events, ['1', 'open Pilot 4K']);
      expect(find.byType(PlayerPage), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('player_osd_drawer_btn')));
      await tester.pumpAndSettle();
      expect(find.text('选集 · Torrentio（共 2 集）'), findsOneWidget);
      expect(find.text('S1E1'), findsOneWidget);
      expect(find.text('S1E2'), findsOneWidget);
      expect(find.text('S1E3'), findsNothing);

      await tester.tap(find.text('S1E2'));
      await tester.pumpAndSettle();
      expect(find.byType(PlayerPage), findsOneWidget);
      expect(events, [
        '1',
        'open Pilot 4K',
        'close',
        '2',
        'open Episode Two 4K',
      ]);

      await tester.tap(
        find.byKey(const ValueKey('player_osd_change_source_btn')),
      );
      await tester.pumpAndSettle();
      expect(find.text('S01E02 · 片源'), findsOneWidget);
      expect(find.textContaining('Fixture.S01E02.1080p.mkv'), findsOneWidget);
      await tester.tap(find.text('仅 4K 及以上 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Episode Two 1080p'), findsNothing);
      expect(find.text('Episode Two 4K'), findsOneWidget);
      await tester.tap(find.text('显示全部'));
      await tester.pumpAndSettle();
      PlayerPage.debugPlayback(
        tester.state(find.byType(PlayerPage)),
        position: const Duration(minutes: 25, seconds: 36),
      );
      await tester.tap(find.text('Episode Two 1080p'));
      await tester.pumpAndSettle();
      final player = tester.widget<PlayerPage>(find.byType(PlayerPage));
      expect(player.initialEpisodeIndex, 1);
      expect(player.initialPositionMs, 1536000);
      expect(events, [
        '1',
        'open Pilot 4K',
        'close',
        '2',
        'open Episode Two 4K',
        'close',
        'open Episode Two 1080p',
      ]);
      await tester.tap(find.byKey(const ValueKey('player_osd_drawer_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('S1E1'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<PlayerPage>(find.byType(PlayerPage)).initialPositionMs,
        0,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
}

Map<String, dynamic> _source(String label) => {
  'infoHash': '0123456789abcdef0123456789abcdef01234567',
  'title': label,
};
