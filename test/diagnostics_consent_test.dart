import 'package:flutter_test/flutter_test.dart';
import 'package:pdfmate/diagnostics_consent.dart';
import 'package:pdfmate/telemetry_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('first install and legacy SDK flags do not count as consent', () async {
    SharedPreferences.setMockInitialValues({'firebase_analytics_enabled': true});
    expect(await DiagnosticsConsentStore().load(), isFalse);
  });
  test('explicit opt-in persists and revocation remains off on reload', () async {
    SharedPreferences.setMockInitialValues({});
    final store = DiagnosticsConsentStore();
    await store.save(true);
    expect(await DiagnosticsConsentStore().load(), isTrue);
    await store.save(false);
    expect(await DiagnosticsConsentStore().load(), isFalse);
  });
  test('service is default-off, uses fallback and stops after revocation', () async {
    SharedPreferences.setMockInitialValues({});
    final service = TelemetryService.instance;
    expect(await service.initialize(), isFalse);
    expect(service.consent.value, isFalse);
    expect(service.enabled, isFalse);
    expect(service.interstitialEvery, 3);
    expect(service.rewardedOcrThresholdPages, 10);
    expect(service.appOpenEnabled, isTrue);
    await service.setDiagnosticsConsent(true);
    expect(service.consent.value, isTrue);
    expect(service.enabled, isFalse); // restart is required
    expect(service.status.value, contains('Restart'));
    await service.setDiagnosticsConsent(false);
    expect(service.consent.value, isFalse);
    expect(service.enabled, isFalse);
    expect(await DiagnosticsConsentStore().load(), isFalse);
    expect(service.status.value, contains('Off'));
  });
  test('only known event names are allowed', () {
    expect(safeDiagnosticsEvent('app_bootstrap_ready'), isTrue);
    expect(safeDiagnosticsEvent('rewarded_ocr_unlocked'), isTrue);
    expect(safeDiagnosticsEvent('rewarded_ocr_grace_unlock'), isTrue);
    expect(safeDiagnosticsEvent('/storage/emulated/0/private.pdf'), isFalse);
    expect(safeDiagnosticsEvent('document_name'), isFalse);
  });
}
