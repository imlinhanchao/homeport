import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/models.dart';
import '../../core/state/app_state.dart';
import '../../core/storage/local_config_store.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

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

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDir(String p) async {
    setState(() => _loading = true);
    try {
      final res = await ref.read(appProvider.notifier).ops.sftpList(widget.serverId, p);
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
    final picked = await showModalBottomSheet<File>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: const _LocalFilePickerSheet(pickDirectoryOnly: false),
      ),
    );
    if (picked == null || !mounted) return;
    try {
      final size = await ref
          .read(appProvider.notifier)
          .ops
          .sftpUploadFile(widget.serverId, _pathCtrl.text, picked);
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
    final pickedDir = await showModalBottomSheet<Directory>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: const _LocalFilePickerSheet(pickDirectoryOnly: true),
      ),
    );
    if (pickedDir == null || !mounted) return;
    final sep = Platform.isWindows ? '\\' : '/';
    final destFile = File('${pickedDir.path}$sep$name');
    try {
      final size = await ref
          .read(appProvider.notifier)
          .ops
          .sftpDownloadFile(widget.serverId, remotePath, destFile);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已下载到 ${destFile.path} (${formatBytes(size)})')),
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
              IconButton(onPressed: () => _loadDir(_pathCtrl.text), tooltip: '刷新', icon: const Icon(Icons.refresh_rounded, size: 20)),
              IconButton(onPressed: _uploadFromLocal, tooltip: '上传文件', icon: const Icon(Icons.upload_file_rounded, size: 20)),
              IconButton(onPressed: _mkdir, tooltip: '新建目录', icon: const Icon(Icons.create_new_folder_outlined, size: 20)),
            ],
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
                  child: _entries.isEmpty
                      ? ListView(
                          padding: const EdgeInsets.all(24),
                          children: const [
                            OpsEmptyState(
                              icon: Icons.folder_open_rounded,
                              title: '目录为空',
                              subtitle: '当前路径下没有文件或子目录。',
                            ),
                          ],
                        )
                      : ListView.separated(
                          itemCount: _entries.length,
                          separatorBuilder: (_, __) => Divider(height: 0.5, indent: 56, color: c.borderSubtle.withValues(alpha: 0.6)),
                          itemBuilder: (_, i) {
                            final e = _entries[i];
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

class _LocalFilePickerSheet extends StatefulWidget {
  final bool pickDirectoryOnly;
  const _LocalFilePickerSheet({required this.pickDirectoryOnly});

  @override
  State<_LocalFilePickerSheet> createState() => _LocalFilePickerSheetState();
}

class _LocalFilePickerSheetState extends State<_LocalFilePickerSheet> {
  final _dirCtrl = TextEditingController();
  List<FileSystemEntity> _items = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _initDir();
  }

  @override
  void dispose() {
    _dirCtrl.dispose();
    super.dispose();
  }

  Future<void> _initDir() async {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
    Directory start;
    if (home != null && home.isNotEmpty && await Directory(home).exists()) {
      final dl = Directory('$home${Platform.isWindows ? '\\' : '/'}Downloads');
      start = await dl.exists() ? dl : Directory(home);
    } else {
      start = await LocalConfigStore.resolveStorageDir();
    }
    await _load(start.path);
  }

  Future<void> _load(String path) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final dir = Directory(path);
      final entities = await dir.list(followLinks: false).toList();
      entities.sort((a, b) {
        final aDir = a is Directory ? 0 : 1;
        final bDir = b is Directory ? 0 : 1;
        if (aDir != bDir) return aDir.compareTo(bDir);
        return a.path.toLowerCase().compareTo(b.path.toLowerCase());
      });
      if (!mounted) return;
      setState(() {
        _dirCtrl.text = dir.path;
        _items = widget.pickDirectoryOnly
            ? entities.whereType<Directory>().toList()
            : entities;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '无法读取目录: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.pickDirectoryOnly ? '选择本地保存目录' : '选择本地上传文件',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: c.textPrimary),
                ),
              ),
              if (widget.pickDirectoryOnly)
                FilledButton.tonal(
                  onPressed: () => Navigator.pop(context, Directory(_dirCtrl.text)),
                  child: const Text('保存到此目录'),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                onPressed: () {
                  final parent = Directory(_dirCtrl.text).parent;
                  _load(parent.path);
                },
              ),
              Expanded(
                child: TextField(
                  controller: _dirCtrl,
                  style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
                  decoration: const InputDecoration(isDense: true),
                  onSubmitted: _load,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 20),
                onPressed: () => _load(_dirCtrl.text),
              ),
            ],
          ),
        ),
        Divider(height: 1, color: c.borderSubtle),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? Center(child: Padding(padding: const EdgeInsets.all(20), child: Text(_error!, style: TextStyle(color: c.crit))))
                  : ListView.builder(
                      itemCount: _items.length,
                      itemBuilder: (_, i) {
                        final ent = _items[i];
                        final isDir = ent is Directory;
                        final name = ent.path.split(RegExp(r'[/\\]')).last;
                        return ListTile(
                          leading: Icon(
                            isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined,
                            color: isDir ? c.brand : c.info,
                          ),
                          title: Text(name),
                          onTap: () {
                            if (isDir) {
                              _load(ent.path);
                            } else if (!widget.pickDirectoryOnly && ent is File) {
                              Navigator.pop(context, ent);
                            }
                          },
                        );
                      },
                    ),
        ),
      ],
    );
  }
}
