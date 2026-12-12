import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../agent/quick_command_service.dart';
import '../api/api_client.dart';
import '../api/models.dart';
import '../ssh/direct_metrics_collector.dart';
import '../ssh/direct_sftp_service.dart';
import '../ssh/direct_ssh_pool.dart';
import '../storage/local_vault_store.dart';

typedef RemoteChatStreamFn = Stream<SseEvent> Function(
  String conversationId,
  Map<String, dynamic> body,
);
typedef LocalChatStreamFn = Stream<SseEvent> Function(
  String conversationId,
  Map<String, dynamic> body,
);
typedef LocalApprovalStreamFn = Stream<SseEvent> Function(
  String approvalId,
  Map<String, dynamic> body,
);
typedef LocalLlmTestFn = Future<Map<String, dynamic>> Function(
    String providerId);
typedef LocalQuickAiFn = Future<Map<String, dynamic>> Function(
    Map<String, dynamic> body);

class OpsGateway {
  final ApiClient Function() getApi;
  final bool Function() isRemotePreferred;
  final LocalVaultStore vault;
  final DirectSshPool sshPool;
  final DirectMetricsCollector metricsCollector;
  final DirectSftpService sftpService;
  final Future<void> Function() onStateReload;
  final Future<void> Function()? onRemoteMutated;
  final void Function() onServerUnreachable;

  LocalChatStreamFn? localAgentChat;
  LocalApprovalStreamFn? localAgentApproval;
  LocalLlmTestFn? localLlmTest;
  LocalQuickAiFn? localQuickCommand;
  LocalQuickAiFn? localQuickExecute;
  LocalQuickAiFn? localQuickExplain;

  OpsGateway({
    required this.getApi,
    required this.isRemotePreferred,
    required this.vault,
    required this.sshPool,
    required this.metricsCollector,
    required this.sftpService,
    required this.onStateReload,
    required this.onServerUnreachable,
    this.onRemoteMutated,
  });

  bool _isNetworkFailure(Object e) {
    if (e is ApiException) return false;
    return e is SocketException ||
        e is TimeoutException ||
        e is http.ClientException ||
        e is HandshakeException;
  }

  Future<T> _withFallback<T>({
    required Future<T> Function() remote,
    required Future<T> Function() local,
  }) async {
    if (!isRemotePreferred()) {
      return local();
    }
    try {
      return await remote();
    } catch (e) {
      if (_isNetworkFailure(e)) {
        onServerUnreachable();
        return local();
      }
      rethrow;
    }
  }

  // --- Credentials ---

  Future<List<Map<String, dynamic>>> listCredentials() async {
    return _withFallback(
      remote: () async {
        final list =
            await getApi().request('GET', '/api/v1/credentials') as List;
        return list.cast<Map<String, dynamic>>();
      },
      local: () async {
        await vault.load();
        return vault.credentials.map((c) => c.toPublicJson()).toList();
      },
    );
  }

