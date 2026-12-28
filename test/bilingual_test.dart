import 'package:cupo_x/core/player/subtitle_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
}
