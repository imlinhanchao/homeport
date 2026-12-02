import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../auth/connect_login_screen.dart';
import '../shared/ops_widgets.dart';

class AlertsScreen extends ConsumerStatefulWidget {
  final VoidCallback? onOpenSettings;

  const AlertsScreen({super.key, this.onOpenSettings});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  String _section = 'events';
  String _eventFilter = 'all';
  List<Map<String, dynamic>> _rules = [];
  List<Map<String, dynamic>> _channels = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final ops = ref.read(appProvider.notifier).ops;
    try {
      final r = await ops.listAlertRules();
      List<Map<String, dynamic>> ch = [];
      if (ref.read(appProvider).canOperate) {
        ch = await ops.listNotificationChannels();
      }
      if (mounted) {
        setState(() {
          _rules = r;
          _channels = ch;
        });
      }
    } catch (_) {}
  }

  Future<void> _checkAllLocal() async {
    await ref.read(appProvider.notifier).runStartupAlertCheck();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已完成全部主机告警检查')),
      );
    }
  }

  Future<void> _openRuleForm({Map<String, dynamic>? existing}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => AlertRuleFormScreen(existing: existing, channels: _channels),
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _toggleRule(Map<String, dynamic> r, bool enabled) async {
    final body = {
      'name': r['name'],
      'enabled': enabled,
      'scope_type': r['scope_type'] ?? 'global',
      'scope_id': r['scope_id'] ?? '',
      'metric': r['metric'],
      'operator': r['operator'],
      'threshold': r['threshold'],
      'duration_sec': r['duration_sec'],
      'cooldown_sec': r['cooldown_sec'],
      'severity': r['severity'],
      'channel_ids': r['channel_ids'] ?? const [],
    };
    await ref.read(appProvider.notifier).ops.updateAlertRule(r['id'] as String, body);
    await _load();
  }

  Future<void> _confirmDelete({
    required String title,
    required String message,
    required Future<void> Function() onDelete,
  }) async {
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
              Text(title, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text(message, style: TextStyle(fontSize: 14, color: c.textSecondary)),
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
    if (ok == true) {
      await onDelete();
    }
  }

  Future<void> _showAddChannelSheet() async {
    final nameCtrl = TextEditingController();
    final urlCtrl = TextEditingController();
    var enabled = true;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => Padding(
          padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('添加 Webhook 通知渠道', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 14),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: '渠道名称', hintText: '例如：运维飞书群')),
              const SizedBox(height: 12),
              TextField(controller: urlCtrl, decoration: const InputDecoration(labelText: 'Webhook URL')),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用通知渠道', style: TextStyle(fontSize: 14.5)),
                value: enabled,
                onChanged: (v) => setS(() => enabled = v),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () async {
                  await ref.read(appProvider.notifier).api.request('POST', '/api/v1/notification-channels', body: {
                    'name': nameCtrl.text.trim(),
                    'type': 'webhook',
                    'url': urlCtrl.text.trim(),
                    'enabled': enabled,
                  });
                  if (ctx.mounted) Navigator.pop(ctx, true);
                },
                child: const Text('保存渠道'),
              ),
            ],
          ),
        ),
      ),
    );
    if (ok == true) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);
    final events = app.alerts.where((a) => _eventFilter == 'all' || a.status == _eventFilter).toList();
    final hasUnacked = app.canOperate && app.alerts.any((a) => !a.acked);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: const Text('告警'),
        actions: [
          if (!app.useRemoteServer)
            IconButton(
              tooltip: '立即检测全部主机',
              onPressed: _checkAllLocal,
              icon: const Icon(Icons.radar_rounded),
            ),
          if (_section == 'events' && hasUnacked)
            TextButton(
              onPressed: () async {
                await ref.read(appProvider.notifier).ops.ackAllAlerts();
              },
              child: const Text('全部确认'),
            )
          else if (_section == 'rules' && app.canOperate)
            IconButton(
              tooltip: '新建规则',
              onPressed: () => _openRuleForm(),
              icon: const Icon(Icons.add_rounded),
            )
          else if (_section == 'channels' && app.isAdmin && app.useRemoteServer)
            IconButton(
              tooltip: '添加渠道',
              onPressed: _showAddChannelSheet,
              icon: const Icon(Icons.add_rounded),
            ),
          if (widget.onOpenSettings != null) ...[
            const SizedBox(width: 2),
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: MobileAvatarButton(
                username: app.user?.username ?? '',
                onTap: widget.onOpenSettings!,
              ),
            ),
          ] else
            const SizedBox(width: 8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(appProvider.notifier).refreshAll();
          await _load();
        },
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
          children: [
            MobileSegmentBar<String>(
              items: const [
                (value: 'events', label: '告警事件'),
                (value: 'rules', label: '告警规则'),
                (value: 'channels', label: '通知渠道'),
              ],
              selected: _section,
              onChanged: (v) => setState(() => _section = v),
            ),
            const SizedBox(height: 14),
            if (_section == 'events') ...[
              SizedBox(
                height: 34,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final opt in const [
                      (v: 'all', l: '全部'),
                      (v: 'firing', l: '告警中'),
                      (v: 'resolved', l: '已恢复'),
                    ]) ...[
                      Material(
                        color: _eventFilter == opt.v ? c.brandSoft : c.bgSurface,
                        borderRadius: BorderRadius.circular(999),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => setState(() => _eventFilter = opt.v),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            child: Text(
                              opt.l,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: _eventFilter == opt.v ? FontWeight.w600 : FontWeight.w500,
                                color: _eventFilter == opt.v ? c.brand : c.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (events.isEmpty)
                const OpsEmptyState(
                  icon: Icons.notifications_none_rounded,
                  title: '暂无匹配的告警记录',
                  subtitle: '当前筛选条件下没有告警事件。',
                )
              else
                MobileGroupedSection(
                  children: [
                    for (final a in events)
                      MobileGroupedRow(
                        icon: a.status == 'firing' ? Icons.warning_amber_rounded : Icons.check_circle_outline_rounded,
                        iconColor: a.status == 'firing' ? c.crit : c.ok,
                        title: '${a.serverName} · ${a.ruleName}',
                        subtitle: a.message,
                        trailing: (!a.acked && app.canOperate)
                            ? TextButton(
                                onPressed: () async {
                                  await ref.read(appProvider.notifier).ops.ackAlert(a.id);
                                },
                                child: const Text('确认'),
                              )
                            : OpsStatusBadge(
                                label: a.status == 'firing' ? (a.acked ? '已确认' : '告警中') : '已恢复',
                                color: a.status == 'firing' ? c.crit : c.ok,
                                backgroundColor: a.status == 'firing' ? c.critSoft : c.okSoft,
                              ),
                      ),
                  ],
                ),
            ] else if (_section == 'rules') ...[
              if (_rules.isEmpty)
                OpsEmptyState(
                  icon: Icons.tune_rounded,
                  title: '暂无自定义告警规则',
                  subtitle: '支持 CPU、内存、磁盘、Load、网络带宽与 SSH 离线规则。',
                  action: app.canOperate
                      ? FilledButton.icon(
                          onPressed: () => _openRuleForm(),
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('新建告警规则'),
                        )
                      : null,
                )
              else
                MobileGroupedSection(
                  header: '全局与主机规则 (${_rules.length})',
                  children: [
                    for (final r in _rules)
                      MobileGroupedRow(
                        icon: Icons.rule_rounded,
                        iconColor: (r['enabled'] == true) ? c.brand : c.textMuted,
                        title: r['name'] as String? ?? '',
                        subtitle: '${r['scope_type']} · ${r['metric']} ${r['operator']} ${r['threshold']}',
                        onTap: app.canOperate ? () => _openRuleForm(existing: r) : null,
                        onLongPress: app.canOperate
                            ? () => _confirmDelete(
                                  title: '删除告警规则',
                                  message: '确认删除规则「${r['name']}」？',
                                  onDelete: () async {
                                    await ref.read(appProvider.notifier).ops.deleteAlertRule(r['id'] as String);
                                    await _load();
                                  },
                                )
                            : null,
                        trailing: app.canOperate
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Switch(
                                    value: r['enabled'] == true,
                                    onChanged: (v) => _toggleRule(r, v),
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.crit),
                                    onPressed: () => _confirmDelete(
                                      title: '删除告警规则',
                                      message: '确认删除规则「${r['name']}」？',
                                      onDelete: () async {
                                        await ref.read(appProvider.notifier).ops.deleteAlertRule(r['id'] as String);
                                        await _load();
                                      },
                                    ),
                                  ),
                                ],
                              )
                            : null,
                      ),
                  ],
                ),
            ] else if (!app.useRemoteServer) ...[
              OpsEmptyState(
                icon: Icons.cloud_off_rounded,
                title: 'Webhook 通知需要连接母港 Server',
                subtitle: '单机模式会在打开 App 时自动检查主机阈值；如需 24 小时后台监控与企业微信/飞书/Slack 推送，请连接远端 Server。',
                action: app.isStandalone
                    ? FilledButton.icon(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute(builder: (_) => const ConnectLoginScreen()),
                        ),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('连接母港 Server'),
                      )
                    : null,
              ),
            ] else ...[
              if (_channels.isEmpty)
                OpsEmptyState(
                  icon: Icons.webhook_rounded,
                  title: '暂无 Webhook 通知渠道',
                  subtitle: '配置企业微信 / 飞书 / Slack / 自定义 Webhook 接收告警推送。',
                  action: app.isAdmin
                      ? FilledButton.icon(
                          onPressed: _showAddChannelSheet,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('添加 Webhook 渠道'),
                        )
                      : null,
                )
              else
                MobileGroupedSection(
                  header: '通知渠道 (${_channels.length})',
                  children: [
                    for (final ch in _channels)
                      MobileGroupedRow(
                        icon: Icons.webhook_rounded,
                        iconColor: c.info,
                        title: ch['name'] as String? ?? '',
                        subtitle: ch['url'] as String? ?? '',
                        trailing: app.isAdmin
                            ? Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.send_rounded, size: 19),
                                    tooltip: '测试发送',
                                    onPressed: () async {
                                      final res = await ref
                                          .read(appProvider.notifier)
                                          .api
                                          .request('POST', '/api/v1/notification-channels/${ch['id']}/test') as Map;
                                      if (context.mounted) {
                                        ScaffoldMessenger.of(context).showSnackBar(
                                          SnackBar(content: Text(res['ok'] == true ? '测试发送成功' : '失败: ${res['error']}')),
                                        );
                                      }
                                    },
                                  ),
                                  IconButton(
                                    icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.crit),
                                    tooltip: '删除',
                                    onPressed: () => _confirmDelete(
                                      title: '删除通知渠道',
                                      message: '确认删除 Webhook「${ch['name']}」？',
                                      onDelete: () async {
                                        await ref
                                            .read(appProvider.notifier)
                                            .api
                                            .request('DELETE', '/api/v1/notification-channels/${ch['id']}');
                                        await _load();
                                      },
                                    ),
                                  ),
                                ],
                              )
                            : null,
                      ),
                  ],
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class AlertRuleFormScreen extends ConsumerStatefulWidget {
  final Map<String, dynamic>? existing;
  final List<Map<String, dynamic>> channels;

  const AlertRuleFormScreen({super.key, this.existing, required this.channels});

  @override
  ConsumerState<AlertRuleFormScreen> createState() => _AlertRuleFormScreenState();
}

