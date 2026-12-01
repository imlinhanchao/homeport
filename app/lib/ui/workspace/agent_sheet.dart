import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';

class AgentChatItem {
  final String kind; // user, assistant, tool, approval, error
  String text;
  final String? callId;
  final String? toolName;
  final String? args;
  String? output;
  final Map<String, dynamic>? approval;
  final TextEditingController? cmdCtrl;
  bool resolved;
  String resolvedStatus;

  AgentChatItem({
    required this.kind,
    this.text = '',
    this.callId,
    this.toolName,
    this.args,
    this.output,
    this.approval,
    this.cmdCtrl,
    this.resolved = false,
    this.resolvedStatus = '',
  });
}

class CompanionAgentPanel extends ConsumerStatefulWidget {
  final String serverId;
  final String? terminalSessionId;
  final void Function(String cmd) onInsertCommand;

  const CompanionAgentPanel({
    super.key,
    required this.serverId,
    this.terminalSessionId,
    required this.onInsertCommand,
  });

  @override
  ConsumerState<CompanionAgentPanel> createState() => _CompanionAgentPanelState();
}

class _CompanionAgentPanelState extends ConsumerState<CompanionAgentPanel> {
  static const _starterPrompts = [
    '检查系统 CPU / 内存占用最高的进程',
    '检查磁盘与 inode 使用情况',
    '排查最近异常的 systemd 服务',
  ];

  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<AgentChatItem> _items = [];
  List<Map<String, dynamic>> _providers = [];
  String _selectedProviderId = '';
  String _conversationId = '';
  String _safetyMode = 'smart';
  bool _streaming = false;

  @override
  void initState() {
    super.initState();
    _loadProviders();
  }

  Future<void> _loadProviders() async {
    try {
      final list = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/llm-providers') as List;
      final cast = list.cast<Map<String, dynamic>>();
      if (!mounted) return;
      final def = cast.where((p) => p['is_default'] == true).firstOrNull ?? cast.firstOrNull;
      setState(() {
        _providers = cast;
        if (_selectedProviderId.isEmpty && def != null) {
          _selectedProviderId = def['id'] as String? ?? '';
        }
      });
    } catch (_) {}
  }

  List<String> _starterPromptsForServer() {
    final srv = ref.read(appProvider).servers.where((s) => s.id == widget.serverId).firstOrNull;
    final os = detectServerOS(srv);
    if (os == 'windows') {
      return const [
        '查看占用内存/CPU 最高的 Top 15 进程',
        '检查磁盘驱动器空间与已停止的自启动服务',
        '排查当前 TCP 监听端口',
      ];
    }
    if (os == 'darwin') {
      return const [
        '检查 macOS 内存压力 (vm_stat) 与高占用进程',
        '检查 APFS 磁盘空间与 TCP 监听端口',
        '查看 launchctl 运行中的服务状态',
      ];
    }
    return _starterPrompts;
  }

