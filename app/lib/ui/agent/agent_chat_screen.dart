import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../settings/settings_subpages.dart';
import '../shared/lightweight_markdown.dart';
import '../shared/ops_widgets.dart';
import '../workspace/agent_sheet.dart';

class AgentChatScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenAlerts;
  final void Function(String serverId)? onOpenTerminal;

  const AgentChatScreen({
    super.key,
    this.onOpenSettings,
    this.onOpenAlerts,
    this.onOpenTerminal,
  });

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
  final _scrollCtrl = ScrollController();
  final List<AgentChatItem> _items = [];
  List<Map<String, dynamic>> _conversations = [];
  List<Map<String, dynamic>> _providers = [];
  String _providerId = '';
  String _convId = '';
  String _convTitle = 'AI 运维助手';
  String _safetyMode = 'smart';
  bool _streaming = false;

  @override
  void initState() {
    super.initState();
    _loadMeta();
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

  Future<void> _loadMeta() async {
    final ops = ref.read(appProvider.notifier).ops;
    try {
      final convs = await ops.listConversations();
      final provs = await ops.listLlmProviders();
      final def = provs.where((p) => p['is_default'] == true).firstOrNull ?? provs.firstOrNull;
      if (!mounted) return;
      setState(() {
        _conversations = convs;
        _providers = provs;
        if (_providerId.isEmpty && def != null) {
          _providerId = def['id'] as String? ?? '';
        }
      });
    } catch (_) {}
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<void> _selectConv(String id) async {
    try {
      final data = await ref.read(appProvider.notifier).ops.getConversation(id);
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
        _convTitle = (conv['title'] as String? ?? '').isNotEmpty ? conv['title'] as String : '历史会话';
        _selectedServerId = conv['server_id'] as String? ?? '';
        _safetyMode = conv['safety_mode'] as String? ?? 'smart';
        if ((conv['provider_id'] as String? ?? '').isNotEmpty) {
          _providerId = conv['provider_id'] as String;
        }
        _items
          ..clear()
          ..addAll(mapped);
      });
      _scrollBottom();
    } catch (_) {}
  }

  void _newSession() {
    setState(() {
      _convId = '';
      _convTitle = 'AI 运维助手';
      _items.clear();
    });
  }

  void _showHistorySheet() {
    final c = OpsColors.of(context);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.72),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            children: [
              Row(
                children: [
                  const Expanded(child: Text('对话历史', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
                  TextButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _newSession();
                    },
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('新对话'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_conversations.isEmpty)
                const OpsEmptyState(
                  icon: Icons.chat_bubble_outline_rounded,
                  title: '暂无历史对话',
                  subtitle: '发出第一条运维提问后会自动归档到此。',
                )
              else
                MobileGroupedSection(
                  children: [
                    for (final conv in _conversations)
                      MobileGroupedRow(
                        icon: Icons.chat_bubble_outline_rounded,
                        iconColor: conv['id'] == _convId ? c.brand : c.textSecondary,
                        title: conv['title'] as String? ?? 'New Session',
                        subtitle: conv['id'] == _convId ? '当前会话' : null,
                        trailing: IconButton(
                          icon: Icon(Icons.delete_outline_rounded, size: 18, color: c.crit),
                          onPressed: () async {
                            await ref.read(appProvider.notifier).ops.deleteConversation(conv['id'] as String);
                            if (_convId == conv['id']) {
                              _newSession();
                            }
                            await _loadMeta();
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          _selectConv(conv['id'] as String);
                        },
                      ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickServer() async {
    final servers = ref.read(appProvider).servers;
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '选择目标主机范围',
      currentValue: _selectedServerId,
      options: [
        const MobilePickerOption(value: '', label: '全局多机模式', subtitle: '跨所有在线节点对比与排查'),
        for (final s in servers)
          MobilePickerOption(
            value: s.id,
            label: s.name,
            subtitle: '${s.host}:${s.port}',
          ),
      ],
    );
    if (picked != null) setState(() => _selectedServerId = picked);
  }

  Future<void> _pickSafety() async {
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '命令执行安全策略',
      currentValue: _safetyMode,
      options: const [
        MobilePickerOption(value: 'smart', label: '智能分级', subtitle: '只读命令自动执行，高危操作需人工审批'),
        MobilePickerOption(value: 'strict', label: '严格确认', subtitle: '每次执行远程命令均需确认'),
        MobilePickerOption(value: 'auto', label: '全自动', subtitle: '自动放行所有操作命令'),
      ],
    );
    if (picked != null) setState(() => _safetyMode = picked);
  }

  Future<void> _pickProvider() async {
    if (_providers.isEmpty) return;
    final picked = await showMobilePickerSheet<String>(
      context: context,
      title: '选择 AI 模型渠道',
      currentValue: _providerId,
      options: [
        for (final p in _providers)
          MobilePickerOption(
            value: p['id'] as String,
            label: p['name'] as String? ?? '',
            subtitle: '${p['provider_type']} · ${p['default_model']}',
          ),
      ],
    );
    if (picked != null) setState(() => _providerId = picked);
  }

  Future<String> _ensureConv() async {
    if (_convId.isNotEmpty) return _convId;
    final c = await ref.read(appProvider.notifier).ops.createConversation({
      'title': 'Global Ops',
      'server_id': _selectedServerId,
      'provider_id': _providerId,
      'safety_mode': _safetyMode,
    });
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
      await for (final ev in ref.read(appProvider.notifier).ops.resolveApprovalSSE(id, {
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
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);
    final serverName = _selectedServerId.isEmpty
        ? '全局多机'
        : (app.servers.where((s) => s.id == _selectedServerId).firstOrNull?.name ?? '指定主机');
    final safetyLabel = switch (_safetyMode) {
      'strict' => '严格确认',
      'auto' => '全自动',
      _ => '智能分级',
    };
    final provName = _providers.where((p) => p['id'] == _providerId).firstOrNull?['name'] as String? ?? '默认模型';

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: '对话历史',
          onPressed: _showHistorySheet,
          icon: Badge(
            isLabelVisible: _conversations.isNotEmpty,
            label: Text('${_conversations.length}'),
            child: const Icon(Icons.history_rounded),
          ),
        ),
        centerTitle: true,
        title: Text(_convTitle, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: '新建对话',
            onPressed: _newSession,
            icon: const Icon(Icons.add_comment_outlined),
          ),
          if (widget.onOpenSettings != null) ...[
            const SizedBox(width: 2),
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: MobileAvatarButton(
                username: app.user?.username ?? '',
                onTap: widget.onOpenSettings!,
              ),
            ),
          ] else if (app.isStandalone && widget.onOpenAlerts != null) ...[
            IconButton(
              tooltip: '告警中心',
              onPressed: widget.onOpenAlerts,
              icon: Badge(
                isLabelVisible: app.activeAlerts.isNotEmpty,
                label: Text('${app.activeAlerts.length}'),
                child: const Icon(Icons.notifications_outlined),
              ),
            ),
            const SizedBox(width: 6),
          ] else
            const SizedBox(width: 6),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _items.isEmpty
                ? ListView(
                    padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
                    children: [
                      Center(
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: c.brandSoft, shape: BoxShape.circle),
                          child: Icon(Icons.auto_awesome_rounded, size: 32, color: c.brand),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Homeport AI 运维助手',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.textPrimary),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '跨 Linux / macOS / Windows 节点查询指标、定位异常日志并安全执行运维命令',
                        style: TextStyle(fontSize: 13.5, color: c.textSecondary),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 22),
                      if (_providers.isEmpty) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: c.warnSoft, borderRadius: BorderRadius.circular(14)),
                          child: Row(
                            children: [
                              Icon(Icons.memory_rounded, color: c.warn, size: 20),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text('尚未配置 AI 模型渠道，添加后即可在单机模式直连诊断。',
                                    style: TextStyle(fontSize: 13, color: c.warn)),
                              ),
                              TextButton(
                                onPressed: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(builder: (_) => const LlmProvidersScreen()),
                                  );
                                  await _loadMeta();
                                },
                                child: const Text('去配置'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      for (final q in _starterPrompts) ...[
                        Material(
                          color: c.bgSurface,
                          borderRadius: BorderRadius.circular(14),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => _send(q),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                              child: Row(
                                children: [
                                  Expanded(child: Text(q, style: TextStyle(fontSize: 14, color: c.textPrimary))),
                                  const SizedBox(width: 8),
                                  Icon(Icons.north_east_rounded, size: 17, color: c.brand),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  )
                : ListView.builder(
                    controller: _scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    itemCount: _items.length,
                    itemBuilder: (_, i) => _buildMessage(context, _items[i], c),
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
            decoration: BoxDecoration(
              color: c.bgSurface,
              border: Border(top: BorderSide(color: c.borderSubtle.withValues(alpha: 0.7))),
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 30,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        _ContextChip(icon: Icons.dns_outlined, label: '主机: $serverName', onTap: _pickServer),
                        const SizedBox(width: 8),
                        _ContextChip(icon: Icons.shield_outlined, label: '策略: $safetyLabel', onTap: _pickSafety),
                        if (_providers.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          _ContextChip(icon: Icons.memory_rounded, label: provName, onTap: _pickProvider),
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
                            hintText: '输入全集群或单机运维指令...',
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
                        width: 44,
                        height: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(padding: EdgeInsets.zero, shape: const CircleBorder()),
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
      ),
    );
  }

  Widget _buildMessage(BuildContext context, AgentChatItem item, OpsColors c) {
    if (item.kind == 'user') {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 14, left: 48),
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
              onInsertCode: (_selectedServerId.isNotEmpty && widget.onOpenTerminal != null)
                  ? (code) {
                      Clipboard.setData(ClipboardData(text: code));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('已复制命令并打开主机终端')),
                      );
                      widget.onOpenTerminal!(_selectedServerId);
                    }
                  : null,
              insertLabel: '打开终端',
            ),
          ],
        ),
      );
    }
    if (item.kind == 'tool') {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(12)),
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
                  decoration: BoxDecoration(color: c.bgElevated, borderRadius: BorderRadius.circular(8)),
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
                  Expanded(child: OutlinedButton(onPressed: () => _resolve(item, 'reject'), child: const Text('拒绝'))),
                  const SizedBox(width: 10),
                  Expanded(child: FilledButton(onPressed: () => _resolve(item, 'approve'), child: const Text('批准执行'))),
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
      decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(12)),
      child: Text(item.text, style: TextStyle(color: c.crit, fontSize: 13)),
    );
  }
}

class _ContextChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ContextChip({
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
