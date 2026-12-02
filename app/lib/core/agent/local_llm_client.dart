import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../storage/local_vault_store.dart';

class LlmToolSpec {
  final String name;
  final String description;
  final Map<String, dynamic> parameters;

  const LlmToolSpec({
    required this.name,
    required this.description,
    required this.parameters,
  });
}

class LlmToolCall {
  final String id;
  final String name;
  final String arguments;

  const LlmToolCall({
    required this.id,
    required this.name,
    required this.arguments,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'arguments': arguments,
      };

  factory LlmToolCall.fromJson(Map<String, dynamic> j) => LlmToolCall(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        arguments: j['arguments'] as String? ?? '{}',
      );
}

class LlmCompletionResponse {
  final String content;
  final List<LlmToolCall> toolCalls;

  const LlmCompletionResponse({
    required this.content,
    this.toolCalls = const [],
  });
}

/// Pure-Dart HTTP client supporting OpenAI-compatible, Anthropic Claude, and Google Gemini APIs.
class LocalLlmClient {
  final http.Client _client;

  LocalLlmClient({http.Client? client}) : _client = client ?? http.Client();

  String _trimSlash(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  Future<Map<String, dynamic>> testProvider(
    VaultLlmProvider provider,
    String apiKey,
  ) async {
    try {
      final resp = await streamCompletion(
        provider: provider,
        apiKey: apiKey,
        model: provider.defaultModel,
        messages: const [
          {'role': 'user', 'content': 'Reply with exactly: OK'},
        ],
        tools: const [],
        onDelta: (_) {},
      );
      return {'ok': true, 'reply': resp.content.trim()};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<LlmCompletionResponse> streamCompletion({
    required VaultLlmProvider provider,
    required String apiKey,
    required String model,
    required List<Map<String, dynamic>> messages,
    required List<LlmToolSpec> tools,
    required void Function(String delta) onDelta,
  }) async {
    switch (provider.providerType) {
      case 'anthropic':
        return _callAnthropic(provider, apiKey, model, messages, tools, onDelta);
      case 'gemini':
        return _callGemini(provider, apiKey, model, messages, tools, onDelta);
      default:
        return _callOpenAi(provider, apiKey, model, messages, tools, onDelta);
    }
  }

  Future<LlmCompletionResponse> _callOpenAi(
    VaultLlmProvider provider,
    String apiKey,
    String model,
    List<Map<String, dynamic>> messages,
    List<LlmToolSpec> tools,
    void Function(String delta) onDelta,
  ) async {
    final base = _trimSlash(
      provider.baseUrl.isEmpty ? 'https://api.openai.com/v1' : provider.baseUrl,
    );
    final url = base.endsWith('/chat/completions') ? base : '$base/chat/completions';

    final openAiMsgs = <Map<String, dynamic>>[];
    for (final m in messages) {
      final role = m['role'] as String? ?? 'user';
      if (role == 'tool') {
        openAiMsgs.add({
          'role': 'tool',
          'tool_call_id': m['tool_call_id'] ?? '',
          'content': m['content'] ?? '',
        });
      } else if (role == 'assistant' && m['tool_calls'] is List && (m['tool_calls'] as List).isNotEmpty) {
        final tcs = (m['tool_calls'] as List).map((t) {
          final tc = t as Map<String, dynamic>;
          return {
            'id': tc['id'],
            'type': 'function',
            'function': {
              'name': tc['name'],
              'arguments': tc['arguments'] ?? '{}',
            },
          };
        }).toList();
        openAiMsgs.add({
          'role': 'assistant',
          'content': m['content'] ?? '',
          'tool_calls': tcs,
        });
      } else {
        openAiMsgs.add({
          'role': role,
          'content': m['content'] ?? '',
        });
      }
    }

    final body = <String, dynamic>{
      'model': model,
      'messages': openAiMsgs,
      'stream': true,
    };
    if (tools.isNotEmpty) {
      body['tools'] = tools
          .map((t) => {
                'type': 'function',
                'function': {
                  'name': t.name,
                  'description': t.description,
                  'parameters': t.parameters,
                },
              })
          .toList();
    }

    final req = http.Request('POST', Uri.parse(url));
    req.headers['Content-Type'] = 'application/json';
    if (apiKey.isNotEmpty) {
      req.headers['Authorization'] = 'Bearer $apiKey';
    }
    req.body = jsonEncode(body);

    final streamed = await _client.send(req).timeout(const Duration(seconds: 60));
    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      final errBody = await streamed.stream.bytesToString();
      throw Exception('LLM HTTP ${streamed.statusCode}: $errBody');
    }

    final contentBuf = StringBuffer();
    final tcMap = <int, ({String id, String name, StringBuffer args})>{};
    var buffer = '';

    await for (final chunk in streamed.stream.transform(utf8.decoder)) {
      buffer += chunk;
      final lines = buffer.split('\n');
      buffer = lines.removeLast();
      for (final rawLine in lines) {
        final line = rawLine.replaceAll('\r', '').trim();
        if (!line.startsWith('data:')) continue;
        final dataStr = line.substring(5).trim();
        if (dataStr == '[DONE]' || dataStr.isEmpty) continue;
        final parsed = jsonDecode(dataStr);
        if (parsed is! Map<String, dynamic>) continue;
        final choices = parsed['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final delta = (choices.first as Map<String, dynamic>)['delta'] as Map<String, dynamic>?;
        if (delta == null) continue;
        final txt = delta['content'] as String?;
        if (txt != null && txt.isNotEmpty) {
          contentBuf.write(txt);
          onDelta(txt);
        }
        final tcs = delta['tool_calls'] as List?;
        if (tcs != null) {
          for (final rawTc in tcs) {
            if (rawTc is! Map<String, dynamic>) continue;
            final idx = (rawTc['index'] as num?)?.toInt() ?? 0;
            final fn = rawTc['function'] as Map<String, dynamic>?;
            final cur = tcMap[idx];
            final nextId = (rawTc['id'] as String?) ?? cur?.id ?? 'call_$idx';
            final nextName = (fn?['name'] as String?) ?? cur?.name ?? '';
            final argsBuf = cur?.args ?? StringBuffer();
            if (fn?['arguments'] is String) {
              argsBuf.write(fn!['arguments'] as String);
            }
            tcMap[idx] = (id: nextId, name: nextName, args: argsBuf);
          }
        }
      }
    }

    if (contentBuf.isEmpty && tcMap.isEmpty && buffer.trim().startsWith('{')) {
      try {
        final parsed = jsonDecode(buffer.trim());
        if (parsed is Map<String, dynamic>) {
          final choices = parsed['choices'] as List?;
          if (choices != null && choices.isNotEmpty) {
            final msg = (choices.first as Map<String, dynamic>)['message'] as Map<String, dynamic>?;
            final content = msg?['content'] as String? ?? '';
            if (content.isNotEmpty) {
              contentBuf.write(content);
              onDelta(content);
            }
            final rawTcs = msg?['tool_calls'] as List?;
            if (rawTcs != null) {
              final calls = <LlmToolCall>[];
              for (var i = 0; i < rawTcs.length; i++) {
                final tc = rawTcs[i] as Map<String, dynamic>;
                final fn = tc['function'] as Map<String, dynamic>?;
                calls.add(LlmToolCall(
                  id: tc['id'] as String? ?? 'call_$i',
                  name: fn?['name'] as String? ?? '',
                  arguments: fn?['arguments'] as String? ?? '{}',
                ));
              }
              return LlmCompletionResponse(content: contentBuf.toString(), toolCalls: calls);
            }
          }
        }
      } catch (_) {}
    }

    final sortedKeys = tcMap.keys.toList()..sort();
    final calls = [
      for (final k in sortedKeys)
        LlmToolCall(
          id: tcMap[k]!.id,
          name: tcMap[k]!.name,
          arguments: tcMap[k]!.args.toString().isEmpty ? '{}' : tcMap[k]!.args.toString(),
        ),
    ];
    return LlmCompletionResponse(content: contentBuf.toString(), toolCalls: calls);
  }

  Future<LlmCompletionResponse> _callAnthropic(
    VaultLlmProvider provider,
    String apiKey,
    String model,
    List<Map<String, dynamic>> messages,
    List<LlmToolSpec> tools,
    void Function(String delta) onDelta,
  ) async {
    final base = _trimSlash(
      provider.baseUrl.isEmpty ? 'https://api.anthropic.com' : provider.baseUrl,
    );
    final url = base.endsWith('/v1/messages') ? base : '$base/v1/messages';

    var sysPrompt = '';
    final anthropicMsgs = <Map<String, dynamic>>[];
    for (final m in messages) {
      final role = m['role'] as String? ?? 'user';
      if (role == 'system') {
        sysPrompt = m['content'] as String? ?? '';
        continue;
      }
      if (role == 'tool') {
        anthropicMsgs.add({
          'role': 'user',
          'content': [
            {
              'type': 'tool_result',
              'tool_use_id': m['tool_call_id'] ?? '',
              'content': m['content'] ?? '',
            },
          ],
        });
      } else if (role == 'assistant' && m['tool_calls'] is List && (m['tool_calls'] as List).isNotEmpty) {
        final blocks = <Map<String, dynamic>>[];
        final txt = m['content'] as String? ?? '';
        if (txt.isNotEmpty) blocks.add({'type': 'text', 'text': txt});
        for (final t in (m['tool_calls'] as List)) {
          final tc = t as Map<String, dynamic>;
          Map<String, dynamic> inputMap = {};
          try {
            inputMap = jsonDecode(tc['arguments'] as String? ?? '{}') as Map<String, dynamic>;
          } catch (_) {}
          blocks.add({
            'type': 'tool_use',
            'id': tc['id'],
            'name': tc['name'],
            'input': inputMap,
          });
        }
        anthropicMsgs.add({'role': 'assistant', 'content': blocks});
      } else {
        anthropicMsgs.add({'role': role, 'content': m['content'] ?? ''});
      }
    }

    final body = <String, dynamic>{
      'model': model,
      'max_tokens': 4096,
      if (sysPrompt.isNotEmpty) 'system': sysPrompt,
      'messages': anthropicMsgs,
    };
    if (tools.isNotEmpty) {
      body['tools'] = tools
          .map((t) => {
                'name': t.name,
                'description': t.description,
                'input_schema': t.parameters,
              })
          .toList();
    }

    final res = await _client
        .post(
          Uri.parse(url),
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': apiKey,
            'anthropic-version': '2023-06-01',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Anthropic HTTP ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final blocks = (data['content'] as List?) ?? [];
    final txtBuf = StringBuffer();
    final calls = <LlmToolCall>[];
    for (final b in blocks) {
      if (b is! Map<String, dynamic>) continue;
      if (b['type'] == 'text') {
        final t = b['text'] as String? ?? '';
        txtBuf.write(t);
        if (t.isNotEmpty) onDelta(t);
      } else if (b['type'] == 'tool_use') {
        calls.add(LlmToolCall(
          id: b['id'] as String? ?? 'tool_${calls.length}',
          name: b['name'] as String? ?? '',
          arguments: jsonEncode(b['input'] ?? const {}),
        ));
      }
    }
    return LlmCompletionResponse(content: txtBuf.toString(), toolCalls: calls);
  }

  Future<LlmCompletionResponse> _callGemini(
    VaultLlmProvider provider,
    String apiKey,
    String model,
    List<Map<String, dynamic>> messages,
    List<LlmToolSpec> tools,
    void Function(String delta) onDelta,
  ) async {
    final base = _trimSlash(
      provider.baseUrl.isEmpty
          ? 'https://generativelanguage.googleapis.com/v1beta'
          : provider.baseUrl,
    );
    final url = '$base/models/$model:generateContent?key=${Uri.encodeQueryComponent(apiKey)}';

    var sysPrompt = '';
    final contents = <Map<String, dynamic>>[];
    for (final m in messages) {
      final role = m['role'] as String? ?? 'user';
      if (role == 'system') {
        sysPrompt = m['content'] as String? ?? '';
        continue;
      }
      if (role == 'tool') {
        contents.add({
          'role': 'user',
          'parts': [
            {
              'functionResponse': {
                'name': m['tool_name'] ?? 'tool',
                'response': {'result': m['content'] ?? ''},
              },
            },
          ],
        });
      } else if (role == 'assistant' && m['tool_calls'] is List && (m['tool_calls'] as List).isNotEmpty) {
        final parts = <Map<String, dynamic>>[];
        final txt = m['content'] as String? ?? '';
        if (txt.isNotEmpty) parts.add({'text': txt});
        for (final t in (m['tool_calls'] as List)) {
          final tc = t as Map<String, dynamic>;
          Map<String, dynamic> argsMap = {};
          try {
            argsMap = jsonDecode(tc['arguments'] as String? ?? '{}') as Map<String, dynamic>;
          } catch (_) {}
          parts.add({
            'functionCall': {
              'name': tc['name'],
              'args': argsMap,
            },
          });
        }
        contents.add({'role': 'model', 'parts': parts});
      } else {
        contents.add({
          'role': role == 'assistant' ? 'model' : 'user',
          'parts': [
            {'text': m['content'] ?? ''},
          ],
        });
      }
    }

    final body = <String, dynamic>{
      'contents': contents,
      if (sysPrompt.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': sysPrompt},
          ],
        },
      if (tools.isNotEmpty)
        'tools': [
          {
            'functionDeclarations': tools
                .map((t) => {
                      'name': t.name,
                      'description': t.description,
                      'parameters': t.parameters,
                    })
                .toList(),
          },
        ],
    };

    final res = await _client
        .post(
          Uri.parse(url),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 60));
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Gemini HTTP ${res.statusCode}: ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final candidates = (data['candidates'] as List?) ?? [];
    final txtBuf = StringBuffer();
    final calls = <LlmToolCall>[];
    if (candidates.isNotEmpty) {
      final parts = ((candidates.first as Map)['content']?['parts'] as List?) ?? [];
      for (final p in parts) {
        if (p is! Map<String, dynamic>) continue;
        if (p['text'] is String) {
          final t = p['text'] as String;
          txtBuf.write(t);
          if (t.isNotEmpty) onDelta(t);
        } else if (p['functionCall'] is Map<String, dynamic>) {
          final fc = p['functionCall'] as Map<String, dynamic>;
          calls.add(LlmToolCall(
            id: 'gemini_call_${calls.length}_${DateTime.now().millisecondsSinceEpoch}',
            name: fc['name'] as String? ?? '',
            arguments: jsonEncode(fc['args'] ?? const {}),
          ));
        }
      }
    }
    return LlmCompletionResponse(content: txtBuf.toString(), toolCalls: calls);
  }
}
