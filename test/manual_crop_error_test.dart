import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:pdfmate/manual_crop_screen.dart';

Future<void> _start(WidgetTester tester, Future<void> Function() action) async {
  // The widget opens an actual photo file and uses the engine image descriptor.
  await tester.runAsync(() async {
    await action();
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });
  await tester.pump();
}

Future<void> _waitFor(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 100 && finder.evaluate().isEmpty; i++) {
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pump();
  }
  expect(finder, findsOneWidget);
}

void _expectBlocked(WidgetTester tester) {
  expect(find.text('Retry'), findsOneWidget);
  expect(find.byType(CircularProgressIndicator), findsNothing);
  expect(
    tester.widget<TextButton>(find.widgetWithText(TextButton, 'Use')).onPressed,
    isNull,
  );
  expect(find.text('Full photo'), findsNothing);
  expect(find.text('Detect again'), findsNothing);
  expect(find.text('Enhance'), findsNothing);
}

void _expectAdjustable(WidgetTester tester) {
  expect(
    tester.widget<TextButton>(find.widgetWithText(TextButton, 'Use')).onPressed,
    isNotNull,
  );
  expect(find.text('Full photo'), findsOneWidget);
  expect(find.text('Detect again'), findsOneWidget);
  expect(find.text('Enhance'), findsOneWidget);
  expect(find.text('Retry'), findsNothing);
}

void main() {
  testWidgets('missing crop photo shows retry and disables adjustment actions', (
    tester,
  ) async {
    await _start(tester, () => tester.pumpWidget(
      const MaterialApp(
        home: ManualCropScreen(imagePath: '/nonexistent/pdfmate_crop.jpg'),
      ),
    ));
    await _waitFor(tester, find.text('Retry'));
    expect(find.textContaining('Could not prepare photo:'), findsOneWidget);
    _expectBlocked(tester);

    await _start(tester, () => tester.tap(find.text('Retry')));
    await _waitFor(tester, find.text('Retry'));
    _expectBlocked(tester);
  });

  testWidgets('usable photo remains adjustable after no-outline or detector failure', (
    tester,
  ) async {
    final tmp = Directory.systemTemp.createTempSync('pdfmate_crop_test_');
    try {
      final source = File('${tmp.path}/photo.jpg');
      source.writeAsBytesSync(img.encodeJpg(img.Image(width: 100, height: 140)));
      var detections = 0;
      await _start(tester, () => tester.pumpWidget(MaterialApp(
        home: ManualCropScreen(
          imagePath: source.path,
          detectCorners: (_) async {
            if (++detections == 1) return null;
            throw StateError('Detector unavailable');
          },
        ),
      )));
      final fallback = find.textContaining('No document outline found');
      await _waitFor(tester, fallback);
      _expectAdjustable(tester);
      expect(detections, 1);

      await _start(tester, () => tester.tap(find.text('Detect again')));
      await _waitFor(tester, fallback);
      expect(detections, 2);
      _expectAdjustable(tester);

      await tester.tap(find.text('Full photo'));
      await tester.pump();
      _expectAdjustable(tester);

      // A previously editable photo that disappears must not retain stale
      // geometry or allow a scan to proceed.
      source.deleteSync();
      await _start(tester, () => tester.tap(find.text('Detect again')));
      await _waitFor(tester, find.text('Retry'));
      expect(detections, 2);
      _expectBlocked(tester);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      tmp.deleteSync(recursive: true);
    }
  });
}
