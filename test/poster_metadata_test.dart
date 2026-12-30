import 'package:cupo_x/ui/theme/cupo_theme.dart';
import 'package:cupo_x/ui/widgets/poster_card.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'PosterCard keeps metadata and pan badge clear at narrow widths',
    (tester) async {
      const cases = [
        (width: 176.0, remarks: '2013 · 剧集 · 全100集', mixed: true),
        (width: 125.0, remarks: '2020 · 已完结', mixed: false),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: CupoTheme.build(),
          home: Scaffold(
            body: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final item in cases)
                    PosterCard(
                      key: ValueKey(item.remarks),
                      title: '测试影片',
                      remarks: item.remarks,
                      isPanSource: true,
                      hasMixedSources: item.mixed,
                      width: item.width,
                    ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      for (final item in cases) {
        final cardFinder = find.byKey(ValueKey(item.remarks));
        final remarkFinder = find.descendant(
          of: cardFinder,
          matching: find.text(item.remarks),
        );
        final badgeFinder = find.descendant(
          of: cardFinder,
          matching: find.text(item.mixed ? '网盘 · 直连' : '网盘'),
        );

        expect(tester.getSize(cardFinder).width, item.width);
        expect(remarkFinder, findsOneWidget);
        expect(badgeFinder, findsOneWidget);
        expect(
          tester.renderObject<RenderParagraph>(remarkFinder).didExceedMaxLines,
          isFalse,
        );
        expect(
          tester.renderObject<RenderParagraph>(badgeFinder).didExceedMaxLines,
          isFalse,
        );

        final remarkRect = tester.getRect(remarkFinder);
        final badgeRect = tester.getRect(badgeFinder);
        final cardRect = tester.getRect(cardFinder);
        expect(remarkRect.overlaps(badgeRect), isFalse);
        expect(badgeRect.left, greaterThanOrEqualTo(cardRect.left));
        expect(badgeRect.right, lessThanOrEqualTo(cardRect.right));
        expect(badgeRect.bottom, lessThanOrEqualTo(cardRect.bottom));
      }

      expect(tester.takeException(), isNull);
    },
  );
}
