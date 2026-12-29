import 'package:flutter/services.dart';

/// OpenCC t2s dictionaries, longest phrase first, then individual characters.
/// Only rendered cues are converted. No subtitle files or track data are edited.
class OpenCcT2s {
  OpenCcT2s._();
  static final shared = load();
  final _words = <String, String>{};
  int _maxLength = 1;

  static Future<OpenCcT2s> load() async {
    final converter = OpenCcT2s._();
    for (final name in ['TSCharacters', 'TSPhrases']) {
      final data = await rootBundle.loadString('assets/opencc/$name.txt');
      for (final row in data.split('\n')) {
        if (row.isEmpty || row.startsWith('#')) continue;
        final columns = row.split('\t');
        final word = columns.first;
        converter._words[word] = columns[1].trim().split(' ').first;
        if (word.length > converter._maxLength) {
          converter._maxLength = word.length;
        }
      }
    }
    return converter;
  }

  String convert(String text) {
    final result = StringBuffer();
    for (var i = 0; i < text.length;) {
      var end = (i + _maxLength).clamp(i + 1, text.length);
      while (end > i + 1 && !_words.containsKey(text.substring(i, end))) {
        end--;
      }
      final word = text.substring(i, end);
      result.write(_words[word] ?? word);
      i = end;
    }
    return result.toString();
  }

  String cue(List<String> lines, {required bool bilingual}) {
    final chinese = bilingual ? 1 : 0;
    return [
      if (bilingual && lines.isNotEmpty) lines.first.trim(),
      if (lines.length > chinese) convert(lines[chinese].trim()),
    ].where((s) => s.isNotEmpty).join('\n');
  }
}
