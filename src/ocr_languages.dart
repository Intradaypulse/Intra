import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

class OcrLanguage {
  const OcrLanguage(this.name, this.script);
  final String name;
  final TextRecognitionScript? script;
}
const ocrLanguages = [
  OcrLanguage('Detect automatically', null),
  OcrLanguage('Hindi', TextRecognitionScript.devanagiri),
  OcrLanguage('Sanskrit (experimental)', TextRecognitionScript.devanagiri),
  OcrLanguage('Marathi', TextRecognitionScript.devanagiri),
  OcrLanguage('Nepali', TextRecognitionScript.devanagiri),
  OcrLanguage('English', TextRecognitionScript.latin),
  OcrLanguage('French', TextRecognitionScript.latin),
  OcrLanguage('German', TextRecognitionScript.latin),
  OcrLanguage('Spanish', TextRecognitionScript.latin),
  OcrLanguage('Portuguese', TextRecognitionScript.latin),
  OcrLanguage('Italian', TextRecognitionScript.latin),
  OcrLanguage('Dutch', TextRecognitionScript.latin),
  OcrLanguage('Turkish', TextRecognitionScript.latin),
  OcrLanguage('Indonesian', TextRecognitionScript.latin),
  OcrLanguage('Vietnamese', TextRecognitionScript.latin),
  OcrLanguage('Polish', TextRecognitionScript.latin),
  OcrLanguage('Chinese', TextRecognitionScript.chinese),
  OcrLanguage('Japanese', TextRecognitionScript.japanese),
  OcrLanguage('Korean', TextRecognitionScript.korean),
];

/// Score each model's native-script letters, with confidence when available.
/// Latin noise from a failed CJK model must not beat readable native text.
double ocrScriptScore(RecognizedText result, TextRecognitionScript script) {
  var score = 0.0;
  for (final block in result.blocks) {
    for (final line in block.lines) {
      for (final rune in line.text.runes) {
        final fits = switch (script) {
          TextRecognitionScript.devanagiri => rune >= 0x900 && rune <= 0x97F,
          TextRecognitionScript.chinese => rune >= 0x3400 && rune <= 0x9FFF,
          TextRecognitionScript.japanese => rune >= 0x3040 && rune <= 0x30FF,
          TextRecognitionScript.korean => rune >= 0xAC00 && rune <= 0xD7AF || rune >= 0x1100 && rune <= 0x11FF,
          TextRecognitionScript.latin => rune >= 65 && rune <= 90 || rune >= 97 && rune <= 122 || rune >= 0xC0 && rune <= 0x24F,
        };
        if (fits || (script == TextRecognitionScript.latin && rune >= 48 && rune <= 57)) score += (line.confidence ?? .8).clamp(.1, 1);
      }
    }
  }
  return score;
}

String ocrModelLabel(TextRecognitionScript script) => switch (script) {
  TextRecognitionScript.latin => 'Latin',
  TextRecognitionScript.devanagiri => 'Devanagari + Latin',
  TextRecognitionScript.chinese => 'Chinese + Latin',
  TextRecognitionScript.japanese => 'Japanese + Latin',
  TextRecognitionScript.korean => 'Korean + Latin',
};

final _devanagariWord = RegExp(r'[\u0900-\u0963\u0972-\u097F]+');

/// Require several actual letters across native-script runs, not signs,
/// numbers, or one short false positive.
bool _hasDevanagariText(RecognizedText result) {
  final distinctWords = <String>{};
  var lettersFound = 0;
  for (final block in result.blocks) {
    for (final line in block.lines) {
      final confidence = line.confidence;
      if (confidence != null && confidence > 0 && confidence < .55) continue;
      for (final token in _devanagariWord.allMatches(line.text)) {
        final word = token.group(0)!;
        final letters = word.runes.where((rune) =>
          (rune >= 0x0904 && rune <= 0x0939) ||
          (rune >= 0x0958 && rune <= 0x0961) ||
          (rune >= 0x0972 && rune <= 0x097F),
        ).length;
        if (letters >= 2 && distinctWords.add(word)) {
          lettersFound += letters;
          if (distinctWords.length >= 2 && lettersFound >= 6) return true;
        }
      }
    }
  }
  return false;
}

/// Preserve the leading native score and one Devanagari alternative. The
/// Android ML Kit Devanagari recognizer also handles Latin. An English-heavy
/// page can therefore keep meaningful Devanagari, instead of Latin-only noise.
class OcrPageModelSelection {
  RecognizedText? _best;
  RecognizedText? _devanagari;
  var _bestScore = -1.0;
  var _script = TextRecognitionScript.latin;

  void consider(TextRecognitionScript script, RecognizedText text) {
    if (script == TextRecognitionScript.devanagiri) _devanagari = text;
    final score = ocrScriptScore(text, script);
    if (_best == null || score > _bestScore) {
      _best = text;
      _bestScore = score;
      _script = script;
    }
  }

  ({RecognizedText text, TextRecognitionScript script}) get result {
    final devanagari = _devanagari;
    if (_script == TextRecognitionScript.latin &&
        devanagari != null && _hasDevanagariText(devanagari)) {
      return (text: devanagari, script: TextRecognitionScript.devanagiri);
    }
    return (text: _best!, script: _script);
  }
}
