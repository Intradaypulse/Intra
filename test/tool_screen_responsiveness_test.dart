import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/advanced_merge_screen.dart';
import 'package:pdfmate/advanced_split_screen.dart';
import 'package:pdfmate/compression_screen.dart';
import 'package:pdfmate/ocr_screen.dart';
import 'package:pdfmate/page_organizer_screen.dart';
import 'package:pdfmate/pdf_service.dart';
import 'package:pdfmate/pdf_to_jpg_screen.dart';
import 'package:pdfmate/security_screen.dart';
import 'package:pdfmate/signature_placement_screen.dart';

void main() {
  late Directory root;
  late PdfService service;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('scanlumo_responsive_');
    final docs = await Directory('${root.path}/docs').create();
    final temp = await Directory('${root.path}/temp').create();
    service = PdfService(
      documentsDirectoryProvider: () async => docs,
      temporaryDirectoryProvider: () async => temp,
    );
  });
  tearDown(() async { await root.delete(recursive: true); });

  final screens = <String, Widget Function(PdfService)>{
    'merge': (s) => AdvancedMergeScreen(service: s),
    'split': (s) => AdvancedSplitScreen(service: s),
    'compression': (s) => CompressionScreen(service: s),
    'ocr': (s) => OcrScreen(service: s),
    'organize': (s) => PageOrganizerScreen(service: s),
    'jpg': (s) => PdfToJpgScreen(service: s),
    'security': (s) => SecurityScreen(service: s),
    'signature': (s) => SignaturePlacementScreen(service: s),
  };
  for (final screen in screens.entries) {
    for (final config in [(320.0, 640.0, 2.0), (390.0, 844.0, 1.0), (840.0, 1024.0, 1.0)]) {
      testWidgets('${screen.key} empty layout ${config.$1}dp, text ${config.$3}x', (tester) async {
        final size = Size(config.$1, config.$2);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(useMaterial3: true, brightness: Brightness.light),
          home: MediaQuery(data: MediaQueryData(size: size, textScaler: TextScaler.linear(config.$3)),
          child: screen.value(service)),
        ));
        await tester.pumpAndSettle();
        expect(find.byType(Scaffold), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
