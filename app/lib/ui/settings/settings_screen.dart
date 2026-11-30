import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../core/state/app_state.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  List<Map<String, dynamic>> _providers = [];
  List<Map<String, dynamic>> _mcpTokens = [];
  List<Map<String, dynamic>> _auditLogs = [];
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
        final a = await api.request('GET', '/api/v1/audit-logs?limit=50') as List;
        _providers = p.cast<Map<String, dynamic>>();
        _auditLogs = a.cast<Map<String, dynamic>>();
      }
      if (app.isAdmin) {
        final m = await api.request('GET', '/api/v1/mcp-tokens') as List;
        _mcpTokens = m.cast<Map<String, dynamic>>();
      }
      if (mounted) setState(() {});
    } catch (_) {}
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
          return AlertDialog(
            title: const Text('添加 AI 模型渠道'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '名称')),
                  const SizedBox(height: 8),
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
                        Expanded(child: Text(cliHint, style: const TextStyle(fontSize: 11, color: Colors.grey))),
                        TextButton(
                          onPressed: probing ? null : () => probeCli(setS, type),
                          child: const Text('探测模型'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: isCli ? 'Base URL / CLI 路径 (可选)' : 'Base URL',
                      hintText: type == 'opencode'
                          ? '留空用本机 CLI；或 http://127.0.0.1:4096'
                          : (type == 'cursor' ? '留空复用本机登录' : null),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: keyCtrl,
                    obscureText: true,
                    decoration: InputDecoration(labelText: isCli ? 'API Key (可选，复用本机可留空)' : 'API Key'),
                  ),
                  const SizedBox(height: 8),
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
              const SizedBox(height: 8),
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
                      content: SelectableText(cfg, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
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

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.account_circle),
            title: Text('${app.user?.username ?? ''} (${app.user?.role ?? ''})'),
            subtitle: Text('服务端: ${app.config.serverUrl}'),
            trailing: FilledButton.tonal(
              onPressed: () => ref.read(appProvider.notifier).logout(),
              child: const Text('切换/登出'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('版本检查与客户端下载 (GitHub Release)', style: TextStyle(fontWeight: FontWeight.w600)),
                    IconButton(
                      icon: _loadingRelease
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.refresh, size: 18),
                      tooltip: '刷新最新版本',
                      onPressed: _loadingRelease ? null : () => _loadRelease(forceRefresh: true),
                    ),
                  ],
                ),
                Text('仓库: $_githubRepo · Web 端下载页: ${app.config.serverUrl}/downloads',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 6),
                if (_releaseNote != null)
                  Text(_releaseNote!, style: const TextStyle(fontSize: 12))
                else if (_latestRelease != null) ...[
                  Text('最新版本: ${_latestRelease!['tag_name'] ?? '-'}',
                      style: const TextStyle(fontWeight: FontWeight.w500)),
                  const SizedBox(height: 4),
                  for (final raw in ((_latestRelease!['assets'] as List?) ?? const []))
                    if (raw is Map<String, dynamic>)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(raw['name'] as String? ?? '', style: const TextStyle(fontSize: 12)),
                        subtitle: Text('${(((raw['size'] as num?) ?? 0) / (1024 * 1024)).toStringAsFixed(1)} MB',
                            style: const TextStyle(fontSize: 11)),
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
                ] else if (!_loadingRelease)
                  const Text('暂无可展示的 Release 资源', style: TextStyle(fontSize: 12)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (app.canOperate)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('AI 模型渠道 (LLM)', style: TextStyle(fontWeight: FontWeight.w600)),
                      if (app.isAdmin) TextButton.icon(onPressed: _addLLMDialog, icon: const Icon(Icons.add), label: const Text('添加')),
                    ],
                  ),
                  for (final p in _providers)
                    ListTile(
                      dense: true,
                      title: Text(p['name'] as String? ?? ''),
                      subtitle: Text('${p['provider_type']} · ${p['default_model']}'),
                      trailing: app.isAdmin
                          ? IconButton(
                              icon: const Icon(Icons.delete_outline, size: 18),
                              onPressed: () async {
                                await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/llm-providers/${p['id']}');
                                await _load();
                              },
                            )
                          : null,
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        if (app.isAdmin)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('MCP Server Tokens', style: TextStyle(fontWeight: FontWeight.w600)),
                      TextButton.icon(onPressed: _addMCPDialog, icon: const Icon(Icons.add), label: const Text('生成')),
                    ],
                  ),
                  for (final t in _mcpTokens)
                    ListTile(
                      dense: true,
                      title: Text('${t['name']} (${t['permission_level']})'),
                      subtitle: Text('前缀: ${t['token_prefix']}...'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                        onPressed: () async {
                          await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/mcp-tokens/${t['id']}');
                          await _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        const SizedBox(height: 12),
        if (app.canOperate)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('最近审计日志', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  for (final log in _auditLogs.take(15))
                    ListTile(
                      dense: true,
                      title: Text('[${log['source']}] ${log['action']} · ${log['actor_name']}'),
                      subtitle: Text('${log['command'] ?? ''} (${log['status']})'),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
