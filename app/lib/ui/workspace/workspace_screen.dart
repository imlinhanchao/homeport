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
import 'terminal_metrics_bar.dart';
import 'terminal_session_screen.dart';

class WorkspaceScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenSettings;
  final VoidCallback? onOpenAlerts;

  const WorkspaceScreen({super.key, this.onOpenSettings, this.onOpenAlerts});

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  List<Map<String, dynamic>> _detached = [];
  bool _loadingDetached = false;
  bool _showAgentSide = false;
  bool _holdingWakelock = false;

  @override
  void initState() {
    super.initState();
    _loadDetached();
  }

  @override
  void dispose() {
    _syncWakelock(false);
    super.dispose();
  }

  void _syncWakelock(bool shouldHold) {
    if (shouldHold == _holdingWakelock) return;
    _holdingWakelock = shouldHold;
    if (shouldHold) {
      ScreenWakelock.acquire();
    } else {
      ScreenWakelock.release();
    }
  }

  Future<void> _loadDetached() async {
    if (!ref.read(appProvider).canOperate) return;
    setState(() => _loadingDetached = true);
    try {
      final list = await ref.read(appProvider.notifier).ops.listDetachedTerminalSessions();
      if (mounted) {
        setState(() {
          _detached = list;
          _loadingDetached = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingDetached = false);
    }
  }

  void _openImmersive(String serverId, {String? resumeSessionId}) {
    HapticFeedback.lightImpact();
    ref.read(terminalSessionsProvider.notifier).focusOrOpen(serverId, resumeSessionId: resumeSessionId);
    final wide = MediaQuery.of(context).size.width >= 960;
    if (!wide) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(builder: (_) => const TerminalSessionScreen()),
      );
    }
  }

  void _resumeExistingActive(TerminalSessionEntry entry) {
    ref.read(terminalSessionsProvider.notifier).setActive(entry.key);
    final wide = MediaQuery.of(context).size.width >= 960;
    if (!wide) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(builder: (_) => const TerminalSessionScreen()),
      );
    }
  }

  void _showQuickConnectSheet() {
    final servers = ref.read(appProvider).servers;
    final c = OpsColors.of(context);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.65),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: Text('新建 SSH 终端', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ),
              if (servers.isEmpty)
                const OpsEmptyState(
                  icon: Icons.dns_outlined,
                  title: '暂无可用主机',
                  subtitle: '请先在「主机」页添加 SSH 主机或本机宿主机。',
                )
              else
                MobileGroupedSection(
                  children: [
                    for (final s in servers)
                      MobileGroupedRow(
                        leading: OpsStatusDot.server(ctx, s.status, size: 9),
                        title: s.name,
                        subtitle: serverEndpointLabel(s),
                        trailing: Icon(Icons.terminal_rounded, size: 18, color: c.brand),
                        onTap: () {
                          Navigator.pop(ctx);
                          _openImmersive(s.id);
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
    final app = ref.watch(appProvider);
    final tState = ref.watch(terminalSessionsProvider);
    final c = OpsColors.of(context);
    final wide = MediaQuery.of(context).size.width >= 960;
    final shouldHoldWakelock = wide && tState.activeSession != null;
    if (shouldHoldWakelock != _holdingWakelock) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncWakelock(shouldHoldWakelock);
      });
    }

    if (wide) {
      return _buildWideWorkspace(context, app, tState, c);
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('终端'),
        actions: [
          if (app.canOperate)
            IconButton(
              tooltip: '新建终端连接',
              onPressed: _showQuickConnectSheet,
              icon: const Icon(Icons.add_rounded),
            ),
          if (widget.onOpenSettings != null) ...[
            const SizedBox(width: 4),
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
            const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(appProvider.notifier).refreshAll();
          await _loadDetached();
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            if (tState.sessions.isNotEmpty) ...[
              MobileGroupedSection(
                header: '当前活跃会话 (${tState.sessions.length})',
                footer: '切换页面时会话在后台持续保活，点击即可全屏回到终端。',
                children: [
                  for (final s in tState.sessions)
                    MobileGroupedRow(
                      leading: OpsStatusDot(color: s.connected ? c.ok : c.crit, size: 9),
                      title: s.label,
                      subtitle: s.connected ? '连接中 · 点击恢复全屏终端' : '已断开 · 点击重连或恢复查看',
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!s.connected)
                            Padding(
                              padding: const EdgeInsets.only(right: 4),
                              child: FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  backgroundColor: c.brandSoft,
                                  foregroundColor: c.brand,
                                  minimumSize: const Size(0, 34),
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                ),
                                onPressed: () {
                                  ref.read(terminalSessionsProvider.notifier).reconnect(s.key);
                                  _resumeExistingActive(s);
                                },
                                child: const Text('重连', style: TextStyle(fontSize: 12.5)),
                              ),
                            ),
                          IconButton(
                            icon: Icon(Icons.close_rounded, size: 19, color: c.textMuted),
                            tooltip: '关闭会话',
                            onPressed: () => ref.read(terminalSessionsProvider.notifier).closeTab(s.key),
                          ),
                        ],
                      ),
                      onTap: () => _resumeExistingActive(s),
                    ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            if (_detached.isNotEmpty || _loadingDetached) ...[
              MobileGroupedSection(
                header: '服务端断线驻留会话',
                headerTrailing: _loadingDetached
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                    : null,
                children: [
                  for (final d in _detached)
                    MobileGroupedRow(
                      icon: Icons.restore_rounded,
                      iconColor: c.info,
                      title: d['server_name'] as String? ?? 'Session',
                      subtitle: 'Session ID: ${(d['session_id'] as String? ?? '').padRight(8).substring(0, 8)}',
                      showChevron: true,
                      onTap: () => _openImmersive(
                        d['server_id'] as String,
                        resumeSessionId: d['session_id'] as String?,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            if (app.servers.isEmpty)
              const OpsEmptyState(
                icon: Icons.terminal_rounded,
                title: '暂无可连接主机',
                subtitle: '请先在「主机」页添加 SSH 主机或本机宿主机。',
              )
            else
              MobileGroupedSection(
                header: '快速连接主机',
                children: [
                  for (final srv in app.servers)
                    MobileGroupedRow(
                      leading: OpsStatusDot.server(context, srv.status, size: 9),
                      title: srv.name,
                      subtitle: '${serverEndpointLabel(srv)} · ${serverOSLabel(srv)}',
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(color: c.brandSoft, borderRadius: BorderRadius.circular(999)),
                        child: Text('连接', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.brand)),
                      ),
                      onTap: () => _openImmersive(srv.id),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideWorkspace(BuildContext context, AppState app, TerminalSessionsState tState, OpsColors c) {
    final tab = tState.activeSession;
    return Row(
      children: [
        Container(
          width: 260,
          color: c.bgSurface,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('终端会话', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.textPrimary)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_rounded, size: 20),
                      tooltip: '新建连接',
                      onPressed: _showQuickConnectSheet,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: c.borderSubtle),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(10),
                  children: [
                    if (tState.sessions.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                        child: Text('活跃会话', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.textMuted)),
                      ),
                      for (final s in tState.sessions)
                        ListTile(
                          dense: true,
                          selected: s.key == tState.activeKey,
                          selectedTileColor: c.brandSoft,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          leading: OpsStatusDot(color: s.connected ? c.ok : c.warn, size: 8),
                          title: Text(s.label, overflow: TextOverflow.ellipsis),
                          trailing: IconButton(
                            icon: const Icon(Icons.close_rounded, size: 16),
                            onPressed: () => ref.read(terminalSessionsProvider.notifier).closeTab(s.key),
                          ),
                          onTap: () => ref.read(terminalSessionsProvider.notifier).setActive(s.key),
                        ),
                      const SizedBox(height: 12),
                    ],
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 6),
                      child: Text('主机列表', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.textMuted)),
                    ),
                    for (final srv in app.servers)
                      ListTile(
                        dense: true,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        leading: OpsStatusDot.server(context, srv.status, size: 8),
                        title: Text(srv.name, overflow: TextOverflow.ellipsis),
                        subtitle: Text(serverEndpointLabel(srv), style: TextStyle(fontSize: 11.5, color: c.textMuted)),
                        onTap: () => ref.read(terminalSessionsProvider.notifier).openTab(srv.id),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        VerticalDivider(width: 1, color: c.borderSubtle),
        Expanded(
          child: tab == null
              ? Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 460),
                    child: OpsEmptyState(
                      icon: Icons.terminal_rounded,
                      title: '选择左侧主机开启 SSH 终端',
                      subtitle: '支持多会话保活、SFTP 文件浏览与上下文 AI 排障。',
                      action: app.servers.isNotEmpty
                          ? FilledButton.icon(
                              onPressed: () => ref.read(terminalSessionsProvider.notifier).openTab(app.servers.first.id),
                              icon: const Icon(Icons.terminal_rounded),
                              label: Text('连接 ${app.servers.first.name}'),
                            )
                          : null,
                    ),
                  ),
                )
              : Column(
                  children: [
                    Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      color: c.terminalBg,
                      child: Row(
                        children: [
                          OpsStatusDot(color: tab.connected ? c.ok : c.warn, size: 8),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(tab.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                          ),
                          IconButton(
                            tooltip: '粘贴',
                            onPressed: () => ref.read(terminalSessionsProvider.notifier).pasteFromClipboard(tab.key),
                            icon: const Icon(Icons.content_paste_rounded, size: 19, color: Colors.white70),
                          ),
                          IconButton(
                            tooltip: 'SFTP 文件',
                            onPressed: () {
                              final cwd = tab.resolveCurrentCwd();
                              showModalBottomSheet(
                                context: context,
                                isScrollControlled: true,
                                builder: (_) => SizedBox(
                                  height: MediaQuery.of(context).size.height * 0.82,
                                  child: SftpBrowserSheet(
                                    serverId: tab.serverId,
                                    initialPath: cwd.isEmpty ? null : cwd,
                                  ),
                                ),
                              );
                            },
                            icon: const Icon(Icons.folder_open_rounded, size: 19, color: Colors.white70),
                          ),
                          IconButton(
                            tooltip: 'AI 伴随助手',
                            onPressed: () => setState(() => _showAgentSide = !_showAgentSide),
                            icon: Icon(Icons.smart_toy_outlined, size: 19, color: _showAgentSide ? c.brand : Colors.white70),
                          ),
                          IconButton(
                            tooltip: '重连',
                            onPressed: () => ref.read(terminalSessionsProvider.notifier).reconnect(tab.key),
                            icon: const Icon(Icons.refresh_rounded, size: 19, color: Colors.white70),
                          ),
                        ],
                      ),
                    ),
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
                                TerminalMetricsBar(
                                  serverId: tab.serverId,
                                  connected: tab.connected,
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
                          if (_showAgentSide) ...[
                            VerticalDivider(width: 1, color: c.borderSubtle),
                            SizedBox(
                              width: 380,
                              child: CompanionAgentPanel(
                                serverId: tab.serverId,
                                terminalSessionId: tab.sessionId,
                                onInsertCommand: (cmd) => ref.read(terminalSessionsProvider.notifier).sendRaw(cmd),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );
  }
}
