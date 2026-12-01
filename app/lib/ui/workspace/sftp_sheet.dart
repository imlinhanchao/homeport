import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';

class SftpBrowserSheet extends ConsumerStatefulWidget {
  final String serverId;
  const SftpBrowserSheet({super.key, required this.serverId});

  @override
  ConsumerState<SftpBrowserSheet> createState() => _SftpBrowserSheetState();
}

class _SftpBrowserSheetState extends ConsumerState<SftpBrowserSheet> {
  final _pathCtrl = TextEditingController(text: '.');
  List<Map<String, dynamic>> _entries = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDir('.');
  }

  Future<void> _loadDir(String p) async {
    setState(() => _loading = true);
    try {
      final res = await ref
          .read(appProvider.notifier)
          .api
          .request('GET', '/api/v1/servers/${widget.serverId}/sftp/list?path=${Uri.encodeQueryComponent(p)}') as Map<String, dynamic>;
      _pathCtrl.text = res['path'] as String? ?? p;
      _entries = ((res['entries'] as List?) ?? []).cast<Map<String, dynamic>>();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
    if (mounted) setState(() => _loading = false);
  }

  void _goUp() {
    final cur = _pathCtrl.text.replaceAll(r'\', '/').trim();
    if (cur == '/' || cur == '.' || cur.isEmpty) return;
    final winMatch = RegExp(r'^/?([A-Za-z]:)/?(.*)$').firstMatch(cur);
    if (winMatch != null) {
      final drive = winMatch.group(1)!;
      final parts = (winMatch.group(2) ?? '').split('/').where((e) => e.isNotEmpty).toList();
      if (parts.isEmpty) return;
      parts.removeLast();
      _loadDir(parts.isEmpty ? '$drive/' : '$drive/${parts.join('/')}');
      return;
    }
    final parts = cur.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.isNotEmpty) parts.removeLast();
    _loadDir('/${parts.join('/')}');
  }

  Future<void> _editFile(String filePath) async {
    try {
      final api = ref.read(appProvider.notifier).api;
      final res = await api.request('GET', '/api/v1/servers/${widget.serverId}/sftp/read?path=${Uri.encodeQueryComponent(filePath)}')
          as Map<String, dynamic>;
      final ctrl = TextEditingController(text: res['content'] as String? ?? '');
      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(filePath, style: const TextStyle(fontSize: 14)),
          content: SizedBox(
            width: 560,
            child: TextField(controller: ctrl, maxLines: 16, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                await api.request('POST', '/api/v1/servers/${widget.serverId}/sftp/write', body: {'path': filePath, 'content': ctrl.text});
                if (ctx.mounted) Navigator.pop(ctx);
                await _loadDir(_pathCtrl.text);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _mkdir() async {
    final base = _pathCtrl.text.replaceFirst(RegExp(r'/+$'), '');
    final ctrl = TextEditingController(text: '${base.isEmpty ? '' : base}/new_dir');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建目录'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/${widget.serverId}/sftp/mkdir', body: {'path': ctrl.text});
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadDir(_pathCtrl.text);
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  Future<void> _rename(String oldPath, String name) async {
    final ctrl = TextEditingController(text: oldPath);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重命名 $name'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/${widget.serverId}/sftp/rename', body: {
                'old_path': oldPath,
                'new_path': ctrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadDir(_pathCtrl.text);
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  Future<void> _chmod(String path, String currentMode) async {
    final ctrl = TextEditingController(text: currentMode);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改权限 (例如 0755)'),
        content: TextField(controller: ctrl),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              await ref.read(appProvider.notifier).api.request('POST', '/api/v1/servers/${widget.serverId}/sftp/chmod', body: {
                'path': path,
                'mode': ctrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _loadDir(_pathCtrl.text);
            },
            child: const Text('确认'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final srv = ref.watch(appProvider).servers.where((s) => s.id == widget.serverId).firstOrNull;
    final isWinServer = detectServerOS(srv) == 'windows';
    final normPath = _pathCtrl.text.replaceAll(r'\', '/').trim();
    final winMatch = RegExp(r'^/?([A-Za-z]:)/?(.*)$').firstMatch(normPath);
    final List<({String label, String path})> crumbs;
    if (winMatch != null) {
      final drive = winMatch.group(1)!;
      final rest = (winMatch.group(2) ?? '').split('/').where((e) => e.isNotEmpty).toList();
      crumbs = [
        (label: '$drive/', path: '$drive/'),
        for (var i = 0; i < rest.length; i++) (label: rest[i], path: '$drive/${rest.sublist(0, i + 1).join('/')}'),
      ];
    } else {
      final segments = normPath.split('/').where((e) => e.isNotEmpty && e != '.').toList();
      crumbs = [
        (label: '/', path: '/'),
        for (var i = 0; i < segments.length; i++) (label: segments[i], path: '/${segments.sublist(0, i + 1).join('/')}'),
      ];
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: Row(
            children: [
              IconButton(onPressed: _goUp, tooltip: '上一级', icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
              Expanded(
                child: TextField(
                  controller: _pathCtrl,
                  decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
                  onSubmitted: _loadDir,
                ),
              ),
              IconButton(onPressed: () => _loadDir(_pathCtrl.text), tooltip: '刷新', icon: const Icon(Icons.refresh_rounded, size: 20)),
              IconButton(onPressed: _mkdir, tooltip: '新建目录', icon: const Icon(Icons.create_new_folder_outlined, size: 20)),
            ],
          ),
        ),
        SizedBox(
          height: 36,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (var i = 0; i < crumbs.length; i++) ...[
                if (i > 0) const SizedBox(width: 4),
                ActionChip(
                  label: Text(crumbs[i].label),
                  onPressed: () => _loadDir(crumbs[i].path),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: _entries.length,
                  itemBuilder: (_, i) {
                    final e = _entries[i];
                    final isDir = e['is_dir'] == true;
                    final p = e['path'] as String? ?? '';
                    final name = e['name'] as String? ?? '';
                    final mode = e['mode_octal'] as String? ?? '0644';
                    return ListTile(
                      dense: true,
                      leading: Icon(isDir ? Icons.folder_rounded : Icons.description_outlined, color: isDir ? c.accent : c.textMuted),
                      title: Text(name, style: TextStyle(fontSize: 14, color: c.textPrimary)),
                      subtitle: Text('${isDir ? 'DIR' : formatBytes((e['size'] as num?)?.toInt() ?? 0)} · $mode',
                          style: TextStyle(fontSize: 12, color: c.textMuted)),
                      onTap: () => isDir ? _loadDir(p) : _editFile(p),
                      trailing: PopupMenuButton<String>(
                        onSelected: (action) async {
                          if (action == 'rename') {
                            _rename(p, name);
                          } else if (action == 'chmod') {
                            _chmod(p, mode);
                          } else if (action == 'delete') {
                            await ref
                                .read(appProvider.notifier)
                                .api
                                .request('DELETE', '/api/v1/servers/${widget.serverId}/sftp/remove?path=${Uri.encodeQueryComponent(p)}');
                            await _loadDir(_pathCtrl.text);
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(value: 'rename', child: Text('重命名')),
                          if (!isWinServer) const PopupMenuItem(value: 'chmod', child: Text('修改权限')),
                          PopupMenuItem(value: 'delete', child: Text('删除', style: TextStyle(color: c.crit))),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
