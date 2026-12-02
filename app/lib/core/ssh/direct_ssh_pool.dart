import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import '../storage/local_vault_store.dart';

class DirectSshPool {
  final LocalVaultStore vault;
  final Map<String, SSHClient> _clients = {};
  final Map<String, Future<SSHClient>> _dialing = {};

  DirectSshPool(this.vault);

  Future<SSHClient> getClient(String serverId) async {
    final existing = _clients[serverId];
    if (existing != null && !existing.isClosed) {
      return existing;
    }
    final inflight = _dialing[serverId];
    if (inflight != null) {
      return inflight;
    }
    final fut = _dialServerChain(serverId);
    _dialing[serverId] = fut;
    try {
      final client = await fut;
      _clients[serverId] = client;
      return client;
    } finally {
      _dialing.remove(serverId);
    }
  }

  void invalidate(String serverId) {
    final c = _clients.remove(serverId);
    if (c != null && !c.isClosed) {
      c.close();
    }
  }

  void closeAll() {
    for (final c in _clients.values) {
      if (!c.isClosed) {
        c.close();
      }
    }
    _clients.clear();
  }

  Future<SSHClient> _dialServerChain(String serverId) async {
    final chain = <VaultServer>[];
    final visited = <String>{};
    String? curId = serverId;
    while (curId != null && curId.isNotEmpty) {
      if (visited.contains(curId)) {
        throw StateError('检测到循环跳板机配置');
      }
      visited.add(curId);
      if (chain.length >= 5) {
        throw StateError('跳板机层级超过最大限制 (5)');
      }
      final srv = vault.getServer(curId);
      if (srv == null) {
        throw StateError('未找到主机配置: $curId');
      }
      if (srv.isLocal) {
        throw StateError('单机模式不支持无 SSH 的宿主机直管节点');
      }
      chain.add(srv);
      curId = srv.jumpServerId;
    }

    final hops = chain.reversed.toList();
    SSHClient? prevClient;
    final intermediateClients = <SSHClient>[];
    try {
      for (var i = 0; i < hops.length; i++) {
        final hop = hops[i];
        final cred = vault.getCredential(hop.credentialId);
        if (cred == null) {
          throw StateError('主机「${hop.name}」未绑定有效的 SSH 凭证');
        }
        final secret = vault.decryptCredentialSecret(cred);
        final client = await _dialSingle(
          host: hop.host,
          port: hop.port > 0 ? hop.port : 22,
          cred: cred,
          secret: secret,
          viaClient: prevClient,
        );
        if (i < hops.length - 1) {
          intermediateClients.add(client);
        }
        prevClient = client;
      }
      return prevClient!;
    } catch (e) {
      for (final c in intermediateClients) {
        if (!c.isClosed) c.close();
      }
      rethrow;
    }
  }

  Future<SSHClient> _dialSingle({
    required String host,
    required int port,
    required VaultCredential cred,
    required CredentialSecret secret,
    SSHClient? viaClient,
  }) async {
    final SSHSocket socket;
    if (viaClient != null) {
      socket = await viaClient
          .forwardLocal(host, port)
          .timeout(const Duration(seconds: 12));
    } else {
      socket = await SSHSocket.connect(
        host,
        port,
        timeout: const Duration(seconds: 10),
      );
    }

    List<SSHKeyPair>? identities;
    if (cred.authType == 'private_key' && secret.privateKey.trim().isNotEmpty) {
      final pass = secret.passphrase.isEmpty ? null : secret.passphrase;
      identities = SSHKeyPair.fromPem(secret.privateKey.trim(), pass);
    }

    final client = SSHClient(
      socket,
      username: cred.username,
      identities: identities,
      onVerifyHostKey: (_, __) => true,
      onPasswordRequest: secret.password.isEmpty ? null : () => secret.password,
      onUserInfoRequest: secret.password.isEmpty
          ? null
          : (req) => List.filled(req.prompts.length, secret.password),
      keepAliveInterval: const Duration(seconds: 15),
    );

    try {
      await client.authenticated.timeout(const Duration(seconds: 12));
    } catch (e) {
      client.close();
      rethrow;
    }
    return client;
  }

