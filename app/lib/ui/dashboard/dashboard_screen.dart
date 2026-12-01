import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';
import 'server_detail_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final void Function(String serverId, {bool openAgent, bool openSftp}) onOpenWorkspace;
  const DashboardScreen({super.key, required this.onOpenWorkspace});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  String _selectedGroupId = '';
  String _search = '';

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
    final offlineCount = app.servers.where((s) => s.status == 'offline').length;
    final sampled = app.servers.where((s) => s.latestMetrics != null).toList();
    final avgCpu = sampled.isEmpty ? 0.0 : sampled.fold<double>(0, (acc, s) => acc + s.latestMetrics!.cpuPct) / sampled.length;
    final avgMem = sampled.isEmpty ? 0.0 : sampled.fold<double>(0, (acc, s) => acc + s.latestMetrics!.memPct) / sampled.length;

    return RefreshIndicator(
      onRefresh: () => ref.read(appProvider.notifier).refreshAll(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final kpiCols = box.maxWidth >= 900 ? 4 : 2;
              return GridView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: kpiCols,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 118,
                ),
                children: [
                  OpsKpiTile(
                    label: '纳管主机总数',
                    value: '${app.servers.length}',
                    subtitle: '在线 $onlineCount / 离线 $offlineCount',
                    icon: Icons.dns_outlined,
                    accentColor: c.accent,
                  ),
                  OpsKpiTile(
                    label: '活跃告警',
                    value: '${app.activeAlerts.length}',
                    subtitle: app.activeAlerts.isEmpty ? '全集群正常' : '请及时排查处理',
                    icon: Icons.notifications_active_outlined,
                    accentColor: app.activeAlerts.isEmpty ? c.ok : c.crit,
                  ),
                  OpsKpiTile(
                    label: '集群平均 CPU',
                    value: '${avgCpu.toStringAsFixed(1)}%',
                    subtitle: 'SSH 无侵入采样',
                    icon: Icons.memory_outlined,
                    accentColor: avgCpu >= 80 ? c.warn : c.accent,
                  ),
                  OpsKpiTile(
                    label: '集群平均内存',
                    value: '${avgMem.toStringAsFixed(1)}%',
                    subtitle: '含 30 天历史归档',
                    icon: Icons.storage_outlined,
                    accentColor: avgMem >= 85 ? c.warn : c.ok,
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.spaceBetween,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        ChoiceChip(
                          label: Text('全部 (${app.servers.length})'),
                          selected: _selectedGroupId.isEmpty,
                          onSelected: (_) => setState(() => _selectedGroupId = ''),
                        ),
                        const SizedBox(width: 8),
                        ...app.groups.map((g) {
                          final gid = g['id'] as String? ?? '';
                          final count = app.servers.where((s) => s.groupId == gid).length;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('${g['name'] ?? ''} ($count)'),
                              selected: _selectedGroupId == gid,
                              onSelected: (_) => setState(() => _selectedGroupId = gid),
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 220,
                    child: TextField(
                      decoration: const InputDecoration(
                        hintText: '搜索主机名 / IP...',
                        isDense: true,
                        prefixIcon: Icon(Icons.search, size: 18),
                      ),
                      onChanged: (v) => setState(() => _search = v),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (filtered.isEmpty)
            const OpsEmptyState(
              icon: Icons.dns_outlined,
              title: '暂无匹配服务器',
              subtitle: '请前往「主机与凭证」选项卡添加 SSH 凭证并纳管你的 Linux / macOS / Windows 服务器。',
            )
          else
            LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 1060 ? 3 : (constraints.maxWidth >= 660 ? 2 : 1);
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: 266,
                  ),
                  itemCount: filtered.length,
                  itemBuilder: (_, i) => _serverCard(context, filtered[i], app.canOperate),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _serverCard(BuildContext context, ServerItem s, bool canOperate) {
    final c = OpsColors.of(context);
    final m = s.latestMetrics;

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ServerDetailScreen(server: s))),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            s.name,
                            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        OpsStatusBadge.serverStatus(context, s.status),
                        const SizedBox(width: 6),
                        OpsStatusBadge(label: serverOSLabel(s), color: c.textSecondary, backgroundColor: c.bgSubtle),
                      ],
                    ),
                  ),
                  if (canOperate) ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '打开终端',
                      icon: Icon(Icons.terminal, size: 19, color: c.accent),
                      onPressed: () => widget.onOpenWorkspace(s.id),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'SFTP 文件',
                      icon: Icon(Icons.folder_open_outlined, size: 19, color: c.textSecondary),
                      onPressed: () => widget.onOpenWorkspace(s.id, openSftp: true),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'AI 诊断',
                      icon: Icon(Icons.smart_toy_outlined, size: 19, color: c.textSecondary),
                      onPressed: () => widget.onOpenWorkspace(s.id, openAgent: true),
                    ),
                  ],
                ],
              ),
              Text(
                '${serverEndpointLabel(s)}${s.osInfo.isNotEmpty ? ' · ${s.osInfo}' : ''}',
                style: TextStyle(fontSize: 12, color: c.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              if (m != null) ...[
                OpsMetricBar(label: 'CPU (${s.cpuCores}C)', pct: m.cpuPct, detail: 'Load ${m.load1.toStringAsFixed(2)}'),
                const SizedBox(height: 8),
                OpsMetricBar(label: '内存', pct: m.memPct, detail: '${formatBytes(m.memUsed)} / ${formatBytes(m.memTotal)}'),
                const SizedBox(height: 8),
                OpsMetricBar(label: '磁盘', pct: m.diskPct, detail: '${formatBytes(m.diskUsed)} / ${formatBytes(m.diskTotal)}'),
                const Spacer(),
                Divider(height: 12, color: c.borderSubtle),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '↓ ${formatRate(m.netRxBps)} / ↑ ${formatRate(m.netTxBps)}',
                      style: TextStyle(fontSize: 11, color: c.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                    Text(
                      'Up ${formatUptime(m.uptimeSec)}',
                      style: TextStyle(fontSize: 11, color: c.textMuted, fontFeatures: const [FontFeature.tabularFigures()]),
                    ),
                  ],
                ),
              ] else
                Expanded(
                  child: Center(
                    child: Text('等待首次 SSH 采样...', style: TextStyle(fontSize: 13, color: c.textMuted)),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
