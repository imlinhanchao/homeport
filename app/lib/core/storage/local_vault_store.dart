import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:uuid/uuid.dart';
import '../api/models.dart';
import '../crypto/vault_cipher.dart';
import 'local_config_store.dart';

class CredentialSecret {
  final String password;
  final String privateKey;
  final String passphrase;
  final String sudoPassword;

  const CredentialSecret({
    this.password = '',
    this.privateKey = '',
    this.passphrase = '',
    this.sudoPassword = '',
  });

  bool get isEmpty =>
      password.isEmpty &&
      privateKey.isEmpty &&
      passphrase.isEmpty &&
      sudoPassword.isEmpty;

  factory CredentialSecret.fromJson(Map<String, dynamic> j) => CredentialSecret(
        password: j['password'] as String? ?? '',
        privateKey: j['private_key'] as String? ?? '',
        passphrase: j['passphrase'] as String? ?? '',
        sudoPassword: j['sudo_password'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
        if (password.isNotEmpty) 'password': password,
        if (privateKey.isNotEmpty) 'private_key': privateKey,
        if (passphrase.isNotEmpty) 'passphrase': passphrase,
        if (sudoPassword.isNotEmpty) 'sudo_password': sudoPassword,
      };
}

class VaultCredential {
  final String id;
  final String name;
  final String authType; // 'password' | 'private_key'
  final String username;
  final String description;
  final String secretCiphertext;
  final bool hasPassword;
  final bool hasPrivateKey;
  final bool hasPassphrase;
  final bool hasSudoPassword;
  final int createdAt;
  final int updatedAt;

