import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'auth_service.dart';

class CloudVoiceService {
  CloudVoiceService(this.baseUrl, {AuthService? auth, http.Client? client})
      : _auth = auth,
        _client = client ?? http.Client();

  final String baseUrl;
  final AuthService? _auth;
  final http.Client _client;

  Map<String, String> get _headers {
    final headers = <String, String>{};
    final auth = _auth;
    if (auth != null) headers.addAll(auth.authHeaders);
    return headers;
  }

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  /// The speech engines the backend offers, with what is actually configured.
  Future<Map<String, dynamic>> engines() async {
    try {
      final res = await _client
          .get(_u('/api/voice/engines'), headers: _headers)
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const {};
      final body = jsonDecode(res.body);
      if (body is Map) return body.cast<String, dynamic>();
      return const {};
    } catch (_) {
      return const {};
    }
  }

  /// Sends a recorded clip to the backend, which runs AssemblyAI and returns
  /// the transcript. The provider key never reaches the phone.
  Future<String> transcribeFile(String path) async {
    if (path.isEmpty) return '';
    final file = File(path);
    if (!file.existsSync()) return '';
    final bytes = await file.readAsBytes();
    final res = await _client
        .post(
          _u('/api/voice/stt'),
          headers: {..._headers, 'content-type': 'audio/mp4'},
          body: bytes,
        )
        .timeout(const Duration(seconds: 45));
    if (res.statusCode != 200) {
      throw Exception('cloud ASR returned HTTP ${res.statusCode}');
    }
    final body = jsonDecode(res.body);
    if (body is Map) return (body['text'] ?? '').toString().trim();
    return '';
  }
}
