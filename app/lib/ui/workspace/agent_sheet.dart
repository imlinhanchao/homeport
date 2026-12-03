import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../settings/settings_subpages.dart';
import '../shared/lightweight_markdown.dart';
import '../shared/ops_widgets.dart';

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

Future<void> showCompanionAgentSheet({
  required BuildContext context,
  required String serverId,
  String? terminalSessionId,
  String? initialPrompt,
  void Function(String cmd)? onInsertCommand,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      final mq = MediaQuery.of(ctx);
      final kb = mq.viewInsets.bottom;
      final availableHeight = (mq.size.height - mq.padding.top - kb).clamp(240.0, mq.size.height);
      final sheetHeight = kb > 0
          ? availableHeight
          : (mq.size.height * 0.85).clamp(240.0, availableHeight);
      return AnimatedPadding(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(bottom: kb),
        child: MediaQuery.removePadding(
          context: ctx,
          removeBottom: kb > 0,
          child: SizedBox(
            height: sheetHeight,
            child: CompanionAgentPanel(
              serverId: serverId,
              terminalSessionId: terminalSessionId,
              initialPrompt: initialPrompt,
              onInsertCommand: onInsertCommand ?? (_) {},
            ),
          ),
        ),
      );
    },
  );
}

class CompanionAgentPanel extends ConsumerStatefulWidget {
  final String serverId;
  final String? terminalSessionId;
  final String? initialPrompt;
  final void Function(String cmd) onInsertCommand;

