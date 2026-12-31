import 'package:cupo_x/core/player/subtitle_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('foreign originals default to bilingual across videos', () {
    bool prefer(String lang, {String? title, String saved = 'zh-Hans'}) =>
        SubtitleSupport.preferBilingualForAudio(
          language: lang, title: title, savedPreference: saved,
        );
    for (final lang in ['eng', 'ja', 'kor', 'fr', 'deu']) {
      expect(prefer(lang), isTrue);
    }
    for (final lang in ['zh', 'zho', 'chi', 'cmn', 'yue']) {
      expect(prefer(lang, saved: ''), isFalse);
    }
    expect(prefer('und', title: 'English'), isTrue);
    expect(prefer('und'), isFalse);
    expect(prefer('und', saved: ''), isTrue);
    expect(prefer('zh', saved: 'bilingual'), isTrue);
  });

  const en = SubtitleTrackDescriptor(id: '2', language: 'eng');
  const zh = SubtitleTrackDescriptor(id: '8', language: 'chi', title: '简体中文');
  test('prefer full English and simplified Chinese over alternate tracks', () {
    expect(SubtitleSupport.bilingualPair(const [
      SubtitleTrackDescriptor(id: '1', language: 'eng', title: 'SDH'),
      SubtitleTrackDescriptor(id: '3', language: 'en', title: 'Forced'),
      SubtitleTrackDescriptor(id: '4', language: 'zho', title: '繁體'),
      SubtitleTrackDescriptor(id: '5', language: 'zho'),
      en, zh,
    ]), (english: '2', chinese: '8'));
  });
  test('require two distinct text tracks', () {
    for (final other in const [
      en,
      SubtitleTrackDescriptor(id: '2', language: 'zh'),
      SubtitleTrackDescriptor(id: '1', language: 'zh', isImage: true),
      SubtitleTrackDescriptor(id: 'auto', language: 'zh'),
      SubtitleTrackDescriptor(id: '4', language: 'zh', title: 'Forced'),
    ]) {
      expect(SubtitleSupport.bilingualPair([en, other]), isNull);
    }
  });
  test('support language names when tags are missing', () {
    expect(SubtitleSupport.bilingualPair(const [
      SubtitleTrackDescriptor(id: '7', title: 'English', language: 'und'),
      SubtitleTrackDescriptor(id: '8', title: '中文'),
    ]), (english: '7', chinese: '8'));
  });

  test('recognize common Chinese and English bilingual markers', () {
    for (final title in const [
      'Movie.Chs&Eng.srt',
      'Movie.CHT + ENG.srt',
      '简英',
      '繁体中文 英文',
      '中文/英语',
      'English and Chinese',
      '双语',
      '雙語',
      'Bilingual',
    ]) {
      expect(
        SubtitleSupport.isBilingualTrack(SubtitleTrackDescriptor(title: title)),
        isTrue,
        reason: title,
      );
    }
  });

  test('do not treat single language labels or substrings as bilingual', () {
    for (final title in const [
      'English',
      'eng',
      'chs',
      'Chinese',
      'Engagement',
      'CHS-ENGAGEMENT',
      'Chinese and Japanese',
    ]) {
      expect(
        SubtitleSupport.isBilingualTrack(SubtitleTrackDescriptor(title: title)),
        isFalse,
        reason: title,
      );
    }
  });

  test(
    'prefer an explicitly bilingual track and omit it from language pairs',
    () {
      const bilingual = SubtitleTrackDescriptor(
        id: '11',
        title: 'Movie.Chs&Eng.srt',
      );
      expect(
        SubtitleSupport.preferredBilingual(const [en, bilingual, zh]),
        '11',
      );
      expect(SubtitleSupport.bilingualPair(const [en, bilingual, zh]), (
        english: '2',
        chinese: '8',
      ));
      expect(SubtitleSupport.preferredBilingual(const [en, zh]), isNull);
    },
  );

  test(
    'rank matched bilingual sidecars first but keep episode mismatch rejection',
    () {
      final matched = SubtitleSupport.matchSiblingSubtitles(
        videoFileName: 'Series.S01E01.mkv',
        videoParentDir: '/Series',
        totalVideoCountInDir: 2,
        totalVideoCountInShare: 2,
        subtitles: const [
          ShareSubtitleCandidate(
            fileName: 'Series.S01E01.eng.srt',
            parentDir: '/Series',
          ),
          ShareSubtitleCandidate(
            fileName: 'Series.S01E01.zh-Hans.srt',
            parentDir: '/Series',
          ),
          ShareSubtitleCandidate(
            fileName: 'Series.S01E01.Bilingual.srt',
            parentDir: '/Series',
          ),
          ShareSubtitleCandidate(
            fileName: 'Series.S01E02.Chs&Eng.srt',
            parentDir: '/Series',
          ),
        ],
      );

      expect(matched.map((candidate) => candidate.fileName), [
        'Series.S01E01.Bilingual.srt',
        'Series.S01E01.zh-Hans.srt',
        'Series.S01E01.eng.srt',
      ]);
    },
  );
}
