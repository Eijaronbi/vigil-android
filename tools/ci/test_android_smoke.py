import unittest
from xml.etree import ElementTree as ET
from android_smoke import PACKAGE, locate


class SemanticsTest(unittest.TestCase):
    def test_app_label_and_center(self):
        tree = ET.fromstring(f'<node package="{PACKAGE}" content-desc="Links&#10;Links" bounds="[8,20][48,60]"/>')
        self.assertEqual(locate(tree, 'links'), (28, 40))
        self.assertIsNone(locate(tree, 'Link'))

    def test_not_system_ui_or_hidden(self):
        tree = ET.fromstring(f'<hierarchy><node package="android" text="PERMISSIONS" bounds="[0,0][10,10]"/><node package="{PACKAGE}" text="PERMISSIONS" bounds="[0,0][0,0]"/></hierarchy>')
        self.assertIsNone(locate(tree, 'PERMISSIONS'))
