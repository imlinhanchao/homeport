import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../agent/agent_chat_screen.dart';
import '../alerts/alerts_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../servers/servers_screen.dart';
import '../settings/settings_screen.dart';
import '../workspace/workspace_screen.dart';

class AdaptiveShell extends ConsumerStatefulWidget {
  const AdaptiveShell({super.key});

  @override
  ConsumerState<AdaptiveShell> createState() => _AdaptiveShellState();
}

class _AdaptiveShellState extends ConsumerState<AdaptiveShell> {
  int _selectedIndex = 0;
  String? _workspaceServerId;
  bool _workspaceOpenAgent = false;
  int _workspaceOpenSeq = 0;

  void _openWorkspace(String serverId, {bool openAgent = false}) {
    setState(() {
      _workspaceServerId = serverId;
      _workspaceOpenAgent = openAgent;
      _workspaceOpenSeq++;
      _selectedIndex = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appProvider);
    final activeAlertsCount = appState.activeAlerts.length;

    final pages = [
      DashboardScreen(onOpenWorkspace: _openWorkspace),
      WorkspaceScreen(
        initialServerId: _workspaceServerId,
        openAgentOnStart: _workspaceOpenAgent,
        openSeq: _workspaceOpenSeq,
      ),
      const AgentChatScreen(),
      ServersScreen(onOpenTerminal: (sid) => _openWorkspace(sid)),
      const AlertsScreen(),
      const SettingsScreen(),
    ];

    const destinations = [
      NavigationDestination(icon: Icon(Icons.monitor_heart_outlined), selectedIcon: Icon(Icons.monitor_heart), label: '监控'),
      NavigationDestination(icon: Icon(Icons.terminal_outlined), selectedIcon: Icon(Icons.terminal), label: '终端'),
      NavigationDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: 'Agent'),
      NavigationDestination(icon: Icon(Icons.dns_outlined), selectedIcon: Icon(Icons.dns), label: '主机'),
      NavigationDestination(icon: Icon(Icons.notifications_outlined), selectedIcon: Icon(Icons.notifications), label: '告警'),
      NavigationDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: '设置'),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 840;
        return Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                const Text('Server Master', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: (appState.wsConnected ? Colors.green : Colors.amber).withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    appState.wsConnected ? 'LIVE' : 'RETRY',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: appState.wsConnected ? Colors.greenAccent : Colors.amber,
                    ),
                  ),
                ),
              ],
            ),
            actions: [
              if (activeAlertsCount > 0)
                IconButton(
                  onPressed: () => setState(() => _selectedIndex = 4),
                  icon: Badge(
                    label: Text('$activeAlertsCount'),
                    child: const Icon(Icons.warning_amber_rounded, color: Colors.redAccent),
                  ),
                ),
              IconButton(
                tooltip: '刷新数据',
                onPressed: () => ref.read(appProvider.notifier).refreshAll(),
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: '切换主题',
                onPressed: () => ref.read(appProvider.notifier).toggleTheme(),
                icon: Icon(appState.config.darkMode ? Icons.light_mode : Icons.dark_mode),
              ),
            ],
          ),
          body: wide
              ? Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _selectedIndex,
                      onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                      labelType: NavigationRailLabelType.all,
                      destinations: const [
                        NavigationRailDestination(icon: Icon(Icons.monitor_heart_outlined), selectedIcon: Icon(Icons.monitor_heart), label: Text('监控')),
                        NavigationRailDestination(icon: Icon(Icons.terminal_outlined), selectedIcon: Icon(Icons.terminal), label: Text('终端')),
                        NavigationRailDestination(icon: Icon(Icons.smart_toy_outlined), selectedIcon: Icon(Icons.smart_toy), label: Text('Agent')),
                        NavigationRailDestination(icon: Icon(Icons.dns_outlined), selectedIcon: Icon(Icons.dns), label: Text('主机')),
                        NavigationRailDestination(icon: Icon(Icons.notifications_outlined), selectedIcon: Icon(Icons.notifications), label: Text('告警')),
                        NavigationRailDestination(icon: Icon(Icons.settings_outlined), selectedIcon: Icon(Icons.settings), label: Text('设置')),
                      ],
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: IndexedStack(index: _selectedIndex, children: pages)),
                  ],
                )
              : IndexedStack(index: _selectedIndex, children: pages),
          bottomNavigationBar: wide
              ? null
              : NavigationBar(
                  selectedIndex: _selectedIndex,
                  onDestinationSelected: (i) => setState(() => _selectedIndex = i),
                  destinations: destinations,
                ),
        );
      },
    );
  }
}
