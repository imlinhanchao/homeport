import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../workspace/agent_sheet.dart';

class AgentChatScreen extends ConsumerStatefulWidget {
  const AgentChatScreen({super.key});

  @override
  ConsumerState<AgentChatScreen> createState() => _AgentChatScreenState();
}

class _AgentChatScreenState extends ConsumerState<AgentChatScreen> {
  String _selectedServerId = '';
  final _inputCtrl = TextEditingController();
  final List<AgentChatItem> _items = [];
  String _convId = '';
  String _safetyMode = 'smart';
  bool _streaming = false;

  Future<String> _ensureConv() async {
    if (_convId.isNotEmpty) return _convId;
    final c = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/agent/conversations', body: {
      'title': 'Global Ops',
      'server_id': _selectedServerId,
      'safety_mode': _safetyMode,
    }) as Map<String, dynamic>;
    _convId = c['id'] as String;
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

  Future<void> _send() async {
    final txt = _inputCtrl.text.trim();
    if (txt.isEmpty || _streaming) return;
    _inputCtrl.clear();
    setState(() {
      _items.add(AgentChatItem(kind: 'user', text: txt));
      _streaming = true;
    });
    try {
      final cid = await _ensureConv();
      await for (final ev in ref.read(appProvider.notifier).api.postSSE('/api/v1/agent/conversations/$cid/chat', {
        'message': txt,
        'server_id': _selectedServerId,
        'safety_mode': _safetyMode,
      })) {
        _onEvent(ev.event, ev.data);
      }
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 210,
                child: DropdownButtonFormField<String>(
                  initialValue: _selectedServerId,
                  isDense: true,
                  decoration: const InputDecoration(labelText: '目标主机', isDense: true),
                  items: [
                    const DropdownMenuItem(value: '', child: Text('全局多机模式')),
                    ...servers.map((s) => DropdownMenuItem(value: s.id, child: Text(s.name))),
                  ],
                  onChanged: (v) => setState(() => _selectedServerId = v ?? ''),
                ),
              ),
              SizedBox(
                width: 150,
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
        const Divider(height: 1),
        Expanded(
          child: _items.isEmpty
              ? const Center(child: Text('向 Linux Agent 提问以分析主机状态、排查异常或生成执行运维命令'))
              : ListView.builder(
                  padding: const EdgeInsets.all(14),
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final item = _items[i];
                    if (item.kind == 'user') {
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10, left: 48),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(item.text),
                        ),
                      );
                    }
                    if (item.kind == 'assistant') {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(padding: const EdgeInsets.all(12), child: Text(item.text)),
                      );
                    }
                    if (item.kind == 'tool') {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('⚙ ${item.toolName} ${item.args ?? ''}', style: const TextStyle(fontSize: 12, color: Color(0xFF38BDF8))),
                              if ((item.output ?? '').isNotEmpty)
                                Text(item.output!, maxLines: 8, overflow: TextOverflow.ellipsis, style: const TextStyle(fontFamily: 'monospace', fontSize: 11)),
                            ],
                          ),
                        ),
                      );
                    }
                    if (item.kind == 'approval') {
                      return Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        color: Colors.amber.withValues(alpha: 0.08),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('⚠ 命令审批: ${item.approval?['risk_reason'] ?? ''}', style: const TextStyle(color: Colors.amber, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 6),
                              TextField(controller: item.cmdCtrl, enabled: !item.resolved, maxLines: 2, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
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
                                Text('状态: ${item.resolvedStatus}', style: const TextStyle(fontSize: 12, color: Colors.grey)),
                            ],
                          ),
                        ),
                      );
                    }
                    return Text(item.text, style: const TextStyle(color: Colors.redAccent));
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
                  decoration: const InputDecoration(hintText: '输入全集群或单机运维指令...', isDense: true),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _streaming ? null : _send,
                child: _streaming ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('发送'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
