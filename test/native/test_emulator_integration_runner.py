"""Behavior tests for the CI wrapper, not simulated Android app passes."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / 'scripts/run_android_emulator_integration.sh'


class EmulatorIntegrationRunnerTest(unittest.TestCase):
    def run_case(self, flutter_exit):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / 'bin').mkdir()
            (root / 'buildapp').mkdir()
            (root / 'bin/adb').write_text("""#!/usr/bin/env bash
echo "adb $*" >> "$CALLS"
case "$*" in
  *'get-state') echo device ;;
  *'getprop sys.boot_completed') echo 1 ;;
  *'pm path android') echo package:/system/framework/framework-res.apk ;;
  *'install'*) exit 99 ;;
  *'logcat -d'*) echo diagnostic-log ;;
esac
""")
            (root / 'bin/flutter').write_text("""#!/usr/bin/env bash
echo "flutter $*" >> "$CALLS"
echo "integration result"
exit "$FLUTTER_EXIT"
""")
            for p in (root / 'bin').iterdir():
                p.chmod(0o755)
            env = dict(os.environ, PATH=f"{root / 'bin'}:{os.environ['PATH']}",
                       CALLS=str(root / 'calls'), FLUTTER_EXIT=str(flutter_exit))
            result = subprocess.run(['bash', str(RUNNER)], cwd=root, env=env,
                                    text=True, capture_output=True)
            calls = (root / 'calls').read_text()
            logs = root / 'device-logs'
            self.assertIn('pm path android', calls)
            self.assertIn('flutter test integration_test/app_smoke_test.dart', calls)
            self.assertNotIn('adb -s emulator-5554 install', calls)
            self.assertEqual(calls.count('flutter test'), 1)
            self.assertEqual(result.returncode, flutter_exit, result.stderr)
            self.assertEqual((logs / 'exit-code.txt').read_text().strip(), str(flutter_exit))
            self.assertIn('integration result', (logs / 'flutter-test.log').read_text())
            self.assertIn('diagnostic-log', (logs / 'logcat.txt').read_text())
            self.assertTrue((logs / 'activities.txt').exists())

    def test_success_logs_and_only_one_runner(self):
        self.run_case(0)

    def test_app_test_failure_preserved(self):
        self.run_case(1)

    def test_timeout_exit_preserved(self):
        self.run_case(124)

    def test_workflow_retains_api24_and_calls_runner(self):
        wf = (ROOT / '.github/workflows/build-pdfmate-test-apk.yml').read_text()
        self.assertIn('api: [24, 29, 35]', wf)
        self.assertIn('script: bash scripts/run_android_emulator_integration.sh', wf)
        self.assertIn('minSdk = 24', wf)
        self.assertNotIn('adb install -r -g buildapp/build/app/outputs/flutter-apk/app-debug.apk', wf)


if __name__ == '__main__':
    unittest.main()
