/// A subtitle cue with millisecond timestamps.
typedef TimedLine = ({int start, int end, String text});

const int _offsetLimitMs = 3000;
const int _offsetClusterMs = 350;
const int _overlapToleranceMs = 120;

/// Aligns ordered English and Chinese cues into bilingual display lines.
///
/// Chinese cues are shifted only when a small, consistent timestamp offset is
/// supported by multiple cues. Groups are built from a single anchor cue and
/// its direct overlaps, so an overlap chain cannot pull distant cues together.
List<TimedLine> alignBilingual(
  List<TimedLine> english,
  List<TimedLine> chinese,
) {
  final en = _suppressAdjacentDuplicates(_ordered(english));
  final zh = _suppressAdjacentDuplicates(_ordered(chinese));
  if (en.isEmpty && zh.isEmpty) return const [];

  final shift = _estimateChineseShift(en, zh);
  final shiftedZh = zh
      .map(
        (line) =>
            (start: line.start - shift, end: line.end - shift, text: line.text),
      )
      .toList(growable: false);

  // Monotonic matching over the rolling window. A single many-to-one match
  // must not steal the next sentence from a better pair of one-to-one matches.
  final n = en.length, m = shiftedZh.length;
  final scores = List.generate(n + 1, (_) => List.filled(m + 1, 0.0));
  final steps = List.generate(n + 1, (_) => List.filled(m + 1, (0, 0)));
  for (var i = n; i >= 0; i--) {
    for (var j = m; j >= 0; j--) {
      if (i == n && j == m) continue;
      var best = -1.0;
      void consider(int a, int b, double gain) {
        final value = gain + scores[i + a][j + b];
        if (value > best) {
          best = value;
          steps[i][j] = (a, b);
        }
      }

      if (i < n) consider(1, 0, 0);
      if (j < m) consider(0, 1, 0);
      if (i < n && j < m && _nearOverlap(en[i], shiftedZh[j])) {
        double gain(int a, int b) {
          final left = en[i].start, right = shiftedZh[j].start;
          final endLeft = en[i + a - 1].end,
              endRight = shiftedZh[j + b - 1].end;
          final span =
              (endLeft > endRight ? endLeft : endRight) -
              (left < right ? left : right);
          final mismatch = (left - right).abs() + (endLeft - endRight).abs();
          return a + b + 1 - mismatch / span;
        }

        consider(1, 1, gain(1, 1));
        for (var k = 2; k <= 4 && i + k <= n; k++) {
          if (!_nearOverlap(en[i + k - 1], shiftedZh[j])) break;
          consider(k, 1, gain(k, 1));
        }
        for (var k = 2; k <= 4 && j + k <= m; k++) {
          if (!_nearOverlap(en[i], shiftedZh[j + k - 1])) break;
          consider(1, k, gain(1, k));
        }
      }
      scores[i][j] = best;
    }
  }
  final aligned = <TimedLine>[];
  var i = 0, j = 0;
  while (i < n || j < m) {
    final (a, b) = steps[i][j];
    aligned.add(_combine(en.sublist(i, i + a), shiftedZh.sublist(j, j + b)));
    i += a;
    j += b;
  }
  aligned.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.end.compareTo(b.end);
  });
  return _suppressAdjacentDuplicates(aligned);
}

/// Parses SRT, WebVTT, or ASS/SSA text into millisecond-timed cues.
List<TimedLine> parseSubtitleText(String data) {
  final lines = data
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n');
  final cues = <TimedLine>[];

  for (var i = 0; i < lines.length; i++) {
    final trimmed = lines[i].trim();
    if (trimmed.isEmpty ||
        trimmed.toUpperCase() == 'WEBVTT' ||
        trimmed.startsWith('NOTE') ||
        trimmed.toUpperCase() == 'STYLE' ||
        trimmed.toUpperCase() == 'REGION') {
      continue;
    }

    if (trimmed.toLowerCase().startsWith('dialogue:')) {
      final cue = _parseAssDialogue(
        trimmed.substring(trimmed.indexOf(':') + 1),
      );
      if (cue != null) cues.add(cue);
      continue;
    }

    final timing = _timingLineRegex.firstMatch(trimmed);
    if (timing == null) continue;
    final start = _parseTimestamp(timing.group(1)!);
    final end = _parseTimestamp(timing.group(2)!);
    if (start == null || end == null || end <= start) continue;

    final textLines = <String>[];
    i++;
    while (i < lines.length && lines[i].trim().isNotEmpty) {
      textLines.add(lines[i]);
      i++;
    }
    final text = _cleanMarkup(textLines.join('\n')).trim();
    if (text.isNotEmpty) cues.add((start: start, end: end, text: text));
  }

  return _ordered(cues);
}

