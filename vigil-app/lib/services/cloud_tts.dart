import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class CloudTts {
  CloudTts({
    Uri? base,
    Map<String, String> Function()? headers,
    http.Client? client,
  })  : _base = base,
        _headers = headers,
        _http = client ?? http.Client();

  final Uri? _base;
  final Map<String, String> Function()? _headers;
  final http.Client _http;

  static const _channel = MethodChannel('com.vigil/native');
  static const _baseKey = 'vigil.base_url';
  static const _failuresBeforeOffline = 3;

  int _failures = 0;
  bool _offline = false;
  String? _lastPath;

  bool get cloudEnabled => !_offline;

  Future<Uri?> _resolveBase() async {
    if (_base != null) return _base;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_baseKey);
    if (stored == null || stored.isEmpty) return null;
    String url = stored;
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return Uri.tryParse(url);
  }

  Map<String, String> _resolveHeaders() {
    final h = <String, String>{'Content-Type': 'application/json'};
    if (_headers != null) h.addAll(_headers!());
    return h;
  }

  Future<bool> speak(String text) async {
    if (_offline || text.trim().isEmpty) return false;
    try {
      final base = await _resolveBase();
      if (base == null) {
        _markOffline();
        return false;
      }
      final uri = base.replace(path: '${base.path}/api/voice/tts');
      final resp = await _http
          .post(uri, headers: _resolveHeaders(), body: '{"text": ${_json(text)}}')
          .timeout(const Duration(seconds: 20));

      if (resp.statusCode == 503) {
        _markOffline();
        return false;
      }
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) {
        _noteFailure();
        return false;
      }

      final path = await _writeTemp(resp.bodyBytes);
      if (path == null) {
        _noteFailure();
        return false;
      }
      _lastPath = path;
      _failures = 0;
      final played = await _channel
              .invokeMethod<bool>('audio_play_file', {'path': path}) ??
          false;
      if (!played) _noteFailure();
      return played;
    } catch (_) {
      _noteFailure();
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _channel.invokeMethod<bool>('audio_stop');
    } catch (_) {}
  }

  void _noteFailure() {
    _failures++;
    if (_failures >= _failuresBeforeOffline) _markOffline();
  }

  void _markOffline() {
    _offline = true;
  }

  Future<String?> _writeTemp(List<int> bytes) async {
    try {
      final dir = await Directory.systemTemp.createTemp('vigil_tts_');
      final file = File('${dir.path}${Platform.pathSeparator}speech.wav');
      await file.writeAsBytes(bytes, flush: true);
      return file.path;
    } catch (_) {
      return null;
    }
  }

  static String _json(String value) {
    final escaped = value
        .replaceAll('\\', '\\\\')
        .replaceAll('"', '\\"')
        .replaceAll('\n', '\\n')
        .replaceAll('\r', '\\r')
        .replaceAll('\t', '\\t');
    return '"$escaped"';
  }

  void dispose() {
    _http.close();
    final path = _lastPath;
    if (path != null) {
      try {
        File(path).parent.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
