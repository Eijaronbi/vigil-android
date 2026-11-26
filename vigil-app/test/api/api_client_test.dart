import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/api/mock_api_client.dart';

void main() {
  test('MockApiClient reports health and seed data', () async {
    final c = MockApiClient();
    expect(await c.health(), isTrue);
    expect((await c.getMessages()).length, greaterThan(0));
    expect((await c.getAlerts()).length, greaterThan(0));
    expect((await c.getConnectors()).length, 9);
  });

  test('LiveApiClient reports unhealthy against unreachable host fast', () async {
    final c = LiveApiClient(Uri.parse('http://127.0.0.1:1'));
    expect(await c.health(), isFalse); // refused quickly, no long hang
  });
}

