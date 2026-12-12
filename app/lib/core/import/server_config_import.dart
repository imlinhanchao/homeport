import 'dart:convert';

import '../api/models.dart';
import '../ops/ops_gateway.dart';
import '../storage/local_vault_store.dart';

/// Parsed portable server configuration document produced by
/// [ServerConfigExporter].
class ServerImportDocument {
  final List<Map<String, dynamic>> servers;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> credentials;
  final bool includesCredentials;
  final String exportedBy;
  final int exportedAt;
  final int version;

  const ServerImportDocument({
    required this.servers,
    required this.groups,
    required this.credentials,
    required this.includesCredentials,
    required this.exportedBy,
    required this.exportedAt,
    required this.version,
  });

  int get commandCount => servers.fold<int>(0, (total, server) {
        final commands = server['commands'];
        return total + (commands is List ? commands.length : 0);
      });

  static ServerImportDocument parse(String text) {
    dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      throw const FormatException('文件不是有效的 JSON');
    }
    if (decoded is! Map) {
      throw const FormatException('配置文件根节点必须是 JSON 对象');
    }
    final map = Map<String, dynamic>.from(decoded);
    if (map['format'] != 'homeport.server-config') {
      throw const FormatException('不是 Homeport 服务器配置文件');
    }
    final version = (map['version'] as num?)?.toInt() ?? 1;
    if (version > 1) {
      throw FormatException('配置文件版本过新（v$version），请先升级 App');
    }
    return ServerImportDocument(
      servers: _readList(map['servers'], 'servers'),
      groups: _readList(map['groups'], 'groups'),
      credentials: _readList(map['credentials'], 'credentials'),
      includesCredentials: map['includes_credentials'] == true,
      exportedBy: map['exported_by'] as String? ?? '',
      exportedAt: (map['exported_at'] as num?)?.toInt() ?? 0,
      version: version,
    );
  }

  static List<Map<String, dynamic>> _readList(dynamic raw, String key) {
    if (raw == null) return const [];
    if (raw is! List) {
      throw FormatException('配置文件字段 $key 必须是数组');
    }
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is Map) out.add(Map<String, dynamic>.from(item));
    }
    return out;
  }
}

class ServerImportPreview {
  final int totalServers;
  final int newServers;
  final int skippedServers;
  final int newCredentials;
  final int reusedCredentials;
  final int newGroups;
  final int reusedGroups;
  final int commandCount;
  final bool includesSecrets;
  final List<String> warnings;

  const ServerImportPreview({
    required this.totalServers,
    required this.newServers,
    required this.skippedServers,
    required this.newCredentials,
    required this.reusedCredentials,
    required this.newGroups,
    required this.reusedGroups,
    required this.commandCount,
    required this.includesSecrets,
    required this.warnings,
  });
}

class ServerImportResult {
  final int importedServers;
  final int skippedServers;
  final int importedCredentials;
  final int reusedCredentials;
  final int importedGroups;
  final int importedCommands;
  final List<String> warnings;
  final List<String> errors;

  const ServerImportResult({
    required this.importedServers,
    required this.skippedServers,
    required this.importedCredentials,
    required this.reusedCredentials,
    required this.importedGroups,
    required this.importedCommands,
    required this.warnings,
    required this.errors,
  });
}

typedef ImportProgressCallback = void Function(
    int done, int total, String label);

class _ServerPlan {
  final Map<String, dynamic> source;
  final bool skip;
  final String reason;
  final String? existingId;

  const _ServerPlan({
    required this.source,
    required this.skip,
    this.reason = '',
    this.existingId,
  });
}

class _CredentialPlan {
  final Map<String, dynamic> source;
  final String? existingId;

  const _CredentialPlan({required this.source, this.existingId});

  bool get reuse => existingId != null;
}

class _GroupPlan {
  final String sourceId;
  final String name;
  final String description;
  final int sortOrder;
  final String? existingId;

  const _GroupPlan({
    required this.sourceId,
    required this.name,
    this.description = '',
    this.sortOrder = 0,
    this.existingId,
  });

  bool get reuse => existingId != null;
}

class _ImportPlan {
  final List<_ServerPlan> servers;
  final List<_CredentialPlan> credentials;
  final List<_GroupPlan> groups;
  final List<String> warnings;
  final int commandCount;
  final bool includesSecrets;

