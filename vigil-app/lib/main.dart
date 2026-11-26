import 'package:flutter/material.dart';
import 'api/api_client.dart';
import 'api/mock_api_client.dart';
import 'screens/shell_screen.dart';
import 'services/auth_service.dart';
import 'services/notification_service.dart';
import 'services/notification_speak_service.dart';
import 'services/reply_service.dart';
import 'services/tts_service.dart';
import 'state/app_state.dart';
import 'state/settings_store.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = SettingsStore();
  await store.load();
  final auth = AuthService(store.getBaseUrl());
  final api = LiveApiClient(Uri.parse(store.getBaseUrl()), auth: auth);

  final notifications = NotificationService(liveApi: api);
  await notifications.init();
  final reply = ReplyService(liveApi: api);
  final speak = NotificationSpeakService(TTSService(),
      notifications: notifications, reply: reply);

  final state =
      AppState.withLive(api, fallback: () => MockApiClient(), speak: speak);
  await state.init(auth: auth, settings: store);
  runApp(VigilApp(state: state, store: store));
}

class VigilApp extends StatelessWidget {
  const VigilApp({super.key, required this.state, this.store});
  final AppState state;
  final SettingsStore? store;
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Vigil',
      theme: AppTheme.light,
      home: ShellScreen(state: state, store: store),
    );
  }
}

