import 'dart:async';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

import 'diagnostics_consent.dart';
import 'serial_executor.dart';

class TelemetryService {
  TelemetryService._();

  static final TelemetryService instance = TelemetryService._();

  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_MESSAGING_SENDER_ID');
  static const _storageBucket = String.fromEnvironment('FIREBASE_STORAGE_BUCKET');
  static const _debugCollectionEnabled =
      bool.fromEnvironment('FIREBASE_DEBUG_ENABLED', defaultValue: false);

  final _store = DiagnosticsConsentStore();
  final _queue = SerialExecutor();
  final consent = ValueNotifier<bool?>(null);
  final status = ValueNotifier<String>('Checking diagnostics preference…');
  bool _enabled = false;
  bool _initialized = false;
  bool _revokeRequested = false;
  FirebaseAnalytics? _analytics;
  FirebaseCrashlytics? _crashlytics;
  FirebaseRemoteConfig? _remoteConfig;

  bool get enabled => _enabled && consent.value == true && !_revokeRequested;

  bool get configurationPresent =>
      _apiKey.isNotEmpty && _appId.isNotEmpty && _projectId.isNotEmpty &&
      _senderId.isNotEmpty;

  int get interstitialEvery {
    if (!enabled) return 3;
    return (_remoteConfig?.getInt('interstitial_every') ?? 3).clamp(2, 10);
  }

  bool get appOpenEnabled =>
      !enabled || (_remoteConfig?.getBool('app_open_enabled') ?? true);

  int get rewardedOcrThresholdPages {
    if (!enabled) return 10;
    return (_remoteConfig?.getInt('rewarded_ocr_threshold_pages') ?? 10)
        .clamp(1, 500);
  }

  Future<bool> initialize() => _queue.run(() async {
    consent.value = await _store.load();
    if (consent.value != true || _revokeRequested) {
      status.value = 'Off. Built-in configuration is used.';
      return false;
    }
    return _start();
  });

  Future<void> setDiagnosticsConsent(bool value) {
    if (!value) {
      // Stop app-generated diagnostics immediately, before any SDK call.
      _revokeRequested = true;
      consent.value = false;
      _enabled = false;
      status.value = 'Turning diagnostics off…';
    }
    return _queue.run(() async {
      if (value) {
        await _store.save(true);
        consent.value = true;
        status.value = enabled
            ? 'Allowed; SDKs initialized. Delivery is not verified.'
            : 'Allowed. Restart to activate optional diagnostics.';
      } else {
        // Try both persistence and SDK shutdown, even if one operation fails.
        bool failed = false;
        try { await _store.save(false); } catch (_) { failed = true; }
        if (!await _stop()) failed = true;
        status.value = failed
            ? 'Off in this session; restart and check this setting.'
            : 'Off. Restart to complete SDK shutdown.';
        if (failed) throw StateError('Diagnostics change requires a restart.');
      }
    });
  }

  Future<bool> _start() async {
    if (enabled) return true;
    if (consent.value != true || _revokeRequested) return false;
    if (!configurationPresent || (!kReleaseMode && !_debugCollectionEnabled)) {
      status.value = 'Allowed, but unavailable in this build.';
      return false;
    }
    status.value = 'Starting optional diagnostics…';
    try {
      if (!_initialized) {
        await Firebase.initializeApp(options: FirebaseOptions(
          apiKey: _apiKey,
          appId: _appId,
          messagingSenderId: _senderId,
          projectId: _projectId,
          storageBucket: _storageBucket.isEmpty ? null : _storageBucket,
        ));
        _initialized = true;
      }
      final analytics = _analytics = FirebaseAnalytics.instance;
      final crashlytics = _crashlytics = FirebaseCrashlytics.instance;
      // Request deletion of cached crash reports before enabling collection.
      await crashlytics.setCrashlyticsCollectionEnabled(false);
      await crashlytics.deleteUnsentReports();
      if (consent.value != true || _revokeRequested) return false;
      await analytics.setConsent(
        analyticsStorageConsentGranted: true,
        adStorageConsentGranted: false,
        adUserDataConsentGranted: false,
        adPersonalizationSignalsConsentGranted: false,
      );
      await analytics.setAnalyticsCollectionEnabled(true);
      // Crash reporting is optional; Dart exceptions are sent only as a
      // generic category, never a raw exception or document-bearing stack.
      await crashlytics.setCrashlyticsCollectionEnabled(true);
      if (consent.value != true || _revokeRequested) return false;

      final remote = FirebaseRemoteConfig.instance;
      await remote.setDefaults(const {
        'interstitial_every': 3,
        'app_open_enabled': true,
        'rewarded_ocr_threshold_pages': 10,
      });
      await remote.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        minimumFetchInterval: const Duration(hours: 1),
      ));
      if (consent.value != true || _revokeRequested) return false;
      try { await remote.fetchAndActivate(); } catch (_) {
        debugPrint('Optional configuration fetch skipped.');
      }

      if (consent.value != true || _revokeRequested) return false;
      _remoteConfig = remote;
      _enabled = true;
      _installSafeErrorHandlers();
      status.value = 'Allowed; SDKs initialized. Delivery is not verified.';
      await logEvent('app_bootstrap_ready');
      return true;
    } catch (_) {
      await _stop();
      status.value = 'Allowed, but diagnostics could not initialize.';
      return false;
    }
  }

  bool _handlersInstalled = false;
  void _installSafeErrorHandlers() {
    if (_handlersInstalled) return;
    _handlersInstalled = true;
    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      previousFlutterError?.call(details);
      if (enabled) unawaited(_recordCategory('Flutter framework error'));
    };
    final previousPlatformError = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      if (enabled) unawaited(_recordCategory('Dart platform error'));
      return previousPlatformError?.call(error, stack) ?? false;
    };
  }

  Future<bool> _stop() async {
    _enabled = false;
    _remoteConfig = null;
    bool success = true;
    final analytics = _analytics;
    if (analytics != null) {
      try { await analytics.setAnalyticsCollectionEnabled(false); }
      catch (_) { success = false; }
      try {
        await analytics.setConsent(
          analyticsStorageConsentGranted: false,
          adStorageConsentGranted: false,
          adUserDataConsentGranted: false,
          adPersonalizationSignalsConsentGranted: false,
        );
      } catch (_) { success = false; }
      try { await analytics.resetAnalyticsData(); } catch (_) { success = false; }
    }
    final crashlytics = _crashlytics;
    if (crashlytics != null) {
      // Firebase documents that automatic crash collection disablement can
      // take effect on the next launch; do not claim instant SDK shutdown.
      try { await crashlytics.setCrashlyticsCollectionEnabled(false); }
      catch (_) { success = false; }
      try { await crashlytics.deleteUnsentReports(); } catch (_) { success = false; }
    }
    return success;
  }

  Future<void> logEvent(String name, {Map<String, Object>? parameters}) async {
    final analytics = _analytics;
    if (!enabled || analytics == null || !safeDiagnosticsEvent(name)) return;
    try {
      // Deliberately ignore all caller-supplied parameters.
      await analytics.logEvent(name: name);
    } catch (_) {}
  }

  Future<void> _recordCategory(String category) async {
    final crashlytics = _crashlytics;
    if (!enabled || crashlytics == null) return;
    try {
      await crashlytics.recordError(category, StackTrace.empty, fatal: false);
    } catch (_) {}
  }

  Future<void> recordNonFatal(Object error, StackTrace stack, {String? reason}) =>
      _recordCategory('Document tool error');
}
