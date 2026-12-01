import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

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

  void _showAddGroupDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加服务器分组'),
        content: TextField(controller: ctrl, decoration: const InputDecoration(labelText: '分组名称')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              await ref.read(appProvider.notifier).api.request('POST', '/api/v1/server-groups', body: {'name': name});
              if (ctx.mounted) Navigator.pop(ctx);
              await ref.read(appProvider.notifier).refreshAll();
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  void _showServerDialog({ServerItem? existing}) {
    var isLocal = existing?.isLocal ?? _credentials.isEmpty;
    final nameCtrl = TextEditingController(text: existing?.name ?? (isLocal ? '本机服务器' : ''));
    final hostCtrl = TextEditingController(text: existing?.host ?? '');
    final portCtrl = TextEditingController(text: '${existing?.port ?? 22}');
    final intervalCtrl = TextEditingController(text: '${existing?.pollIntervalSec ?? 15}');
    var groupId = existing?.groupId ?? '';
    var osType = (existing?.osType.isNotEmpty ?? false) ? existing!.osType : 'auto';
    var credId = (existing != null && _credentials.any((c) => c['id'] == existing.credentialId))
        ? existing.credentialId
        : (_credentials.isNotEmpty ? _credentials.first['id'] as String : '');
    var jumpId = existing?.jumpServerId ?? '';
    var testingDraft = false;
    var testOk = false;
    var testMsg = '';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = OpsColors.of(ctx);
          final groups = ref.read(appProvider).groups;
          final servers = ref.read(appProvider).servers.where((s) => s.id != existing?.id && !s.isLocal).toList();
          return AlertDialog(
            title: Text(existing == null ? '添加服务器' : '编辑服务器'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<bool>(
                    initialValue: isLocal,
                    decoration: const InputDecoration(labelText: '连接模式'),
                    items: const [
                      DropdownMenuItem(value: false, child: Text('远程 SSH 主机')),
                      DropdownMenuItem(value: true, child: Text('本机直管 (后端所在宿主机，免凭证)')),
                    ],
                    onChanged: (v) {
                      final next = v ?? false;
                      if (!next && _credentials.isEmpty) {
                        ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('请先在「SSH 凭证库」选项卡创建一个 SSH 凭证')));
                        return;
                      }
                      setS(() {
                        isLocal = next;
                        if (isLocal && nameCtrl.text.trim().isEmpty) {
                          nameCtrl.text = '本机服务器';
                        }
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '显示名称')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: groups.any((g) => g['id'] == groupId) ? groupId : '',
                    decoration: const InputDecoration(labelText: '所属分组'),
                    items: [
                      const DropdownMenuItem(value: '', child: Text('无分组')),
                      ...groups.map((g) => DropdownMenuItem(value: g['id'] as String, child: Text(g['name'] as String? ?? ''))),
                    ],
                    onChanged: (v) => setS(() => groupId = v ?? ''),
                  ),
                  const SizedBox(height: 10),
                  if (!isLocal) ...[
                    TextField(controller: hostCtrl, decoration: const InputDecoration(labelText: '主机 IP / 域名')),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(controller: portCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'SSH 端口')),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(controller: intervalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '采样间隔(秒)')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: credId.isNotEmpty ? credId : null,
                      decoration: const InputDecoration(labelText: '绑定 SSH 凭证'),
                      items: _credentials
                          .map((cr) => DropdownMenuItem(value: cr['id'] as String, child: Text('${cr['name']} (${cr['username']})')))
                          .toList(),
                      onChanged: (v) => setS(() => credId = v ?? credId),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: osType,
                      decoration: const InputDecoration(labelText: '系统类型 (SSH 目标平台)'),
                      items: const [
                        DropdownMenuItem(value: 'auto', child: Text('自动识别 (Linux / macOS / Windows)')),
                        DropdownMenuItem(value: 'linux', child: Text('Linux')),
                        DropdownMenuItem(value: 'darwin', child: Text('macOS (远程登录 SSH)')),
                        DropdownMenuItem(value: 'windows', child: Text('Windows (OpenSSH Server)')),
                      ],
                      onChanged: (v) => setS(() => osType = v ?? 'auto'),
                    ),
                    if (osType == 'darwin') ...[
                      const SizedBox(height: 6),
                      Text('macOS 需在系统设置 → 共享中开启「远程登录 (SSH)」。', style: TextStyle(fontSize: 12, color: c.textSecondary)),
                    ] else if (osType == 'windows') ...[
                      const SizedBox(height: 6),
                      Text('Windows 需启用 OpenSSH Server（端口 22）及 PowerShell。', style: TextStyle(fontSize: 12, color: c.textSecondary)),
                    ],
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: servers.any((s) => s.id == jumpId) ? jumpId : '',
                      decoration: const InputDecoration(labelText: 'SSH 跳板机 (可选)'),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('直连 (无跳板机)')),
                        ...servers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))),
                      ],
                      onChanged: (v) => setS(() => jumpId = v ?? ''),
                    ),
                  ] else ...[
                    TextField(controller: intervalCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '监控采样间隔(秒)')),
                    const SizedBox(height: 8),
                    Text('将直接管理 Server Master 后端所在宿主机，免 SSH 凭证。', style: TextStyle(fontSize: 12, color: c.textSecondary)),
                  ],
                  if (testMsg.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: testOk ? c.okSoft : c.critSoft,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: (testOk ? c.ok : c.crit).withValues(alpha: 0.4)),
                      ),
                      child: Text(testMsg, style: TextStyle(fontSize: 12, color: testOk ? c.ok : c.crit)),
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
                        if (!isLocal && (hostCtrl.text.trim().isEmpty || credId.isEmpty)) {
                          setS(() {
                            testOk = false;
                            testMsg = '请先填写主机地址并选择 SSH 凭证';
                          });
                          return;
                        }
                        setS(() {
                          testingDraft = true;
                          testMsg = isLocal ? '正在检测本机通道...' : '正在测试 SSH 连接...';
                        });
                        try {
                          final res = await ref.read(appProvider.notifier).api.request(
                            'POST',
                            '/api/v1/servers/test-connection',
                            body: {
                              'is_local': isLocal,
                              'host': hostCtrl.text.trim(),
                              'port': int.tryParse(portCtrl.text) ?? 22,
                              'credential_id': credId,
                              'jump_server_id': jumpId,
                            },
                          ) as Map<String, dynamic>;
                          setS(() {
                            testingDraft = false;
                            testOk = res['ok'] == true;
                            testMsg = testOk ? '连接成功 (${res['latency_ms']}ms): ${res['uname']}' : '连接失败: ${res['error']}';
                          });
                        } catch (e) {
                          setS(() {
                            testingDraft = false;
                            testOk = false;
                            testMsg = '请求失败: $e';
                          });
                        }
                      },
                child: Text(testingDraft ? '测试中...' : (isLocal ? '自检' : '测试连接')),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () async {
                  if (!isLocal && credId.isEmpty) {
                    ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('请选择 SSH 凭证')));
                    return;
                  }
                  final body = {
                    'name': nameCtrl.text.trim(),
                    'group_id': groupId,
                    'is_local': isLocal,
                    'host': isLocal ? '127.0.0.1' : hostCtrl.text.trim(),
                    'port': isLocal ? 0 : (int.tryParse(portCtrl.text) ?? 22),
                    'credential_id': isLocal ? '' : credId,
                    'jump_server_id': isLocal ? '' : jumpId,
                    'os_type': osType,
                    'poll_interval_sec': int.tryParse(intervalCtrl.text) ?? 15,
                  };
                  if (existing == null) {
                    await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers', body: body);
                  } else {
                    await ref.read(appProvider.notifier).api.request('PUT', '/api/v1/servers/${existing.id}', body: body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  await ref.read(appProvider.notifier).refreshAll();
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showCredDialog({Map<String, dynamic>? existing}) {
    final nameCtrl = TextEditingController(text: existing?['name'] as String? ?? '');
    final userCtrl = TextEditingController(text: existing?['username'] as String? ?? 'root');
    final passCtrl = TextEditingController();
    final keyCtrl = TextEditingController();
    final sudoCtrl = TextEditingController();
    var authType = existing?['auth_type'] as String? ?? 'private_key';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? '新建 SSH 凭证' : '编辑 SSH 凭证'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '凭证名称')),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: authType,
                  decoration: const InputDecoration(labelText: '认证方式'),
                  items: const [
                    DropdownMenuItem(value: 'private_key', child: Text('SSH 私钥')),
                    DropdownMenuItem(value: 'password', child: Text('SSH 密码')),
                  ],
                  onChanged: (v) => setS(() => authType = v ?? 'private_key'),
                ),
                const SizedBox(height: 10),
                TextField(controller: userCtrl, decoration: const InputDecoration(labelText: '用户名')),
                const SizedBox(height: 10),
                if (authType == 'password')
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: existing == null ? 'SSH 密码' : 'SSH 密码 (留空不修改)'),
                  )
                else
                  TextField(
                    controller: keyCtrl,
                    maxLines: 4,
                    decoration: InputDecoration(labelText: existing == null ? 'SSH 私钥 (PEM)' : 'SSH 私钥 PEM (留空不修改)'),
                  ),
                const SizedBox(height: 10),
                TextField(controller: sudoCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Sudo 提权密码 (可选)')),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final payload = <String, dynamic>{
                  'name': nameCtrl.text.trim(),
                  'auth_type': authType,
                  'username': userCtrl.text.trim(),
                };
                if (existing == null || passCtrl.text.isNotEmpty) payload['password'] = passCtrl.text;
                if (existing == null || keyCtrl.text.isNotEmpty) payload['private_key'] = keyCtrl.text;
                if (existing == null || sudoCtrl.text.isNotEmpty) payload['sudo_password'] = sudoCtrl.text;

                if (existing == null) {
                  await ref.read(appProvider.notifier).api.request('POST', '/api/v1/credentials', body: payload);
                } else {
                  await ref.read(appProvider.notifier).api.request('PUT', '/api/v1/credentials/${existing['id']}', body: payload);
                }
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
    final c = OpsColors.of(context);

    return Column(
      children: [
        TabBar(
          controller: _tabCtrl,
          tabs: const [Tab(text: '服务器列表与分组'), Tab(text: 'SSH 凭证库')],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              Scaffold(
                floatingActionButton: app.isAdmin
                    ? FloatingActionButton(onPressed: () => _showServerDialog(), child: const Icon(Icons.add))
                    : null,
                body: ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text('分组:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textSecondary)),
                            for (final g in app.groups)
                              InputChip(
                                label: Text(g['name'] as String? ?? ''),
                                onDeleted: app.isAdmin
                                    ? () async {
                                        await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/server-groups/${g['id']}');
                                        await ref.read(appProvider.notifier).refreshAll();
                                      }
                                    : null,
                              ),
                            if (app.isAdmin)
                              ActionChip(
                                avatar: Icon(Icons.add, size: 16, color: c.accent),
                                label: const Text('添加分组'),
                                onPressed: _showAddGroupDialog,
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (app.servers.isEmpty)
                      const OpsEmptyState(
                        icon: Icons.dns_outlined,
                        title: '尚未添加服务器',
                        subtitle: '请先在「SSH 凭证库」创建认证凭证，再点击右下角 + 添加主机。',
                      )
                    else
                      for (final s in app.servers) ...[
                        Card(
                          child: ListTile(
                            leading: Icon(Icons.dns_rounded, color: s.status == 'online' ? c.ok : c.textMuted),
                            title: Row(
                              children: [
                                Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis)),
                                const SizedBox(width: 8),
                                OpsStatusBadge.serverStatus(context, s.status),
                                const SizedBox(width: 6),
                                OpsStatusBadge(label: serverOSLabel(s), color: c.accent, backgroundColor: c.accentSoft),
                              ],
                            ),
                            subtitle: Text('${serverEndpointLabel(s)}${s.osInfo.isNotEmpty ? ' · ${s.osInfo}' : ''}',
                                style: TextStyle(color: c.textSecondary)),
                            trailing: Wrap(
                              spacing: 2,
                              children: [
                                if (app.canOperate)
                                  IconButton(icon: const Icon(Icons.network_check_rounded), tooltip: '测试连接', onPressed: () => _testServer(s.id)),
                                if (app.canOperate)
                                  IconButton(icon: Icon(Icons.terminal_rounded, color: c.accent), tooltip: '打开终端', onPressed: () => widget.onOpenTerminal(s.id)),
                                if (app.isAdmin)
                                  IconButton(icon: const Icon(Icons.edit_outlined), tooltip: '编辑', onPressed: () => _showServerDialog(existing: s)),
                                if (app.isAdmin)
                                  IconButton(
                                    icon: Icon(Icons.delete_outline, color: c.crit),
                                    tooltip: '删除',
                                    onPressed: () async {
                                      await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/servers/${s.id}');
                                      await ref.read(appProvider.notifier).refreshAll();
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                  ],
                ),
              ),
              Scaffold(
                floatingActionButton: app.isAdmin
                    ? FloatingActionButton(onPressed: () => _showCredDialog(), child: const Icon(Icons.vpn_key_rounded))
                    : null,
                body: _credentials.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: OpsEmptyState(
                          icon: Icons.vpn_key_outlined,
                          title: '暂无 SSH 凭证',
                          subtitle: '私钥与密码采用 AES-256-GCM 加密存储，点击右下角图标创建第一条凭证。',
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _credentials.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final cr = _credentials[i];
                          return Card(
                            child: ListTile(
                              leading: Icon(Icons.key_rounded, color: c.accent),
                              title: Text(cr['name'] as String? ?? ''),
                              subtitle: Text('${cr['username']} · ${cr['auth_type']}', style: TextStyle(color: c.textSecondary)),
                              trailing: app.isAdmin
                                  ? Wrap(
                                      spacing: 2,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.edit_outlined),
                                          tooltip: '编辑',
                                          onPressed: () => _showCredDialog(existing: cr),
                                        ),
                                        IconButton(
                                          icon: Icon(Icons.delete_outline, color: c.crit),
                                          tooltip: '删除',
                                          onPressed: () async {
                                            await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/credentials/${cr['id']}');
                                            await _loadCreds();
                                          },
                                        ),
                                      ],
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
