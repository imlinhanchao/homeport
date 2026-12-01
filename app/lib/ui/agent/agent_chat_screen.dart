import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../workspace/agent_sheet.dart';

class AgentChatScreen extends ConsumerStatefulWidget {
  const AgentChatScreen({super.key});

  @override
  ConsumerState<AgentChatScreen> createState() => _AgentChatScreenState();
}

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> {
  static const _starterPrompts = [
    '对比所有在线服务器的内存与磁盘使用率',
    '排查当前活跃告警并给出定位建议',
    '检查系统高负载和可疑监听端口',
  ];

  String _selectedServerId = '';
  final _inputCtrl = TextEditingController();
  final List<AgentChatItem> _items = [];
  List<Map<String, dynamic>> _conversations = [];
  List<Map<String, dynamic>> _providers = [];
  String _providerId = '';
  String _convId = '';
  String _safetyMode = 'smart';
  bool _streaming = false;

  @override
  void initState() {
    super.initState();
    _loadMeta();
  }

  Future<void> _loadMeta() async {
    final api = ref.read(appProvider.notifier).api;
    try {
      final convs = await api.request('GET', '/api/v1/agent/conversations') as List;
      final provs = await api.request('GET', '/api/v1/llm-providers') as List;
      final castProvs = provs.cast<Map<String, dynamic>>();
      final def = castProvs.where((p) => p['is_default'] == true).firstOrNull ?? castProvs.firstOrNull;
      if (!mounted) return;
      setState(() {
        _conversations = convs.cast<Map<String, dynamic>>();
        _providers = castProvs;
        if (_providerId.isEmpty && def != null) {
          _providerId = def['id'] as String? ?? '';
        }
      });
    } catch (_) {}
  }

  Future<void> _selectConv(String id) async {
    try {
      final data = await ref.read(appProvider.notifier).api.request('GET', '/api/v1/agent/conversations/$id') as Map<String, dynamic>;
      final conv = data['conversation'] as Map<String, dynamic>? ?? {};
      final msgs = (data['messages'] as List?) ?? [];
      final approvals = (data['pending_approvals'] as List?) ?? [];
      final mapped = <AgentChatItem>[];
      for (final m in msgs) {
        if (m is! Map<String, dynamic>) continue;
        final role = m['role'] as String? ?? '';
        if (role == 'user') {
          mapped.add(AgentChatItem(kind: 'user', text: m['content'] as String? ?? ''));
        } else if (role == 'assistant' && ((m['content'] as String?) ?? '').isNotEmpty) {
          mapped.add(AgentChatItem(kind: 'assistant', text: m['content'] as String? ?? ''));
        } else if (role == 'tool') {
          mapped.add(AgentChatItem(kind: 'tool', callId: m['tool_call_id'] as String?, toolName: 'tool_result', output: m['content'] as String? ?? ''));
        }
      }
      for (final ap in approvals) {
        if (ap is Map<String, dynamic>) {
          mapped.add(AgentChatItem(
            kind: 'approval',
            approval: ap,
            cmdCtrl: TextEditingController(text: ap['command'] as String? ?? ''),
          ));
        }
      }
      if (!mounted) return;
      setState(() {
        _convId = id;
        _selectedServerId = conv['server_id'] as String? ?? '';
        _safetyMode = conv['safety_mode'] as String? ?? 'smart';
        if ((conv['provider_id'] as String? ?? '').isNotEmpty) {
          _providerId = conv['provider_id'] as String;
        }
        _items
          ..clear()
          ..addAll(mapped);
      });
    } catch (_) {}
  }

  void _showHistorySheet() {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          ListTile(
            leading: const Icon(Icons.add_comment_outlined),
            title: const Text('新建运维对话', style: TextStyle(fontWeight: FontWeight.w600)),
            onTap: () {
              Navigator.pop(ctx);
              setState(() {
                _convId = '';
                _items.clear();
              });
            },
          ),
          const Divider(),
          for (final conv in _conversations)
            ListTile(
              selected: conv['id'] == _convId,
              leading: const Icon(Icons.chat_bubble_outline, size: 18),
              title: Text(conv['title'] as String? ?? 'New Session', maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.pop(ctx);
                _selectConv(conv['id'] as String);
              },
              trailing: IconButton(
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () async {
                  await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/agent/conversations/${conv['id']}');
                  if (_convId == conv['id']) {
                    setState(() {
                      _convId = '';
                      _items.clear();
                    });
                  }
                  await _loadMeta();
                  if (ctx.mounted) Navigator.pop(ctx);
                },
              ),
            ),
        ],
      ),
    );
  }

  Future<String> _ensureConv() async {
    if (_convId.isNotEmpty) return _convId;
    final c = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/agent/conversations', body: {
      'title': 'Global Ops',
      'server_id': _selectedServerId,
      'provider_id': _providerId,
      'safety_mode': _safetyMode,
    }) as Map<String, dynamic>;
    _convId = c['id'] as String;
    await _loadMeta();
    return _convId;
  }

  void _onEvent(String event, dynamic data) {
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
        if (idx >= 0) _items[idx].output = data['output'] as String?;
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
  }

  Future<void> _send([String? quick]) async {
    final txt = (quick ?? _inputCtrl.text).trim();
    if (txt.isEmpty || _streaming) return;
    if (quick == null) _inputCtrl.clear();
    setState(() {
      _items.add(AgentChatItem(kind: 'user', text: txt));
      _streaming = true;
    });
    try {
      final cid = await _ensureConv();
      await for (final ev in ref.read(appProvider.notifier).api.postSSE('/api/v1/agent/conversations/$cid/chat', {
        'message': txt,
        'server_id': _selectedServerId,
        'provider_id': _providerId,
        'safety_mode': _safetyMode,
      })) {
        _onEvent(ev.event, ev.data);
      }
      await _loadMeta();
    } catch (e) {
      _onEvent('error', {'message': e.toString()});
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
        _onEvent(ev.event, ev.data);
      }
    } catch (e) {
      _onEvent('error', {'message': e.toString()});
    } finally {
      if (mounted) setState(() => _streaming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final servers = ref.watch(appProvider).servers;
    final c = OpsColors.of(context);

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.bgSurface,
            border: Border(bottom: BorderSide(color: c.borderSubtle)),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: _showHistorySheet,
                icon: const Icon(Icons.history_rounded, size: 18),
                label: Text('历史 (${_conversations.length})'),
              ),
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedServerId,
                  isDense: true,
                  decoration: const InputDecoration(labelText: '目标主机', isDense: true),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('全局多机模式')),
                    ...servers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name, overflow: TextOverflow.ellipsis))),
                  ],
                  onChanged: (v) => setState(() => _selectedServerId = v ?? ''),
                ),
              ),
              SizedBox(
                width: 145,
                child: DropdownButtonFormField<String>(
                  initialValue: _safetyMode,
                  isDense: true,
                  decoration: const InputDecoration(labelText: '安全策略', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'smart', child: Text('智能分级')),
                    DropdownMenuItem(value: 'strict', child: Text('严格确认')),
                    DropdownMenuItem(value: 'auto', child: Text('全自动')),
                  ],
                  onChanged: (v) => setState(() => _safetyMode = v ?? 'smart'),
                ),
              ),
              if (_providers.isNotEmpty)
                SizedBox(
                  width: 190,
                  child: DropdownButtonFormField<String>(
                    initialValue: _providers.any((p) => p['id'] == _providerId) ? _providerId : null,
                    isDense: true,
                    decoration: const InputDecoration(labelText: '模型渠道', isDense: true),
                    items: _providers
                        .map((p) => DropdownMenuItem(
                              value: p['id'] as String,
                              child: Text(p['name'] as String? ?? '', overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) => setState(() => _providerId = v ?? ''),
                  ),
                ),
              IconButton(
                tooltip: '新建会话',
                onPressed: () => setState(() {
                  _convId = '';
                  _items.clear();
                }),
                icon: const Icon(Icons.add_comment_outlined),
              ),
            ],
          ),
        ),
        Expanded(
          child: _items.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
                          child: Icon(Icons.smart_toy_outlined, size: 32, color: c.accent),
                        ),
                        const SizedBox(height: 12),
                        Text('Server Master AI Ops Agent', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.textPrimary)),
                        const SizedBox(height: 6),
                        Text('支持跨 Linux / macOS / Windows 主机查询实时指标、读取日志并安全执行运维命令',
                            style: TextStyle(fontSize: 13, color: c.textSecondary), textAlign: TextAlign.center),
                        const SizedBox(height: 16),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: _starterPrompts
                              .map((q) => ActionChip(label: Text(q), onPressed: () => _send(q)))
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final item = _items[i];
                    if (item.kind == 'user') {
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10, left: 48),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(12)),
                          child: Text(item.text, style: TextStyle(fontSize: 14, color: c.textPrimary)),
                        ),
                      );
                    }
                    if (item.kind == 'assistant') {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(item.text, style: TextStyle(fontSize: 14, height: 1.5, color: c.textPrimary)),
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
                        padding: const EdgeInsets.all(14),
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
                                    style: TextStyle(color: c.warn, fontWeight: FontWeight.w600, fontSize: 14),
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
                            const SizedBox(height: 10),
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
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(10)),
                      child: Text(item.text, style: TextStyle(color: c.crit, fontSize: 13)),
                    );
                  },
                ),
        ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: c.bgSurface,
            border: Border(top: BorderSide(color: c.borderSubtle)),
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  decoration: const InputDecoration(hintText: '输入全集群或单机运维指令...'),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 10),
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
