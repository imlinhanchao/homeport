import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../storage/local_config_store.dart';

class ApiException implements Exception {
  final String message;
  final int statusCode;
  ApiException(this.message, [this.statusCode = 0]);
  @override
  String toString() => message;
}

class SseEvent {
  final String event;
  final dynamic data;
  SseEvent(this.event, this.data);
}

class ApiClient {
  String baseUrl;
  String accessToken;
  String refreshToken;
  final void Function(String access, String refresh)? onTokensUpdated;
  final http.Client _client = http.Client();

  ApiClient({
    required this.baseUrl,
    this.accessToken = '',
    this.refreshToken = '',
    this.onTokensUpdated,
  });

  String normalizeBase(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    return u;
  }

  Uri buildUri(String path) => Uri.parse('${normalizeBase(baseUrl)}$path');

  Uri buildWsUri(String path) {
    final httpUri = buildUri(path);
    final scheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    final qp = Map<String, String>.from(httpUri.queryParameters);
    if (accessToken.isNotEmpty) {
      qp['token'] = accessToken;
    }
    return httpUri.replace(scheme: scheme, queryParameters: qp);
  }

  Future<bool> _tryRefresh() async {
    if (refreshToken.isEmpty) return false;
    try {
      final res = await _client.post(
        buildUri('/api/v1/auth/refresh'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'refresh_token': refreshToken}),
      );
      if (res.statusCode != 200) return false;
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      accessToken = data['access_token'] as String? ?? '';
      refreshToken = data['refresh_token'] as String? ?? '';
      onTokensUpdated?.call(accessToken, refreshToken);
      return accessToken.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool retryAuth = true,
  }) async {
    final headers = <String, String>{};
    if (accessToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $accessToken';
    }
    String? encodedBody;
    if (body != null) {
      headers['Content-Type'] = 'application/json';
      encodedBody = body is String ? body : jsonEncode(body);
    }

    final uri = buildUri(path);
    http.Response res;
    switch (method.toUpperCase()) {
      case 'GET':
        res = await _client.get(uri, headers: headers);
        break;
      case 'POST':
        res = await _client.post(uri, headers: headers, body: encodedBody);
        break;
      case 'PUT':
        res = await _client.put(uri, headers: headers, body: encodedBody);
        break;
      case 'PATCH':
        res = await _client.patch(uri, headers: headers, body: encodedBody);
        break;
      case 'DELETE':
        res = await _client.delete(uri, headers: headers);
        break;
      default:
        throw ApiException('Unsupported method $method');
    }

    if (res.statusCode == 401 && retryAuth && refreshToken.isNotEmpty) {
      final ok = await _tryRefresh();
      if (ok) {
        return request(method, path, body: body, retryAuth: false);
      }
    }

    if (res.statusCode < 200 || res.statusCode >= 300) {
      var msg = 'HTTP ${res.statusCode}';
      try {
        final parsed = jsonDecode(res.body);
        if (parsed is Map && parsed['error'] != null) {
          msg = parsed['error'].toString();
        }
      } catch (_) {}
      throw ApiException(msg, res.statusCode);
    }

    if (res.body.isEmpty) return null;
    try {
      return jsonDecode(res.body);
    } catch (_) {
      return res.body;
    }
  }

  Future<dynamic> uploadBytes(String path, String dir, String filename, List<int> bytes) async {
    final req = http.MultipartRequest('POST', buildUri(path));
    if (accessToken.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $accessToken';
    }
    req.fields['dir'] = dir;
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await _client.send(req);
    final res = await http.Response.fromStream(streamed);
    if (res.statusCode >= 400) {
      throw ApiException('Upload failed (${res.statusCode}): ${res.body}', res.statusCode);
    }
    return jsonDecode(res.body);
  }

  Future<List<int>> downloadBytes(String path) async {
    final headers = <String, String>{};
    if (accessToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $accessToken';
    }
    final res = await _client.get(buildUri(path), headers: headers);
    if (res.statusCode == 401 && refreshToken.isNotEmpty) {
      final ok = await _tryRefresh();
      if (ok) {
        return downloadBytes(path);
      }
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw ApiException('Download failed (${res.statusCode})', res.statusCode);
    }
    return res.bodyBytes;
  }

  Stream<SseEvent> postSSE(String path, Map<String, dynamic> body) async* {
    final req = http.Request('POST', buildUri(path));
    req.headers['Content-Type'] = 'application/json';
    if (accessToken.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $accessToken';
    }
    req.body = jsonEncode(body);

    var streamed = await _client.send(req);
    if (streamed.statusCode == 401 && refreshToken.isNotEmpty) {
      final ok = await _tryRefresh();
      if (ok) {
        final retryReq = http.Request('POST', buildUri(path));
        retryReq.headers['Content-Type'] = 'application/json';
        retryReq.headers['Authorization'] = 'Bearer $accessToken';
        retryReq.body = jsonEncode(body);
        streamed = await _client.send(retryReq);
      }
    }

    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      final errBody = await streamed.stream.bytesToString();
      throw ApiException(errBody.isNotEmpty ? errBody : 'SSE HTTP ${streamed.statusCode}', streamed.statusCode);
    }

    var currentEvent = 'message';
    var buffer = '';
    await for (final chunk in streamed.stream.transform(utf8.decoder)) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast();
      for (final rawLine in lines) {
        final line = rawLine.replaceAll('\r', '');
        if (line.startsWith('event:')) {
          currentEvent = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          final dataStr = line.substring(5).trim();
          dynamic parsed = dataStr;
          try {
            parsed = jsonDecode(dataStr);
          } catch (_) {}
          yield SseEvent(currentEvent, parsed);
        }
      }
    }
  }
}

Future<void> persistClientConfig(AppLocalConfig cfg) => LocalConfigStore.save(cfg);
