import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';
import 'credentials_screen.dart';

class ServerFormScreen extends ConsumerStatefulWidget {
  final ServerItem? existing;

  const ServerFormScreen({super.key, this.existing});

  @override
  ConsumerState<ServerFormScreen> createState() => _ServerFormScreenState();
}

class _ServerFormScreenState extends ConsumerState<ServerFormScreen> {
  List<Map<String, dynamic>> _credentials = [];
  bool _loadingCreds = true;

  late bool _isLocal;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _hostCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _intervalCtrl;
  late String _groupId;
  late String _osType;
  String _credId = '';
  late String _jumpId;

  bool _testing = false;
  bool _testOk = false;
  String _testMsg = '';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _isLocal = e?.isLocal ?? false;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _hostCtrl = TextEditingController(text: e?.host ?? '');
    _portCtrl = TextEditingController(text: '${e?.port ?? 22}');
    _intervalCtrl = TextEditingController(text: '${e?.pollIntervalSec ?? 15}');
    _groupId = e?.groupId ?? '';
    _osType = (e?.osType.isNotEmpty ?? false) ? e!.osType : 'auto';
    _credId = e?.credentialId ?? '';
    _jumpId = e?.jumpServerId ?? '';
    _loadCreds();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _intervalCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadCreds() async {
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/credentials') as List;
      final cast = list.cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _credentials = cast;
        _loadingCreds = false;
        if (widget.existing == null && _credentials.isEmpty) {
          _isLocal = true;
          if (_nameCtrl.text.trim().isEmpty) {
            _nameCtrl.text = '本机服务器';
          }
        }
        if (!_credentials.any((c) => c['id'] == _credId)) {
          _credId = _credentials.isNotEmpty ? _credentials.first['id'] as String : '';
        }
      });
    } catch (_) {
      if (mounted) setState(() => _loadingCreds = false);
    }
  }

  Future<void> _testConnection() async {
    if (!_isLocal && (_hostCtrl.text.trim().isEmpty || _credId.isEmpty)) {
      setState(() {
        _testOk = false;
        _testMsg = '请先填写主机地址并选择 SSH 凭证';
      });
      return;
    }
    setState(() {
      _testing = true;
      _testMsg = _isLocal ? '正在检测本机通道...' : '正在测试 SSH 连接...';
    });
    try {
      final res = await ref.read(appProvider.notifier).api.request(
        'POST',
        '/api/v1/servers/test-connection',
        body: {
          'is_local': _isLocal,
          'host': _hostCtrl.text.trim(),
          'port': int.tryParse(_portCtrl.text) ?? 22,
          'credential_id': _credId,
          'jump_server_id': _jumpId,
        },
      ) as Map<String, dynamic>;
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = res['ok'] == true;
        _testMsg = _testOk ? '连接成功 (${res['latency_ms']}ms): ${res['uname']}' : '连接失败: ${res['error']}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _testing = false;
        _testOk = false;
        _testMsg = '请求失败: $e';
      });
    }
  }

  Future<void> _save() async {
    if (!_isLocal && _credId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先选择或创建 SSH 凭证')));
      return;
    }
    setState(() => _saving = true);
    try {
      final body = {
        'name': _nameCtrl.text.trim(),
        'group_id': _groupId,
        'is_local': _isLocal,
        'host': _isLocal ? '127.0.0.1' : _hostCtrl.text.trim(),
        'port': _isLocal ? 0 : (int.tryParse(_portCtrl.text) ?? 22),
        'credential_id': _isLocal ? '' : _credId,
        'jump_server_id': _isLocal ? '' : _jumpId,
        'os_type': _osType,
        'poll_interval_sec': int.tryParse(_intervalCtrl.text) ?? 15,
      };
      final api = ref.read(appProvider.notifier).api;
      if (widget.existing == null) {
        await api.request('POST', '/api/v1/servers', body: body);
      } else {
        await api.request('PUT', '/api/v1/servers/${widget.existing!.id}', body: body);
      }
      await ref.read(appProvider.notifier).refreshAll();
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final app = ref.watch(appProvider);
    final groups = app.groups;
    final jumpCandidates = app.servers.where((s) => s.id != widget.existing?.id && !s.isLocal).toList();

    final groupLabel = groups.where((g) => g['id'] == _groupId).firstOrNull?['name'] as String? ?? '无分组';
    final selectedCred = _credentials.where((cr) => cr['id'] == _credId).firstOrNull;
    final credLabel = selectedCred != null ? '${selectedCred['name']} (${selectedCred['username']})' : '';
    final jumpLabel = jumpCandidates.where((s) => s.id == _jumpId).firstOrNull?.name ?? '直连 (无跳板机)';
    final osLabel = switch (_osType) {
      'linux' => 'Linux',
      'darwin' => 'macOS (远程登录 SSH)',
      'windows' => 'Windows (OpenSSH Server)',
      _ => '自动识别 (Linux / macOS / Windows)',
    };

    return MobileFormScaffold(
      title: widget.existing == null ? '添加服务器' : '编辑服务器',
      saving: _saving,
      onSave: _save,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          MobileSegmentBar<bool>(
            items: const [
              (value: false, label: '远程 SSH 主机'),
              (value: true, label: '本机直管 (宿主机)'),
            ],
            selected: _isLocal,
            onChanged: (next) {
              if (!next && _credentials.isEmpty && !_loadingCreds) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('暂无 SSH 凭证，请先在下方创建凭证')),
                );
              }
              setState(() {
                _isLocal = next;
                if (_isLocal && _nameCtrl.text.trim().isEmpty) {
                  _nameCtrl.text = '本机服务器';
                }
              });
            },
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: '显示名称', hintText: '例如：东京生产 Node-01'),
          ),
          const SizedBox(height: 12),
          MobilePickerField(
            label: '所属分组',
            valueText: groupLabel,
            icon: Icons.folder_outlined,
            onTap: () async {
              final picked = await showMobilePickerSheet<String>(
                context: context,
                title: '选择所属分组',
                currentValue: _groupId,
                options: [
                  const MobilePickerOption(value: '', label: '无分组'),
                  for (final g in groups)
                    MobilePickerOption(
                      value: g['id'] as String,
                      label: g['name'] as String? ?? '',
                      icon: Icons.folder_outlined,
                    ),
                ],
              );
              if (picked != null) setState(() => _groupId = picked);
            },
          ),
          const SizedBox(height: 12),
          if (!_isLocal) ...[
            TextField(
              controller: _hostCtrl,
              decoration: const InputDecoration(labelText: '主机 IP / 域名', hintText: '192.168.1.100'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _portCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'SSH 端口'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _intervalCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '采样间隔 (秒)'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_credentials.isEmpty && !_loadingCreds)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(14)),
                child: Row(
                  children: [
                    Icon(Icons.vpn_key_outlined, color: c.warn, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text('尚未创建 SSH 凭证，请先添加凭证再绑定远程主机', style: TextStyle(fontSize: 13, color: c.warn)),
                    ),
                    TextButton(
                      onPressed: () async {
                        final ok = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(fullscreenDialog: true, builder: (_) => const CredentialFormScreen()),
                        );
                        if (ok == true) await _loadCreds();
                      },
                      child: const Text('去创建'),
                    ),
                  ],
                ),
              )
            else
              MobilePickerField(
                label: '绑定 SSH 凭证',
                valueText: credLabel,
                hint: '请选择 SSH 凭证',
                icon: Icons.vpn_key_outlined,
                onTap: () async {
                  final picked = await showMobilePickerSheet<String>(
                    context: context,
                    title: '选择 SSH 凭证',
                    currentValue: _credId,
                    options: [
                      for (final cr in _credentials)
                        MobilePickerOption(
                          value: cr['id'] as String,
                          label: cr['name'] as String? ?? '',
                          subtitle: '${cr['username']} · ${cr['auth_type']}',
                          icon: Icons.key_rounded,
                        ),
                    ],
                  );
                  if (picked != null) setState(() => _credId = picked);
                },
              ),
            const SizedBox(height: 12),
            MobilePickerField(
              label: '系统类型 (SSH 目标平台)',
              valueText: osLabel,
              icon: Icons.computer_rounded,
              onTap: () async {
                final picked = await showMobilePickerSheet<String>(
                  context: context,
                  title: '选择目标平台',
                  currentValue: _osType,
                  options: const [
                    MobilePickerOption(value: 'auto', label: '自动识别', subtitle: 'Linux / macOS / Windows'),
                    MobilePickerOption(value: 'linux', label: 'Linux'),
                    MobilePickerOption(value: 'darwin', label: 'macOS', subtitle: '需在系统设置 → 共享开启「远程登录」'),
                    MobilePickerOption(value: 'windows', label: 'Windows', subtitle: '需启用 OpenSSH Server 及 PowerShell'),
                  ],
                );
                if (picked != null) setState(() => _osType = picked);
              },
            ),
            const SizedBox(height: 12),
            MobilePickerField(
              label: 'SSH 跳板机 (可选)',
              valueText: jumpLabel,
              icon: Icons.alt_route_rounded,
              onTap: () async {
                final picked = await showMobilePickerSheet<String>(
                  context: context,
                  title: '选择跳板机',
                  currentValue: _jumpId,
                  options: [
                    const MobilePickerOption(value: '', label: '直连 (无跳板机)'),
                    for (final s in jumpCandidates)
                      MobilePickerOption(
                        value: s.id,
                        label: s.name,
                        subtitle: serverEndpointLabel(s),
                      ),
                  ],
                );
                if (picked != null) setState(() => _jumpId = picked);
              },
            ),
          ] else ...[
            TextField(
              controller: _intervalCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '监控采样间隔 (秒)'),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.bgElevated, borderRadius: BorderRadius.circular(12)),
              child: Text(
                '将直接采集与管理 Homeport 后端所在宿主机，无需配置 SSH 凭证。',
                style: TextStyle(fontSize: 13, color: c.textSecondary),
              ),
            ),
          ],
          const SizedBox(height: 16),
          if (_testMsg.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _testOk ? c.okSoft : c.critSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _testMsg,
                style: TextStyle(fontSize: 13, color: _testOk ? c.ok : c.crit),
              ),
            ),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: _testing ? null : _testConnection,
            icon: _testing
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.network_check_rounded),
            label: Text(_testing ? '测试中...' : (_isLocal ? '测试本机通道' : '测试 SSH 连通性')),
          ),
        ],
      ),
    );
  }
}
