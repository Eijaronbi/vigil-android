// lib/services/feed_client.dart
import 'dart:async';
import 'dart:convert';

import 'package:stream_channel/stream_channel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class FeedClient {
  FeedClient(this._url, {StreamChannel<dynamic> Function()? channelFactory})
      : _factory = channelFactory;
  final String _url;
  final StreamChannel<dynamic> Function()? _factory;
  final _controller = StreamController<Map<String, dynamic>>.broadcast();
  StreamChannel<dynamic>? _channel;
  Timer? _retry;
  bool _closed = false;

  Stream<Map<String, dynamic>> stream() => _controller.stream;

  void start() {
    if (_closed) return;
    try {
      _channel = _factory?.call() ?? WebSocketChannel.connect(Uri.parse(_url));
      _channel!.stream.listen(_onData,
          onError: (_) => _scheduleRetry(),
          onDone: _scheduleRetry,
          cancelOnError: true);
    } catch (_) {
      _scheduleRetry();
    }
  }

  void _onData(dynamic d) {
    if (_closed) return;
    if (d is String) {
      try {
        final m = jsonDecode(d);
        if (m is Map<String, dynamic>) _controller.add(m);
      } catch (_) {}
    }
  }

  void _scheduleRetry() {
    if (_closed) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 3), start);
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    try {
      _channel?.sink.close();
    } catch (_) {}
  }
}

