import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';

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
    final cur = _pathCtrl.text;
    if (cur == '/' || cur == '.') return;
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
          title: Text(filePath, style: const TextStyle(fontSize: 13)),
          content: SizedBox(
            width: 560,
            child: TextField(controller: ctrl, maxLines: 16, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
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
    final ctrl = TextEditingController(text: '${_pathCtrl.text}/new_dir');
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

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              IconButton(onPressed: _goUp, icon: const Icon(Icons.arrow_upward, size: 18)),
              Expanded(
                child: TextField(
                  controller: _pathCtrl,
                  decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)),
                  onSubmitted: _loadDir,
                ),
              ),
              IconButton(onPressed: () => _loadDir(_pathCtrl.text), icon: const Icon(Icons.refresh, size: 18)),
              IconButton(onPressed: _mkdir, icon: const Icon(Icons.create_new_folder_outlined, size: 18)),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView.builder(
                  itemCount: _entries.length,
                  itemBuilder: (_, i) {
                    final e = _entries[i];
                    final isDir = e['is_dir'] == true;
                    final p = e['path'] as String? ?? '';
                    return ListTile(
                      dense: true,
                      leading: Icon(isDir ? Icons.folder : Icons.description_outlined, color: isDir ? Colors.lightBlueAccent : Colors.grey),
                      title: Text(e['name'] as String? ?? ''),
                      subtitle: Text('${isDir ? 'DIR' : formatBytes((e['size'] as num?)?.toInt() ?? 0)} · ${e['mode_octal'] ?? ''}'),
                      onTap: () => isDir ? _loadDir(p) : _editFile(p),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                        onPressed: () async {
                          await ref
                              .read(appProvider.notifier)
                              .api
                              .request('DELETE', '/api/v1/servers/${widget.serverId}/sftp/remove?path=${Uri.encodeQueryComponent(p)}');
                          await _loadDir(_pathCtrl.text);
                        },
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
