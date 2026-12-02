import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/platform/screen_wakelock.dart';
import '../../core/state/app_state.dart';
import '../../core/state/terminal_sessions_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';
import 'agent_sheet.dart';
import 'interactive_terminal_view.dart';
import 'sftp_sheet.dart';
import 'terminal_key_bar.dart';

class TerminalDisconnectedBanner extends StatelessWidget {
  final VoidCallback onReconnect;

  const TerminalDisconnectedBanner({
    super.key,
    required this.onReconnect,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 6, 10, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: c.critSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.crit.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.link_off_rounded, size: 19, color: c.crit),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '连接已断开',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                ),
                Text(
                  '点击右侧按钮立即重新建立 SSH 会话',
                  style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.72)),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          FilledButton.icon(
            key: const Key('terminal_reconnect_button'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
            onPressed: () {
              HapticFeedback.mediumImpact();
              onReconnect();
            },
            icon: const Icon(Icons.refresh_rounded, size: 17),
            label: const Text('重新连接', style: TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

class TerminalSessionScreen extends ConsumerStatefulWidget {
  final bool openAgentOnStart;
  final bool openSftpOnStart;

  const TerminalSessionScreen({
    super.key,
    this.openAgentOnStart = false,
    this.openSftpOnStart = false,
  });

  @override
  ConsumerState<TerminalSessionScreen> createState() => _TerminalSessionScreenState();
}

class _TerminalSessionScreenState extends ConsumerState<TerminalSessionScreen> {
  bool _showAgentSide = false;

  @override
  void initState() {
    super.initState();
    ScreenWakelock.acquire();
    _showAgentSide = widget.openAgentOnStart;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final active = ref.read(terminalSessionsProvider).activeSession;
      if (active == null) return;
      if (widget.openSftpOnStart) {
        _openSftpSheet(active.serverId);
      } else if (widget.openAgentOnStart && MediaQuery.of(context).size.width < 960) {
        _openAgentSheet(active);
      }
    });
  }

  @override
  void dispose() {
    ScreenWakelock.release();
    super.dispose();
  }

  void _openSftpSheet(String serverId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: SftpBrowserSheet(serverId: serverId),
      ),
    );
  }

  void _openAgentSheet(TerminalSessionEntry tab) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.85,
        child: CompanionAgentPanel(
          serverId: tab.serverId,
          terminalSessionId: tab.sessionId,
          onInsertCommand: (cmd) => ref.read(terminalSessionsProvider.notifier).sendRaw(cmd),
        ),
      ),
    );
  }

  Future<void> _showSnippets(TerminalSessionEntry tab) async {
    try {
      final list = await ref.read(appProvider.notifier).ops.listSnippets();
      final srv = ref.read(appProvider).servers.where((s) => s.id == tab.serverId).firstOrNull;
      final os = detectServerOS(srv);
      final filtered = list.where((sn) {
        final cat = sn['category'] as String? ?? '';
        if (os == 'windows') return cat == 'windows';
        if (os == 'darwin') return cat == 'macos';
        return cat != 'windows' && cat != 'macos';
      }).toList();
      final items = filtered.isNotEmpty ? filtered : list;
      if (!mounted) return;
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.65),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text('快捷命令片段', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                ),
                MobileGroupedSection(
                  children: [
                    for (final sn in items)
                      MobileGroupedRow(
                        icon: Icons.code_rounded,
                        title: sn['name'] as String? ?? '',
                        subtitle: sn['content'] as String? ?? '',
                        onTap: () {
                          Navigator.pop(ctx);
                          ref.read(terminalSessionsProvider.notifier).sendRaw('${sn['content']}\n');
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    } catch (_) {}
  }

  void _showSessionSwitcher(TerminalSessionsState tState) {
    final c = OpsColors.of(context);
    final servers = ref.read(appProvider).servers;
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
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('切换或新建会话', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (tState.sessions.isNotEmpty) ...[
                MobileGroupedSection(
                  header: '活跃连接 (${tState.sessions.length})',
                  children: [
                    for (final s in tState.sessions)
                      MobileGroupedRow(
                        leading: OpsStatusDot(color: s.connected ? c.ok : c.warn, size: 9),
                        title: s.label,
                        subtitle: s.key == tState.activeKey ? '当前所在会话' : (s.connected ? '后台保持连接' : '已断开'),
                        trailing: IconButton(
                          icon: Icon(Icons.close_rounded, size: 18, color: c.textMuted),
                          onPressed: () {
                            Navigator.pop(ctx);
                            ref.read(terminalSessionsProvider.notifier).closeTab(s.key);
                            if (ref.read(terminalSessionsProvider).sessions.isEmpty && mounted) {
                              Navigator.of(context).pop();
                            }
                          },
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          ref.read(terminalSessionsProvider.notifier).setActive(s.key);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
              ],
              if (servers.isNotEmpty)
                MobileGroupedSection(
                  header: '新建终端连接',
                  children: [
                    for (final srv in servers)
                      MobileGroupedRow(
                        icon: Icons.add_rounded,
                        iconColor: c.brand,
                        title: srv.name,
                        subtitle: serverEndpointLabel(srv),
                        onTap: () {
                          Navigator.pop(ctx);
                          ref.read(terminalSessionsProvider.notifier).openTab(srv.id);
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

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final tState = ref.watch(terminalSessionsProvider);
    final tab = tState.activeSession;
    final wide = MediaQuery.of(context).size.width >= 960;

    if (tab == null) {
      return Scaffold(
        backgroundColor: c.terminalBg,
        appBar: AppBar(
          backgroundColor: c.terminalBg,
          foregroundColor: Colors.white,
          title: const Text('终端', style: TextStyle(color: Colors.white)),
        ),
        body: const Center(
          child: Text('无活跃终端会话', style: TextStyle(color: Colors.white70)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.terminalBg,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        child: Column(
          children: [
            // Minimal 44px dark immersive toolbar
            Container(
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: c.terminalBg,
                border: Border(bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
              ),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '返回并保活',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18, color: Colors.white70),
                  ),
                  Expanded(
                    child: Center(
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => _showSessionSwitcher(tState),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                OpsStatusDot(color: tab.connected ? c.ok : c.crit, size: 7),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: Text(
                                    '${tab.label}${tab.connected ? '' : ' · 已断开'}${tState.sessions.length > 1 ? ' (${tState.sessions.length})' : ''}',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: Colors.white70),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'SFTP 文件',
                    onPressed: () => _openSftpSheet(tab.serverId),
                    icon: const Icon(Icons.folder_open_rounded, size: 20, color: Colors.white70),
                  ),
                  IconButton(
                    tooltip: 'AI 伴随助手',
                    onPressed: () {
                      if (wide) {
                        setState(() => _showAgentSide = !_showAgentSide);
                      } else {
                        _openAgentSheet(tab);
                      }
                    },
                    icon: Icon(
                      Icons.smart_toy_outlined,
                      size: 20,
                      color: (wide && _showAgentSide) ? c.brand : Colors.white70,
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: const Icon(Icons.more_horiz_rounded, size: 20, color: Colors.white70),
                    onSelected: (action) async {
                      if (action == 'snippets') {
                        await _showSnippets(tab);
                      } else if (action == 'paste') {
                        await ref.read(terminalSessionsProvider.notifier).pasteFromClipboard(tab.key);
                      } else if (action == 'select_all') {
                        ref.read(terminalSessionsProvider.notifier).selectAll(tab.key);
                      } else if (action == 'reconnect') {
                        ref.read(terminalSessionsProvider.notifier).reconnect(tab.key);
                      } else if (action == 'close') {
                        ref.read(terminalSessionsProvider.notifier).closeTab(tab.key);
                        if (ref.read(terminalSessionsProvider).sessions.isEmpty && mounted) {
                          Navigator.of(context).pop();
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'paste', child: Text('粘贴剪贴板')),
                      const PopupMenuItem(value: 'select_all', child: Text('全选终端内容')),
                      const PopupMenuItem(value: 'snippets', child: Text('快捷命令片段')),
                      const PopupMenuItem(value: 'reconnect', child: Text('重新连接')),
                      PopupMenuItem(value: 'close', child: Text('关闭当前会话', style: TextStyle(color: c.crit))),
                    ],
                  ),
                ],
              ),
            ),

            // Terminal viewport + optional wide AI panel
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          child: InteractiveTerminalView(
                            entry: tab,
                            autofocus: true,
                            onCopy: () => ref.read(terminalSessionsProvider.notifier).copySelection(tab.key),
                            onPaste: () => ref.read(terminalSessionsProvider.notifier).pasteFromClipboard(tab.key),
                            onSelectAll: () => ref.read(terminalSessionsProvider.notifier).selectAll(tab.key),
                          ),
                        ),
                        if (!tab.connected)
                          TerminalDisconnectedBanner(
                            onReconnect: () => ref.read(terminalSessionsProvider.notifier).reconnect(tab.key),
                          ),
                        ListenableBuilder(
                          listenable: tab.controller,
                          builder: (context, _) => TerminalKeyBar(
                            ctrlActive: tState.ctrlActive,
                            altActive: tState.altActive,
                            hasSelection: tab.controller.selection != null,
                            onToggleCtrl: () => ref.read(terminalSessionsProvider.notifier).toggleCtrl(),
                            onToggleAlt: () => ref.read(terminalSessionsProvider.notifier).toggleAlt(),
                            onSendRaw: (raw) => ref.read(terminalSessionsProvider.notifier).sendRaw(raw),
                            onShowSnippets: () => _showSnippets(tab),
                            onCopy: () async {
                              final copied = await ref.read(terminalSessionsProvider.notifier).copySelection(tab.key);
                              if (copied != null && copied.isNotEmpty && context.mounted) {
                                ScaffoldMessenger.of(context)
                                  ..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    const SnackBar(content: Text('已复制到剪贴板'), duration: Duration(seconds: 1)),
                                  );
                              }
                            },
                            onPaste: () => ref.read(terminalSessionsProvider.notifier).pasteFromClipboard(tab.key),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (wide && _showAgentSide) ...[
                    VerticalDivider(width: 1, color: c.borderSubtle),
                    SizedBox(
                      width: 380,
                      child: Material(
                        color: c.bgCanvas,
                        child: CompanionAgentPanel(
                          serverId: tab.serverId,
                          terminalSessionId: tab.sessionId,
                          onInsertCommand: (cmd) => ref.read(terminalSessionsProvider.notifier).sendRaw(cmd),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