  Future<Map<String, dynamic>> createCredential(
    Map<String, dynamic> payload, {
    bool reload = true,
  }) async {
    final secret = CredentialSecret(
      password: payload['password'] as String? ?? '',
      privateKey: payload['private_key'] as String? ?? '',
      passphrase: payload['passphrase'] as String? ?? '',
      sudoPassword: payload['sudo_password'] as String? ?? '',
    );
    if (isRemotePreferred()) {
      try {
        final created = await getApi().request(
          'POST',
          '/api/v1/credentials',
          body: payload,
        ) as Map<String, dynamic>;
        await vault.createCredential(
          id: created['id'] as String?,
          name: payload['name'] as String? ?? '',
          authType: payload['auth_type'] as String? ?? 'private_key',
          username: payload['username'] as String? ?? 'root',
          description: payload['description'] as String? ?? '',
          secret: secret,
          createdAt: (created['created_at'] as num?)?.toInt(),
          updatedAt: (created['updated_at'] as num?)?.toInt(),
        );
        if (reload) await onStateReload();
        return created;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    final local = await vault.createCredential(
      name: payload['name'] as String? ?? '',
      authType: payload['auth_type'] as String? ?? 'private_key',
      username: payload['username'] as String? ?? 'root',
      description: payload['description'] as String? ?? '',
      secret: secret,
    );
    if (reload) await onStateReload();
    return local.toPublicJson();
  }

  Future<void> updateCredential(String id, Map<String, dynamic> payload) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('PUT', '/api/v1/credentials/$id', body: payload);
        if (vault.getCredential(id) != null) {
          await vault.updateCredential(
            id,
            name: payload['name'] as String?,
            authType: payload['auth_type'] as String?,
            username: payload['username'] as String?,
            description: payload['description'] as String?,
            password: payload['password'] as String?,
            privateKey: payload['private_key'] as String?,
            passphrase: payload['passphrase'] as String?,
            sudoPassword: payload['sudo_password'] as String?,
          );
        }
        await onRemoteMutated?.call();
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.updateCredential(
      id,
      name: payload['name'] as String?,
      authType: payload['auth_type'] as String?,
      username: payload['username'] as String?,
      description: payload['description'] as String?,
      password: payload['password'] as String?,
      privateKey: payload['private_key'] as String?,
      passphrase: payload['passphrase'] as String?,
      sudoPassword: payload['sudo_password'] as String?,
    );
    sshPool.closeAll();
    await onStateReload();
  }

  Future<void> deleteCredential(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/credentials/$id');
        await vault.deleteCredential(id);
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteCredential(id);
    sshPool.closeAll();
    await onStateReload();
  }

  // --- Groups ---

  Future<Map<String, dynamic>> createGroup(
    String name, {
    String description = '',
    int sortOrder = 0,
    bool reload = true,
  }) async {
    if (isRemotePreferred()) {
      try {
        final created = await getApi().request(
          'POST',
          '/api/v1/server-groups',
          body: {
            'name': name,
            'description': description,
            'sort_order': sortOrder,
          },
        ) as Map<String, dynamic>;
        await vault.createGroup(
          id: created['id'] as String?,
          name: name,
          description: description,
          sortOrder: sortOrder,
        );
        if (reload) await onStateReload();
        return created;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    final local = await vault.createGroup(
      name: name,
      description: description,
      sortOrder: sortOrder,
    );
    if (reload) await onStateReload();
    return local.toJson();
  }

  Future<void> deleteGroup(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/server-groups/$id');
        await vault.deleteGroup(id);
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteGroup(id);
    await onStateReload();
  }

  // --- Servers ---

  Future<Map<String, dynamic>> testDraftServer(
      Map<String, dynamic> payload) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/servers/test-connection',
        body: payload,
      ) as Map<String, dynamic>,
      local: () async => sshPool.testConnection(
        host: payload['host'] as String? ?? '',
        port: (payload['port'] as num?)?.toInt() ?? 22,
        credentialId: payload['credential_id'] as String? ?? '',
        jumpServerId: payload['jump_server_id'] as String? ?? '',
      ),
    );
  }