  const _ImportPlan({
    required this.servers,
    required this.credentials,
    required this.groups,
    required this.warnings,
    required this.commandCount,
    required this.includesSecrets,
  });

  int get newServers => servers.where((s) => !s.skip).length;
  int get skippedServers => servers.where((s) => s.skip).length;
  int get newCredentials => credentials.where((c) => !c.reuse).length;
  int get reusedCredentials => credentials.where((c) => c.reuse).length;
  int get newGroups =>
      groups.where((g) => !g.reuse).map((g) => g.name).toSet().length;
  int get reusedGroups =>
      groups.where((g) => g.reuse).map((g) => g.existingId).toSet().length;

  ServerImportPreview toPreview() => ServerImportPreview(
        totalServers: servers.length,
        newServers: newServers,
        skippedServers: skippedServers,
        newCredentials: newCredentials,
        reusedCredentials: reusedCredentials,
        newGroups: newGroups,
        reusedGroups: reusedGroups,
        commandCount: commandCount,
        includesSecrets: includesSecrets,
        warnings: warnings,
      );
}

class ServerConfigImporter {
  static ServerImportPreview preview({
    required ServerImportDocument document,
    required List<ServerItem> currentServers,
    required LocalVaultStore vault,
    bool skipExisting = true,
    bool allowLocalHosts = true,
  }) {
    return _buildPlan(
      document: document,
      currentServers: currentServers,
      vault: vault,
      skipExisting: skipExisting,
      allowLocalHosts: allowLocalHosts,
    ).toPreview();
  }