final RegExp _timingLineRegex = RegExp(
  r'^\s*(\d{1,}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})\s*-->\s*(\d{1,}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})',
);

final RegExp _assOverrideRegex = RegExp(r'\{[^}]*\}');
final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');

TimedLine? _parseAssDialogue(String body) {
  final fields = <String>[];
  var rest = body;
  for (var i = 0; i < 9; i++) {
    final comma = rest.indexOf(',');
    if (comma < 0) return null;
    fields.add(rest.substring(0, comma));
    rest = rest.substring(comma + 1);
  }
  fields.add(rest);
  final start = _parseTimestamp(fields[1].trim());
  final end = _parseTimestamp(fields[2].trim());
  if (start == null || end == null || end <= start) return null;
  final text = _cleanMarkup(fields[9])
      .replaceAll(r'\N', '\n')
      .replaceAll(r'\n', '\n')
      .replaceAll(r'\h', ' ')
      .trim();
  if (text.isEmpty) return null;
  return (start: start, end: end, text: text);
}

int? _parseTimestamp(String source) {
  final value = source.trim();
  final withHours = RegExp(r'^(\d+):(\d{1,2}):(\d{1,2})[,.](\d{1,3})$')
      .firstMatch(value);
  final withoutHours = RegExp(r'^(\d{1,2}):(\d{1,2})[,.](\d{1,3})$')
      .firstMatch(value);
  if (withHours != null) {
    final hours = int.parse(withHours.group(1)!);
    final minutes = int.parse(withHours.group(2)!);
    final seconds = int.parse(withHours.group(3)!);
    final millis = _fractionMillis(withHours.group(4)!);
    if (minutes >= 60 || seconds >= 60) return null;
    return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
  }
  if (withoutHours != null) {
    final minutes = int.parse(withoutHours.group(1)!);
    final seconds = int.parse(withoutHours.group(2)!);
    final millis = _fractionMillis(withoutHours.group(3)!);
    if (seconds >= 60) return null;
    return (minutes * 60 + seconds) * 1000 + millis;
  }
  return null;
}

int _fractionMillis(String fraction) => int.parse(fraction.padRight(3, '0'));

String _cleanMarkup(String value) => value
    .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
    .replaceAll(_assOverrideRegex, '')
    .replaceAll(_htmlTagRegex, '')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'");

int _estimateChineseShift(List<TimedLine> english, List<TimedLine> chinese) {
  if (english.length < 2 || chinese.length < 2) return 0;
  final alreadyOverlappingEnglish = <int>{};
  final alreadyOverlappingChinese = <int>{};
  for (var i = 0; i < english.length; i++) {
    for (var j = 0; j < chinese.length; j++) {
      if (_nearOverlap(english[i], chinese[j])) {
        alreadyOverlappingEnglish.add(i);
        alreadyOverlappingChinese.add(j);
      }
    }
  }
  if (alreadyOverlappingEnglish.length / english.length >= 0.5 &&
      alreadyOverlappingChinese.length / chinese.length >= 0.5) {
    return 0;
  }

  final differences = <_StartDifference>[];
  for (var i = 0; i < english.length; i++) {
    for (var j = 0; j < chinese.length; j++) {
      final difference = chinese[j].start - english[i].start;
      if (difference.abs() <= _offsetLimitMs) {
        differences.add(_StartDifference(i, j, difference));
      }
    }
  }
  if (differences.isEmpty) return 0;

  _OffsetCluster? best;
  for (final seed in differences) {
    final members = differences
        .where((item) => (item.delta - seed.delta).abs() <= _offsetClusterMs)
        .toList();
    final enIndexes = members.map((item) => item.englishIndex).toSet();
    final zhIndexes = members.map((item) => item.chineseIndex).toSet();
    if (enIndexes.length < 2 || zhIndexes.length < 2) continue;
    final englishRatio = enIndexes.length / english.length;
    final chineseRatio = zhIndexes.length / chinese.length;
    final minimumRatio = englishRatio < chineseRatio
        ? englishRatio
        : chineseRatio;
    if (minimumRatio < 0.3) continue;
    final deltas = members.map((item) => item.delta).toList()..sort();
    final median = _median(deltas);
    final deviations = deltas.map((delta) => (delta - median).abs()).toList()
      ..sort();
    final spread = _median(deviations);
    if (spread > _offsetClusterMs) continue;
    final candidate = _OffsetCluster(
      delta: median,
      englishSupport: enIndexes.length,
      chineseSupport: zhIndexes.length,
      pairSupport: members.length,
      spread: spread,
    );
    if (_isBetterOffset(candidate, best)) best = candidate;
  }
  return best?.delta ?? 0;
}

