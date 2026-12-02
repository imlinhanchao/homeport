import 'dart:async';
import 'dart:convert';
import '../api/api_client.dart';
import '../ssh/direct_metrics_collector.dart';
import '../ssh/direct_sftp_service.dart';
import '../ssh/direct_ssh_pool.dart';
import '../storage/local_vault_store.dart';
import 'command_safety.dart';
import 'local_llm_client.dart';

/// Client-side ReAct ops agent using DirectSshPool, DirectSftpService, and CommandSafety.
class LocalAgentRunner {
  final LocalVaultStore vault;
  final DirectSshPool sshPool;
  final DirectMetricsCollector metricsCollector;
  final DirectSftpService sftpService;
  final LocalLlmClient llmClient;

  LocalAgentRunner({
    required this.vault,
    required this.sshPool,
    required this.metricsCollector,
    required this.sftpService,
    LocalLlmClient? llmClient,
  }) : llmClient = llmClient ?? LocalLlmClient();

  static const List<LlmToolSpec> _toolSpecs = [
    LlmToolSpec(
      name: 'list_servers',
      description: 'List all managed servers with IDs, hostnames, OS type, and status.',
      parameters: {'type': 'object', 'properties': <String, dynamic>{}},
    ),
    LlmToolSpec(
      name: 'get_server_metrics',
      description: 'Fetch latest or live CPU, load, memory, disk, and network metrics for a server.',
      parameters: {
        'type': 'object',
        'properties': {
          'server_id': {'type': 'string', 'description': 'Target server ID'},
        },
        'required': ['server_id'],
      },
    ),
    LlmToolSpec(
      name: 'execute_command',
      description: 'Execute a shell or PowerShell command on a managed server via direct SSH.',
      parameters: {
        'type': 'object',
        'properties': {
          'server_id': {'type': 'string', 'description': 'Target server ID'},
          'command': {'type': 'string', 'description': 'Shell or PowerShell command'},
          'use_sudo': {'type': 'boolean', 'description': 'Run with sudo on Linux/macOS if needed'},
        },
        'required': ['server_id', 'command'],
      },
    ),
    LlmToolSpec(
      name: 'read_remote_file',
      description: 'Read a text configuration or log file (<=2MB) from a managed server via SFTP.',
      parameters: {
        'type': 'object',
        'properties': {
          'server_id': {'type': 'string', 'description': 'Target server ID'},
          'path': {'type': 'string', 'description': 'Remote file path'},
        },
        'required': ['server_id', 'path'],
      },
    ),
  ];

  Stream<SseEvent> chat(String conversationId, Map<String, dynamic> body) async* {
    await vault.load();
    final conv = vault.getAgentConversation(conversationId);
    if (conv == null) {
      yield SseEvent('error', {'message': '本地对话不存在'});
      return;
    }

    final userMessage = (body['message'] as String? ?? '').trim();
    if ((body['server_id'] as String?) != null) {
      conv['server_id'] = body['server_id'];
    }
    if ((body['provider_id'] as String? ?? '').isNotEmpty) {
      conv['provider_id'] = body['provider_id'];
    }
    if ((body['safety_mode'] as String? ?? '').isNotEmpty) {
      conv['safety_mode'] = body['safety_mode'];
    }

    final msgs = _messagesOf(conv);
    if (userMessage.isNotEmpty) {
      msgs.add({
        'id': LocalVaultStore.newId(),
        'role': 'user',
        'content': userMessage,
        'created_at': LocalVaultStore.nextTimestamp(),
      });
      final title = conv['title'] as String? ?? '';
      if (title.isEmpty || title == 'New Session' || title == 'Global Ops' || title == 'App Assistant') {
        conv['title'] = userMessage.length > 32 ? '${userMessage.substring(0, 32)}...' : userMessage;
      }
      conv['updated_at'] = LocalVaultStore.nextTimestamp();
      await vault.saveAgentConversation(conv);
    }

    yield* _continueLoop(conv);
  }

