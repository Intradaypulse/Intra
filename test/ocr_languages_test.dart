import 'dart:ui';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:pdfmate/ocr_languages.dart';
RecognizedText sample(String value) => RecognizedText(text: value, blocks: [TextBlock(
  text: value, boundingBox: const Rect.fromLTWH(0, 0, 100, 20), recognizedLanguages: [], cornerPoints: [],
  lines: [TextLine(text: value, elements: [], boundingBox: const Rect.fromLTWH(0, 0, 100, 20),
    recognizedLanguages: [], cornerPoints: [], confidence: null, angle: null)])]);
void main() {
  test('numeric-only recognition has a Latin fallback without rewarding CJK noise', () {
    final text = sample('1234567890 12.50');
    expect(ocrScriptScore(text, TextRecognitionScript.latin), greaterThan(0));
    expect(ocrScriptScore(text, TextRecognitionScript.japanese), 0);
    expect(ocrScriptScore(sample('   ...'), TextRecognitionScript.latin), 0);
  });
  test('native letters outrank Latin noise for Devanagari detection', () {
    final text = sample('हिन्दी भाषा नमस्ते English');
    expect(ocrScriptScore(text, TextRecognitionScript.devanagiri),
      greaterThan(ocrScriptScore(text, TextRecognitionScript.latin)));
    expect(ocrScriptScore(text, TextRecognitionScript.korean), 0);
  });
  test('Japanese kana and Korean Hangul are distinguished from Han', () {
    expect(ocrScriptScore(sample('こんにちは'), TextRecognitionScript.japanese), greaterThan(0));
    expect(ocrScriptScore(sample('こんにちは'), TextRecognitionScript.chinese), 0);
    expect(ocrScriptScore(sample('안녕하세요'), TextRecognitionScript.korean), greaterThan(0));
  });

  test('long Latin noise does not win over a strong mixed-script page', () {
    final latin = sample('English instructions repeated throughout this page (ar) (aH) (4fP)');
    final mixed = sample('English instructions नमस्ते संस्कृतम्');
    expect(ocrScriptScore(latin, TextRecognitionScript.latin),
      greaterThan(ocrScriptScore(mixed, TextRecognitionScript.devanagiri)));
    final selected = OcrPageModelSelection()
      ..consider(TextRecognitionScript.latin, latin)
      ..consider(TextRecognitionScript.devanagiri, mixed);
    expect(selected.result.script, TextRecognitionScript.devanagiri);
    expect(selected.result.text, same(mixed));
  });

  test('a short false-positive Devanagari word does not replace clean English', () {
    final clean = sample('English instructions and complete readable paragraphs');
    final selected = OcrPageModelSelection()
      ..consider(TextRecognitionScript.latin, clean)
      ..consider(TextRecognitionScript.devanagiri, sample('English अंश १२३'));
    expect(selected.result.script, TextRecognitionScript.latin);
    expect(selected.result.text, same(clean));
  });

  test('real CJK winner and explicit single model keep their prior behavior', () {
    final cjk = sample('こんにちはこんにちはこんにちはこんにちはこんにちは');
    final selected = OcrPageModelSelection()
      ..consider(TextRecognitionScript.latin, sample('English'))
      ..consider(TextRecognitionScript.devanagiri, sample('नमस्ते संस्कृतम्'))
      ..consider(TextRecognitionScript.japanese, cjk);
    expect(selected.result.script, TextRecognitionScript.japanese);
    expect(selected.result.text, same(cjk));
    final manual = OcrPageModelSelection()
      ..consider(TextRecognitionScript.latin, sample('(ar)'));
    expect(manual.result.script, TextRecognitionScript.latin);
  });
}