  Future<Map<String, dynamic>> testServer(String serverId) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/servers/$serverId/test',
      ) as Map<String, dynamic>,
      local: () async {
        final srv = vault.getServer(serverId);
        if (srv == null) return {'ok': false, 'error': '未找到主机'};
        return sshPool.testConnection(
          host: srv.host,
          port: srv.port,
          credentialId: srv.credentialId,
          jumpServerId: srv.jumpServerId,
        );
      },
    );
  }

  Future<Map<String, dynamic>> createServer(
    Map<String, dynamic> payload, {
    bool reload = true,
  }) async {
    final tags = ((payload['tags'] as List?) ?? const []).cast<String>();
    final notes = payload['notes'] as String? ?? '';
    if (isRemotePreferred()) {
      try {
        final created = await getApi().request(
          'POST',
          '/api/v1/servers',
          body: payload,
        ) as Map<String, dynamic>;
        await vault.createServer(
          id: created['id'] as String?,
          name: payload['name'] as String? ?? '',
          groupId: payload['group_id'] as String? ?? '',
          host: payload['host'] as String? ?? '',
          port: (payload['port'] as num?)?.toInt() ?? 22,
          credentialId: payload['credential_id'] as String? ?? '',
          jumpServerId: payload['jump_server_id'] as String? ?? '',
          isLocal: payload['is_local'] == true,
          osType: payload['os_type'] as String? ?? 'auto',
          tags: tags,
          pollIntervalSec:
              (payload['poll_interval_sec'] as num?)?.toInt() ?? 15,
          notes: notes,
        );
        if (reload) await onStateReload();
        return created;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    final local = await vault.createServer(
      name: payload['name'] as String? ?? '',
      groupId: payload['group_id'] as String? ?? '',
      host: payload['host'] as String? ?? '',
      port: (payload['port'] as num?)?.toInt() ?? 22,
      credentialId: payload['credential_id'] as String? ?? '',
      jumpServerId: payload['jump_server_id'] as String? ?? '',
      isLocal: false,
      osType: payload['os_type'] as String? ?? 'auto',
      tags: tags,
      pollIntervalSec: (payload['poll_interval_sec'] as num?)?.toInt() ?? 15,
      notes: notes,
    );
    if (reload) await onStateReload();
    return local.toJson();
  }

  Future<void> updateServer(
    String id,
    Map<String, dynamic> payload, {
    bool reload = true,
  }) async {
    final tags = ((payload['tags'] as List?) ?? const []).cast<String>();
    final notes = payload['notes'] as String? ?? '';
    if (isRemotePreferred()) {
      try {
        await getApi().request('PUT', '/api/v1/servers/$id', body: payload);
        if (vault.getServer(id) != null) {
          await vault.updateServer(
            id,
            name: payload['name'] as String?,
            groupId: payload['group_id'] as String?,
            host: payload['host'] as String?,
            port: (payload['port'] as num?)?.toInt(),
            credentialId: payload['credential_id'] as String?,
            jumpServerId: payload['jump_server_id'] as String?,
            isLocal: payload['is_local'] as bool?,
            osType: payload['os_type'] as String?,
            tags: tags,
            pollIntervalSec: (payload['poll_interval_sec'] as num?)?.toInt(),
            notes: notes,
          );
        }
        if (reload) await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.updateServer(
      id,
      name: payload['name'] as String?,
      groupId: payload['group_id'] as String?,
      host: payload['host'] as String?,
      port: (payload['port'] as num?)?.toInt(),
      credentialId: payload['credential_id'] as String?,
      jumpServerId: payload['jump_server_id'] as String?,
      isLocal: false,
      osType: payload['os_type'] as String?,
      tags: tags,
      pollIntervalSec: (payload['poll_interval_sec'] as num?)?.toInt(),
      notes: notes,
    );
    sshPool.invalidate(id);
    if (reload) await onStateReload();
  }

  Future<void> deleteServer(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/servers/$id');
        await vault.deleteServer(id);
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteServer(id);
    sshPool.invalidate(id);
    await onStateReload();
  }

  Future<
      ({
        MetricsSample? latest,
        String resolution,
        List<Map<String, dynamic>> points
      })> getServerDetailAndHistory(String serverId, String range) async {
    return _withFallback(
      remote: () async {
        final detail =
            await getApi().request('GET', '/api/v1/servers/$serverId')
                as Map<String, dynamic>;
        MetricsSample? latest;
        if (detail['latest_metrics'] != null) {
          latest = MetricsSample.fromJson(
              detail['latest_metrics'] as Map<String, dynamic>);
        }
        final hist = await getApi().request(
          'GET',
          '/api/v1/servers/$serverId/metrics/history?range=$range',
        ) as Map<String, dynamic>;
        return (
          latest: latest,
          resolution: hist['resolution'] as String? ?? 'raw',
          points:
              ((hist['points'] as List?) ?? []).cast<Map<String, dynamic>>(),
        );
      },
      local: () async {
        final srv = vault.getServer(serverId);
        return (
          latest: srv?.latestMetrics,
          resolution: 'raw',
          points: metricsCollector.recentPoints[serverId] ??
              const <Map<String, dynamic>>[],
        );
      },
    );
  }

  Future<MetricsSample?> collectNow(String serverId) async {
    return _withFallback(
      remote: () async {
        await getApi().request('POST', '/api/v1/servers/$serverId/collect');
        await onStateReload();
        return null;
      },
      local: () async {
        final sample = await metricsCollector.collectOnce(serverId);
        await runLocalAlertCheck();
        await onStateReload();
        return sample;
      },
    );
  }

  // --- Alerts ---

  Future<List<Map<String, dynamic>>> listAlertRules() async {
    return _withFallback(
      remote: () async {
        final r = await getApi().request('GET', '/api/v1/alert-rules') as List;
        return r.cast<Map<String, dynamic>>();
      },
      local: () async {
        await vault.load();
        return List<Map<String, dynamic>>.from(vault.alertRules);
      },
    );
  }

  Future<List<Map<String, dynamic>>> listNotificationChannels() async {
    return _withFallback(
      remote: () async {
        final ch = await getApi()
            .request('GET', '/api/v1/notification-channels') as List;
        return ch.cast<Map<String, dynamic>>();
      },
      local: () async => const <Map<String, dynamic>>[],
    );
  }

  Future<void> createAlertRule(Map<String, dynamic> payload) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('POST', '/api/v1/alert-rules', body: payload);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.upsertAlertRule(payload);
    await runLocalAlertCheck();
    await onStateReload();
  }

  Future<void> updateAlertRule(String id, Map<String, dynamic> payload) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('PUT', '/api/v1/alert-rules/$id', body: payload);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.upsertAlertRule(payload, id: id);
    await runLocalAlertCheck();
    await onStateReload();
  }

  Future<void> deleteAlertRule(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/alert-rules/$id');
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteAlertRule(id);
    await onStateReload();
  }

  Future<void> ackAlert(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('POST', '/api/v1/alerts/$id/ack');
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.ackAlert(id);
    await onStateReload();
  }

  Future<void> ackAllAlerts() async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('POST', '/api/v1/alerts/ack-all');
        await onStateReload();
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.ackAllAlerts();
    await onStateReload();
  }

  Future<void> runLocalAlertCheck() async {
    await vault.load();
    final items = vault.servers
        .where((s) => !s.isLocal)
        .map((s) => s.toServerItem())
        .toList();
    final eval = DirectMetricsCollector.evaluateLocalAlerts(
      items,
      vault.alertRules,
      vault.alertEvents,
    );
    if (eval.changed) {
      await vault.replaceAlertEvents(eval.events);
    }
  }

  // --- Snippets & Terminal ---

  Future<List<Map<String, dynamic>>> listSnippets() async {
    return _withFallback(
      remote: () async {
        final list = await getApi().request('GET', '/api/v1/snippets') as List;
        return list.cast<Map<String, dynamic>>();
      },
      local: () async {
        await vault.load();
        return List<Map<String, dynamic>>.from(vault.snippets);
      },
    );
  }

  // --- Server commands (常用运维指令) ---

  static const _maxCommandOutputChars = 64 * 1024;

  Future<List<ServerCommand>> listServerCommands(String serverId) async {
    return _withFallback(
      remote: () async {
        final list = await getApi().request(
          'GET',
          '/api/v1/servers/$serverId/commands',
        ) as List;
        final raw = list.cast<Map<String, dynamic>>();
        final commands = raw.map(ServerCommand.fromJson).toList();
        await vault.replaceServerCommands(serverId, raw);
        return commands;
      },
      local: () async {
        await vault.load();
        return vault
            .serverCommandsFor(serverId)
            .map(ServerCommand.fromJson)
            .toList();
      },
    );
  }

  Future<ServerCommand> createServerCommand(
    String serverId, {
    required String name,
    required String content,
    String description = '',
    bool useSudo = false,
    bool reload = true,
  }) async {
    final payload = {
      'name': name,
      'content': content,
      'description': description,
      'use_sudo': useSudo,
    };
    if (isRemotePreferred()) {
      try {
        final created = await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/commands',
          body: payload,
        ) as Map<String, dynamic>;
        await vault.createServerCommand(
          id: created['id'] as String?,
          serverId: serverId,
          name: name,
          content: content,
          description: description,
          useSudo: useSudo,
          createdAt: (created['created_at'] as num?)?.toInt(),
          updatedAt: (created['updated_at'] as num?)?.toInt(),
        );
        if (reload) await onStateReload();
        return ServerCommand.fromJson(created);
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    final created = await vault.createServerCommand(
      serverId: serverId,
      name: name,
      content: content,
      description: description,
      useSudo: useSudo,
    );
    if (reload) await onStateReload();
    return ServerCommand.fromJson(created);
  }

  Future<ServerCommand> updateServerCommand(
    String serverId,
    ServerCommand command, {
    required String name,
    required String content,
    String description = '',
    bool useSudo = false,
  }) async {
    final payload = {
      'name': name,
      'content': content,
      'description': description,
      'use_sudo': useSudo,
    };
    if (isRemotePreferred()) {
      try {
        final updated = await getApi().request(
          'PUT',
          '/api/v1/servers/$serverId/commands/${command.id}',
          body: payload,
        ) as Map<String, dynamic>;
        await vault.updateServerCommand(
          serverId,
          command.id,
          name: name,
          content: content,
          description: description,
          useSudo: useSudo,
        );
        return ServerCommand.fromJson(updated);
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.updateServerCommand(
      serverId,
      command.id,
      name: name,
      content: content,
      description: description,
      useSudo: useSudo,
    );
    return command.copyWith(
      name: name,
      content: content,
      description: description,
      useSudo: useSudo,
    );
  }

  Future<void> deleteServerCommand(String serverId, String commandId) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request(
          'DELETE',
          '/api/v1/servers/$serverId/commands/$commandId',
        );
        await vault.deleteServerCommand(serverId, commandId);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteServerCommand(serverId, commandId);
  }

  Future<ServerCommandRun> runServerCommand(
    String serverId,
    ServerCommand command,
  ) async {
    return _withFallback(
      remote: () async {
        final res = await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/commands/${command.id}/run',
          body: const {},
        ) as Map<String, dynamic>;
        return ServerCommandRun.fromJson(res);
      },
      local: () async {
        final sw = Stopwatch()..start();
        final res = await sshPool.runCommand(
          serverId,
          command.content,
          timeout: const Duration(seconds: 60),
          useSudo: command.useSudo,
        );
        var output = QuickCommandSanitizer.stripTerminalEscapes(res.output);
        var truncated = false;
        if (output.length > _maxCommandOutputChars) {
          output = output.substring(0, _maxCommandOutputChars);
          truncated = true;
        }
        return ServerCommandRun(
          command: command.content,
          name: command.name,
          output: output,
          exitCode: res.exitCode,
          truncated: truncated,
          durationMs: sw.elapsedMilliseconds,
        );
      },
    );
  }

  Future<List<Map<String, dynamic>>> listDetachedTerminalSessions() async {
    return _withFallback(
      remote: () async {
        final list =
            await getApi().request('GET', '/api/v1/terminal/sessions') as List;
        return list.cast<Map<String, dynamic>>();
      },
      local: () async => const <Map<String, dynamic>>[],
    );
  }

  // --- SFTP ---

  Future<Map<String, dynamic>> sftpList(String serverId, String path) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'GET',
        '/api/v1/servers/$serverId/sftp/list?path=${Uri.encodeQueryComponent(path)}',
      ) as Map<String, dynamic>,
      local: () => sftpService.list(serverId, path),
    );
  }

  Future<Map<String, dynamic>> sftpRead(String serverId, String path) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'GET',
        '/api/v1/servers/$serverId/sftp/read?path=${Uri.encodeQueryComponent(path)}',
      ) as Map<String, dynamic>,
      local: () => sftpService.readText(serverId, path),
    );
  }

  Future<void> sftpWrite(String serverId, String path, String content) async {
    await _withFallback(
      remote: () async {
        await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/sftp/write',
          body: {'path': path, 'content': content},
        );
      },
      local: () => sftpService.writeText(serverId, path, content),
    );
  }

  Future<void> sftpMkdir(String serverId, String path) async {
    await _withFallback(
      remote: () async {
        await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/sftp/mkdir',
          body: {'path': path},
        );
      },
      local: () => sftpService.mkdir(serverId, path),
    );
  }

  Future<void> sftpRename(
      String serverId, String oldPath, String newPath) async {
    await _withFallback(
      remote: () async {
        await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/sftp/rename',
          body: {'old_path': oldPath, 'new_path': newPath},
        );
      },
      local: () => sftpService.rename(serverId, oldPath, newPath),
    );
  }

  Future<void> sftpChmod(String serverId, String path, String mode) async {
    await _withFallback(
      remote: () async {
        await getApi().request(
          'POST',
          '/api/v1/servers/$serverId/sftp/chmod',
          body: {'path': path, 'mode': mode},
        );
      },
      local: () => sftpService.chmod(serverId, path, mode),
    );
  }

  Future<void> sftpRemove(String serverId, String path) async {
    await _withFallback(
      remote: () async {
        await getApi().request(
          'DELETE',
          '/api/v1/servers/$serverId/sftp/remove?path=${Uri.encodeQueryComponent(path)}',
        );
      },
      local: () => sftpService.remove(serverId, path),
    );
  }

  Future<int> sftpUploadFile(
    String serverId,
    String remoteDir,
    File localFile,
  ) async {
    final bytes = await localFile.readAsBytes();
    final name = localFile.path.split(RegExp(r'[/\\]')).last;
    return sftpUploadBytes(serverId, remoteDir, name, bytes);
  }

  Future<int> sftpUploadBytes(
    String serverId,
    String remoteDir,
    String fileName,
    Uint8List bytes,
  ) async {
    return _withFallback(
      remote: () async {
        await getApi().uploadBytes(
          '/api/v1/servers/$serverId/sftp/upload',
          remoteDir,
          fileName,
          bytes,
        );
        return bytes.length;
      },
      local: () =>
          sftpService.uploadBytes(serverId, remoteDir, fileName, bytes),
    );
  }

  Future<int> sftpDownloadFile(
    String serverId,
    String remotePath,
    File localFile,
  ) async {
    return _withFallback(
      remote: () async {
        final bytes = await getApi().downloadBytes(
          '/api/v1/servers/$serverId/sftp/download?path=${Uri.encodeQueryComponent(remotePath)}',
        );
        await localFile.writeAsBytes(bytes);
        return bytes.length;
      },
      local: () => sftpService.downloadFile(serverId, remotePath, localFile),
    );
  }

  Future<Uint8List> sftpDownloadBytes(
    String serverId,
    String remotePath,
  ) async {
    return _withFallback(
      remote: () async => Uint8List.fromList(
        await getApi().downloadBytes(
          '/api/v1/servers/$serverId/sftp/download?path=${Uri.encodeQueryComponent(remotePath)}',
        ),
      ),
      local: () => sftpService.downloadBytes(serverId, remotePath),
    );
  }

  // --- LLM Providers & Agent ---

  Future<List<Map<String, dynamic>>> listLlmProviders() async {
    return _withFallback(
      remote: () async {
        final list =
            await getApi().request('GET', '/api/v1/llm-providers') as List;
        return list.cast<Map<String, dynamic>>();
      },
      local: () async {
        await vault.load();
        return vault.llmProviders.map((p) => p.toPublicJson()).toList();
      },
    );
  }

  Future<void> createLlmProvider(Map<String, dynamic> payload) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('POST', '/api/v1/llm-providers', body: payload);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.createLlmProvider(
      name: payload['name'] as String? ?? '',
      providerType: payload['provider_type'] as String? ?? 'openai_compatible',
      baseUrl: payload['base_url'] as String? ?? '',
      apiKey: payload['api_key'] as String? ?? '',
      defaultModel: payload['default_model'] as String? ?? '',
      isDefault: payload['is_default'] == true,
    );
  }

  Future<void> deleteLlmProvider(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/llm-providers/$id');
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteLlmProvider(id);
  }

  Future<Map<String, dynamic>> testLlmProvider(String id) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/llm-providers/$id/test',
      ) as Map<String, dynamic>,
      local: () async {
        if (localLlmTest != null) return localLlmTest!(id);
        return {'ok': false, 'error': '本地 LLM 测试服务未初始化'};
      },
    );
  }

  Future<List<Map<String, dynamic>>> listConversations() async {
    return _withFallback(
      remote: () async {
        final list = await getApi()
            .request('GET', '/api/v1/agent/conversations') as List;
        return list.cast<Map<String, dynamic>>();
      },
      local: () async {
        await vault.load();
        return vault.agentConversations
            .map((c) => {
                  'id': c['id'],
                  'title': c['title'],
                  'server_id': c['server_id'],
                  'provider_id': c['provider_id'],
                  'safety_mode': c['safety_mode'],
                  'created_at': c['created_at'],
                  'updated_at': c['updated_at'],
                })
            .toList();
      },
    );
  }

  Future<Map<String, dynamic>> createConversation(
      Map<String, dynamic> payload) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/agent/conversations',
        body: payload,
      ) as Map<String, dynamic>,
      local: () => vault.createAgentConversation(
        title: payload['title'] as String? ?? 'New Session',
        serverId: payload['server_id'] as String? ?? '',
        providerId: payload['provider_id'] as String? ?? '',
        safetyMode: payload['safety_mode'] as String? ?? 'smart',
      ),
    );
  }

  Future<Map<String, dynamic>> getConversation(String id) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'GET',
        '/api/v1/agent/conversations/$id',
      ) as Map<String, dynamic>,
      local: () async {
        await vault.load();
        final c = vault.getAgentConversation(id);
        if (c == null) throw StateError('未找到对话');
        return {
          'conversation': c,
          'messages': c['messages'] ?? const [],
          'pending_approvals': c['pending_approvals'] ?? const [],
        };
      },
    );
  }

  Future<void> deleteConversation(String id) async {
    if (isRemotePreferred()) {
      try {
        await getApi().request('DELETE', '/api/v1/agent/conversations/$id');
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    await vault.deleteAgentConversation(id);
  }

  Stream<SseEvent> chatSSE(
      String conversationId, Map<String, dynamic> body) async* {
    if (isRemotePreferred()) {
      try {
        yield* getApi()
            .postSSE('/api/v1/agent/conversations/$conversationId/chat', body);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    if (localAgentChat != null) {
      yield* localAgentChat!(conversationId, body);
    } else {
      yield SseEvent('error', {'message': '本地 AI Agent 尚未初始化'});
    }
  }

  Stream<SseEvent> resolveApprovalSSE(
      String approvalId, Map<String, dynamic> body) async* {
    if (isRemotePreferred()) {
      try {
        yield* getApi().postSSE('/api/v1/agent/approvals/$approvalId', body);
        return;
      } catch (e) {
        if (!_isNetworkFailure(e)) rethrow;
        onServerUnreachable();
      }
    }
    if (localAgentApproval != null) {
      yield* localAgentApproval!(approvalId, body);
    } else {
      yield SseEvent('error', {'message': '本地 AI Agent 尚未初始化'});
    }
  }

  Future<Map<String, dynamic>> suggestQuickCommand(
      Map<String, dynamic> body) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/ai/quick-command',
        body: body,
      ) as Map<String, dynamic>,
      local: () async {
        if (localQuickCommand == null) {
          throw StateError('本地终端 AI 服务未初始化');
        }
        return localQuickCommand!(body);
      },
    );
  }

  Future<Map<String, dynamic>> executeQuickCommand(
      Map<String, dynamic> body) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/ai/quick-execute',
        body: body,
      ) as Map<String, dynamic>,
      local: () async {
        if (localQuickExecute == null) {
          throw StateError('本地终端 AI 服务未初始化');
        }
        return localQuickExecute!(body);
      },
    );
  }

  Future<Map<String, dynamic>> explainQuickOutput(
      Map<String, dynamic> body) async {
    return _withFallback(
      remote: () async => await getApi().request(
        'POST',
        '/api/v1/ai/quick-explain',
        body: body,
      ) as Map<String, dynamic>,
      local: () async {
        if (localQuickExplain == null) {
          throw StateError('本地终端 AI 服务未初始化');
        }
        return localQuickExplain!(body);
      },
    );
  }
}
