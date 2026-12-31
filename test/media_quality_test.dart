import 'package:flutter_test/flutter_test.dart';
import 'package:cupo_x/core/player/media_quality.dart';

void main() {
  group('MediaQuality.parse', () {
    test('parses mixed Chinese and English release tags', () {
      final quality = MediaQuality.parse(
        '流浪地球2.2023.2160P.杜比视界.HDR10+.REMUX.HEVC.杜比全景声.TrueHD.mkv',
      );

      expect(quality.height, 2160);
      expect(quality.rank, 21603);
      expect(quality.label, '2160p Remux DV HDR10+ HEVC Atmos TrueHD');
    });

    test('parses BluRay, codec, and audio tags in a series filename', () {
      final quality = MediaQuality.parse(
        'Show.S02E03.1080p.Blu-ray.x265.DTS-HD.MA.mkv',
      );

      expect(quality.height, 1080);
      expect(quality.rank, 10802);
      expect(quality.label, '1080p BluRay HEVC DTS-HD MA');
    });

    test('parses WEB-DL and common resolution shorthand', () {
      final quality = MediaQuality.parse('动画.4K.WEB-DL.AV1.AAC.mkv');

      expect(quality.height, 2160);
      expect(quality.rank, 21601);
      expect(quality.label, '2160p WEB-DL AV1 AAC');
    });

    test(
      'parses Chinese BluRay tags without duplicating HDR or audio labels',
      () {
        final quality = MediaQuality.parse('某片.1080p.蓝光.HDR10+.H265.DDP.mkv');

        expect(quality.rank, 10802);
        expect(quality.label, '1080p BluRay HDR10+ HEVC EAC3');
      },
    );

    test('uses pixel dimensions and FHD without reading episode numbers', () {
      expect(MediaQuality.parse('Movie.1920x1080.x264.mkv').height, 1080);
      expect(MediaQuality.parse('Drama.S01E02.FHD.mkv').height, 1080);
      expect(MediaQuality.parse('Drama.S01E02.2024.mkv').height, 0);
    });

    test('orders resolution before release format, then format quality', () {
      final webDl1080 = MediaQuality.parse('Movie.1080p.WEB-DL.mkv');
      final bluray1080 = MediaQuality.parse('Movie.1080p.BluRay.mkv');
      final remux1080 = MediaQuality.parse('Movie.1080p.Remux.mkv');
      final remux720 = MediaQuality.parse('Movie.720p.Remux.mkv');

      expect(bluray1080.rank, greaterThan(webDl1080.rank));
      expect(remux1080.rank, greaterThan(bluray1080.rank));
      expect(remux1080.rank, greaterThan(remux720.rank));
    });

    test('leaves unrecognized filenames empty and unknown', () {
      final quality = MediaQuality.parse('Drama.S01E02.2024.mkv');

      expect(quality.height, 0);
      expect(quality.rank, 0);
      expect(quality.label, isEmpty);
    });

    test('does not treat HDRip as an HDR tag', () {
      final quality = MediaQuality.parse('Movie.720p.HDRip.x264.mkv');

      expect(quality.label, '720p AVC');
    });
  });

  group('MediaQuality.estimatedMbps', () {
    test('estimates decimal megabits per second', () {
      expect(
        MediaQuality.estimatedMbps(100_000_000, const Duration(seconds: 100)),
        8,
      );
    });

    test('returns null when size or duration is unavailable or invalid', () {
      expect(
        MediaQuality.estimatedMbps(null, const Duration(seconds: 1)),
        isNull,
      );
      expect(MediaQuality.estimatedMbps(1, null), isNull);
      expect(MediaQuality.estimatedMbps(0, const Duration(seconds: 1)), isNull);
      expect(MediaQuality.estimatedMbps(1, Duration.zero), isNull);
    });
  });
}
