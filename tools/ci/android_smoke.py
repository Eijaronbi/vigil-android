"""Exercise the actual installed debug APK on a fresh, offline Android AVD."""
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path

PACKAGE = 'com.vigil.vigilapp'
ACTIVITY = PACKAGE + '/com.vigil.vigil_app.MainActivity'


def adb(*args):
    return subprocess.check_output(['adb', *map(str, args)], text=True, timeout=25)


def locate(tree, label):
    for node in tree.iter('node'):
        if node.get('package') != PACKAGE:
            continue
        labels = (node.get('text', '') + '\n' + node.get('content-desc', '')).lower()
        if label.lower() not in map(str.strip, labels.splitlines()):
            continue
        x, y, right, bottom = map(int, re.findall(r'-?\d+', node.get('bounds')))
        if right > x and bottom > y:
            return (x + right) // 2, (y + bottom) // 2


def wait_for(label, scroll=False):
    deadline = time.monotonic() + 100
    while time.monotonic() < deadline:
        time.sleep(1)
        result = adb('shell', 'uiautomator', 'dump', '/sdcard/vigil.xml')
        if 'dumped' not in result.lower():
            continue
        xml = adb('exec-out', 'cat', '/sdcard/vigil.xml')
        Path('last-ui.xml').write_text(xml)
        pos = locate(ET.fromstring(xml), label)
        if pos:
            print('Found', label, pos, flush=True)
            return pos
        if scroll:
            w, h = map(int, adb('shell', 'wm', 'size').split()[-1].split('x'))
            adb('shell', 'input', 'swipe', w//2, h*3//4, w//2, h//4, 450)
    raise AssertionError(f'Vigil did not display {label!r}')


def main():
    adb('logcat', '-c')
    print(adb('shell', 'am', 'start', '-W', '-n', ACTIVITY))
    wait_for('PERMISSIONS')
    adb('shell', 'input', 'tap', *wait_for('[ proceed ]', scroll=True))
    wait_for('OFFLINE')
    adb('shell', 'input', 'tap', *wait_for('Links'))
    wait_for('connectors')
    adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
    time.sleep(2)
    print(adb('shell', 'am', 'start', '-W', '-n', ACTIVITY))
    wait_for('connectors')
    logs = adb('logcat', '-d', '-s', 'flutter:E', 'AndroidRuntime:E')
    if re.search('FATAL EXCEPTION|Unhandled Exception|EXCEPTION CAUGHT|overflowed by', logs, re.I):
        raise AssertionError(logs[-4000:])
    print('PASS: onboarding → offline shell → Links → resume')


if __name__ == '__main__':
    main()