  static Future<ServerImportResult> execute({
    required ServerImportDocument document,
    required List<ServerItem> currentServers,
    required LocalVaultStore vault,
    required OpsGateway ops,
    bool skipExisting = true,
    bool allowLocalHosts = true,
    ImportProgressCallback? onProgress,
  }) async {
    final plan = _buildPlan(
      document: document,
      currentServers: currentServers,
      vault: vault,
      skipExisting: skipExisting,
      allowLocalHosts: allowLocalHosts,
    );
    final warnings = List<String>.from(plan.warnings);
    final errors = <String>[];
    final total = plan.newGroups +
        plan.credentials.where((c) => !c.reuse).length +
        plan.newServers +
        plan.commandCount;
    var done = 0;
    void step(String label) {
      done++;
      onProgress?.call(done, total, label);
    }

    // 1. Groups: reuse by name, otherwise create once per name.
    final groupIds = <String, String>{};
    final createdGroupByName = <String, String>{};
    for (final group in plan.groups) {
      if (group.reuse) {
        groupIds[group.sourceId] = group.existingId!;
        continue;
      }
      final cached = createdGroupByName[group.name];
      if (cached != null) {
        groupIds[group.sourceId] = cached;
        continue;
      }
      try {
        final created = await ops.createGroup(
          group.name,
          description: group.description,
          sortOrder: group.sortOrder,
          reload: false,
        );
        final id = created['id'] as String? ?? '';
        if (id.isEmpty) throw StateError('服务端未返回分组 ID');
        groupIds[group.sourceId] = id;
        createdGroupByName[group.name] = id;
      } catch (e) {
        warnings.add('分组「${group.name}」创建失败：$e');
      }
      step('分组：${group.name}');
    }

    // 2. Credentials: reuse matching records or create new ones.
    final credentialIds = <String, String>{};
    var importedCredentials = 0;
    var reusedCredentials = 0;
    for (final credential in plan.credentials) {
      if (credential.reuse) {
        credentialIds[credential.source['id'] as String? ?? ''] =
            credential.existingId!;
        reusedCredentials++;
        continue;
      }
      final secret = _secretOf(credential.source);
      try {
        final created = await ops.createCredential(
          {
            'name': _str(credential.source['name']),
            'auth_type': _authType(credential.source['auth_type']),
            'username': _str(credential.source['username'], 'root'),
            'description': _str(credential.source['description']),
            ...secret,
          },
          reload: false,
        );
        final id = created['id'] as String? ?? '';
        if (id.isEmpty) throw StateError('服务端未返回凭证 ID');
        credentialIds[credential.source['id'] as String? ?? ''] = id;
        importedCredentials++;
      } catch (e) {
        warnings.add('凭证「${_str(credential.source['name'])}」创建失败：$e');
      }
      step('凭证：${_str(credential.source['name'])}');
    }

    // 3. Servers: create new records, map skipped records to their existing ID.
    final serverIds = <String, String>{};
    final createdServers = <String, Map<String, dynamic>>{};
    for (final server in plan.servers) {
      final sourceId = _str(server.source['id']);
      if (server.skip) {
        if (server.existingId != null) serverIds[sourceId] = server.existingId!;
        continue;
      }
      final isLocal = server.source['is_local'] == true;
      final sourceCredentialId = _str(server.source['credential_id']);
      final credentialId =
          isLocal ? '' : (credentialIds[sourceCredentialId] ?? '');
      if (!isLocal && credentialId.isEmpty) {
        warnings.add('主机「${_str(server.source['name'])}」缺少可用凭证，已跳过');
        continue;
      }
      final sourceGroupId = _str(server.source['group_id']);
      final payload = _serverPayload(
        server.source,
        groupId: groupIds[sourceGroupId] ?? '',
        credentialId: credentialId,
        jumpServerId: '',
      );
      try {
        final created = await ops.createServer(payload, reload: false);
        final id = created['id'] as String? ?? '';
        if (id.isEmpty) throw StateError('服务端未返回主机 ID');
        serverIds[sourceId] = id;
        createdServers[sourceId] = payload;
      } catch (e) {
        errors.add('主机「${_str(server.source['name'])}」导入失败：$e');
      }
      step('主机：${_str(server.source['name'])}');
    }

    // 4. Restore jump-server references once every imported server has an ID.
    for (final entry in createdServers.entries) {
      final source = plan.servers
          .firstWhere((s) => _str(s.source['id']) == entry.key)
          .source;
      final oldJumpId = _str(source['jump_server_id']);
      if (oldJumpId.isEmpty) continue;
      final newJumpId = serverIds[oldJumpId];
      if (newJumpId == null || newJumpId == serverIds[entry.key]) {
        warnings.add('主机「${_str(source['name'])}」的跳板机未包含在导入文件中，已清空跳板机配置');
        continue;
      }
      try {
        await ops.updateServer(
          serverIds[entry.key]!,
          {...entry.value, 'jump_server_id': newJumpId},
          reload: false,
        );
      } catch (e) {
        warnings.add('主机「${_str(source['name'])}」的跳板机关联恢复失败：$e');
      }
    }

    // 5. Commands: add missing command names to new and existing servers.
    var importedCommands = 0;
    final seenCommandNames = <String>{};
    for (final server in plan.servers) {
      final sourceId = _str(server.source['id']);
      final targetId = serverIds[sourceId];
      if (targetId == null) continue;
      final rawCommands = server.source['commands'];
      if (rawCommands is! List || rawCommands.isEmpty) continue;
      final existing = <String>{};
      if (server.skip) {
        try {
          final current = await ops.listServerCommands(targetId);
          existing.addAll(current.map((c) => c.name.trim()));
        } catch (e) {
          warnings.add('主机「${_str(server.source['name'])}」的现有指令读取失败：$e');
        }
      }
      for (final raw in rawCommands) {
        if (raw is! Map) continue;
        final command = Map<String, dynamic>.from(raw);
        final name = _str(command['name']).trim();
        final content = _str(command['content']).trim();
        if (name.isEmpty || content.isEmpty) {
          warnings.add('主机「${_str(server.source['name'])}」包含无效指令，已跳过');
          step('指令：无效项');
          continue;
        }
        final key = '$targetId::$name';
        if (existing.contains(name) || seenCommandNames.contains(key)) {
          warnings.add('主机「${_str(server.source['name'])}」的指令「$name」已存在，已跳过');
          step('指令：$name');
          continue;
        }
        try {
          await ops.createServerCommand(
            targetId,
            name: name,
            content: content,
            description: _str(command['description']),
            useSudo: command['use_sudo'] == true,
            reload: false,
          );
          existing.add(name);
          seenCommandNames.add(key);
          importedCommands++;
        } catch (e) {
          warnings.add('主机「${_str(server.source['name'])}」的指令「$name」导入失败：$e');
        }
        step('指令：$name');
      }
    }

    return ServerImportResult(
      importedServers: createdServers.length,
      skippedServers: plan.skippedServers,
      importedCredentials: importedCredentials,
      reusedCredentials: reusedCredentials,
      importedGroups: createdGroupByName.length,
      importedCommands: importedCommands,
      warnings: warnings,
      errors: errors,
    );
  }

