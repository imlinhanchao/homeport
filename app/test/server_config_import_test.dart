import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:homeport_app/core/api/api_client.dart';
import 'package:homeport_app/core/export/server_config_export.dart';
import 'package:homeport_app/core/import/server_config_import.dart';
import 'package:homeport_app/core/ops/ops_gateway.dart';
import 'package:homeport_app/core/ssh/direct_metrics_collector.dart';
import 'package:homeport_app/core/ssh/direct_sftp_service.dart';
import 'package:homeport_app/core/ssh/direct_ssh_pool.dart';
import 'package:homeport_app/core/storage/local_vault_store.dart';

OpsGateway _localOps(LocalVaultStore vault) {
  final pool = DirectSshPool(vault);
  return OpsGateway(
    getApi: () => ApiClient(baseUrl: 'http://127.0.0.1:1'),
    isRemotePreferred: () => false,
    vault: vault,
    sshPool: pool,
    metricsCollector: DirectMetricsCollector(pool: pool, vault: vault),
    sftpService: DirectSftpService(pool),
    onStateReload: () async {},
    onServerUnreachable: () {},
  );
}

Future<LocalVaultStore> _newVault(Directory dir, String name) async {
  final vault = LocalVaultStore(fileOverride: File('${dir.path}/$name.json'));
  await vault.load();
  return vault;
}

