import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/state/terminal_sessions_state.dart';
import '../../core/theme/app_theme.dart';
import '../../core/update/update_service.dart';
import '../agent/agent_chat_screen.dart';
import '../alerts/alerts_screen.dart';
import '../dashboard/dashboard_screen.dart';
import '../settings/settings_screen.dart';
import '../shared/ops_widgets.dart';
import '../update/update_sheet.dart';
import '../workspace/terminal_session_screen.dart';
import '../workspace/workspace_screen.dart';

class _NavItemMeta {
  final String label;
  final String fullTitle;
  final IconData icon;
  final IconData selectedIcon;

  const _NavItemMeta({
    required this.label,
    required this.fullTitle,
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
  bool _didAutoCheck = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoCheckUpdates();
    });
  }

  Future<void> _maybeAutoCheckUpdates() async {
    if (_didAutoCheck || !mounted) return;
    _didAutoCheck = true;
    final cfg = ref.read(appProvider).config;
    if (!cfg.autoCheckUpdates) return;
    try {
      final info = await ref.read(updateStateProvider.notifier).check();
      if (!mounted || info == null || !info.hasUpdate) return;
      final latestSkipped = ref.read(appProvider).config.skippedUpdateVersion;
      if (latestSkipped == info.latestVersion) return;
      showUpdateResultSheet(context, info: info);
    } catch (_) {
      // 启动自动检查失败静默忽略，不打扰用户
    }
  }

  static const List<_NavItemMeta> _remoteMobileItems = [
    _NavItemMeta(label: '主机', fullTitle: '主机与监控', icon: Icons.dns_outlined, selectedIcon: Icons.dns_rounded),
    _NavItemMeta(label: '终端', fullTitle: 'SSH 终端', icon: Icons.terminal_outlined, selectedIcon: Icons.terminal_rounded),
    _NavItemMeta(label: '助手', fullTitle: 'AI 运维助手', icon: Icons.auto_awesome_outlined, selectedIcon: Icons.auto_awesome_rounded),
    _NavItemMeta(label: '告警', fullTitle: '告警中心', icon: Icons.notifications_outlined, selectedIcon: Icons.notifications_rounded),
  ];

  static const List<_NavItemMeta> _standaloneMobileItems = [
    _NavItemMeta(label: '主机', fullTitle: '主机与监控', icon: Icons.dns_outlined, selectedIcon: Icons.dns_rounded),
    _NavItemMeta(label: '终端', fullTitle: 'SSH 终端', icon: Icons.terminal_outlined, selectedIcon: Icons.terminal_rounded),
    _NavItemMeta(label: '助手', fullTitle: 'AI 运维助手', icon: Icons.auto_awesome_outlined, selectedIcon: Icons.auto_awesome_rounded),
    _NavItemMeta(label: '设置', fullTitle: '设置与系统', icon: Icons.settings_outlined, selectedIcon: Icons.settings_rounded),
  ];

  static const List<_NavItemMeta> _wideItems = [
    ..._remoteMobileItems,
    _NavItemMeta(label: '设置', fullTitle: '设置与系统', icon: Icons.settings_outlined, selectedIcon: Icons.settings_rounded),
  ];

  void _openSettings() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen()));
  }

  void _openAlertsPage() {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const AlertsScreen()));
  }

  void _openWorkspace(String serverId, {bool openAgent = false, bool openSftp = false}) {
    ref.read(terminalSessionsProvider.notifier).focusOrOpen(serverId);
    final width = MediaQuery.of(context).size.width;
    if (width < 960) {
      Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(
          builder: (_) => TerminalSessionScreen(
            openAgentOnStart: openAgent,
            openSftpOnStart: openSftp,
          ),
        ),
      );
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() => _selectedIndex = 1);
  }

  void _selectTab(int index) {
    if (_selectedIndex == index) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedIndex = index);
  }

  @override
  Widget build(BuildContext context) {
    final appState = ref.watch(appProvider);
    final activeAlertsCount = appState.activeAlerts.length;
    final activeTerminalCount = ref.watch(terminalSessionsProvider.select((s) => s.sessions.length));
    final c = OpsColors.of(context);

    ref.listen<String>(appProvider.select((s) => s.syncNotice), (prev, next) {
      if (next.isNotEmpty && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(next)));
        ref.read(appProvider.notifier).clearSyncNotice();
      }
    });

    return LayoutBuilder(
      builder: (context, constraints) {
        final desktop = constraints.maxWidth >= 1040;
        final tablet = constraints.maxWidth >= 680 && !desktop;
        final mobile = !desktop && !tablet;
        final standalone = appState.isStandalone;
        final mobileItems = standalone ? _standaloneMobileItems : _remoteMobileItems;

        final effectiveIndex = mobile && _selectedIndex >= mobileItems.length ? 0 : _selectedIndex;

        final pages = <Widget>[
          DashboardScreen(
            onOpenWorkspace: _openWorkspace,
            onOpenAlerts: (mobile && standalone) ? _openAlertsPage : () => _selectTab(3),
            onOpenSettings: (mobile && !standalone) ? _openSettings : null,
          ),
          WorkspaceScreen(
            onOpenSettings: (mobile && !standalone) ? _openSettings : null,
            onOpenAlerts: (mobile && standalone) ? _openAlertsPage : null,
          ),
          AgentChatScreen(
            onOpenSettings: (mobile && !standalone) ? _openSettings : null,
            onOpenAlerts: (mobile && standalone) ? _openAlertsPage : null,
            onOpenTerminal: (sid) => _openWorkspace(sid),
          ),
          if (mobile && standalone)
            SettingsScreen(
              onOpenAlerts: _openAlertsPage,
              activeAlertsCount: activeAlertsCount,
            )
          else
            AlertsScreen(onOpenSettings: mobile ? _openSettings : null),
          if (!mobile) const SettingsScreen(),
        ];

        final content = IndexedStack(index: effectiveIndex, children: pages);

        if (mobile) {
          final showRemoteOfflineBanner = appState.isServerAuthenticated && !appState.wsConnected;
          return Scaffold(
            body: Column(
              children: [
                if (showRemoteOfflineBanner)
                  Container(
                    width: double.infinity,
                    color: c.warnSoft,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            OpsStatusDot(color: c.warn, size: 7),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                '远端母港不可达，已自动切换本地直连模式',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.warn),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: showRemoteOfflineBanner
                      ? MediaQuery.removePadding(context: context, removeTop: true, child: content)
                      : content,
                ),
              ],
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: effectiveIndex,
              onDestinationSelected: _selectTab,
              destinations: [
                for (var i = 0; i < mobileItems.length; i++)
                  NavigationDestination(
                    icon: _navIcon(
                      mobileItems[i].icon,
                      i,
                      activeTerminalCount,
                      standalone ? 0 : activeAlertsCount,
                    ),
                    selectedIcon: _navIcon(
                      mobileItems[i].selectedIcon,
                      i,
                      activeTerminalCount,
                      standalone ? 0 : activeAlertsCount,
                    ),
                    label: mobileItems[i].label,
                  ),
              ],
            ),
          );
        }

        return Scaffold(
          body: Row(
            children: [
              if (desktop)
                _DesktopSidebar(
                  selectedIndex: effectiveIndex,
                  activeAlertsCount: activeAlertsCount,
                  activeTerminalCount: activeTerminalCount,
                  isStandalone: standalone,
                  wsConnected: appState.wsConnected,
                  username: appState.user?.username ?? '',
                  role: appState.user?.role ?? '',
                  onSelect: _selectTab,
                )
              else
                NavigationRail(
                  selectedIndex: effectiveIndex,
                  onDestinationSelected: _selectTab,
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (var i = 0; i < _wideItems.length; i++)
                      NavigationRailDestination(
                        icon: _navIcon(_wideItems[i].icon, i, activeTerminalCount, activeAlertsCount),
                        selectedIcon: _navIcon(_wideItems[i].selectedIcon, i, activeTerminalCount, activeAlertsCount),
                        label: Text(_wideItems[i].label),
                      ),
                  ],
                ),
              VerticalDivider(width: 1, color: c.borderSubtle),
              Expanded(child: content),
            ],
          ),
        );
      },
    );
  }

  Widget _navIcon(IconData iconData, int index, int terminalCount, int alertCount) {
    if (index == 1 && terminalCount > 0) {
      return Badge(label: Text('$terminalCount'), child: Icon(iconData));
    }
    if (index == 3 && alertCount > 0) {
      return Badge(label: Text('$alertCount'), child: Icon(iconData));
    }
    return Icon(iconData);
  }
}

