import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl = TabController(length: 3, vsync: this);
  List<Map<String, dynamic>> _rules = [];
  List<Map<String, dynamic>> _channels = [];
  String _eventFilter = 'all';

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

  void _showRuleDialog({Map<String, dynamic>? existing}) {
    var metric = existing?['metric'] as String? ?? 'cpu_pct';
    var preset = _metricPresets[metric] ?? _metricPresets['cpu_pct']!;
    final nameCtrl = TextEditingController(text: existing?['name'] as String? ?? preset['name'] as String);
    final thresholdCtrl = TextEditingController(
      text: existing != null ? '${existing['threshold']}' : (preset['threshold'] as String),
    );
    var op = existing?['operator'] as String? ?? preset['op'] as String;
    var dur = (existing?['duration_sec'] as num?)?.toInt() ?? preset['dur'] as int;
    var cool = (existing?['cooldown_sec'] as num?)?.toInt() ?? preset['cool'] as int;
    var sev = existing?['severity'] as String? ?? preset['sev'] as String;
    var enabled = existing?['enabled'] as bool? ?? true;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = OpsColors.of(ctx);
          final unit = (_metricPresets[metric]?['unit'] as String?) ?? '';
          return AlertDialog(
            title: Text(existing == null ? '新建全局告警规则' : '编辑告警规则'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '规则名称')),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: metric,
                    decoration: const InputDecoration(labelText: '监控指标'),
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
                        if (existing == null && isPresetName) nameCtrl.text = p['name'] as String;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      SizedBox(
                        width: 88,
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
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text('持续防抖 ${dur}s · 冷却 ${cool}s · 级别 $sev', style: TextStyle(fontSize: 12, color: c.textMuted)),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用告警规则', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500)),
                    subtitle: Text('关闭后将暂停评估此规则', style: TextStyle(fontSize: 12, color: c.textMuted)),
                    value: enabled,
                    onChanged: (v) => setS(() => enabled = v),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
              FilledButton(
                onPressed: () async {
                  final body = {
                    'name': nameCtrl.text.trim(),
                    'enabled': enabled,
                    'scope_type': existing?['scope_type'] ?? 'global',
                    'scope_id': existing?['scope_id'] ?? '',
                    'metric': metric,
                    'operator': op,
                    'threshold': double.tryParse(thresholdCtrl.text) ?? 85,
                    'duration_sec': dur,
                    'cooldown_sec': cool,
                    'severity': sev,
                    'channel_ids': existing?['channel_ids'] ?? _channels.map((ch) => ch['id']).toList(),
                  };
                  if (existing == null) {
                    await ref.read(appProvider.notifier).api.request('POST', '/api/v1/alert-rules', body: body);
                  } else {
                    await ref.read(appProvider.notifier).api.request('PUT', '/api/v1/alert-rules/${existing['id']}', body: body);
                  }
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
    var enabled = true;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('添加 Webhook 渠道'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '渠道名称')),
              const SizedBox(height: 10),
              TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'Webhook URL')),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用通知渠道', style: TextStyle(fontSize: 14)),
                value: enabled,
                onChanged: (v) => setS(() => enabled = v),
              ),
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
                  'enabled': enabled,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _load();
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);
    final events = app.alerts.where((a) => _eventFilter == 'all' || a.status == _eventFilter).toList();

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
              ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'all', label: Text('全部')),
                            ButtonSegment(value: 'firing', label: Text('告警中')),
                            ButtonSegment(value: 'resolved', label: Text('已恢复')),
                          ],
                          selected: {_eventFilter},
                          onSelectionChanged: (s) => setState(() => _eventFilter = s.first),
                        ),
                      ),
                      if (app.canOperate && app.alerts.any((a) => !a.acked)) ...[
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () async {
                            await ref.read(appProvider.notifier).api.request('POST', '/api/v1/alerts/ack-all');
                            await ref.read(appProvider.notifier).refreshAll();
                          },
                          child: const Text('全部确认'),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (events.isEmpty)
                    const OpsEmptyState(
                      icon: Icons.notifications_none_rounded,
                      title: '暂无匹配的告警记录',
                      subtitle: '当前筛选条件下没有告警事件。',
                    )
                  else
                    for (final a in events) ...[
                      Card(
                        child: ListTile(
                          leading: Icon(
                            a.status == 'firing' ? Icons.warning_amber_rounded : Icons.check_circle_outline,
                            color: a.status == 'firing' ? c.crit : c.ok,
                          ),
                          title: Row(
                            children: [
                              Expanded(child: Text('${a.serverName} · ${a.ruleName}', overflow: TextOverflow.ellipsis)),
                              const SizedBox(width: 8),
                              OpsStatusBadge(
                                label: a.status == 'firing' ? '告警中' : '已恢复',
                                color: a.status == 'firing' ? c.crit : c.ok,
                                backgroundColor: a.status == 'firing' ? c.critSoft : c.okSoft,
                              ),
                            ],
                          ),
                          subtitle: Text(a.message, style: TextStyle(color: c.textSecondary)),
                          trailing: (!a.acked && app.canOperate)
                              ? TextButton(
                                  onPressed: () async {
                                    await ref.read(appProvider.notifier).api.request('POST', '/api/v1/alerts/${a.id}/ack');
                                    await ref.read(appProvider.notifier).refreshAll();
                                  },
                                  child: const Text('确认'),
                                )
                              : Text('已确认', style: TextStyle(fontSize: 12, color: c.textMuted)),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                ],
              ),
              Scaffold(
                floatingActionButton: app.canOperate
                    ? FloatingActionButton(onPressed: () => _showRuleDialog(), child: const Icon(Icons.add))
                    : null,
                body: _rules.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: OpsEmptyState(
                          icon: Icons.tune_rounded,
                          title: '暂无自定义告警规则',
                          subtitle: '支持 CPU、内存、磁盘、Load、网络带宽与 SSH 离线规则，点击右下角 + 新建。',
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _rules.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final r = _rules[i];
                          final enabled = r['enabled'] == true;
                          return Card(
                            child: ListTile(
                              title: Row(
                                children: [
                                  Expanded(child: Text(r['name'] as String? ?? '', overflow: TextOverflow.ellipsis)),
                                  OpsStatusBadge(
                                    label: enabled ? '已启用' : '已停用',
                                    color: enabled ? c.ok : c.textMuted,
                                    backgroundColor: enabled ? c.okSoft : c.bgSubtle,
                                  ),
                                ],
                              ),
                              subtitle: Text('${r['scope_type']} · ${r['metric']} ${r['operator']} ${r['threshold']}',
                                  style: TextStyle(color: c.textSecondary)),
                              trailing: app.canOperate
                                  ? Wrap(
                                      spacing: 2,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.edit_outlined),
                                          tooltip: '编辑',
                                          onPressed: () => _showRuleDialog(existing: r),
                                        ),
                                        IconButton(
                                          icon: Icon(Icons.delete_outline, color: c.crit),
                                          tooltip: '删除',
                                          onPressed: () async {
                                            await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/alert-rules/${r['id']}');
                                            await _load();
                                          },
                                        ),
                                      ],
                                    )
                                  : null,
                            ),
                          );
                        },
                      ),
              ),
              Scaffold(
                floatingActionButton: app.isAdmin ? FloatingActionButton(onPressed: _showChannelDialog, child: const Icon(Icons.add)) : null,
                body: _channels.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: OpsEmptyState(
                          icon: Icons.webhook_rounded,
                          title: '暂无 Webhook 通知渠道',
                          subtitle: '配置企业微信/飞书/Slack/自定义 Webhook 地址以接收实时告警推送。',
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _channels.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, i) {
                          final ch = _channels[i];
                          return Card(
                            child: ListTile(
                              title: Text(ch['name'] as String? ?? ''),
                              subtitle: Text(ch['url'] as String? ?? '', style: TextStyle(color: c.textSecondary)),
                              trailing: app.isAdmin
                                  ? Wrap(
                                      spacing: 2,
                                      children: [
                                        IconButton(
                                          icon: const Icon(Icons.send_rounded),
                                          tooltip: '测试发送',
                                          onPressed: () async {
                                            final res = await ref
                                                .read(appProvider.notifier)
                                                .api
                                                .request('POST', '/api/v1/notification-channels/${ch['id']}/test') as Map;
                                            if (context.mounted) {
                                              ScaffoldMessenger.of(context).showSnackBar(
                                                  SnackBar(content: Text(res['ok'] == true ? '测试发送成功' : '失败: ${res['error']}')));
                                            }
                                          },
                                        ),
                                        IconButton(
                                          icon: Icon(Icons.delete_outline, color: c.crit),
                                          tooltip: '删除',
                                          onPressed: () async {
                                            await ref
                                                .read(appProvider.notifier)
                                                .api
                                                .request('DELETE', '/api/v1/notification-channels/${ch['id']}');
                                            await _load();
                                          },
                                        ),
                                      ],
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