  const VaultCredential({
    required this.id,
    required this.name,
    required this.authType,
    required this.username,
    this.description = '',
    this.secretCiphertext = '',
    this.hasPassword = false,
    this.hasPrivateKey = false,
    this.hasPassphrase = false,
    this.hasSudoPassword = false,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toPublicJson() => {
        'id': id,
        'name': name,
        'auth_type': authType,
        'username': username,
        'description': description,
        'has_password': hasPassword,
        'has_private_key': hasPrivateKey,
        'has_passphrase': hasPassphrase,
        'has_sudo_password': hasSudoPassword,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  Map<String, dynamic> toDiskJson() => {
        ...toPublicJson(),
        'secret_ciphertext': secretCiphertext,
      };

  factory VaultCredential.fromDiskJson(Map<String, dynamic> j) =>
      VaultCredential(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        authType: j['auth_type'] as String? ?? 'private_key',
        username: j['username'] as String? ?? 'root',
        description: j['description'] as String? ?? '',
        secretCiphertext: j['secret_ciphertext'] as String? ?? '',
        hasPassword: j['has_password'] == true,
        hasPrivateKey: j['has_private_key'] == true,
        hasPassphrase: j['has_passphrase'] == true,
        hasSudoPassword: j['has_sudo_password'] == true,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      );
}

class VaultGroup {
  final String id;
  final String name;
  final String description;
  final int sortOrder;
  final int createdAt;
  final int updatedAt;

  const VaultGroup({
    required this.id,
    required this.name,
    this.description = '',
    this.sortOrder = 0,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'description': description,
        'sort_order': sortOrder,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  factory VaultGroup.fromJson(Map<String, dynamic> j) {
    final created = (j['created_at'] as num?)?.toInt() ?? 0;
    final updated = (j['updated_at'] as num?)?.toInt() ?? created;
    return VaultGroup(
      id: j['id'] as String? ?? '',
      name: j['name'] as String? ?? '',
      description: j['description'] as String? ?? '',
      sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
      createdAt: created,
      updatedAt: updated == 0 ? created : updated,
    );
  }
}

class VaultServer {
  final String id;
  final String name;
  final String groupId;
  final String host;
  final int port;
  final String credentialId;
  final String jumpServerId;
  final bool isLocal;
  final String osType;
  final List<String> tags;
  final int pollIntervalSec;
  final String status;
  final int lastSeenAt;
  final String osInfo;
  final String kernelInfo;
  final String cpuModel;
  final int cpuCores;
  final String notes;
  final int createdAt;
  final int updatedAt;
  final MetricsSample? latestMetrics;

  const VaultServer({
    required this.id,
    required this.name,
    this.groupId = '',
    required this.host,
    this.port = 22,
    this.credentialId = '',
    this.jumpServerId = '',
    this.isLocal = false,
    this.osType = 'auto',
    this.tags = const [],
    this.pollIntervalSec = 15,
    this.status = 'unknown',
    this.lastSeenAt = 0,
    this.osInfo = '',
    this.kernelInfo = '',
    this.cpuModel = '',
    this.cpuCores = 0,
    this.notes = '',
    required this.createdAt,
    required this.updatedAt,
    this.latestMetrics,
  });

  ServerItem toServerItem() => ServerItem(
        id: id,
        name: name,
        groupId: groupId,
        host: host,
        port: port,
        credentialId: credentialId,
        jumpServerId: jumpServerId,
        isLocal: isLocal,
        osType: osType,
        pollIntervalSec: pollIntervalSec,
        status: status,
        osInfo: osInfo,
        kernelInfo: kernelInfo,
        cpuModel: cpuModel,
        cpuCores: cpuCores,
        latestMetrics: latestMetrics,
      );

  VaultServer copyWith({
    String? name,
    String? groupId,
    String? host,
    int? port,
    String? credentialId,
    String? jumpServerId,
    bool? isLocal,
    String? osType,
    List<String>? tags,
    int? pollIntervalSec,
    String? status,
    int? lastSeenAt,
    String? osInfo,
    String? kernelInfo,
    String? cpuModel,
    int? cpuCores,
    String? notes,
    int? updatedAt,
    MetricsSample? latestMetrics,
  }) =>
      VaultServer(
        id: id,
        name: name ?? this.name,
        groupId: groupId ?? this.groupId,
        host: host ?? this.host,
        port: port ?? this.port,
        credentialId: credentialId ?? this.credentialId,
        jumpServerId: jumpServerId ?? this.jumpServerId,
        isLocal: isLocal ?? this.isLocal,
        osType: osType ?? this.osType,
        tags: tags ?? this.tags,
        pollIntervalSec: pollIntervalSec ?? this.pollIntervalSec,
        status: status ?? this.status,
        lastSeenAt: lastSeenAt ?? this.lastSeenAt,
        osInfo: osInfo ?? this.osInfo,
        kernelInfo: kernelInfo ?? this.kernelInfo,
        cpuModel: cpuModel ?? this.cpuModel,
        cpuCores: cpuCores ?? this.cpuCores,
        notes: notes ?? this.notes,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        latestMetrics: latestMetrics ?? this.latestMetrics,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group_id': groupId,
        'host': host,
        'port': port,
        'credential_id': credentialId,
        'jump_server_id': jumpServerId,
        'is_local': isLocal,
        'os_type': osType,
        'tags': tags,
        'poll_interval_sec': pollIntervalSec,
        'status': status,
        'last_seen_at': lastSeenAt,
        'os_info': osInfo,
        'kernel_info': kernelInfo,
        'cpu_model': cpuModel,
        'cpu_cores': cpuCores,
        'notes': notes,
        'created_at': createdAt,
        'updated_at': updatedAt,
        if (latestMetrics != null) 'latest_metrics': latestMetrics!.toJson(),
      };

  factory VaultServer.fromJson(Map<String, dynamic> j) => VaultServer(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        groupId: j['group_id'] as String? ?? '',
        host: j['host'] as String? ?? '',
        port: (j['port'] as num?)?.toInt() ?? 22,
        credentialId: j['credential_id'] as String? ?? '',
        jumpServerId: j['jump_server_id'] as String? ?? '',
        isLocal: j['is_local'] == true,
        osType: j['os_type'] as String? ?? 'auto',
        tags: ((j['tags'] as List?) ?? []).cast<String>(),
        pollIntervalSec: (j['poll_interval_sec'] as num?)?.toInt() ?? 15,
        status: j['status'] as String? ?? 'unknown',
        lastSeenAt: (j['last_seen_at'] as num?)?.toInt() ?? 0,
        osInfo: j['os_info'] as String? ?? '',
        kernelInfo: j['kernel_info'] as String? ?? '',
        cpuModel: j['cpu_model'] as String? ?? '',
        cpuCores: (j['cpu_cores'] as num?)?.toInt() ?? 0,
        notes: j['notes'] as String? ?? '',
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
        latestMetrics: j['latest_metrics'] is Map<String, dynamic>
            ? MetricsSample.fromJson(
                j['latest_metrics'] as Map<String, dynamic>)
            : null,
      );
}

class TombstoneRecord {
  final String entityType; // 'server' | 'group' | 'credential'
  final String entityId;
  final int deletedAt;

  const TombstoneRecord({
    required this.entityType,
    required this.entityId,
    required this.deletedAt,
  });

  Map<String, dynamic> toJson() => {
        'entity_type': entityType,
        'entity_id': entityId,
        'deleted_at': deletedAt,
      };

  factory TombstoneRecord.fromJson(Map<String, dynamic> j) => TombstoneRecord(
        entityType: j['entity_type'] as String? ?? '',
        entityId: j['entity_id'] as String? ?? '',
        deletedAt: (j['deleted_at'] as num?)?.toInt() ?? 0,
      );
}

class VaultLlmProvider {
  final String id;
  final String name;
  final String providerType; // 'openai_compatible' | 'anthropic' | 'gemini'
  final String baseUrl;
  final String apiKeyCiphertext;
  final String defaultModel;
  final bool isDefault;
  final int createdAt;
  final int updatedAt;

  const VaultLlmProvider({
    required this.id,
    required this.name,
    required this.providerType,
    required this.baseUrl,
    this.apiKeyCiphertext = '',
    required this.defaultModel,
    this.isDefault = false,
    required this.createdAt,
    required this.updatedAt,
  });

  Map<String, dynamic> toPublicJson() => {
        'id': id,
        'name': name,
        'provider_type': providerType,
        'base_url': baseUrl,
        'has_api_key': apiKeyCiphertext.isNotEmpty,
        'default_model': defaultModel,
        'is_default': isDefault,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  Map<String, dynamic> toDiskJson() => {
        ...toPublicJson(),
        'api_key_ciphertext': apiKeyCiphertext,
      };

  factory VaultLlmProvider.fromDiskJson(Map<String, dynamic> j) =>
      VaultLlmProvider(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        providerType: j['provider_type'] as String? ?? 'openai_compatible',
        baseUrl: j['base_url'] as String? ?? '',
        apiKeyCiphertext: j['api_key_ciphertext'] as String? ?? '',
        defaultModel: j['default_model'] as String? ?? '',
        isDefault: j['is_default'] == true,
        createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
      );
}

/// Encrypted pure-Dart local vault storing hosts, groups, credentials, local alerts, snippets, and LLM providers.
class LocalVaultStore {
  static const _uuid = Uuid();

  final File? fileOverride;
  final VaultCipher cipher = VaultCipher();

  bool _loaded = false;
  bool _alertRulesSeeded = false;
  bool _snippetsSeeded = false;

  List<VaultCredential> _credentials = [];
  List<VaultGroup> _groups = [];
  List<VaultServer> _servers = [];
  List<TombstoneRecord> _tombstones = [];
  List<Map<String, dynamic>> _alertRules = [];
  List<AlertEventItem> _alertEvents = [];
  List<Map<String, dynamic>> _snippets = [];
  List<Map<String, dynamic>> _serverCommands = [];
  List<VaultLlmProvider> _llmProviders = [];
  List<Map<String, dynamic>> _agentConversations = [];

  LocalVaultStore({this.fileOverride});

  bool get isMasterPasswordEnabled => cipher.isMasterPasswordEnabled;
  bool get isLocked => cipher.isLocked;

  List<VaultCredential> get credentials => List.unmodifiable(_credentials);
  List<VaultGroup> get groups => List.unmodifiable(_groups);
  List<VaultServer> get servers => List.unmodifiable(_servers);
  List<TombstoneRecord> get tombstones => List.unmodifiable(_tombstones);
  List<Map<String, dynamic>> get alertRules => List.unmodifiable(_alertRules);
  List<AlertEventItem> get alertEvents => List.unmodifiable(_alertEvents);
  List<Map<String, dynamic>> get snippets => List.unmodifiable(_snippets);
  List<Map<String, dynamic>> get serverCommands =>
      List.unmodifiable(_serverCommands);
  List<VaultLlmProvider> get llmProviders => List.unmodifiable(_llmProviders);
  List<Map<String, dynamic>> get agentConversations =>
      List.unmodifiable(_agentConversations);

  static int nextTimestamp([int prev = 0]) {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return max(nowSec, prev + 1);
  }

  static String newId() => _uuid.v4();

  Future<File> _resolveFile() async {
    if (fileOverride != null) return fileOverride!;
    final dir = await LocalConfigStore.resolveStorageDir();
    final sep = Platform.isWindows ? '\\' : '/';
    return File('${dir.path}${sep}vault.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _resolveFile();
      if (await f.exists()) {
        final text = await f.readAsString();
        if (text.trim().isNotEmpty) {
          final j = jsonDecode(text) as Map<String, dynamic>;
          cipher.loadFromJson(j['cipher'] as Map<String, dynamic>?);
          _alertRulesSeeded = j['alert_rules_seeded'] == true;
          _snippetsSeeded = j['snippets_seeded'] == true;
          _credentials = ((j['credentials'] as List?) ?? [])
              .map((e) =>
                  VaultCredential.fromDiskJson(e as Map<String, dynamic>))
              .toList();
          _groups = ((j['groups'] as List?) ?? [])
              .map((e) => VaultGroup.fromJson(e as Map<String, dynamic>))
              .toList();
          _servers = ((j['servers'] as List?) ?? [])
              .map((e) => VaultServer.fromJson(e as Map<String, dynamic>))
              .toList();
          _tombstones = ((j['tombstones'] as List?) ?? [])
              .map((e) => TombstoneRecord.fromJson(e as Map<String, dynamic>))
              .toList();
          _alertRules = ((j['alert_rules'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _alertEvents = ((j['alert_events'] as List?) ?? [])
              .map((e) => AlertEventItem.fromJson(e as Map<String, dynamic>))
              .toList();
          _snippets = ((j['snippets'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _serverCommands = ((j['server_commands'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _llmProviders = ((j['llm_providers'] as List?) ?? [])
              .map((e) =>
                  VaultLlmProvider.fromDiskJson(e as Map<String, dynamic>))
              .toList();
          _agentConversations = ((j['agent_conversations'] as List?) ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
        } else {
          cipher.loadFromJson(null);
        }
      } else {
        cipher.loadFromJson(null);
      }
    } catch (_) {
      cipher.loadFromJson(null);
    }

    var dirty = false;
    if (!_alertRulesSeeded) {
      _seedDefaultAlertRules();
      _alertRulesSeeded = true;
      dirty = true;
    }
    if (!_snippetsSeeded) {
      _seedDefaultSnippets();
      _snippetsSeeded = true;
      dirty = true;
    }
    if (dirty) {
      await save();
    }
  }

  void _seedDefaultAlertRules() {
    final now = nextTimestamp();
    _alertRules = [
      {
        'id': 'local-rule-offline',
        'name': 'SSH 离线告警',
        'enabled': true,
        'scope_type': 'global',
        'scope_id': '',
        'metric': 'offline',
        'operator': '==',
        'threshold': 1.0,
        'duration_sec': 0,
        'cooldown_sec': 300,
        'severity': 'critical',
        'channel_ids': const <String>[],
        'created_at': now,
        'updated_at': now,
      },
      {
        'id': 'local-rule-cpu',
        'name': 'CPU 使用率过高告警',
        'enabled': true,
        'scope_type': 'global',
        'scope_id': '',
        'metric': 'cpu_pct',
        'operator': '>',
        'threshold': 90.0,
        'duration_sec': 0,
        'cooldown_sec': 300,
        'severity': 'warning',
        'channel_ids': const <String>[],
        'created_at': now,
        'updated_at': now,
      },
      {
        'id': 'local-rule-mem',
        'name': '内存使用率过高告警',
        'enabled': true,
        'scope_type': 'global',
        'scope_id': '',
        'metric': 'mem_pct',
        'operator': '>',
        'threshold': 90.0,
        'duration_sec': 0,
        'cooldown_sec': 300,
        'severity': 'warning',
        'channel_ids': const <String>[],
        'created_at': now,
        'updated_at': now,
      },
      {
        'id': 'local-rule-disk',
        'name': '磁盘空间不足告警',
        'enabled': true,
        'scope_type': 'global',
        'scope_id': '',
        'metric': 'disk_pct',
        'operator': '>',
        'threshold': 90.0,
        'duration_sec': 0,
        'cooldown_sec': 300,
        'severity': 'critical',
        'channel_ids': const <String>[],
        'created_at': now,
        'updated_at': now,
      },
    ];
  }

  void _seedDefaultSnippets() {
    _snippets = [
      {
        'id': 'snip-top',
        'name': '进程资源占用 (Top)',
        'category': 'linux',
        'content': 'ps aux --sort=-%cpu | head -n 15'
      },
      {
        'id': 'snip-df',
        'name': '磁盘空间 (df -h)',
        'category': 'linux',
        'content': 'df -h'
      },
      {
        'id': 'snip-mem',
        'name': '内存状态 (free -m)',
        'category': 'linux',
        'content': 'free -m'
      },
      {
        'id': 'snip-ports',
        'name': '监听端口 (ss)',
        'category': 'linux',
        'content': 'ss -tulpn'
      },
      {
        'id': 'snip-docker',
        'name': 'Docker 容器列表',
        'category': 'linux',
        'content': 'docker ps'
      },
      {
        'id': 'snip-journal',
        'name': '系统日志 (journalctl)',
        'category': 'linux',
        'content': 'journalctl -n 50 --no-pager'
      },
      {
        'id': 'snip-win-proc',
        'name': 'Windows Top 进程',
        'category': 'windows',
        'content':
            'Get-Process | Sort-Object CPU -Descending | Select-Object -First 15'
      },
      {
        'id': 'snip-mac-vm',
        'name': 'macOS 内存压力',
        'category': 'macos',
        'content': 'vm_stat && top -l 1 -n 10'
      },
    ];
  }

  List<Map<String, dynamic>> serverCommandsFor(String serverId) =>
      _serverCommands
          .where((c) => c['server_id'] == serverId)
          .map((c) => Map<String, dynamic>.from(c))
          .toList();

  Future<Map<String, dynamic>> createServerCommand({
    String? id,
    required String serverId,
    required String name,
    required String content,
    String description = '',
    bool useSudo = false,
    int? createdAt,
    int? updatedAt,
  }) async {
    await load();
    final created = createdAt ?? nextTimestamp();
    final now = updatedAt ?? created;
    final cmd = <String, dynamic>{
      'id': id ?? newId(),
      'server_id': serverId,
      'name': name,
      'content': content,
      'description': description,
      'use_sudo': useSudo,
      'created_at': created,
      'updated_at': now,
    };
    _serverCommands.add(cmd);
    await save();
    return Map<String, dynamic>.from(cmd);
  }

  Future<void> updateServerCommand(
    String serverId,
    String id, {
    required String name,
    required String content,
    String description = '',
    bool useSudo = false,
  }) async {
    await load();
    final idx = _serverCommands
        .indexWhere((c) => c['id'] == id && c['server_id'] == serverId);
    if (idx < 0) return;
    final old = _serverCommands[idx];
    _serverCommands[idx] = {
      ...old,
      'name': name,
      'content': content,
      'description': description,
      'use_sudo': useSudo,
      'updated_at': nextTimestamp((old['updated_at'] as num?)?.toInt() ?? 0),
    };
    await save();
  }

  Future<void> deleteServerCommand(String serverId, String id) async {
    await load();
    final before = _serverCommands.length;
    _serverCommands
        .removeWhere((c) => c['id'] == id && c['server_id'] == serverId);
    if (_serverCommands.length != before) await save();
  }

  Future<void> replaceServerCommands(
    String serverId,
    List<Map<String, dynamic>> commands,
  ) async {
    await load();
    final normalized = commands
        .map((c) => {
              ...Map<String, dynamic>.from(c),
              'server_id': serverId,
            })
        .toList();
    final current = serverCommandsFor(serverId);
    if (jsonEncode(current) == jsonEncode(normalized)) return;
    _serverCommands.removeWhere((c) => c['server_id'] == serverId);
    _serverCommands.addAll(normalized);
    await save();
  }

  Future<void> save() async {
    try {
      final f = await _resolveFile();
      await f.parent.create(recursive: true);
      final payload = {
        'version': 1,
        'cipher': cipher.toJson(),
        'alert_rules_seeded': _alertRulesSeeded,
        'snippets_seeded': _snippetsSeeded,
        'credentials': _credentials.map((e) => e.toDiskJson()).toList(),
        'groups': _groups.map((e) => e.toJson()).toList(),
        'servers': _servers.map((e) => e.toJson()).toList(),
        'tombstones': _tombstones.map((e) => e.toJson()).toList(),
        'alert_rules': _alertRules,
        'alert_events': _alertEvents.map((e) => e.toJson()).toList(),
        'snippets': _snippets,
        'server_commands': _serverCommands,
        'llm_providers': _llmProviders.map((e) => e.toDiskJson()).toList(),
        'agent_conversations': _agentConversations,
      };
      await f.writeAsString(jsonEncode(payload));
    } catch (_) {
      // Ignore read-only test sandbox errors
    }
  }

  // --- Master password ---

  Future<void> enableMasterPassword(String password) async {
    await load();
    cipher.enableMasterPassword(password);
    await save();
  }

  Future<bool> unlockWithPassword(String password) async {
    await load();
    return cipher.unlockWithPassword(password);
  }

  Future<bool> changeMasterPassword(
      String oldPassword, String newPassword) async {
    await load();
    final ok = cipher.changeMasterPassword(oldPassword, newPassword);
    if (ok) await save();
    return ok;
  }

  Future<bool> disableMasterPassword(String password) async {
    await load();
    final ok = cipher.disableMasterPassword(password);
    if (ok) await save();
    return ok;
  }

  void lock() => cipher.lock();

  // --- Credentials ---

  CredentialSecret decryptCredentialSecret(VaultCredential cred) {
    if (cred.secretCiphertext.isEmpty) return const CredentialSecret();
    try {
      return CredentialSecret.fromJson(
          cipher.decryptJson(cred.secretCiphertext));
    } catch (_) {
      return const CredentialSecret();
    }
  }

  CredentialSecret? getCredentialSecretById(String credId) {
    final cred = _credentials.where((c) => c.id == credId).firstOrNull;
    if (cred == null) return null;
    return decryptCredentialSecret(cred);
  }

  VaultCredential? getCredential(String id) =>
      _credentials.where((c) => c.id == id).firstOrNull;

  Future<VaultCredential> createCredential({
    String? id,
    required String name,
    required String authType,
    required String username,
    String description = '',
    required CredentialSecret secret,
    int? createdAt,
    int? updatedAt,
  }) async {
    await load();
    final cid = (id != null && id.isNotEmpty) ? id : newId();
    final now = updatedAt ?? nextTimestamp();
    final enc = secret.isEmpty ? '' : cipher.encryptJson(secret.toJson());
    final rec = VaultCredential(
      id: cid,
      name: name.trim(),
      authType: authType,
      username: username.trim(),
      description: description,
      secretCiphertext: enc,
      hasPassword: secret.password.isNotEmpty,
      hasPrivateKey: secret.privateKey.isNotEmpty,
      hasPassphrase: secret.passphrase.isNotEmpty,
      hasSudoPassword: secret.sudoPassword.isNotEmpty,
      createdAt: createdAt ?? now,
      updatedAt: now,
    );
    _credentials.removeWhere((c) => c.id == cid);
    _credentials.insert(0, rec);
    _removeTombstone('credential', cid);
    await save();
    return rec;
  }

  Future<VaultCredential> updateCredential(
    String id, {
    String? name,
    String? authType,
    String? username,
    String? description,
    String? password,
    String? privateKey,
    String? passphrase,
    String? sudoPassword,
  }) async {
    await load();
    final idx = _credentials.indexWhere((c) => c.id == id);
    if (idx < 0) throw StateError('Credential not found: $id');
    final old = _credentials[idx];
    final oldSec = decryptCredentialSecret(old);
    final nextSec = CredentialSecret(
      password: password ?? oldSec.password,
      privateKey: privateKey ?? oldSec.privateKey,
      passphrase: passphrase ?? oldSec.passphrase,
      sudoPassword: sudoPassword ?? oldSec.sudoPassword,
    );
    final enc = nextSec.isEmpty ? '' : cipher.encryptJson(nextSec.toJson());
    final now = nextTimestamp(old.updatedAt);
    final next = VaultCredential(
      id: old.id,
      name: (name != null && name.trim().isNotEmpty) ? name.trim() : old.name,
      authType: (authType == 'password' || authType == 'private_key')
          ? authType!
          : old.authType,
      username: (username != null && username.trim().isNotEmpty)
          ? username.trim()
          : old.username,
      description: description ?? old.description,
      secretCiphertext: enc,
      hasPassword: nextSec.password.isNotEmpty,
      hasPrivateKey: nextSec.privateKey.isNotEmpty,
      hasPassphrase: nextSec.passphrase.isNotEmpty,
      hasSudoPassword: nextSec.sudoPassword.isNotEmpty,
      createdAt: old.createdAt,
      updatedAt: now,
    );
    _credentials[idx] = next;
    await save();
    return next;
  }

  Future<void> deleteCredential(String id) async {
    await load();
    _credentials.removeWhere((c) => c.id == id);
    _recordTombstone('credential', id);
    await save();
  }

  // --- Groups ---

  Future<VaultGroup> createGroup({
    String? id,
    required String name,
    String description = '',
    int sortOrder = 0,
  }) async {
    await load();
    final gid = (id != null && id.isNotEmpty) ? id : newId();
    final now = nextTimestamp();
    final grp = VaultGroup(
      id: gid,
      name: name.trim(),
      description: description,
      sortOrder: sortOrder,
      createdAt: now,
      updatedAt: now,
    );
    _groups.removeWhere((g) => g.id == gid);
    _groups.add(grp);
    _removeTombstone('group', gid);
    await save();
    return grp;
  }

  Future<void> deleteGroup(String id) async {
    await load();
    _groups.removeWhere((g) => g.id == id);
    for (var i = 0; i < _servers.length; i++) {
      if (_servers[i].groupId == id) {
        _servers[i] = _servers[i].copyWith(
          groupId: '',
          updatedAt: nextTimestamp(_servers[i].updatedAt),
        );
      }
    }
    _recordTombstone('group', id);
    await save();
  }

  // --- Servers ---

  VaultServer? getServer(String id) =>
      _servers.where((s) => s.id == id).firstOrNull;

  Future<VaultServer> createServer({
    String? id,
    required String name,
    String groupId = '',
    required String host,
    int port = 22,
    String credentialId = '',
    String jumpServerId = '',
    bool isLocal = false,
    String osType = 'auto',
    List<String> tags = const [],
    int pollIntervalSec = 15,
    String notes = '',
  }) async {
    await load();
    final sid = (id != null && id.isNotEmpty) ? id : newId();
    final now = nextTimestamp();
    final srv = VaultServer(
      id: sid,
      name: name.trim(),
      groupId: groupId,
      host: host.trim(),
      port: isLocal ? 0 : (port <= 0 ? 22 : port),
      credentialId: isLocal ? '' : credentialId,
      jumpServerId: isLocal ? '' : jumpServerId,
      isLocal: isLocal,
      osType: osType.isEmpty ? 'auto' : osType,
      tags: tags,
      pollIntervalSec: pollIntervalSec < 5 ? 15 : pollIntervalSec,
      notes: notes,
      createdAt: now,
      updatedAt: now,
    );
    _servers.removeWhere((s) => s.id == sid);
    _servers.add(srv);
    _removeTombstone('server', sid);
    await save();
    return srv;
  }

  Future<VaultServer> updateServer(
    String id, {
    String? name,
    String? groupId,
    String? host,
    int? port,
    String? credentialId,
    String? jumpServerId,
    bool? isLocal,
    String? osType,
    List<String>? tags,
    int? pollIntervalSec,
    String? notes,
  }) async {
    await load();
    final idx = _servers.indexWhere((s) => s.id == id);
    if (idx < 0) throw StateError('Server not found: $id');
    final old = _servers[idx];
    final nextLocal = isLocal ?? old.isLocal;
    final next = old.copyWith(
      name: name?.trim(),
      groupId: groupId,
      host: nextLocal ? '127.0.0.1' : host?.trim(),
      port: nextLocal ? 0 : (port != null && port > 0 ? port : old.port),
      credentialId: nextLocal ? '' : credentialId,
      jumpServerId: nextLocal ? '' : jumpServerId,
      isLocal: nextLocal,
      osType: osType,
      tags: tags,
      pollIntervalSec: pollIntervalSec,
      notes: notes,
      updatedAt: nextTimestamp(old.updatedAt),
    );
    _servers[idx] = next;
    await save();
    return next;
  }

  Future<void> updateServerRuntime(
    String id, {
    required String status,
    int? lastSeenAt,
    String? osInfo,
    String? kernelInfo,
    String? cpuModel,
    int? cpuCores,
    MetricsSample? latestMetrics,
  }) async {
    await load();
    final idx = _servers.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final old = _servers[idx];
    _servers[idx] = old.copyWith(
      status: status,
      lastSeenAt: lastSeenAt ?? old.lastSeenAt,
      osInfo: (osInfo != null && osInfo.isNotEmpty) ? osInfo : old.osInfo,
      kernelInfo: (kernelInfo != null && kernelInfo.isNotEmpty)
          ? kernelInfo
          : old.kernelInfo,
      cpuModel:
          (cpuModel != null && cpuModel.isNotEmpty) ? cpuModel : old.cpuModel,
      cpuCores: (cpuCores != null && cpuCores > 0) ? cpuCores : old.cpuCores,
      latestMetrics: latestMetrics ?? old.latestMetrics,
    );
    await save();
  }

  Future<void> deleteServer(String id) async {
    await load();
    _servers.removeWhere((s) => s.id == id);
    _serverCommands.removeWhere((c) => c['server_id'] == id);
    for (var i = 0; i < _servers.length; i++) {
      if (_servers[i].jumpServerId == id) {
        _servers[i] = _servers[i].copyWith(
          jumpServerId: '',
          updatedAt: nextTimestamp(_servers[i].updatedAt),
        );
      }
    }
    _recordTombstone('server', id);
    await save();
  }

  void _recordTombstone(String entityType, String entityId) {
    final idx = _tombstones.indexWhere(
      (t) => t.entityType == entityType && t.entityId == entityId,
    );
    final prevTs = idx >= 0 ? _tombstones[idx].deletedAt : 0;
    final rec = TombstoneRecord(
      entityType: entityType,
      entityId: entityId,
      deletedAt: nextTimestamp(prevTs),
    );
    if (idx >= 0) {
      _tombstones[idx] = rec;
    } else {
      _tombstones.add(rec);
    }
  }

  void _removeTombstone(String entityType, String entityId) {
    _tombstones.removeWhere(
      (t) => t.entityType == entityType && t.entityId == entityId,
    );
  }

  // --- Sync replace helper ---

  Future<void> applySyncedState({
    required List<VaultGroup> groups,
    required List<VaultCredential> credentials,
    required List<VaultServer> servers,
    required List<TombstoneRecord> tombstones,
  }) async {
    await load();
    final oldById = {for (final s in _servers) s.id: s};
    _groups = List<VaultGroup>.from(groups);
    _credentials = List<VaultCredential>.from(credentials);
    _servers = servers.map((s) {
      final prev = oldById[s.id];
      if (prev == null) return s;
      return s.copyWith(
        status: s.status == 'unknown' && prev.status != 'unknown'
            ? prev.status
            : s.status,
        latestMetrics: s.latestMetrics ?? prev.latestMetrics,
      );
    }).toList();
    _tombstones = List<TombstoneRecord>.from(tombstones);
    await save();
  }

  // --- Alert Rules & Events ---

  Future<Map<String, dynamic>> upsertAlertRule(
    Map<String, dynamic> payload, {
    String? id,
  }) async {
    await load();
    final rid = (id != null && id.isNotEmpty) ? id : newId();
    final idx = _alertRules.indexWhere((r) => r['id'] == rid);
    final prevTs =
        idx >= 0 ? ((_alertRules[idx]['updated_at'] as num?)?.toInt() ?? 0) : 0;
    final now = nextTimestamp(prevTs);
    final createdAt = idx >= 0
        ? ((_alertRules[idx]['created_at'] as num?)?.toInt() ?? now)
        : now;
    final next = {
      ...payload,
      'id': rid,
      'created_at': createdAt,
      'updated_at': now,
    };
    if (idx >= 0) {
      _alertRules[idx] = next;
    } else {
      _alertRules.add(next);
    }
    await save();
    return next;
  }

  Future<void> deleteAlertRule(String id) async {
    await load();
    _alertRules.removeWhere((r) => r['id'] == id);
    await save();
  }

  Future<void> replaceAlertEvents(List<AlertEventItem> events) async {
    await load();
    _alertEvents = List<AlertEventItem>.from(events);
    await save();
  }

  Future<void> ackAlert(String id) async {
    await load();
    _alertEvents = _alertEvents
        .map((e) => e.id == id ? e.copyWith(acked: true) : e)
        .toList();
    await save();
  }

  Future<void> ackAllAlerts() async {
    await load();
    _alertEvents = _alertEvents.map((e) => e.copyWith(acked: true)).toList();
    await save();
  }

  // --- LLM Providers ---

  String decryptProviderApiKey(VaultLlmProvider p) {
    if (p.apiKeyCiphertext.isEmpty) return '';
    try {
      return cipher.decryptString(p.apiKeyCiphertext);
    } catch (_) {
      return '';
    }
  }

  VaultLlmProvider? getLlmProvider(String id) =>
      _llmProviders.where((p) => p.id == id).firstOrNull;

  Future<VaultLlmProvider> createLlmProvider({
    required String name,
    required String providerType,
    required String baseUrl,
    required String apiKey,
    required String defaultModel,
    bool isDefault = false,
  }) async {
    await load();
    final now = nextTimestamp();
    if (isDefault || _llmProviders.isEmpty) {
      _llmProviders = _llmProviders
          .map((p) => VaultLlmProvider(
                id: p.id,
                name: p.name,
                providerType: p.providerType,
                baseUrl: p.baseUrl,
                apiKeyCiphertext: p.apiKeyCiphertext,
                defaultModel: p.defaultModel,
                isDefault: false,
                createdAt: p.createdAt,
                updatedAt: p.updatedAt,
              ))
          .toList();
    }
    final rec = VaultLlmProvider(
      id: newId(),
      name: name.trim(),
      providerType: providerType,
      baseUrl: baseUrl.trim(),
      apiKeyCiphertext: apiKey.isEmpty ? '' : cipher.encryptString(apiKey),
      defaultModel: defaultModel.trim(),
      isDefault: isDefault || _llmProviders.isEmpty,
      createdAt: now,
      updatedAt: now,
    );
    _llmProviders.add(rec);
    await save();
    return rec;
  }

  Future<void> deleteLlmProvider(String id) async {
    await load();
    _llmProviders.removeWhere((p) => p.id == id);
    await save();
  }

  // --- Agent Conversations ---

  Map<String, dynamic>? getAgentConversation(String id) =>
      _agentConversations.where((c) => c['id'] == id).firstOrNull;

  Future<Map<String, dynamic>> createAgentConversation({
    required String title,
    required String serverId,
    required String providerId,
    required String safetyMode,
  }) async {
    await load();
    final now = nextTimestamp();
    final conv = {
      'id': newId(),
      'title': title,
      'server_id': serverId,
      'provider_id': providerId,
      'safety_mode': safetyMode,
      'created_at': now,
      'updated_at': now,
      'messages': <Map<String, dynamic>>[],
      'pending_approvals': <Map<String, dynamic>>[],
    };
    _agentConversations.insert(0, conv);
    await save();
    return conv;
  }

  Future<void> saveAgentConversation(Map<String, dynamic> conv) async {
    await load();
    final id = conv['id'] as String? ?? '';
    final idx = _agentConversations.indexWhere((c) => c['id'] == id);
    if (idx >= 0) {
      _agentConversations[idx] = conv;
    } else {
      _agentConversations.insert(0, conv);
    }
    await save();
  }

  Future<void> deleteAgentConversation(String id) async {
    await load();
    _agentConversations.removeWhere((c) => c['id'] == id);
    await save();
  }
}
