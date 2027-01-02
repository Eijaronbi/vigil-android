import 'package:flutter_test/flutter_test.dart';
import 'package:vigil_app/services/wake_policy.dart';
import 'package:vigil_app/services/command_centre.dart';
import 'package:vigil_app/services/device_capability_service.dart';

class Player extends DeviceCapabilityService {
  int? delta;
  @override
  Future<int?> mediaPosition() async => 30000;
  @override
  Future<bool> mediaSeek(int seconds) async {
    delta = seconds;
    return true;
  }
}

class Navigation extends DeviceCapabilityService {
  final events = <String>[];
  bool enabled = true;
  @override
  Future<bool> checkSetting(String kind) async => enabled;
  @override
  Future<bool> openSetting(String kind) async {
    events.add(kind);
    return true;
  }
  @override
  Future<bool> launchApp(String packageName) async {
    events.add(packageName);
    return true;
  }
  @override
  Future<bool> navigateFacebook(String action) async {
    events.add(action);
    return true;
  }
}

void main() {
  test('missing accessibility opens its system page before navigation', () async {
    final device = Navigation()..enabled = false;
    await CommandCentre(capabilities: device).run('open Facebook and tap notifications', interactive: true);
    expect(device.events, ['accessibility']);
  });
  test('FR-RAMP-07 unlinked orders cannot fall through to an agent', () async {
    final device = Navigation();
    final router = CommandCentre(capabilities: device);
    for (final text in ['buy 50 USDT', 'sell BTC via P2P', 'pay via Opay']) {
      final result = await router.run(text, interactive: true);
      expect(result.spoken, contains('No transaction'));
    }
    expect(device.events, isEmpty);
  });
  test('FR-VOICE-20 compound actions require interactive mode and a reviewed sequence', () async {
    final device = Navigation();
    final router = CommandCentre(capabilities: device);
    const request = 'open Facebook and tap notifications then scroll down';
    await router.run(request);
    await router.run('open Facebook and post a message', interactive: true);
    expect(device.events, isEmpty);
    await router.run(request, interactive: true);
    expect(device.events, ['com.facebook.katana', 'notifications', 'down']);
  });
  test('FR-VOICE-01 exact custom phrase, punctuation and ambient speech', () {
    String? hear(String text) => WakePolicy.command(text, 'Hey Vigil', locked: false);
    expect(hear('HEY  Vigil, open Facebook.'), 'open Facebook');
    expect(hear('Hey Vigilant open Facebook'), isNull);
    expect(hear('open Facebook'), isNull);
    expect(hear('Hey Vigil'), isNull);
  });
  test('FR-VOICE-17 locked commands reject private and chained actions', () {
    String? hear(String text) => WakePolicy.command('Vigil $text', 'Vigil', locked: true);
    expect(hear('battery'), 'battery');
    for (final text in ['send message', 'yes', 'buy bitcoin', 'volume up and call David', 'read screen']) {
      expect(hear(text), isNull);
    }
  });
  test('FR-VOICE-12 spoken absolute minutes and relative seconds', () async {
    final player = Player();
    final router = CommandCentre(capabilities: player);
    await router.run('forward to three minutes', allowLlm: false);
    expect(player.delta, 150);
    await router.run('rewind twenty seconds', allowLlm: false);
    expect(player.delta, -20);
  });
}