class _DesktopSidebar extends StatelessWidget {
  final int selectedIndex;
  final int activeAlertsCount;
  final int activeTerminalCount;
  final bool isStandalone;
  final bool wsConnected;
  final String username;
  final String role;
  final ValueChanged<int> onSelect;

  const _DesktopSidebar({
    required this.selectedIndex,
    required this.activeAlertsCount,
    required this.activeTerminalCount,
    required this.isStandalone,
    required this.wsConnected,
    required this.username,
    required this.role,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final items = _AdaptiveShellState._wideItems;

    return Container(
      width: 224,
      color: c.bgSurface,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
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
                      Text('Homeport', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.textPrimary)),
                      Row(
                        children: [
                          OpsStatusDot(
                            color: isStandalone ? c.ok : (wsConnected ? c.ok : c.warn),
                            size: 6,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isStandalone ? '单机直连' : (wsConnected ? '实时同步' : '本地降级'),
                            style: TextStyle(fontSize: 11, color: c.textMuted),
                          ),
                        ],
                      ),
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
                for (var i = 0; i < items.length; i++)
                  _SidebarTile(
                    item: items[i],
                    selected: selectedIndex == i,
                    badgeCount: i == 3 ? activeAlertsCount : (i == 1 ? activeTerminalCount : 0),
                    badgeCritical: i == 3,
                    onTap: () => onSelect(i),
                  ),
              ],
            ),
          ),
          Divider(height: 1, color: c.borderSubtle),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Icon(
                  isStandalone ? Icons.laptop_mac_rounded : Icons.account_circle_outlined,
                  size: 20,
                  color: c.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isStandalone ? '本地工作区 (单机模式)' : '$username ($role)',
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
  final bool badgeCritical;
  final VoidCallback onTap;

  const _SidebarTile({
    required this.item,
    required this.selected,
    required this.badgeCount,
    required this.badgeCritical,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected ? c.brandSoft : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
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
                    decoration: BoxDecoration(
                      color: badgeCritical ? c.critSoft : c.brandSoft,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      '$badgeCount',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: badgeCritical ? c.crit : c.brand,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