  Future<Map<String, dynamic>> testConnection({
    required String host,
    required int port,
    required String credentialId,
    String jumpServerId = '',
  }) async {
    final cred = vault.getCredential(credentialId);
    if (cred == null) {
      return {'ok': false, 'error': '未找到指定的 SSH 凭证'};
    }
    final secret = vault.decryptCredentialSecret(cred);
    final sw = Stopwatch()..start();
    SSHClient? jumpClient;
    SSHClient? targetClient;
    try {
      if (jumpServerId.isNotEmpty) {
        jumpClient = await _dialServerChain(jumpServerId);
      }
      targetClient = await _dialSingle(
        host: host.trim(),
        port: port > 0 ? port : 22,
        cred: cred,
        secret: secret,
        viaClient: jumpClient,
      );
      final outBytes = await targetClient
          .run('uname -srm 2>/dev/null || ver')
          .timeout(const Duration(seconds: 8));
      sw.stop();
      final uname = utf8.decode(outBytes, allowMalformed: true).trim();
      return {
        'ok': true,
        'latency_ms': sw.elapsedMilliseconds,
        'uname': uname.isEmpty ? 'SSH Connected' : uname,
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    } finally {
      targetClient?.close();
    }
  }

  Future<({int exitCode, String output})> runCommand(
    String serverId,
    String command, {
    Duration timeout = const Duration(seconds: 15),
    bool useSudo = false,
  }) async {
    final srv = vault.getServer(serverId);
    final cred = srv != null ? vault.getCredential(srv.credentialId) : null;
    final secret = cred != null ? vault.decryptCredentialSecret(cred) : const CredentialSecret();

    final isWindows = (srv?.osType == 'windows') ||
        (srv?.osInfo.toLowerCase().contains('windows') ?? false);
    final shouldSudo =
        useSudo && !isWindows && (cred?.username ?? '') != 'root';

    var finalCmd = command;
    if (shouldSudo) {
      final escaped = command.replaceAll("'", "'\"'\"'");
      finalCmd = "sudo -S -p '' sh -c '$escaped'";
    }

    SSHClient client = await getClient(serverId);
    SSHSession session;
    try {
      session = await client.execute(finalCmd);
    } catch (_) {
      invalidate(serverId);
      client = await getClient(serverId);
      session = await client.execute(finalCmd);
    }

    if (shouldSudo && secret.sudoPassword.isNotEmpty) {
      session.stdin.add(Uint8List.fromList(utf8.encode('${secret.sudoPassword}\n')));
    }

    final outBuilder = BytesBuilder(copy: false);
    final errBuilder = BytesBuilder(copy: false);
    final outSub = session.stdout.listen(outBuilder.add);
    final errSub = session.stderr.listen(errBuilder.add);

    try {
      await session.done.timeout(timeout);
    } on TimeoutException {
      session.close();
      await outSub.cancel();
      await errSub.cancel();
      return (exitCode: -1, output: 'Command timed out after ${timeout.inSeconds}s');
    }

    await outSub.cancel();
    await errSub.cancel();

    final stdoutStr = utf8.decode(outBuilder.takeBytes(), allowMalformed: true);
    final stderrStr = utf8.decode(errBuilder.takeBytes(), allowMalformed: true);
    final combined = stderrStr.trim().isEmpty
        ? stdoutStr
        : (stdoutStr.trim().isEmpty ? stderrStr : '$stdoutStr\n$stderrStr');
    return (exitCode: session.exitCode ?? 0, output: combined);
  }

  Future<SSHSession> openShell(
    String serverId, {
    required int cols,
    required int rows,
  }) async {
    SSHClient client = await getClient(serverId);
    try {
      return await client.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: cols > 0 ? cols : 80,
          height: rows > 0 ? rows : 24,
        ),
      );
    } catch (_) {
      invalidate(serverId);
      client = await getClient(serverId);
      return await client.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: cols > 0 ? cols : 80,
          height: rows > 0 ? rows : 24,
        ),
      );
    }
  }
}
