import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/live_scanner_screen.dart';

void main() {
  test('camera permission codes are actionable without raw plugin errors', () {
    for (final code in ['CameraAccessDenied', 'CameraAccessDeniedWithoutPrompt',
      'CameraAccessRestricted', 'permission_denied']) {
      final failure = scannerCameraFailure(code);
      expect(failure.offerSettings, isTrue);
      expect(failure.message, isNot(contains(code)));
    }
    final failure = scannerCameraFailure('private path /device/example.jpg');
    expect(failure.offerSettings, isFalse);
    expect(failure.message, isNot(contains('/device/')));
    expect(failure.message, contains('Try again'));
  });

  testWidgets('denied camera offers explicit retry and settings on a small screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var retries = 0;
    var settings = 0;
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: Scaffold(backgroundColor: Colors.black, body: ScannerCameraStatus(
        message: scannerCameraFailure('CameraAccessDenied').message,
        waiting: false,
        onRetry: () => retries++,
        onOpenSettings: () => settings++,
      )),
    )));
    expect(tester.takeException(), isNull);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(retries, 0);
    expect(settings, 0);
    await tester.ensureVisible(find.text('Retry camera'));
    await tester.tap(find.text('Retry camera'));
    await tester.ensureVisible(find.text('Open device settings'));
    await tester.tap(find.text('Open device settings'));
    expect(retries, 1);
    expect(settings, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto capture stays accessible on a narrow large-text screen', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 360));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    bool automatic = true;
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(textScaler: TextScaler.linear(2)),
      child: Scaffold(backgroundColor: Colors.black, body: StatefulBuilder(
        builder: (context, setState) => ScannerAutoCaptureToggle(
          photoMode: false,
          value: automatic,
          onChanged: (value) => setState(() => automatic = value),
        ),
      )),
    )));
    expect(find.text('Auto'), findsOneWidget);
    expect(find.text('Capture when steady'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byType(Switch));
    await tester.pump();
    expect(automatic, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('original photo mode offers no automatic document capture control', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ScannerAutoCaptureToggle(
      photoMode: true,
      value: false,
      onChanged: (_) => fail('Photo mode cannot change auto capture'),
    ))));
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Auto'), findsNothing);
  });

  testWidgets('ordinary camera errors never ask for unrelated settings', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ScannerCameraStatus(
      message: scannerCameraFailure('camera_failed').message,
      waiting: false,
      onRetry: () {},
    ))));
    expect(find.text('Retry camera'), findsOneWidget);
    expect(find.text('Open device settings'), findsNothing);
  });

  testWidgets('starting camera shows progress and no premature retry', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ScannerCameraStatus(
      message: 'Starting camera…',
      waiting: true,
      onRetry: () {},
      onOpenSettings: () {},
    ))));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Starting camera…'), findsOneWidget);
    expect(find.text('Retry camera'), findsNothing);
    expect(find.text('Open device settings'), findsNothing);
  });
}
