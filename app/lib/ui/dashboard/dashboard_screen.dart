import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import 'server_detail_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  final void Function(String serverId, {bool openAgent}) onOpenWorkspace;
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
    final filtered = app.servers.where((s) {
      if (_selectedGroupId.isNotEmpty && s.groupId != _selectedGroupId) return false;
      if (_search.isNotEmpty) {
        final q = _search.toLowerCase();
        return s.name.toLowerCase().contains(q) || s.host.toLowerCase().contains(q);
      }
      return true;
    }).toList();

    final onlineCount = app.servers.where((s) => s.status == 'online').length;

    return RefreshIndicator(
      onRefresh: () => ref.read(appProvider.notifier).refreshAll(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _kpiCard(context, '主机总数', '${app.servers.length}', '在线 $onlineCount'),
              _kpiCard(context, '活跃告警', '${app.activeAlerts.length}', app.activeAlerts.isEmpty ? '系统正常' : '需关注',
                  valueColor: app.activeAlerts.isEmpty ? Colors.greenAccent : Colors.redAccent),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('全部'),
                        selected: _selectedGroupId.isEmpty,
                        onSelected: (_) => setState(() => _selectedGroupId = ''),
                      ),
                      const SizedBox(width: 6),
                      ...app.groups.map((g) => Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(g['name'] as String? ?? ''),
                              selected: _selectedGroupId == g['id'],
                              onSelected: (_) => setState(() => _selectedGroupId = g['id'] as String),
                            ),
                          )),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 160,
                child: TextField(
                  decoration: const InputDecoration(hintText: '搜索主机...', isDense: true, prefixIcon: Icon(Icons.search, size: 18)),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (filtered.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: Text('暂无服务器，请前往「主机」页添加 SSH 凭证与服务器')),
              ),
            )
          else
            LayoutBuilder(
              builder: (context, c) {
                final cols = c.maxWidth >= 1000 ? 3 : (c.maxWidth >= 640 ? 2 : 1);
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    mainAxisExtent: 220,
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

  Widget _kpiCard(BuildContext context, String label, String value, String sub, {Color? valueColor}) {
    return SizedBox(
      width: 180,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 4),
              Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: valueColor, fontFeatures: const [FontFeature.tabularFigures()])),
              Text(sub, style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _serverCard(BuildContext context, ServerItem s, bool canOperate) {
    final m = s.latestMetrics;
    final statusColor = s.status == 'online' ? Colors.greenAccent : (s.status == 'offline' ? Colors.redAccent : Colors.grey);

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
                  Container(width: 9, height: 9, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis)),
                  if (canOperate) ...[
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: '打开终端',
                      icon: const Icon(Icons.terminal, size: 18),
                      onPressed: () => widget.onOpenWorkspace(s.id),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'AI 伴随诊断',
                      icon: const Icon(Icons.smart_toy_outlined, size: 18),
                      onPressed: () => widget.onOpenWorkspace(s.id, openAgent: true),
                    ),
                  ],
                ],
              ),
              Text('${s.host}:${s.port} ${s.osInfo}', style: const TextStyle(fontSize: 11, color: Colors.grey), overflow: TextOverflow.ellipsis),
              const SizedBox(height: 10),
              if (m != null) ...[
                _meterBar('CPU (${s.cpuCores}C)', m.cpuPct, 'Load ${m.load1.toStringAsFixed(2)}'),
                const SizedBox(height: 6),
                _meterBar('内存', m.memPct, '${formatBytes(m.memUsed)} / ${formatBytes(m.memTotal)}'),
                const SizedBox(height: 6),
                _meterBar('磁盘', m.diskPct, '${formatBytes(m.diskUsed)} / ${formatBytes(m.diskTotal)}'),
              ] else
                const Expanded(child: Center(child: Text('等待首次采样...', style: TextStyle(fontSize: 12, color: Colors.grey)))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _meterBar(String label, double pct, String right) {
    final c = pct >= 85 ? Colors.redAccent : (pct >= 70 ? Colors.amber : const Color(0xFF38BDF8));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 11, color: Colors.grey)),
            Text('$right (${pct.toStringAsFixed(1)}%)', style: const TextStyle(fontSize: 11, fontFeatures: [FontFeature.tabularFigures()])),
          ],
        ),
        const SizedBox(height: 3),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (pct / 100).clamp(0.0, 1.0),
            minHeight: 5,
            color: c,
            backgroundColor: Colors.white.withValues(alpha: 0.08),
          ),
        ),
      ],
    );
  }
}
