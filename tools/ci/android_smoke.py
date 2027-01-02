"""Exercise the actual installed debug APK on a fresh, offline Android AVD."""
import os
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
        if label.lower() not in (line.strip().removeprefix('$ ') for line in labels.splitlines()):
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
            print('::notice::Found', label, pos, flush=True)
            return pos
        if scroll:
            w, h = map(int, adb('shell', 'wm', 'size').split()[-1].split('x'))
            adb('shell', 'input', 'swipe', w//2, h*3//4, w//2, h//4, 450)
    raise AssertionError(f'Vigil did not display {label!r}')


def tap(label, scroll=True):
    adb('shell', 'input', 'tap', *wait_for(label, scroll=scroll))


def runtime_grant(label, permission):
    def granted():
        return f'android.permission.{permission}: granted=true' in adb('shell', 'dumpsys', 'package', PACKAGE)

    if not granted():
        tap('Grant ' + label)
        observed = set()
        for _ in range(5):
            time.sleep(1)
            if granted():
                break
            adb('shell', 'uiautomator', 'dump', '/sdcard/grant.xml')
            tree = ET.fromstring(adb('exec-out', 'cat', '/sdcard/grant.xml'))
            for node in tree.iter('node'):
                observed.add(node.get('package', ''))
                if node.get('package') not in ('com.android.permissioncontroller', 'com.google.android.permissioncontroller'):
                    continue
                button = node.get('resource-id', '').split('/')[-1]
                if button:
                    observed.add(button)
                if (button not in ('permission_allow_button', 'permission_allow_foreground_only_button')
                        and node.get('text', '').lower() not in ('allow', 'while using the app')):
                    continue
                left, top, right, bottom = map(int, re.findall(r'\d+', node.get('bounds')))
                if right <= left or bottom <= top or node.get('enabled') != 'true':
                    continue
                print(f'::notice::Choosing {button} for {permission}', flush=True)
                adb('shell', 'input', 'tap', (left+right)//2, (top+bottom)//2)
                break
        if not granted():
            print('::notice::Permission UI: ' + ', '.join(sorted(observed))[:600], flush=True)
            for line in adb('shell', 'dumpsys', 'package', PACKAGE).splitlines():
                if permission in line:
                    print('::notice::' + line.strip(), flush=True)
            raise AssertionError(f'Android did not grant {permission}')
    print('::notice::Android grant confirmed: ' + permission, flush=True)


def manual_route(label, action):
    tap('Grant ' + label)
    time.sleep(2)
    state = adb('shell', 'dumpsys', 'activity', 'activities')
    if action not in state:
        # Settings can resolve a forwarded intent to another Settings activity.
        starts = adb('logcat', '-d', '-s', 'ActivityTaskManager:I')
        assert any(action in line and 'START u' in line for line in starts.splitlines()), f'Missing system route: {action}'
    assert re.search(r'(?:mResumedActivity|topResumedActivity).*com.android.settings', state), f'Not in Settings: {action}'
    print('::notice::Opened ' + action + ' (no special access granted)', flush=True)
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    time.sleep(1)


def permissions(api, suite):
    if suite == 'music':
        runtime_grant('Music library', 'READ_MEDIA_AUDIO' if api >= 33 else 'READ_EXTERNAL_STORAGE')
        return
    if suite == 'manual':
        manual_route('Notification access', 'NOTIFICATION_LISTENER_DETAIL_SETTINGS')
        manual_route('Accessibility', 'ACCESSIBILITY_SETTINGS')
        manual_route('Display over other apps', 'MANAGE_OVERLAY_PERMISSION')
        manual_route('Battery optimization', 'REQUEST_IGNORE_BATTERY_OPTIMIZATIONS')
        return
    if suite != 'runtime':
        return
    runtime_grant('Microphone', 'RECORD_AUDIO')
    if api >= 33:
        runtime_grant('Notifications', 'POST_NOTIFICATIONS')
    runtime_grant('Contacts', 'READ_CONTACTS')
    runtime_grant('Phone state', 'READ_PHONE_STATE')
    runtime_grant('Place calls', 'CALL_PHONE')
    runtime_grant('Camera', 'CAMERA')
    runtime_grant('Answer calls', 'ANSWER_PHONE_CALLS')


def seed_music():
    import math
    import wave
    with wave.open('VigilTone.wav', 'wb') as tone:
        tone.setparams((1, 1, 8000, 0, 'NONE', ''))
        tone.writeframes(bytes(int(128 + 8 * math.sin(i * math.pi / 10)) for i in range(8000 * 60)))
    path = '/sdcard/Music/VigilTone.wav'
    adb('shell', 'mkdir', '-p', '/sdcard/Music')
    adb('push', 'VigilTone.wav', path)
    adb('shell', 'am', 'broadcast', '-a', 'android.intent.action.MEDIA_SCANNER_SCAN_FILE', '-d', 'file://' + path)
    for _ in range(25):
        if 'VigilTone' in adb('shell', 'content', 'query', '--uri', 'content://media/external/audio/media', '--projection', 'title'):
            return
        time.sleep(1)
    raise AssertionError('MediaStore did not index test audio')


def verify_playback():
    tap('Music', False)
    tap('VigilTone')
    time.sleep(3)
    adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
    time.sleep(2)
    services = adb('shell', 'dumpsys', 'activity', 'services', PACKAGE)
    assert 'VigilPlaybackService' in services and 'isForeground=true' in services, 'Playback service not foreground'
    audio = adb('shell', 'dumpsys', 'audio')
    assert any(PACKAGE in line and 'gain' in line.lower() for line in audio.splitlines()), 'Vigil lacks music audio focus'
    adb('shell', 'am', 'start', '-W', '-n', ACTIVITY)
    w, h = map(int, adb('shell', 'wm', 'size').split()[-1].split('x'))
    for _ in range(3):
        adb('shell', 'input', 'swipe', w//2, h//4, w//2, h*3//4, 400)
    wait_for('playing')
    print('::notice::MediaStore → selected WAV → background playback, focus and resume passed', flush=True)


def main():
    api = int(adb('shell', 'getprop', 'ro.build.version.sdk'))
    suite = {'1080x2160:420': 'music', '1080x2400:440': 'runtime',
             '1600x2560:320': 'manual'}.get(os.getenv('DISPLAY_SPEC'), 'offline')
    if suite == 'music':
        seed_music()
    adb('logcat', '-c')
    print(adb('shell', 'am', 'start', '-W', '-n', ACTIVITY))
    wait_for('PERMISSIONS')
    permissions(api, suite)
    adb('shell', 'input', 'tap', *wait_for('[ proceed ]', scroll=True))
    wait_for('OFFLINE')
    adb('shell', 'input', 'tap', *wait_for('Links'))
    wait_for('connectors')
    adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
    time.sleep(2)
    print(adb('shell', 'am', 'start', '-W', '-n', ACTIVITY))
    wait_for('connectors')
    if suite == 'music':
        verify_playback()
    logs = adb('logcat', '-d', '-s', 'flutter:E', 'AndroidRuntime:E')
    if re.search('FATAL EXCEPTION|Unhandled Exception|EXCEPTION CAUGHT|overflowed by', logs, re.I):
        raise AssertionError(logs[-4000:])
    print('PASS: onboarding → offline shell → Links → resume')


if __name__ == '__main__':
    main()
