/// Parsed quality tags from a media filename.
///
/// This class does not inspect the media itself. It only recognizes common
/// release-name tags, so missing tags stay unknown instead of being inferred
/// from unrelated numbers in the title.
final class MediaQuality {
  const MediaQuality._({
    required this.height,
    required this.format,
    required this.rank,
    required this.label,
  });

  /// The best recognized vertical resolution, or `0` when it is unknown.
  final int height;
  final String? format;

  /// A sortable score: resolution is compared first, then release format.
  final int rank;

  /// A compact summary of recognized quality tags, or an empty string.
  final String label;

  /// Parses common English and Chinese video release tags from [name].
  factory MediaQuality.parse(String name) {
    final lower = name.toLowerCase();
    final height = _parseHeight(lower);
    final format = _parseFormat(lower);
    final tags = <String>[];

    if (height > 0) tags.add('${height}p');
    if (format.label != null) tags.add(format.label!);

    if (_hasDolbyVision(lower)) tags.add('DV');
    final hdr = _parseHdr(lower);
    if (hdr != null) tags.add(hdr);

    final codec = _parseCodec(lower);
    if (codec != null) tags.add(codec);

    tags.addAll(_parseAudio(lower));

    return MediaQuality._(
      height: height,
      format: format.label,
      rank: height * 10 + format.rank,
      label: tags.toSet().join(' '),
    );
  }

  /// Estimates average file bitrate in decimal megabits per second.
  ///
  /// Returns `null` when size or duration is missing or non-positive.
  static double? estimatedMbps(int? bytes, Duration? duration) {
    if (bytes == null || bytes <= 0 || duration == null) return null;
    final microseconds = duration.inMicroseconds;
    if (microseconds <= 0) return null;

    final seconds = microseconds / Duration.microsecondsPerSecond;
    final mbps = bytes * 8.0 / seconds / 1_000_000;
    return mbps.isFinite ? mbps : null;
  }

  static int _parseHeight(String name) {
    var height = 0;

    // Explicit pixel dimensions are unambiguous and often appear without a p.
    final dimensions = RegExp(
      r'(?<![a-z0-9])\d{3,4}\s*[x×]\s*(\d{3,4})(?![a-z0-9])',
    );
    for (final match in dimensions.allMatches(name)) {
      final parsed = int.tryParse(match.group(1)!);
      if (parsed != null && _knownHeights.contains(parsed)) {
        if (parsed > height) height = parsed;
      }
    }

    final explicit = RegExp(
      r'(?<![a-z0-9])(?:4320|2160|1440|1080|720|576|480|360)[pi](?![a-z0-9])',
    );
    for (final match in explicit.allMatches(name)) {
      final parsed = int.tryParse(
        match.group(0)!.substring(0, match.group(0)!.length - 1),
      );
      if (parsed != null && parsed > height) height = parsed;
    }

    // A 1080p encode can name the UHD disc it was sourced from.
    if (height > 0) return height;
    if (_hasToken(name, r'uhd|ultra[ ._-]?hd')) height = 2160;
    final shorthand = RegExp(r'(?<![a-z0-9])(?:8k|4k|2k)(?![a-z0-9])');
    for (final match in shorthand.allMatches(name)) {
      final parsed = switch (match.group(0)) {
        '8k' => 4320,
        '4k' => 2160,
        '2k' => 1440,
        _ => 0,
      };
      if (parsed > height) height = parsed;
    }

    if (_hasToken(name, r'fhd|full[ ._-]?hd')) {
      if (1080 > height) height = 1080;
    }

    return height;
  }

  static const _knownHeights = <int>{
    360,
    480,
    576,
    720,
    1080,
    1440,
    2160,
    4320,
  };

  static _Format _parseFormat(String name) {
    if (_hasToken(name, r'remux') || name.contains('原盘')) {
      return const _Format('Remux', 3);
    }
    if (_hasToken(name, r'blu[ ._-]?ray|bd(?:25|50|rip)') ||
        name.contains('蓝光')) {
      return const _Format('BluRay', 2);
    }
    if (_hasToken(name, r'web[ ._-]?dl|web[ ._-]?rip')) {
      return const _Format('WEB-DL', 1);
    }
    return const _Format(null, 0);
  }

  static bool _hasDolbyVision(String name) =>
      _hasToken(name, r'dv|dolby[ ._-]?vision') || name.contains('杜比视界');

  static String? _parseHdr(String name) {
    if (_hasToken(name, r'hdr10(?:\+|plus)')) return 'HDR10+';
    if (_hasToken(name, r'hdr10(?![a-z0-9+])')) return 'HDR10';
    if (_hasToken(name, r'hdr')) return 'HDR';
    if (_hasToken(name, r'hlg')) return 'HLG';
    return null;
  }

  static String? _parseCodec(String name) {
    if (_hasToken(name, r'av1')) return 'AV1';
    if (_hasToken(name, r'hevc|x265|h[ ._-]?265')) return 'HEVC';
    if (_hasToken(name, r'avc|x264|h[ ._-]?264')) return 'AVC';
    return null;
  }

  static List<String> _parseAudio(String name) {
    final tags = <String>[];
    if (_hasToken(name, r'atmos') || name.contains('全景声')) tags.add('Atmos');
    if (_hasToken(name, r'true[ ._-]?hd')) tags.add('TrueHD');
    if (_hasToken(name, r'dts[ ._-]?(?:hd[ ._-]?ma|hdma|ma)')) {
      tags.add('DTS-HD MA');
    } else if (_hasToken(name, r'dts[ ._-]?hd')) {
      tags.add('DTS-HD');
    } else if (_hasToken(name, r'dts[ ._-]?x')) {
      tags.add('DTS:X');
    } else if (_hasToken(name, r'dts')) {
      tags.add('DTS');
    }
    if (_hasToken(name, r'eac3|ddp|dd\+')) tags.add('EAC3');
    if (_hasToken(name, r'ac3|dd(?!p|\+)')) tags.add('AC3');
    if (_hasToken(name, r'aac')) tags.add('AAC');
    if (_hasToken(name, r'flac')) tags.add('FLAC');
    if (_hasToken(name, r'lpcm')) tags.add('LPCM');
    return tags;
  }

  static final _tokens = <String, RegExp>{};
  static bool _hasToken(String name, String tokenPattern) =>
      (_tokens[tokenPattern] ??= RegExp(
        '(?<![a-z0-9])(?:$tokenPattern)(?![a-z0-9])',
      )).hasMatch(name);
}

final class _Format {
  const _Format(this.label, this.rank);

  final String? label;
  final int rank;
}
