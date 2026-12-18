import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/app_theme.dart';
import 'package:pdfmate/home_tools.dart';

void main() {
  for (final brightness in Brightness.values) {
    for (final width in [320.0, 360.0, 640.0, 1024.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('tool cards at ${width}px, ${scale}x, $brightness',
            (tester) async {
          tester.view.physicalSize = Size(width, 1000);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          var count = 0;
          await tester.pumpWidget(MaterialApp(
            theme: pdfMateTheme(brightness),
            home: MediaQuery(
              data: MediaQueryData(
                size: Size(width, 1000), textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: ResponsiveToolGrid(children: [
                    HomeToolCard(
                      icon: Icons.folder_open_rounded,
                      title: 'Organize pages',
                      subtitle: 'Reorder, rotate and delete PDF pages',
                      onTap: () => count++,
                    ),
                    const HomeToolCard(
                      icon: Icons.manage_search_rounded,
                      title: 'OCR PDF',
                      subtitle: 'Multilingual and searchable text',
                      onTap: null,
                    ),
                  ]),
                ),
              ),
            ),
          ));
          expect(tester.takeException(), isNull);
          expect(find.text('Reorder, rotate and delete PDF pages'), findsOneWidget);
          expect(find.text('Multilingual and searchable text'), findsOneWidget);
          final textFinder = find.text('Reorder, rotate and delete PDF pages');
          final textWidget = tester.widget<Text>(textFinder);
          expect(textWidget.maxLines, isNull);
          final size = tester.getSize(find.byType(HomeToolCard).first);
          expect(size.width, greaterThanOrEqualTo(48));
          expect(size.height, greaterThanOrEqualTo(48));
          await tester.tap(find.text('Organize pages'));
          await tester.pumpAndSettle();
          expect(count, 1);
          await tester.tap(find.text('OCR PDF'));
          await tester.pumpAndSettle();
          expect(count, 1);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }
}