  static _ImportPlan _buildPlan({
    required ServerImportDocument document,
    required List<ServerItem> currentServers,
    required LocalVaultStore vault,
    required bool skipExisting,
    required bool allowLocalHosts,
  }) {
    final warnings = <String>[];

    final validGroups = <String, Map<String, dynamic>>{};
    for (final group in document.groups) {
      final id = _str(group['id']);
      final name = _str(group['name']).trim();
      if (id.isEmpty || name.isEmpty) {
        warnings.add('配置文件包含无效分组，已忽略');
        continue;
      }
      validGroups[id] = group;
    }

    final validCredentials = <String, Map<String, dynamic>>{};
    var credentialsWithoutSecret = 0;
    for (final credential in document.credentials) {
      final id = _str(credential['id']);
      final name = _str(credential['name']).trim();
      final username = _str(credential['username']).trim();
      if (id.isEmpty || name.isEmpty || username.isEmpty) {
        warnings.add('配置文件包含无效凭证，已忽略');
        continue;
      }
      if (_secretOf(credential).values.every((v) => v.isEmpty) &&
          (credential['has_password'] == true ||
              credential['has_private_key'] == true ||
              credential['has_passphrase'] == true ||
              credential['has_sudo_password'] == true)) {
        credentialsWithoutSecret++;
      }
      validCredentials[id] = credential;
    }
    if (credentialsWithoutSecret > 0) {
      warnings.add('$credentialsWithoutSecret 个凭证未包含密钥，导入后需要手动补全');
    }

    final existingServerKeys = <String>{};
    var localExists = false;
    for (final server in currentServers) {
      existingServerKeys
          .add(_serverKey(server.isLocal, server.host, server.port));
      if (server.isLocal) localExists = true;
    }
    for (final server in vault.servers) {
      existingServerKeys
          .add(_serverKey(server.isLocal, server.host, server.port));
      if (server.isLocal) localExists = true;
    }

    final groupIdByName = <String, String>{
      for (final group in vault.groups) group.name.trim(): group.id,
    };
    final credentialIdByKey = <String, String>{};
    for (final credential in vault.credentials) {
      credentialIdByKey[_credentialKey(
        credential.name,
        credential.username,
        credential.authType,
      )] = credential.id;
    }

    final serverPlans = <_ServerPlan>[];
    final neededGroupIds = <String>{};
    final neededCredentialIds = <String>{};
    final coveredKeys = <String>{};
    var localHostWarningAdded = false;
    for (final source in document.servers) {
      final id = _str(source['id']);
      final name = _str(source['name']).trim();
      final isLocal = source['is_local'] == true;
      final host = _str(source['host']).trim();
      if (isLocal && !allowLocalHosts) {
        if (!localHostWarningAdded) {
          warnings.add('本机主机仅在连接母港服务端后可导入，相关记录已跳过');
          localHostWarningAdded = true;
        }
        serverPlans.add(_ServerPlan(
          source: source,
          skip: true,
          reason: '当前为单机模式，本机主机不可导入',
        ));
        continue;
      }
      final port = (source['port'] as num?)?.toInt() ?? 22;
      if (id.isEmpty || name.isEmpty || (!isLocal && host.isEmpty)) {
        serverPlans.add(_ServerPlan(
          source: source,
          skip: true,
          reason: '无效主机记录',
        ));
        continue;
      }
      final credentialId = _str(source['credential_id']);
      if (!isLocal) {
        if (credentialId.isEmpty) {
          serverPlans.add(_ServerPlan(
            source: source,
            skip: true,
            reason: '缺少关联凭证',
          ));
          continue;
        }
        if (!validCredentials.containsKey(credentialId)) {
          warnings.add('主机「$name」的关联凭证不在文件中，已跳过');
          serverPlans.add(_ServerPlan(
            source: source,
            skip: true,
            reason: '关联凭证不在文件中',
          ));
          continue;
        }
      }

      final key = _serverKey(isLocal, host, port);
      final alreadyExists = existingServerKeys.contains(key) ||
          coveredKeys.contains(key) ||
          (isLocal && localExists);
      if (skipExisting && alreadyExists) {
        final existing = currentServers
            .where((s) => _serverKey(s.isLocal, s.host, s.port) == key)
            .firstOrNull;
        final vaultExisting = existing == null
            ? vault.servers
                .where((s) => _serverKey(s.isLocal, s.host, s.port) == key)
                .firstOrNull
            : null;
        serverPlans.add(_ServerPlan(
          source: source,
          skip: true,
          reason: isLocal ? '已存在本机主机' : '同地址主机已存在',
          existingId: existing?.id ?? vaultExisting?.id,
        ));
        continue;
      }
      coveredKeys.add(key);
      if (isLocal) localExists = true;
      serverPlans.add(_ServerPlan(source: source, skip: false));
      if (!isLocal) neededCredentialIds.add(credentialId);
      final groupId = _str(source['group_id']);
      if (groupId.isNotEmpty) {
        if (!validGroups.containsKey(groupId)) {
          warnings.add('主机「$name」的分组不在文件中，导入后将不带分组');
        } else {
          neededGroupIds.add(groupId);
        }
      }
    }

    final credentialPlans = <_CredentialPlan>[];
    for (final id in neededCredentialIds) {
      final source = validCredentials[id]!;
      final existingId = credentialIdByKey[_credentialKey(
        _str(source['name']),
        _str(source['username']),
        _authType(source['auth_type']),
      )];
      credentialPlans.add(_CredentialPlan(
        source: source,
        existingId: skipExisting ? existingId : null,
      ));
    }

    final groupPlans = <_GroupPlan>[];
    final groupPlanByName = <String, _GroupPlan>{};
    for (final id in neededGroupIds) {
      final source = validGroups[id]!;
      final name = _str(source['name']).trim();
      final existingPlan = groupPlanByName[name];
      if (existingPlan != null) {
        groupPlans.add(_GroupPlan(
          sourceId: id,
          name: name,
          existingId: existingPlan.existingId,
        ));
        continue;
      }
      final plan = _GroupPlan(
        sourceId: id,
        name: name,
        description: _str(source['description']),
        sortOrder: (source['sort_order'] as num?)?.toInt() ?? 0,
        existingId: groupIdByName[name],
      );
      groupPlans.add(plan);
      groupPlanByName[name] = plan;
    }

    final commandCount = document.commandCount;
    if (commandCount > 0) {
      warnings.add('文件包含 $commandCount 条常用运维指令，同名指令会自动跳过');
    }

    return _ImportPlan(
      servers: serverPlans,
      credentials: credentialPlans,
      groups: groupPlans,
      warnings: warnings,
      commandCount: commandCount,
      includesSecrets: document.includesCredentials,
    );
  }

