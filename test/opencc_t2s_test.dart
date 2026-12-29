import 'package:cupo_x/core/player/opencc_t2s.dart';
import 'package:cupo_x/core/player/subtitle_support.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const en = SubtitleTrackDescriptor(id: '1', language: 'eng');
  const traditional = SubtitleTrackDescriptor(
    id: '2',
    language: 'chi',
    title: 'Chinese (Traditional)',
    codec: 'subrip',
  );
  const simplified = SubtitleTrackDescriptor(
    id: '3',
    language: 'chi',
    title: 'Chinese (Simplified)',
  );
  test(
    'offline t2s preserves original, timing slots, phrases and Unicode',
    () async {
      final cc = await OpenCcT2s.shared;
      const lines = ['夏洛蒂，過來', '不要顯示'];
      expect(cc.cue(lines, bilingual: false), '夏洛蒂，过来');
      expect(lines.first, '夏洛蒂，過來');
      expect(cc.convert('乾坤一擲\n乾乾淨淨 🦉'), '乾坤一掷\n干干净净 🦉');
      expect(cc.convert('㑮'), '𫝈');
    },
  );
  test('only secondary cue changes in bilingual mode', () async {
    final cc = await OpenCcT2s.shared;
    expect(
      cc.cue(['English 過', '夏洛蒂，過來'], bilingual: true),
      'English 過\n夏洛蒂，过来',
    );
    expect(cc.cue(['', '過來'], bilingual: true), '过来');
    expect(cc.cue(['Hello', ''], bilingual: true), 'Hello');
    expect(cc.cue([], bilingual: true), '');
  });
  test('bilingual prefers native simplified then convertible text', () {
    const unknown = SubtitleTrackDescriptor(id: '4', language: 'chi');
    expect(
      SubtitleSupport.bilingualPair([en, unknown, traditional, simplified])
          ?.chinese,
      '3',
    );
    expect(
      SubtitleSupport.bilingualPair([en, unknown, traditional])?.chinese,
      '2',
    );
    expect(SubtitleSupport.canSimplify(traditional), isTrue);
    expect(SubtitleSupport.canSimplify(simplified), isFalse);
    expect(SubtitleSupport.canSimplify(unknown), isFalse);
    expect(
      SubtitleSupport.canSimplify(
        const SubtitleTrackDescriptor(
          language: 'zh-Hant',
          codec: 'hdmv_pgs_subtitle',
        ),
      ),
      isFalse,
    );
  });
}