bool _isBetterOffset(_OffsetCluster candidate, _OffsetCluster? current) {
  if (current == null) return true;
  final candidateCoverage = candidate.englishSupport + candidate.chineseSupport;
  final currentCoverage = current.englishSupport + current.chineseSupport;
  if (candidateCoverage != currentCoverage) {
    return candidateCoverage > currentCoverage;
  }
  if (candidate.pairSupport != current.pairSupport) {
    return candidate.pairSupport > current.pairSupport;
  }
  if (candidate.spread != current.spread) {
    return candidate.spread < current.spread;
  }
  return candidate.delta.abs() < current.delta.abs();
}

int _median(List<int> values) {
  if (values.isEmpty) return 0;
  final middle = values.length ~/ 2;
  if (values.length.isOdd) return values[middle];
  return (values[middle - 1] + values[middle]) ~/ 2;
}

bool _nearOverlap(TimedLine a, TimedLine b) {
  final overlap =
      (a.end < b.end ? a.end : b.end) - (a.start > b.start ? a.start : b.start);
  if (overlap <= 0) return false;
  final shorterDuration = (a.end - a.start) < (b.end - b.start)
      ? a.end - a.start
      : b.end - b.start;
  return shorterDuration > 0 && overlap / shorterDuration >= 0.4;
}

TimedLine _combine(List<TimedLine> english, List<TimedLine> chinese) {
  final lines = [...english, ...chinese];
  final start = lines.map((line) => line.start).reduce((a, b) => a < b ? a : b);
  final end = lines.map((line) => line.end).reduce((a, b) => a > b ? a : b);
  final enText = _joinDistinctText(english);
  final zhText = _joinDistinctText(chinese);
  final text = enText.isEmpty
      ? zhText
      : zhText.isEmpty
      ? enText
      : '$enText\n$zhText';
  return (start: start, end: end, text: text);
}

String _joinDistinctText(List<TimedLine> lines) {
  final result = <String>[];
  for (final line in lines) {
    final text = line.text.trim();
    if (text.isEmpty) continue;
    if (result.isEmpty ||
        _normalizedText(result.last) != _normalizedText(text)) {
      result.add(text);
    }
  }
  return result.join('\n');
}

String _normalizedText(String text) =>
    text.trim().replaceAll(RegExp(r'\s+'), ' ');

List<TimedLine> _suppressAdjacentDuplicates(List<TimedLine> input) {
  if (input.length < 2) return input;
  final result = <TimedLine>[];
  for (final current in input) {
    if (result.isNotEmpty) {
      final previous = result.last;
      final gap = current.start - previous.end;
      if (_normalizedText(previous.text) == _normalizedText(current.text) &&
          gap <= _overlapToleranceMs) {
        result[result.length - 1] = (
          start: previous.start < current.start
              ? previous.start
              : current.start,
          end: previous.end > current.end ? previous.end : current.end,
          text: previous.text,
        );
        continue;
      }
    }
    result.add(current);
  }
  return result;
}

List<TimedLine> _ordered(List<TimedLine> lines) {
  final result = lines
      .where((line) => line.end > line.start && line.text.trim().isNotEmpty)
      .toList();
  result.sort((a, b) {
    final byStart = a.start.compareTo(b.start);
    return byStart != 0 ? byStart : a.end.compareTo(b.end);
  });
  return result;
}

class _StartDifference {
  const _StartDifference(this.englishIndex, this.chineseIndex, this.delta);

  final int englishIndex;
  final int chineseIndex;
  final int delta;
}

class _OffsetCluster {
  const _OffsetCluster({
    required this.delta,
    required this.englishSupport,
    required this.chineseSupport,
    required this.pairSupport,
    required this.spread,
  });

  final int delta;
  final int englishSupport;
  final int chineseSupport;
  final int pairSupport;
  final int spread;
}