  Stream<SseEvent> resolveApproval(String approvalId, Map<String, dynamic> body) async* {
    await vault.load();
    Map<String, dynamic>? targetConv;
    Map<String, dynamic>? approval;

    for (final c in vault.agentConversations) {
      final list = ((c['pending_approvals'] as List?) ?? []).cast<Map<String, dynamic>>();
      final found = list.where((a) => a['id'] == approvalId).firstOrNull;
      if (found != null) {
        targetConv = c;
        approval = found;
        break;
      }
    }

    if (targetConv == null || approval == null) {
      yield SseEvent('error', {'message': '未找到待审批命令记录'});
      return;
    }

    final action = body['action'] as String? ?? 'reject';
    final modified = (body['modified_command'] as String? ?? '').trim();
    final finalCmd = modified.isNotEmpty ? modified : (approval['command'] as String? ?? '');
    final callId = approval['call_id'] as String? ?? '';
    final serverId = approval['server_id'] as String? ?? '';
    final msgs = _messagesOf(targetConv);

    final pending = ((targetConv['pending_approvals'] as List?) ?? []).cast<Map<String, dynamic>>();
    pending.removeWhere((a) => a['id'] == approvalId);

    if (action == 'reject') {
      final outJson = jsonEncode({
        'status': 'rejected',
        'message': 'Operator rejected execution of this command.',
      });
      msgs.add({
        'id': LocalVaultStore.newId(),
        'role': 'tool',
        'tool_call_id': callId,
        'tool_name': 'execute_command',
        'content': outJson,
      });
      await vault.saveAgentConversation(targetConv);
      yield SseEvent('tool_result', {
        'call_id': callId,
        'tool': 'execute_command',
        'output': outJson,
      });
      yield* _continueLoop(targetConv);
      return;
    }

    final safety = CommandSafety.classifyCommand(finalCmd);
    if (safety.level == RiskLevel.blocked) {
      final outJson = jsonEncode({
        'error': 'command blocked by security policy: ${safety.reason}',
      });
      msgs.add({
        'id': LocalVaultStore.newId(),
        'role': 'tool',
        'tool_call_id': callId,
        'tool_name': 'execute_command',
        'content': outJson,
      });
      await vault.saveAgentConversation(targetConv);
      yield SseEvent('tool_result', {
        'call_id': callId,
        'tool': 'execute_command',
        'output': outJson,
      });
      yield* _continueLoop(targetConv);
      return;
    }

    String outJson;
    try {
      final res = await sshPool.runCommand(
        serverId,
        finalCmd,
        timeout: const Duration(seconds: 45),
        useSudo: approval['use_sudo'] == true,
      );
      outJson = jsonEncode({'output': res.output, 'exit_code': res.exitCode});
    } catch (e) {
      outJson = jsonEncode({'error': e.toString()});
    }

    msgs.add({
      'id': LocalVaultStore.newId(),
      'role': 'tool',
      'tool_call_id': callId,
      'tool_name': 'execute_command',
      'content': outJson,
    });
    await vault.saveAgentConversation(targetConv);
    yield SseEvent('tool_result', {
      'call_id': callId,
      'tool': 'execute_command',
      'output': outJson,
    });
    yield* _continueLoop(targetConv);
  }

  Stream<SseEvent> _continueLoop(Map<String, dynamic> conv) async* {
    final providerId = conv['provider_id'] as String? ?? '';
    final prov = vault.getLlmProvider(providerId) ??
        vault.llmProviders.where((p) => p.isDefault).firstOrNull ??
        vault.llmProviders.firstOrNull;
    if (prov == null) {
      yield SseEvent('error', {'message': '尚未配置 AI 模型渠道，请先在「设置 -> AI 模型渠道」添加'});
      return;
    }
    final apiKey = vault.decryptProviderApiKey(prov);
    final safetyMode = conv['safety_mode'] as String? ?? 'smart';
    final targetServerId = conv['server_id'] as String? ?? '';
    final sysPrompt = _buildSystemPrompt(targetServerId, safetyMode);
    final msgs = _messagesOf(conv);

    const maxSteps = 8;
    for (var step = 0; step < maxSteps; step++) {
      final history = <Map<String, dynamic>>[
        {'role': 'system', 'content': sysPrompt},
        ...msgs,
      ];

      final deltaController = StreamController<String>();
      final respFuture = llmClient.streamCompletion(
        provider: prov,
        apiKey: apiKey,
        model: prov.defaultModel,
        messages: history,
        tools: _toolSpecs,
        onDelta: (d) {
          if (!deltaController.isClosed) deltaController.add(d);
        },
      ).whenComplete(() {
        if (!deltaController.isClosed) deltaController.close();
      });

      await for (final d in deltaController.stream) {
        yield SseEvent('delta', {'text': d});
      }

      LlmCompletionResponse resp;
      try {
        resp = await respFuture;
      } catch (e) {
        yield SseEvent('error', {'message': e.toString()});
        return;
      }

      msgs.add({
        'id': LocalVaultStore.newId(),
        'role': 'assistant',
        'content': resp.content,
        if (resp.toolCalls.isNotEmpty)
          'tool_calls': resp.toolCalls.map((t) => t.toJson()).toList(),
      });
      await vault.saveAgentConversation(conv);

      if (resp.toolCalls.isEmpty) {
        yield SseEvent('done', {'conversation_id': conv['id']});
        return;
      }

      for (final tc in resp.toolCalls) {
        yield SseEvent('tool_call', {
          'call_id': tc.id,
          'tool': tc.name,
          'arguments': tc.arguments,
        });

        final res = await _executeOrGateTool(conv, tc, safetyMode);
        if (res.approval != null) {
          final pending = ((conv['pending_approvals'] as List?) ?? []).cast<Map<String, dynamic>>();
          pending.add(res.approval!);
          conv['pending_approvals'] = pending;
          await vault.saveAgentConversation(conv);
          yield SseEvent('approval_required', res.approval);
          return;
        }

        msgs.add({
          'id': LocalVaultStore.newId(),
          'role': 'tool',
          'tool_call_id': tc.id,
          'tool_name': tc.name,
          'content': res.output,
        });
        await vault.saveAgentConversation(conv);
        yield SseEvent('tool_result', {
          'call_id': tc.id,
          'tool': tc.name,
          'output': res.output,
        });
      }
    }

    yield SseEvent('done', {'conversation_id': conv['id'], 'max_steps_reached': true});
  }

