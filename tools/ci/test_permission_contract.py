"""Check the actual Android declarations and native dispatch for every row."""
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / 'vigil-app'
MAIN = ROOT / 'android/app/src/main'
ANDROID = '{http://schemas.android.com/apk/res/android}'


class PermissionContract(unittest.TestCase):
    def test_native_routes_and_catalog(self):
        manifest = ET.parse(MAIN / 'AndroidManifest.xml')
        declared = {node.get(ANDROID + 'name').split('.')[-1]: node
                    for node in manifest.findall('uses-permission')}
        kotlin = (MAIN / 'kotlin/com/vigil/vigil_app/VigilPermissions.kt').read_text()
        catalog = (ROOT / 'lib/services/permission_state_service.dart').read_text()
        runtime = dict(microphone='RECORD_AUDIO', contacts='READ_CONTACTS',
                       answer_calls='ANSWER_PHONE_CALLS', camera='CAMERA',
                       phone_state='READ_PHONE_STATE', call_phone='CALL_PHONE',
                       notifications='POST_NOTIFICATIONS', media_audio='READ_MEDIA_AUDIO')
        special = dict(accessibility='ACTION_ACCESSIBILITY_SETTINGS',
                       notification_access='ACTION_NOTIFICATION_LISTENER_DETAIL_SETTINGS',
                       overlay='ACTION_MANAGE_OVERLAY_PERMISSION',
                       battery='ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS')
        for name, token in {**runtime, **special}.items():
            with self.subTest(name=name):
                self.assertIn(f"kind: '{name}'", catalog)
                self.assertRegex(kotlin, f'"{name}" -> [^\\n]*(?:\\n +)?[^\\n]*\\.{token}\\b')
                if name in runtime:
                    self.assertIn(token, declared)
        self.assertEqual(declared['READ_EXTERNAL_STORAGE'].get(ANDROID + 'maxSdkVersion'), '32')
        self.assertIn('else Manifest.permission.READ_EXTERNAL_STORAGE', kotlin)
        self.assertIn('FOREGROUND_SERVICE_MEDIA_PLAYBACK', declared)
        self.assertTrue(any(s.get(ANDROID + 'foregroundServiceType') == 'mediaPlayback'
                            for s in manifest.findall('application/service')))
