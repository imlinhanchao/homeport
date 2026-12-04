import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../hosts/credentials_screen.dart';
import '../hosts/groups_screen.dart';
import '../hosts/server_form_screen.dart';
import '../shared/ops_widgets.dart';
import 'server_detail_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final void Function(String serverId, {bool openAgent, bool openSftp}) onOpenWorkspace;
  final VoidCallback? onOpenAlerts;
  final VoidCallback? onOpenSettings;

  const DashboardScreen({
    super.key,
    required this.onOpenWorkspace,
    this.onOpenAlerts,
    this.onOpenSettings,
  });

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _selectedGroupId = '';
  String _search = '';

  Future<void> _testServer(String id) async {
    try {
      final res = await ref.read(appProvider.notifier).ops.testServer(id);
      if (!mounted) return;
      final ok = res['ok'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'SSH 连通成功 (${res['latency_ms']}ms): ${res['uname']}' : '连接失败: ${res['error']}'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _deleteServer(ServerItem s) async {
    final c = OpsColors.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('删除主机', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确定移除主机「${s.name}」(${serverEndpointLabel(s)})？历史监控与告警关联将被清理。',
                  style: TextStyle(fontSize: 14, color: c.textSecondary)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.crit, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('确认删除'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true) return;
    await ref.read(appProvider.notifier).ops.deleteServer(s.id);
  }

  void _showManageSheet() {
    final c = OpsColors.of(context);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: MobileGroupedSection(
            header: '主机与资产管理',
            children: [
              MobileGroupedRow(
                icon: Icons.add_box_outlined,
                iconColor: c.brand,
                title: '添加服务器',
                subtitle: '纳管远程 SSH 主机或本机宿主机',
                showChevron: true,
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(
                    MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ServerFormScreen()),
                  );
                },
              ),
              MobileGroupedRow(
                icon: Icons.vpn_key_outlined,
                iconColor: c.info,
                title: 'SSH 凭证库',
                subtitle: '管理密钥、密码与 Sudo 提权凭证',
                showChevron: true,
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CredentialsScreen()));
                },
              ),
              MobileGroupedRow(
                icon: Icons.folder_outlined,
                iconColor: c.ok,
                title: '服务器分组',
                subtitle: '维护集群与环境分组标签',
                showChevron: true,
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const GroupsScreen()));
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showServerActions(ServerItem s, AppState app) {
    HapticFeedback.mediumImpact();
    final c = OpsColors.of(context);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Row(
                  children: [
                    OpsStatusDot.server(ctx, s.status, size: 10),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(s.name, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary)),
                          Text(serverEndpointLabel(s), style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              MobileGroupedSection(
                children: [
                  if (app.canOperate) ...[
                    MobileGroupedRow(
                      icon: Icons.terminal_rounded,
                      iconColor: c.brand,
                      title: '打开 SSH 终端',
                      showChevron: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onOpenWorkspace(s.id);
                      },
                    ),
                    MobileGroupedRow(
                      icon: Icons.folder_open_rounded,
                      iconColor: c.info,
                      title: '浏览 SFTP 文件',
                      showChevron: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onOpenWorkspace(s.id, openSftp: true);
                      },
                    ),
                    MobileGroupedRow(
                      icon: Icons.smart_toy_outlined,
                      iconColor: c.ok,
                      title: 'AI 运维诊断',
                      showChevron: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        widget.onOpenWorkspace(s.id, openAgent: true);
                      },
                    ),
                    MobileGroupedRow(
                      icon: Icons.network_check_rounded,
                      iconColor: c.textSecondary,
                      title: '测试 SSH 连通性',
                      onTap: () {
                        Navigator.pop(ctx);
                        _testServer(s.id);
                      },
                    ),
                  ],
                  if (app.isAdmin) ...[
                    MobileGroupedRow(
                      icon: Icons.edit_outlined,
                      iconColor: c.textSecondary,
                      title: '编辑主机配置',
                      showChevron: true,
                      onTap: () {
                        Navigator.pop(ctx);
                        Navigator.of(context).push(
                          MaterialPageRoute(fullscreenDialog: true, builder: (_) => ServerFormScreen(existing: s)),
                        );
                      },
                    ),
                    MobileGroupedRow(
                      icon: Icons.delete_outline_rounded,
                      iconColor: c.crit,
                      title: '删除主机',
                      onTap: () {
                        Navigator.pop(ctx);
                        _deleteServer(s);
                      },
                    ),
                  ],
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
    final c = OpsColors.of(context);
    final filtered = app.servers.where((s) {
      if (_selectedGroupId.isNotEmpty && s.groupId != _selectedGroupId) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        return s.name.toLowerCase().contains(q) || s.host.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final onlineCount = app.servers.where((s) => s.status == 'online').length;
    final sampled = app.servers.where((s) => s.latestMetrics != null).toList();
    final avgCpu = sampled.isEmpty ? 0.0 : sampled.fold<double>(0, (acc, s) => acc + s.latestMetrics!.cpuPct) / sampled.length;
    final avgMem = sampled.isEmpty ? 0.0 : sampled.fold<double>(0, (acc, s) => acc + s.latestMetrics!.memPct) / sampled.length;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            const Text('主机'),
            const SizedBox(width: 8),
            OpsStatusDot(
              color: app.isStandalone ? c.ok : (app.isRemoteOffline ? c.warn : c.ok),
              size: 8,
            ),
            if (app.isStandalone) ...[
              const SizedBox(width: 5),
              Text('单机', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textMuted)),
            ] else if (app.isRemoteOffline) ...[
              const SizedBox(width: 5),
              Text('本地降级', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.warn)),
            ],
          ],
        ),
        actions: [
          if (app.isAdmin)
            IconButton(
              tooltip: '添加与资产管理',
              onPressed: _showManageSheet,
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
        onRefresh: () => ref.read(appProvider.notifier).refreshAll(),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
          children: [
            // Compact cluster summary strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              decoration: BoxDecoration(
                color: c.bgSurface,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  OpsStatusDot(color: onlineCount == app.servers.length && app.servers.isNotEmpty ? c.ok : c.brand, size: 8),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Text(
                            '在线 $onlineCount/${app.servers.length}',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: c.textPrimary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          Text('  ·  ', style: TextStyle(color: c.textMuted)),
                          Text(
                            'CPU ${avgCpu.toStringAsFixed(0)}%',
                            style: TextStyle(
                              fontSize: 13,
                              color: avgCpu >= 80 ? c.warn : c.textSecondary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                          Text('  ·  ', style: TextStyle(color: c.textMuted)),
                          Text(
                            '内存 ${avgMem.toStringAsFixed(0)}%',
                            style: TextStyle(
                              fontSize: 13,
                              color: avgMem >= 85 ? c.warn : c.textSecondary,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (app.activeAlerts.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      borderRadius: BorderRadius.circular(999),
                      onTap: widget.onOpenAlerts,
                      child: OpsStatusBadge(
                        label: '${app.activeAlerts.length} 告警',
                        color: c.crit,
                        backgroundColor: c.critSoft,
                        icon: Icons.warning_amber_rounded,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Search bar
            TextField(
              decoration: InputDecoration(
                hintText: '搜索主机名称或 IP 地址...',
                prefixIcon: Icon(Icons.search_rounded, size: 20, color: c.textMuted),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
              onChanged: (v) => setState(() => _search = v),
            ),

            // Horizontal group filter pills
            if (app.groups.isNotEmpty) ...[
              const SizedBox(height: 10),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    _GroupPill(
                      label: '全部 (${app.servers.length})',
                      selected: _selectedGroupId.isEmpty,
                      onTap: () => setState(() => _selectedGroupId = ''),
                    ),
                    const SizedBox(width: 8),
                    for (final g in app.groups) ...[
                      _GroupPill(
                        label: '${g['name'] ?? ''} (${app.servers.where((s) => s.groupId == g['id']).length})',
                        selected: _selectedGroupId == (g['id'] as String? ?? ''),
                        onTap: () => setState(() => _selectedGroupId = g['id'] as String? ?? ''),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            if (filtered.isEmpty)
              OpsEmptyState(
                icon: Icons.dns_outlined,
                title: app.servers.isEmpty ? '尚未添加主机' : '没有匹配的主机',
                subtitle: app.servers.isEmpty
                    ? '先创建 SSH 凭证或直接添加本机宿主机，即可开始实时监控与运维。'
                    : '尝试清空搜索关键词或切换其他分组。',
                action: app.servers.isEmpty && app.isAdmin
                    ? FilledButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(fullscreenDialog: true, builder: (_) => const ServerFormScreen()),
                        ),
                        icon: const Icon(Icons.add_rounded),
                        label: const Text('添加第一台主机'),
                      )
                    : null,
              )
            else
              LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 680) {
                    return Column(
                      children: [
                        for (var i = 0; i < filtered.length; i++) ...[
                          _buildHostCard(context, filtered[i], app),
                          if (i < filtered.length - 1) const SizedBox(height: 10),
                        ],
                      ],
                    );
                  }
                  final cols = constraints.maxWidth >= 1060 ? 3 : 2;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final s in filtered)
                        SizedBox(
                          width: (constraints.maxWidth - 12 * (cols - 1)) / cols,
                          child: _buildHostCard(context, s, app),
                        ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHostCard(BuildContext context, ServerItem s, AppState app) {
    final c = OpsColors.of(context);
    final m = s.latestMetrics;

    return Material(
      color: c.bgSurface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => ServerDetailScreen(
              server: s,
              onOpenWorkspace: widget.onOpenWorkspace,
            ),
          ),
        ),
        onLongPress: (app.canOperate || app.isAdmin) ? () => _showServerActions(s, app) : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 13, 12, 13),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  OpsStatusDot.server(context, s.status, size: 9),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                s.name,
                                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: c.bgElevated,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                serverOSLabel(s),
                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: c.textSecondary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${serverEndpointLabel(s)}${s.osInfo.isNotEmpty ? ' · ${s.osInfo}' : ''}',
                          style: TextStyle(
                            fontSize: 12,
                            color: c.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (app.canOperate) ...[
                    const SizedBox(width: 8),
                    IconButton.filledTonal(
                      style: IconButton.styleFrom(
                        backgroundColor: c.brandSoft,
                        foregroundColor: c.brand,
                        minimumSize: const Size(40, 40),
                      ),
                      tooltip: '打开终端',
                      onPressed: () {
                        HapticFeedback.lightImpact();
                        widget.onOpenWorkspace(s.id);
                      },
                      icon: const Icon(Icons.terminal_rounded, size: 19),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              if (m != null)
                Row(
                  children: [
                    Expanded(child: OpsMiniBar(label: 'CPU', pct: m.cpuPct)),
                    const SizedBox(width: 12),
                    Expanded(child: OpsMiniBar(label: '内存', pct: m.memPct, color: m.memPct >= 85 ? c.crit : c.ok)),
                    const SizedBox(width: 12),
                    Expanded(child: OpsMiniBar(label: '磁盘', pct: m.diskPct, color: m.diskPct >= 85 ? c.crit : c.info)),
                  ],
                )
              else
                Text(
                  s.status == 'offline' ? 'SSH 连接不可达，点击查看详情' : '等待首次 SSH 采样...',
                  style: TextStyle(fontSize: 12.5, color: s.status == 'offline' ? c.crit : c.textMuted),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GroupPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _GroupPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Material(
      color: selected ? c.brandSoft : c.bgSurface,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected ? c.brand : c.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
