import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../agent/agent_chat_screen.dart';
import '../alerts/alerts_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../servers/servers_screen.dart';
import '../settings/settings_screen.dart';
import '../shared/ops_widgets.dart';
import '../workspace/workspace_screen.dart';

class _NavItemMeta {
  final String label;
  final String fullTitle;
  final String group;
  final IconData icon;
  final IconData selectedIcon;

  const _NavItemMeta({
    required this.label,
    required this.fullTitle,
    required this.group,
    required this.icon,
    required this.selectedIcon,
  });
}

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key});

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  int _selectedIndex = 0;
  String? _workspaceServerId;
  bool _workspaceOpenAgent = false;
  bool _workspaceOpenSftp = false;
  int _workspaceOpenSeq = 0;

  static const List<_NavItemMeta> _navItems = [
    _NavItemMeta(label: '监控', fullTitle: '监控大盘', group: '监控与运维', icon: Icons.monitor_heart_outlined, selectedIcon: Icons.monitor_heart),
    _NavItemMeta(label: '终端', fullTitle: '终端工作台', group: '监控与运维', icon: Icons.terminal_outlined, selectedIcon: Icons.terminal),
    _NavItemMeta(label: 'Agent', fullTitle: 'AI 运维助手', group: '监控与运维', icon: Icons.smart_toy_outlined, selectedIcon: Icons.smart_toy),
    _NavItemMeta(label: '主机', fullTitle: '主机与凭证', group: '资产与告警', icon: Icons.dns_outlined, selectedIcon: Icons.dns),
    _NavItemMeta(label: '告警', fullTitle: '告警中心', group: '资产与告警', icon: Icons.notifications_outlined, selectedIcon: Icons.notifications),
    _NavItemMeta(label: '设置', fullTitle: '系统与分发', group: '系统治理', icon: Icons.settings_outlined, selectedIcon: Icons.settings),
  ];

  void _openWorkspace(String serverId, {bool openAgent = false, bool openSftp = false}) {
    setState(() {
      _workspaceServerId = serverId;
      _workspaceOpenAgent = openAgent;
      _workspaceOpenSftp = openSftp;
      _workspaceOpenSeq++;
      _selectedIndex = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appProvider);
    final activeAlertsCount = appState.activeAlerts.length;
    final c = OpsColors.of(context);
    final currentNav = _navItems[_selectedIndex];

    final pages = [
      DashboardScreen(onOpenWorkspace: _openWorkspace),
      WorkspaceScreen(
        initialServerId: _workspaceServerId,
        openAgentOnStart: _workspaceOpenAgent,
        openSftpOnStart: _workspaceOpenSftp,
        openSeq: _workspaceOpenSeq,
      ),
      const AgentChatScreen(),
      ServersScreen(onOpenTerminal: (sid) => _openWorkspace(sid)),
      const AlertsScreen(),
      const SettingsScreen(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 1040;
        final tablet = constraints.maxWidth >= 640 && !desktop;

        return Scaffold(
          appBar: AppBar(
            titleSpacing: desktop ? 20 : 16,
            title: Row(
              children: [
                if (!desktop) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset('assets/logo.png', width: 30, height: 30, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: 10),
                ],
                Text(
                  desktop ? currentNav.fullTitle : 'Homeport',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.textPrimary),
                ),
                const SizedBox(width: 10),
                OpsStatusBadge(
                  label: appState.wsConnected ? 'LIVE' : 'RETRY',
                  color: appState.wsConnected ? c.ok : c.warn,
                  backgroundColor: appState.wsConnected ? c.okSoft : c.warnSoft,
                  icon: Icons.circle,
                ),
              ],
            ),
            actions: [
              if (activeAlertsCount > 0)
                IconButton(
                  tooltip: '查看活跃告警',
                  onPressed: () => setState(() => _selectedIndex = 4),
                  icon: Badge(
                    label: Text('$activeAlertsCount'),
                    child: Icon(Icons.warning_amber_rounded, color: c.crit),
                  ),
                ),
              IconButton(
                tooltip: '刷新数据',
                onPressed: () => ref.read(appProvider.notifier).refreshAll(),
                icon: const Icon(Icons.refresh_rounded),
              ),
              IconButton(
                tooltip: appState.config.darkMode ? '切换亮色主题' : '切换暗色主题',
                onPressed: () => ref.read(appProvider.notifier).toggleTheme(),
                icon: Icon(appState.config.darkMode ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
              ),
              const SizedBox(width: 6),
            ],
          ),
          body: Row(
            children: [
              if (desktop)
                _DesktopSidebar(
                  selectedIndex: _selectedIndex,
                  activeAlertsCount: activeAlertsCount,
                  username: appState.user?.username ?? '',
                  role: appState.user?.role ?? '',
                  onSelect: (i) => setState(() => _selectedIndex = i),
                )
              else if (tablet)
                NavigationRail(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (var i = 0; i < _navItems.length; i++)
                      NavigationRailDestination(
                        icon: i == 4 && activeAlertsCount > 0
                            ? Badge(label: Text('$activeAlertsCount'), child: Icon(_navItems[i].icon))
                            : Icon(_navItems[i].icon),
                        selectedIcon: Icon(_navItems[i].selectedIcon),
                        label: Text(_navItems[i].label),
                      ),
                  ],
                ),
              if (desktop || tablet) VerticalDivider(width: 1, color: c.borderSubtle),
              Expanded(child: IndexedStack(index: _selectedIndex, children: pages)),
            ],
          ),
          bottomNavigationBar: (desktop || tablet)
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  destinations: [
                    for (var i = 0; i < _navItems.length; i++)
                      NavigationDestination(
                        icon: i == 4 && activeAlertsCount > 0
                            ? Badge(label: Text('$activeAlertsCount'), child: Icon(_navItems[i].icon))
                            : Icon(_navItems[i].icon),
                        selectedIcon: Icon(_navItems[i].selectedIcon),
                        label: _navItems[i].label,
                      ),
                  ],
                ),
        );
      },
    );
  }
}