void main() {
  late Directory tmpDir;
  late LocalVaultStore source;
  late LocalVaultStore target;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('homeport_import_test_');
    source = await _newVault(tmpDir, 'source');
    target = await _newVault(tmpDir, 'target');
  });

  tearDown(() async {
    await tmpDir.delete(recursive: true);
  });

  Future<String> buildExport({
    bool includeCredentials = true,
  }) async {
    final group = await source.createGroup(name: '生产环境');
    final cred = await source.createCredential(
      name: 'prod-ssh',
      authType: 'password',
      username: 'ops',
      secret: const CredentialSecret(
        password: 'super-secret-pw',
        sudoPassword: 'sudo-pw',
      ),
    );
    final server = await source.createServer(
      name: 'edge-01',
      groupId: group.id,
      host: '10.0.0.5',
      port: 22,
      credentialId: cred.id,
      tags: const ['prod', 'edge'],
      notes: 'primary node',
    );
    await source.createServerCommand(
      serverId: server.id,
      name: '查看磁盘',
      content: 'df -h',
      description: '空间排查',
    );
    await source.createServerCommand(
      serverId: server.id,
      name: '重启 Nginx',
      content: 'systemctl restart nginx',
      useSudo: true,
    );
    final result = await ServerConfigExporter.build(
      servers: [server.toServerItem()],
      vault: source,
      exportedBy: 'admin',
      includeCredentials: includeCredentials,
    );
    return result.json;
  }

  test('round-trips servers, groups, credentials and commands', () async {
    final document = ServerImportDocument.parse(await buildExport());
    final ops = _localOps(target);

    final preview = ServerConfigImporter.preview(
      document: document,
      currentServers: const [],
      vault: target,
    );
    expect(preview.newServers, 1);
    expect(preview.newCredentials, 1);
    expect(preview.newGroups, 1);
    expect(preview.commandCount, 2);
    expect(preview.includesSecrets, true);

    final result = await ServerConfigImporter.execute(
      document: document,
      currentServers: const [],
      vault: target,
      ops: ops,
    );
    expect(result.errors, isEmpty);
    expect(result.importedServers, 1);
    expect(result.importedCredentials, 1);
    expect(result.importedGroups, 1);
    expect(result.importedCommands, 2);

    final servers = target.servers;
    expect(servers, hasLength(1));
    final server = servers.single;
    expect(server.name, 'edge-01');
    expect(server.host, '10.0.0.5');
    expect(server.tags, ['prod', 'edge']);
    expect(server.notes, 'primary node');
    expect(server.groupId, target.groups.single.id);
    expect(target.groups.single.name, '生产环境');

    final credential = target.getCredential(server.credentialId)!;
    expect(credential.name, 'prod-ssh');
    expect(
        target.decryptCredentialSecret(credential).password, 'super-secret-pw');
    expect(target.decryptCredentialSecret(credential).sudoPassword, 'sudo-pw');

    final commands = target.serverCommandsFor(server.id);
    expect(commands.map((c) => c['name']), ['查看磁盘', '重启 Nginx']);
    expect(commands.last['use_sudo'], true);

    // Re-importing the same file skips existing records and duplicate commands.
    final againPreview = ServerConfigImporter.preview(
      document: document,
      currentServers: target.servers.map((s) => s.toServerItem()).toList(),
      vault: target,
    );
    expect(againPreview.newServers, 0);
    expect(againPreview.skippedServers, 1);
    expect(againPreview.reusedCredentials, 0);

    final again = await ServerConfigImporter.execute(
      document: document,
      currentServers: target.servers.map((s) => s.toServerItem()).toList(),
      vault: target,
      ops: ops,
    );
    expect(again.importedServers, 0);
    expect(again.skippedServers, 1);
    expect(again.importedCommands, 0);
    expect(again.warnings.any((w) => w.contains('已存在')), true);
    expect(target.servers, hasLength(1));
    expect(target.serverCommandsFor(server.id), hasLength(2));
  });

  test('adds missing commands to an existing host and reuses its credential',
      () async {
    final document = ServerImportDocument.parse(await buildExport());
    final ops = _localOps(target);

    final existingGroup = await target.createGroup(name: '生产环境');
    final existingCred = await target.createCredential(
      name: 'prod-ssh',
      authType: 'password',
      username: 'ops',
      secret: const CredentialSecret(password: 'existing-pw'),
    );
    final existingServer = await target.createServer(
      name: 'edge-01-old',
      groupId: existingGroup.id,
      host: '10.0.0.5',
      port: 22,
      credentialId: existingCred.id,
    );
    await target.createServerCommand(
      serverId: existingServer.id,
      name: '查看磁盘',
      content: 'df -h',
    );

    final preview = ServerConfigImporter.preview(
      document: document,
      currentServers: target.servers.map((s) => s.toServerItem()).toList(),
      vault: target,
    );
    expect(preview.newServers, 0);
    expect(preview.skippedServers, 1);
    expect(preview.reusedCredentials, 0);
    expect(preview.reusedGroups, 0);

    final result = await ServerConfigImporter.execute(
      document: document,
      currentServers: target.servers.map((s) => s.toServerItem()).toList(),
      vault: target,
      ops: ops,
    );
    expect(result.importedServers, 0);
    expect(result.importedCommands, 1);
    expect(result.reusedCredentials, 0);
    expect(result.importedGroups, 0);

    expect(target.servers, hasLength(1));
    final server = target.servers.single;
    expect(server.name, 'edge-01-old');
    expect(server.credentialId, existingCred.id);
    // Existing credential secrets are never overwritten by merge import.
    expect(
      target
          .decryptCredentialSecret(target.getCredential(existingCred.id)!)
          .password,
      'existing-pw',
    );
    final commands = target.serverCommandsFor(server.id);
    expect(commands.map((c) => c['name']), containsAll(['查看磁盘', '重启 Nginx']));
    expect(commands, hasLength(2));
  });

  test('reuses a matching credential when creating a new host', () async {
    final document = ServerImportDocument.parse(await buildExport());
    final ops = _localOps(target);
    final existingCred = await target.createCredential(
      name: 'prod-ssh',
      authType: 'password',
      username: 'ops',
      secret: const CredentialSecret(password: 'existing-pw'),
    );

    final preview = ServerConfigImporter.preview(
      document: document,
      currentServers: const [],
      vault: target,
    );
    expect(preview.newServers, 1);
    expect(preview.newCredentials, 0);
    expect(preview.reusedCredentials, 1);

    final result = await ServerConfigImporter.execute(
      document: document,
      currentServers: const [],
      vault: target,
      ops: ops,
    );
    expect(result.importedServers, 1);
    expect(result.importedCredentials, 0);
    expect(result.reusedCredentials, 1);
    expect(target.servers.single.credentialId, existingCred.id);
    expect(
      target
          .decryptCredentialSecret(target.getCredential(existingCred.id)!)
          .password,
      'existing-pw',
    );
  });

  test('warns when the file has no credential secrets', () async {
    final document = ServerImportDocument.parse(
      await buildExport(includeCredentials: false),
    );
    final ops = _localOps(target);
    final preview = ServerConfigImporter.preview(
      document: document,
      currentServers: const [],
      vault: target,
    );
    expect(preview.includesSecrets, false);
    expect(preview.warnings.any((w) => w.contains('未包含密钥')), true);

    final result = await ServerConfigImporter.execute(
      document: document,
      currentServers: const [],
      vault: target,
      ops: ops,
    );
    expect(result.errors, isEmpty);
    expect(result.importedServers, 1);
    expect(result.importedCredentials, 1);
    expect(result.warnings.any((w) => w.contains('未包含密钥')), true);
    final credential = target.credentials.single;
    expect(credential.name, 'prod-ssh');
    expect(target.decryptCredentialSecret(credential).password, '');
  });

  test('skips local hosts when the app is in standalone mode', () async {
    final document = ServerImportDocument.parse(jsonEncode({
      'format': 'homeport.server-config',
      'version': 1,
      'includes_credentials': false,
      'servers': [
        {
          'id': 'local-1',
          'name': '本机',
          'is_local': true,
          'host': '127.0.0.1',
          'port': 0,
          'commands': const [],
        },
      ],
      'groups': const [],
      'credentials': const [],
    }));
    final preview = ServerConfigImporter.preview(
      document: document,
      currentServers: const [],
      vault: target,
      allowLocalHosts: false,
    );
    expect(preview.newServers, 0);
    expect(preview.skippedServers, 1);
    expect(preview.warnings.any((w) => w.contains('本机主机')), true);

    final result = await ServerConfigImporter.execute(
      document: document,
      currentServers: const [],
      vault: target,
      ops: _localOps(target),
      allowLocalHosts: false,
    );
    expect(result.importedServers, 0);
    expect(target.servers, isEmpty);
  });

  test('rejects documents that are not Homeport server configs', () {
    expect(() => ServerImportDocument.parse('not json'), throwsFormatException);
    expect(() => ServerImportDocument.parse('{}'), throwsFormatException);
    expect(
      () => ServerImportDocument.parse(
        jsonEncode({
          'format': 'homeport.server-config',
          'version': 9,
          'servers': const [],
        }),
      ),
      throwsFormatException,
    );
  });
}