  Future<({Map<String, dynamic>? approval, String output})> _executeOrGateTool(
    Map<String, dynamic> conv,
    LlmToolCall tc,
    String safetyMode,
  ) async {
    Map<String, dynamic> args = {};
    try {
      final decoded = jsonDecode(tc.arguments);
      if (decoded is Map<String, dynamic>) args = decoded;
    } catch (_) {}

    final convServerId = conv['server_id'] as String? ?? '';

    switch (tc.name) {
      case 'list_servers':
        final list = vault.servers
            .where((s) => !s.isLocal)
            .map((s) => {
                  'id': s.id,
                  'name': s.name,
                  'host': s.host,
                  'port': s.port,
                  'os_type': s.osType,
                  'os_info': s.osInfo,
                  'status': s.status,
                })
            .toList();
        return (approval: null, output: jsonEncode(list));

      case 'get_server_metrics':
        final sid = (args['server_id'] as String? ?? '').isNotEmpty
            ? args['server_id'] as String
            : convServerId;
        if (sid.isEmpty) {
          return (approval: null, output: '{"error":"server_id is required"}');
        }
        var sample = vault.getServer(sid)?.latestMetrics;
        sample ??= await metricsCollector.collectOnce(sid);
        if (sample == null) {
          return (approval: null, output: '{"error":"failed to collect metrics"}');
        }
        return (approval: null, output: jsonEncode(sample.toJson()));

      case 'read_remote_file':
        final sid = (args['server_id'] as String? ?? '').isNotEmpty
            ? args['server_id'] as String
            : convServerId;
        final path = args['path'] as String? ?? '';
        final lowerPath = path.toLowerCase();
        if (lowerPath.contains('/etc/shadow') ||
            lowerPath.contains('.ssh/id_') ||
            lowerPath.contains(r'.ssh\id_') ||
            lowerPath.contains('/etc/sudoers') ||
            lowerPath.contains(r'\config\sam') ||
            lowerPath.contains(r'\config\system') ||
            lowerPath.contains('ntds.dit')) {
          return (
            approval: null,
            output: jsonEncode({'error': 'accessing sensitive authentication files is blocked'}),
          );
        }
        try {
          final res = await sftpService.readText(sid, path);
          return (approval: null, output: jsonEncode(res));
        } catch (e) {
          return (approval: null, output: jsonEncode({'error': e.toString()}));
        }

      case 'execute_command':
        final sid = (args['server_id'] as String? ?? '').isNotEmpty
            ? args['server_id'] as String
            : convServerId;
        final command = args['command'] as String? ?? '';
        final useSudo = args['use_sudo'] == true;
        final safety = CommandSafety.classifyCommand(command);

        if (safety.level == RiskLevel.blocked) {
          return (
            approval: null,
            output: jsonEncode({'error': 'command blocked: ${safety.reason}'}),
          );
        }

        final needsApproval = safetyMode == 'strict' ||
            (safetyMode != 'auto' && safety.level == RiskLevel.write);
        if (needsApproval) {
          final approvalId = LocalVaultStore.newId();
          return (
            approval: {
              'id': approvalId,
              'conversation_id': conv['id'],
              'call_id': tc.id,
              'tool_name': tc.name,
              'server_id': sid,
              'command': command,
              'use_sudo': useSudo,
              'risk_reason': safety.reason,
              'status': 'pending',
            },
            output: '',
          );
        }

        try {
          final res = await sshPool.runCommand(
            sid,
            command,
            timeout: const Duration(seconds: 30),
            useSudo: useSudo,
          );
          return (
            approval: null,
            output: jsonEncode({'output': res.output, 'exit_code': res.exitCode}),
          );
        } catch (e) {
          return (approval: null, output: jsonEncode({'error': e.toString()}));
        }

      default:
        return (approval: null, output: jsonEncode({'error': 'Unknown tool: ${tc.name}'}));
    }
  }

  List<Map<String, dynamic>> _messagesOf(Map<String, dynamic> conv) {
    final raw = conv['messages'];
    if (raw is List<Map<String, dynamic>>) return raw;
    final converted = ((raw as List?) ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    conv['messages'] = converted;
    return converted;
  }

  String _buildSystemPrompt(String serverId, String safetyMode) {
    final srv = serverId.isNotEmpty ? vault.getServer(serverId) : null;
    final scopeText = srv != null
        ? 'Target server: ${srv.name} (${srv.host}:${srv.port}, id=${srv.id}, os=${srv.osType}/${srv.osInfo}).'
        : 'Global multi-server mode: call list_servers first to discover available servers.';
    return '''You are Homeport AI Ops Assistant running directly on the user device over direct SSH/SFTP.
$scopeText
Safety mode: $safetyMode (smart = read-only commands auto-run, write commands require approval).
Keep answers concise, actionable, and grounded in tool output. Respond in Chinese unless the user asks in English.''';
  }
}
