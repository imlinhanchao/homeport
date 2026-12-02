import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/app_download_manager.dart';
import '../../core/update/update_models.dart';
import '../../core/update/update_service.dart';
import '../shared/ops_widgets.dart';
import '../update/update_sheet.dart';

class LlmProvidersScreen extends ConsumerStatefulWidget {
  const LlmProvidersScreen({super.key});

  @override
  ConsumerState<LlmProvidersScreen> createState() => _LlmProvidersScreenState();
}

class _LlmProvidersScreenState extends ConsumerState<LlmProvidersScreen> {
  List<Map<String, dynamic>> _providers = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final p = await ref.read(appProvider.notifier).ops.listLlmProviders();
      if (mounted) {
        setState(() {
          _providers = p;
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('AI 模型渠道'),
        actions: [
          if (app.isAdmin)
            IconButton(
              icon: const Icon(Icons.add_rounded),
              tooltip: '添加模型渠道',
              onPressed: () async {
                final saved = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    fullscreenDialog: true,
                    builder: (_) => LlmProviderFormScreen(isFirst: _providers.isEmpty),
                  ),
                );
                if (saved == true) await _load();
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _providers.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      OpsEmptyState(
                        icon: Icons.memory_rounded,
                        title: '尚未配置 AI 模型渠道',
                        subtitle: app.useRemoteServer
                            ? '支持 OpenAI 兼容、Claude、Gemini、OpenCode 与 Cursor CLI。'
                            : '支持 OpenAI 兼容、Anthropic Claude 与 Google Gemini（API Key 本地加密存储）。',
                        action: app.isAdmin
                            ? FilledButton.icon(
                                onPressed: () async {
                                  final saved = await Navigator.of(context).push<bool>(
                                    MaterialPageRoute(
                                      fullscreenDialog: true,
                                      builder: (_) => const LlmProviderFormScreen(isFirst: true),
                                    ),
                                  );
                                  if (saved == true) await _load();
                                },
                                icon: const Icon(Icons.add_rounded),
                                label: const Text('添加模型渠道'),
                              )
                            : null,
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      MobileGroupedSection(
                        header: '已配置渠道 (${_providers.length})',
                        children: [
                          for (final p in _providers)
                            MobileGroupedRow(
                              icon: Icons.smart_toy_outlined,
                              iconColor: c.brand,
                              title: p['name'] as String? ?? '',
                              subtitle: '${p['provider_type']} · ${p['default_model']}',
                              trailing: app.isAdmin
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.wifi_tethering_rounded, size: 19),
                                          tooltip: '连通测试',
                                          onPressed: () async {
                                            final res = await ref
                                                .read(appProvider.notifier)
                                                .ops
                                                .testLlmProvider(p['id'] as String);
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                SnackBar(content: Text(res['ok'] == true ? '连通成功: ${res['reply']}' : '失败: ${res['error']}')),
                                              );
                                            }
                                          },
                                        ),
                                        IconButton(
                                          icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.crit),
                                          onPressed: () async {
                                            await ref.read(appProvider.notifier).ops.deleteLlmProvider(p['id'] as String);
                                            await _load();
                                          },
                                        ),
                                      ],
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

class LlmProviderFormScreen extends ConsumerStatefulWidget {
  final bool isFirst;
  const LlmProviderFormScreen({super.key, required this.isFirst});

  @override
  ConsumerState<LlmProviderFormScreen> createState() => _LlmProviderFormScreenState();
}

class _LlmProviderFormScreenState extends ConsumerState<LlmProviderFormScreen> {
  final _nameCtrl = TextEditingController();
  final _urlCtrl = TextEditingController(text: 'https://api.openai.com/v1');
  final _keyCtrl = TextEditingController();
  final _modelCtrl = TextEditingController(text: 'gpt-4o-mini');
  String _type = 'openai_compatible';
  String _cliHint = '';
  bool _probing = false;
  bool _saving = false;

  static const _typeLabels = {
    'openai_compatible': 'OpenAI 兼容',
    'anthropic': 'Anthropic Claude',
    'gemini': 'Google Gemini',
    'opencode': 'OpenCode (CLI / Serve / Zen)',
    'cursor': 'Cursor (CLI / API Key)',
  };

  @override
  void dispose() {
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _keyCtrl.dispose();
    _modelCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeCli(String kind) async {
    setState(() {
      _probing = true;
      _cliHint = '正在探测本机 $kind CLI...';
    });
    try {
      final info = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/llm-providers/cli-info?type=$kind')
          as Map<String, dynamic>;
      final installed = info['installed'] == true;
      final defModel = info['default_model'] as String? ?? 'default';
      if (!mounted) return;
      setState(() {
        _probing = false;
        if (installed) {
          _cliHint = '已检测 CLI: ${info['binary_path']}';
          if (_modelCtrl.text.isEmpty || _modelCtrl.text == 'default' || _modelCtrl.text == 'gpt-4o-mini') {
            _modelCtrl.text = defModel;
          }
        } else {
          _cliHint = info['message'] as String? ?? '未检测到本机 CLI';
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _probing = false;
          _cliHint = '探测失败: $e';
        });
      }
    }
  }

  Future<void> _save() async {
    final isCli = _type == 'opencode' || _type == 'cursor';
    setState(() => _saving = true);
    try {
      await ref.read(appProvider.notifier).ops.createLlmProvider({
        'name': _nameCtrl.text.trim(),
        'provider_type': _type,
        'base_url': _urlCtrl.text.trim(),
        'api_key': _keyCtrl.text,
        'default_model': _modelCtrl.text.trim().isEmpty && isCli ? 'default' : _modelCtrl.text.trim(),
        'is_default': widget.isFirst,
      });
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
    final isRemote = ref.watch(appProvider).useRemoteServer;
    final availableTypes = isRemote
        ? _typeLabels
        : {
            'openai_compatible': 'OpenAI 兼容',
            'anthropic': 'Anthropic Claude',
            'gemini': 'Google Gemini',
          };
    final isCli = _type == 'opencode' || _type == 'cursor';

    return MobileFormScaffold(
      title: '添加 AI 模型渠道',
      saving: _saving,
      onSave: _save,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: '渠道名称')),
          const SizedBox(height: 12),
          MobilePickerField(
            label: '协议类型',
            valueText: availableTypes[_type] ?? _typeLabels[_type] ?? _type,
            icon: Icons.hub_outlined,
            onTap: () async {
              final next = await showMobilePickerSheet<String>(
                context: context,
                title: '选择协议类型',
                currentValue: _type,
                options: [
                  for (final e in availableTypes.entries) MobilePickerOption(value: e.key, label: e.value),
                ],
              );
              if (next == null) return;
              setState(() {
                _type = next;
                _cliHint = '';
                if (next == 'opencode' || next == 'cursor') {
                  if (_urlCtrl.text == 'https://api.openai.com/v1') _urlCtrl.clear();
                  if (_nameCtrl.text.isEmpty) _nameCtrl.text = next == 'opencode' ? 'OpenCode CLI' : 'Cursor Agent';
                  _modelCtrl.text = 'default';
                } else if (next == 'openai_compatible' && _urlCtrl.text.isEmpty) {
                  _urlCtrl.text = 'https://api.openai.com/v1';
                } else if (next == 'anthropic' && _urlCtrl.text == 'https://api.openai.com/v1') {
                  _urlCtrl.text = 'https://api.anthropic.com';
                  _modelCtrl.text = 'claude-sonnet-4-20250514';
                } else if (next == 'gemini' && _urlCtrl.text == 'https://api.openai.com/v1') {
                  _urlCtrl.text = 'https://generativelanguage.googleapis.com/v1beta';
                  _modelCtrl.text = 'gemini-2.5-flash';
                }
              });
              if (next == 'opencode' || next == 'cursor') {
                _probeCli(next);
              }
            },
          ),
          if (isCli) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Expanded(child: Text(_cliHint.isEmpty ? '点击右侧按钮探测本机 CLI' : _cliHint, style: TextStyle(fontSize: 12.5, color: c.textSecondary))),
                  TextButton(
                    onPressed: _probing ? null : () => _probeCli(_type),
                    child: const Text('探测模型'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _urlCtrl,
            decoration: InputDecoration(
              labelText: isCli ? 'Base URL / CLI 路径 (可选)' : 'Base URL',
              hintText: _type == 'opencode'
                  ? '留空用本机 CLI；或 http://127.0.0.1:4096'
                  : (_type == 'cursor' ? '留空复用本机登录' : null),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _keyCtrl,
            obscureText: true,
            decoration: InputDecoration(labelText: isCli ? 'API Key (可选，复用本机可留空)' : 'API Key'),
          ),
          const SizedBox(height: 12),
          TextField(controller: _modelCtrl, decoration: const InputDecoration(labelText: '默认模型 ID')),
        ],
      ),
    );
  }
}

class McpTokensScreen extends ConsumerStatefulWidget {
  const McpTokensScreen({super.key});

  @override
  ConsumerState<McpTokensScreen> createState() => _McpTokensScreenState();
}

class _McpTokensScreenState extends ConsumerState<McpTokensScreen> {
  List<Map<String, dynamic>> _tokens = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/mcp-tokens') as List;
      if (mounted) {
        setState(() {
          _tokens = list.cast<Map<String, dynamic>>();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _createTokenSheet() async {
    final nameCtrl = TextEditingController();
    var level = 'diag_readonly';
    final res = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('生成 MCP Token', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Token 名称')),
              const SizedBox(height: 12),
              MobilePickerField(
                label: '权限档位',
                valueText: level,
                onTap: () async {
                  final picked = await showMobilePickerSheet<String>(
                    context: ctx,
                    title: '选择权限档位',
                    currentValue: level,
                    options: const [
                      MobilePickerOption(value: 'metrics_readonly', label: 'metrics_readonly', subtitle: '仅读取监控指标'),
                      MobilePickerOption(value: 'diag_readonly', label: 'diag_readonly', subtitle: '指标 + 只读诊断与日志'),
                      MobilePickerOption(value: 'ops_readwrite', label: 'ops_readwrite', subtitle: '完整读写与远程命令执行'),
                    ],
                  );
                  if (picked != null) setS(() => level = picked);
                },
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  final r = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/mcp-tokens', body: {
                    'name': nameCtrl.text.trim(),
                    'permission_level': level,
                    'allow_all_servers': true,
                  }) as Map<String, dynamic>;
                  if (ctx.mounted) Navigator.pop(ctx, r);
                },
                child: const Text('生成 Token'),
              ),
            ],
          ),
        ),
      ),
    );
    if (res == null) return;
    await _load();
    if (!mounted) return;
    final cfg = const JsonEncoder.withIndent('  ').convert(res['http_config']);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (dctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('MCP 配置 (仅展示一次)', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: OpsColors.of(dctx).bgElevated, borderRadius: BorderRadius.circular(12)),
                child: SelectableText(cfg, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: cfg));
                  Navigator.pop(dctx);
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制 MCP 配置')));
                },
                icon: const Icon(Icons.copy_rounded),
                label: const Text('复制并关闭'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('MCP Server Tokens'),
        actions: [
          IconButton(icon: const Icon(Icons.add_rounded), tooltip: '生成 Token', onPressed: _createTokenSheet),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _tokens.isEmpty
                ? ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      OpsEmptyState(
                        icon: Icons.token_outlined,
                        title: '暂无 MCP Token',
                        subtitle: '授权 Cursor / Claude / Antigravity 通过 /mcp 接入纳管集群。',
                        action: FilledButton.icon(
                          onPressed: _createTokenSheet,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('生成 Token'),
                        ),
                      ),
                    ],
                  )
                : ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      MobileGroupedSection(
                        header: '有效 Token (${_tokens.length})',
                        children: [
                          for (final t in _tokens)
                            MobileGroupedRow(
                              icon: Icons.key_rounded,
                              iconColor: c.brand,
                              title: '${t['name']} (${t['permission_level']})',
                              subtitle: '前缀: ${t['token_prefix']}...',
                              trailing: IconButton(
                                icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.crit),
                                onPressed: () async {
                                  await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/mcp-tokens/${t['id']}');
                                  await _load();
                                },
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
      ),
    );
  }
}

