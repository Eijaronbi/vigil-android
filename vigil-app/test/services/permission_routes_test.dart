import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/permission_state_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const native = MethodChannel('com.vigil/native');
  const requests = MethodChannel('com.vigil/permissions');
  for (final kind in ['microphone', 'notifications', 'notification_access',
    'accessibility', 'overlay', 'contacts', 'phone_state', 'call_phone',
    'answer_calls', 'camera', 'media_audio', 'battery']) {
    test('$kind: request only on tap, verify on return, detect revocation', () async {
      final service = PermissionStateService();
      var enabled = false;
      final requested = <String>[];
      messenger.setMockMethodCallHandler(native, (call) async =>
          call.method == 'check_setting' && call.arguments['kind'] == kind && enabled);
      messenger.setMockMethodCallHandler(requests, (call) async {
        expect(call.method, 'request');
        requested.add(call.arguments['kind'] as String);
        return true; // The system page opening does not mean access is granted.
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(native, null);
        messenger.setMockMethodCallHandler(requests, null);
        service.dispose();
      });
      await service.refresh();
      expect(requested, isEmpty);
      expect(service.stateOf(kind).hint, isNotEmpty);
      expect(await service.request(kind), isTrue);
      expect(requested, [kind]);
      expect(service.granted(kind), isFalse);
      enabled = true;
      await service.refresh();
      expect(service.granted(kind), isTrue);
      expect(service.grantedCount, 1);
      enabled = false;
      await service.refresh();
      expect(service.granted(kind), isFalse);
    });
  }
}
