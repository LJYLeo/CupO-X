import 'package:cupo_x/ui/widgets/bilingual_subtitles.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'paired captions remove duplicate lines and clear the control bar',
    (tester) async {
      Future<void> show(bool controls) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox.expand(
                child: BilingualCaption(
                  text: '你好\nHello\nHello\n你好',
                  scale: 1,
                  margin: 36,
                  controls: controls,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(false);
      final en = find.text('Hello'), zh = find.text('你好');
      expect(en, findsOneWidget);
      expect(zh, findsOneWidget);
      expect(tester.getBottomLeft(en).dy, lessThan(tester.getTopLeft(zh).dy));
      final lower = tester.getBottomLeft(zh).dy;
      expect(
        tester.widget<Text>(en).style!.fontSize,
        greaterThan(tester.widget<Text>(zh).style!.fontSize!),
      );
      expect(
        tester.widget<Text>(en).style!.color,
        isNot(tester.widget<Text>(zh).style!.color),
      );
      expect(
        tester.widget<Text>(en).style!.fontSize,
        closeTo(800 / 46 * .74, .01),
      );
      expect(tester.widget<Text>(zh).style!.color, const Color(0xFFFFD477));
      await show(true);
      expect(tester.getBottomLeft(zh).dy, lessThan(lower - 50));
    },
  );
}