class _DesktopSidebar extends StatelessWidget {
  final int selectedIndex;
  final int activeAlertsCount;
  final String username;
  final String role;
  final ValueChanged<int> onSelect;

  const _DesktopSidebar({
    required this.selectedIndex,
    required this.activeAlertsCount,
    required this.username,
    required this.role,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final groups = ['监控与运维', '资产与告警', '系统治理'];

    return Container(
      width: 224,
      color: c.bgSurface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.asset('assets/logo.png', width: 34, height: 34, fit: BoxFit.cover),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Homeport', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.textPrimary)),
                      Text('Ops & MCP Control', style: TextStyle(fontSize: 11, color: c.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.borderSubtle),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              children: [
                for (final g in groups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
                    child: Text(
                      g,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.textMuted, letterSpacing: 0.4),
                    ),
                  ),
                  for (var i = 0; i < _AdaptiveShellState._navItems.length; i++)
                    if (_AdaptiveShellState._navItems[i].group == g)
                      _SidebarTile(
                        item: _AdaptiveShellState._navItems[i],
                        selected: selectedIndex == i,
                        badgeCount: i == 4 ? activeAlertsCount : 0,
                        onTap: () => onSelect(i),
                      ),
                ],
              ],
            ),
          ),
          Divider(height: 1, color: c.borderSubtle),
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Icon(Icons.account_circle_outlined, size: 20, color: c.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$username ($role)',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarTile extends StatelessWidget {
  final _NavItemMeta item;
  final bool selected;
  final int badgeCount;
  final VoidCallback onTap;

  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.badgeCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? c.bgSubtle : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: selected ? c.borderStrong.withValues(alpha: 0.45) : Colors.transparent),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: Row(
              children: [
                Icon(selected ? item.selectedIcon : item.icon, size: 19, color: selected ? c.brand : c.textSecondary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.fullTitle,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                      color: selected ? c.textPrimary : c.textSecondary,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(color: c.critSoft, borderRadius: BorderRadius.circular(999)),
                    child: Text('$badgeCount', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.crit)),
                  )
                else if (selected)
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(color: c.brand, shape: BoxShape.circle),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
