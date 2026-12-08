import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class SftpBrowserSheet extends ConsumerStatefulWidget {
  final String serverId;
  final String? initialPath;

  const SftpBrowserSheet({
    super.key,
    required this.serverId,
    this.initialPath,
  });

  @override
  ConsumerState<SftpBrowserSheet> createState() => _SftpBrowserSheetState();
}

class _SftpBrowserSheetState extends ConsumerState<SftpBrowserSheet> {
  final _pathCtrl = TextEditingController(text: '.');
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _entries = [];
  String _searchQuery = '';
  bool _searchVisible = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initLoad();
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _initLoad() async {
    final initial = widget.initialPath?.trim() ?? '';
    if (initial.isEmpty || initial == '.') {
      await _loadDir('.');
      return;
    }
    await _loadDir(initial, fallbackToHome: true);
  }

  Future<void> _loadDir(String p, {bool fallbackToHome = false}) async {
    setState(() => _loading = true);
    final ops = ref.read(appProvider.notifier).ops;
    final trimmed = p.trim();
    try {
      Map<String, dynamic> res;
      if (trimmed == '~' || trimmed.startsWith('~/') || trimmed.startsWith(r'~\')) {
        final homeRes = await ops.sftpList(widget.serverId, '.');
        final homePath = homeRes['path'] as String? ?? '.';
        if (trimmed == '~') {
          res = homeRes;
        } else {
          final sub = trimmed.substring(2).replaceAll(r'\', '/');
          final base = homePath.replaceFirst(RegExp(r'/+$'), '');
          final target = sub.isEmpty ? homePath : '$base/$sub';
          try {
            res = await ops.sftpList(widget.serverId, target);
          } catch (e) {
            if (!fallbackToHome) rethrow;
            res = homeRes;
          }
        }
      } else {
        res = await ops.sftpList(widget.serverId, trimmed.isEmpty ? '.' : trimmed);
      }
      if (!mounted) return;
      final nextPath = res['path'] as String? ?? trimmed;
      if (nextPath != _pathCtrl.text) {
        _searchCtrl.clear();
        _searchQuery = '';
      }
      _pathCtrl.text = nextPath;
      _entries = ((res['entries'] as List?) ?? []).cast<Map<String, dynamic>>();
    } catch (e) {
      if (fallbackToHome && trimmed != '.') {
        await _loadDir('.');
        return;
      }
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
      final res = await ref.read(appProvider.notifier).ops.sftpRead(widget.serverId, filePath);
      if (!mounted) return;
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => SftpFileEditorScreen(
            serverId: widget.serverId,
            filePath: filePath,
            initialContent: res['content'] as String? ?? '',
          ),
        ),
      );
      if (saved == true) {
        await _loadDir(_pathCtrl.text);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _showInputSheet({
    required String title,
    required String label,
    required String initialValue,
    required String confirmLabel,
    required Future<void> Function(String value) onSubmit,
  }) async {
    final ctrl = TextEditingController(text: initialValue);
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(ctx).viewInsets.bottom + 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 14),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: InputDecoration(labelText: label),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () async {
                await onSubmit(ctrl.text.trim());
                if (ctx.mounted) Navigator.pop(ctx, true);
              },
              child: Text(confirmLabel),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      await _loadDir(_pathCtrl.text);
    }
  }

  Future<void> _mkdir() async {
    final base = _pathCtrl.text.replaceFirst(RegExp(r'/+$'), '');
    await _showInputSheet(
      title: '新建目录',
      label: '目录路径',
      initialValue: '${base.isEmpty ? '' : base}/new_dir',
      confirmLabel: '创建',
      onSubmit: (v) => ref.read(appProvider.notifier).ops.sftpMkdir(widget.serverId, v),
    );
  }

  Future<void> _rename(String oldPath, String name) async {
    await _showInputSheet(
      title: '重命名 $name',
      label: '新路径',
      initialValue: oldPath,
      confirmLabel: '确认重命名',
      onSubmit: (v) => ref.read(appProvider.notifier).ops.sftpRename(widget.serverId, oldPath, v),
    );
  }

  Future<void> _chmod(String path, String currentMode) async {
    await _showInputSheet(
      title: '修改权限',
      label: '八进制权限 (例如 0755)',
      initialValue: currentMode,
      confirmLabel: '应用权限',
      onSubmit: (v) => ref.read(appProvider.notifier).ops.sftpChmod(widget.serverId, path, v),
    );
  }

  Future<void> _uploadFromLocal() async {
    final picked = await FilePicker.pickFile(
      dialogTitle: '选择本地上传文件',
    );
    if (picked == null || !mounted) return;
    try {
      final bytes = await picked.readAsBytes();
      final size = await ref
          .read(appProvider.notifier)
          .ops
          .sftpUploadBytes(widget.serverId, _pathCtrl.text, picked.name, bytes);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('上传成功 (${formatBytes(size)})')),
        );
        await _loadDir(_pathCtrl.text);
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('上传失败: $e')));
    }
  }

  Future<void> _downloadToLocal(String remotePath, String name) async {
    try {
      final bytes = await ref
          .read(appProvider.notifier)
          .ops
          .sftpDownloadBytes(widget.serverId, remotePath);
      if (!mounted) return;
      final savedUri = await FilePicker.saveFile(
        dialogTitle: '保存文件',
        fileName: name,
        bytes: bytes,
      );
      if (savedUri != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已保存 (${formatBytes(bytes.length)})')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('下载失败: $e')));
    }
  }

  Future<void> _deleteEntry(String path, String name) async {
    final c = OpsColors.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('删除文件或目录', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.textPrimary)),
              const SizedBox(height: 8),
              Text('确认删除「$name」？此操作不可撤销。', style: TextStyle(fontSize: 14, color: c.textSecondary)),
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
    if (confirmed != true) return;
    await ref.read(appProvider.notifier).ops.sftpRemove(widget.serverId, path);
    await _loadDir(_pathCtrl.text);
  }

  void _showEntryActions(String path, String name, String mode, bool isDir, bool isWinServer) {
    final c = OpsColors.of(context);
    showModalBottomSheet(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: MobileGroupedSection(
            header: name,
            children: [
              if (!isDir)
                MobileGroupedRow(
                  icon: Icons.download_rounded,
                  iconColor: c.ok,
                  title: '下载到本地',
                  onTap: () {
                    Navigator.pop(ctx);
                    _downloadToLocal(path, name);
                  },
                ),
              MobileGroupedRow(
                icon: Icons.drive_file_rename_outline_rounded,
                iconColor: c.brand,
                title: '重命名 / 移动',
                onTap: () {
                  Navigator.pop(ctx);
                  _rename(path, name);
                },
              ),
              if (!isWinServer)
                MobileGroupedRow(
                  icon: Icons.admin_panel_settings_outlined,
                  iconColor: c.info,
                  title: '修改权限 ($mode)',
                  onTap: () {
                    Navigator.pop(ctx);
                    _chmod(path, mode);
                  },
                ),
              MobileGroupedRow(
                icon: Icons.delete_outline_rounded,
                iconColor: c.crit,
                title: '删除',
                onTap: () {
                  Navigator.pop(ctx);
                  _deleteEntry(path, name);
                },
              ),
            ],
          ),
        ),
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

    final q = _searchQuery.trim().toLowerCase();
    final visibleEntries = q.isEmpty
        ? _entries
        : _entries.where((e) {
            final name = (e['name'] as String? ?? '').toLowerCase();
            return name.contains(q);
          }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              IconButton(onPressed: _goUp, tooltip: '上一级', icon: const Icon(Icons.arrow_upward_rounded, size: 20)),
              Expanded(
                child: TextField(
                  controller: _pathCtrl,
                  style: const TextStyle(fontSize: 13.5, fontFamily: 'monospace'),
                  decoration: const InputDecoration(isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10)),
                  onSubmitted: _loadDir,
                ),
              ),
              IconButton(
                onPressed: () {
                  setState(() {
                    _searchVisible = !_searchVisible;
                    if (!_searchVisible) {
                      _searchCtrl.clear();
                      _searchQuery = '';
                    }
                  });
                },
                tooltip: '搜索当前目录',
                icon: Icon(
                  Icons.search_rounded,
                  size: 20,
                  color: (_searchVisible || _searchQuery.isNotEmpty) ? c.brand : null,
                ),
              ),
              IconButton(onPressed: () => _loadDir(_pathCtrl.text), tooltip: '刷新', icon: const Icon(Icons.refresh_rounded, size: 20)),
              IconButton(onPressed: _uploadFromLocal, tooltip: '上传文件', icon: const Icon(Icons.upload_file_rounded, size: 20)),
              IconButton(onPressed: _mkdir, tooltip: '新建目录', icon: const Icon(Icons.create_new_folder_outlined, size: 20)),
            ],
          ),
        ),
        if (_searchVisible)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: TextField(
              key: const Key('sftp_search_field'),
              controller: _searchCtrl,
              autofocus: true,
              style: const TextStyle(fontSize: 13.5),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索当前目录文件或文件夹...',
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                suffixIcon: IconButton(
                  tooltip: _searchQuery.isNotEmpty ? '清空搜索' : '关闭搜索',
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () {
                    if (_searchQuery.isNotEmpty) {
                      _searchCtrl.clear();
                      setState(() => _searchQuery = '');
                    } else {
                      setState(() => _searchVisible = false);
                    }
                  },
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
          ),
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            children: [
              for (var i = 0; i < crumbs.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Icon(Icons.chevron_right_rounded, size: 16, color: c.textMuted),
                  ),
                Material(
                  color: i == crumbs.length - 1 ? c.brandSoft : c.bgElevated,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _loadDir(crumbs[i].path),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Text(
                        crumbs[i].label,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: i == crumbs.length - 1 ? FontWeight.w600 : FontWeight.w500,
                          color: i == crumbs.length - 1 ? c.brand : c.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _loadDir(_pathCtrl.text),
                  child: visibleEntries.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.all(24),
                          children: [
                            if (_entries.isEmpty)
                              const OpsEmptyState(
                                icon: Icons.folder_open_rounded,
                                title: '目录为空',
                                subtitle: '当前路径下没有文件或子目录。',
                              )
                            else
                              OpsEmptyState(
                                icon: Icons.search_off_rounded,
                                title: '未找到匹配项',
                                subtitle: '当前目录下没有包含「${_searchQuery.trim()}」的文件或目录。',
                              ),
                          ],
                        )
                      : ListView.separated(
                          itemCount: visibleEntries.length,
                          separatorBuilder: (_, __) => Divider(height: 0.5, indent: 56, color: c.borderSubtle.withValues(alpha: 0.6)),
                          itemBuilder: (_, i) {
                            final e = visibleEntries[i];
                            final isDir = e['is_dir'] == true;
                            final p = e['path'] as String? ?? '';
                            final name = e['name'] as String? ?? '';
                            final mode = e['mode_octal'] as String? ?? '0644';
                            return ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                              leading: Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: (isDir ? c.brand : c.info).withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Icon(
                                  isDir ? Icons.folder_rounded : Icons.description_outlined,
                                  size: 18,
                                  color: isDir ? c.brand : c.info,
                                ),
                              ),
                              title: Text(name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: c.textPrimary)),
                              subtitle: Text(
                                '${isDir ? '目录' : formatBytes((e['size'] as num?)?.toInt() ?? 0)} · $mode',
                                style: TextStyle(fontSize: 12, color: c.textMuted),
                              ),
                              onTap: () => isDir ? _loadDir(p) : _editFile(p),
                              onLongPress: () => _showEntryActions(p, name, mode, isDir, isWinServer),
                              trailing: IconButton(
                                icon: Icon(Icons.more_horiz_rounded, size: 20, color: c.textMuted),
                                onPressed: () => _showEntryActions(p, name, mode, isDir, isWinServer),
                              ),
                            );
                          },
                        ),
                ),
        ),
      ],
    );
  }
}

class SftpFileEditorScreen extends ConsumerStatefulWidget {
  final String serverId;
  final String filePath;
  final String initialContent;

  const SftpFileEditorScreen({
    super.key,
    required this.serverId,
    required this.filePath,
    required this.initialContent,
  });

  @override
  ConsumerState<SftpFileEditorScreen> createState() => _SftpFileEditorScreenState();
}

class _SftpFileEditorScreenState extends ConsumerState<SftpFileEditorScreen> {
  late final TextEditingController _ctrl;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialContent);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(appProvider.notifier).ops.sftpWrite(widget.serverId, widget.filePath, _ctrl.text);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('文件已保存')));
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('保存失败: $e')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final fileName = widget.filePath.split('/').last;
    return MobileFormScaffold(
      title: fileName,
      saving: _saving,
      onSave: _save,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: c.bgElevated,
            child: Text(
              widget.filePath,
              style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.textMuted),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _ctrl,
                expands: true,
                maxLines: null,
                minLines: null,
                textAlignVertical: TextAlignVertical.top,
                style: TextStyle(fontFamily: 'monospace', fontSize: 13.5, height: 1.5, color: c.textPrimary),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: c.bgSurface,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  contentPadding: const EdgeInsets.all(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
