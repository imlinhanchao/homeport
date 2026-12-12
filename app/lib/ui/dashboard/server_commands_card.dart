import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

/// Server-scoped quick command library shown on the server detail page.
class ServerCommandsCard extends ConsumerStatefulWidget {
  final ServerItem server;
  final bool canOperate;

  const ServerCommandsCard({
    super.key,
    required this.server,
    required this.canOperate,
  });

  @override
  ConsumerState<ServerCommandsCard> createState() => _ServerCommandsCardState();
}

class _ServerCommandsCardState extends ConsumerState<ServerCommandsCard> {
  List<ServerCommand> _commands = const [];
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant ServerCommandsCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    try {
      final list = await ref
          .read(appProvider.notifier)
          .ops
          .listServerCommands(widget.server.id);
      if (!mounted) return;
      setState(() {
        _commands = list;
        _error = '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([ServerCommand? existing]) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: OpsColors.of(context).bgSurface,
      builder: (_) => _CommandEditorSheet(
        server: widget.server,
        existing: existing,
      ),
    );
    if (changed == true) await _load();
  }

  Future<void> _confirmDelete(ServerCommand command) async {
    final c = OpsColors.of(context);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('删除运维指令',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确定删除「${command.name}」？此操作不可撤销。',
                  style: TextStyle(fontSize: 14, color: c.textSecondary)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                      child: OutlinedButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                          backgroundColor: c.crit,
                          foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true) return;
    try {
      await ref
          .read(appProvider.notifier)
          .ops
          .deleteServerCommand(widget.server.id, command.id);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已删除运维指令')));
      }
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('删除失败: $e')));
      }
    }
  }

  void _run(ServerCommand command) {
    HapticFeedback.lightImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: OpsColors.of(context).bgSurface,
      builder: (_) => _CommandRunSheet(
        serverId: widget.server.id,
        command: command,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return OpsSectionCard(
      title: '常用运维指令',
      subtitle: '手动添加，点击即可执行并查看输出',
      trailing: widget.canOperate
          ? IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: c.brandSoft,
                foregroundColor: c.brand,
                minimumSize: const Size(36, 36),
              ),
              tooltip: '添加运维指令',
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add_rounded, size: 20),
            )
          : null,
      child: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 18),
              child: Center(
                  child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2))),
            )
          : _error.isNotEmpty
              ? Row(
                  children: [
                    Icon(Icons.error_outline_rounded, size: 18, color: c.crit),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text('指令加载失败: $_error',
                          style:
                              TextStyle(fontSize: 12.5, color: c.textSecondary),
                          maxLines: 2),
                    ),
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                )
              : _commands.isEmpty
                  ? Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 16),
                      decoration: BoxDecoration(
                          color: c.bgElevated,
                          borderRadius: BorderRadius.circular(12)),
                      child: Row(
                        children: [
                          Icon(Icons.terminal_rounded,
                              size: 19, color: c.textMuted),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.canOperate
                                  ? '还没有指令，点击右上角 + 添加常用运维指令。'
                                  : '暂无可用运维指令。',
                              style:
                                  TextStyle(fontSize: 12.5, color: c.textMuted),
                            ),
                          ),
                        ],
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < _commands.length; i++) ...[
                          _CommandTile(
                            command: _commands[i],
                            canOperate: widget.canOperate,
                            onRun: widget.canOperate
                                ? () => _run(_commands[i])
                                : null,
                            onEdit: widget.canOperate
                                ? () => _openEditor(_commands[i])
                                : null,
                            onDelete: widget.canOperate
                                ? () => _confirmDelete(_commands[i])
                                : null,
                          ),
                          if (i < _commands.length - 1)
                            Divider(
                              height: 0.5,
                              thickness: 0.5,
                              color: c.borderSubtle.withValues(alpha: 0.7),
                            ),
                        ],
                      ],
                    ),
    );
  }
}

