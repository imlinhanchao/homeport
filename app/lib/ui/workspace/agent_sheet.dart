import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';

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
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  final List<AgentChatItem> _items = [];
  String _conversationId = '';
  String _safetyMode = 'smart';
  bool _streaming = false;

  List<String> _extractCodeBlocks(String txt) {
    final reg = RegExp(r'```(?:bash|sh|shell)?\n([\s\S]*?)```');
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

  Future<void> _send() async {
    final txt = _inputCtrl.text.trim();
    if (txt.isEmpty || _streaming) return;
    _inputCtrl.clear();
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              const Icon(Icons.smart_toy, size: 18, color: Color(0xFF38BDF8)),
              const SizedBox(width: 8),
              const Text('Linux AI 助手', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              DropdownButton<String>(
                value: _safetyMode,
                isDense: true,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'smart', child: Text('智能分级', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'strict', child: Text('严格确认', style: TextStyle(fontSize: 12))),
                  DropdownMenuItem(value: 'auto', child: Text('全自动', style: TextStyle(fontSize: 12))),
                ],
                onChanged: (v) => setState(() => _safetyMode = v ?? 'smart'),
              ),
              IconButton(
                icon: const Icon(Icons.add_comment_outlined, size: 18),
                tooltip: '新对话',
                onPressed: () => setState(() {
                  _conversationId = '';
                  _items.clear();
                }),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.all(12),
            itemCount: _items.length,
            itemBuilder: (_, i) {
              final item = _items[i];
              if (item.kind == 'user') {
                return Align(
                  alignment: Alignment.centerRight,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8, left: 32),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(item.text, style: const TextStyle(fontSize: 13)),
                  ),
                );
              }
              if (item.kind == 'assistant') {
                final blocks = _extractCodeBlocks(item.text);
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item.text, style: const TextStyle(fontSize: 13)),
                        for (final cmd in blocks)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Align(
                              alignment: Alignment.centerRight,
                              child: FilledButton.tonalIcon(
                                onPressed: () => widget.onInsertCommand(cmd),
                                icon: const Icon(Icons.input, size: 14),
                                label: const Text('填入终端', style: TextStyle(fontSize: 11)),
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
                  margin: const EdgeInsets.only(bottom: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('⚙ ${item.toolName} ${item.args ?? ''}', style: const TextStyle(fontSize: 11, color: Color(0xFF38BDF8))),
                        if ((item.output ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(item.output!, maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                          ),
                      ],
                    ),
                  ),
                );
              }
              if (item.kind == 'approval') {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: Colors.amber.withValues(alpha: 0.08),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('⚠ 确认执行命令: ${item.approval?['risk_reason'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.amber, fontWeight: FontWeight.bold)),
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
                          Text('已处理: ${item.resolvedStatus}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
                      ],
                    ),
                  ),
                );
              }
              return Text(item.text, style: const TextStyle(color: Colors.redAccent, fontSize: 12));
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _inputCtrl,
                  decoration: const InputDecoration(hintText: '输入排查需求或命令意图...', isDense: true),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _streaming ? null : _send,
                child: _streaming ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('发送'),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
