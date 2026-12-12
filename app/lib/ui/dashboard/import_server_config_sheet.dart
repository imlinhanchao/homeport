import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/import/server_config_import.dart';
import '../../core/state/app_state.dart';
import '../../core/theme/app_theme.dart';
import '../shared/ops_widgets.dart';

class ImportServerConfigSheet extends ConsumerStatefulWidget {
  const ImportServerConfigSheet({super.key});

  @override
  ConsumerState<ImportServerConfigSheet> createState() =>
      _ImportServerConfigSheetState();
}

class _ImportServerConfigSheetState
    extends ConsumerState<ImportServerConfigSheet> {
  ServerImportDocument? _document;
  ServerImportPreview? _preview;
  ServerImportResult? _result;
  String _fileName = '';
  String _error = '';
  bool _skipExisting = true;
  bool _reading = false;
  bool _importing = false;
  double _progress = 0;
  int _progressDone = 0;
  int _progressTotal = 0;
  String _progressLabel = '';

  Future<void> _pickFile() async {
    setState(() {
      _reading = true;
      _error = '';
      _result = null;
    });
    try {
      final picked = await FilePicker.pickFile(
        dialogTitle: '选择 Homeport 服务器配置文件',
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (picked == null) {
        if (mounted) setState(() => _reading = false);
        return;
      }
      final bytes = await picked.readAsBytes();
      if (bytes.length > 8 * 1024 * 1024) {
        throw const FormatException('配置文件过大（超过 8 MB）');
      }
      final text = utf8.decode(bytes, allowMalformed: true);
      final document = ServerImportDocument.parse(text);
      if (!mounted) return;
      final app = ref.read(appProvider);
      final preview = ServerConfigImporter.preview(
        document: document,
        currentServers: app.servers,
        vault: ref.read(appProvider.notifier).vault,
        skipExisting: _skipExisting,
        allowLocalHosts: app.useRemoteServer,
      );
      setState(() {
        _document = document;
        _fileName = picked.name;
        _preview = preview;
        _reading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _reading = false;
          _error = e is FormatException ? e.message : '$e';
        });
      }
    }
  }

  void _refreshPreview() {
    final document = _document;
    if (document == null) return;
    final app = ref.read(appProvider);
    setState(() {
      _preview = ServerConfigImporter.preview(
        document: document,
        currentServers: app.servers,
        vault: ref.read(appProvider.notifier).vault,
        skipExisting: _skipExisting,
        allowLocalHosts: app.useRemoteServer,
      );
    });
  }

  Future<void> _startImport() async {
    final document = _document;
    if (document == null || _importing) return;
    setState(() {
      _importing = true;
      _error = '';
      _progress = 0;
      _progressDone = 0;
      _progressTotal = 0;
      _progressLabel = '准备导入…';
    });
    try {
      final app = ref.read(appProvider);
      final result = await ServerConfigImporter.execute(
        document: document,
        currentServers: app.servers,
        vault: ref.read(appProvider.notifier).vault,
        ops: ref.read(appProvider.notifier).ops,
        skipExisting: _skipExisting,
        allowLocalHosts: app.useRemoteServer,
        onProgress: (done, total, label) {
          if (!mounted) return;
          setState(() {
            _progressDone = done;
            _progressTotal = total;
            _progress = total <= 0 ? 1 : (done / total).clamp(0, 1).toDouble();
            _progressLabel = label;
          });
        },
      );
      try {
        await ref.read(appProvider.notifier).reloadAfterImport();
      } catch (_) {
        // Import already succeeded; a refresh failure must not hide the result.
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _importing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _importing = false;
        _error = '导入失败: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = OpsColors.of(context);
    final height = MediaQuery.of(context).size.height * 0.9;
    return SizedBox(
      height: height,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '导入服务器配置',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: _importing
                        ? null
                        : () => Navigator.of(context).pop(_result != null),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Expanded(
                child: _result != null
                    ? _buildResult(c)
                    : _importing
                        ? _buildProgress(c)
                        : _buildBody(c),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(OpsColors c) {
    if (_document == null) {
      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 14),
            Center(
              child: Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: c.brandSoft,
                  shape: BoxShape.circle,
                ),
                child:
                    Icon(Icons.file_upload_outlined, size: 30, color: c.brand),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '选择由「导出服务器配置」生成的 JSON 文件',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: c.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '支持恢复主机、分组、关联 SSH 凭证以及每台主机的常用运维指令。同名分组会自动复用，重复主机与凭证可以选择跳过。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: c.textMuted, height: 1.5),
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _reading ? null : _pickFile,
              icon: _reading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.folder_open_rounded, size: 19),
              label: Text(_reading ? '正在读取…' : '选择 JSON 配置文件'),
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                _error,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: c.crit),
              ),
            ],
          ],
        ),
      );
    }

    final preview = _preview;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fileCard(c),
          if (preview != null) ...[
            const SizedBox(height: 14),
            MobileGroupedSection(
              header: '导入预览',
              children: [
                _summaryRow(
                  c,
                  Icons.dns_outlined,
                  '主机',
                  '新增 ${preview.newServers} 台 · 跳过 ${preview.skippedServers} 台',
                ),
                _summaryRow(
                  c,
                  Icons.vpn_key_outlined,
                  'SSH 凭证',
                  '新增 ${preview.newCredentials} 个 · 复用 ${preview.reusedCredentials} 个',
                ),
                _summaryRow(
                  c,
                  Icons.folder_outlined,
                  '服务器分组',
                  '新增 ${preview.newGroups} 个 · 复用 ${preview.reusedGroups} 个',
                ),
                _summaryRow(
                  c,
                  Icons.terminal_rounded,
                  '常用运维指令',
                  preview.commandCount == 0
                      ? '无'
                      : '${preview.commandCount} 条（同名自动跳过）',
                ),
              ],
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _skipExisting,
              onChanged: _reading
                  ? null
                  : (value) {
                      setState(() => _skipExisting = value);
                      _refreshPreview();
                    },
              title: Text(
                '跳过已存在的主机与凭证',
                style: TextStyle(fontSize: 14, color: c.textPrimary),
              ),
              subtitle: Text(
                '按主机地址与端口、凭证名称与用户名匹配；关闭后会为所有记录创建新副本。',
                style: TextStyle(fontSize: 12, color: c.textMuted),
              ),
            ),
            if (preview.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              _notesBox(
                c,
                title: '导入提示',
                notes: preview.warnings,
                color: c.warn,
                background: c.warnSoft,
              ),
            ],
          ],
          if (_error.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(_error, style: TextStyle(fontSize: 12.5, color: c.crit)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _reading ? null : _pickFile,
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('重新选择'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _reading ? null : _startImport,
                  icon: const Icon(Icons.file_download_done_rounded, size: 18),
                  label: const Text('开始导入'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _fileCard(OpsColors c) {
    final doc = _document!;
    final exportedAt = doc.exportedAt;
    final when = exportedAt > 0
        ? DateFormat('yyyy-MM-dd HH:mm')
            .format(DateTime.fromMillisecondsSinceEpoch(exportedAt * 1000))
        : '';
    final meta = [
      if (doc.exportedBy.isNotEmpty) '导出人 ${doc.exportedBy}',
      if (when.isNotEmpty) when,
      doc.includesCredentials ? '含凭证密钥' : '不含凭证密钥',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.bgElevated,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.description_outlined, size: 24, color: c.brand),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _fileName,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    style: TextStyle(fontSize: 11.5, color: c.textMuted),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _summaryRow(
    OpsColors c,
    IconData icon,
    String label,
    String value,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Row(
        children: [
          Icon(icon, size: 19, color: c.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: 14, color: c.textPrimary),
            ),
          ),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 12.5, color: c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgress(OpsColors c) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 20),
          Icon(Icons.sync_rounded, size: 40, color: c.brand),
          const SizedBox(height: 14),
          Text(
            '正在导入配置',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 18),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: _progressTotal > 0 ? _progress : null,
              minHeight: 7,
              backgroundColor: c.bgElevated,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _progressLabel,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: c.textSecondary),
          ),
          if (_progressTotal > 0) ...[
            const SizedBox(height: 4),
            Text(
              '$_progressDone / $_progressTotal',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: c.textMuted),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            '请保持页面打开，导入完成后会显示结果。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: c.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildResult(OpsColors c) {
    final result = _result!;
    final failed = result.errors.isNotEmpty;
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: failed ? c.warnSoft : c.okSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                failed ? Icons.warning_amber_rounded : Icons.check_rounded,
                size: 30,
                color: failed ? c.warn : c.ok,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            failed ? '导入完成，部分记录失败' : '导入完成',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: c.textPrimary,
            ),
          ),
          const SizedBox(height: 16),
          MobileGroupedSection(
            children: [
              _summaryRow(
                c,
                Icons.dns_outlined,
                '新增主机',
                '${result.importedServers} 台 · 跳过 ${result.skippedServers} 台',
              ),
              _summaryRow(
                c,
                Icons.vpn_key_outlined,
                'SSH 凭证',
                '新增 ${result.importedCredentials} 个 · 复用 ${result.reusedCredentials} 个',
              ),
              _summaryRow(
                c,
                Icons.folder_outlined,
                '服务器分组',
                '新增 ${result.importedGroups} 个',
              ),
              _summaryRow(
                c,
                Icons.terminal_rounded,
                '常用运维指令',
                '${result.importedCommands} 条',
              ),
            ],
          ),
          if (result.errors.isNotEmpty) ...[
            const SizedBox(height: 12),
            _notesBox(
              c,
              title: '导入失败',
              notes: result.errors,
              color: c.crit,
              background: c.critSoft,
            ),
          ],
          if (result.warnings.isNotEmpty) ...[
            const SizedBox(height: 12),
            _notesBox(
              c,
              title: '导入提示',
              notes: result.warnings,
              color: c.warn,
              background: c.warnSoft,
            ),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  Widget _notesBox(
    OpsColors c, {
    required String title,
    required List<String> notes,
    required Color color,
    required Color background,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 16, color: color),
              const SizedBox(width: 6),
              Text(
                '$title (${notes.length})',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final note in notes)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '· $note',
                style: TextStyle(
                    fontSize: 12, color: c.textSecondary, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }
}
