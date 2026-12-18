import 'package:flutter/material.dart';

const privacyOperator = String.fromEnvironment('PDFMATE_OPERATOR_NAME');
const privacyEmail = String.fromEnvironment('PDFMATE_PRIVACY_EMAIL');
const privacyUrl = String.fromEnvironment('PDFMATE_PRIVACY_URL');
const privacyConfigured = privacyOperator != '' && privacyEmail != '' && privacyUrl != '';

/// Keep this notice aligned with the SDKs and actual application behavior.
const privacyPolicyText = '''ScanLumo privacy notice
Updated: 18 December 2026

Documents and OCR
PDF processing, camera scanning and supported OCR run on your device. ScanLumo's document tools do not upload document contents to a ScanLumo server. Documents you explicitly share are passed to the application you select; that application's privacy practices then apply.

Storage and deletion
Created PDFs and saved signatures remain in app storage until deleted or app data is cleared. Removing a PDF from My PDFs keeps its stored file; Removed PDFs can restore the listing. Delete from device permanently removes that stored copy. Signature backups are explicit external copies of signature images; keep backups private. Downloads and Gallery exports are additional copies: remove those separately using Android Files or Gallery. Temporary working files are used during conversion. Cleanup is attempted when work ends and at startup; interruptions can leave temporary files until cleanup runs. App-owned files are excluded from Android automatic backup and device-transfer rules; explicitly exported copies are your responsibility. Deletion does not guarantee forensic erasure from flash storage or earlier backups.

Camera and permissions
Camera access is used to scan documents. The system picker grants access to selected files. Older Android versions may require storage permission to export to shared storage. You can change permissions in Android Settings.

Advertising
ScanLumo uses Google Mobile Ads and Google's consent platform. Advertising services may process device identifiers, IP address, ad interactions and diagnostic information. Available consent settings are under Settings > Privacy choices. Test builds use test ads; a test ad does not mean all network communication is disabled.

Analytics and diagnostics
Optional Firebase Analytics and Crashlytics collection is off by default. You can allow it under Settings > Share optional diagnostics, then restart the app. If allowed, Firebase may process usage events, crash information, device/app information and Remote Config requests. App-generated events use a fixed set of event names with no document parameters; app-generated error reports use generic categories instead of raw exception messages or stacks. Native SDK crash reports may contain technical diagnostic information. Remote Config uses built-in defaults unless optional diagnostics initialize. Turning diagnostics off stops app-generated events immediately and requests SDK shutdown and deletion of pending reports; restart to complete SDK changes. It does not recall previously submitted data. Ad consent remains separate.

Third-party information
Google privacy information: https://policies.google.com/privacy
Firebase privacy information: https://firebase.google.com/support/privacy

${privacyConfigured ? 'Operator: $privacyOperator\nPrivacy contact: $privacyEmail\nPublic policy: $privacyUrl' : 'This notice describes the current beta. Operator details, privacy contact and the public policy address must be supplied before production release.'}
''';

class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy policy')),
    body: const SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.all(20),
        child: SelectableText(privacyPolicyText),
      ),
    ),
  );
}
