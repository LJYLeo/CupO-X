import 'package:cupo_x/core/player/subtitle_alignment.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('alignBilingual', () {
    test('aligns cues when both tracks already share a timeline', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 900, text: 'Hello'),
          (start: 1200, end: 2000, text: 'Goodbye'),
        ],
        const [
          (start: 100, end: 850, text: '你好'),
          (start: 1250, end: 1950, text: '再见'),
        ],
      );

      expect(aligned, const [
        (start: 0, end: 900, text: 'Hello\n你好'),
        (start: 1200, end: 2000, text: 'Goodbye\n再见'),
      ]);
    });

    test('applies a supported constant Chinese timestamp offset', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 700, text: 'First'),
          (start: 2000, end: 2700, text: 'Second'),
          (start: 4000, end: 4700, text: 'Third'),
        ],
        const [
          (start: 1000, end: 1700, text: '第一'),
          (start: 3000, end: 3700, text: '第二'),
          (start: 5000, end: 5700, text: '第三'),
        ],
      );

      expect(aligned, const [
        (start: 0, end: 700, text: 'First\n第一'),
        (start: 2000, end: 2700, text: 'Second\n第二'),
        (start: 4000, end: 4700, text: 'Third\n第三'),
      ]);
    });

    test('does not estimate an offset from a single cue pair', () {
      final aligned = alignBilingual(
        const [(start: 0, end: 500, text: 'Hello')],
        const [(start: 1000, end: 1500, text: '你好')],
      );

      expect(aligned, const [
        (start: 0, end: 500, text: 'Hello'),
        (start: 1000, end: 1500, text: '你好'),
      ]);
    });

    test('groups one English cue with multiple Chinese cues', () {
      final aligned = alignBilingual(
        const [(start: 0, end: 1800, text: 'I am glad to meet you.')],
        const [
          (start: 0, end: 600, text: '很高兴'),
          (start: 600, end: 1200, text: '认识'),
          (start: 1200, end: 1800, text: '你。'),
        ],
      );

      expect(aligned, const [
        (start: 0, end: 1800, text: 'I am glad to meet you.\n很高兴\n认识\n你。'),
      ]);
    });

    test('groups multiple English cues with one Chinese cue', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 700, text: 'I am glad'),
          (start: 700, end: 1400, text: 'to meet you.'),
        ],
        const [(start: 0, end: 1400, text: '很高兴认识你。')],
      );

      expect(aligned, const [
        (start: 0, end: 1400, text: 'I am glad\nto meet you.\n很高兴认识你。'),
      ]);
    });

    test('does not chain groups through an intermediate overlap', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 1000, text: 'First English'),
          (start: 900, end: 1900, text: 'Second English'),
        ],
        const [
          (start: 600, end: 1300, text: 'First Chinese'),
          (start: 1500, end: 2200, text: 'Second Chinese'),
        ],
      );

      expect(aligned.map((line) => line.text), const [
        'First English\nFirst Chinese',
        'Second English\nSecond Chinese',
      ]);
    });

    test('does not merge consecutive matches on a sub-100ms edge overlap', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 1000, text: 'First'),
          (start: 900, end: 1900, text: 'Second'),
        ],
        const [
          (start: 0, end: 1000, text: '第一'),
          (start: 900, end: 1900, text: '第二'),
        ],
      );

      expect(aligned, const [
        (start: 0, end: 1000, text: 'First\n第一'),
        (start: 900, end: 1900, text: 'Second\n第二'),
      ]);
    });

    test('keeps unmatched cues and suppresses adjacent duplicate cues', () {
      final aligned = alignBilingual(
        const [
          (start: 0, end: 500, text: 'Repeated'),
          (start: 500, end: 900, text: 'Repeated'),
          (start: 3000, end: 3500, text: 'Unmatched English'),
        ],
        const [
          (start: 0, end: 800, text: '重复'),
          (start: 5000, end: 5500, text: 'Unmatched Chinese'),
        ],
      );

      expect(aligned, const [
        (start: 0, end: 900, text: 'Repeated\n重复'),
        (start: 3000, end: 3500, text: 'Unmatched English'),
        (start: 5000, end: 5500, text: 'Unmatched Chinese'),
      ]);
    });
  });

  group('parseSubtitleText', () {
    test('parses SRT cues and strips inline markup', () {
      expect(
        parseSubtitleText('''
1
00:00:01,250 --> 00:00:03,500
<i>Hello</i> &amp; welcome

2
00:00:04,000 --> 00:00:05,000
Next line
'''),
        const [
          (start: 1250, end: 3500, text: 'Hello & welcome'),
          (start: 4000, end: 5000, text: 'Next line'),
        ],
      );
    });

    test('parses WebVTT cue settings and timestamps without hours', () {
      expect(
        parseSubtitleText('''
WEBVTT

intro
00:01.200 --> 00:02.500 align:start position:10%
<b>Welcome</b>
'''),
        const [(start: 1200, end: 2500, text: 'Welcome')],
      );
    });

    test('parses ASS dialogue while preserving commas in cue text', () {
      expect(
        parseSubtitleText('''
[Script Info]
Title: Example
[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:01.25,0:00:02.50,Default,,0,0,0,,{\\i1}Hello, there!\\N你好{\\i0}
'''),
        const [(start: 1250, end: 2500, text: 'Hello, there!\n你好')],
      );
    });
  });
}
