import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/adaptive_action_pair.dart';
import 'package:pdfmate/pdf_user_error.dart';

void main() {
  test('user error copy excludes raw paths and preserves safe recovery', () {
    const fallback = 'Could not open PDF. Try again.';
    expect(friendlyPdfError(Exception('/private/secret.pdf'), fallback), fallback);
    expect(friendlyPdfError(FileSystemException('secret', '/secret.pdf', const OSError('space', 28)), fallback),
      'Not enough storage. Free some space and try again.');
    expect(friendlyPdfError(Exception('incorrect password: secret'), fallback),
      'The PDF password is incorrect. Check it and try again.');
  });

  for (final width in [320.0, 360.0, 600.0]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('paired actions fit ${width}px at ${scale}x', (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var tapped = 0;
        await tester.pumpWidget(MaterialApp(home: MediaQuery(
          data: MediaQueryData(size: Size(width, 800), textScaler: TextScaler.linear(scale)),
          child: Scaffold(body: Padding(
            padding: const EdgeInsets.all(16),
            child: AdaptiveActionPair(
              first: OutlinedButton.icon(onPressed: () => tapped++, icon: const Icon(Icons.copy), label: const Text('Extract text')),
              second: FilledButton.icon(onPressed: () => tapped++, icon: const Icon(Icons.search), label: const Text('Make searchable')),
            ),
          )),
        )));
        expect(tester.takeException(), isNull);
        await tester.tap(find.text('Extract text'));
        await tester.tap(find.text('Make searchable'));
        expect(tapped, 2);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
