import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl = TabController(length: 3, vsync: this);
  List<Map<String, dynamic>> _rules = [];
  List<Map<String, dynamic>> _channels = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(appProvider.notifier).api;
    try {
      final r = await api.request('GET', '/api/v1/alert-rules') as List;
      List ch = [];
      if (ref.read(appProvider).canOperate) {
        ch = await api.request('GET', '/api/v1/notification-channels') as List;
      }
      if (mounted) {
        setState(() {
          _rules = r.cast<Map<String, dynamic>>();
          _channels = ch.cast<Map<String, dynamic>>();
        });
      }
    } catch (_) {}
  }

  static const Map<String, Map<String, dynamic>> _metricPresets = {
    'cpu_pct': {'name': 'CPU 使用率过高告警', 'op': '>', 'threshold': '85', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': '%'},
    'mem_pct': {'name': '内存使用率过高告警', 'op': '>', 'threshold': '85', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': '%'},
    'disk_pct': {'name': '磁盘空间不足告警', 'op': '>', 'threshold': '90', 'dur': 120, 'cool': 1800, 'sev': 'critical', 'unit': '%'},
    'load1': {'name': '1分钟系统负载过高告警', 'op': '>', 'threshold': '4', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': ''},
    'load5': {'name': '5分钟系统负载过高告警', 'op': '>', 'threshold': '3', 'dur': 120, 'cool': 300, 'sev': 'warning', 'unit': ''},
    'net_rx_bps': {'name': '入站带宽突增告警', 'op': '>', 'threshold': '52428800', 'dur': 30, 'cool': 300, 'sev': 'warning', 'unit': 'B/s'},
    'net_tx_bps': {'name': '出站带宽突增告警', 'op': '>', 'threshold': '52428800', 'dur': 30, 'cool': 300, 'sev': 'warning', 'unit': 'B/s'},
    'offline': {'name': '服务器 SSH 离线告警', 'op': '==', 'threshold': '1', 'dur': 30, 'cool': 600, 'sev': 'critical', 'unit': '1=离线'},
  };

  void _showRuleDialog() {
    var metric = 'cpu_pct';
    var preset = _metricPresets[metric]!;
    final nameCtrl = TextEditingController(text: preset['name'] as String);
    final thresholdCtrl = TextEditingController(text: preset['threshold'] as String);
    var op = preset['op'] as String;
    var dur = preset['dur'] as int;
    var cool = preset['cool'] as int;
    var sev = preset['sev'] as String;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final unit = (_metricPresets[metric]?['unit'] as String?) ?? '';
          return AlertDialog(
            title: const Text('新建全局告警规则'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '规则名称')),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: metric,
                  decoration: const InputDecoration(labelText: '指标'),
                  items: const [
                    DropdownMenuItem(value: 'cpu_pct', child: Text('CPU %')),
                    DropdownMenuItem(value: 'mem_pct', child: Text('内存 %')),
                    DropdownMenuItem(value: 'disk_pct', child: Text('磁盘 %')),
                    DropdownMenuItem(value: 'load1', child: Text('Load 1')),
                    DropdownMenuItem(value: 'load5', child: Text('Load 5')),
                    DropdownMenuItem(value: 'net_rx_bps', child: Text('入站速率 B/s')),
                    DropdownMenuItem(value: 'net_tx_bps', child: Text('出站速率 B/s')),
                    DropdownMenuItem(value: 'offline', child: Text('SSH 离线')),
                  ],
                  onChanged: (v) {
                    final next = v ?? 'cpu_pct';
                    final p = _metricPresets[next]!;
                    final isPresetName = nameCtrl.text.trim().isEmpty ||
                        _metricPresets.values.any((e) => e['name'] == nameCtrl.text.trim());
                    setS(() {
                      metric = next;
                      op = p['op'] as String;
                      thresholdCtrl.text = p['threshold'] as String;
                      dur = p['dur'] as int;
                      cool = p['cool'] as int;
                      sev = p['sev'] as String;
                      if (isPresetName) nameCtrl.text = p['name'] as String;
                    });
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    SizedBox(
                      width: 84,
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('op-$metric-$op'),
                        initialValue: op,
                        items: ['>', '>=', '<', '<=', '=='].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
                        onChanged: metric == 'offline' ? null : (v) => setS(() => op = v ?? '>'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: thresholdCtrl,
                        enabled: metric != 'offline',
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(labelText: unit.isNotEmpty ? '阈值 ($unit)' : '阈值'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text('默认持续防抖 ${dur}s · 冷却 ${cool}s · 级别 $sev', style: const TextStyle(fontSize: 11, color: Colors.grey)),
              ],
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () async {
                  await ref.read(appProvider.notifier).api.request('POST', '/api/v1/alert-rules', body: {
                    'name': nameCtrl.text.trim(),
                    'enabled': true,
                    'scope_type': 'global',
                    'metric': metric,
                    'operator': op,
                    'threshold': double.tryParse(thresholdCtrl.text) ?? 85,
                    'duration_sec': dur,
                    'cooldown_sec': cool,
                    'severity': sev,
                    'channel_ids': _channels.map((c) => c['id']).toList(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await _load();
                },
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showChannelDialog() {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加 Webhook 渠道'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '名称')),
            const SizedBox(height: 8),
            TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'Webhook URL')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              await ref.read(appProvider.notifier).api.request('POST', '/api/v1/notification-channels', body: {
                'name': nameCtrl.text.trim(),
                'type': 'webhook',
                'url': urlCtrl.text.trim(),
                'enabled': true,
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _load();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    return Column(
      children: [
        TabBar(
          controller: _tabCtrl,
          tabs: const [Tab(text: '告警事件'), Tab(text: '告警规则'), Tab(text: 'Webhook 渠道')],
        ),
        Expanded(
          child: TabBarView(
            controller: _tabCtrl,
            children: [
              ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: app.alerts.length,
                itemBuilder: (_, i) {
                  final a = app.alerts[i];
                  return Card(
                    child: ListTile(
                      leading: Icon(
                        a.status == 'firing' ? Icons.warning_rounded : Icons.check_circle,
                        color: a.status == 'firing' ? Colors.redAccent : Colors.greenAccent,
                      ),
                      title: Text('${a.serverName} · ${a.ruleName}'),
                      subtitle: Text(a.message),
                      trailing: (!a.acked && app.canOperate)
                          ? TextButton(
                              onPressed: () async {
                                await ref.read(appProvider.notifier).api.request('POST', '/api/v1/alerts/${a.id}/ack');
                                await ref.read(appProvider.notifier).refreshAll();
                              },
                              child: const Text('确认'),
                            )
                          : const Text('已确认', style: TextStyle(fontSize: 12, color: Colors.grey)),
                    ),
                  );
                },
              ),
              Scaffold(
                floatingActionButton: app.canOperate ? FloatingActionButton(onPressed: _showRuleDialog, child: const Icon(Icons.add)) : null,
                body: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _rules.length,
                  itemBuilder: (_, i) {
                    final r = _rules[i];
                    return Card(
                      child: ListTile(
                        title: Text(r['name'] as String? ?? ''),
                        subtitle: Text('${r['scope_type']} · ${r['metric']} ${r['operator']} ${r['threshold']}'),
                        trailing: app.canOperate
                            ? IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                onPressed: () async {
                                  await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/alert-rules/${r['id']}');
                                  await _load();
                                },
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
              Scaffold(
                floatingActionButton: app.isAdmin ? FloatingActionButton(onPressed: _showChannelDialog, child: const Icon(Icons.add)) : null,
                body: ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _channels.length,
                  itemBuilder: (_, i) {
                    final c = _channels[i];
                    return Card(
                      child: ListTile(
                        title: Text(c['name'] as String? ?? ''),
                        subtitle: Text(c['url'] as String? ?? ''),
                        trailing: app.isAdmin
                            ? IconButton(
                                icon: const Icon(Icons.send),
                                tooltip: '测试发送',
                                onPressed: () async {
                                  final res = await ref.read(appProvider.notifier).api.request('POST', '/api/v1/notification-channels/${c['id']}/test') as Map;
                                  if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(res['ok'] == true ? '测试发送成功' : '失败: ${res['error']}')));
                                  }
                                },
                              )
                            : null,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
