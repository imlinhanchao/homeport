import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../storage/local_config_store.dart';

enum RefreshResult { refreshed, rejected, networkError }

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
  Future<RefreshResult>? _refreshInFlight;

  ApiClient({
    required this.baseUrl,
    this.accessToken = '',
    this.refreshToken = '',
    this.onTokensUpdated,
  });

  static Map<String, dynamic>? decodeJwtPayload(String token) {
    final parts = token.split('.');
    if (parts.length != 3 || parts[1].isEmpty) return null;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(decoded);
      if (payload is Map<String, dynamic>) return payload;
      if (payload is Map) return Map<String, dynamic>.from(payload);
    } catch (_) {}
    return null;
  }

  bool isAccessTokenExpiringSoon({Duration buffer = const Duration(seconds: 60)}) {
    if (accessToken.isEmpty) return true;
    final payload = decodeJwtPayload(accessToken);
    if (payload == null) return false;
    final exp = payload['exp'];
    if (exp is! num) return false;
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return exp.toInt() <= nowSec + buffer.inSeconds;
  }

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

  Future<RefreshResult> refreshAccessTokenWithStatus({
    Duration timeout = const Duration(seconds: 8),
  }) {
    final inflight = _refreshInFlight;
    if (inflight != null) return inflight;

    final future = _performRefresh(timeout);
    _refreshInFlight = future;
    future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
    return future;
  }

  Future<RefreshResult> _performRefresh(Duration timeout) async {
    if (refreshToken.isEmpty) return RefreshResult.rejected;
    try {
      final res = await _client
          .post(
            buildUri('/api/v1/auth/refresh'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'refresh_token': refreshToken}),
          )
          .timeout(timeout);
      if (res.statusCode == 401 || res.statusCode == 403) {
        return RefreshResult.rejected;
      }
      if (res.statusCode != 200) {
        return RefreshResult.networkError;
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final nextAccess = data['access_token'] as String? ?? '';
      final nextRefresh = data['refresh_token'] as String? ?? '';
      if (nextAccess.isEmpty) {
        return RefreshResult.networkError;
      }
      accessToken = nextAccess;
      refreshToken = nextRefresh;
      onTokensUpdated?.call(accessToken, refreshToken);
      return RefreshResult.refreshed;
    } catch (_) {
      return RefreshResult.networkError;
    }
  }

  Future<bool> _tryRefresh() async {
    return (await refreshAccessTokenWithStatus()) == RefreshResult.refreshed;
  }

  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool retryAuth = true,
    Duration? timeout,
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
    Future<http.Response> sendFuture;
    switch (method.toUpperCase()) {
      case 'GET':
        sendFuture = _client.get(uri, headers: headers);
        break;
      case 'POST':
        sendFuture = _client.post(uri, headers: headers, body: encodedBody);
        break;
      case 'PUT':
        sendFuture = _client.put(uri, headers: headers, body: encodedBody);
        break;
      case 'PATCH':
        sendFuture = _client.patch(uri, headers: headers, body: encodedBody);
        break;
      case 'DELETE':
        sendFuture = _client.delete(uri, headers: headers);
        break;
      default:
        throw ApiException('Unsupported method $method');
    }
    final res = timeout != null ? await sendFuture.timeout(timeout) : await sendFuture;

    if (res.statusCode == 401 && retryAuth && refreshToken.isNotEmpty) {
      final ok = await _tryRefresh();
      if (ok) {
        return request(method, path, body: body, retryAuth: false, timeout: timeout);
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
