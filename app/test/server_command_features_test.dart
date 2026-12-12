import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/export/server_config_export.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';

void main() {
  group('server command vault storage', () {
    late Directory tmpDir;
    late LocalVaultStore vault;

    setUp(() async {
      tmpDir =
          await Directory.systemTemp.createTemp('homeport_server_commands_');
      vault = LocalVaultStore(fileOverride: File('${tmpDir.path}/vault.json'));
      await vault.load();
    });

    tearDown(() async {
      await tmpDir.delete(recursive: true);
    });

    test('creates, updates and deletes server-scoped commands', () async {
      final server =
          await vault.createServer(name: 'edge-01', host: '10.0.0.5');
      final other = await vault.createServer(name: 'edge-02', host: '10.0.0.6');

      final created = await vault.createServerCommand(
        serverId: server.id,
        name: '查看磁盘',
        content: 'df -h',
        description: '空间排查',
      );
      expect(created['server_id'], server.id);
      expect(created['use_sudo'], false);

      await vault.createServerCommand(
        serverId: other.id,
        name: '重启 Nginx',
        content: 'systemctl restart nginx',
        useSudo: true,
      );

      expect(vault.serverCommandsFor(server.id).length, 1);
      expect(vault.serverCommandsFor(other.id).length, 1);

      await vault.updateServerCommand(
        server.id,
        created['id'] as String,
        name: '查看磁盘与 inode',
        content: 'df -hT && df -i',
        useSudo: true,
      );
      final updated = vault.serverCommandsFor(server.id).single;
      expect(updated['name'], '查看磁盘与 inode');
      expect(updated['content'], 'df -hT && df -i');
      expect(updated['use_sudo'], true);
      expect(updated['created_at'], created['created_at']);

      // Re-open from disk to ensure commands persist inside the vault.
      final reopened =
          LocalVaultStore(fileOverride: File('${tmpDir.path}/vault.json'));
      await reopened.load();
      expect(
          reopened.serverCommandsFor(server.id).single['name'], '查看磁盘与 inode');

      await vault.deleteServerCommand(server.id, created['id'] as String);
      expect(vault.serverCommandsFor(server.id), isEmpty);

      // Deleting a server removes its commands too.
      await vault.deleteServer(other.id);
      expect(vault.serverCommandsFor(other.id), isEmpty);
    });
  });

  group('server config export', () {
    late Directory tmpDir;
    late LocalVaultStore vault;

    setUp(() async {
      tmpDir = await Directory.systemTemp.createTemp('homeport_export_');
      vault = LocalVaultStore(fileOverride: File('${tmpDir.path}/vault.json'));
      await vault.load();
    });

    tearDown(() async {
      await tmpDir.delete(recursive: true);
    });

    test('exports selected servers with groups and decrypted credentials',
        () async {
      final group = await vault.createGroup(name: '生产环境');
      final cred = await vault.createCredential(
        name: 'prod-ssh',
        authType: 'password',
        username: 'ops',
        secret: const CredentialSecret(
            password: 'super-secret-pw', sudoPassword: 'sudo-pw'),
      );
      final server = await vault.createServer(
        name: 'edge-01',
        groupId: group.id,
        host: '10.0.0.5',
        credentialId: cred.id,
        tags: const ['prod', 'edge'],
        notes: 'primary node',
      );
      await vault.createServer(name: 'edge-02', host: '10.0.0.6');
      await vault.createServerCommand(
        serverId: server.id,
        name: '查看磁盘',
        content: 'df -h',
        description: '空间排查',
      );
      await vault.createServerCommand(
        serverId: server.id,
        name: '重启 Nginx',
        content: 'systemctl restart nginx',
        useSudo: true,
      );

      final result = await ServerConfigExporter.build(
        servers: [server.toServerItem()],
        vault: vault,
        exportedBy: 'admin',
        now: DateTime(2026, 12, 12, 22, 30, 5),
      );

      expect(result.serverCount, 1);
      expect(result.credentialCount, 1);
      expect(result.groupCount, 1);
      expect(result.commandCount, 2);
      final doc = jsonDecode(result.json) as Map<String, dynamic>;
      expect(doc['format'], 'homeport.server-config');
      expect(doc['includes_credentials'], true);
      expect(doc['exported_by'], 'admin');

      final serverDoc = (doc['servers'] as List).single as Map<String, dynamic>;
      expect(serverDoc['id'], server.id);
      expect(serverDoc['credential_name'], 'prod-ssh');
      expect(serverDoc['group_name'], '生产环境');
      expect(serverDoc['tags'], ['prod', 'edge']);
      expect(serverDoc['notes'], 'primary node');
      final commandDocs =
          (serverDoc['commands'] as List).cast<Map<String, dynamic>>();
      expect(commandDocs.map((c) => c['name']), ['查看磁盘', '重启 Nginx']);
      expect(commandDocs.last['use_sudo'], true);
      expect(doc['command_count'], 2);

      final credDoc =
          (doc['credentials'] as List).single as Map<String, dynamic>;
      expect(credDoc['name'], 'prod-ssh');
      expect(credDoc['has_password'], true);
      expect((credDoc['secret'] as Map<String, dynamic>)['password'],
          'super-secret-pw');
      expect((credDoc['secret'] as Map<String, dynamic>)['sudo_password'],
          'sudo-pw');

      expect(ServerConfigExporter.fileName(DateTime(2026, 12, 12, 22, 30, 5)),
          'homeport-servers-20261212-223005.json');
    });

    test('can export metadata without credential secrets', () async {
      final cred = await vault.createCredential(
        name: 'prod-ssh',
        authType: 'private_key',
        username: 'root',
        secret: const CredentialSecret(
            privateKey: '-----BEGIN KEY-----', passphrase: 'pp'),
      );
      final server = await vault.createServer(
          name: 'edge-01', host: '10.0.0.5', credentialId: cred.id);

      final result = await ServerConfigExporter.build(
        servers: [server.toServerItem()],
        vault: vault,
        exportedBy: 'admin',
        includeCredentials: false,
      );
      final doc = jsonDecode(result.json) as Map<String, dynamic>;
      expect(doc['includes_credentials'], false);
      final credDoc =
          (doc['credentials'] as List).single as Map<String, dynamic>;
      expect(credDoc.containsKey('secret'), false);
      expect(credDoc['has_private_key'], true);
      expect(credDoc['has_passphrase'], true);
    });

    test('reports missing linked credentials', () async {
      final server = await vault.createServer(
          name: 'edge-01', host: '10.0.0.5', credentialId: 'missing-cred');

      final result = await ServerConfigExporter.build(
        servers: [server.toServerItem()],
        vault: vault,
        exportedBy: 'admin',
      );
      expect(result.missingCredentialIds, ['missing-cred']);
      expect(result.credentialCount, 0);
    });
  });
}