class _CommandTile extends StatelessWidget {
  final ServerCommand command;
  final bool canOperate;
  final VoidCallback? onRun;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _CommandTile({
    required this.command,
    required this.canOperate,
    this.onRun,
    this.onEdit,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onRun,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: (onRun != null ? c.brand : c.textMuted)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.play_arrow_rounded,
                  size: 21,
                  color: onRun != null ? c.brand : c.textMuted,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            command.name,
                            style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (command.useSudo) ...[
                          const SizedBox(width: 6),
                          OpsStatusBadge(
                            label: 'sudo',
                            color: c.warn,
                            backgroundColor: c.warnSoft,
                            icon: Icons.shield_outlined,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      command.content.replaceAll('\n', '  '),
                      style: TextStyle(
                        fontSize: 12,
                        fontFamily: 'monospace',
                        color: c.textMuted,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              if (canOperate)
                PopupMenuButton<String>(
                  tooltip: '更多操作',
                  icon: Icon(Icons.more_vert_rounded,
                      size: 19, color: c.textMuted),
                  onSelected: (value) {
                    if (value == 'edit') onEdit?.call();
                    if (value == 'delete') onDelete?.call();
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('编辑')),
                    PopupMenuItem(
                        value: 'delete',
                        child: Text('删除', style: TextStyle(color: c.crit))),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommandEditorSheet extends ConsumerStatefulWidget {
  final ServerItem server;
  final ServerCommand? existing;

  const _CommandEditorSheet({required this.server, this.existing});

  @override
  ConsumerState<_CommandEditorSheet> createState() =>
      _CommandEditorSheetState();
}

class _CommandEditorSheetState extends ConsumerState<_CommandEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _contentCtrl;
  late final TextEditingController _descCtrl;
  late bool _useSudo;
  bool _saving = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _contentCtrl = TextEditingController(text: e?.content ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _useSudo = e?.useSudo ?? false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _contentCtrl.dispose();
    _descCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final content = _contentCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写指令名称');
      return;
    }
    if (content.isEmpty) {
      setState(() => _error = '请填写要执行的命令');
      return;
    }
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      final ops = ref.read(appProvider.notifier).ops;
      if (widget.existing == null) {
        await ops.createServerCommand(
          widget.server.id,
          name: name,
          content: content,
          description: _descCtrl.text.trim(),
          useSudo: _useSudo,
        );
      } else {
        await ops.updateServerCommand(
          widget.server.id,
          widget.existing!,
          name: name,
          content: content,
          description: _descCtrl.text.trim(),
          useSudo: _useSudo,
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.existing == null ? '添加运维指令' : '编辑运维指令',
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: c.textPrimary),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '执行目标：${widget.server.name} · ${serverEndpointLabel(widget.server)}',
                style: TextStyle(fontSize: 12.5, color: c.textMuted),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '指令名称',
                  hintText: '例如：重启 Nginx、查看应用日志',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _contentCtrl,
                maxLines: 5,
                minLines: 3,
                style: const TextStyle(fontFamily: 'monospace', fontSize: 13.5),
                decoration: const InputDecoration(
                  labelText: '命令内容',
                  hintText: '例如：systemctl restart nginx',
                  alignLabelWithHint: true,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descCtrl,
                decoration: const InputDecoration(
                  labelText: '备注（可选）',
                  hintText: '说明这条指令的用途或注意事项',
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _useSudo,
                onChanged: _saving ? null : (v) => setState(() => _useSudo = v),
                title: Text('使用 sudo 执行',
                    style: TextStyle(fontSize: 14, color: c.textPrimary)),
                subtitle: Text(
                  '使用 SSH 凭证中的 sudo 密码提权；Windows 主机忽略此项。',
                  style: TextStyle(fontSize: 12, color: c.textMuted),
                ),
              ),
              if (_error.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(_error, style: TextStyle(fontSize: 12.5, color: c.crit)),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('保存'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommandRunSheet extends ConsumerStatefulWidget {
  final String serverId;
  final ServerCommand command;

  const _CommandRunSheet({required this.serverId, required this.command});

  @override
  ConsumerState<_CommandRunSheet> createState() => _CommandRunSheetState();
}

class _CommandRunSheetState extends ConsumerState<_CommandRunSheet> {
  ServerCommandRun? _result;
  String _error = '';
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = '';
      _result = null;
    });
    try {
      final result = await ref.read(appProvider.notifier).ops.runServerCommand(
            widget.serverId,
            widget.command,
          );
      if (!mounted) return;
      setState(() {
        _result = result;
        _running = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _running = false;
      });
    }
  }

  Future<void> _copy() async {
    final text = _result?.output ?? '';
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('输出已复制')));
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final height = MediaQuery.of(context).size.height * 0.86;
    final result = _result;
    final outputText = result?.output ?? '';
    final failed = result != null && !result.ok;
    final statusColor =
        _running ? c.brand : (_error.isNotEmpty || failed ? c.crit : c.ok);
    final statusText = _running
        ? '执行中'
        : _error.isNotEmpty
            ? '执行失败'
            : (failed ? '退出码 ${result.exitCode}' : '执行成功');

    return SizedBox(
      height: height,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.command.name,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: c.textPrimary),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.command.useSudo ? 'sudo · ' : ''}${widget.command.description.isEmpty ? '常用运维指令' : widget.command.description}',
                          style: TextStyle(fontSize: 12, color: c.textMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  OpsStatusBadge(
                      label: statusText,
                      color: statusColor,
                      backgroundColor: statusColor.withValues(alpha: 0.14)),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                    color: c.bgElevated,
                    borderRadius: BorderRadius.circular(10)),
                child: SelectableText(
                  widget.command.content,
                  style: TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12.5,
                      color: c.textSecondary),
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                      color: c.terminalBg,
                      borderRadius: BorderRadius.circular(12)),
                  child: _running
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.2)),
                              const SizedBox(height: 12),
                              Text('正在执行，请稍候…',
                                  style: TextStyle(
                                      fontSize: 12.5, color: c.textMuted)),
                            ],
                          ),
                        )
                      : _error.isNotEmpty
                          ? SingleChildScrollView(
                              child: SelectableText(
                                _error,
                                style: TextStyle(
                                    fontSize: 12.5,
                                    color: c.crit,
                                    fontFamily: 'monospace'),
                              ),
                            )
                          : SingleChildScrollView(
                              child: SelectableText(
                                outputText.trim().isEmpty
                                    ? '(命令执行完成，无输出)'
                                    : outputText,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontSize: 12.5,
                                  height: 1.42,
                                  color: c.textSecondary,
                                ),
                              ),
                            ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  if (result != null)
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        backgroundColor: c.bgElevated,
                        foregroundColor: c.textSecondary,
                      ),
                      tooltip: '复制输出',
                      onPressed: outputText.isEmpty ? null : _copy,
                      icon: const Icon(Icons.copy_rounded, size: 19),
                    ),
                  if (result != null) ...[
                    const SizedBox(width: 10),
                    Text(
                      '${result.durationMs} ms${result.truncated ? ' · 输出已截断' : ''}',
                      style: TextStyle(fontSize: 12, color: c.textMuted),
                    ),
                  ],
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _running ? null : _run,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('重新执行'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
