import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/assistant_services.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('com.vigil/native');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(native, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'a11y_read':
          return 'on-screen text';
        case 'battery':
          return 87;
        default:
          return null;
      }
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(native, null);
  });

  test('MediaControllerService.playPause posts media_play on the native channel', () async {
    await MediaControllerService().playPause();
    expect(calls.single.method, 'media_play');
  });

  test('MediaControllerService.next posts media_next on the native channel', () async {
    await MediaControllerService().next();
    expect(calls.single.method, 'media_next');
  });

  test('AppLauncherService.open posts launch_app with the package argument', () async {
    await AppLauncherService().open('com.example.app');
    expect(calls.single.method, 'launch_app');
    expect(calls.single.arguments, {'package': 'com.example.app'});
  });

  test('AccessibilityBridgeService.readScreenText posts a11y_read and returns text', () async {
    final text = await AccessibilityBridgeService().readScreenText();
    expect(calls.single.method, 'a11y_read');
    expect(text, 'on-screen text');
  });

  test('ClipboardService.copy posts clipboard_write with the text argument', () async {
    await ClipboardService().copy('hello');
    expect(calls.single.method, 'clipboard_write');
    expect(calls.single.arguments, {'text': 'hello'});
  });

  test('DeviceStatusService.readBattery posts battery and returns percent', () async {
    final percent = await DeviceStatusService().readBattery();
    expect(calls.single.method, 'battery');
    expect(percent, 87);
  });

  test('all services are graceful no-ops off the Android platform', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.fuchsia;
    await MediaControllerService().playPause();
    await AppLauncherService().open('com.example.app');
    await AccessibilityBridgeService().readScreenText();
    await ClipboardService().copy('hello');
    final percent = await DeviceStatusService().readBattery();
    expect(calls, isEmpty);
    expect(percent, -1);
  });
}

