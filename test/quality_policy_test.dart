import 'dart:io';

import 'package:cupo_x/core/models/playback_models.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/player/media_quality.dart';
import 'package:cupo_x/core/player/quality_policy.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:cupo_x/ui/pages/player_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

const transcode = StreamVariant(
  label: '1080P 流畅',
  url: 'https://example.invalid/stream.m3u8',
  isTranscoded: true,
);
const original = StreamVariant(
  label: '原画',
  url: 'https://example.invalid/movie.mkv',
  isOriginalDownload: true,
);

class _Fixture extends SourceManager {
  _Fixture(StorageService storage, this.resolve) : super(storage: storage);
  final Future<PlayableStream> Function(String?) resolve;
  @override
  Future<PlayableStream> resolveEpisodeStream(
    PlayEpisode episode, {
    String? siteKey,
    String? playFlag,
  }) => resolve(playFlag);
}

Future<void> openFixture(
  WidgetTester tester,
  Future<PlayableStream> Function(String?) resolve,
) async {
  SharedPreferences.setMockInitialValues({});
  final dir = Directory.systemTemp.createTempSync('cupo-quality');
  final manager = _Fixture(StorageService(supportDirectory: dir), resolve);
  addTearDown(() {
    manager.dispose();
    dir.deleteSync(recursive: true);
  });
  await tester.runAsync(manager.init);
  await tester.pumpWidget(
    MaterialApp(
      home: PlayerPage.vod(
        sourceManager: manager,
        testDisableNativePlayer: true,
        vod: VodItem(
          id: 'movie',
          siteKey: 'fixture',
          siteName: 'fixture',
          title: 'Movie',
          playSources: [
            for (final name in ['A 4K', 'B 1080p', 'C', 'D 4K'])
              PlaySource(
                name: name,
                episodes: const [
                  PlayEpisode(
                    name: '正片',
                    url: 'https://example.invalid/movie.mkv',
                  ),
                ],
              ),
          ],
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  test('original precedes transcode, explicit manual choice wins', () {
    expect(preferredVariant([transcode, original], ''), 1);
    expect(preferredVariant([transcode, original], transcode.label), 0);
    expect(preferredVariant([transcode, original], 'missing'), 1);
  });
  test(
    'multiple originals prefer 4K and conflicting labels require consent',
    () {
      final low = original.copyWith(label: '1080P 原画');
      final high = original.copyWith(label: '4K 原画');
      expect(preferredVariant([low, high, transcode], ''), 1);
      final expected = MediaQuality.parse('Movie.UHD.Remux');
      expect(expected.height, 2160);
      expect(needsQualityConsent(low, '', expected), isTrue);
      expect(needsQualityConsent(low, low.label, expected), isFalse);
      expect(needsQualityConsent(high, '', expected), isFalse);
      expect(MediaQuality.parse('Movie.1080p.UHD.BluRay').height, 1080);
    },
  );
  test('recommend by quality first and throughput within a tier', () {
    expect(
      recommendRoute(
        {
          0: Duration.zero,
          1: const Duration(seconds: 1),
          2: const Duration(seconds: 2),
        },
        {0: 1000, 1: 25, 2: 35},
        {
          0: MediaQuality.parse('1080p'),
          1: MediaQuality.parse('2160p'),
          2: MediaQuality.parse('4K'),
        },
      ),
      2,
    );
    expect(
      sameTier(MediaQuality.parse('4K REMUX'), MediaQuality.parse('4K WEB-DL')),
      isFalse,
    );
    expect(sameTier(MediaQuality.parse(''), MediaQuality.parse('')), isFalse);
  });
  testWidgets(
    'failure skips lower and unknown routes and stops after equal tier',
    (tester) async {
      final tried = <String?>[];
      await openFixture(tester, (flag) async {
        tried.add(flag);
        throw Exception('offline');
      });
      expect(tried, ['A 4K', 'D 4K']);
      expect(find.byKey(const ValueKey('player_error_card')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('explicit confirmation opens the requested transcode', (
    tester,
  ) async {
    await openFixture(
      tester,
      (_) async =>
          PlayableStream(url: transcode.url, variants: const [transcode]),
    );
    await tester.tap(find.text('使用转码'));
    await tester.pumpAndSettle();
    expect(find.text('原画暂不可用'), findsNothing);
    expect(find.text(transcode.label), findsWidgets);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('transcode-only response needs explicit consent', (tester) async {
    await openFixture(
      tester,
      (_) async =>
          PlayableStream(url: transcode.url, variants: const [transcode]),
    );
    expect(find.text('原画暂不可用'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.textContaining('未播放转码资源'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
