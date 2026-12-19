import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:pdfmate/ocr_page_preview_screen.dart';
import 'package:pdfmate/ocr_languages.dart';
import 'package:pdfmate/pdf_service.dart';

class _MixedPreviewService extends PdfService {
  @override
  Future<OcrPagePreview> recognizePage(
    File source,
    int pageIndex, {
    TextRecognitionScript? script,
    String? password,
    PdfOperationControl? control,
  }) async => OcrPagePreview(
    bytes: Uint8List.fromList(
      img.encodePng(img.Image(width: 200, height: 200)),
    ),
    width: 200,
    height: 200,
    script: TextRecognitionScript.devanagiri,
    text: RecognizedText(
      text: 'Hello नमस्ते',
      blocks: [
        TextBlock(
          text: 'Hello नमस्ते',
          boundingBox: const Rect.fromLTWH(10, 20, 170, 24),
          recognizedLanguages: ['en', 'hi'],
          cornerPoints: [],
          lines: [
            TextLine(
              text: 'Hello नमस्ते',
              boundingBox: const Rect.fromLTWH(10, 20, 170, 24),
              recognizedLanguages: ['en', 'hi'],
              cornerPoints: [],
              confidence: .9,
              angle: 0,
              elements: [
                TextElement(
                  text: 'Hello',
                  symbols: [],
                  boundingBox: const Rect.fromLTWH(10, 20, 70, 24),
                  recognizedLanguages: ['en'],
                  cornerPoints: [],
                  confidence: .9,
                  angle: 0,
                ),
                TextElement(
                  text: 'नमस्ते',
                  symbols: [],
                  boundingBox: const Rect.fromLTWH(100, 20, 80, 24),
                  recognizedLanguages: ['hi'],
                  cornerPoints: [],
                  confidence: .9,
                  angle: 0,
                ),
              ],
            ),
          ],
        ),
      ],
    ),
  );
}

class _AutoModelPreviewService extends PdfService {
  static const mixedText = 'English instructions नमस्ते संस्कृतम्';
  static const latinNoise = 'English instructions repeated throughout this page (ar) (aH) (4fP)';

  RecognizedText _page(String text) {
    const box = Rect.fromLTWH(10, 20, 180, 24);
    return RecognizedText(text: text, blocks: [
      TextBlock(
        text: text, boundingBox: box, recognizedLanguages: [],
        cornerPoints: [], lines: [
          TextLine(
            text: text, elements: [], boundingBox: box,
            recognizedLanguages: [], cornerPoints: [], confidence: .9, angle: 0,
          ),
        ],
      ),
    ]);
  }

  @override
  Future<OcrPagePreview> recognizePage(
    File source,
    int pageIndex, {
    TextRecognitionScript? script,
    String? password,
    PdfOperationControl? control,
  }) async {
    final output = OcrPageModelSelection();
    for (final model in script == null
        ? [TextRecognitionScript.latin, TextRecognitionScript.devanagiri]
        : [script]) {
      output.consider(model, _page(
        model == TextRecognitionScript.devanagiri ? mixedText : latinNoise,
      ));
    }
    final result = output.result;
    return OcrPagePreview(
      bytes: Uint8List.fromList(img.encodePng(img.Image(width: 200, height: 200))),
      width: 200, height: 200, text: result.text, script: result.script,
    );
  }
}

void main() {
  testWidgets(
    'paragraph selection and handles preserve Unicode and image coordinates',
    (tester) async {
      final semantics = tester.ensureSemantics();
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: OcrPagePreviewScreen(
              service: _MixedPreviewService(),
              source: File('/tmp/page.pdf'),
              pageCount: 1,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('नमस्ते'));
        await tester.pump();
        await tester.tap(find.bySemanticsLabel('Hello'));
        await tester.pump();
        await tester.tap(find.text('Copy selected'));
        await tester.pumpAndSettle();
        expect(copied, 'Hello नमस्ते');
        await tester.longPress(find.bySemanticsLabel('नमस्ते'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy selected'));
        await tester.pumpAndSettle();
        expect(copied, 'Hello नमस्ते');
        final handle = find.bySemanticsLabel('Selection start');
        final word = tester.getCenter(find.bySemanticsLabel('नमस्ते'));
        await tester.drag(handle, word - tester.getCenter(handle));
        await tester.pump();
        await tester.tap(find.text('Copy selected'));
        await tester.pumpAndSettle();
        expect(copied, 'नमस्ते');
        await tester.tap(find.byType(Switch));
        await tester.pumpAndSettle();
        expect(find.text('Hello'), findsNothing);
        await tester.longPress(find.bySemanticsLabel('Hello'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Copy selected'));
        await tester.pumpAndSettle();
        expect(copied, 'Hello नमस्ते');
        expect(tester.takeException(), isNull);
      } finally {
        semantics.dispose();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      }
    },
  );

  testWidgets('Auto page copy preserves both scripts and review stays off the image', (tester) async {
    final semantics = tester.ensureSemantics();
    String? copied;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
    try {
      await tester.pumpWidget(MaterialApp(
        home: OcrPagePreviewScreen(
          service: _AutoModelPreviewService(), source: File('/tmp/page.pdf'),
          pageCount: 1,
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.textContaining('Devanagari + Latin model'), findsOneWidget);
      expect(find.text(_AutoModelPreviewService.mixedText), findsNothing);
      expect(find.bySemanticsLabel(_AutoModelPreviewService.mixedText), findsOneWidget);
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isFalse);
      await tester.tap(find.text('Copy page'));
      await tester.pumpAndSettle();
      expect(copied, _AutoModelPreviewService.mixedText);
      await tester.tap(find.byTooltip('Review recognized text'));
      await tester.pumpAndSettle();
      expect(tester.widget<SelectableText>(find.byType(SelectableText)).data,
        _AutoModelPreviewService.mixedText);
      await tester.tap(find.text('Close'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value, isTrue);
      expect(find.text(_AutoModelPreviewService.mixedText), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      semantics.dispose();
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    }
  });
}
