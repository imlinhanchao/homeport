import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';

class ServersScreen extends ConsumerStatefulWidget {
  final void Function(String serverId) onOpenTerminal;
  const ServersScreen({super.key, required this.onOpenTerminal});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends ConsumerState<ServersScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl = TabController(length: 2, vsync: this);
  List<Map<String, dynamic>> _credentials = [];

  @override
  void initState() {
    super.initState();
    _loadCreds();
  }

  Future<void> _loadCreds() async {
    final app = ref.read(appProvider);
    if (!app.canOperate) return;
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/credentials') as List;
      if (mounted) setState(() => _credentials = list.cast<Map<String, dynamic>>());
    } catch (_) {}
  }

  Future<void> _testServer(String id) async {
    try {
      final res = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/$id/test') as Map<String, dynamic>;
      if (!mounted) return;
      final ok = res['ok'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'SSH 连通成功 (${res['latency_ms']}ms): ${res['uname']}' : '连接失败: ${res['error']}'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _showAddServerDialog() {
    if (_credentials.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先在「凭证库」选项卡创建一个 SSH 凭证')));
      return;
    }
    final nameCtrl = TextEditingController();
    final hostCtrl = TextEditingController();
    final portCtrl = TextEditingController(text: '22');
    var credId = _credentials.first['id'] as String;
    var jumpId = '';
    var testingDraft = false;
    var testOk = false;
    var testMsg = '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('添加服务器'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '显示名称')),
                const SizedBox(height: 8),
                TextField(controller: hostCtrl, decoration: const InputDecoration(labelText: '主机 IP / 域名')),
                const SizedBox(height: 8),
                TextField(controller: portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'SSH 端口')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: credId,
                  decoration: const InputDecoration(labelText: '绑定 SSH 凭证'),
                  items: _credentials
                      .map((c) => DropdownMenuItem(value: c['id'] as String, child: Text('${c['name']} (${c['username']})')))
                      .toList(),
                  onChanged: (v) => setS(() => credId = v ?? credId),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: jumpId,
                  decoration: const InputDecoration(labelText: 'SSH 跳板机 (可选)'),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('直连 (无跳板机)')),
                    ...ref.read(appProvider).servers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))),
                  ],
                  onChanged: (v) => setS(() => jumpId = v ?? ''),
                ),
                if (testMsg.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    testMsg,
                    style: TextStyle(fontSize: 12, color: testOk ? Colors.greenAccent : Colors.redAccent),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: testingDraft
                  ? null
                  : () async {
                      if (hostCtrl.text.trim().isEmpty) {
                        setS(() {
                          testOk = false;
                          testMsg = '请先填写主机地址';
                        });
                        return;
                      }
                      setS(() {
                        testingDraft = true;
                        testMsg = '正在测试 SSH 连接...';
                      });
                      try {
                        final res = await ref.read(appProvider.notifier).api.request(
                          'POST',
                          '/api/v1/servers/test-connection',
                          body: {
                            'host': hostCtrl.text.trim(),
                            'port': int.tryParse(portCtrl.text) ?? 22,
                            'credential_id': credId,
                            'jump_server_id': jumpId,
                          },
                        ) as Map<String, dynamic>;
                        setS(() {
                          testingDraft = false;
                          testOk = res['ok'] == true;
                          testMsg = testOk ? '✓ 连接成功 (${res['latency_ms']}ms): ${res['uname']}' : '✗ 连接失败: ${res['error']}';
                        });
                      } catch (e) {
                        setS(() {
                          testingDraft = false;
                          testOk = false;
                          testMsg = '✗ 请求失败: $e';
                        });
                      }
                    },
              child: Text(testingDraft ? '测试中...' : '测试连接'),
            ),
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers', body: {
                  'name': nameCtrl.text.trim(),
                  'host': hostCtrl.text.trim(),
                  'port': int.tryParse(portCtrl.text) ?? 22,
                  'credential_id': credId,
                  'jump_server_id': jumpId,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(appProvider.notifier).refreshAll();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddCredDialog() {
    final nameCtrl = TextEditingController();
    final userCtrl = TextEditingController(text: 'root');
    final passCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    final sudoCtrl = TextEditingController();
    var authType = 'private_key';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('新建 SSH 凭证'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '凭证名称')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: authType,
                  decoration: const InputDecoration(labelText: '认证方式'),
                  items: const [
                    DropdownMenuItem(value: 'private_key', child: Text('SSH 私钥')),
                    DropdownMenuItem(value: 'password', child: Text('SSH 密码')),
                  ],
                  onChanged: (v) => setS(() => authType = v ?? 'private_key'),
                ),
                const SizedBox(height: 8),
                TextField(controller: userCtrl, decoration: const InputDecoration(labelText: '用户名')),
                const SizedBox(height: 8),
                if (authType == 'password')
                  TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'SSH 密码'))
                else
                  TextField(controller: keyCtrl, maxLines: 4, decoration: const InputDecoration(labelText: 'SSH 私钥 (PEM)')),
                const SizedBox(height: 8),
                TextField(controller: sudoCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Sudo 提权密码 (可选)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await ref.read(appProvider.notifier).api.request('POST', '/api/v1/credentials', body: {
                  'name': nameCtrl.text.trim(),
                  'auth_type': authType,
                  'username': userCtrl.text.trim(),
                  'password': passCtrl.text,
                  'private_key': keyCtrl.text,
                  'sudo_password': sudoCtrl.text,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadCreds();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    return Column(
      children: [
        TabBar(
          controller: _tabCtrl,
          tabs: const [Tab(text: '服务器列表'), Tab(text: 'SSH 凭证库')],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              Scaffold(
                floatingActionButton: app.isAdmin
                    ? FloatingActionButton(onPressed: _showAddServerDialog, child: const Icon(Icons.add))
                    : null,
                body: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: app.servers.length,
                  itemBuilder: (_, i) {
                    final s = app.servers[i];
                    return Card(
                      child: ListTile(
                        leading: Icon(Icons.dns, color: s.status == 'online' ? Colors.greenAccent : Colors.grey),
                        title: Text(s.name),
                        subtitle: Text('${s.host}:${s.port} · ${s.status}'),
                        trailing: Wrap(
                          spacing: 4,
                          children: [
                            if (app.canOperate)
                              IconButton(icon: const Icon(Icons.network_check), tooltip: '测试连接', onPressed: () => _testServer(s.id)),
                            if (app.canOperate)
                              IconButton(icon: const Icon(Icons.terminal), tooltip: '打开终端', onPressed: () => widget.onOpenTerminal(s.id)),
                            if (app.isAdmin)
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                onPressed: () async {
                                  await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/servers/${s.id}');
                                  await ref.read(appProvider.notifier).refreshAll();
                                },
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              Scaffold(
                floatingActionButton: app.isAdmin
                    ? FloatingActionButton(onPressed: _showAddCredDialog, child: const Icon(Icons.vpn_key))
                    : null,
                body: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _credentials.length,
                  itemBuilder: (_, i) {
                    final c = _credentials[i];
                    return Card(
                      child: ListTile(
                        leading: const Icon(Icons.key),
                        title: Text(c['name'] as String? ?? ''),
                        subtitle: Text('${c['username']} · ${c['auth_type']}'),
                        trailing: app.isAdmin
                            ? IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                onPressed: () async {
                                  await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/credentials/${c['id']}');
                                  await _loadCreds();
                                },
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
