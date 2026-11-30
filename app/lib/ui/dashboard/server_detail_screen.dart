import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';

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
    try {
      await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/${widget.server.id}/collect');
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('采样失败: $e')));
      }
    }
  }

  List<FlSpot> _spots(String rawKey, String rollupKey) {
    final key = _resolution == 'raw' ? rawKey : rollupKey;
    final out = <FlSpot>[];
    for (var i = 0; i < _points.length; i++) {
      final v = (_points[i][key] as num?)?.toDouble() ?? 0;
      out.add(FlSpot(i.toDouble(), v));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.server.name),
        actions: [
          if (ref.watch(appProvider).canOperate)
            IconButton(onPressed: _collectNow, icon: const Icon(Icons.bolt), tooltip: '立即采样'),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${widget.server.host}:${widget.server.port} · ${widget.server.osInfo}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text('Kernel: ${widget.server.kernelInfo} · CPU: ${widget.server.cpuModel} (${widget.server.cpuCores}C)',
                      style: const TextStyle(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 12),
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
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            _chartCard('CPU 使用率 (%)', _spots('cpu_pct', 'cpu_avg'), const Color(0xFF38BDF8), maxY: 100),
            const SizedBox(height: 12),
            _chartCard('内存使用率 (%)', _spots('mem_pct', 'mem_avg'), const Color(0xFF10B981), maxY: 100),
            const SizedBox(height: 12),
            _chartCard('Load 1 负载', _spots('load1', 'load1_avg'), const Color(0xFFF59E0B)),
            const SizedBox(height: 12),
            if (_latest != null && _latest!.disks.isNotEmpty)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('磁盘挂载点', style: TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      ..._latest!.disks.map((d) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(child: Text('${d.mount} (${d.filesystem})', style: const TextStyle(fontSize: 12))),
                                Text('${formatBytes(d.usedBytes)} / ${formatBytes(d.totalBytes)} (${d.usedPct}%)',
                                    style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()])),
                              ],
                            ),
                          )),
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _chartCard(String title, List<FlSpot> spots, Color color, {double? maxY}) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
            const SizedBox(height: 12),
            SizedBox(
              height: 170,
              child: spots.isEmpty
                  ? const Center(child: Text('暂无该时间段采样数据', style: TextStyle(fontSize: 12, color: Colors.grey)))
                  : LineChart(
                      LineChartData(
                        minY: 0,
                        maxY: maxY,
                        gridData: FlGridData(show: true, drawVerticalLine: false),
                        titlesData: const FlTitlesData(
                          topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 36)),
                        ),
                        borderData: FlBorderData(show: false),
                        lineBarsData: [
                          LineChartBarData(
                            spots: spots,
                            isCurved: true,
                            color: color,
                            barWidth: 2,
                            dotData: const FlDotData(show: false),
                            belowBarData: BarAreaData(show: true, color: color.withValues(alpha: 0.12)),
                          ),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
