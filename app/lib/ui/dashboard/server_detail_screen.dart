import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../auth/connect_login_screen.dart';
import '../hosts/server_form_screen.dart';
import '../shared/ops_widgets.dart';
import '../workspace/agent_sheet.dart';
import '../workspace/sftp_sheet.dart';

class ServerDetailScreen extends ConsumerStatefulWidget {
  final ServerItem server;
  final void Function(String serverId, {bool openAgent, bool openSftp})? onOpenWorkspace;

  const ServerDetailScreen({
    super.key,
    required this.server,
    this.onOpenWorkspace,
  });

  @override
  ConsumerState<ServerDetailScreen> createState() => _ServerDetailScreenState();
}

class _ServerDetailScreenState extends ConsumerState<ServerDetailScreen> {
  String _range = '1h';
  String _resolution = 'raw';
  List<Map<String, dynamic>> _points = [];
  MetricsSample? _latest;
  bool _loading = true;
  bool _collecting = false;

  @override
  void initState() {
    super.initState();
    _latest = widget.server.latestMetrics;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ref.read(appProvider.notifier).ops.getServerDetailAndHistory(widget.server.id, _range);
      if (res.latest != null) _latest = res.latest;
      _resolution = res.resolution;
      _points = res.points;
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _collectNow() async {
    setState(() => _collecting = true);
    try {
      final sample = await ref.read(appProvider.notifier).ops.collectNow(widget.server.id);
      if (sample != null) _latest = sample;
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('即时采样完成')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('采样失败: $e')));
      }
    } finally {
      if (mounted) setState(() => _collecting = false);
    }
  }

  Future<void> _testSsh() async {
    try {
      final res = await ref.read(appProvider.notifier).ops.testServer(widget.server.id);
      if (!mounted) return;
      final ok = res['ok'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ok ? 'SSH 连通成功 (${res['latency_ms']}ms): ${res['uname']}' : '连接失败: ${res['error']}'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _deleteServer(ServerItem live) async {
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
              Text('删除主机', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确定删除主机「${live.name}」？此操作不可撤销。', style: TextStyle(fontSize: 14, color: c.textSecondary)),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: c.crit, foregroundColor: Colors.white),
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
    await ref.read(appProvider.notifier).ops.deleteServer(live.id);
    if (mounted) Navigator.of(context).pop();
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

  void _openAgentSheet(String serverId) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.85,
        child: CompanionAgentPanel(
          serverId: serverId,
          onInsertCommand: (_) {
            Navigator.pop(ctx);
            widget.onOpenWorkspace?.call(serverId);
          },
        ),
      ),
    );
  }

  List<FlSpot> _spots(String rawKey, String rollupKey, {double divisor = 1}) {
    final key = _resolution == 'raw' ? rawKey : rollupKey;
    final out = <FlSpot>[];
    for (var i = 0; i < _points.length; i++) {
      final v = ((_points[i][key] as num?)?.toDouble() ?? 0) / divisor;
      out.add(FlSpot(i.toDouble(), double.parse(v.toStringAsFixed(2))));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final app = ref.watch(appProvider);
    final live = app.servers.where((s) => s.id == widget.server.id).firstOrNull ?? widget.server;
    final sample = live.latestMetrics ?? _latest;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            OpsStatusDot.server(context, live.status, size: 9),
            const SizedBox(width: 8),
            Flexible(child: Text(live.name, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.more_horiz_rounded),
            onSelected: (action) {
              if (action == 'collect') {
                _collectNow();
              } else if (action == 'test') {
                _testSsh();
              } else if (action == 'edit') {
                Navigator.of(context).push(
                  MaterialPageRoute(fullscreenDialog: true, builder: (_) => ServerFormScreen(existing: live)),
                );
              } else if (action == 'delete') {
                _deleteServer(live);
              }
            },
            itemBuilder: (_) => [
              if (app.canOperate) const PopupMenuItem(value: 'collect', child: Text('立即采样')),
              if (app.canOperate) const PopupMenuItem(value: 'test', child: Text('测试 SSH 连通')),
              if (app.isAdmin) const PopupMenuItem(value: 'edit', child: Text('编辑主机配置')),
              if (app.isAdmin) PopupMenuItem(value: 'delete', child: Text('删除主机', style: TextStyle(color: c.crit))),
            ],
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            // 4-action ops dock
            if (app.canOperate) ...[
              Row(
                children: [
                  Expanded(
                    child: _DockButton(
                      icon: Icons.terminal_rounded,
                      label: '终端',
                      color: c.brand,
                      onTap: () {
                        HapticFeedback.lightImpact();
                        widget.onOpenWorkspace?.call(live.id);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DockButton(
                      icon: Icons.folder_open_rounded,
                      label: 'SFTP',
                      color: c.info,
                      onTap: () => _openSftpSheet(live.id),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DockButton(
                      icon: Icons.smart_toy_outlined,
                      label: 'AI 诊断',
                      color: c.ok,
                      onTap: () => _openAgentSheet(live.id),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _DockButton(
                      icon: Icons.bolt_rounded,
                      label: _collecting ? '采样中' : '采样',
                      color: c.warn,
                      loading: _collecting,
                      onTap: _collecting ? null : _collectNow,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
            ],

            // Hardware & live summary card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${serverEndpointLabel(live)} · ${live.osInfo.isEmpty ? serverOSLabel(live) : live.osInfo}',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.textPrimary),
                        ),
                      ),
                      OpsStatusBadge.serverStatus(context, live.status),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Kernel: ${live.kernelInfo.isEmpty ? '-' : live.kernelInfo} · ${live.cpuModel.isEmpty ? '-' : live.cpuModel} (${live.cpuCores}C)',
                    style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                  ),
                  if (sample != null) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OpsStatusBadge(label: 'CPU ${sample.cpuPct.toStringAsFixed(1)}%', color: c.brand, backgroundColor: c.brandSoft),
                        OpsStatusBadge(label: '内存 ${sample.memPct.toStringAsFixed(1)}%', color: c.ok, backgroundColor: c.okSoft),
                        OpsStatusBadge(
                          label: '↓ ${formatRate(sample.netRxBps)} / ↑ ${formatRate(sample.netTxBps)}',
                          color: c.textSecondary,
                          backgroundColor: c.bgElevated,
                        ),
                        OpsStatusBadge(label: 'Up ${formatUptime(sample.uptimeSec)}', color: c.textSecondary, backgroundColor: c.bgElevated),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),

            if (app.useRemoteServer) ...[
              // Time range segment bar
              MobileSegmentBar<String>(
                items: const [
                  (value: '1h', label: '1 小时'),
                  (value: '24h', label: '24 小时'),
                  (value: '7d', label: '7 天'),
                  (value: '30d', label: '30 天'),
                ],
                selected: _range,
                onChanged: (v) {
                  setState(() => _range = v);
                  _load();
                },
              ),
              const SizedBox(height: 12),
            ],

            if (_loading)
              const Center(child: Padding(padding: EdgeInsets.all(40), child: CircularProgressIndicator()))
            else ...[
              if (app.useRemoteServer) ...[
                _chartCard(context, 'CPU 使用率 (%)', _spots('cpu_pct', 'cpu_avg'), c.brand, maxY: 100),
                const SizedBox(height: 12),
                _chartCard(context, '内存使用率 (%)', _spots('mem_pct', 'mem_avg'), c.ok, maxY: 100),
                const SizedBox(height: 12),
                _chartCard(context, 'Load 1 系统负载', _spots('load1', 'load1_avg'), c.warn),
                const SizedBox(height: 12),
                _multiChartCard(
                  context,
                  '网络带宽速率 (KB/s)',
                  [
                    _ChartLine('Rx 下载', _spots('net_rx_bps', 'net_rx_avg', divisor: 1024), c.info),
                    _ChartLine('Tx 上传', _spots('net_tx_bps', 'net_tx_avg', divisor: 1024), c.brand),
                  ],
                ),
                const SizedBox(height: 14),
              ] else ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(14)),
                  child: Row(
                    children: [
                      Icon(Icons.timeline_rounded, size: 20, color: c.brand),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '当前为单机实时模式，连接远端母港 Server 可开启 24 小时持续采集与 30 天趋势曲线。',
                          style: TextStyle(fontSize: 12.5, color: c.textSecondary),
                        ),
                      ),
                      if (app.isStandalone)
                        TextButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(builder: (_) => const ConnectLoginScreen()),
                          ),
                          child: const Text('去连接'),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              if (sample != null && sample.disks.isNotEmpty)
                MobileGroupedSection(
                  header: '磁盘挂载点使用详情',
                  children: [
                    for (final d in sample.disks)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        child: OpsMetricBar(
                          label: '${d.mount} (${d.filesystem})',
                          pct: d.usedPct,
                          detail: '${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)}',
                        ),
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _chartCard(BuildContext context, String title, List<FlSpot> spots, Color color, {double? maxY}) {
    return _multiChartCard(context, title, [_ChartLine(title, spots, color)], maxY: maxY);
  }

  Widget _multiChartCard(BuildContext context, String title, List<_ChartLine> lines, {double? maxY}) {
    final c = OpsColors.of(context);
    final hasData = lines.any((l) => l.spots.isNotEmpty);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15, color: c.textPrimary))),
              if (lines.length > 1)
                Wrap(
                  spacing: 10,
                  children: lines
                      .map((l) => Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(width: 8, height: 8, decoration: BoxDecoration(color: l.color, shape: BoxShape.circle)),
                              const SizedBox(width: 4),
                              Text(l.label, style: TextStyle(fontSize: 12, color: c.textSecondary)),
                            ],
                          ))
                      .toList(),
                ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 170,
            child: !hasData
                ? Center(child: Text('暂无该时间段采样数据', style: TextStyle(fontSize: 13, color: c.textMuted)))
                : LineChart(
                    LineChartData(
                      minY: 0,
                      maxY: maxY,
                      lineTouchData: LineTouchData(
                        enabled: true,
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipColor: (_) => c.bgElevated,
                          getTooltipItems: (spots) => spots
                              .map((s) => LineTooltipItem(
                                    s.y.toStringAsFixed(1),
                                    TextStyle(color: s.bar.color ?? c.textPrimary, fontWeight: FontWeight.w600, fontSize: 12),
                                  ))
                              .toList(),
                        ),
                      ),
                      gridData: FlGridData(
                        show: true,
                        drawVerticalLine: false,
                        getDrawingHorizontalLine: (_) => FlLine(color: c.borderSubtle.withValues(alpha: 0.6), strokeWidth: 0.8),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            reservedSize: 38,
                            getTitlesWidget: (v, _) => Text(
                              v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1),
                              style: TextStyle(fontSize: 11, color: c.textMuted),
                            ),
                          ),
                        ),
                      ),
                      borderData: FlBorderData(show: false),
                      lineBarsData: lines
                          .map((l) => LineChartBarData(
                                spots: l.spots,
                                isCurved: true,
                                color: l.color,
                                barWidth: 2,
                                dotData: const FlDotData(show: false),
                                belowBarData: BarAreaData(show: true, color: l.color.withValues(alpha: 0.12)),
                              ))
                          .toList(),
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _DockButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final bool loading;
  final VoidCallback? onTap;

  const _DockButton({
    required this.icon,
    required this.label,
    required this.color,
    this.loading = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Material(
      color: c.bgSurface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                alignment: Alignment.center,
                child: loading
                    ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                    : Icon(icon, size: 19, color: color),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textPrimary),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChartLine {
  final String label;
  final List<FlSpot> spots;
  final Color color;
  _ChartLine(this.label, this.spots, this.color);
}