  const CompanionAgentPanel({
    super.key,
    required this.serverId,
    this.terminalSessionId,
    this.initialPrompt,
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
    final initial = widget.initialPrompt?.trim() ?? '';
    if (initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _send(initial);
      });
    }
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    for (final it in _items) {
      it.cmdCtrl?.dispose();
    }
    super.dispose();
  }

  Future<void> _loadProviders() async {
    try {
      final list = await ref.read(appProvider.notifier).ops.listLlmProviders();
      if (!mounted) return;
      final def = list.where((p) => p['is_default'] == true).firstOrNull ?? list.firstOrNull;
      setState(() {
        _providers = list;
        if (_selectedProviderId.isEmpty && def != null) {
          _selectedProviderId = def['id'] as String? ?? '';
        }
      });
    } catch (_) {}
  }

  List<String> _starterPromptsForServer() {
    final srv = ref.read(appProvider).servers.where((s) => s.id == widget.serverId).firstOrNull;
    final os = srv?.osType.toLowerCase() == 'windows' || (srv?.osInfo.toLowerCase().contains('windows') ?? false)
        ? 'windows'
        : (srv?.osType.toLowerCase() == 'darwin' || (srv?.osInfo.toLowerCase().contains('macos') ?? false) ? 'darwin' : 'linux');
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

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<String> _ensureConv() async {
    if (_conversationId.isNotEmpty) return _conversationId;
    final conv = await ref.read(appProvider.notifier).ops.createConversation({
      'title': 'App Assistant',
      'server_id': widget.serverId,
      'provider_id': _selectedProviderId,
      'safety_mode': _safetyMode,
    });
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
      await for (final ev in ref.read(appProvider.notifier).ops.chatSSE(cid, {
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
      await for (final ev in ref.read(appProvider.notifier).ops.resolveApprovalSSE(id, {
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

  Future<void> _pickSafety() async {
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '命令执行安全策略',
      currentValue: _safetyMode,
      options: const [
        MobilePickerOption(value: 'smart', label: '智能分级', subtitle: '只读命令自动跑，高危写入前审批'),
        MobilePickerOption(value: 'strict', label: '严格确认', subtitle: '所有 shell 执行前均需手动确认'),
        MobilePickerOption(value: 'auto', label: '全自动', subtitle: '信任模式下直接执行命令'),
      ],
    );
    if (picked != null) setState(() => _safetyMode = picked);
  }

  Future<void> _pickProvider() async {
    if (_providers.isEmpty) return;
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '选择 AI 模型渠道',
      currentValue: _selectedProviderId,
      options: [
        for (final p in _providers)
          MobilePickerOption(
            value: p['id'] as String,
            label: p['name'] as String? ?? '',
            subtitle: '${p['provider_type']} · ${p['default_model']}',
          ),
      ],
    );
    if (picked != null) setState(() => _selectedProviderId = picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final safetyLabel = switch (_safetyMode) {
      'strict' => '严格确认',
      'auto' => '全自动',
      _ => '智能分级',
    };
    final provName = _providers.where((p) => p['id'] == _selectedProviderId).firstOrNull?['name'] as String? ?? '默认渠道';

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 8),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 19, color: c.brand),
              const SizedBox(width: 8),
              Expanded(
                child: Text('终端 AI 伴随助手', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: c.textPrimary)),
              ),
              IconButton(
                icon: const Icon(Icons.add_comment_outlined, size: 20),
                tooltip: '新对话',
                onPressed: () => setState(() {
                  _conversationId = '';
                  _items.clear();
                }),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: _items.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    const SizedBox(height: 12),
                    Center(
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
                        child: Icon(Icons.auto_awesome_outlined, size: 28, color: c.brand),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '已注入当前主机与终端现场上下文',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    if (_providers.isEmpty) ...[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(12)),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('请先配置 AI 模型渠道', style: TextStyle(fontSize: 13, color: c.warn)),
                            ),
                            TextButton(
                              onPressed: () async {
                                await Navigator.of(context).push(
                                  MaterialPageRoute(builder: (_) => const LlmProvidersScreen()),
                                );
                                await _loadProviders();
                              },
                              child: const Text('去配置'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    for (final q in _starterPromptsForServer()) ...[
                      Material(
                        color: c.bgElevated,
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => _send(q),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                            child: Row(
                              children: [
                                Expanded(child: Text(q, style: TextStyle(fontSize: 13.5, color: c.textPrimary))),
                                Icon(Icons.north_east_rounded, size: 16, color: c.brand),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ],
                )
              : ListView.builder(
                  controller: _scrollCtrl,
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  itemCount: _items.length,
                  itemBuilder: (_, i) => _buildChatItem(context, _items[i], c),
                ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: c.bgSurface,
              border: Border(top: BorderSide(color: c.borderSubtle.withValues(alpha: 0.7))),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 30,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      _ContextPill(
                        icon: Icons.shield_outlined,
                        label: '策略: $safetyLabel',
                        onTap: _pickSafety,
                      ),
                      if (_providers.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        _ContextPill(
                          icon: Icons.memory_rounded,
                          label: provName,
                          onTap: _pickProvider,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _inputCtrl,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        decoration: InputDecoration(
                          hintText: '输入排障需求或命令意图...',
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(22),
                            borderSide: BorderSide(color: c.brand, width: 1.5),
                          ),
                        ),
                        onSubmitted: (_) => _send(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 42,
                      height: 42,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.zero,
                          shape: const CircleBorder(),
                        ),
                        onPressed: _streaming ? null : () => _send(),
                        child: _streaming
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.arrow_upward_rounded, size: 20),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChatItem(BuildContext context, AgentChatItem item, OpsColors c) {
    if (item.kind == 'user') {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14, left: 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(18)),
          child: Text(item.text, style: TextStyle(fontSize: 14.5, height: 1.45, color: c.textPrimary)),
        ),
      );
    }
    if (item.kind == 'assistant') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome_rounded, size: 14, color: c.brand),
                const SizedBox(width: 6),
                Text('Homeport AI', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textMuted)),
              ],
            ),
            const SizedBox(height: 6),
            LightweightMarkdown(
              data: item.text,
              onInsertCode: widget.onInsertCommand,
              insertLabel: '填入终端',
            ),
          ],
        ),
      );
    }
    if (item.kind == 'tool') {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(color: c.bgElevated, borderRadius: BorderRadius.circular(12)),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
            dense: true,
            leading: Icon(Icons.build_circle_outlined, size: 17, color: c.brand),
            title: Text(item.toolName ?? 'tool', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary)),
            subtitle: (item.args ?? '').isNotEmpty
                ? Text(item.args!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.textMuted))
                : null,
            children: [
              if ((item.output ?? '').isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(8)),
                  child: SelectableText(item.output!, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                ),
            ],
          ),
        ),
      );
    }
    if (item.kind == 'approval') {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.warnSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: c.warn.withValues(alpha: 0.45)),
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
                    style: TextStyle(color: c.warn, fontWeight: FontWeight.w700, fontSize: 13.5),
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
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => _resolve(item, 'reject'),
                      child: const Text('拒绝'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton(
                      onPressed: () => _resolve(item, 'approve'),
                      child: const Text('批准执行'),
                    ),
                  ),
                ],
              )
            else
              Text('处理结果: ${item.resolvedStatus}', style: TextStyle(fontSize: 12, color: c.textMuted)),
          ],
        ),
      );
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(12)),
      child: Text(item.text, style: TextStyle(color: c.crit, fontSize: 13)),
    );
  }
}

class _ContextPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ContextPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Material(
      color: c.bgElevated,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13.5, color: c.brand),
              const SizedBox(width: 5),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textSecondary)),
              const SizedBox(width: 2),
              Icon(Icons.keyboard_arrow_down_rounded, size: 14, color: c.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}
