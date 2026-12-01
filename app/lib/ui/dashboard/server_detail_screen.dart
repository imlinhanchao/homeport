import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class ServerDetailScreen extends ConsumerStatefulWidget {
  final ServerItem server;
  const ServerDetailScreen({super.key, required this.server});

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
      final api = ref.read(appProvider.notifier).api;
      final detail = await api.request('GET', '/api/v1/servers/${widget.server.id}') as Map<String, dynamic>;
      if (detail['latest_metrics'] != null) {
        _latest = MetricsSample.fromJson(detail['latest_metrics'] as Map<String, dynamic>);
      }
      final hist = await api.request('GET', '/api/v1/servers/${widget.server.id}/metrics/history?range=$_range') as Map<String, dynamic>;
      _resolution = hist['resolution'] as String? ?? 'raw';
      _points = ((hist['points'] as List?) ?? []).cast<Map<String, dynamic>>();
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _collectNow() async {
    setState(() => _collecting = true);
    try {
      await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/${widget.server.id}/collect');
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
    final canOperate = ref.watch(appProvider).canOperate;

    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Flexible(child: Text(widget.server.name, overflow: TextOverflow.ellipsis)),
            const SizedBox(width: 8),
            OpsStatusBadge.serverStatus(context, widget.server.status),
            const SizedBox(width: 6),
            OpsStatusBadge(label: serverOSLabel(widget.server), color: c.accent, backgroundColor: c.accentSoft),
          ],
        ),
        actions: [
          if (canOperate)
            IconButton(
              onPressed: _collecting ? null : _collectNow,
              icon: _collecting
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.bolt_rounded),
              tooltip: '立即采样',
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${widget.server.host}:${widget.server.port} · ${widget.server.osInfo.isEmpty ? serverOSLabel(widget.server) : widget.server.osInfo}',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Kernel: ${widget.server.kernelInfo.isEmpty ? '-' : widget.server.kernelInfo} · ${widget.server.cpuModel.isEmpty ? '-' : widget.server.cpuModel} (${widget.server.cpuCores}C)',
                    style: TextStyle(fontSize: 13, color: c.textSecondary),
                  ),
                  if (_latest != null) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        OpsStatusBadge(label: 'CPU ${_latest!.cpuPct.toStringAsFixed(1)}%', color: c.accent, backgroundColor: c.accentSoft),
                        OpsStatusBadge(label: '内存 ${_latest!.memPct.toStringAsFixed(1)}%', color: c.ok, backgroundColor: c.okSoft),
                        OpsStatusBadge(
                          label: '↓ ${formatRate(_latest!.netRxBps)} / ↑ ${formatRate(_latest!.netTxBps)}',
                          color: c.textSecondary,
                          backgroundColor: c.bgSubtle,
                        ),
                        OpsStatusBadge(label: 'Up ${formatUptime(_latest!.uptimeSec)}', color: c.textSecondary, backgroundColor: c.bgSubtle),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: '1h', label: Text('1h')),
                      ButtonSegment(value: '24h', label: Text('24h')),
                      ButtonSegment(value: '7d', label: Text('7d')),
                      ButtonSegment(value: '30d', label: Text('30d')),
                    ],
                    selected: {_range},
                    onSelectionChanged: (s) {
                      setState(() => _range = s.first);
                      _load();
                    },
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(36), child: CircularProgressIndicator()))
          else ...[
            _chartCard(context, 'CPU 使用率 (%)', _spots('cpu_pct', 'cpu_avg'), c.accent, maxY: 100),
            const SizedBox(height: 12),
            _chartCard(context, '内存使用率 (%)', _spots('mem_pct', 'mem_avg'), c.ok, maxY: 100),
            const SizedBox(height: 12),
            _chartCard(context, 'Load 1 系统负载', _spots('load1', 'load1_avg'), c.warn),
            const SizedBox(height: 12),
            _multiChartCard(
              context,
              '网络带宽速率 (KB/s)',
              [
                _ChartLine('Rx 下载', _spots('net_rx_bps', 'net_rx_avg', divisor: 1024), c.accent),
                _ChartLine('Tx 上传', _spots('net_tx_bps', 'net_tx_avg', divisor: 1024), c.warn),
              ],
            ),
            const SizedBox(height: 12),
            if (_latest != null && _latest!.disks.isNotEmpty)
              OpsSectionCard(
                title: '磁盘挂载点使用详情',
                subtitle: '实时 df 分区占用率',
                child: Column(
                  children: [
                    for (var i = 0; i < _latest!.disks.length; i++) ...[
                      OpsMetricBar(
                        label: '${_latest!.disks[i].mount} (${_latest!.disks[i].filesystem})',
                        pct: _latest!.disks[i].usedPct,
                        detail: '${formatBytes(_latest!.disks[i].usedBytes)} / ${formatBytes(_latest!.disks[i].totalBytes)}',
                      ),
                      if (i < _latest!.disks.length - 1) const SizedBox(height: 10),
                    ],
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _chartCard(BuildContext context, String title, List<FlSpot> spots, Color color, {double? maxY}) {
    return _multiChartCard(context, title, [_ChartLine(title, spots, color)], maxY: maxY);
  }

  Widget _multiChartCard(BuildContext context, String title, List<_ChartLine> lines, {double? maxY}) {
    final c = OpsColors.of(context);
    final hasData = lines.any((l) => l.spots.isNotEmpty);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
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
              height: 180,
              child: !hasData
                  ? Center(child: Text('暂无该时间段采样数据', style: TextStyle(fontSize: 13, color: c.textMuted)))
                  : LineChart(
                      LineChartData(
                        minY: 0,
                        maxY: maxY,
                        gridData: FlGridData(
                          show: true,
                          drawVerticalLine: false,
                          getDrawingHorizontalLine: (_) => FlLine(color: c.borderSubtle, strokeWidth: 1),
                        ),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(
                            sideTitles: SideTitles(
                              showTitles: true,
                              reservedSize: 40,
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
