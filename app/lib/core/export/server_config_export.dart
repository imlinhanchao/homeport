import 'dart:convert';

import '../api/models.dart';
import '../storage/local_vault_store.dart';

/// Result of building a portable server configuration export.
class ServerConfigExport {
  final String json;
  final int serverCount;
  final int credentialCount;
  final int groupCount;
  final int commandCount;
  final int credentialsWithoutSecret;
  final List<String> missingCredentialIds;

  const ServerConfigExport({
    required this.json,
    required this.serverCount,
    required this.credentialCount,
    required this.groupCount,
    required this.commandCount,
    required this.credentialsWithoutSecret,
    required this.missingCredentialIds,
  });
}

/// Builds a portable JSON document with selected servers, their groups and
/// linked SSH credentials (including decrypted secrets when requested).
class ServerConfigExporter {
  static const format = 'homeport.server-config';
  static const version = 1;

  static Future<ServerConfigExport> build({
    required List<ServerItem> servers,
    required LocalVaultStore vault,
    required String exportedBy,
    bool includeCredentials = true,
    Map<String, List<ServerCommand>> commandsByServer = const {},
    DateTime? now,
  }) async {
    await vault.load();
    final stamp = now ?? DateTime.now();
    final credentialIds = <String>[];
    final missingCredentialIds = <String>[];

    for (final server in servers) {
      final credId = server.credentialId;
      if (credId.isEmpty) continue;
      if (vault.getCredential(credId) == null) {
        if (!missingCredentialIds.contains(credId)) {
          missingCredentialIds.add(credId);
        }
        continue;
      }
      if (!credentialIds.contains(credId)) credentialIds.add(credId);
    }

    final groupIds =
        servers.map((s) => s.groupId).where((id) => id.isNotEmpty).toSet();
    final groups = vault.groups
        .where((g) => groupIds.contains(g.id))
        .map((g) => {
              'id': g.id,
              'name': g.name,
              'description': g.description,
              'sort_order': g.sortOrder,
              'created_at': g.createdAt,
              'updated_at': g.updatedAt,
            })
        .toList();

    final credentials = <Map<String, dynamic>>[];
    var credentialsWithoutSecret = 0;
    for (final credId in credentialIds) {
      final cred = vault.getCredential(credId)!;
      final secret = vault.decryptCredentialSecret(cred);
      final hasSecret = !secret.isEmpty;
      if (includeCredentials &&
          !hasSecret &&
          (cred.hasPassword ||
              cred.hasPrivateKey ||
              cred.hasPassphrase ||
              cred.hasSudoPassword)) {
        credentialsWithoutSecret++;
      }
      credentials.add({
        'id': cred.id,
        'name': cred.name,
        'auth_type': cred.authType,
        'username': cred.username,
        'description': cred.description,
        'has_password': cred.hasPassword,
        'has_private_key': cred.hasPrivateKey,
        'has_passphrase': cred.hasPassphrase,
        'has_sudo_password': cred.hasSudoPassword,
        if (includeCredentials) 'secret': secret.toJson(),
        if (includeCredentials && !hasSecret) 'secret_missing': true,
        'created_at': cred.createdAt,
        'updated_at': cred.updatedAt,
      });
    }

    var commandCount = 0;
    final serverDocs = servers.map((server) {
      final local = vault.getServer(server.id);
      final group =
          vault.groups.where((g) => g.id == server.groupId).firstOrNull;
      final cred = vault.getCredential(server.credentialId);
      final commands = commandsByServer[server.id] ??
          vault
              .serverCommandsFor(server.id)
              .map(ServerCommand.fromJson)
              .toList();
      commandCount += commands.length;
      return {
        'id': server.id,
        'name': server.name,
        'group_id': server.groupId,
        'group_name': group?.name ?? '',
        'host': server.host,
        'port': server.port,
        'credential_id': server.credentialId,
        'credential_name': cred?.name ?? '',
        'jump_server_id': server.jumpServerId,
        'is_local': local?.isLocal ?? server.isLocal,
        'os_type': local?.osType ?? server.osType,
        'tags': local?.tags ?? const <String>[],
        'poll_interval_sec': local?.pollIntervalSec ?? server.pollIntervalSec,
        'notes': local?.notes ?? '',
        'status': server.status,
        'created_at': local?.createdAt ?? 0,
        'updated_at': local?.updatedAt ?? 0,
        'commands': commands
            .map((c) => {
                  'name': c.name,
                  'content': c.content,
                  'description': c.description,
                  'use_sudo': c.useSudo,
                  'created_at': c.createdAt,
                  'updated_at': c.updatedAt,
                })
            .toList(),
      };
    }).toList();

    final doc = <String, dynamic>{
      'format': format,
      'version': version,
      'exported_at': stamp.millisecondsSinceEpoch ~/ 1000,
      'exported_at_iso': stamp.toUtc().toIso8601String(),
      'exported_by': exportedBy,
      'includes_credentials': includeCredentials,
      'server_count': serverDocs.length,
      'credential_count': credentials.length,
      'command_count': commandCount,
      'servers': serverDocs,
      'groups': groups,
      'credentials': credentials,
      if (missingCredentialIds.isNotEmpty)
        'missing_credential_ids': missingCredentialIds,
    };

    return ServerConfigExport(
      json: const JsonEncoder.withIndent('  ').convert(doc),
      serverCount: serverDocs.length,
      credentialCount: credentials.length,
      groupCount: groups.length,
      commandCount: commandCount,
      credentialsWithoutSecret: credentialsWithoutSecret,
      missingCredentialIds: missingCredentialIds,
    );
  }

  static String fileName([DateTime? now]) {
    final t = now ?? DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'homeport-servers-${t.year}${two(t.month)}${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}${two(t.second)}.json';
  }
}