class _AlertRuleFormScreenState extends ConsumerState<AlertRuleFormScreen> {
  static const Map<String, Map<String, dynamic>> _metricPresets = {
    'cpu_pct': {'label': 'CPU 使用率 %', 'name': 'CPU 使用率过高告警', 'op': '>', 'threshold': '85', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': '%'},
    'mem_pct': {'label': '内存使用率 %', 'name': '内存使用率过高告警', 'op': '>', 'threshold': '85', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': '%'},
    'disk_pct': {'label': '磁盘使用率 %', 'name': '磁盘空间不足告警', 'op': '>', 'threshold': '90', 'dur': 120, 'cool': 1800, 'sev': 'critical', 'unit': '%'},
    'load1': {'label': 'Load 1 分钟负载', 'name': '1分钟系统负载过高告警', 'op': '>', 'threshold': '4', 'dur': 60, 'cool': 300, 'sev': 'warning', 'unit': ''},
    'load5': {'label': 'Load 5 分钟负载', 'name': '5分钟系统负载过高告警', 'op': '>', 'threshold': '3', 'dur': 120, 'cool': 300, 'sev': 'warning', 'unit': ''},
    'net_rx_bps': {'label': '入站带宽速率 (B/s)', 'name': '入站带宽突增告警', 'op': '>', 'threshold': '52428800', 'dur': 30, 'cool': 300, 'sev': 'warning', 'unit': 'B/s'},
    'net_tx_bps': {'label': '出站带宽速率 (B/s)', 'name': '出站带宽突增告警', 'op': '>', 'threshold': '52428800', 'dur': 30, 'cool': 300, 'sev': 'warning', 'unit': 'B/s'},
    'offline': {'label': 'SSH 离线状态', 'name': '服务器 SSH 离线告警', 'op': '==', 'threshold': '1', 'dur': 30, 'cool': 600, 'sev': 'critical', 'unit': '1=离线'},
  };

  late String _metric;
  late TextEditingController _nameCtrl;
  late TextEditingController _thresholdCtrl;
  late String _op;
  late int _dur;
  late int _cool;
  late String _sev;
  late bool _enabled;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _metric = e?['metric'] as String? ?? 'cpu_pct';
    final p = _metricPresets[_metric] ?? _metricPresets['cpu_pct']!;
    _nameCtrl = TextEditingController(text: e?['name'] as String? ?? p['name'] as String);
    _thresholdCtrl = TextEditingController(text: e != null ? '${e['threshold']}' : (p['threshold'] as String));
    _op = e?['operator'] as String? ?? p['op'] as String;
    _dur = (e?['duration_sec'] as num?)?.toInt() ?? p['dur'] as int;
    _cool = (e?['cooldown_sec'] as num?)?.toInt() ?? p['cool'] as int;
    _sev = e?['severity'] as String? ?? p['sev'] as String;
    _enabled = e?['enabled'] as bool? ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _thresholdCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final body = {
        'name': _nameCtrl.text.trim(),
        'enabled': _enabled,
        'scope_type': widget.existing?['scope_type'] ?? 'global',
        'scope_id': widget.existing?['scope_id'] ?? '',
        'metric': _metric,
        'operator': _op,
        'threshold': double.tryParse(_thresholdCtrl.text) ?? 85,
        'duration_sec': _dur,
        'cooldown_sec': _cool,
        'severity': _sev,
        'channel_ids': widget.existing?['channel_ids'] ?? widget.channels.map((ch) => ch['id']).toList(),
      };
      final ops = ref.read(appProvider.notifier).ops;
      if (widget.existing == null) {
        await ops.createAlertRule(body);
      } else {
        await ops.updateAlertRule(widget.existing!['id'] as String, body);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final unit = (_metricPresets[_metric]?['unit'] as String?) ?? '';
    final metricLabel = (_metricPresets[_metric]?['label'] as String?) ?? _metric;

    return MobileFormScaffold(
      title: widget.existing == null ? '新建告警规则' : '编辑告警规则',
      saving: _saving,
      onSave: _save,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: '规则名称')),
          const SizedBox(height: 12),
          MobilePickerField(
            label: '监控指标',
            valueText: metricLabel,
            icon: Icons.show_chart_rounded,
            onTap: () async {
              final next = await showMobilePickerSheet<String>(
                context: context,
                title: '选择监控指标',
                currentValue: _metric,
                options: [
                  for (final entry in _metricPresets.entries)
                    MobilePickerOption(
                      value: entry.key,
                      label: entry.value['label'] as String,
                      subtitle: '默认 ${entry.value['op']} ${entry.value['threshold']} ${entry.value['unit']}',
                    ),
                ],
              );
              if (next != null) {
                final p = _metricPresets[next]!;
                final isPresetName =
                    _nameCtrl.text.trim().isEmpty || _metricPresets.values.any((e) => e['name'] == _nameCtrl.text.trim());
                setState(() {
                  _metric = next;
                  _op = p['op'] as String;
                  _thresholdCtrl.text = p['threshold'] as String;
                  _dur = p['dur'] as int;
                  _cool = p['cool'] as int;
                  _sev = p['sev'] as String;
                  if (widget.existing == null && isPresetName) _nameCtrl.text = p['name'] as String;
                });
              }
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 112,
                child: MobilePickerField(
                  label: '比较符',
                  valueText: _op,
                  onTap: () async {
                    if (_metric == 'offline') return;
                    final picked = await showMobilePickerSheet<String>(
                      context: context,
                      title: '选择比较运算符',
                      currentValue: _op,
                      options: const [
                        MobilePickerOption(value: '>', label: '> 大于'),
                        MobilePickerOption(value: '>=', label: '>= 大于等于'),
                        MobilePickerOption(value: '<', label: '< 小于'),
                        MobilePickerOption(value: '<=', label: '<= 小于等于'),
                        MobilePickerOption(value: '==', label: '== 等于'),
                      ],
                    );
                    if (picked != null) setState(() => _op = picked);
                  },
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: TextField(
                  controller: _thresholdCtrl,
                  enabled: _metric != 'offline',
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: unit.isNotEmpty ? '触发阈值 ($unit)' : '触发阈值'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: c.bgSurface, borderRadius: BorderRadius.circular(14)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('持续防抖 ${_dur}s · 冷却 ${_cool}s · 级别 $_sev', style: TextStyle(fontSize: 13, color: c.textSecondary)),
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用告警规则', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
                  subtitle: Text('关闭后将暂停评估此规则', style: TextStyle(fontSize: 12.5, color: c.textMuted)),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
