import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/device_capability_service.dart';

void main() {
  testWidgets('FR-CAP-01 concurrent calls keep independent deadlines', (tester) async {
    const channel = MethodChannel('com.vigil/native');
    final messenger = tester.binding.defaultBinaryMessenger;
    final hung = Completer<bool>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'torch_available') return hung.future;
      return 7;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final device = DeviceCapabilityService();
    final first = device.torchAvailable();
    expect(await device.volumeGet(), 7);
    await tester.pump(const Duration(seconds: 3));
    hung.complete(true);
    expect(await first, isFalse);
    expect(await device.volumeGet(), 7);
    device.dispose();
  });
}