class UsersScreen extends ConsumerStatefulWidget {
  const UsersScreen({super.key});

  @override
  ConsumerState<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends ConsumerState<UsersScreen> {
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/users') as List;
      if (mounted) {
        setState(() {
          _users = list.cast<Map<String, dynamic>>();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addUserSheet() async {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var role = 'operator';
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('新增成员', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              TextField(controller: userCtrl, decoration: const InputDecoration(labelText: '用户名')),
              const SizedBox(height: 12),
              TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: '初始密码 (>=6位)')),
              const SizedBox(height: 12),
              MobilePickerField(
                label: '角色权限',
                valueText: role,
                onTap: () async {
                  final picked = await showMobilePickerSheet<String>(
                    context: ctx,
                    title: '选择角色',
                    currentValue: role,
                    options: const [
                      MobilePickerOption(value: 'admin', label: 'admin', subtitle: '超级管理员'),
                      MobilePickerOption(value: 'operator', label: 'operator', subtitle: '运维人员'),
                      MobilePickerOption(value: 'viewer', label: 'viewer', subtitle: '只读观察者'),
                    ],
                  );
                  if (picked != null) setS(() => role = picked);
                },
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () async {
                  await ref.read(appProvider.notifier).api.request('POST', '/api/v1/users', body: {
                    'username': userCtrl.text.trim(),
                    'password': passCtrl.text,
                    'role': role,
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('创建成员'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('成员与角色权限'),
        actions: [
          IconButton(icon: const Icon(Icons.person_add_outlined), tooltip: '新增成员', onPressed: _addUserSheet),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  MobileGroupedSection(
                    header: 'RBAC 成员 (${_users.length})',
                    children: [
                      for (final u in _users)
                        MobileGroupedRow(
                          icon: Icons.person_outline_rounded,
                          iconColor: c.brand,
                          title: u['username'] as String? ?? '',
                          subtitle: '${u['role']} · ${u['totp_enabled'] == true ? '2FA 已开启' : '未开启 2FA'}',
                          trailing: u['id'] == app.user?.id
                              ? OpsStatusBadge(label: '当前', color: c.brand, backgroundColor: c.brandSoft)
                              : IconButton(
                                  icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.crit),
                                  onPressed: () async {
                                    await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/users/${u['id']}');
                                    await _load();
                                  },
                                ),
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}

class AuditLogsScreen extends ConsumerStatefulWidget {
  const AuditLogsScreen({super.key});

  @override
  ConsumerState<AuditLogsScreen> createState() => _AuditLogsScreenState();
}

class _AuditLogsScreenState extends ConsumerState<AuditLogsScreen> {
  List<Map<String, dynamic>> _logs = [];
  String _source = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final qs = _source.isEmpty ? '?limit=50' : '?source=$_source&limit=50';
      final a = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/audit-logs$qs') as List;
      if (mounted) {
        setState(() {
          _logs = a.cast<Map<String, dynamic>>();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('全链路审计日志')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final opt in const [
                    (v: '', l: '全部来源'),
                    (v: 'web_shell', l: 'SSH 终端'),
                    (v: 'sftp', l: 'SFTP'),
                    (v: 'builtin_agent', l: 'AI Agent'),
                    (v: 'mcp', l: 'MCP'),
                  ]) ...[
                    Material(
                      color: _source == opt.v ? c.brandSoft : c.bgSurface,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () {
                          setState(() => _source = opt.v);
                          _load();
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                          child: Text(
                            opt.l,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: _source == opt.v ? FontWeight.w600 : FontWeight.w500,
                              color: _source == opt.v ? c.brand : c.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (_loading)
              const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
            else if (_logs.isEmpty)
              const OpsEmptyState(
                icon: Icons.receipt_long_outlined,
                title: '暂无审计记录',
                subtitle: '当前来源下还没有最近 50 条操作日志。',
              )
            else
              MobileGroupedSection(
                header: '最近操作 (${_logs.length})',
                children: [
                  for (final log in _logs)
                    MobileGroupedRow(
                      icon: Icons.history_edu_rounded,
                      iconColor: log['status'] == 'ok' ? c.ok : c.textSecondary,
                      title: '[${log['source']}] ${log['action']} · ${log['actor_name']}',
                      subtitle: '${log['command'] ?? ''} (${log['status']})',
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

typedef ReleasesScreen = UpdateSettingsScreen;

class UpdateSettingsScreen extends ConsumerStatefulWidget {
  const UpdateSettingsScreen({super.key});

  @override
  ConsumerState<UpdateSettingsScreen> createState() => _UpdateSettingsScreenState();
}

class _UpdateSettingsScreenState extends ConsumerState<UpdateSettingsScreen> {
  late final TextEditingController _customPrefixCtrl;
  String _currentVersion = '1.0.0';
  String? _detectedCountry;
  bool _detectingIp = false;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    final cfg = ref.read(appProvider).config;
    _customPrefixCtrl = TextEditingController(text: cfg.customUpdateMirrorPrefix);
    _loadInitial();
  }

  @override
  void dispose() {
    _customPrefixCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final service = ref.read(updateServiceProvider);
    final v = await service.bridge.getAppVersion();
    if (mounted) {
      setState(() => _currentVersion = v);
    }
    await _detectIpRegion();
  }

  Future<void> _detectIpRegion() async {
    if (!mounted) return;
    setState(() => _detectingIp = true);
    try {
      final code = await ref.read(updateServiceProvider).detectCountryCode();
      if (mounted) {
        setState(() {
          _detectedCountry = code;
          _detectingIp = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _detectingIp = false);
    }
  }

  Future<void> _triggerCheck() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final info = await ref.read(updateStateProvider.notifier).check(
            forceRefresh: true,
            explicitCountryCode: _detectedCountry,
          );
      if (!mounted) return;
      setState(() => _checking = false);
      if (info != null) {
        showUpdateResultSheet(context, info: info);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _checking = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('检查更新失败: $e')));
    }
  }

  Future<void> _pickMirrorMode(UpdateMirrorMode current) async {
    final picked = await showMobilePickerSheet<UpdateMirrorMode>(
      context: context,
      title: '更新包下载通道',
      currentValue: current,
      options: [
        for (final mode in UpdateMirrorMode.values)
          MobilePickerOption(
            value: mode,
            label: mode.label,
            icon: mode == UpdateMirrorMode.auto ? Icons.public_rounded : Icons.cloud_download_outlined,
          ),
      ],
    );
    if (picked != null) {
      await ref.read(appProvider.notifier).setUpdateMirrorMode(picked.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final app = ref.watch(appProvider);
    final cfg = app.config;
    final mirrorMode = UpdateMirrorMode.fromId(cfg.updateMirrorMode);
    final updateInfo = ref.watch(updateStateProvider).valueOrNull;
    final downloadState = ref.watch(appDownloadManagerProvider);
    final bridge = ref.read(updateServiceProvider).bridge;
    final allAssets = updateInfo?.allAssets ?? const <ReleaseAssetInfo>[];

    return Scaffold(
      appBar: AppBar(title: const Text('软件更新与镜像设置')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(12)),
                      child: Icon(Icons.system_update_rounded, color: c.brand, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '当前版本：${formatVersionTag(_currentVersion)}',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            updateInfo == null
                                ? '支持自动检测 GitHub Releases 并匹配下载通道'
                                : (updateInfo.hasUpdate
                                    ? '发现可用新版本 ${formatVersionTag(updateInfo.latestVersion)}'
                                    : '已是最新版本 (${formatVersionTag(updateInfo.latestVersion)})'),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: updateInfo?.hasUpdate == true ? c.brand : c.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (updateInfo?.hasUpdate == true)
                      OpsStatusBadge(
                        label: formatVersionTag(updateInfo!.latestVersion),
                        color: c.brand,
                        backgroundColor: c.brandSoft,
                      ),
                  ],
                ),
                if (downloadState.status == AppDownloadStatus.downloading) ...[
                  const SizedBox(height: 14),
                  LinearProgressIndicator(
                    value: downloadState.totalBytes > 0 ? downloadState.progress : null,
                    backgroundColor: c.brandSoft,
                    color: c.brand,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '正在后台下载 ${downloadState.downloadingVersion ?? ''}',
                        style: TextStyle(fontSize: 12, color: c.textSecondary),
                      ),
                      Text(
                        downloadState.totalBytes > 0 ? '${(downloadState.progress * 100).toStringAsFixed(1)}%' : '',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.brand),
                      ),
                    ],
                  ),
                ] else if (downloadState.status == AppDownloadStatus.completed && downloadState.savePath != null) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => ref.read(appDownloadManagerProvider.notifier).installPackage(downloadState.savePath!),
                    icon: const Icon(Icons.install_mobile_rounded, size: 18),
                    label: const Text('安装包已就绪，点击安装'),
                  ),
                ],
                const SizedBox(height: 14),
                FilledButton.icon(
                  key: const Key('check_update_now_button'),
                  onPressed: _checking ? null : _triggerCheck,
                  icon: _checking
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync_rounded, size: 18),
                  label: Text(_checking ? '正在检查...' : '立即检查更新'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          MobileGroupedSection(
            header: '更新策略',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('启动时自动检查更新', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: c.textPrimary)),
                  subtitle: Text('打开应用时静默检查新版本并提醒', style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                  value: cfg.autoCheckUpdates,
                  onChanged: (v) => ref.read(appProvider.notifier).setAutoCheckUpdates(v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          MobileGroupedSection(
            header: '下载镜像网络设置',
            footer: 'Web 下载页: ${cfg.serverUrl}/downloads',
            children: [
              MobileGroupedRow(
                key: const Key('update_mirror_ip_tile'),
                icon: Icons.public_rounded,
                iconColor: c.info,
                title: '当前 IP 探测归属',
                subtitle: _detectingIp
                    ? '正在探测 IP 归属地区...'
                    : (_detectedCountry != null
                        ? '探测结果：$_detectedCountry（${_detectedCountry == "CN" ? "中国大陆，自动模式走国内加速" : "非大陆地区，自动模式走直连"}）'
                        : '探测失败（自动模式将安全回退直连）'),
                trailing: IconButton(
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                  tooltip: '重新探测 IP',
                  onPressed: _detectingIp ? null : _detectIpRegion,
                ),
              ),
              MobileGroupedRow(
                key: const Key('update_mirror_picker'),
                icon: Icons.cloud_download_outlined,
                iconColor: c.brand,
                title: '更新包下载通道',
                subtitle: mirrorMode.label,
                showChevron: true,
                onTap: () => _pickMirrorMode(mirrorMode),
              ),
            ],
          ),

          if (mirrorMode == UpdateMirrorMode.custom) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('自定义加速前缀', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.textPrimary)),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('update_custom_mirror_input'),
                    controller: _customPrefixCtrl,
                    decoration: const InputDecoration(hintText: '例如: https://mirror.example.com/'),
                  ),
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      key: const Key('update_custom_mirror_save'),
                      onPressed: () {
                        ref.read(appProvider.notifier).setCustomUpdateMirrorPrefix(_customPrefixCtrl.text.trim());
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已保存自定义加速前缀')));
                      },
                      child: const Text('保存前缀'),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if (allAssets.isNotEmpty) ...[
            const SizedBox(height: 18),
            MobileGroupedSection(
              header: '全部平台构建产物 (${allAssets.length})',
              children: [
                for (final asset in allAssets)
                  MobileGroupedRow(
                    icon: Icons.archive_outlined,
                    iconColor: c.textSecondary,
                    title: asset.name,
                    subtitle: formatUpdateFileSize(asset.size),
                    trailing: IconButton(
                      icon: const Icon(Icons.open_in_new_rounded, size: 18),
                      tooltip: '打开链接',
                      onPressed: () {
                        final resolved = UpdateService.resolveDownloadUrl(
                          rawUrl: asset.browserDownloadUrl,
                          mode: mirrorMode,
                          detectedCountryCode: _detectedCountry ?? updateInfo?.detectedCountryCode,
                          customPrefix: cfg.customUpdateMirrorPrefix,
                        );
                        openExternalUpdateUrl(context, bridge, resolved);
                      },
                    ),
                    onTap: () {
                      Clipboard.setData(ClipboardData(text: asset.browserDownloadUrl));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已复制链接: ${asset.name}')),
                      );
                    },
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
