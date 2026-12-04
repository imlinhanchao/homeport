import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';

/// Compact status bar rendered below the terminal viewport showing live CPU,
/// memory, disk, and network throughput for the active server.
class TerminalMetricsBar extends ConsumerStatefulWidget {
  final String serverId;
  final bool connected;

  const TerminalMetricsBar({
    super.key,
    required this.serverId,
    required this.connected,
  });

  @override
  ConsumerState<TerminalMetricsBar> createState() => _TerminalMetricsBarState();
}

class _TerminalMetricsBarState extends ConsumerState<TerminalMetricsBar> {
  Timer? _pollTimer;
  bool _collecting = false;
  bool _showSpinner = false;

  @override
  void initState() {
    super.initState();
    _setupPolling();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final server = _findServer(ref.read(appProvider).servers);
      if (server?.latestMetrics == null) {
        _collectOnce();
      }
    });
  }

  @override
  void didUpdateWidget(covariant TerminalMetricsBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.serverId != widget.serverId || oldWidget.connected != widget.connected) {
      _setupPolling();
      if (oldWidget.serverId != widget.serverId) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final server = _findServer(ref.read(appProvider).servers);
          if (server?.latestMetrics == null) {
            _collectOnce();
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  ServerItem? _findServer(List<ServerItem> servers) {
    for (final s in servers) {
      if (s.id == widget.serverId) return s;
    }
    return null;
  }

  void _setupPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!widget.connected) return;
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted) return;
      // In remote-server mode, WebSocket /api/v1/ws/events pushes metrics;
      // in standalone mode we poll over the pooled SSH connection.
      if (!ref.read(appProvider).useRemoteServer) {
        _collectOnce();
      }
    });
  }

  Future<void> _collectOnce({bool showSpinner = false}) async {
    if (_collecting || widget.serverId.isEmpty) return;
    final state = ref.read(appProvider);
    if (_findServer(state.servers) == null) return;
    if (!widget.connected && !state.useRemoteServer) return;
    _collecting = true;
    if (showSpinner) {
      setState(() => _showSpinner = true);
    }
    try {
      await ref.read(appProvider.notifier).ops.collectNow(widget.serverId);
    } catch (_) {
      // Ignore transient collection errors in the status bar.
    } finally {
      _collecting = false;
      if (mounted && _showSpinner) {
        setState(() => _showSpinner = false);
      }
    }
  }

  Color _pctColor(OpsColors c, double pct) {
    if (pct >= 90) return c.crit;
    if (pct >= 70) return c.warn;
    return Colors.white.withValues(alpha: 0.92);
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final metrics = ref.watch(
      appProvider.select((s) => _findServer(s.servers)?.latestMetrics),
    );
    const monoStyle = TextStyle(
      fontSize: 11,
      fontFamily: 'monospace',
      fontFeatures: [FontFeature.tabularFigures()],
      color: Colors.white70,
    );

    return Container(
      key: const Key('terminal_metrics_bar'),
      height: 30,
      decoration: BoxDecoration(
        color: c.terminalBg,
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [
                if (metrics == null)
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.memory_rounded, size: 12, color: Colors.white.withValues(alpha: 0.5)),
                        const SizedBox(width: 5),
                        Text(
                          '等待采集系统指标...',
                          style: monoStyle.copyWith(color: Colors.white.withValues(alpha: 0.55)),
                        ),
                      ],
                    ),
                  )
                else ...[
                  _metricItem(
                    icon: Icons.memory_rounded,
                    label: 'CPU',
                    value: '${metrics.cpuPct.toStringAsFixed(1)}%',
                    valueColor: _pctColor(c, metrics.cpuPct),
                    extra: 'L ${metrics.load1.toStringAsFixed(2)}',
                  ),
                  _divider(),
                  _metricItem(
                    icon: Icons.sd_storage_rounded,
                    label: '内存',
                    value: '${metrics.memPct.toStringAsFixed(1)}%',
                    valueColor: _pctColor(c, metrics.memPct),
                    extra: '${formatBytes(metrics.memUsed)}/${formatBytes(metrics.memTotal)}',
                  ),
                  _divider(),
                  _metricItem(
                    icon: Icons.storage_rounded,
                    label: '磁盘',
                    value: '${metrics.diskPct.toStringAsFixed(1)}%',
                    valueColor: _pctColor(c, metrics.diskPct),
                    extra: '${formatBytes(metrics.diskUsed)}/${formatBytes(metrics.diskTotal)}',
                  ),
                  _divider(),
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.swap_vert_rounded, size: 13, color: Colors.white.withValues(alpha: 0.65)),
                        const SizedBox(width: 4),
                        Text(
                          '↓${formatRate(metrics.netRxBps)}',
                          style: monoStyle.copyWith(color: c.info, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '↑${formatRate(metrics.netTxBps)}',
                          style: monoStyle.copyWith(color: c.ok, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          InkWell(
            key: const Key('terminal_metrics_refresh_btn'),
            onTap: _collecting ? null : () => _collectOnce(showSpinner: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: _showSpinner
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 1.6, color: Colors.white54),
                    )
                  : Icon(Icons.refresh_rounded, size: 14, color: Colors.white.withValues(alpha: 0.65)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _divider() {
    return Center(
      child: Container(
        width: 1,
        height: 12,
        margin: const EdgeInsets.symmetric(horizontal: 9),
        color: Colors.white.withValues(alpha: 0.10),
      ),
    );
  }

  Widget _metricItem({
    required IconData icon,
    required String label,
    required String value,
    required Color valueColor,
    String? extra,
  }) {
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12.5, color: Colors.white.withValues(alpha: 0.65)),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.65)),
          ),
          const SizedBox(width: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 11,
              fontFamily: 'monospace',
              fontFeatures: const [FontFeature.tabularFigures()],
              fontWeight: FontWeight.w700,
              color: valueColor,
            ),
          ),
          if (extra != null) ...[
            const SizedBox(width: 4),
            Text(
              extra,
              style: TextStyle(
                fontSize: 10.5,
                fontFamily: 'monospace',
                fontFeatures: const [FontFeature.tabularFigures()],
                color: Colors.white.withValues(alpha: 0.5),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
