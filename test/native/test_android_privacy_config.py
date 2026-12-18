"""Regression checks for Android manifest security settings in all builds."""
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
from configure_android_privacy import configure_android_privacy, ANDROID, TOOLS

A = f"{{{ANDROID}}}"
T = f"{{{TOOLS}}}"
DOMAINS = {"root", "file", "database", "sharedpref", "external",
           "device_root", "device_file", "device_database", "device_sharedpref"}
FLUTTER_ROOT = '<manifest xmlns:android="http://schemas.android.com/apk/res/android">'
SAMPLE = FLUTTER_ROOT + '''
    <uses-permission android:name="android.permission.INTERNET"/>
    <application android:label="pdfmate" android:name="${applicationName}"
        android:icon="@mipmap/ic_launcher">
        <activity android:name=".MainActivity" android:exported="true"/>
        <meta-data android:name="flutterEmbedding" android:value="2"/>
    </application>
    <queries><intent><action android:name="android.intent.action.PROCESS_TEXT"/></intent></queries>
</manifest>'''


class AndroidPrivacyConfigTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.project = Path(self.temp.name) / "buildapp"
        self.main = self.project / "android/app/src/main"
        self.main.mkdir(parents=True)
        self.manifest = self.main / "AndroidManifest.xml"
        self.manifest.write_text(SAMPLE)

    def configure(self):
        configure_android_privacy(self.project, ROOT / "android_native")
        return ET.parse(self.manifest).getroot()

    def test_manifest_disables_backup_and_removes_microphone(self):
        root = self.configure()
        app = root.find("application")
        self.assertEqual(app.get(A + "allowBackup"), "false")
        self.assertEqual(app.get(A + "fullBackupContent"), "@xml/scanlumo_backup_rules")
        self.assertEqual(app.get(A + "dataExtractionRules"), "@xml/scanlumo_data_extraction_rules")
        audio = [p for p in root.findall("uses-permission")
                 if p.get(A + "name") == "android.permission.RECORD_AUDIO"]
        self.assertEqual(len(audio), 1)
        self.assertEqual(audio[0].get(T + "node"), "remove")
        self.assertEqual(app.find("activity").get(A + "name"), ".MainActivity")
        self.assertEqual(app.find("meta-data").get(A + "name"), "flutterEmbedding")
        self.assertIsNotNone(root.find("queries"))

    def test_firebase_collection_off_and_no_automatic_provider(self):
        app = self.configure().find("application")
        values = {n.get(A + "name"): n.get(A + "value")
                  for n in app.findall("meta-data")}
        for name in ("firebase_analytics_collection_enabled",
                     "firebase_crashlytics_collection_enabled",
                     "google_analytics_default_allow_analytics_storage",
                     "google_analytics_default_allow_ad_storage",
                     "google_analytics_default_allow_ad_user_data",
                     "google_analytics_default_allow_ad_personalization_signals"):
            self.assertEqual(values[name], "false")
        providers = [p for p in app.findall("provider")
            if p.get(A + "name") == "com.google.firebase.provider.FirebaseInitProvider"]
        self.assertEqual(len(providers), 1)
        self.assertEqual(providers[0].get(T + "node"), "remove")

    def test_legacy_and_modern_backup_xmls_exclude_all_domains(self):
        self.configure()
        xml = self.main / "res/xml"
        legacy = ET.parse(xml / "scanlumo_backup_rules.xml").getroot()
        modern = ET.parse(xml / "scanlumo_data_extraction_rules.xml").getroot()
        self.assertEqual(legacy.tag, "full-backup-content")
        self.assertEqual(modern.tag, "data-extraction-rules")
        for policy in (legacy, modern.find("cloud-backup"), modern.find("device-transfer")):
            self.assertIsNotNone(policy)
            self.assertEqual({(e.get("domain"), e.get("path")) for e in policy},
                             {(domain, ".") for domain in DOMAINS})
            self.assertTrue(all(e.tag == "exclude" for e in policy))

    def test_later_workflow_manifest_transforms_keep_camera_and_branding(self):
        self.configure()
        s = self.manifest.read_text()
        # The five workflow paths all inject camera/storage permissions and
        # setup AdMob using these exact root and application markers.
        self.assertIn(FLUTTER_ROOT, s)
        s = s.replace(FLUTTER_ROOT, FLUTTER_ROOT + "\n" +
                      '    <uses-permission android:name="android.permission.CAMERA"/>\n'
                      '    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>\n'
                      '    <uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>')
        s = s.replace('android:label="pdfmate"', 'android:label="ScanLumo"')
        pos = s.find(">", s.find("<application"))
        s = (s[:pos+1] + '<meta-data android:name="com.google.android.gms.ads.APPLICATION_ID" android:value="test"/>' + s[pos+1:])
        root = ET.fromstring(s)
        permissions = {p.get(A + "name"): p for p in root.findall("uses-permission")}
        self.assertIn("android.permission.CAMERA", permissions)
        self.assertEqual(permissions["android.permission.WRITE_EXTERNAL_STORAGE"].get(A + "maxSdkVersion"), "28")
        self.assertEqual(permissions["android.permission.READ_EXTERNAL_STORAGE"].get(A + "maxSdkVersion"), "32")
        app = root.find("application")
        self.assertEqual(app.get(A + "label"), "ScanLumo")
        self.assertEqual(app.get(A + "allowBackup"), "false")
        self.assertEqual(len(app.findall("meta-data")), 8)
        self.assertEqual(permissions["android.permission.RECORD_AUDIO"].get(T + "node"), "remove")

    def test_config_is_semantically_idempotent_and_overrides_existing_audio(self):
        self.manifest.write_text(SAMPLE.replace("<application",
            '<uses-permission android:name="android.permission.RECORD_AUDIO"/>\n'
            '<application android:allowBackup="true"', 1))
        self.configure()
        root = self.configure()
        audio = [p for p in root.findall("uses-permission")
                 if p.get(A + "name") == "android.permission.RECORD_AUDIO"]
        self.assertEqual(len(audio), 1)
        self.assertEqual(audio[0].get(T + "node"), "remove")
        self.assertEqual(root.find("application").get(A + "allowBackup"), "false")

    def test_shared_overlay_is_used_by_all_android_build_workflows(self):
        overlay = (ROOT / "scripts/configure_native_overlay.py").read_text()
        self.assertIn("configure_android_privacy(root", overlay)
        calls = {"android-device-smoke.yml": 1, "build-pdfmate-test-apk.yml": 2,
                 "flutter-canary.yml": 1, "release-pdfmate.yml": 1}
        for name, count in calls.items():
            with self.subTest(name=name):
                workflow = (ROOT / ".github/workflows" / name).read_text()
                self.assertEqual(workflow.count("python3 scripts/configure_native_overlay.py"), count)
                self.assertIn("minSdk = 24", workflow)


if __name__ == "__main__":
    unittest.main()
