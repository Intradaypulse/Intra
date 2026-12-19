import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/onboarding_screen.dart';

void main() {
  testWidgets('Skip locks finishing and reports failure before retry', (tester) async {
    final pending = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: OnboardingScreen(onFinished: () {
      calls++;
      return calls == 1 ? pending.future : Future<void>.value();
    })));
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Skip')).onPressed, isNull);
    expect(calls, 1);
    pending.completeError(StateError('disk failed'));
    await tester.pump();
    expect(find.text('Could not save onboarding. Please retry.'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(calls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('onboarding completes from Skip', (tester) async {
    var finished = false;

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          onFinished: () async => finished = true,
        ),
      ),
    );

    expect(find.text('Scan documents cleanly'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(finished, isTrue);
  });

  testWidgets('onboarding can advance through all pages', (tester) async {
    var finished = false;

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          onFinished: () async => finished = true,
        ),
      ),
    );

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Powerful PDF tools'), findsOneWidget);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Your files stay under your control'), findsOneWidget);

    await tester.tap(find.text('Start using ScanLumo'));
    await tester.pump();
    expect(finished, isTrue);
  });

  for (final size in [const Size(320, 400), const Size(640, 320)]) {
    testWidgets('first run remains scrollable and finishable at $size with 200% text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var finished = false;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2),
          ),
          child: OnboardingScreen(onFinished: () async => finished = true),
        )),
      ));

      for (var index = 0; index < 3; index++) {
        final scroller = find.byKey(ValueKey('onboarding-content-$index'));
        expect(scroller, findsOneWidget);
        await tester.drag(scroller, const Offset(0, -115));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final label = index == 2 ? 'Start using ScanLumo' : 'Continue';
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      expect(finished, isTrue);
    });
  }
}
