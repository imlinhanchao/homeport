import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class CredentialsScreen extends ConsumerStatefulWidget {
  const CredentialsScreen({super.key});

  @override
  ConsumerState<CredentialsScreen> createState() => _CredentialsScreenState();
}

class _CredentialsScreenState extends ConsumerState<CredentialsScreen> {
  List<Map<String, dynamic>> _credentials = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!ref.read(appProvider).canOperate) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    setState(() => _loading = true);
    try {
      final list = await ref.read(appProvider.notifier).ops.listCredentials();
      if (mounted) {
        setState(() {
          _credentials = list;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('加载凭证失败: $e')));
      }
    }
  }

  Future<void> _openForm({Map<String, dynamic>? existing}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => CredentialFormScreen(existing: existing),
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _deleteCred(Map<String, dynamic> cr) async {
    final c = OpsColors.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('删除 SSH 凭证', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确认删除凭证「${cr['name']}」？已绑定该凭证的主机将无法连接。', style: TextStyle(fontSize: 14, color: c.textSecondary)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.crit, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(appProvider.notifier).ops.deleteCredential(cr['id'] as String);
      await _load();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('SSH 凭证库'),
        actions: [
          if (app.isAdmin)
            IconButton(
              icon: const Icon(Icons.add_rounded),
              tooltip: '新建凭证',
              onPressed: () => _openForm(),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _credentials.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      OpsEmptyState(
                        icon: Icons.vpn_key_outlined,
                        title: '暂无 SSH 凭证',
                        subtitle: '私钥与密码采用 AES-256-GCM 加密存储，点击下方按钮创建第一条凭证。',
                        action: app.isAdmin
                            ? FilledButton.icon(
                                onPressed: () => _openForm(),
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('新建 SSH 凭证'),
                              )
                            : null,
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      MobileGroupedSection(
                        header: '已保存凭证 (${_credentials.length})',
                        footer: app.useRemoteServer
                            ? '所有密码与 PEM 私钥均采用 AES-256-GCM 加密落盘，客户端不回显明文。'
                            : '所有密码与 PEM 私钥均采用本地 AES-256-GCM 加密存储，不回显明文。',
                        children: [
                          for (final cr in _credentials)
                            MobileGroupedRow(
                              icon: cr['auth_type'] == 'password' ? Icons.password_rounded : Icons.key_rounded,
                              iconColor: c.brand,
                              title: cr['name'] as String? ?? '',
                              subtitle: '${cr['username']} · ${cr['auth_type'] == 'password' ? '密码认证' : '私钥认证'}',
                              onTap: app.isAdmin ? () => _openForm(existing: cr) : null,
                              trailing: app.isAdmin
                                  ? IconButton(
                                      icon: Icon(Icons.delete_outline_rounded, size: 20, color: c.crit),
                                      tooltip: '删除',
                                      onPressed: () => _deleteCred(cr),
                                    )
                                  : null,
                            ),
                        ],
                      ),
                    ],
                  ),
      ),
    );
  }
}

class CredentialFormScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic>? existing;

  const CredentialFormScreen({super.key, this.existing});

  @override
  ConsumerState<CredentialFormScreen> createState() => _CredentialFormScreenState();
}

class _CredentialFormScreenState extends ConsumerState<CredentialFormScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _userCtrl;
  final _passCtrl = TextEditingController();
  final _keyCtrl = TextEditingController();
  final _passphraseCtrl = TextEditingController();
  final _sudoCtrl = TextEditingController();
  late String _authType;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?['name'] as String? ?? '');
    _userCtrl = TextEditingController(text: widget.existing?['username'] as String? ?? 'root');
    _authType = widget.existing?['auth_type'] as String? ?? 'private_key';
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _keyCtrl.dispose();
    _passphraseCtrl.dispose();
    _sudoCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_nameCtrl.text.trim().isEmpty || _userCtrl.text.trim().isEmpty) {
      setState(() => _error = '请填写凭证名称与用户名');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final payload = <String, dynamic>{
        'name': _nameCtrl.text.trim(),
        'auth_type': _authType,
        'username': _userCtrl.text.trim(),
      };
      if (widget.existing == null || _passCtrl.text.isNotEmpty) payload['password'] = _passCtrl.text;
      if (widget.existing == null || _keyCtrl.text.isNotEmpty) payload['private_key'] = _keyCtrl.text;
      if (widget.existing == null || _passphraseCtrl.text.isNotEmpty) payload['passphrase'] = _passphraseCtrl.text;
      if (widget.existing == null || _sudoCtrl.text.isNotEmpty) payload['sudo_password'] = _sudoCtrl.text;

      final ops = ref.read(appProvider.notifier).ops;
      if (widget.existing == null) {
        await ops.createCredential(payload);
      } else {
        await ops.updateCredential(widget.existing!['id'] as String, payload);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final isEdit = widget.existing != null;

    return MobileFormScaffold(
      title: isEdit ? '编辑 SSH 凭证' : '新建 SSH 凭证',
      saving: _saving,
      onSave: _save,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_error != null)
            Container(
              margin: const EdgeInsets.only(bottom: 14),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(12)),
              child: Text(_error!, style: TextStyle(color: c.crit, fontSize: 13)),
            ),
          MobileSegmentBar<String>(
            items: const [
              (value: 'private_key', label: 'SSH 私钥'),
              (value: 'password', label: 'SSH 密码'),
            ],
            selected: _authType,
            onChanged: (v) => setState(() => _authType = v),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _nameCtrl,
            decoration: const InputDecoration(labelText: '凭证名称', hintText: '例如：生产环境 root 私钥'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _userCtrl,
            decoration: const InputDecoration(labelText: 'SSH 用户名'),
          ),
          const SizedBox(height: 12),
          if (_authType == 'password')
            TextField(
              controller: _passCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: isEdit ? 'SSH 密码 (留空不修改)' : 'SSH 密码',
              ),
            )
          else ...[
            TextField(
              controller: _keyCtrl,
              maxLines: 7,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
              decoration: InputDecoration(
                labelText: isEdit ? 'SSH 私钥 PEM (留空不修改)' : 'SSH 私钥 (PEM)',
                hintText: '-----BEGIN OPENSSH PRIVATE KEY-----',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passphraseCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: isEdit ? '私钥口令 Passphrase (留空不修改)' : '私钥口令 Passphrase (可选)',
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _sudoCtrl,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Sudo 提权密码 (可选)'),
          ),
        ],
      ),
    );
  }
}