  static Map<String, dynamic> _serverPayload(
    Map<String, dynamic> source, {
    required String groupId,
    required String credentialId,
    required String jumpServerId,
  }) {
    final isLocal = source['is_local'] == true;
    final rawTags = source['tags'];
    final tags = rawTags is List
        ? rawTags.map((tag) => tag.toString()).toList()
        : const <String>[];
    return {
      'name': _str(source['name']),
      'group_id': groupId,
      'is_local': isLocal,
      'host': isLocal ? '127.0.0.1' : _str(source['host']),
      'port': isLocal ? 0 : ((source['port'] as num?)?.toInt() ?? 22),
      'credential_id': isLocal ? '' : credentialId,
      'jump_server_id': isLocal ? '' : jumpServerId,
      'os_type': _str(source['os_type'], 'auto'),
      'tags': tags,
      'poll_interval_sec': (source['poll_interval_sec'] as num?)?.toInt() ?? 15,
      'notes': _str(source['notes']),
    };
  }

  static Map<String, String> _secretOf(Map<String, dynamic> credential) {
    final raw = credential['secret'];
    final secret =
        raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    return {
      'password': _str(secret['password']),
      'private_key': _str(secret['private_key']),
      'passphrase': _str(secret['passphrase']),
      'sudo_password': _str(secret['sudo_password']),
    };
  }

  static String _authType(dynamic raw) {
    final value = _str(raw);
    return value == 'password' || value == 'private_key'
        ? value
        : 'private_key';
  }

  static String _serverKey(bool isLocal, String host, int port) {
    if (isLocal) return 'local';
    return '${host.trim().toLowerCase()}:$port';
  }

  static String _credentialKey(String name, String username, String authType) {
    return '${name.trim().toLowerCase()}|${username.trim().toLowerCase()}|$authType';
  }

  static String _str(dynamic value, [String fallback = '']) {
    if (value == null) return fallback;
    final text = value.toString().trim();
    return text.isEmpty ? fallback : text;
  }
}
