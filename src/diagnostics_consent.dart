import 'package:shared_preferences/shared_preferences.dart';

/// A new explicit-consent key; older SDK collection flags are not consent.
class DiagnosticsConsentStore {
  static const key = 'scanlumo_diagnostics_opt_in_v1';

  Future<bool> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(key) == true;
    } catch (_) {
      return false;
    }
  }

  Future<void> save(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setBool(key, value)) {
      try { await prefs.reload(); } catch (_) {}
      throw StateError('Diagnostics preference could not be saved.');
    }
  }
}

/// Whitelist the very small set of app events, with no filenames, page
/// counts, OCR content, free-form strings or other user/document details.
bool safeDiagnosticsEvent(String name) => const {
  'app_bootstrap_ready',
  'rewarded_ocr_unlocked',
  'rewarded_ocr_grace_unlock',
}.contains(name);
