/// Extracts explicit season and episode numbers from a title or label.
///
/// Bare numbers are intentionally ignored so movie years, resolutions, and
/// other numeric title fragments do not become episode hints.
({int? season, int? episode}) episodeHint(String text) {
  final combined = _seasonEpisodePattern.firstMatch(text);
  final season = combined == null
      ? _seasonNumber(text)
      : int.parse(combined.group(1)!);
  final episode = combined == null
      ? _episodeNumber(text)
      : _positiveNumber(combined.group(2), maximum: 999);

  return (season: season, episode: episode);
}

String formatSeasonEpisode(int season, int episode) =>
    'S${season.toString().padLeft(2, '0')}'
    'E${episode.toString().padLeft(2, '0')}';

final RegExp _seasonEpisodePattern = RegExp(
  r'(?:^|[^A-Za-z0-9])S\s*(\d{1,2})[ ._-]*E\s*(\d{1,3})(?![A-Za-z0-9])',
  caseSensitive: false,
);
final RegExp _shortSeasonPattern = RegExp(
  r'(?:^|[^A-Za-z0-9])S\s*(\d{1,2})(?![A-Za-z0-9])',
  caseSensitive: false,
);
final RegExp _namedSeasonPattern = RegExp(
  r'\bSeason\s*(\d{1,2})(?!\d)',
  caseSensitive: false,
);
final RegExp _chineseSeasonPattern = RegExp(r'第\s*([一二三四五六七八九十\d]+)\s*季');
final RegExp _episodePrefixPattern = RegExp(
  r'(?:^|[^A-Za-z0-9])EP?\s*(\d{1,3})(?![A-Za-z0-9])',
  caseSensitive: false,
);
final RegExp _chineseEpisodePattern = RegExp(r'第\s*(\d{1,3})\s*[集话]');

int? _seasonNumber(String text) {
  final shortSeason = _shortSeasonPattern.firstMatch(text);
  if (shortSeason != null) {
    return _positiveNumber(shortSeason.group(1), maximum: 99);
  }

  final namedSeason = _namedSeasonPattern.firstMatch(text);
  if (namedSeason != null) {
    return _positiveNumber(namedSeason.group(1), maximum: 99);
  }

  final chineseSeason = _chineseSeasonPattern.firstMatch(text);
  if (chineseSeason == null) return null;
  return _positiveInteger(
    _parseChineseNumber(chineseSeason.group(1)),
    maximum: 99,
  );
}

int? _episodeNumber(String text) {
  final prefixEpisode = _episodePrefixPattern.firstMatch(text);
  if (prefixEpisode != null) {
    return _positiveNumber(prefixEpisode.group(1), maximum: 999);
  }

  final chineseEpisode = _chineseEpisodePattern.firstMatch(text);
  if (chineseEpisode == null) return null;
  return _positiveNumber(chineseEpisode.group(1), maximum: 999);
}

int? _positiveNumber(String? value, {required int maximum}) {
  if (value == null) return null;
  final number = int.tryParse(value);
  return _positiveInteger(number, maximum: maximum);
}

int? _positiveInteger(int? number, {required int maximum}) {
  if (number == null || number < 1 || number > maximum) return null;
  return number;
}

int? _parseChineseNumber(String? value) {
  if (value == null || value.isEmpty) return null;
  final numeric = int.tryParse(value);
  if (numeric != null) return numeric;

  const digits = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  if (!value.contains('十')) return digits[value];

  final parts = value.split('十');
  if (parts.length > 2) return null;

  final tens = parts.first.isEmpty ? 1 : digits[parts.first];
  final units = parts.length == 1 || parts.last.isEmpty
      ? 0
      : digits[parts.last];
  if (tens == null || units == null) return null;
  return tens * 10 + units;
}
