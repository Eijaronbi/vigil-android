import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/api/mock_api_client.dart';
import 'package:vigil_app/main.dart';
import 'package:vigil_app/state/app_state.dart';

void main() {
  testWidgets('VigilApp renders without error', (tester) async {
    final state = AppState(MockApiClient());
    await state.init();
    await tester.pumpWidget(VigilApp(state: state));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(VigilApp), findsOneWidget);
    state.dispose();
  });
}
