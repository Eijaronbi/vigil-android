import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/api_client.dart';
import 'package:vigil_app/services/auth_service.dart';

const bool runLive = bool.fromEnvironment('VIGIL_RUN_LIVE_TESTS');
const String baseUrl = String.fromEnvironment(
  'VIGIL_API_BASE_URL',
  defaultValue: 'http://127.0.0.1:8010',
);
const String demoEmail = 'demo@vigilapp.io';
const String demoPassword = 'VigilDemo!2026';

void main() {
  test(
    'live backend: sign in and read seeded data through the app client',
    () async {
      final auth = AuthService(baseUrl);
      await auth.login(demoEmail, demoPassword);
      expect(auth.isAuthenticated, isTrue);

      final api = LiveApiClient(Uri.parse(baseUrl), auth: auth);
      expect(await api.health(), isTrue);

      final messages = await api.getMessages();
      expect(messages.isNotEmpty, isTrue);
      expect(
        messages.any((m) => m.text.contains('release checklist')),
        isTrue,
        reason: 'seeded message should reach the app',
      );
      expect(messages.first.score, isNotNull);

      final alerts = await api.getAlerts();
      expect(alerts.isNotEmpty, isTrue);
      expect(alerts.any((a) => a.platform == 'reddit'), isTrue);

      final connectors = await api.getConnectors();
      expect(connectors.isNotEmpty, isTrue);
      expect(connectors.any((c) => c.id == 'openai'), isTrue);

      final stats = await api.dashboardStats();
      expect(stats['total_messages'], isA<int>());
      expect(stats['total_messages'] as int, greaterThan(0));
    },
    skip: !runLive,
  );

  test(
    'live backend: a message posted by the app is persisted and returned',
    () async {
      final auth = AuthService(baseUrl);
      await auth.login(demoEmail, demoPassword);
      final api = LiveApiClient(Uri.parse(baseUrl), auth: auth);

      const marker = 'app-e2e-roundtrip-marker';
      await api.postMessage(
        source: 'telegram',
        groupName: 'Team Standup',
        text: marker,
      );

      final messages = await api.getMessages();
      expect(messages.any((m) => m.text == marker), isTrue);
    },
    skip: !runLive,
  );

  test(
    'live backend: unauthenticated reads are rejected',
    () async {
      final api = LiveApiClient(Uri.parse(baseUrl));
      expect(await api.health(), isTrue);
      final messages = await api.getMessages();
      expect(messages, isEmpty,
          reason: 'no token means no data, never a crash');
    },
    skip: !runLive,
  );
}
