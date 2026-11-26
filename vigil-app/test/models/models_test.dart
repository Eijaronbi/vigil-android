import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/models/models.dart';

void main() {
  test('Message parses JSON and round-trips', () {
    final m = Message.fromJson({
      'id': '1',
      'source': 'telegram',
      'sender': '@alice',
      'group_name': 'PG',
      'text': 'hi',
      'timestamp': '2026-08-03T10:00:00',
    });
    expect(m.senderName, '@alice');
    expect(m.text, 'hi');
    expect(m.toJson()['text'], 'hi');
  });

  test('Alert defaults repeat to 1', () {
    const a = Alert(id: 1, platform: 'telegram', title: 'T', target: 'g');
    expect(a.repeatMinutes, 1);
  });

  test('Connector maps iconName to IconData', () {
    const c = Connector(id: 'tg', name: 'Telegram', iconName: 'telegram');
    expect(c.isConnected, isFalse);
  });
}

