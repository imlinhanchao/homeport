import '../api/api_client.dart';
import '../api/models.dart';
import '../storage/local_vault_store.dart';

class SyncService {
  static Future<String> syncWithServer(
    ApiClient api,
    LocalVaultStore vault,
  ) async {
    await vault.load();
    if (vault.isLocked) return '';

    final reqBody = {
      'groups': vault.groups.map((g) => g.toJson()).toList(),
      'credentials': vault.credentials.map((c) {
        final sec = vault.decryptCredentialSecret(c);
        return {
          'id': c.id,
          'name': c.name,
          'auth_type': c.authType,
          'username': c.username,
          'description': c.description,
          'secret': sec.toJson(),
          'created_at': c.createdAt,
          'updated_at': c.updatedAt,
        };
      }).toList(),
      'servers': vault.servers
          .where((s) => !s.isLocal)
          .map((s) => {
                'id': s.id,
                'name': s.name,
                'group_id': s.groupId,
                'host': s.host,
                'port': s.port,
                'credential_id': s.credentialId,
                'jump_server_id': s.jumpServerId,
                'is_local': false,
                'os_type': s.osType,
                'tags': s.tags,
                'poll_interval_sec': s.pollIntervalSec,
                'notes': s.notes,
                'created_at': s.createdAt,
                'updated_at': s.updatedAt,
              })
          .toList(),
      'tombstones': vault.tombstones.map((t) => t.toJson()).toList(),
    };

    final res = await api.request('POST', '/api/v1/sync', body: reqBody)
        as Map<String, dynamic>;

    final groups = ((res['groups'] as List?) ?? [])
        .map((e) => VaultGroup.fromJson(e as Map<String, dynamic>))
        .toList();

    final credentials = <VaultCredential>[];
    for (final raw in ((res['credentials'] as List?) ?? [])) {
      final j = raw as Map<String, dynamic>;
      final secMap = (j['secret'] as Map<String, dynamic>?) ?? const {};
      final sec = CredentialSecret.fromJson(secMap);
      final enc = sec.isEmpty ? '' : vault.cipher.encryptJson(sec.toJson());
      final created = (j['created_at'] as num?)?.toInt() ?? 0;
      final updated = (j['updated_at'] as num?)?.toInt() ?? created;
      credentials.add(VaultCredential(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        authType: j['auth_type'] as String? ?? 'private_key',
        username: j['username'] as String? ?? 'root',
        description: j['description'] as String? ?? '',
        secretCiphertext: enc,
        hasPassword: sec.password.isNotEmpty,
        hasPrivateKey: sec.privateKey.isNotEmpty,
        hasPassphrase: sec.passphrase.isNotEmpty,
        hasSudoPassword: sec.sudoPassword.isNotEmpty,
        createdAt: created,
        updatedAt: updated,
      ));
    }

    final servers = <VaultServer>[];
    for (final raw in ((res['servers'] as List?) ?? [])) {
      final j = raw as Map<String, dynamic>;
      final created = (j['created_at'] as num?)?.toInt() ?? 0;
      final updated = (j['updated_at'] as num?)?.toInt() ?? created;
      servers.add(VaultServer(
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
        osInfo: j['os_info'] as String? ?? '',
        kernelInfo: j['kernel_info'] as String? ?? '',
        cpuModel: j['cpu_model'] as String? ?? '',
        cpuCores: (j['cpu_cores'] as num?)?.toInt() ?? 0,
        notes: j['notes'] as String? ?? '',
        createdAt: created,
        updatedAt: updated,
        latestMetrics: j['latest_metrics'] is Map<String, dynamic>
            ? MetricsSample.fromJson(j['latest_metrics'] as Map<String, dynamic>)
            : null,
      ));
    }

    final tombstones = ((res['tombstones'] as List?) ?? [])
        .map((e) => TombstoneRecord.fromJson(e as Map<String, dynamic>))
        .toList();

    await vault.applySyncedState(
      groups: groups,
      credentials: credentials,
      servers: servers,
      tombstones: tombstones,
    );

    final conflicts = (res['conflicts'] as List?) ?? const [];
    if (conflicts.isNotEmpty) {
      return '同步完成：检测到 ${conflicts.length} 台同地址主机，已自动保留双份记录';
    }
    return '';
  }
}
