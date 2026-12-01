import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  List<Map<String, dynamic>> _providers = [];
  List<Map<String, dynamic>> _mcpTokens = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _auditLogs = [];
  String _auditSource = '';
  String _githubRepo = 'imlinhanchao/svr';
  Map<String, dynamic>? _latestRelease;
  bool _loadingRelease = false;
  String? _releaseNote;

  @override
  void initState() {
    super.initState();
    _load();
    _loadRelease();
  }

  Future<void> _loadRelease({bool forceRefresh = false}) async {
    if (mounted) {
      setState(() {
        _loadingRelease = true;
        _releaseNote = null;
      });
    }
    final api = ref.read(appProvider.notifier).api;
    try {
      try {
        final cfg = await api.request('GET', '/api/v1/releases/config') as Map<String, dynamic>;
        final r = cfg['github_repo'] as String?;
        if (r != null && r.isNotEmpty) {
          _githubRepo = r;
        }
      } catch (_) {}

      Map<String, dynamic>? rel;
      try {
        final resp = await http
            .get(
              Uri.parse('https://api.github.com/repos/$_githubRepo/releases/latest'),
              headers: const {'Accept': 'application/vnd.github+json'},
            )
            .timeout(const Duration(seconds: 10));
        if (resp.statusCode == 200) {
          rel = jsonDecode(resp.body) as Map<String, dynamic>;
        } else if (resp.statusCode == 404) {
          _releaseNote = '仓库 $_githubRepo 尚未发布 Release';
        }
      } catch (_) {}

      if (rel == null && _releaseNote == null) {
        final suffix = forceRefresh ? '?refresh=1' : '';
        try {
          rel = await api.request('GET', '/api/v1/releases/latest$suffix') as Map<String, dynamic>;
        } catch (e) {
          _releaseNote = '暂未获取到最新 Release ($e)';
        }
      }

      if (mounted) {
        setState(() {
          _latestRelease = rel;
          _loadingRelease = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => _loadingRelease = false);
      }
    }
  }

  Future<void> _load() async {
    final app = ref.read(appProvider);
    final api = ref.read(appProvider.notifier).api;
    try {
      if (app.canOperate) {
        final p = await api.request('GET', '/api/v1/llm-providers') as List;
        final qs = _auditSource.isEmpty ? '?limit=50' : '?source=$_auditSource&limit=50';
        final a = await api.request('GET', '/api/v1/audit-logs$qs') as List;
        _providers = p.cast<Map<String, dynamic>>();
        _auditLogs = a.cast<Map<String, dynamic>>();
      }
      if (app.isAdmin) {
        final m = await api.request('GET', '/api/v1/mcp-tokens') as List;
        final u = await api.request('GET', '/api/v1/users') as List;
        _mcpTokens = m.cast<Map<String, dynamic>>();
        _users = u.cast<Map<String, dynamic>>();
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _setupTOTP() async {
    final api = ref.read(appProvider.notifier).api;
    try {
      final info = await api.request('POST', '/api/v1/auth/totp/setup') as Map<String, dynamic>;
      final codeCtrl = TextEditingController();
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('绑定两步验证 (TOTP)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('请在验证器 App 中添加密钥：', style: TextStyle(fontSize: 13)),
              const SizedBox(height: 6),
              SelectableText(info['secret'] as String? ?? '', style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(controller: codeCtrl, maxLength: 6, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: '6 位验证码')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await api.request('POST', '/api/v1/auth/totp/enable', body: {'code': codeCtrl.text.trim()});
                await ref.read(appProvider.notifier).refreshAll();
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('2FA 已启用')));
              },
              child: const Text('验证并启用'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _disableTOTP() async {
    try {
      await ref.read(appProvider.notifier).api.request('POST', '/api/v1/auth/totp/disable');
      await ref.read(appProvider.notifier).refreshAll();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('2FA 已关闭')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  void _addLLMDialog() {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController(text: 'https://api.openai.com/v1');
    final keyCtrl = TextEditingController();
    final modelCtrl = TextEditingController(text: 'gpt-4o-mini');
    var type = 'openai_compatible';
    var cliHint = '';
    var probing = false;

    Future<void> probeCli(StateSetter setS, String kind) async {
      setS(() {
        probing = true;
        cliHint = '正在探测本机 $kind CLI...';
      });
      try {
        final info = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/llm-providers/cli-info?type=$kind')
            as Map<String, dynamic>;
        final installed = info['installed'] == true;
        final defModel = info['default_model'] as String? ?? 'default';
        setS(() {
          probing = false;
          if (installed) {
            cliHint = '已检测 CLI: ${info['binary_path']}';
            if (modelCtrl.text.isEmpty || modelCtrl.text == 'default' || modelCtrl.text == 'gpt-4o-mini') {
              modelCtrl.text = defModel;
            }
          } else {
            cliHint = info['message'] as String? ?? '未检测到本机 CLI';
          }
        });
      } catch (e) {
        setS(() {
          probing = false;
          cliHint = '探测失败: $e';
        });
      }
    }

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final isCli = type == 'opencode' || type == 'cursor';
          final c = OpsColors.of(ctx);
          return AlertDialog(
            title: const Text('添加 AI 模型渠道'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '名称')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: '协议类型'),
                    items: const [
                      DropdownMenuItem(value: 'openai_compatible', child: Text('OpenAI 兼容')),
                      DropdownMenuItem(value: 'anthropic', child: Text('Anthropic Claude')),
                      DropdownMenuItem(value: 'gemini', child: Text('Google Gemini')),
                      DropdownMenuItem(value: 'opencode', child: Text('OpenCode (CLI / Serve / Zen)')),
                      DropdownMenuItem(value: 'cursor', child: Text('Cursor (CLI / API Key)')),
                    ],
                    onChanged: (v) {
                      final next = v ?? 'openai_compatible';
                      setS(() {
                        type = next;
                        cliHint = '';
                        if (next == 'opencode' || next == 'cursor') {
                          if (urlCtrl.text == 'https://api.openai.com/v1') urlCtrl.clear();
                          if (nameCtrl.text.isEmpty) {
                            nameCtrl.text = next == 'opencode' ? 'OpenCode CLI' : 'Cursor Agent';
                          }
                          modelCtrl.text = 'default';
                        } else if (next == 'openai_compatible' && urlCtrl.text.isEmpty) {
                          urlCtrl.text = 'https://api.openai.com/v1';
                        }
                      });
                      if (next == 'opencode' || next == 'cursor') {
                        probeCli(setS, next);
                      }
                    },
                  ),
                  if (isCli) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: Text(cliHint, style: TextStyle(fontSize: 12, color: c.textMuted))),
                        TextButton(
                          onPressed: probing ? null : () => probeCli(setS, type),
                          child: const Text('探测模型'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: isCli ? 'Base URL / CLI 路径 (可选)' : 'Base URL',
                      hintText: type == 'opencode'
                          ? '留空用本机 CLI；或 http://127.0.0.1:4096'
                          : (type == 'cursor' ? '留空复用本机登录' : null),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: keyCtrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: isCli ? 'API Key (可选，复用本机可留空)' : 'API Key'),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: modelCtrl, decoration: const InputDecoration(labelText: '默认模型 ID')),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () async {
                  await ref.read(appProvider.notifier).api.request('POST', '/api/v1/llm-providers', body: {
                    'name': nameCtrl.text.trim(),
                    'provider_type': type,
                    'base_url': urlCtrl.text.trim(),
                    'api_key': keyCtrl.text,
                    'default_model': modelCtrl.text.trim().isEmpty && isCli ? 'default' : modelCtrl.text.trim(),
                    'is_default': _providers.isEmpty,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _load();
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _addMCPDialog() {
    final nameCtrl = TextEditingController();
    var level = 'diag_readonly';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('生成 MCP Token'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Token 名称')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: level,
                decoration: const InputDecoration(labelText: '权限档位'),
                items: const [
                  DropdownMenuItem(value: 'metrics_readonly', child: Text('metrics_readonly')),
                  DropdownMenuItem(value: 'diag_readonly', child: Text('diag_readonly')),
                  DropdownMenuItem(value: 'ops_readwrite', child: Text('ops_readwrite')),
                ],
                onChanged: (v) => setS(() => level = v ?? 'diag_readonly'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final res = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/mcp-tokens', body: {
                  'name': nameCtrl.text.trim(),
                  'permission_level': level,
                  'allow_all_servers': true,
                }) as Map<String, dynamic>;
                if (ctx.mounted) Navigator.pop(ctx);
                await _load();
                if (mounted) {
                  final cfg = const JsonEncoder.withIndent('  ').convert(res['http_config']);
                  showDialog(
                    context: context,
                    builder: (dctx) => AlertDialog(
                      title: const Text('MCP 配置 (仅展示一次)'),
                      content: SelectableText(cfg, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                      actions: [
                        TextButton(
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: cfg));
                            Navigator.pop(dctx);
                          },
                          child: const Text('复制并关闭'),
                        ),
                      ],
                    ),
                  );
                }
              },
              child: const Text('生成'),
            ),
          ],
        ),
      ),
    );
  }

  void _addUserDialog() {
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var role = 'operator';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('新增成员'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: userCtrl, decoration: const InputDecoration(labelText: '用户名')),
              const SizedBox(height: 10),
              TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: '初始密码 (>=6位)')),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: role,
                decoration: const InputDecoration(labelText: '角色'),
                items: const [
                  DropdownMenuItem(value: 'admin', child: Text('admin (超级管理员)')),
                  DropdownMenuItem(value: 'operator', child: Text('operator (运维人员)')),
                  DropdownMenuItem(value: 'viewer', child: Text('viewer (只读观察者)')),
                ],
                onChanged: (v) => setS(() => role = v ?? 'operator'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await ref.read(appProvider.notifier).api.request('POST', '/api/v1/users', body: {
                  'username': userCtrl.text.trim(),
                  'password': passCtrl.text,
                  'role': role,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _load();
              },
              child: const Text('创建'),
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
    final totpEnabled = app.user?.totpEnabled == true;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        OpsSectionCard(
          title: '账号与两步验证 (2FA)',
          subtitle: '服务端: ${app.config.serverUrl}',
          trailing: FilledButton.tonal(
            onPressed: () => ref.read(appProvider.notifier).logout(),
            child: const Text('切换/登出'),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.account_circle_outlined, size: 22, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text('${app.user?.username ?? ''} (${app.user?.role ?? ''})',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary)),
                  ),
                  OpsStatusBadge(
                    label: totpEnabled ? '2FA 已开启' : '2FA 未开启',
                    color: totpEnabled ? c.ok : c.textMuted,
                    backgroundColor: totpEnabled ? c.okSoft : c.bgSubtle,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (!totpEnabled)
                    OutlinedButton.icon(
                      onPressed: _setupTOTP,
                      icon: const Icon(Icons.security_rounded, size: 17),
                      label: const Text('绑定 TOTP 验证器'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: _disableTOTP,
                      icon: Icon(Icons.gpp_bad_outlined, size: 17, color: c.crit),
                      label: const Text('关闭两步验证'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        OpsSectionCard(
          title: '版本检查与客户端下载 (GitHub Release)',
          subtitle: '仓库: $_githubRepo · Web 端: ${app.config.serverUrl}/downloads',
          trailing: IconButton(
            icon: _loadingRelease
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.refresh_rounded, size: 20),
            tooltip: '刷新最新版本',
            onPressed: _loadingRelease ? null : () => _loadRelease(forceRefresh: true),
          ),
          child: _releaseNote != null
              ? Text(_releaseNote!, style: TextStyle(fontSize: 13, color: c.textSecondary))
              : _latestRelease != null
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('最新版本:', style: TextStyle(fontSize: 13, color: c.textSecondary)),
                            const SizedBox(width: 8),
                            OpsStatusBadge(
                              label: '${_latestRelease!['tag_name'] ?? '-'}',
                              color: c.ok,
                              backgroundColor: c.okSoft,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        for (final raw in ((_latestRelease!['assets'] as List?) ?? const []))
                          if (raw is Map<String, dynamic>)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text(raw['name'] as String? ?? '', style: const TextStyle(fontSize: 13)),
                              subtitle: Text(
                                '${(((raw['size'] as num?) ?? 0) / (1024 * 1024)).toStringAsFixed(1)} MB',
                                style: TextStyle(fontSize: 12, color: c.textMuted),
                              ),
                              trailing: TextButton(
                                onPressed: () {
                                  final url = raw['browser_download_url'] as String? ?? '';
                                  if (url.isNotEmpty) {
                                    Clipboard.setData(ClipboardData(text: url));
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('已复制下载链接: ${raw['name']}')),
                                    );
                                  }
                                },
                                child: const Text('复制链接'),
                              ),
                            ),
                      ],
                    )
                  : Text(_loadingRelease ? '正在检查版本...' : '暂无可展示的 Release 资源', style: TextStyle(fontSize: 13, color: c.textMuted)),
        ),
        const SizedBox(height: 12),
        if (app.canOperate)
          OpsSectionCard(
            title: 'AI 模型渠道 (LLM)',
            subtitle: '支持 OpenAI 兼容、Claude、Gemini、OpenCode 与 Cursor CLI',
            trailing: app.isAdmin ? TextButton.icon(onPressed: _addLLMDialog, icon: const Icon(Icons.add), label: const Text('添加')) : null,
            child: _providers.isEmpty
                ? Text('尚未配置模型渠道', style: TextStyle(color: c.textMuted))
                : Column(
                    children: [
                      for (final p in _providers)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(p['name'] as String? ?? ''),
                          subtitle: Text('${p['provider_type']} · ${p['default_model']}', style: TextStyle(color: c.textSecondary)),
                          trailing: app.isAdmin
                              ? Wrap(
                                  spacing: 2,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.wifi_tethering_rounded, size: 18),
                                      tooltip: '连通测试',
                                      onPressed: () async {
                                        final res = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/llm-providers/${p['id']}/test') as Map;
                                        if (context.mounted) {
                                          ScaffoldMessenger.of(context).showSnackBar(
                                              SnackBar(content: Text(res['ok'] == true ? '连通成功: ${res['reply']}' : '失败: ${res['error']}')));
                                        }
                                      },
                                    ),
                                    IconButton(
                                      icon: Icon(Icons.delete_outline, size: 18, color: c.crit),
                                      onPressed: () async {
                                        await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/llm-providers/${p['id']}');
                                        await _load();
                                      },
                                    ),
                                  ],
                                )
                              : null,
                        ),
                    ],
                  ),
          ),
        const SizedBox(height: 12),
        if (app.isAdmin)
          OpsSectionCard(
            title: 'MCP Server Tokens',
            subtitle: '授权 Cursor / Claude / Antigravity 通过 /mcp 访问纳管集群',
            trailing: TextButton.icon(onPressed: _addMCPDialog, icon: const Icon(Icons.add), label: const Text('生成')),
            child: _mcpTokens.isEmpty
                ? Text('暂无 MCP Token', style: TextStyle(color: c.textMuted))
                : Column(
                    children: [
                      for (final t in _mcpTokens)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${t['name']} (${t['permission_level']})'),
                          subtitle: Text('前缀: ${t['token_prefix']}...', style: TextStyle(color: c.textSecondary)),
                          trailing: IconButton(
                            icon: Icon(Icons.delete_outline, size: 18, color: c.crit),
                            onPressed: () async {
                              await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/mcp-tokens/${t['id']}');
                              await _load();
                            },
                          ),
                        ),
                    ],
                  ),
          ),
        const SizedBox(height: 12),
        if (app.isAdmin)
          OpsSectionCard(
            title: '用户与角色权限',
            subtitle: 'RBAC: admin / operator / viewer',
            trailing: TextButton.icon(onPressed: _addUserDialog, icon: const Icon(Icons.person_add_outlined), label: const Text('新增')),
            child: Column(
              children: [
                for (final u in _users)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(u['username'] as String? ?? ''),
                    subtitle: Text('${u['role']} · ${u['totp_enabled'] == true ? '2FA 已开启' : '未开启 2FA'}',
                        style: TextStyle(color: c.textSecondary)),
                    trailing: u['id'] == app.user?.id
                        ? null
                        : IconButton(
                            icon: Icon(Icons.delete_outline, size: 18, color: c.crit),
                            onPressed: () async {
                              await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/users/${u['id']}');
                              await _load();
                            },
                          ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        if (app.canOperate)
          OpsSectionCard(
            title: '全链路审计日志',
            subtitle: '按来源筛选记录最近 50 条操作',
            trailing: SizedBox(
              width: 150,
              child: DropdownButtonFormField<String>(
                initialValue: _auditSource,
                isDense: true,
                decoration: const InputDecoration(isDense: true),
                items: const [
                  DropdownMenuItem(value: '', child: Text('全部来源', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'web_shell', child: Text('Web Shell', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'sftp', child: Text('SFTP', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'builtin_agent', child: Text('AI Agent', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'mcp', child: Text('MCP', style: TextStyle(fontSize: 12))),
                ],
                onChanged: (v) {
                  setState(() => _auditSource = v ?? '');
                  _load();
                },
              ),
            ),
            child: Column(
              children: [
                for (final log in _auditLogs.take(15))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('[${log['source']}] ${log['action']} · ${log['actor_name']}'),
                    subtitle: Text('${log['command'] ?? ''} (${log['status']})', style: TextStyle(color: c.textSecondary)),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
