import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class GroupsScreen extends ConsumerStatefulWidget {
  const GroupsScreen({super.key});

  @override
  ConsumerState<GroupsScreen> createState() => _GroupsScreenState();
}

class _GroupsScreenState extends ConsumerState<GroupsScreen> {
  Future<void> _addGroupSheet() async {
    final ctrl = TextEditingController();
    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('添加服务器分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: '分组名称', hintText: '例如：生产集群 / 边缘节点'),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                final name = ctrl.text.trim();
                if (name.isEmpty) return;
                await ref.read(appProvider.notifier).api.request('POST', '/api/v1/server-groups', body: {'name': name});
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: const Text('创建分组'),
            ),
          ],
        ),
      ),
    );
    if (created == true) {
      await ref.read(appProvider.notifier).refreshAll();
    }
  }

  Future<void> _deleteGroup(Map<String, dynamic> g) async {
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
              Text('删除分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确定删除分组「${g['name']}」？该分组下的主机将变为无分组状态。', style: TextStyle(fontSize: 14, color: c.textSecondary)),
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
    await ref.read(appProvider.notifier).api.request('DELETE', '/api/v1/server-groups/${g['id']}');
    await ref.read(appProvider.notifier).refreshAll();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appProvider);
    final c = OpsColors.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('服务器分组'),
        actions: [
          if (app.isAdmin)
            IconButton(
              icon: const Icon(Icons.add_rounded),
              tooltip: '添加分组',
              onPressed: _addGroupSheet,
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(appProvider.notifier).refreshAll(),
        child: app.groups.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  OpsEmptyState(
                    icon: Icons.workspaces_outlined,
                    title: '暂无服务器分组',
                    subtitle: '按业务、环境或区域对服务器进行分组管理。',
                    action: app.isAdmin
                        ? FilledButton.icon(
                            onPressed: _addGroupSheet,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('新建分组'),
                          )
                        : null,
                  ),
                ],
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  MobileGroupedSection(
                    header: '全部分组 (${app.groups.length})',
                    children: [
                      for (final g in app.groups)
                        MobileGroupedRow(
                          icon: Icons.folder_outlined,
                          iconColor: c.brand,
                          title: g['name'] as String? ?? '',
                          subtitle: '${app.servers.where((s) => s.groupId == g['id']).length} 台主机',
                          trailing: app.isAdmin
                              ? IconButton(
                                  icon: Icon(Icons.delete_outline_rounded, size: 20, color: c.crit),
                                  onPressed: () => _deleteGroup(g),
                                )
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }
}
