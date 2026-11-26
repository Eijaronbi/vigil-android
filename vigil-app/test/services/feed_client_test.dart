// test/services/feed_client_test.dart
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:vigil_app/services/feed_client.dart';

void main() {
  test('constructs and closes without a WebSocket server', () {
    final fc = FeedClient('ws://localhost:9999/ws no-op (never connects)');
    fc.close(); // must not throw
    expect(fc, isNotNull);
  });

  test('start() emits JSON decoded maps fed over the channel', () async {
    final c1 = StreamChannelController<dynamic>();
    final fc = FeedClient('ws://irrelevant', channelFactory: () => c1.foreign);
    fc.start();
    final emitted = expectLater(
      fc.stream(),
      emits({'type': 'alert', 'text': 'new message'}),
    );
    c1.local.sink.add(jsonEncode({'type': 'alert', 'text': 'new message'}));
    await emitted.timeout(const Duration(seconds: 2));
    fc.close();
    await c1.local.sink.close();
  });

  test('drops invalid and non-map payloads without halting the stream',
      () async {
    final c1 = StreamChannelController<dynamic>();
    final fc = FeedClient('ws://irrelevant', channelFactory: () => c1.foreign);
    fc.start();
    final emitted = expectLater(fc.stream(), emits({'ok': true}));
    c1.local.sink.add('this is not json');
    c1.local.sink.add('42');
    c1.local.sink.add('[1, 2, 3]');
    c1.local.sink.add(jsonEncode({'ok': true}));
    await emitted.timeout(const Duration(seconds: 2));
    fc.close();
    await c1.local.sink.close();
  });

  test('channel error triggers the reconnect/backoff path', () async {
    final controllers = <StreamChannelController<dynamic>>[];
    var connects = 0;
    final fc = FeedClient('ws://irrelevant', channelFactory: () {
      connects++;
      final c = StreamChannelController<dynamic>();
      controllers.add(c);
      return c.foreign;
    });
    fc.stream().listen((_) {});
    fc.start();
    expect(connects, 1);
    controllers[0].local.sink.addError(StateError('connection dropped'));
    await Future<void>.delayed(const Duration(milliseconds: 3400));
    expect(connects, 2);
    fc.close();
  });

  test('close() stops the stream cleanly and is idempotent', () async {
    final c1 = StreamChannelController<dynamic>();
    final fc = FeedClient('ws://irrelevant', channelFactory: () => c1.foreign);
    final seen = <Map<String, dynamic>>[];
    fc.stream().listen(seen.add);
    fc.start();
    c1.local.sink.add(jsonEncode({'text': 'before close'}));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(seen, hasLength(1));
    fc.close();
    fc.close(); // idempotent
    c1.local.sink.add(jsonEncode({'text': 'after close'}));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(seen, hasLength(1));
    expect(seen.single['text'], 'before close');
    await c1.local.sink.close();
  });
}