  List<String> _extractCodeBlocks(String txt) {
    final reg = RegExp(r'```(?:bash|sh|shell|zsh|powershell|pwsh|ps1|cmd|bat)?\r?\n([\s\S]*?)```', caseSensitive: false);
    return reg.allMatches(txt).map((m) => (m.group(1) ?? '').trim()).where((e) => e.isNotEmpty).toList();
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<String> _ensureConv() async {
    if (_conversationId.isNotEmpty) return _conversationId;
    final conv = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/agent/conversations', body: {
      'title': 'App Assistant',
      'server_id': widget.serverId,
      'provider_id': _selectedProviderId,
      'safety_mode': _safetyMode,
    }) as Map<String, dynamic>;
    _conversationId = conv['id'] as String;
    return _conversationId;
  }

  void _handleEvent(String event, dynamic data) {
    if (!mounted) return;
    setState(() {
      if (event == 'delta') {
        final txt = (data is Map ? data['text'] : '') as String? ?? '';
        if (_items.isNotEmpty && _items.last.kind == 'assistant') {
          _items.last.text += txt;
        } else {
          _items.add(AgentChatItem(kind: 'assistant', text: txt));
        }
      } else if (event == 'tool_call' && data is Map) {
        _items.add(AgentChatItem(
          kind: 'tool',
          callId: data['call_id'] as String?,
          toolName: data['tool'] as String?,
          args: data['arguments'] as String?,
          output: '',
        ));
      } else if (event == 'tool_result' && data is Map) {
        final cid = data['call_id'] as String?;
        final idx = _items.lastIndexWhere((e) => e.kind == 'tool' && e.callId == cid);
        if (idx >= 0) {
          _items[idx].output = data['output'] as String?;
        } else {
          _items.add(AgentChatItem(kind: 'tool', callId: cid, toolName: data['tool'] as String?, output: data['output'] as String?));
        }
      } else if (event == 'approval_required' && data is Map<String, dynamic>) {
        _items.add(AgentChatItem(
          kind: 'approval',
          approval: data,
          cmdCtrl: TextEditingController(text: data['command'] as String? ?? ''),
        ));
      } else if (event == 'error') {
        _items.add(AgentChatItem(kind: 'error', text: (data is Map ? data['message'] : '$data').toString()));
      }
    });
    _scrollBottom();
  }

  Future<void> _send([String? quick]) async {
    final txt = (quick ?? _inputCtrl.text).trim();
    if (txt.isEmpty || _streaming) return;
    if (quick == null) _inputCtrl.clear();
    setState(() {
      _items.add(AgentChatItem(kind: 'user', text: txt));
      _streaming = true;
    });
    _scrollBottom();
    try {
      final cid = await _ensureConv();
      await for (final ev in ref.read(appProvider.notifier).api.postSSE('/api/v1/agent/conversations/$cid/chat', {
        'message': txt,
        'server_id': widget.serverId,
        'provider_id': _selectedProviderId,
        'safety_mode': _safetyMode,
        'terminal_session_id': widget.terminalSessionId ?? '',
      })) {
        _handleEvent(ev.event, ev.data);
      }
    } catch (e) {
      _handleEvent('error', {'message': e.toString()});
    } finally {
      if (mounted) setState(() => _streaming = false);
    }
  }

  Future<void> _resolve(AgentChatItem item, String action) async {
    if (_streaming || item.approval == null) return;
    setState(() {
      item.resolved = true;
      item.resolvedStatus = action;
      _streaming = true;
    });
    try {
      final id = item.approval!['id'] as String;
      await for (final ev in ref.read(appProvider.notifier).api.postSSE('/api/v1/agent/approvals/$id', {
        'action': action,
        'modified_command': item.cmdCtrl?.text ?? '',
      })) {
        _handleEvent(ev.event, ev.data);
      }
    } catch (e) {
      _handleEvent('error', {'message': e.toString()});
    } finally {
      if (mounted) setState(() => _streaming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Column(
            children: [
              Row(
                children: [
                  Icon(Icons.smart_toy_outlined, size: 19, color: c.accent),
                  const SizedBox(width: 8),
                  Text('AI 运维助手', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: c.textPrimary)),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(Icons.add_comment_outlined, size: 19),
                    tooltip: '新对话',
                    onPressed: () => setState(() {
                      _conversationId = '';
                      _items.clear();
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _safetyMode,
                      isDense: true,
                      decoration: const InputDecoration(labelText: '安全策略', isDense: true),
                      items: const [
                        DropdownMenuItem(value: 'smart', child: Text('智能分级', style: TextStyle(fontSize: 13))),
                        DropdownMenuItem(value: 'strict', child: Text('严格确认', style: TextStyle(fontSize: 13))),
                        DropdownMenuItem(value: 'auto', child: Text('全自动', style: TextStyle(fontSize: 13))),
                      ],
                      onChanged: (v) => setState(() => _safetyMode = v ?? 'smart'),
                    ),
                  ),
                  if (_providers.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: _providers.any((p) => p['id'] == _selectedProviderId) ? _selectedProviderId : null,
                        isDense: true,
                        decoration: const InputDecoration(labelText: '模型渠道', isDense: true),
                        items: _providers
                            .map((p) => DropdownMenuItem(
                                  value: p['id'] as String,
                                  child: Text(p['name'] as String? ?? '', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() => _selectedProviderId = v ?? ''),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.auto_awesome_outlined, size: 30, color: c.accent),
                        const SizedBox(height: 8),
                        Text('已注入主机与终端现场上下文', style: TextStyle(fontWeight: FontWeight.w600, color: c.textPrimary)),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          alignment: WrapAlignment.center,
                          children: _starterPromptsForServer()
                              .map((q) => ActionChip(label: Text(q, style: const TextStyle(fontSize: 12)), onPressed: () => _send(q)))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.all(12),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final item = _items[i];
                    if (item.kind == 'user') {
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10, left: 32),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: c.accentSoft,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(item.text, style: TextStyle(fontSize: 14, color: c.textPrimary)),
                        ),
                      );
                    }
                    if (item.kind == 'assistant') {
                      final blocks = _extractCodeBlocks(item.text);
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(item.text, style: TextStyle(fontSize: 14, height: 1.45, color: c.textPrimary)),
                              for (final cmd in blocks)
                                Padding(
                                  padding: const EdgeInsets.only(top: 8),
                                  child: Align(
                                    alignment: Alignment.centerRight,
                                    child: FilledButton.tonalIcon(
                                      onPressed: () => widget.onInsertCommand(cmd),
                                      icon: const Icon(Icons.input_rounded, size: 15),
                                      label: const Text('填入终端', style: TextStyle(fontSize: 12)),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    }
                    if (item.kind == 'tool') {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ExpansionTile(
                          tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                          leading: Icon(Icons.build_circle_outlined, size: 18, color: c.accent),
                          title: Text(item.toolName ?? 'tool', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accent)),
                          subtitle: (item.args ?? '').isNotEmpty
                              ? Text(item.args!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.textMuted))
                              : null,
                          children: [
                            if ((item.output ?? '').isNotEmpty)
                              Container(
                                width: double.infinity,
                                margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(color: c.bgElevated, borderRadius: BorderRadius.circular(8)),
                                child: SelectableText(item.output!, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                              ),
                          ],
                        ),
                      );
                    }
                    if (item.kind == 'approval') {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: c.warnSoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: c.warn.withValues(alpha: 0.5)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(Icons.warning_amber_rounded, size: 18, color: c.warn),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '命令审批: ${item.approval?['risk_reason'] ?? ''}',
                                    style: TextStyle(color: c.warn, fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            TextField(
                              controller: item.cmdCtrl,
                              enabled: !item.resolved,
                              maxLines: 2,
                              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                            ),
                            const SizedBox(height: 8),
                            if (!item.resolved)
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  TextButton(onPressed: () => _resolve(item, 'reject'), child: const Text('拒绝')),
                                  const SizedBox(width: 8),
                                  FilledButton(onPressed: () => _resolve(item, 'approve'), child: const Text('批准执行')),
                                ],
                              )
                            else
                              Text('状态: ${item.resolvedStatus}', style: TextStyle(fontSize: 12, color: c.textMuted)),
                          ],
                        ),
                      );
                    }
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(8)),
                      child: Text(item.text, style: TextStyle(color: c.crit, fontSize: 13)),
                    );
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  decoration: const InputDecoration(hintText: '输入排障需求或命令意图...'),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _streaming ? null : () => _send(),
                child: _streaming
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('发送'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
